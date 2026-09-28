import Foundation
import Security
import SystemConfiguration

// All operations run on the store’s serial queue using native macOS APIs.
final class NetworkPreferences: Sendable {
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
                                  supportsProxies: proxy != nil, dictionary: dictionary)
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

    func save(service: NetworkService, configuration: ProxyConfiguration) throws {
        let dictionary = try configuration.validatedDictionary(preserving: service.dictionary)
        var authorization: AuthorizationRef?
        let status = AuthorizationCreate(nil, nil, [], &authorization)
        guard status == errAuthorizationSuccess, let authorization else { throw ProxyError.message("Unable to create system authorization (\(status)).") }
        defer { AuthorizationFree(authorization, []) }
        guard let preferences = SCPreferencesCreateWithAuthorization(nil, "ServiceProxy" as CFString, nil, authorization) else {
            throw systemError("Unable to open network preferences")
        }
        guard SCPreferencesLock(preferences, false) else { throw systemError("Network preferences are in use by another app. Try again shortly") }
        defer { SCPreferencesUnlock(preferences) }
        guard let current = SCNetworkServiceCopy(preferences, service.id as CFString),
              let proxy = SCNetworkServiceCopyProtocol(current, kSCNetworkProtocolTypeProxies) else {
            throw ProxyError.message("This service was removed or does not support proxies. Refresh the list.")
        }
        let latest = SCNetworkProtocolGetConfiguration(proxy) as? [String: Any] ?? [:]
        guard NSDictionary(dictionary: latest).isEqual(to: service.dictionary) else {
            throw ProxyError.message("Another app changed this service’s configuration. Refresh before applying.")
        }
        guard SCNetworkProtocolSetConfiguration(proxy, dictionary as CFDictionary) else { throw systemError("Unable to set proxy settings") }
        guard SCPreferencesCommitChanges(preferences) else { throw systemError("Save failed; changes were not written") }
        guard SCPreferencesApplyChanges(preferences) else {
            throw systemError("Settings were saved but could not be applied to the active network. Reconnect the service")
        }
    }

    private func systemError(_ context: String) -> ProxyError {
        let code = SCError()
        return .message("\(context): \(String(cString: SCErrorString(code))) (\(code))")
    }
}
