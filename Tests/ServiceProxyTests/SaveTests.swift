import XCTest
@testable import ServiceProxy

private func testService() -> NetworkService {
    NetworkService(id: "test", name: "Test", interface: "VPN", location: "Test",
                   isCurrentLocation: true, enabled: true, supportsProxies: true,
                   dictionary: ["HTTPEnable": 0, "HTTPPort": 0])
}

private final class FakeSession: ProxyWriteSession, @unchecked Sendable {
    var state = ProxyProtocolState(dictionary: testService().dictionary, enabled: true)
    var failCommit = false
    var failApply = false
    var sets = 0
    var commits = 0
    var applies = 0
    func read(serviceID: String) throws -> ProxyProtocolState { state }
    func set(serviceID: String, dictionary: [String: Any], enabled: Bool) throws {
        sets += 1
        state = ProxyProtocolState(dictionary: dictionary, enabled: enabled)
    }
    func commit() throws {
        commits += 1
        if failCommit { throw ProxyError.message("commit failed") }
    }
    func apply() throws {
        applies += 1
        if failApply { throw ProxyError.message("apply failed") }
    }
}

final class SaveTests: XCTestCase {
    func testInactiveZeroPortDoesNotBlockUnrelatedSave() throws {
        var config = testService().configuration
        config.bypass = "localhost, *.local"
        let result = try config.validatedDictionary(preserving: testService().dictionary)
        XCTAssertEqual(result["HTTPPort"] as? Int, 0)
        XCTAssertEqual(result["ExceptionsList"] as? [String], ["localhost", " *.local"])
        config.http.enabled = true
        config.http.host = "localhost"
        XCTAssertThrowsError(try config.validatedDictionary(preserving: testService().dictionary))
        config.protocolEnabled = false
        XCTAssertNoThrow(try config.validatedDictionary(preserving: testService().dictionary))
    }

    func testDisablingInvalidProxyPreservesInactiveValues() throws {
        let original: [String: Any] = ["HTTPEnable": 1, "HTTPPort": "invalid"]
        var config = ProxyConfiguration(dictionary: original)
        config.http.enabled = false
        let result = try config.validatedDictionary(preserving: original)
        XCTAssertEqual(result["HTTPPort"] as? String, "invalid")
        XCTAssertNil(result["HTTPProxy"])
    }

    func testCommitFailureNeverApplies() {
        let session = FakeSession()
        session.failCommit = true
        let backend = NetworkPreferences(makeWriteSession: { session })
        XCTAssertThrowsError(try backend.save(service: testService(), configuration: testService().configuration))
        XCTAssertEqual(session.applies, 0)
    }

    func testApplyFailureReturnsCommittedStateAndRetryDoesNotWrite() throws {
        let session = FakeSession()
        session.failApply = true
        let backend = NetworkPreferences(makeWriteSession: { session })
        var config = testService().configuration
        config.protocolEnabled = false
        let result = try backend.save(service: testService(), configuration: config)
        XCTAssertEqual(result.applicationError, "apply failed")
        XCTAssertFalse(result.savedService.proxyProtocolEnabled)
        session.failApply = false
        try backend.retryApply(service: result.savedService)
        XCTAssertEqual(session.sets, 1)
        XCTAssertEqual(session.commits, 1)
        XCTAssertEqual(session.applies, 2)
    }

    func testExternalProtocolToggleIsAConflict() {
        let session = FakeSession()
        session.state = ProxyProtocolState(dictionary: testService().dictionary, enabled: false)
        let backend = NetworkPreferences(makeWriteSession: { session })
        XCTAssertThrowsError(try backend.save(service: testService(), configuration: testService().configuration))
        XCTAssertThrowsError(try backend.retryApply(service: testService()))
        XCTAssertEqual(session.sets, 0)
        XCTAssertEqual(session.applies, 0)
    }

    func testEnablesPreviouslyDisabledProtocol() throws {
        let session = FakeSession()
        session.state = ProxyProtocolState(dictionary: testService().dictionary, enabled: false)
        let service = testService().replacingProxy(with: session.state)
        var config = service.configuration
        XCTAssertEqual(config.summary, "Proxy Settings Disabled")
        config.protocolEnabled = true
        let result = try NetworkPreferences(makeWriteSession: { session }).save(service: service, configuration: config)
        XCTAssertTrue(result.savedService.proxyProtocolEnabled)
    }
}

// Tests access this fake only before/after awaited store operations; the store
// serializes backend calls on its preferences queue.
private final class FakeBackend: PreferencesBackend, @unchecked Sendable {
    var service = testService()
    var failSnapshot = false
    var failSave = false
    var failApply = false
    var saves = 0
    var retries = 0
    func snapshot() throws -> NetworkSnapshot {
        if failSnapshot { throw ProxyError.message("read failed") }
        return NetworkSnapshot(services: [service], locations: [
            NetworkLocation(id: "location", name: "Test", isCurrent: true, serviceIDs: [service.id])
        ])
    }
    func save(service: NetworkService, configuration: ProxyConfiguration) throws -> SaveOutcome {
        saves += 1
        if failSave { throw ProxyError.message("authorization cancelled") }
        self.service = service.replacingProxy(with: ProxyProtocolState(
            dictionary: try configuration.validatedDictionary(preserving: service.dictionary),
            enabled: configuration.protocolEnabled))
        return SaveOutcome(savedService: self.service, applicationError: failApply ? "apply failed" : nil)
    }
    func retryApply(service: NetworkService) throws {
        retries += 1
        XCTAssertTrue(NSDictionary(dictionary: service.dictionary).isEqual(to: self.service.dictionary))
        if failApply { throw ProxyError.message("apply failed") }
    }
}

final class ServiceStoreSaveTests: XCTestCase {
    @MainActor
    func testRefreshFailureAfterCommitKeepsSavedBaseline() async {
        let backend = FakeBackend()
        let store = ServiceStore(preferences: backend)
        await store.refresh()
        store.draft.bypass = "localhost"
        backend.failSnapshot = true
        await store.apply()
        XCTAssertFalse(store.dirty)
        XCTAssertFalse(store.needsApply)
        XCTAssertEqual(store.selected?.configuration.bypass, "localhost")
        XCTAssertTrue(store.notice?.contains("Unable to refresh") == true)
        XCTAssertNil(store.error)
        XCTAssertFalse(store.busy)
    }

    @MainActor
    func testApplyFailureCanRetryWithoutSavingEvenAfterRefreshFails() async {
        let backend = FakeBackend()
        let store = ServiceStore(preferences: backend)
        await store.refresh()
        store.draft.protocolEnabled = false
        backend.failApply = true
        backend.failSnapshot = true
        await store.apply()
        XCTAssertFalse(store.dirty)
        XCTAssertTrue(store.needsApply)
        store.select(nil)
        store.select(backend.service.id)
        XCTAssertTrue(store.needsApply)
        await store.apply()
        XCTAssertTrue(store.needsApply)
        backend.failApply = false
        await store.apply()
        XCTAssertFalse(store.needsApply)
        XCTAssertFalse(store.dirty)
        XCTAssertEqual(backend.saves, 1)
        XCTAssertEqual(backend.retries, 2)
    }

    @MainActor
    func testRefreshClearsRetryForExternallyReplacedSettings() async {
        let backend = FakeBackend()
        let store = ServiceStore(preferences: backend)
        await store.refresh()
        backend.failApply = true
        store.draft.bypass = "localhost"
        await store.apply()
        XCTAssertTrue(store.needsApply)
        backend.service = testService()
        await store.refresh()
        XCTAssertFalse(store.needsApply)
        XCTAssertFalse(store.dirty)
    }

    @MainActor
    func testPrecommitFailurePreservesUnsavedDraft() async {
        let backend = FakeBackend()
        let store = ServiceStore(preferences: backend)
        await store.refresh()
        store.draft.bypass = "localhost"
        backend.failSave = true
        await store.apply()
        XCTAssertTrue(store.dirty)
        XCTAssertFalse(store.needsApply)
        XCTAssertEqual(store.draft.bypass, "localhost")
        XCTAssertEqual(store.selected?.configuration.bypass, "")
        XCTAssertNotNil(store.error)
    }
}
