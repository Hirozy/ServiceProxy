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
    private let preferences = NetworkPreferences()

    var visibleServices: [NetworkService] {
        locations.first { $0.id == locationID }?.services(in: services) ?? []
    }

    func selectLocation(_ id: String?) {
        locationID = id
        select(visibleServices.contains { $0.id == selection } ? selection : visibleServices.first?.id)
    }

    private func load(_ snapshot: NetworkSnapshot) {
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
        notice = nil
    }

    func refresh() {
        guard !busy else { return }
        busy = true
        let preferences = preferences
        queue.async {
            let result = Result { try preferences.snapshot() }
            DispatchQueue.main.async {
                self.busy = false
                switch result {
                case .success(let snapshot):
                    self.load(snapshot)
                case .failure(let error): self.error = error.localizedDescription
                }
            }
        }
    }

    func copy(from source: NetworkService) {
        draft = source.configuration
        notice = "Copied from “\(source.name)”. Click Apply to save. Credentials are not copied."
    }

    func revert() { draft = baseline; notice = nil }

    func apply() {
        guard !busy, let service = selected else { return }
        do { _ = try draft.validatedDictionary(preserving: service.dictionary) }
        catch { self.error = error.localizedDescription; return }
        busy = true
        notice = nil
        let configuration = draft
        let preferences = preferences
        queue.async {
            let result = Result { try preferences.save(service: service, configuration: configuration); return try preferences.snapshot() }
            DispatchQueue.main.async {
                self.busy = false
                switch result {
                case .success(let snapshot):
                    self.load(snapshot)
                    self.notice = "Proxy settings saved and applied. Reconnect your VPN if it has not adopted the changes."
                case .failure(let error): self.error = error.localizedDescription
                }
            }
        }
    }
}
