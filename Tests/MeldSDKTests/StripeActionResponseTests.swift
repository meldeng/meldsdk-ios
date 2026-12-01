import XCTest
@testable import MeldSDK

final class StripeActionResponseTests: XCTestCase {
    func testLinkCompletionUsesCustomerVerificationStatesAndStatusReadsRequireDetails() throws {
        for (status, next) in [("VERIFIED", "CREATE_PAYMENT_SESSION"), ("PENDING", "RETRY"),
                               ("NOT_STARTED", "SDK_COLLECT_KYC"), ("REJECTED", "SDK_VERIFY_IDENTITY")] {
            var json: [String: Any] = ["version": 1, "status": status, "nextStep": next]
            XCTAssertNoThrow(try StripeActionResponse(json).validateCustomerAction(requiresDetails: false))
            XCTAssertThrowsError(try StripeActionResponse(json).validateCustomerAction(requiresDetails: true))
            json["customer"] = ["missingFields": []]
            XCTAssertNoThrow(try StripeActionResponse(json).validateCustomerAction(requiresDetails: true))
            json["sdk"] = ["clientSecret": "synthetic-unexpected"]
            XCTAssertThrowsError(try StripeActionResponse(json).validateCustomerAction(requiresDetails: true))
        }
        XCTAssertThrowsError(try StripeActionResponse(["version": 1, "status": "AUTHORIZED", "nextStep": "CREATE_PAYMENT_SESSION"])
            .validateCustomerAction(requiresDetails: false))
        XCTAssertThrowsError(try StripeActionResponse(["version": 1, "status": "VERIFIED", "nextStep": "SDK_COLLECT_KYC"])
            .validateCustomerAction(requiresDetails: false))
    }

    func testRejectionErrorsComeOnlyFromRejectedTiersAndOnlyAsCodes() throws {
        let response = try StripeActionResponse(["version": 1, "status": "REJECTED", "nextStep": "SDK_COLLECT_KYC", "customer": [
            "missingFields": [], "tiers": [
                ["tier": "L0", "status": "REJECTED", "errors": ["ID_DOCUMENT_VERIFICATION_FAILED", 7, "Ada Lovelace lives at 1 Main St",
                                                                 "19900101", "601230102", "ADA_LOVELACE", "ada.lovelace@example.test"]],
                ["tier": "L1", "status": "PENDING", "errors": ["UNKNOWN"]],
                ["tier": "L2", "status": "REJECTED", "errors": ["ID_DOCUMENT_VERIFICATION_FAILED", "MAX_VERIFICATION_ATTEMPTS_REACHED"]]]]])
        XCTAssertEqual(response.rejectionErrors, ["ID_DOCUMENT_VERIFICATION_FAILED", "MAX_VERIFICATION_ATTEMPTS_REACHED"])
    }

    func testAnUnreadableTierEntryKeepsTheOtherTierStatuses() throws {
        let tiers: [Any] = [NSNull(), ["tier": "L0", "status": "REJECTED"], ["tier": 1, "status": "VERIFIED"], ["tier": "L1", "status": "NOT_STARTED"]]
        let response = try StripeActionResponse(["version": 1, "status": "REJECTED", "nextStep": "SDK_COLLECT_KYC",
                                                 "customer": ["missingFields": [], "tiers": tiers]])
        XCTAssertEqual(response.tierStatuses, ["L0": "REJECTED", "L1": "NOT_STARTED"])
    }

    func testSubmissionReadCarriesAWellFormedPrefill() throws {
        let read = try decode("NOT_STARTED", "NONE", sdk: ["authenticationState": "BOOTSTRAP", "prefill": [
            "email": "buyer@example.test", "phone": "+14155550123", "fullName": "Ada Lovelace",
            "identity": ["firstName": "Ada", "lastName": "Lovelace", "dateOfBirth": "1990-03-15",
                         "address": ["line1": "1 Market St", "city": "San Francisco", "state": "ca", "postalCode": "94105", "country": "US"]]]])
        XCTAssertEqual(try read.submission(), .notStarted(.bootstrap))
        let prefill = try XCTUnwrap(read.prefill)
        XCTAssertEqual(prefill.email, "buyer@example.test")
        XCTAssertEqual(prefill.phone, "+14155550123")
        XCTAssertEqual(prefill.fullName, "Ada Lovelace")
        XCTAssertEqual(prefill.identity?.firstName, "Ada")
        XCTAssertEqual(prefill.identity?.birthYear, 1990)
        XCTAssertEqual(prefill.identity?.address?.state, "CA")
        XCTAssertNil(prefill.identity?.idNumber)
        XCTAssertFalse(String(describing: prefill).contains("Ada"))
        let emailOnly = try XCTUnwrap(try decode("NOT_STARTED", "NONE", sdk: ["authenticationState": "BOOTSTRAP", "prefill": ["email": "buyer@example.test"]]).prefill)
        XCTAssertNil(emailOnly.phone); XCTAssertNil(emailOnly.identity)
        XCTAssertNil(try decode("NOT_STARTED", "NONE", sdk: ["authenticationState": "BOOTSTRAP"]).prefill)
    }

    func testPrefillCarriesOnlyANineDigitSsn() throws {
        func identity(_ ssn: Any) throws -> StripeIdentityInput? {
            try decode("NOT_STARTED", "NONE", sdk: ["authenticationState": "BOOTSTRAP", "prefill": [
                "email": "buyer@example.test", "identity": ["ssn": ssn]]]).prefill?.identity
        }
        XCTAssertEqual(try identity("601230102")?.idNumber, "601230102")
        XCTAssertFalse(String(describing: try XCTUnwrap(try identity("601230102"))).contains("601230102"))
        for invalid: Any in ["60123010", "6012301020", "601-23-0102", "X1234567L", "", 601230102] {
            XCTAssertNil(try identity(invalid), "\(invalid)")
        }
    }

    func testTypedPhoneNumbersBecomeE164AndOtherFieldsAreOnlyTrimmed() {
        XCTAssertEqual(StripeFormField.phone.normalized("(415) 555-0123"), "+14155550123")
        XCTAssertEqual(StripeFormField.phone.normalized("1 415 555 0123"), "+14155550123")
        XCTAssertEqual(StripeFormField.phone.normalized("+44 20 7946 0958"), "+442079460958")
        XCTAssertEqual(StripeFormField.phone.normalized("555-0123"), "555-0123")
        XCTAssertFalse(StripeFormField.phone.valid(StripeFormField.phone.normalized("555-0123")))
        XCTAssertEqual(StripeFormField.state.normalized(" ca "), "CA")
        XCTAssertEqual(StripeFormField.email.normalized(" buyer@example.test "), "buyer@example.test")
    }

    func testUnusablePrefillValuesAreDroppedWithoutInvalidatingTheResponse() throws {
        func prefill(_ value: Any) throws -> StripePrefill? {
            try decode("NOT_STARTED", "NONE", sdk: ["authenticationState": "BOOTSTRAP", "prefill": value]).prefill
        }
        let address: [String: Any] = ["line1": "1 Market St", "city": "San Francisco", "state": "CA", "postalCode": "94105", "country": "US"]
        for unusable: Any in ["buyer@example.test", ["phone": "+14155550123"], ["email": "not-an-email"]] {
            XCTAssertNil(try prefill(unusable), "without a usable email the forms ask for everything")
        }
        let base: [String: Any] = ["email": "buyer@example.test"]
        XCTAssertNil(try prefill(base.merging(["phone": "4155550123"]) { $1 })?.phone)
        XCTAssertNil(try prefill(base.merging(["fullName": String(repeating: "A", count: 300)]) { $1 })?.fullName)
        XCTAssertNil(try prefill(base.merging(["identity": "Ada"]) { $1 })?.identity)
        let badDate = try XCTUnwrap(try prefill(base.merging(["identity": ["firstName": "Ada", "dateOfBirth": "15/03/1990"]]) { $1 })?.identity)
        XCTAssertEqual(badDate.firstName, "Ada"); XCTAssertNil(badDate.birthYear)
        for broken in [address.merging(["country": "GB"]) { $1 }, address.merging(["postalCode": "9410"]) { $1 },
                       address.merging(["city": "San\nFrancisco"]) { $1 }, address.merging(["line2": 7]) { $1 }] {
            let identity = try XCTUnwrap(try prefill(base.merging(["identity": ["lastName": "Lovelace", "address": broken]]) { $1 })?.identity)
            XCTAssertNil(identity.address); XCTAssertEqual(identity.lastName, "Lovelace")
        }
    }

    func testReadProjectionNeverConfusesProgressOrUnknownWithAReusableAttempt() throws {
        let rows: [(String, String, StripeActionResponse.Submission)] = [
            ("IN_PROGRESS", "WAIT_FOR_PROVIDER", .inProgress),
            ("SUBMITTED", "WAIT_FOR_PAYMENT", .submitted), ("SUCCEEDED", "COMPLETE", .completed),
            ("FAILED", "NONE", .failed), ("REJECTED", "NONE", .failed), ("EXPIRED", "NONE", .expired),
            ("UNKNOWN", "WAIT_FOR_PROVIDER", .unknown),
        ]
        for (status, next, expected) in rows {
            let response = try decode(status, next)
            XCTAssertEqual(try response.submission(), expected)
            XCTAssertThrowsError(try response.checkoutSecret(session: "cos_synthetic"))
            XCTAssertThrowsError(try decode(status, next, sdk: ["sessionHandle": "cos_synthetic"]).submission())
        }
        XCTAssertThrowsError(try decode("NOT_STARTED", "CONFIRM_PAYMENT").submission())
        XCTAssertThrowsError(try decode("READY", "REFRESH_QUOTE").submission())
        XCTAssertThrowsError(try decode("FULFILLMENT_COMPLETE", "NONE").submission())
        let resume = try decode("READY", "REFRESH_QUOTE", sdk: ["sessionHandle": "cos_synthetic", "authenticationState": "RESTORE"])
        XCTAssertEqual(try resume.submission(), .resumeSession("cos_synthetic", .restore))
        XCTAssertThrowsError(try decode("NOT_STARTED", "NONE", sdk: ["sessionHandle": "cos_synthetic"]).submission())
    }

    func testAuthenticationRecoveryStateIsRequiredBeforeResumingAnOrder() throws {
        for state in [StripeActionResponse.Authentication.bootstrap, .restore, .reauthorize] {
            XCTAssertEqual(try decode("NOT_STARTED", "NONE", sdk: ["authenticationState": state.rawValue]).submission(), .notStarted(state))
        }
        XCTAssertEqual(try decode("READY", "REFRESH_QUOTE", sdk: ["sessionHandle": "cos_existing", "authenticationState": "REAUTHORIZE"]).submission(),
                       .resumeSession("cos_existing", .reauthorize))
        XCTAssertThrowsError(try decode("NOT_STARTED", "NONE").submission())
        XCTAssertThrowsError(try decode("READY", "REFRESH_QUOTE", sdk: ["sessionHandle": "cos_existing"]).submission())
        XCTAssertThrowsError(try decode("READY", "REFRESH_QUOTE", sdk: ["sessionHandle": "cos_existing", "authenticationState": "BOOTSTRAP"]).submission())
        XCTAssertThrowsError(try decode("SUCCEEDED", "COMPLETE", sdk: ["authenticationState": "RESTORE"]).submission())
    }

    func testInteractiveAuthorizationRequiresAnUnexpiredIntentAndCannotBeConfusedWithASecret() throws {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let expiry = ISO8601DateFormatter().string(from: now.addingTimeInterval(60))
        let sdk = ["authorizationHandle": "lai_synthetic", "expiresAt": expiry, "authenticationState": "REAUTHORIZE"]
        let response = try decode("READY", "SDK_AUTHORIZE", sdk: sdk)
        XCTAssertEqual(try response.authorizationIntent(now: now), "lai_synthetic")
        XCTAssertThrowsError(try response.authorizationIntent(now: now.addingTimeInterval(60)))
        XCTAssertThrowsError(try response.authenticationSecret(now: now))
        XCTAssertThrowsError(try response.submission())
        XCTAssertThrowsError(try decode("READY", "SDK_AUTHORIZE", sdk: sdk.merging(["clientSecret": "synthetic-secret"]) { _, new in new }).authorizationIntent(now: now))
        XCTAssertThrowsError(try decode("READY", "SDK_AUTHORIZE", sdk: ["authorizationHandle": "lai_synthetic", "expiresAt": expiry]).authorizationIntent(now: now))
        XCTAssertFalse(response.description.contains("lai_synthetic"))
    }

    func testCheckoutSecretMustBelongToTheSameSessionAndAction() throws {
        let sdk = ["sessionHandle": "cos_synthetic", "clientSecret": "synthetic-secret"]
        let response = try decode("REQUIRES_PAYMENT", "CONFIRM_PAYMENT", sdk: sdk)
        XCTAssertEqual(try response.checkoutSecret(session: "cos_synthetic"), "synthetic-secret")
        XCTAssertThrowsError(try response.checkoutSecret(session: "cos_other"))
        XCTAssertThrowsError(try response.submission())
        XCTAssertThrowsError(try decode("REJECTED", "SDK_COLLECT_KYC", sdk: sdk).checkoutSecret(session: "cos_synthetic"))
        XCTAssertThrowsError(try decode("REQUIRES_PAYMENT", "CONFIRM_PAYMENT").checkoutSecret(session: "cos_synthetic"))
        XCTAssertFalse(response.description.contains("synthetic-secret"))
    }

    func testSeamlessAuthenticationRequiresUnexpiredSecretAndNoSession() throws {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let expiry = ISO8601DateFormatter().string(from: now.addingTimeInterval(60))
        let sdk = ["clientSecret": "synthetic-auth-secret", "expiresAt": expiry]
        let response = try decode("READY", "SDK_AUTHORIZE", sdk: sdk)
        XCTAssertEqual(try response.authenticationSecret(now: now), "synthetic-auth-secret")
        XCTAssertThrowsError(try response.authenticationSecret(now: now.addingTimeInterval(60)))
        XCTAssertThrowsError(try decode("READY", "SDK_AUTHORIZE", sdk: ["clientSecret": "synthetic"]).authenticationSecret(now: now))
        XCTAssertThrowsError(try decode("READY", "NONE", sdk: sdk).authenticationSecret(now: now))
    }

    func testUnknownOrMalformedValuesNeverChooseAnImplicitNextStep() throws {
        for value: [String: Any] in [
            ["version": true, "status": "READY", "nextStep": "NONE"],
            ["version": 2, "status": "READY", "nextStep": "NONE"],
            ["version": 1, "status": "FUTURE", "nextStep": "NONE"],
            ["version": 1, "status": "READY", "nextStep": "FUTURE"],
        ] { XCTAssertThrowsError(try StripeActionResponse(value)) }
        for sdk: [String: Any] in [
            ["sessionHandle": "foreign"], ["sessionHandle": "cos_bad\n"], ["clientSecret": "private\nsecret"],
            ["expiresAt": 123], ["expiresAt": "invalid"], ["authorizationHandle": "lai_bad\n"],
            ["authenticationState": "UNKNOWN"], ["authorizationHandle": "cos_wrong"],
        ] { XCTAssertThrowsError(try decode("READY", "NONE", sdk: sdk)) }
        XCTAssertThrowsError(try StripeActionResponse(["version": 1, "status": "READY", "nextStep": "SDK_COLLECT_KYC",
                                                      "customer": ["missingFields": ["UNKNOWN_IDENTITY_FIELD"]]]))
    }

    func testOnlyAnEuOrderAcceptsTheEuStepsAndFields() throws {
        let eu = StripeOrderRegion.eu(country: "DE")
        for next in ["SDK_COLLECT_IDENTIFIERS", "SDK_ACCEPT_ATTESTATION"] {
            let json: [String: Any] = ["version": 1, "status": "PENDING", "nextStep": next, "customer": ["missingFields": []]]
            XCTAssertThrowsError(try StripeActionResponse(json))
            XCTAssertThrowsError(try StripeActionResponse(json, region: .us))
            XCTAssertNoThrow(try StripeActionResponse(json, region: eu).validateCustomerAction(requiresDetails: true))
            XCTAssertThrowsError(try StripeActionResponse(json.merging(["status": "VERIFIED"]) { $1 }, region: eu)
                .validateCustomerAction(requiresDetails: false))
        }
        for field in ["NATIONALITIES", "BIRTH_CITY", "BIRTH_COUNTRY"] {
            let json: [String: Any] = ["version": 1, "status": "NOT_STARTED", "nextStep": "SDK_COLLECT_KYC",
                                       "customer": ["missingFields": ["FIRST_NAME", field]]]
            XCTAssertThrowsError(try StripeActionResponse(json))
            XCTAssertEqual(try StripeActionResponse(json, region: eu).missingFields, ["FIRST_NAME", field])
        }
        let rejected: [String: Any] = ["version": 1, "status": "REJECTED", "nextStep": "NONE", "customer": ["missingFields": [], "tiers": [
            ["tier": "L2", "status": "REJECTED", "errors": ["MAX_VERIFICATION_ATTEMPTS_REACHED"]]]]]
        XCTAssertThrowsError(try StripeActionResponse(rejected).validateCustomerAction(requiresDetails: true))
        let final = try StripeActionResponse(rejected, region: eu)
        XCTAssertNoThrow(try final.validateCustomerAction(requiresDetails: true))
        XCTAssertEqual(final.rejectionErrors, ["MAX_VERIFICATION_ATTEMPTS_REACHED"])
        XCTAssertThrowsError(try StripeActionResponse(["version": 1, "status": "PENDING", "nextStep": "SDK_SUBMIT_IDENTIFIERS"], region: eu))
        XCTAssertThrowsError(try StripeActionResponse(["version": 1, "status": "NOT_STARTED", "nextStep": "SDK_COLLECT_KYC",
                                                      "customer": ["missingFields": ["NATIONALITY"]]], region: eu))
    }

    func testAnEuOrderReadsTheEuPrefillAndNeverAnSsn() throws {
        let eu = StripeOrderRegion.eu(country: "DE")
        let address: [String: Any] = ["line1": "Unter den Linden 1", "city": "Berlin", "postalCode": "10117", "country": "DE"]
        let raw: [String: Any] = ["email": "buyer@example.test", "phone": "+4915112345678", "fullName": "Ada Lovelace",
                                  "identity": ["firstName": "Ada", "lastName": "Lovelace", "dateOfBirth": "1990-03-15", "ssn": "601230102",
                                               "address": address, "nationalities": ["DE", "IT"], "birthCity": "Berlin", "birthCountry": "DE"]]
        let read = try StripeActionResponse(["version": 1, "status": "NOT_STARTED", "nextStep": "NONE",
                                             "sdk": ["authenticationState": "BOOTSTRAP", "prefill": raw]], region: eu)
        let prefill = try XCTUnwrap(read.prefill)
        XCTAssertNil(prefill.identity)
        XCTAssertEqual(prefill.phone, "+4915112345678")
        let identity = try XCTUnwrap(prefill.euIdentity)
        XCTAssertEqual(identity.firstName, "Ada"); XCTAssertEqual(identity.birthYear, 1990)
        XCTAssertEqual(identity.nationalities, ["DE", "IT"])
        XCTAssertEqual(identity.birthCity, "Berlin"); XCTAssertEqual(identity.birthCountry, "DE")
        XCTAssertEqual(identity.address?.country, "DE"); XCTAssertEqual(identity.address?.postalCode, "10117")
        XCTAssertNil(identity.address?.state)
        XCTAssertFalse(String(describing: identity).contains("Ada"))
        XCTAssertFalse(String(describing: try XCTUnwrap(identity.address)).contains("Berlin"))

        let us = try XCTUnwrap(StripePrefill(raw))
        XCTAssertNil(us.euIdentity)
        XCTAssertEqual(us.identity?.idNumber, "601230102")
        XCTAssertNil(us.identity?.address, "a US order still drops a non-US address")

        func euIdentity(_ identity: [String: Any], country: String = "DE") -> StripeEuIdentityInput? {
            StripePrefill(["email": "buyer@example.test", "identity": identity], region: .eu(country: country))?.euIdentity
        }
        for broken in [address.merging(["country": "FR"]) { $1 }, address.merging(["postalCode": "10117!"]) { $1 },
                       address.merging(["city": "Ber\nlin"]) { $1 }, address.merging(["line2": 7]) { $1 },
                       address.merging(["state": 7]) { $1 }] {
            let kept = try XCTUnwrap(euIdentity(["lastName": "Lovelace", "address": broken]))
            XCTAssertNil(kept.address); XCTAssertEqual(kept.lastName, "Lovelace")
        }
        for codes: Any in [["de"], ["DEU"], [], ["DE", "DE"], "DE", [7]] {
            XCTAssertNil(euIdentity(["lastName": "Lovelace", "nationalities": codes])?.nationalities, "\(codes)")
        }
        XCTAssertNil(euIdentity(["lastName": "Lovelace", "birthCountry": "DEU"])?.birthCountry)
        XCTAssertNil(euIdentity(["ssn": "601230102"]), "an SSN alone is no EU identity")
        let ireland = address.merging(["country": "IE", "postalCode": "D02 X285"]) { $1 }
        let countyless = try XCTUnwrap(euIdentity(["address": ireland], country: "IE")?.address, "the county is asked for on its own")
        XCTAssertEqual(countyless.line1, "Unter den Linden 1"); XCTAssertEqual(countyless.postalCode, "D02 X285"); XCTAssertNil(countyless.state)
        XCTAssertEqual(euIdentity(["address": ireland.merging(["state": "Dublin"]) { $1 }], country: "IE")?.address?.state, "Dublin")
    }

    func testTheEnvelopeIsVersionOneForEveryRegion() throws {
        for region in [StripeOrderRegion.us, .eu(country: "DE")] {
            XCTAssertNoThrow(try StripeActionResponse(["version": 1, "status": "VERIFIED", "nextStep": "NONE"], region: region))
            for version: Any in [2, 0, "1", true] {
                XCTAssertThrowsError(try StripeActionResponse(["version": version, "status": "VERIFIED", "nextStep": "NONE"], region: region))
                XCTAssertThrowsError(try StripeActionResponse(["version": version, "status": "PENDING", "nextStep": "SDK_COLLECT_IDENTIFIERS"],
                                                              region: region))
            }
        }
    }

    private func decode(_ status: String, _ next: String, sdk: [String: Any]? = nil) throws -> StripeActionResponse {
        var value: [String: Any] = ["version": 1, "status": status, "nextStep": next]
        if let sdk { value["sdk"] = sdk }
        return try StripeActionResponse(value)
    }
}
