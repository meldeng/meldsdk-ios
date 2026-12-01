import UIKit

/// EU form values live only until the corresponding SDK call. Country pickers yield ISO alpha-2 codes,
/// nationalities as a comma-separated list.
enum StripeEuFormField: String, CaseIterable {
    case name, phone, firstName, lastName, birthday, line1, line2, city, state, county, postalCode, birthCity, birthCountry,
         nationalities

    var label: String {
        switch self {
        case .name: return "Full name"
        case .phone: return "Mobile number, with country code"
        case .firstName: return "First name"
        case .lastName: return "Last name"
        case .birthday: return "Date of birth (YYYY-MM-DD)"
        case .line1: return "Street address"
        case .line2: return "Apartment or suite (optional)"
        case .city: return "City"
        case .state: return "State or region (optional)"
        case .county: return "County"
        case .postalCode: return "Postal code"
        case .birthCity: return "City of birth"
        case .birthCountry: return "Country of birth"
        case .nationalities: return "Nationalities"
        }
    }

    /// What the customer typed, in the form Stripe takes. A phone number keeps only a leading + and its digits.
    func normalized(_ text: String) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        switch self {
        case .phone: return trimmed.hasPrefix("+") ? "+" + trimmed.filter(\.isNumber) : trimmed
        case .postalCode, .birthCountry, .nationalities: return trimmed.uppercased()
        default: return trimmed
        }
    }

    func valid(_ text: String) -> Bool {
        if (self == .line2 || self == .state) && text.isEmpty { return true }
        guard StripeNativeValue.text(text, limit: 255) != nil else { return false }
        switch self {
        case .phone: return StripeNativeValue.matches(text, "\\+[1-9][0-9]{7,14}")
        case .birthday: return StripeFormField.birthDate(text) != nil
        case .postalCode: return StripeNativeValue.matches(text, "[A-Za-z0-9](?:[A-Za-z0-9 -]{0,14}[A-Za-z0-9])?")
        case .birthCountry: return StripeNativeValue.matches(text, "[A-Z]{2}")
        case .nationalities:
            let codes = text.split(separator: ",", omittingEmptySubsequences: false).map(String.init)
            return codes.count <= 10 && Set(codes).count == codes.count && codes.allSatisfy { StripeNativeValue.matches($0, "[A-Z]{2}") }
        default: return true
        }
    }
}
