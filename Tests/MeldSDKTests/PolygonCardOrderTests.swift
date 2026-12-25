import XCTest
@testable import MeldSDK

final class PolygonCardOrderTests: XCTestCase {
    func testDeclaredOrderIsAdmittedWithItsSessionData() throws {
        let order = try PolygonFixture.meldOrder()
        XCTAssertTrue(Meld.adapter(for: order) is PolygonCardAdapter)
        XCTAssertEqual(Meld.capabilities(for: order).surface, "embedded")
        XCTAssertTrue(Meld.capabilities(for: order).embeddable)
        let value = try PolygonCardOrder(order, environment: .sandbox)
        XCTAssertEqual(value.id, "test-order")
        XCTAssertFalse(value.live)
        XCTAssertEqual(value.actions.operations, ["CREATE_CUSTOMER_AUTH_TOKEN": true, "CREATE_PAYMENT_SESSION": true])
        XCTAssertEqual(value.description, "PolygonCardOrder[REDACTED]")
        XCTAssertNoThrow(try PolygonCardOrder(PolygonFixture.meldOrder(savedCards: []), environment: .sandbox))
    }

    func testCardSellIsAdmittedUnderPayoutToCardOnlyWithASellSession() throws {
        let presentation = try XCTUnwrap(MeldHeadlessPresentation(json: ["surface": "VENDOR_SDK", "protocol": "COINME_VAULT", "version": 1]))
        XCTAssertEqual(Meld.capabilities(for: presentation, paymentMethodType: "PAYOUT_TO_CARD").surface, "embedded")
        let sell = try PolygonFixture.meldOrder(PolygonFixture.sell)
        XCTAssertTrue(Meld.adapter(for: sell) is PolygonCardAdapter)
        XCTAssertTrue(Meld.capabilities(for: sell).embeddable)
        XCTAssertNoThrow(try PolygonCardOrder(sell, environment: .sandbox))
        try assertRejected { root in
            PolygonFixture.sell(&root)
            var details = root["paymentMethodResponseDetails"] as! [String: Any]
            var data = details["sdkSessionData"] as! [String: Any]
            data.removeValue(forKey: "paymentProcessAssociation")
            details["sdkSessionData"] = data
            root["paymentMethodResponseDetails"] = details
        }
    }

    func testBothOperationsMustBeDeclaredWithIdempotency() throws {
        for operations in [
            [["operation": "CREATE_PAYMENT_SESSION", "idempotencyKeyRequired": true]],
            [["operation": "CREATE_CUSTOMER_AUTH_TOKEN", "idempotencyKeyRequired": true]],
            [["operation": "CREATE_CUSTOMER_AUTH_TOKEN", "idempotencyKeyRequired": true],
             ["operation": "CREATE_PAYMENT_SESSION", "idempotencyKeyRequired": false]],
        ] as [[[String: Any]]] {
            try assertRejected { root in
                var actions = root["paymentActions"] as! [String: Any]
                actions["operations"] = operations
                root["paymentActions"] = actions
            }
        }
        try assertRejected { $0.removeValue(forKey: "paymentActions") }
        try assertRejected { root in
            var actions = root["paymentActions"] as! [String: Any]
            actions["endpoint"] = "/crypto/order/headless/onramp/COINME/other-order/actions"
            root["paymentActions"] = actions
        }
    }

    func testOnlyTheExactPresentationAndMethodAreAdmitted() throws {
        for presentation: [String: Any] in [
            ["surface": "VENDOR_SDK", "protocol": "COINME_VAULT", "version": 2],
            ["surface": "EMBEDDED_WIDGET", "protocol": "COINME_VAULT", "version": 1],
            ["surface": "NATIVE_SDK", "protocol": "COINME_VAULT", "version": 1],
        ] {
            try assertRejected { $0["headlessPresentation"] = presentation }
        }
        try assertRejected { $0["paymentMethodType"] = "APPLE_PAY" }
        // Without a declaration the order is a legacy one, which this protocol never claims.
        let legacy = try PolygonFixture.meldOrder { $0.removeValue(forKey: "headlessPresentation") }
        XCTAssertThrowsError(try PolygonCardOrder(legacy, environment: .sandbox))
        XCTAssertFalse(Meld.adapter(for: legacy) is PolygonCardAdapter)
    }

    func testMissingOrMalformedSessionDataIsRejected() throws {
        for field in ["customerId", "paymentProviderId", "riskClientId", "riskPartnerId", "environment"] {
            try assertSessionDataRejected { $0.removeValue(forKey: field) }
        }
        try assertSessionDataRejected { $0["environment"] = "production" }
        try assertSessionDataRejected { $0["customerId"] = "has space" }
        try assertSessionDataRejected { $0["savedCards"] = "1111" }
        try assertRejected { root in
            var details = root["paymentMethodResponseDetails"] as! [String: Any]
            details.removeValue(forKey: "sdkSessionToken")
            root["paymentMethodResponseDetails"] = details
        }
    }

    func testPolygonEnvironmentMustMatchTheConfiguredMeldEnvironment() throws {
        let sandbox = try PolygonFixture.meldOrder()
        XCTAssertNoThrow(try PolygonCardOrder(sandbox, environment: .qa))
        XCTAssertThrowsError(try PolygonCardOrder(sandbox, environment: .production))
        let live = try PolygonFixture.meldOrder { root in
            var details = root["paymentMethodResponseDetails"] as! [String: Any]
            var data = details["sdkSessionData"] as! [String: Any]
            data["environment"] = "live"
            details["sdkSessionData"] = data
            root["paymentMethodResponseDetails"] = details
        }
        XCTAssertThrowsError(try PolygonCardOrder(live, environment: .sandbox))
        XCTAssertTrue(try PolygonCardOrder(live, environment: .production).live)
    }

    func testMountNeedsAHostView() throws {
        XCTAssertThrowsError(try PolygonCardAdapter().mount(order: PolygonFixture.meldOrder(),
                                                         context: MeldMountContext(host: nil, applePay: nil),
                                                         handlers: MeldEventHandlers())) {
            guard case MeldMountError.missingHost = $0 else { return XCTFail("Expected missingHost, got \($0)") }
        }
    }

    private func assertSessionDataRejected(_ change: @escaping (inout [String: Any]) -> Void,
                                           file: StaticString = #filePath, line: UInt = #line) throws {
        try assertRejected(file: file, line: line) { root in
            var details = root["paymentMethodResponseDetails"] as! [String: Any]
            var data = details["sdkSessionData"] as! [String: Any]
            change(&data)
            details["sdkSessionData"] = data
            root["paymentMethodResponseDetails"] = details
        }
    }

    private func assertRejected(file: StaticString = #filePath, line: UInt = #line,
                                _ change: (inout [String: Any]) -> Void) throws {
        let order = try PolygonFixture.meldOrder(change)
        XCTAssertThrowsError(try PolygonCardOrder(order, environment: .sandbox), file: file, line: line)
        XCTAssertEqual(Meld.capabilities(for: order).surface, "unsupported", file: file, line: line)
    }
}

enum PolygonFixture {
    static let visa: [String: Any] = ["paymentMethodId": "1430243266422767616", "brand": "Visa", "bin": "411111",
                                      "last4": "1111", "expMonth": "12", "expYear": "2030"]

    static func json(savedCards: [[String: Any]] = [visa], _ change: (inout [String: Any]) -> Void = { _ in }) -> [String: Any] {
        var value: [String: Any] = [
            "id": "test-order", "paymentMethodType": "CREDIT_DEBIT_CARD", "responseKind": "SESSION",
            "headlessPresentation": ["surface": "VENDOR_SDK", "protocol": "COINME_VAULT", "version": 1],
            "payload": ["serviceProvider": "COINME", "sourceAmount": 20, "sourceCurrencyCode": "USD",
                        "destinationCurrencyCode": "USDC"],
            "paymentMethodResponseDetails": [
                "renderMode": "IFRAME", "continuationToken": "synthetic-bearer", "sdkSessionToken": "synthetic-browser-token",
                "sdkSessionData": ["customerId": "1428417779958550528", "paymentProviderId": "828627387817136137",
                                   "environment": "sandbox", "riskClientId": "synthetic-risk-client",
                                   "riskPartnerId": "synthetic-partner", "savedCards": savedCards] as [String: Any],
            ] as [String: Any],
            "paymentActions": ["version": 1, "endpoint": "/crypto/order/headless/onramp/COINME/test-order/actions",
                               "bearerTokenPointer": "/paymentMethodResponseDetails/continuationToken",
                               "operations": [["operation": "CREATE_CUSTOMER_AUTH_TOKEN", "idempotencyKeyRequired": true],
                                              ["operation": "CREATE_PAYMENT_SESSION", "idempotencyKeyRequired": true]]] as [String: Any],
        ]
        change(&value)
        return value
    }

    /// A card sell: PAYOUT_TO_CARD with a SELL session on the offramp actions endpoint.
    static func sell(_ root: inout [String: Any]) {
        root["paymentMethodType"] = "PAYOUT_TO_CARD"
        var details = root["paymentMethodResponseDetails"] as! [String: Any]
        var data = details["sdkSessionData"] as! [String: Any]
        data["paymentProcessAssociation"] = "SELL"
        details["sdkSessionData"] = data
        root["paymentMethodResponseDetails"] = details
        var actions = root["paymentActions"] as! [String: Any]
        actions["endpoint"] = "/crypto/order/headless/offramp/COINME/test-order/actions"
        root["paymentActions"] = actions
    }

    static func meldOrder(savedCards: [[String: Any]] = [visa], _ change: (inout [String: Any]) -> Void = { _ in }) throws -> MeldOrder {
        try MeldOrder.from(jsonData: JSONSerialization.data(withJSONObject: json(savedCards: savedCards, change)))
    }
}
