import Foundation

struct ProxyEndpoint: Equatable {
    var enabled = false
    var host = ""
    var port = ""
}

struct ProxyConfiguration: Equatable {
    var protocolEnabled = true
    var http = ProxyEndpoint()
    var https = ProxyEndpoint()
    var socks = ProxyEndpoint()
    var pacEnabled = false
    var pacURL = ""
    var discoveryEnabled = false
    var excludeSimpleHostnames = false
    var bypass = ""
    private var originalBypassEntries: [String] = []

    init(dictionary: [String: Any] = [:], protocolEnabled: Bool = true) {
        self.protocolEnabled = protocolEnabled
        func endpoint(_ prefix: String) -> ProxyEndpoint {
            ProxyEndpoint(enabled: (dictionary[prefix + "Enable"] as? NSNumber)?.boolValue ?? false,
                          host: dictionary[prefix + "Proxy"] as? String ?? "",
                          port: (dictionary[prefix + "Port"] as? NSNumber)?.stringValue ?? "")
        }
        http = endpoint("HTTP")
        https = endpoint("HTTPS")
        socks = endpoint("SOCKS")
        pacEnabled = (dictionary["ProxyAutoConfigEnable"] as? NSNumber)?.boolValue ?? false
        pacURL = dictionary["ProxyAutoConfigURLString"] as? String ?? ""
        discoveryEnabled = (dictionary["ProxyAutoDiscoveryEnable"] as? NSNumber)?.boolValue ?? false
        excludeSimpleHostnames = (dictionary["ExcludeSimpleHostnames"] as? NSNumber)?.boolValue ?? false
        originalBypassEntries = dictionary["ExceptionsList"] as? [String] ?? []
        bypass = originalBypassEntries.joined(separator: ",")
    }

    var summary: String {
        guard protocolEnabled else { return "Proxy Settings Disabled" }
        let names = [(http.enabled, "HTTP"), (https.enabled, "HTTPS"), (socks.enabled, "SOCKS"),
                     (pacEnabled, "PAC"), (discoveryEnabled, "Auto Discovery")].filter { $0.0 }.map { $0.1 }
        return names.isEmpty ? "Proxy Off" : names.joined(separator: " · ")
    }

    func validatedDictionary(preserving original: [String: Any]) throws -> [String: Any] {
        var result = original
        let previous = ProxyConfiguration(dictionary: original)
        for (prefix, endpoint, before) in [("HTTP", http, previous.http), ("HTTPS", https, previous.https), ("SOCKS", socks, previous.socks)] {
            let host = endpoint.host.trimmingCharacters(in: .whitespacesAndNewlines)
            let port = endpoint.port.trimmingCharacters(in: .whitespacesAndNewlines)
            if protocolEnabled && endpoint.enabled {
                guard !host.isEmpty, !host.contains(where: { $0.isWhitespace }), !host.contains("://") else {
                    throw ProxyError.message("\(prefix) server must be a hostname or IP address without a scheme or spaces.")
                }
                guard let number = Int(port), (1...65535).contains(number) else {
                    throw ProxyError.message("\(prefix) port must be between 1 and 65535.")
                }
            }
            result[prefix + "Enable"] = endpoint.enabled ? 1 : 0
            // Preserve untouched inactive values exactly, including zero ports
            // and empty/missing keys supplied by the system.
            if protocolEnabled && endpoint.enabled || endpoint.host != before.host {
                result[prefix + "Proxy"] = host.isEmpty ? nil : host
            }
            if protocolEnabled && endpoint.enabled || endpoint.port != before.port {
                if port.isEmpty { result[prefix + "Port"] = nil }
                else if let number = Int(port) { result[prefix + "Port"] = number }
                // An invalid unfinished port edit is not needed to disable a
                // proxy; retain its previous stored port instead.
            }
        }
        let url = pacURL.trimmingCharacters(in: .whitespacesAndNewlines)
        if protocolEnabled && pacEnabled {
            guard let parsed = URL(string: url), ["https", "http", "file"].contains(parsed.scheme?.lowercased() ?? ""),
                  parsed.scheme == "file" || parsed.host?.isEmpty == false else {
                throw ProxyError.message("Enter a valid PAC URL (http, https, or file).")
            }
        }
        result["ProxyAutoConfigEnable"] = pacEnabled ? 1 : 0
        result["ProxyAutoConfigURLString"] = url.isEmpty ? nil : url
        result["ProxyAutoDiscoveryEnable"] = discoveryEnabled ? 1 : 0
        result["ExcludeSimpleHostnames"] = excludeSimpleHostnames ? 1 : 0
        // ExceptionsList is an array in macOS. Only commas delimit edited entries;
        // preserve all other characters and retain the original array when unchanged.
        result["ExceptionsList"] = bypass == originalBypassEntries.joined(separator: ",")
            ? originalBypassEntries
            : (bypass.isEmpty ? [] : bypass.components(separatedBy: ","))
        return result
    }
}

enum ProxyError: LocalizedError {
    case message(String)
    var errorDescription: String? { if case .message(let text) = self { return text }; return nil }
}

struct NetworkService: Identifiable {
    let id: String
    let name: String
    let interface: String
    let location: String
    let isCurrentLocation: Bool
    let enabled: Bool
    let supportsProxies: Bool
    let dictionary: [String: Any]
    var proxyProtocolEnabled = true
    var displayName: String { "\(name) · \(location)" }
    var configuration: ProxyConfiguration { ProxyConfiguration(dictionary: dictionary, protocolEnabled: proxyProtocolEnabled) }
    func replacingProxy(with state: ProxyProtocolState) -> NetworkService {
        NetworkService(id: id, name: name, interface: interface, location: location,
                       isCurrentLocation: isCurrentLocation, enabled: enabled,
                       supportsProxies: supportsProxies, dictionary: state.dictionary,
                       proxyProtocolEnabled: state.enabled)
    }
    var requiresAuthentication: Bool {
        ["HTTP", "HTTPS", "SOCKS"].contains { (dictionary[$0 + "ProxyAuthenticated"] as? NSNumber)?.boolValue == true }
    }
    var symbol: String {
        if interface == "IEEE80211" { return "wifi" }
        if ["VPN", "PPP", "IPSec", "utun"].contains(interface) { return "network.badge.shield.half.filled" }
        return "network"
    }
}

struct NetworkLocation: Identifiable {
    let id: String
    let name: String
    let isCurrent: Bool
    let serviceIDs: Set<String>
    var label: String { name + (isCurrent ? " (Current)" : "") }

    func services(in services: [NetworkService]) -> [NetworkService] {
        services.filter { serviceIDs.contains($0.id) }
    }
}

struct NetworkSnapshot {
    let services: [NetworkService]
    let locations: [NetworkLocation]
}
