import SwiftUI

@MainActor
final class ServiceStore: ObservableObject {
    @Published var services: [NetworkService] = []
    @Published var locations: [NetworkLocation] = []
    @Published var locationID: String?
    @Published var selection: String?
    @Published var draft = ProxyConfiguration()
    @Published var busy = false
    @Published var error: String?
    @Published var notice: String?
    private var baseline = ProxyConfiguration()
    private let queue = DispatchQueue(label: "ServiceProxy.preferences", qos: .userInitiated)
    private let preferences: any PreferencesBackend
    private var pendingApplication: [String: NetworkService] = [:]

    init(preferences: any PreferencesBackend = NetworkPreferences()) {
        self.preferences = preferences
    }

    var needsApply: Bool { selection.flatMap { pendingApplication[$0] } != nil }

    private var pendingNotice: String? {
        needsApply ? "Settings saved, but not applied. Click Retry Apply." : nil
    }

    private func perform<T>(_ operation: @escaping @Sendable () throws -> T) async throws -> T {
        try await withCheckedThrowingContinuation { continuation in
            queue.async { continuation.resume(with: Result { try operation() }) }
        }
    }

    var visibleServices: [NetworkService] {
        locations.first { $0.id == locationID }?.services(in: services) ?? []
    }

    func selectLocation(_ id: String?) {
        locationID = id
        select(visibleServices.contains { $0.id == selection } ? selection : visibleServices.first?.id)
    }

    private func load(_ snapshot: NetworkSnapshot) {
        pendingApplication = pendingApplication.filter { id, pending in
            snapshot.services.contains {
                $0.id == id && $0.proxyProtocolEnabled == pending.proxyProtocolEnabled &&
                NSDictionary(dictionary: $0.dictionary).isEqual(to: pending.dictionary)
            }
        }
        services = snapshot.services
        locations = snapshot.locations
        let id = locations.contains { $0.id == locationID } ? locationID : (locations.first { $0.isCurrent } ?? locations.first)?.id
        selectLocation(id)
    }

    var selected: NetworkService? { services.first { $0.id == selection } }
    var dirty: Bool { draft != baseline }

    func select(_ id: String?) {
        selection = id
        draft = selected?.configuration ?? ProxyConfiguration()
        baseline = draft
        notice = pendingNotice
    }

    func refresh() async {
        guard !busy else { return }
        busy = true
        defer { busy = false }
        let preferences = preferences
        do { load(try await perform { try preferences.snapshot() }) }
        catch { self.error = error.localizedDescription }
    }

    func copy(from source: NetworkService) {
        draft = source.configuration
        notice = "Copied from “\(source.name)”. Click Apply to save. Credentials are not copied."
    }

    func revert() { draft = baseline; notice = pendingNotice }

    func apply() async {
        guard !busy, let service = selected, service.supportsProxies else { return }
        let retry = !dirty ? pendingApplication[service.id] : nil
        guard dirty || retry != nil else { return }
        if retry == nil {
            do { _ = try draft.validatedDictionary(preserving: service.dictionary) }
            catch { self.error = error.localizedDescription; return }
        }
        busy = true
        notice = nil
        error = nil
        defer { busy = false }
        let configuration = draft
        let preferences = preferences
        do {
            let outcome: SaveOutcome
            if let retry {
                try await perform { try preferences.retryApply(service: retry) }
                outcome = SaveOutcome(savedService: retry, applicationError: nil)
            } else {
                outcome = try await perform { try preferences.save(service: service, configuration: configuration) }
            }
            // Commit is authoritative even if apply or the following read fails.
            let saved = outcome.savedService
            if let index = services.firstIndex(where: { $0.id == saved.id }) { services[index] = saved }
            pendingApplication[saved.id] = outcome.applicationError == nil ? nil : saved
            if selection == saved.id {
                draft = saved.configuration
                baseline = draft
            }
            var message = outcome.applicationError.map {
                "Settings saved, but not applied: \($0). Click Retry Apply."
            } ?? "Proxy settings saved and applied. Reconnect your VPN if needed."
            do { load(try await perform { try preferences.snapshot() }) }
            catch { message += " Unable to refresh services: \(error.localizedDescription)" }
            notice = message
        } catch {
            self.error = error.localizedDescription
            notice = pendingNotice
        }
    }
}
