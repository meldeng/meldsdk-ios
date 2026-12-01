import Foundation

/// Customer data Meld already holds. The flow submits it instead of asking; the SSN comes only for a US KYC TIN.
/// An EU order reads its own identity shape, with an address in the order's country, and never an SSN.
///
/// Optional data: a field this SDK cannot use is dropped and asked for instead, and only an unusable
/// email (the one Meld authorizes with Link) drops the whole prefill. Neither invalidates the response.
struct StripePrefill: CustomStringConvertible {
    let email: String
    let phone: String?
    let fullName: String?
    let identity: StripeIdentityInput?
    let euIdentity: StripeEuIdentityInput?
    var description: String { "StripePrefill[REDACTED]" }

    init?(_ raw: Any, region: StripeOrderRegion = .us) {
        guard let value = raw as? [String: Any], let email = value["email"] as? String, StripeFormField.email.valid(email)
        else { return nil }
        self.email = email
        phone = Self.text(value["phone"], .phone)
        fullName = Self.text(value["fullName"], .name)
        switch region {
        case .us:
            identity = value["identity"].flatMap(Self.identity); euIdentity = nil
        case let .eu(country):
            identity = nil; euIdentity = value["identity"].flatMap { Self.euIdentity($0, country: country) }
        }
    }

    private static func euIdentity(_ raw: Any, country: String) -> StripeEuIdentityInput? {
        guard let value = raw as? [String: Any] else { return nil }
        var identity = StripeEuIdentityInput()
        identity.firstName = euText(value["firstName"], .firstName)
        identity.lastName = euText(value["lastName"], .lastName)
        if let raw = value["dateOfBirth"] as? String, let birthday = StripeFormField.birthDate(raw) {
            identity.birthDay = birthday.day; identity.birthMonth = birthday.month; identity.birthYear = birthday.year
        }
        identity.address = value["address"].flatMap { euAddress($0, country: country) }
        if let codes = value["nationalities"] as? [String], !codes.isEmpty,
           StripeEuFormField.nationalities.valid(codes.joined(separator: ",")) { identity.nationalities = codes }
        identity.birthCity = euText(value["birthCity"], .birthCity)
        identity.birthCountry = euText(value["birthCountry"], .birthCountry)
        let empty = identity.firstName == nil && identity.lastName == nil && identity.birthYear == nil && identity.address == nil
            && identity.nationalities == nil && identity.birthCity == nil && identity.birthCountry == nil
        return empty ? nil : identity
    }

    /// Ireland's address needs its county; other EU addresses take an optional state.
    private static func euAddress(_ raw: Any, country: String) -> StripeEuAddressInput? {
        guard let value = raw as? [String: Any], value["country"] as? String == country,
              let line1 = euText(value["line1"], .line1), let city = euText(value["city"], .city),
              let postalCode = euText(value["postalCode"], .postalCode)
        else { return nil }
        let line2 = value["line2"] == nil ? nil : euText(value["line2"], .line2)
        if value["line2"] != nil, line2 == nil { return nil }
        let state = value["state"] == nil ? nil : euText(value["state"], country == "IE" ? .county : .state)
        if value["state"] != nil, state == nil { return nil }
        if country == "IE", state == nil { return nil }
        return StripeEuAddressInput(line1: line1, line2: line2, city: city, state: state, postalCode: postalCode, country: country)
    }

    private static func euText(_ raw: Any?, _ field: StripeEuFormField) -> String? {
        guard let text = raw as? String, !text.isEmpty, field.valid(text) else { return nil }
        return text
    }

    private static func identity(_ raw: Any) -> StripeIdentityInput? {
        guard let value = raw as? [String: Any] else { return nil }
        var identity = StripeIdentityInput()
        identity.firstName = text(value["firstName"], .firstName)
        identity.lastName = text(value["lastName"], .lastName)
        if let raw = value["dateOfBirth"] as? String, let birthday = StripeFormField.birthDate(raw) {
            identity.birthDay = birthday.day; identity.birthMonth = birthday.month; identity.birthYear = birthday.year
        }
        identity.address = value["address"].flatMap(address)
        if let ssn = value["ssn"] as? String, StripeNativeValue.matches(ssn, "[0-9]{9}") { identity.idNumber = ssn }
        let empty = identity.firstName == nil && identity.lastName == nil && identity.birthYear == nil && identity.address == nil
            && identity.idNumber == nil
        return empty ? nil : identity
    }

    private static func address(_ raw: Any) -> StripeAddressInput? {
        guard let value = raw as? [String: Any], value["country"] as? String == "US",
              let line1 = text(value["line1"], .line1), let city = text(value["city"], .city),
              let state = text(value["state"], .state), let postalCode = text(value["postalCode"], .postalCode)
        else { return nil }
        let line2 = value["line2"] == nil ? nil : text(value["line2"], .line2)
        if value["line2"] != nil, line2 == nil { return nil }
        return StripeAddressInput(line1: line1, line2: line2, city: city, state: state.uppercased(), postalCode: postalCode, country: "US")
    }

    private static func text(_ raw: Any?, _ field: StripeFormField) -> String? {
        guard let text = raw as? String, !text.isEmpty, field.valid(text) else { return nil }
        return text
    }
}
