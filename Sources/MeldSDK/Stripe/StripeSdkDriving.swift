import Foundation
import PassKit
import UIKit

/// Transient identity input. Deliberately not Codable or part of a public callback or attempt record.
struct StripeIdentityInput: CustomStringConvertible {
    var firstName: String?
    var lastName: String?
    var idNumber: String?
    var birthDay: Int?
    var birthMonth: Int?
    var birthYear: Int?
    var address: StripeAddressInput?
    var description: String { "StripeIdentityInput[REDACTED]" }
}

struct StripeAddressInput: CustomStringConvertible {
    let line1: String
    let line2: String?
    let city: String
    let state: String
    let postalCode: String
    let country: String
    var description: String { "StripeAddressInput[REDACTED]" }
}

/// What an address input hands to Stripe; only an EU address may leave out its state or county.
protocol StripeAddressFields {
    var line1: String { get }
    var line2: String? { get }
    var city: String { get }
    var subdivision: String? { get }
    var postalCode: String { get }
    var country: String { get }
}

extension StripeAddressInput: StripeAddressFields { var subdivision: String? { state } }
extension StripeEuAddressInput: StripeAddressFields { var subdivision: String? { state } }

/// Transient EU identity input. It has no ID number: Stripe collects EU national identifiers separately.
struct StripeEuIdentityInput: CustomStringConvertible {
    var firstName: String?
    var lastName: String?
    var birthDay: Int?
    var birthMonth: Int?
    var birthYear: Int?
    var address: StripeEuAddressInput?
    var nationalities: [String]?
    var birthCity: String?
    var birthCountry: String?
    var description: String { "StripeEuIdentityInput[REDACTED]" }
}

struct StripeEuAddressInput: CustomStringConvertible {
    let line1: String
    let line2: String?
    let city: String
    let state: String?
    let postalCode: String
    let country: String
    var description: String { "StripeEuAddressInput[REDACTED]" }
}

/// Identifier types that can replace a missing set, such as a Maltese passport for the national ID card.
struct StripeIdentifierAlternative: Equatable {
    let original: [String]
    let alternative: [String]
}

/// Stripe's EU identifier requirements, or what is left after a submission. Types are Stripe's raw values.
struct StripeIdentifierRequirements: Equatable, CustomStringConvertible {
    let completed: Bool
    let identifiers: [String]
    let alternatives: [StripeIdentifierAlternative]
    let invalidIdentifiers: [String]
    var description: String { "StripeIdentifierRequirements[REDACTED]" }
}

/// Identifier values by Stripe type. Transient, like the identity input.
struct StripeIdentifierSubmission: CustomStringConvertible {
    let values: [String: String]
    var description: String { "StripeIdentifierSubmission[REDACTED]" }
}

enum StripeKycConfirmation { case confirmed, updateAddress }

/// Provider SDK operations only. Meld HTTP, forms, attempt storage and event policy stay outside.
@MainActor
protocol StripeSdkDriving: AnyObject {
    func hasAccount(email: String) async throws -> Bool
    func register(email: String, name: String?, phone: String, country: String) async throws
    func authorize(intent: String, from presenter: UIViewController) async throws -> String
    func authenticate(secret: String) async throws
    func attachIdentity(_ input: StripeIdentityInput) async throws
    func attachEuIdentity(_ input: StripeEuIdentityInput) async throws
    func missingIdentifiers() async throws -> StripeIdentifierRequirements
    func submitIdentifiers(_ submission: StripeIdentifierSubmission) async throws -> StripeIdentifierRequirements
    func attestUser(from presenter: UIViewController) async throws
    func verifyIdentity(from presenter: UIViewController) async throws
    func confirmIdentity(address: StripeAddressInput?, from presenter: UIViewController) async throws -> StripeKycConfirmation
    func registerWallet(address: String, network: String) async throws
    func collectPayment(request: PKPaymentRequest?, from presenter: UIViewController) async throws
    func createPaymentToken() async throws -> String
    func checkout(session: String, from presenter: UIViewController,
                  secret: @escaping @MainActor (String) async throws -> String) async throws
    func logOut() async throws
}
