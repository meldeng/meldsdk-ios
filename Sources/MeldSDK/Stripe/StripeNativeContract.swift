import CoreFoundation
import Foundation
import PassKit
import StripeCore

enum StripeNativeError: Error {
    case invalidOrder, invalidResponse, unavailable, busy, cancelled, authorizationRequired, actionRequired
    /// A Stripe SDK failure as its error domain, code and Stripe error code; never its message or user info.
    case provider(String)
}

/// Where Stripe runs the order's KYC. Presentation version 1 is always the US; version 2 is an EU card order.
enum StripeOrderRegion: Equatable {
    case us
    case eu(country: String)

    var country: String {
        switch self {
        case .us: return "US"
        case let .eu(country): return country
        }
    }
}

/// Validated inputs for the native adapter. Descriptions never expose customer or SDK credentials.
struct StripeNativeOrder: CustomStringConvertible {
    let id: String
    let method: String
    let intent: String?
    let flow: String
    let expiresAt: Date
    let publicKey: String
    let walletNetwork: String
    let walletAddress: String
    let merchantIdentifier: String?
    let amount: Decimal
    let currency: String
    let region: StripeOrderRegion
    let actions: PaymentActionDescriptor
    var description: String { "StripeNativeOrder[REDACTED]" }

    init(_ order: MeldOrder, environment: MeldEnvironment) throws {
        guard let presentation = order.headlessPresentation,
              presentation.surface == "NATIVE_SDK", presentation.protocolName == "STRIPE_CRYPTO_ONRAMP",
              presentation.version == 1 || presentation.version == 2,
              let id = StripeNativeValue.text(order.id, limit: 64),
              let method = order.paymentMethodType, ["APPLE_PAY", "CREDIT_DEBIT_CARD"].contains(method),
              let details = order.paymentMethodResponseDetails?.raw,
              details["sdkBootstrapType"] as? String == "STRIPE_CRYPTO_ONRAMP",
              let flow = details["sdkFlow"] as? String, ["REGISTER", "AUTHORIZE", "SEAMLESS"].contains(flow),
              let expiry = PaymentActionJSON.integer(details["expiresAtEpochSeconds"]), expiry > 0,
              let sdkEnvironment = details["sdkEnvironment"] as? String,
              ["SANDBOX", "DEVELOPMENT", "PRODUCTION"].contains(sdkEnvironment),
              (environment == .production) == (sdkEnvironment == "PRODUCTION"),
              let configuration = details["clientConfiguration"] as? [String: Any],
              let publicKey = StripeNativeValue.text(configuration["publicKey"], limit: 255),
              StripeNativeValue.matches(publicKey, "pk_\(sdkEnvironment == "PRODUCTION" ? "live" : "test")_[A-Za-z0-9]+"),
              let network = configuration["walletNetwork"] as? String, Self.networks.contains(network),
              let payload = order.raw["payload"] as? [String: Any],
              let currency = payload["sourceCurrencyCode"] as? String, let country = payload["countryCode"] as? String,
              let region = Self.region(version: presentation.version, method: method, currency: currency, country: country),
              let wallet = StripeNativeValue.text(payload["destinationWalletAddress"], limit: 255),
              let amount = StripeNativeValue.amount(payload["sourceAmount"])
        else { throw StripeNativeError.invalidOrder }
        let merchant: String?
        if method == "APPLE_PAY" {
            guard let value = StripeNativeValue.text(configuration["merchantIdentifier"], limit: 255),
                  StripeNativeValue.matches(value, "merchant\\.[A-Za-z0-9](?:[A-Za-z0-9-]*[A-Za-z0-9])?(?:\\.[A-Za-z0-9](?:[A-Za-z0-9-]*[A-Za-z0-9])?)*")
            else { throw StripeNativeError.invalidOrder }
            merchant = value
        } else { merchant = nil }
        let actions = try PaymentActionDescriptor(order: order, environment: environment)
        let intent = StripeNativeValue.identifier(details["providerIntentId"], prefix: "lai_")
        if flow == "REGISTER" {
            guard details["providerIntentId"] == nil || details["providerIntentId"] is NSNull
            else { throw StripeNativeError.invalidOrder }
        } else {
            guard intent != nil else { throw StripeNativeError.invalidOrder }
        }
        let required = ["READ_SUBMISSION": false, "READ_CUSTOMER_STATUS": false, "READ_LIMITS": false,
                        "COMPLETE_CUSTOMER_LINK": true, "CREATE_CUSTOMER_AUTH_TOKEN": true,
                        "PREPARE_CUSTOMER_AUTHORIZATION": true,
                        "CREATE_PAYMENT_SESSION": true, "CONFIRM_PAYMENT": true, "REFRESH_QUOTE": true]
        guard required.allSatisfy({ actions.operations[$0.key] == $0.value }) else { throw StripeNativeError.invalidOrder }
        self.id = id; self.method = method; self.intent = intent; self.flow = flow
        expiresAt = Date(timeIntervalSince1970: TimeInterval(expiry))
        self.publicKey = publicKey; walletNetwork = network; walletAddress = wallet
        merchantIdentifier = merchant; self.amount = amount; self.currency = currency; self.region = region
        self.actions = actions
    }

    private static func region(version: Int, method: String, currency: String, country: String) -> StripeOrderRegion? {
        switch version {
        case 1:
            return currency == "USD" && country == "US" ? .us : nil
        case 2:
            guard method == "CREDIT_DEBIT_CARD", currency == "EUR", country != "US",
                  StripeNativeValue.matches(country, "[A-Z]{2}") else { return nil }
            return .eu(country: country)
        default:
            return nil
        }
    }

    /// The networks `paymentRequest` asks for: Stripe's, plus any the host app enabled through `StripeAPI`.
    static var applePayNetworks: [PKPaymentNetwork] {
        StripeAPI.paymentRequest(withMerchantIdentifier: "merchant.io.meld", country: "US", currency: "USD").supportedNetworks
    }

    /// This request represents the order's fee-inclusive total, already bound on the server.
    func paymentRequest(_ input: MeldApplePayRequest? = nil) throws -> PKPaymentRequest {
        guard method == "APPLE_PAY", let merchantIdentifier,
              input == nil || (input?.amount == amount && input?.currencyCode == "USD")
        else { throw StripeNativeError.invalidOrder }
        let label = input?.summaryItemLabel ?? "Crypto purchase"
        guard StripeNativeValue.text(label, limit: 128) != nil else { throw StripeNativeError.invalidOrder }
        let request = StripeAPI.paymentRequest(withMerchantIdentifier: merchantIdentifier, country: "US", currency: "USD")
        request.requiredBillingContactFields = [.name, .postalAddress]
        request.requiredShippingContactFields = [.emailAddress]
        request.paymentSummaryItems = [PKPaymentSummaryItem(label: label, amount: NSDecimalNumber(decimal: amount))]
        return request
    }

    private static let networks: Set<String> = ["bitcoin", "ethereum", "solana", "polygon", "stellar", "avalanche",
                                               "base", "aptos", "optimism", "worldchain", "xrpl", "sui", "arbitrum", "tempo"]
}

enum StripeNativeValue {
    static func text(_ value: Any?, limit: Int) -> String? {
        guard let text = value as? String, !text.isEmpty, text.utf8.count <= limit,
              text.unicodeScalars.allSatisfy({ !CharacterSet.controlCharacters.contains($0) }),
              text.trimmingCharacters(in: .whitespacesAndNewlines) == text else { return nil }
        return text
    }

    static func matches(_ text: String, _ pattern: String) -> Bool {
        text.range(of: "\\A(?:" + pattern + ")\\z", options: .regularExpression) != nil
    }

    static func identifier(_ value: Any?, prefix: String) -> String? {
        guard let text = text(value, limit: 255), matches(text, prefix + "[A-Za-z0-9_]+") else { return nil }
        return text
    }

    static func amount(_ value: Any?) -> Decimal? {
        guard let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID(),
              number.doubleValue.isFinite,
              let decimal = Decimal(string: number.stringValue, locale: Locale(identifier: "en_US_POSIX")),
              decimal > 0 else { return nil }
        var original = decimal, rounded = Decimal()
        NSDecimalRound(&rounded, &original, 2, .plain)
        return rounded == decimal ? decimal : nil
    }
}

/// One actual SDK checkout callback owns one pair. A transport retry must reuse this value.
struct StripeCheckoutInvocation: CustomStringConvertible {
    let callbackID = UUID()
    let idempotencyKey = UUID()
    var fields: [String: Any] { ["callbackInvocationId": callbackID.uuidString.lowercased()] }
    var description: String { "StripeCheckoutInvocation[REDACTED]" }
}
