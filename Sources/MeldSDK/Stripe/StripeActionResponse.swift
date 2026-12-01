import Foundation

/// The adapter interprets normalized actions; shared HTTP transport does not interpret SDK secrets.
struct StripeActionResponse: CustomStringConvertible {
    let status: String
    let next: String
    let session: String?
    enum Authentication: String { case bootstrap = "BOOTSTRAP", restore = "RESTORE", reauthorize = "REAUTHORIZE" }
    private let authentication: Authentication?
    private let intent: String?
    private let secret: String?
    private let expiresAt: Date?
    let missingFields: [String]
    let highestVerifiedTier: String?
    /// Each tier's status ("L0" → "REJECTED"). Optional detail: an unreadable entry is left out, never rejected.
    let tierStatuses: [String: String]
    /// The reason codes on the rejected tiers, deduplicated. Only payment-domain's StripeVerificationError values are
    /// kept, so nothing else (and no customer data) reaches MeldError.detail.
    let rejectionErrors: [String]
    let prefill: StripePrefill?
    private let hasCustomer: Bool
    private let region: StripeOrderRegion
    var description: String { "StripeActionResponse[REDACTED]" }

    /// Only an EU order's responses may carry the EU steps and fields; the envelope is version 1 for every order.
    init(_ value: [String: Any], region: StripeOrderRegion = .us) throws {
        let eu = region != .us
        guard PaymentActionJSON.integer(value["version"]) == 1,
              let status = value["status"] as? String, Self.statuses.contains(status),
              let next = value["nextStep"] as? String, Self.steps.contains(next) || (eu && Self.euSteps.contains(next))
        else { throw StripeNativeError.invalidResponse }
        self.status = status; self.next = next; self.region = region
        if let raw = value["sdk"] {
            guard let sdk = raw as? [String: Any] else { throw StripeNativeError.invalidResponse }
            if let raw = sdk["authenticationState"] {
                guard let raw = raw as? String, let parsed = Authentication(rawValue: raw)
                else { throw StripeNativeError.invalidResponse }
                authentication = parsed
            } else { authentication = nil }
            if let raw = sdk["authorizationHandle"] {
                guard let parsed = StripeNativeValue.identifier(raw, prefix: "lai_")
                else { throw StripeNativeError.invalidResponse }
                intent = parsed
            } else { intent = nil }
            if let raw = sdk["sessionHandle"] {
                guard let parsed = StripeNativeValue.identifier(raw, prefix: "cos_") else { throw StripeNativeError.invalidResponse }
                session = parsed
            } else { session = nil }
            if let raw = sdk["clientSecret"] {
                guard let parsed = StripeNativeValue.text(raw, limit: 4096) else { throw StripeNativeError.invalidResponse }
                secret = parsed
            } else { secret = nil }
            if let raw = sdk["expiresAt"] {
                guard let raw = raw as? String, let date = Self.date(raw) else { throw StripeNativeError.invalidResponse }
                expiresAt = date
            } else { expiresAt = nil }
            prefill = sdk["prefill"].flatMap { StripePrefill($0, region: region) }
        } else { session = nil; secret = nil; expiresAt = nil; authentication = nil; intent = nil; prefill = nil }
        if let raw = value["customer"] {
            guard let customer = raw as? [String: Any], let fields = customer["missingFields"] as? [String],
                  fields.allSatisfy({ Self.fields.contains($0) || (eu && Self.euFields.contains($0)) }),
                  Set(fields).count == fields.count
            else { throw StripeNativeError.invalidResponse }
            missingFields = fields
            highestVerifiedTier = customer["highestVerifiedTier"] as? String
            tierStatuses = Dictionary((customer["tiers"] as? [Any] ?? []).compactMap { entry -> (String, String)? in
                guard let tier = entry as? [String: Any], let name = tier["tier"] as? String,
                      let status = tier["status"] as? String else { return nil }
                return (name, status)
            }, uniquingKeysWith: { first, _ in first })
            rejectionErrors = Self.rejectionErrors(customer["tiers"])
            hasCustomer = true
        } else { missingFields = []; highestVerifiedTier = nil; tierStatuses = [:]; rejectionErrors = []; hasCustomer = false }
        if next == "SDK_REGISTER_CUSTOMER", value["sdk"] != nil {
            throw StripeNativeError.invalidResponse
        }
    }

    func validateCustomerAction(requiresDetails: Bool) throws {
        guard !requiresDetails || hasCustomer,
              session == nil, secret == nil, expiresAt == nil, intent == nil, authentication == nil
        else { throw StripeNativeError.invalidResponse }
        switch (status, next) {
        case ("VERIFIED", "CREATE_PAYMENT_SESSION"), ("VERIFIED", "REFRESH_QUOTE"), ("VERIFIED", "NONE"),
             ("NOT_STARTED", "SDK_COLLECT_KYC"), ("REJECTED", "SDK_COLLECT_KYC"),
             ("NOT_STARTED", "SDK_VERIFY_IDENTITY"), ("REJECTED", "SDK_VERIFY_IDENTITY"),
             ("PENDING", "RETRY"), ("NOT_AVAILABLE", "REGION_NOT_SUPPORTED"): return
        case ("PENDING", "SDK_COLLECT_IDENTIFIERS") where region != .us, ("PENDING", "SDK_ACCEPT_ATTESTATION") where region != .us,
             ("REJECTED", "NONE") where region != .us: return
        default: throw StripeNativeError.invalidResponse
        }
    }

    func authenticationSecret(now: Date = Date()) throws -> String {
        guard status == "READY", next == "SDK_AUTHORIZE", session == nil, intent == nil, authentication == nil,
              let secret, let expiresAt, expiresAt > now else { throw StripeNativeError.invalidResponse }
        return secret
    }

    func authorizationIntent(now: Date = Date()) throws -> String {
        guard status == "READY", next == "SDK_AUTHORIZE", authentication == .reauthorize,
              session == nil, secret == nil, let intent, let expiresAt, expiresAt > now
        else { throw StripeNativeError.invalidResponse }
        return intent
    }

    func requiresRegistration() throws -> Bool {
        guard next == "SDK_REGISTER_CUSTOMER" else { return false }
        guard status == "NOT_STARTED", session == nil, secret == nil, expiresAt == nil,
              intent == nil, authentication == nil, !hasCustomer
        else { throw StripeNativeError.invalidResponse }
        return true
    }

    func checkoutSecret(session expected: String, now: Date = Date()) throws -> String {
        guard session == expected, intent == nil, authentication == nil,
              let secret, expiresAt.map({ $0 > now }) ?? true,
              ["REQUIRES_PAYMENT", "QUOTE_READY", "FULFILLMENT_PROCESSING", "FULFILLMENT_COMPLETE", "SUCCEEDED"].contains(status),
              ["CONFIRM_PAYMENT", "NONE", "COMPLETE"].contains(next)
        else { throw StripeNativeError.invalidResponse }
        return secret
    }

    enum Submission: Equatable {
        case notStarted(Authentication), resumeSession(String, Authentication), inProgress, submitted, completed, failed, expired, unknown
    }

    func submission() throws -> Submission {
        guard secret == nil, expiresAt == nil, intent == nil else { throw StripeNativeError.invalidResponse }
        switch (status, next) {
        case ("READY", "REFRESH_QUOTE"):
            guard let session, let authentication, authentication != .bootstrap else { throw StripeNativeError.invalidResponse }
            return .resumeSession(session, authentication)
        case ("NOT_STARTED", "NONE") where session == nil:
            guard let authentication else { throw StripeNativeError.invalidResponse }; return .notStarted(authentication)
        default: break
        }
        guard authentication == nil else { throw StripeNativeError.invalidResponse }
        switch (status, next) {
        case ("IN_PROGRESS", "WAIT_FOR_PROVIDER") where session == nil: return .inProgress
        case ("SUBMITTED", "WAIT_FOR_PAYMENT") where session == nil: return .submitted
        case ("SUCCEEDED", "COMPLETE") where session == nil: return .completed
        case ("FAILED", "NONE") where session == nil: return .failed
        case ("REJECTED", "NONE") where session == nil: return .failed
        case ("EXPIRED", "NONE") where session == nil: return .expired
        case ("UNKNOWN", "WAIT_FOR_PROVIDER") where session == nil: return .unknown
        default: throw StripeNativeError.invalidResponse
        }
    }

    private static func date(_ value: String) -> Date? {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let parsed = formatter.date(from: value) { return parsed }
        formatter.formatOptions = [.withInternetDateTime]
        return formatter.date(from: value)
    }

    /// payment-domain `StripeContinuation.StripeVerificationError`.
    private static let verificationErrors: Set<String> = ["ID_DOCUMENT_VERIFICATION_FAILED", "MAX_VERIFICATION_ATTEMPTS_REACHED", "UNKNOWN"]

    private static func rejectionErrors(_ raw: Any?) -> [String] {
        var seen = Set<String>()
        return (raw as? [Any] ?? []).flatMap { entry -> [String] in
            guard let tier = entry as? [String: Any], tier["status"] as? String == "REJECTED" else { return [] }
            return (tier["errors"] as? [Any] ?? []).compactMap { $0 as? String }
        }.filter { Self.verificationErrors.contains($0) && seen.insert($0).inserted }
    }

    private static let statuses: Set<String> = ["READY", "NOT_STARTED", "PENDING", "AUTHORIZED", "VERIFIED", "REJECTED",
        "NOT_AVAILABLE", "UNKNOWN", "REQUIRES_PAYMENT", "QUOTE_READY", "FULFILLMENT_PROCESSING", "FULFILLMENT_COMPLETE",
        "SUCCEEDED", "FAILED", "SUBMITTED", "IN_PROGRESS", "EXPIRED"]
    private static let steps: Set<String> = ["NONE", "SDK_REGISTER_CUSTOMER", "SDK_AUTHORIZE", "SDK_REAUTHORIZE", "SDK_COLLECT_KYC",
        "SDK_VERIFY_IDENTITY", "SDK_REGISTER_WALLET", "SDK_COLLECT_PAYMENT_METHOD", "CREATE_PAYMENT_SESSION",
        "REFRESH_QUOTE", "CONFIRM_PAYMENT", "RETRY", "COMPLETE", "REGION_NOT_SUPPORTED", "START_NEW_ORDER",
        "WAIT_FOR_PAYMENT", "WAIT_FOR_PROVIDER", "UNKNOWN"]
    private static let fields: Set<String> = ["FIRST_NAME", "LAST_NAME", "DATE_OF_BIRTH", "ID_NUMBER", "ADDRESS_LINE_1",
        "ADDRESS_CITY", "ADDRESS_STATE", "ADDRESS_POSTAL_CODE", "ADDRESS_COUNTRY", "ID_DOCUMENT", "SELFIE"]
    private static let euSteps: Set<String> = ["SDK_COLLECT_IDENTIFIERS", "SDK_ACCEPT_ATTESTATION"]
    private static let euFields: Set<String> = ["NATIONALITIES", "BIRTH_CITY", "BIRTH_COUNTRY"]
}
