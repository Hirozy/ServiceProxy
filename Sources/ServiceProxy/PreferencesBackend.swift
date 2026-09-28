import Foundation

protocol PreferencesBackend: Sendable {
    func snapshot() throws -> NetworkSnapshot
    // Throws only before a successful commit. Application failures are returned
    // with the committed service so callers can update their baseline.
    func save(service: NetworkService, configuration: ProxyConfiguration) throws -> SaveOutcome
    func retryApply(service: NetworkService) throws
}

struct SaveOutcome {
    let savedService: NetworkService
    let applicationError: String?
}

struct ProxyProtocolState {
    let dictionary: [String: Any]
    let enabled: Bool
}

// A session holds the preferences lock for the whole read/check/write operation.
// Abstracting this boundary lets tests exercise commit and apply failures without
// authorization dialogs or writes to the machine's network configuration.
protocol ProxyWriteSession: AnyObject {
    func read(serviceID: String) throws -> ProxyProtocolState
    func set(serviceID: String, dictionary: [String: Any], enabled: Bool) throws
    func commit() throws
    func apply() throws
}
