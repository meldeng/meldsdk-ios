import XCTest
@testable import MeldSDK

final class HeadlessPresentationTests: XCTestCase {
    private let nativeDetails: [String: Any] = [
        "sessionToken": "test-session", "merchantTransactionId": "test-session-id",
        "merchantIdentifier": "merchant.example.test",
    ]

    private func order(method: String = "APPLE_PAY", presentation: Any?,
                       details: [String: Any]? = nil, provider: String = "TEST_PROVIDER") throws -> MeldOrder {
        var json: [String: Any] = [
            "id": "test-order", "paymentMethodType": method,
            "payload": ["serviceProvider": provider], "paymentMethodResponseDetails": details ?? nativeDetails,
            "paymentActions": ["version": 1, "endpoint": "/crypto/order/headless/onramp/\(provider)/test-order/actions",
                               "bearerTokenPointer": "/paymentMethodResponseDetails/sessionToken",
                               "operations": [["operation": "READ_SUBMISSION", "idempotencyKeyRequired": false],
                                              ["operation": "SUBMIT_WALLET_PAYMENT", "idempotencyKeyRequired": true]]],
        ]
        if let presentation { json["headlessPresentation"] = presentation }
        else { json.removeValue(forKey: "paymentActions") }
        return try MeldOrder.from(jsonData: JSONSerialization.data(withJSONObject: json))
    }

    private func descriptor(_ surface: String = "NATIVE_TOKEN", _ protocolName: String = "MELD_WALLET_TOKEN",
                            version: Any = 1) -> [String: Any] {
        ["surface": surface, "protocol": protocolName, "version": version]
    }

    func testDeclaredNativeWalletUsesTheRegisteredProtocol() throws {
        let order = try order(presentation: descriptor())
        XCTAssertEqual(order.headlessPresentation?.protocolName, "MELD_WALLET_TOKEN")
        XCTAssertEqual(order.headlessPresentation?.version, 1)
        XCTAssertTrue(Meld.adapter(for: order) is MercuryoApplePayAdapter)
        XCTAssertEqual(Meld.capabilities(for: order).surface, "native-applepay")
        // Mount reads the canonical action state before deciding whether a new sheet is needed.
    }

    func testMeldWalletTokenUnderAnUnpublishedSurfaceIsUnsupported() throws {
        try assertUnsupported(order(presentation: descriptor("SYSTEM_WALLET_TOKEN", "MELD_WALLET_TOKEN")))
    }

    func testShippedRegistrationsAreExactlyWhatTheCatalogPublishes() {
        // network-partner-domain connector presentations.
        let catalog: Set = [
            MeldAdapterPresentation("CREDIT_DEBIT_CARD", "EMBEDDED_WIDGET", "MERCURYO_WIDGET"),
            MeldAdapterPresentation("APPLE_PAY", "NATIVE_TOKEN", "MELD_WALLET_TOKEN"),
            MeldAdapterPresentation("CREDIT_DEBIT_CARD", "VENDOR_SDK", "BANXA_CHECKOUT"),
            MeldAdapterPresentation("APPLE_PAY", "VENDOR_SDK", "BANXA_CHECKOUT"),
            MeldAdapterPresentation("APPLE_PAY", "PROVIDER_HOSTED", "COINBASE_APPLE_PAY"),
            MeldAdapterPresentation("CREDIT_DEBIT_CARD", "EMBEDDED_WIDGET", "UPHOLD_WIDGET"),
            MeldAdapterPresentation("APPLE_PAY", "NATIVE_SDK", "STRIPE_CRYPTO_ONRAMP"),
            MeldAdapterPresentation("CREDIT_DEBIT_CARD", "NATIVE_SDK", "STRIPE_CRYPTO_ONRAMP"),
            MeldAdapterPresentation("CREDIT_DEBIT_CARD", "NATIVE_SDK", "STRIPE_CRYPTO_ONRAMP", version: 2),
            MeldAdapterPresentation("CREDIT_DEBIT_CARD", "VENDOR_SDK", "COINME_VAULT"),
            MeldAdapterPresentation("PAYOUT_TO_CARD", "VENDOR_SDK", "COINME_VAULT"),
        ]
        XCTAssertEqual(Set(Meld.adapters.flatMap(\.presentations)), catalog)
    }

    func testStripeVersionTwoIsPresentableForAnEuCardOrderOnly() throws {
        let stripe = { (version: Int) in self.descriptor("NATIVE_SDK", "STRIPE_CRYPTO_ONRAMP", version: version) }
        let cardV2 = try XCTUnwrap(MeldHeadlessPresentation.decode(stripe(2)))
        XCTAssertEqual(Meld.capabilities(for: cardV2, paymentMethodType: "CREDIT_DEBIT_CARD").surface, "native-sdk")
        XCTAssertEqual(Meld.capabilities(for: cardV2, paymentMethodType: "APPLE_PAY").surface, "unsupported")
        let cardV3 = try XCTUnwrap(MeldHeadlessPresentation.decode(stripe(3)))
        XCTAssertEqual(Meld.capabilities(for: cardV3, paymentMethodType: "CREDIT_DEBIT_CARD").surface, "unsupported")

        func stripeOrder(version: Int, currency: String, country: String) throws -> MeldOrder {
            let json: [String: Any] = [
                "id": "test-order", "paymentMethodType": "CREDIT_DEBIT_CARD", "headlessPresentation": stripe(version),
                "payload": ["serviceProvider": "STRIPE", "sourceAmount": 20, "sourceCurrencyCode": currency, "countryCode": country,
                            "destinationWalletAddress": "wallet-synthetic"],
                "paymentMethodResponseDetails": ["sdkBootstrapType": "STRIPE_CRYPTO_ONRAMP", "providerIntentId": "lai_synthetic",
                                                 "sdkFlow": "AUTHORIZE", "sdkEnvironment": "SANDBOX", "expiresAtEpochSeconds": 1_900_000_000,
                                                 "continuationToken": "synthetic-bearer",
                                                 "clientConfiguration": ["publicKey": "pk_test_synthetic", "walletNetwork": "ethereum"]],
                "paymentActions": ["version": 1, "endpoint": "/crypto/order/headless/onramp/STRIPE/test-order/actions",
                                   "bearerTokenPointer": "/paymentMethodResponseDetails/continuationToken",
                                   "operations": ["READ_SUBMISSION", "READ_CUSTOMER_STATUS", "READ_LIMITS", "COMPLETE_CUSTOMER_LINK",
                                                  "CREATE_CUSTOMER_AUTH_TOKEN", "PREPARE_CUSTOMER_AUTHORIZATION", "CREATE_PAYMENT_SESSION",
                                                  "CONFIRM_PAYMENT", "REFRESH_QUOTE"].enumerated().map {
                                                      ["operation": $0.element, "idempotencyKeyRequired": $0.offset >= 3] as [String: Any]
                                                  }],
            ]
            return try MeldOrder.from(jsonData: JSONSerialization.data(withJSONObject: json))
        }
        XCTAssertTrue(Meld.adapter(for: try stripeOrder(version: 2, currency: "EUR", country: "DE")) is StripeNativeAdapter)
        XCTAssertTrue(Meld.adapter(for: try stripeOrder(version: 1, currency: "USD", country: "US")) is StripeNativeAdapter)
        try assertUnsupported(stripeOrder(version: 1, currency: "EUR", country: "DE"))
        try assertUnsupported(stripeOrder(version: 2, currency: "USD", country: "US"))
    }

    func testBanxaProtocolDoesNotNeedProviderNameOrRegistryPrecedence() throws {
        let order = try order(presentation: descriptor("VENDOR_SDK", "BANXA_CHECKOUT"),
                              details: ["sessionToken": "test-primer-token"])
        // The same sessionToken used to fingerprint as nativeToken. The new protocol takes precedence.
        XCTAssertEqual(order.presentation, .nativeToken)
        let registry = try MeldAdapterRegistry([MercuryoApplePayAdapter(), BanxaApplePayAdapter()])
        XCTAssertTrue(registry.adapter(for: order) is BanxaApplePayAdapter)
    }

    func testHostedProtocolNeedsAnAllowedHttpsLink() throws {
        let presentation = descriptor("PROVIDER_HOSTED", "COINBASE_APPLE_PAY")
        for link in ["https://pay.coinbase.com/buy/test", "https://pay-sandbox.coinbase.com/buy/test"] {
            let order = try order(presentation: presentation, details: ["paymentLinkUrl": link])
            XCTAssertTrue(Meld.adapter(for: order) is HostedLinkApplePayAdapter)
            XCTAssertFalse(Meld.capabilities(for: order).embeddable)
            XCTAssertEqual(Meld.capabilities(for: order).surface, "native-applepay")
            XCTAssertTrue(Meld.capabilities(for: order).requiresUserGesture)
        }
        for link in ["http://pay.coinbase.com/test", "https://coinbase.com.attacker.test/x",
                     "https://user:password@pay.coinbase.com/x", "https://pay.coinbase.com:8443/x",
                     "https://other.example/x", "javascript:alert(1)"] {
            try assertUnsupported(order(presentation: presentation, details: ["paymentLinkUrl": link]))
        }
    }

    func testDeclaredCardProtocolsValidateTheirPayloadInsteadOfFallingThrough() throws {
        // Each row declares the surface its connector publishes: Mercuryo and Uphold are provider
        // widgets we embed; Banxa's card form is presented by Banxa's own SDK from a session token.
        let examples: [(String, String, [String: Any], Any.Type)] = [
            ("EMBEDDED_WIDGET", "MERCURYO_WIDGET",
             ["renderMode": "IFRAME", "serviceProviderWidgetUrl": "https://sandbox-exchange.mrcr.io/x"],
             MercuryoCardAdapter.self),
            ("VENDOR_SDK", "BANXA_CHECKOUT", ["renderMode": "IFRAME", "sdkSessionToken": "test-primer-token"],
             BanxaCardAdapter.self),
            ("EMBEDDED_WIDGET", "UPHOLD_WIDGET",
             ["renderMode": "IFRAME", "serviceProviderWidgetUrl": "https://api.enterprise.sandbox.uphold.com/x"],
             UpholdCardAdapter.self),
        ]
        for (surface, protocolName, details, expected) in examples {
            let order = try order(method: "CREDIT_DEBIT_CARD",
                                  presentation: descriptor(surface, protocolName), details: details)
            let adapter = try XCTUnwrap(Meld.adapter(for: order))
            XCTAssertEqual(String(describing: type(of: adapter)), String(describing: expected))
        }
        try assertUnsupported(order(method: "CREDIT_DEBIT_CARD",
                                    presentation: descriptor("EMBEDDED_WIDGET", "MERCURYO_WIDGET"),
                                    details: ["renderMode": "IFRAME", "serviceProviderWidgetUrl": "https://other.example/x"]))
        try assertUnsupported(order(method: "CREDIT_DEBIT_CARD",
                                    presentation: descriptor("VENDOR_SDK", "BANXA_CHECKOUT"),
                                    details: ["renderMode": "IFRAME", "serviceProviderWidgetUrl": "https://sandbox-exchange.mrcr.io/x"]))
        // The surface is part of the dispatch key, not only the protocol: a valid Banxa payload
        // declared under a surface Banxa's adapter does not register is not presented as Banxa.
        try assertUnsupported(order(method: "CREDIT_DEBIT_CARD",
                                    presentation: descriptor("EMBEDDED_WIDGET", "BANXA_CHECKOUT"),
                                    details: ["renderMode": "IFRAME", "sdkSessionToken": "test-primer-token"]))
        // A Banxa-shaped payload declared as Polygon is not presented, and is never handed to Banxa.
        try assertUnsupported(order(method: "CREDIT_DEBIT_CARD",
                                    presentation: descriptor("VENDOR_SDK", "COINME_VAULT"),
                                    details: ["renderMode": "IFRAME", "sdkSessionToken": "test-primer-token"]))
    }

    func testUnknownProtocolVersionSurfaceAndMethodNeverUseLegacyFallback() throws {
        for declaration in [descriptor("NATIVE_TOKEN", "FUTURE_PROTOCOL"), descriptor(version: 2),
                            descriptor("NATIVE_SDK", "MELD_WALLET_TOKEN"),
                            descriptor("NATIVE_SDK", "STRIPE_CRYPTO_ONRAMP")] {
            let order = try order(presentation: declaration)
            XCTAssertNotNil(order.headlessPresentation, "Unknown valid metadata remains inspectable")
            try assertUnsupported(order)
        }
        try assertUnsupported(order(method: "CREDIT_DEBIT_CARD", presentation: descriptor()))
    }

    func testMalformedDeclarationsAreNotTreatedAsAbsent() throws {
        let malformed: [Any] = [NSNull(), "MELD_WALLET_TOKEN", [], [:],
                                descriptor(version: true), descriptor(version: "1"), descriptor(version: 0),
                                descriptor(version: -1), descriptor(version: 1.5), descriptor(version: 2147483648),
                                descriptor("native_token"), descriptor("NATIVE_TOKEN", ""),
                                descriptor("NATIVE_TOKEN", "MELD_WALLET_TOKEN\n")]
        for declaration in malformed {
            let order = try order(presentation: declaration)
            XCTAssertNil(order.headlessPresentation)
            try assertUnsupported(order)
        }
    }

    func testMissingRequiredNativeDataAndConflictingLegacyPresentationAreUnsupported() throws {
        var missing = nativeDetails
        missing.removeValue(forKey: "merchantIdentifier")
        try assertUnsupported(order(presentation: descriptor(), details: missing))
        var conflicting = nativeDetails
        conflicting["presentation"] = "VENDOR_SDK"
        try assertUnsupported(order(presentation: descriptor(), details: conflicting))
        conflicting["presentation"] = true
        try assertUnsupported(order(presentation: descriptor(), details: conflicting))
    }

    func testExistingStoredOrderWithoutDescriptorKeepsItsLegacyAdapter() throws {
        let order = try order(presentation: nil, provider: "MERCURYO")
        XCTAssertNil(order.headlessPresentation)
        XCTAssertTrue(Meld.adapter(for: order) is MercuryoApplePayAdapter)
        // Sparse historical payloads retain their precise mount-time validation error.
        let sparse = try self.order(presentation: nil, details: [:], provider: "MERCURYO")
        XCTAssertTrue(Meld.adapter(for: sparse) is MercuryoApplePayAdapter)
    }

    func testFutureProtocolIsImplementedByOneNewAdapterRegistration() throws {
        let order = try order(presentation: descriptor("FUTURE_SURFACE", "FUTURE_PROTOCOL", version: 3))
        let registry = try MeldAdapterRegistry([MercuryoApplePayAdapter(), FutureAdapter()])
        XCTAssertTrue(registry.adapter(for: order) is FutureAdapter)
        try assertUnsupported(order) // The shipped registry does not pretend to implement the test protocol.
    }

    func testDuplicateProtocolRegistrationsAreRejectedRegardlessOfAdapterOrder() {
        XCTAssertThrowsError(try MeldAdapterRegistry([FutureAdapter(), FutureAdapter()]))
    }

    private func assertUnsupported(_ order: MeldOrder, file: StaticString = #filePath, line: UInt = #line) throws {
        XCTAssertNil(Meld.adapter(for: order), file: file, line: line)
        XCTAssertEqual(Meld.capabilities(for: order).surface, "unsupported", file: file, line: line)
        XCTAssertThrowsError(try Meld.mount(order), file: file, line: line) {
            guard case MeldMountError.unsupported = $0 else { return XCTFail("Expected unsupported", file: file, line: line) }
        }
    }
}

private struct FutureAdapter: MeldAdapter {
    let label = "Test protocol"
    let presentations = [MeldAdapterPresentation("APPLE_PAY", "FUTURE_SURFACE", "FUTURE_PROTOCOL", version: 3)]
    let capabilities = MeldCapabilities(embeddable: false, surface: "test", requiresUserGesture: false)
    func matches(_ order: MeldOrder) -> Bool { false }
    func acceptsDeclaredOrder(_ order: MeldOrder) -> Bool { true }
    func mount(order: MeldOrder, context: MeldMountContext, handlers: MeldEventHandlers) throws -> MeldProviderSession {
        throw MeldMountError.unsupported("The test adapter has no payment surface")
    }
}
