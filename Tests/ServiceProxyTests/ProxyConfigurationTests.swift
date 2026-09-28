import XCTest
@testable import ServiceProxy

final class ProxyConfigurationTests: XCTestCase {
    func testRoundTripAndPreservesUneditedKeys() throws {
        let input: [String: Any] = ["HTTPEnable": 1, "HTTPProxy": "::1", "HTTPPort": 8080,
                                    "ExceptionsList": ["localhost", "*.local"], "FTPEnable": 1,
                                    "HTTPProxyAuthenticated": 1, "HTTPProxyUsername": "existing"]
        let config = ProxyConfiguration(dictionary: input)
        XCTAssertEqual(config.bypass, "localhost,*.local")
        let output = try config.validatedDictionary(preserving: input)
        XCTAssertEqual(ProxyConfiguration(dictionary: output), config)
        XCTAssertEqual(output["FTPEnable"] as? Int, 1)
        XCTAssertEqual(output["HTTPProxyUsername"] as? String, "existing")
    }

    func testCopyUsesSourceSettingsAndPreservesTargetAuthentication() throws {
        let source: [String: Any] = ["HTTPEnable": 1, "HTTPProxy": "127.0.0.1", "HTTPPort": 7890,
                                     "HTTPProxyUsername": "source-user", "ExceptionsList": ["*.local"]]
        let target: [String: Any] = ["HTTPProxyUsername": "target-user", "FTPEnable": 1]
        let copied = try ProxyConfiguration(dictionary: source).validatedDictionary(preserving: target)
        XCTAssertEqual(copied["HTTPProxy"] as? String, "127.0.0.1")
        XCTAssertEqual(copied["HTTPProxyUsername"] as? String, "target-user")
        XCTAssertEqual(copied["FTPEnable"] as? Int, 1)
        XCTAssertEqual(copied["ExceptionsList"] as? [String], ["*.local"])
    }

    func testRejectsInvalidEnabledEndpoints() {
        for port in ["0", "65536", "abc", ""] {
            var config = ProxyConfiguration()
            config.http = ProxyEndpoint(enabled: true, host: "localhost", port: port)
            XCTAssertThrowsError(try config.validatedDictionary(preserving: [:]))
        }
        var config = ProxyConfiguration()
        config.http = ProxyEndpoint(enabled: true, host: "http://localhost", port: "80")
        XCTAssertThrowsError(try config.validatedDictionary(preserving: [:]))
    }

    func testPACAndBypassValidation() throws {
        var config = ProxyConfiguration()
        config.pacEnabled = true
        config.pacURL = "https://example.com/proxy.pac"
        config.bypass = " localhost, *.local\n\n127.0.0.1 "
        let dictionary = try config.validatedDictionary(preserving: [:])
        XCTAssertEqual(dictionary["ExceptionsList"] as? [String], [" localhost", " *.local\n\n127.0.0.1 "])
        config.pacURL = "javascript:alert(1)"
        XCTAssertThrowsError(try config.validatedDictionary(preserving: [:]))
    }

    func testBypassPreservesExactInputOnSaveAndRead() throws {
        var config = ProxyConfiguration()
        config.bypass = " localhost,, *.local\n127/8, "
        let dictionary = try config.validatedDictionary(preserving: [:])
        XCTAssertEqual(dictionary["ExceptionsList"] as? [String], [" localhost", "", " *.local\n127/8", " "])
        XCTAssertEqual(ProxyConfiguration(dictionary: dictionary).bypass, config.bypass)
    }

    func testUnchangedBypassPreservesOriginalArray() throws {
        let entries = ["*.local,127/8", "", " example.com "]
        let dictionary: [String: Any] = ["ExceptionsList": entries]
        let config = ProxyConfiguration(dictionary: dictionary)
        let output = try config.validatedDictionary(preserving: dictionary)
        XCTAssertEqual(output["ExceptionsList"] as? [String], entries)
    }

    func testDisablingKeepsEndpointForLaterUse() throws {
        var config = ProxyConfiguration(dictionary: ["HTTPEnable": 1, "HTTPProxy": "localhost", "HTTPPort": 8080])
        config.http.enabled = false
        let dictionary = try config.validatedDictionary(preserving: [:])
        XCTAssertEqual(dictionary["HTTPEnable"] as? Int, 0)
        XCTAssertEqual(dictionary["HTTPProxy"] as? String, "localhost")
        XCTAssertEqual(dictionary["HTTPPort"] as? Int, 8080)
    }
}
