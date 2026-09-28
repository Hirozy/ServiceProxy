import XCTest
@testable import ServiceProxy

final class LocationTests: XCTestCase {
    private func service(_ id: String) -> NetworkService {
        NetworkService(id: id, name: "Wi-Fi", interface: "IEEE80211", location: "Test", isCurrentLocation: false,
                       enabled: true, supportsProxies: true, dictionary: [:])
    }

    func testLocationMembershipUsesIDsAndIncludesSharedServices() {
        let services = [service("wifi-a"), service("wifi-b"), service("shared")]
        let first = NetworkLocation(id: "a", name: "Office", isCurrent: true, serviceIDs: ["wifi-a", "shared"])
        let second = NetworkLocation(id: "b", name: "Home", isCurrent: false, serviceIDs: ["wifi-b", "shared"])
        XCTAssertEqual(first.services(in: services).map(\.id), ["wifi-a", "shared"])
        XCTAssertEqual(second.services(in: services).map(\.id), ["wifi-b", "shared"])
        XCTAssertEqual(first.label, "Office (Current)")
    }

    @MainActor
    func testChangingLocationSelectsItsServiceAndHandlesEmptyLocations() {
        let store = ServiceStore()
        store.services = [service("wifi-a"), service("wifi-b")]
        store.locations = [
            NetworkLocation(id: "a", name: "Office", isCurrent: true, serviceIDs: ["wifi-a"]),
            NetworkLocation(id: "b", name: "Home", isCurrent: false, serviceIDs: ["wifi-b"]),
            NetworkLocation(id: "empty", name: "Empty", isCurrent: false, serviceIDs: [])
        ]
        store.selectLocation("a")
        XCTAssertEqual(store.selection, "wifi-a")
        store.draft.http.enabled = true
        store.selectLocation("b")
        XCTAssertEqual(store.selection, "wifi-b")
        XCTAssertFalse(store.dirty)
        store.selectLocation("empty")
        XCTAssertNil(store.selection)
        XCTAssertTrue(store.visibleServices.isEmpty)
    }
}
