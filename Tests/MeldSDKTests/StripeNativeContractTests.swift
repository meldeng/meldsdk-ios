import PassKit
import XCTest
@testable import MeldSDK

final class StripeNativeContractTests: XCTestCase {
    func testRegistrationActionRequiresNoSdkHandlesOrCustomerData() throws {
        let value: [String: Any] = ["version": 1, "status": "NOT_STARTED", "nextStep": "SDK_REGISTER_CUSTOMER"]
        XCTAssertTrue(try StripeActionResponse(value).requiresRegistration())
        for extra: [String: Any] in [
            ["status": "READY"],
            ["sdk": [:]],
            ["sdk": ["authorizationHandle": "lai_synthetic"]],
            ["sdk": ["clientSecret": "synthetic-secret"]],
            ["sdk": ["sessionHandle": "cos_synthetic"]],
            ["sdk": ["authenticationState": "BOOTSTRAP"]],
            ["sdk": ["expiresAt": "2030-01-01T00:00:00Z"]],
            ["customer": ["missingFields": []]]
        ] {
            XCTAssertThrowsError(try StripeActionResponse(value.merging(extra) { _, new in new }).requiresRegistration())
        }
        XCTAssertThrowsError(try StripeActionResponse(value).authorizationIntent())
    }

    func testValidContractUsesDeclaredProtocolAndServerBoundConfiguration() throws {
        let value = try StripeNativeOrder(order(), environment: .sandbox)
        XCTAssertEqual(value.walletNetwork, "base")
        XCTAssertEqual(value.walletAddress, "wallet-synthetic")
        XCTAssertEqual(value.amount, 20)
        XCTAssertEqual(value.merchantIdentifier, "merchant.example.stripe")
        XCTAssertEqual(value.actions.operations["READ_SUBMISSION"], false)
        XCTAssertEqual(value.description, "StripeNativeOrder[REDACTED]")
        XCTAssertFalse(value.description.contains("wallet-synthetic"))
        XCTAssertEqual(Meld.capabilities(for: try order()).surface, "native-sdk")
    }

    func testRegistrationBootstrapNeedsNoInventedProviderIntent() throws {
        let registration = try order { root in
            var details = root["paymentMethodResponseDetails"] as! [String: Any]
            details["sdkFlow"] = "REGISTER"
            details.removeValue(forKey: "providerIntentId")
            root["paymentMethodResponseDetails"] = details
        }
        let value = try StripeNativeOrder(registration, environment: .sandbox)
        XCTAssertEqual(value.flow, "REGISTER")
        XCTAssertNil(value.intent)
        XCTAssertEqual(Meld.capabilities(for: registration).surface, "native-sdk")
        try rejected { root in
            var details = root["paymentMethodResponseDetails"] as! [String: Any]
            details["sdkFlow"] = "REGISTER"
            root["paymentMethodResponseDetails"] = details
        }
    }

    func testHistoricalAndIncompleteBootstrapsCannotSelectAWorkingNativeFlow() throws {
        for field in ["sdkBootstrapType", "providerIntentId", "sdkFlow", "sdkEnvironment", "expiresAtEpochSeconds", "clientConfiguration"] {
            try rejected { root in
                var details = root["paymentMethodResponseDetails"] as! [String: Any]
                details.removeValue(forKey: field); root["paymentMethodResponseDetails"] = details
            }
        }
        try rejected { $0.removeValue(forKey: "headlessPresentation") }
        try rejected { $0.removeValue(forKey: "paymentActions") }
        try rejected { $0["headlessPresentation"] = ["surface": "NATIVE_SDK", "protocol": "STRIPE_CRYPTO_ONRAMP", "version": 2] }
        try rejected { $0["paymentMethodType"] = "ACH" }
    }

    func testPublicKeyEnvironmentMerchantAndNetworkCannotBeBorrowedOrGuessed() throws {
        for key in ["sk_test_synthetic", "pk_live_synthetic", "pk_test_bad\n", "pk_test_"] {
            try rejectedConfiguration("publicKey", key)
        }
        for merchant in ["", "merchant.", "merchant..bad", "merchant.example\n"] {
            try rejectedConfiguration("merchantIdentifier", merchant)
        }
        for network in ["BASE", "ETH", "unknown", "base\n"] { try rejectedConfiguration("walletNetwork", network) }
        XCTAssertThrowsError(try StripeNativeOrder(order(), environment: .production))
        let production = try order { root in
            var details = root["paymentMethodResponseDetails"] as! [String: Any]
            details["sdkEnvironment"] = "PRODUCTION"
            var config = details["clientConfiguration"] as! [String: Any]
            config["publicKey"] = "pk_live_synthetic"; details["clientConfiguration"] = config
            root["paymentMethodResponseDetails"] = details
        }
        XCTAssertNoThrow(try StripeNativeOrder(production, environment: .production))
    }

    func testCardDoesNotNeedApplePayMerchantAndCannotCreateAWalletRequest() throws {
        let card = try order { root in
            root["paymentMethodType"] = "CREDIT_DEBIT_CARD"
            var details = root["paymentMethodResponseDetails"] as! [String: Any]
            var config = details["clientConfiguration"] as! [String: Any]
            config.removeValue(forKey: "merchantIdentifier"); details["clientConfiguration"] = config
            root["paymentMethodResponseDetails"] = details
        }
        let value = try StripeNativeOrder(card, environment: .sandbox)
        XCTAssertNil(value.merchantIdentifier)
        XCTAssertThrowsError(try value.paymentRequest())
    }

    func testRequiredOperationAndIdempotencyDeclarationsAreValidated() throws {
        for mutation in [false, true] {
            try rejected { root in
                var actions = root["paymentActions"] as! [String: Any]
                var operations = actions["operations"] as! [[String: Any]]
                if mutation { operations[0]["idempotencyKeyRequired"] = true }
                else { operations.removeFirst() }
                actions["operations"] = operations; root["paymentActions"] = actions
            }
        }
        try rejected { root in
            var actions = root["paymentActions"] as! [String: Any]
            actions["endpoint"] = "/crypto/order/headless/onramp/TEST_PROVIDER/other-order/actions"
            root["paymentActions"] = actions
        }
        try rejected { root in
            var actions = root["paymentActions"] as! [String: Any]
            actions["operations"] = (actions["operations"] as! [[String: Any]]).filter { $0["operation"] as? String != "PREPARE_CUSTOMER_AUTHORIZATION" }
            root["paymentActions"] = actions
        }
    }

    func testWalletRequestUsesTheBoundTotalAndRejectsCallerOverrides() throws {
        let value = try StripeNativeOrder(order(), environment: .sandbox)
        let request = try value.paymentRequest(MeldApplePayRequest(amount: 20, currencyCode: "USD", summaryItemLabel: "Buy crypto"))
        XCTAssertEqual(request.merchantIdentifier, "merchant.example.stripe")
        XCTAssertEqual(request.countryCode, "US")
        XCTAssertEqual(request.currencyCode, "USD")
        XCTAssertEqual(request.paymentSummaryItems.last?.amount, NSDecimalNumber(value: 20))
        XCTAssertEqual(request.paymentSummaryItems.last?.type, .final)
        XCTAssertEqual(Set(MeldApplePayAvailability.supportedNetworks),
                       Set(request.supportedNetworks).union(MercuryoApplePayAdapter.supportedNetworks),
                       "The generic Apple Pay preflight covers exactly the networks the SDK's own sheets accept")
        XCTAssertEqual(StripeNativeOrder.applePayNetworks, request.supportedNetworks, "Readiness asks for the sheet's networks")
        XCTAssertThrowsError(try value.paymentRequest(MeldApplePayRequest(amount: 30, currencyCode: "USD")))
        XCTAssertThrowsError(try value.paymentRequest(MeldApplePayRequest(amount: 20, currencyCode: "EUR")))
        XCTAssertThrowsError(try value.paymentRequest(MeldApplePayRequest(amount: 20, currencyCode: "USD", summaryItemLabel: "")))
    }

    func testMalformedRouteAndAmountCannotReachTheSdk() throws {
        for amount: Any in [true, 0, -1, 20.001, "20"] {
            try rejected { root in
                var payload = root["payload"] as! [String: Any]
                payload["sourceAmount"] = amount; root["payload"] = payload
            }
        }
        for field in ["sourceCurrencyCode", "countryCode", "destinationWalletAddress"] {
            try rejected { root in
                var payload = root["payload"] as! [String: Any]
                payload[field] = ""; root["payload"] = payload
            }
        }
    }

    func testVersionOneOrdersAreUsOnly() throws {
        let value = try StripeNativeOrder(order(), environment: .sandbox)
        XCTAssertEqual(value.region, .us)
        XCTAssertEqual(value.currency, "USD")
        try rejected { root in
            root["paymentMethodType"] = "CREDIT_DEBIT_CARD"
            root["payload"] = (root["payload"] as! [String: Any]).merging(["sourceCurrencyCode": "EUR", "countryCode": "DE"]) { $1 }
        }
    }

    func testVersionTwoAcceptsOnlyAnEuCardOrderInEuros() throws {
        let value = try StripeNativeOrder(euOrder(), environment: .sandbox)
        XCTAssertEqual(value.region, .eu(country: "DE"))
        XCTAssertEqual(value.currency, "EUR")
        XCTAssertNil(value.merchantIdentifier)
        XCTAssertThrowsError(try value.paymentRequest())
        XCTAssertNoThrow(try StripeNativeOrder(euOrder(currency: "EUR", country: "IE"), environment: .sandbox))
        for (currency, country) in [("USD", "DE"), ("EUR", "US"), ("USD", "US"), ("GBP", "GB"), ("EUR", "de"), ("EUR", "DEU"), ("EUR", "")] {
            XCTAssertThrowsError(try StripeNativeOrder(euOrder(currency: currency, country: country), environment: .sandbox), "\(currency) \(country)")
        }
        XCTAssertThrowsError(try StripeNativeOrder(euOrder(method: "APPLE_PAY"), environment: .sandbox))
        XCTAssertThrowsError(try StripeNativeOrder(euOrder(version: 3), environment: .sandbox))
    }

    func testCheckoutCallbackPairsAreDistinctWhileOneInvocationCanBeReused() {
        let first = StripeCheckoutInvocation(), second = StripeCheckoutInvocation()
        XCTAssertNotEqual(first.callbackID, second.callbackID)
        XCTAssertNotEqual(first.idempotencyKey, second.idempotencyKey)
        XCTAssertEqual(first.fields["callbackInvocationId"] as? String, first.callbackID.uuidString.lowercased())
        XCTAssertEqual(first.fields.count, 1)
        XCTAssertFalse(first.description.contains(first.callbackID.uuidString))
    }

    private func rejectedConfiguration(_ field: String, _ value: Any) throws {
        try rejected { root in
            var details = root["paymentMethodResponseDetails"] as! [String: Any]
            var config = details["clientConfiguration"] as! [String: Any]
            config[field] = value; details["clientConfiguration"] = config
            root["paymentMethodResponseDetails"] = details
        }
    }

    private func rejected(_ change: (inout [String: Any]) -> Void) throws {
        XCTAssertThrowsError(try StripeNativeOrder(order(change), environment: .sandbox))
    }

    private func euOrder(method: String = "CREDIT_DEBIT_CARD", version: Int = 2, currency: String = "EUR",
                         country: String = "DE") throws -> MeldOrder {
        try order { root in
            root["paymentMethodType"] = method
            root["headlessPresentation"] = ["surface": "NATIVE_SDK", "protocol": "STRIPE_CRYPTO_ONRAMP", "version": version]
            root["payload"] = (root["payload"] as! [String: Any]).merging(["sourceCurrencyCode": currency, "countryCode": country]) { $1 }
            if method == "CREDIT_DEBIT_CARD" {
                var details = root["paymentMethodResponseDetails"] as! [String: Any]
                var config = details["clientConfiguration"] as! [String: Any]
                config.removeValue(forKey: "merchantIdentifier"); config["walletNetwork"] = "ethereum"
                details["clientConfiguration"] = config; root["paymentMethodResponseDetails"] = details
            }
        }
    }

    private func order(_ change: (inout [String: Any]) -> Void = { _ in }) throws -> MeldOrder {
        var value: [String: Any] = [
            "id": "test-order", "paymentMethodType": "APPLE_PAY",
            "headlessPresentation": ["surface": "NATIVE_SDK", "protocol": "STRIPE_CRYPTO_ONRAMP", "version": 1],
            "payload": ["serviceProvider": "TEST_PROVIDER", "sourceAmount": 20, "sourceCurrencyCode": "USD",
                        "countryCode": "US", "destinationWalletAddress": "wallet-synthetic"],
            "paymentMethodResponseDetails": ["sdkBootstrapType": "STRIPE_CRYPTO_ONRAMP", "providerIntentId": "lai_synthetic",
                                             "sdkFlow": "AUTHORIZE", "sdkEnvironment": "SANDBOX", "expiresAtEpochSeconds": 1_900_000_000,
                                             "continuationToken": "synthetic-bearer",
                                             "clientConfiguration": ["publicKey": "pk_test_synthetic", "walletNetwork": "base",
                                                                     "merchantIdentifier": "merchant.example.stripe"]],
            "paymentActions": ["version": 1, "endpoint": "/crypto/order/headless/onramp/TEST_PROVIDER/test-order/actions",
                               "bearerTokenPointer": "/paymentMethodResponseDetails/continuationToken",
                               "operations": ["READ_SUBMISSION", "READ_CUSTOMER_STATUS", "READ_LIMITS",
                                              "COMPLETE_CUSTOMER_LINK", "CREATE_CUSTOMER_AUTH_TOKEN", "PREPARE_CUSTOMER_AUTHORIZATION", "CREATE_PAYMENT_SESSION",
                                              "CONFIRM_PAYMENT", "REFRESH_QUOTE"].enumerated().map {
                                                  ["operation": $0.element, "idempotencyKeyRequired": $0.offset >= 3] as [String: Any]
                                              }],
        ]
        change(&value)
        return try MeldOrder.from(jsonData: JSONSerialization.data(withJSONObject: value))
    }
}
