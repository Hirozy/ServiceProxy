import Foundation
import Security
import SystemConfiguration

// All operations run on the store’s serial queue using native macOS APIs.
final class NetworkPreferences: PreferencesBackend {
    private let makeWriteSession: @Sendable () throws -> any ProxyWriteSession

    init(makeWriteSession: @escaping @Sendable () throws -> any ProxyWriteSession = { try SystemProxyWriteSession() }) {
        self.makeWriteSession = makeWriteSession
    }

    func services() throws -> [NetworkService] { try snapshot().services }

    func snapshot() throws -> NetworkSnapshot {
        guard let preferences = SCPreferencesCreate(nil, "ServiceProxy" as CFString, nil),
              let services = SCNetworkServiceCopyAll(preferences) as? [SCNetworkService] else { throw systemError("Unable to read network services") }
        let sets = SCNetworkSetCopyAll(preferences) as? [SCNetworkSet] ?? []
        let currentID = SCNetworkSetCopyCurrent(preferences).flatMap { SCNetworkSetGetSetID($0) } as String?
        var locations: [String: [String]] = [:]
        var networkLocations: [NetworkLocation] = []
        var currentServiceIDs = Set<String>()
        for set in sets {
            let name = SCNetworkSetGetName(set) as String? ?? "Unnamed Location"
            let setID = SCNetworkSetGetSetID(set) as String?
            var serviceIDs = Set<String>()
            for service in SCNetworkSetCopyServices(set) as? [SCNetworkService] ?? [] {
                guard let id = SCNetworkServiceGetServiceID(service) as String? else { continue }
                serviceIDs.insert(id)
                locations[id, default: []].append(name)
                if setID == currentID { currentServiceIDs.insert(id) }
            }
            if let setID { networkLocations.append(NetworkLocation(id: setID, name: name, isCurrent: setID == currentID, serviceIDs: serviceIDs)) }
        }
        let result = services.compactMap { service -> NetworkService? in
            guard let id = SCNetworkServiceGetServiceID(service) else { return nil }
            let networkInterface = SCNetworkServiceGetInterface(service)
            let type = networkInterface.flatMap { SCNetworkInterfaceGetInterfaceType($0) } as String? ?? "Network"
            let proxy = SCNetworkServiceCopyProtocol(service, kSCNetworkProtocolTypeProxies)
            let dictionary = proxy.flatMap { SCNetworkProtocolGetConfiguration($0) } as? [String: Any] ?? [:]
            return NetworkService(id: id as String,
                                  name: SCNetworkServiceGetName(service) as String? ?? "Unnamed Service",
                                  interface: type, location: locations[id as String]?.joined(separator: ", ") ?? "Unassigned Services",
                                  isCurrentLocation: currentServiceIDs.contains(id as String), enabled: SCNetworkServiceGetEnabled(service),
                                  supportsProxies: proxy != nil, dictionary: dictionary,
                                  proxyProtocolEnabled: proxy.map { SCNetworkProtocolGetEnabled($0) } ?? false)
        }.sorted {
            if $0.isCurrentLocation != $1.isCurrentLocation { return $0.isCurrentLocation }
            return $0.displayName.localizedStandardCompare($1.displayName) == .orderedAscending
        }
        let assignedIDs = networkLocations.reduce(into: Set<String>()) { $0.formUnion($1.serviceIDs) }
        let unassignedIDs = Set(result.map(\.id)).subtracting(assignedIDs)
        if !unassignedIDs.isEmpty {
            networkLocations.append(NetworkLocation(id: "unassigned", name: "Unassigned Services", isCurrent: false, serviceIDs: unassignedIDs))
        }
        networkLocations.sort {
            if $0.isCurrent != $1.isCurrent { return $0.isCurrent }
            return $0.name.localizedStandardCompare($1.name) == .orderedAscending
        }
        return NetworkSnapshot(services: result, locations: networkLocations)
    }

    func save(service: NetworkService, configuration: ProxyConfiguration) throws -> SaveOutcome {
        let dictionary = try configuration.validatedDictionary(preserving: service.dictionary)
        let session = try makeWriteSession()
        try verifyUnchanged(service, state: session.read(serviceID: service.id))
        try session.set(serviceID: service.id, dictionary: dictionary, enabled: configuration.protocolEnabled)
        let savedService = service.replacingProxy(with: try session.read(serviceID: service.id))
        try session.commit()
        do {
            try session.apply()
            return SaveOutcome(savedService: savedService, applicationError: nil)
        } catch {
            return SaveOutcome(savedService: savedService, applicationError: error.localizedDescription)
        }
    }

    func retryApply(service: NetworkService) throws {
        let session = try makeWriteSession()
        try verifyUnchanged(service, state: session.read(serviceID: service.id))
        try session.apply()
    }

    private func verifyUnchanged(_ service: NetworkService, state: ProxyProtocolState) throws {
        guard state.enabled == service.proxyProtocolEnabled,
              NSDictionary(dictionary: state.dictionary).isEqual(to: service.dictionary) else {
            throw ProxyError.message("Another app changed this service’s configuration. Refresh before applying.")
        }
    }

    private func systemError(_ context: String) -> ProxyError {
        configurationError(context)
    }
}

private func configurationError(_ context: String) -> ProxyError {
    let code = SCError()
    return .message("\(context): \(String(cString: SCErrorString(code))) (\(code))")
}

private final class SystemProxyWriteSession: ProxyWriteSession {
    private let authorization: AuthorizationRef
    private let preferences: SCPreferences

    init() throws {
        var authorization: AuthorizationRef?
        let status = AuthorizationCreate(nil, nil, [], &authorization)
        guard status == errAuthorizationSuccess, let authorization else {
            throw ProxyError.message("Unable to create system authorization (\(status)).")
        }
        guard let preferences = SCPreferencesCreateWithAuthorization(nil, "ServiceProxy" as CFString, nil, authorization) else {
            let error = configurationError("Unable to open network preferences")
            AuthorizationFree(authorization, [])
            throw error
        }
        guard SCPreferencesLock(preferences, false) else {
            let error = configurationError("Unable to authorize or lock network preferences")
            AuthorizationFree(authorization, [])
            throw error
        }
        self.authorization = authorization
        self.preferences = preferences
    }

    deinit {
        SCPreferencesUnlock(preferences)
        AuthorizationFree(authorization, [])
    }

    private func proxy(serviceID: String) throws -> SCNetworkProtocol {
        guard let service = SCNetworkServiceCopy(preferences, serviceID as CFString),
              let proxy = SCNetworkServiceCopyProtocol(service, kSCNetworkProtocolTypeProxies) else {
            throw ProxyError.message("This service was removed or does not support proxies. Refresh the list.")
        }
        return proxy
    }

    func read(serviceID: String) throws -> ProxyProtocolState {
        let proxy = try proxy(serviceID: serviceID)
        return ProxyProtocolState(dictionary: SCNetworkProtocolGetConfiguration(proxy) as? [String: Any] ?? [:],
                                  enabled: SCNetworkProtocolGetEnabled(proxy))
    }

    func set(serviceID: String, dictionary: [String: Any], enabled: Bool) throws {
        let proxy = try proxy(serviceID: serviceID)
        guard SCNetworkProtocolSetConfiguration(proxy, dictionary as CFDictionary),
              SCNetworkProtocolSetEnabled(proxy, enabled) else {
            throw configurationError("Unable to set proxy settings")
        }
    }

    func commit() throws {
        guard SCPreferencesCommitChanges(preferences) else {
            throw configurationError("Save failed; changes were not written")
        }
    }

    func apply() throws {
        guard SCPreferencesApplyChanges(preferences) else {
            throw configurationError("Unable to apply saved settings to the active network")
        }
    }
}
