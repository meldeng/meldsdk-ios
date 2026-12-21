import UIKit
import XCTest
@testable import MeldSDK

@MainActor
final class StripeEuFormsTests: XCTestCase {
    func testEuFieldRulesTakeEuropeanValuesAndNeverCompleteAUsNumber() {
        XCTAssertEqual(StripeEuFormField.phone.normalized("+39 312 345-6789"), "+393123456789")
        XCTAssertEqual(StripeEuFormField.phone.normalized("3123456789"), "3123456789")
        XCTAssertFalse(StripeEuFormField.phone.valid("3123456789"), "a number without its country code is never read as US")
        XCTAssertTrue(StripeEuFormField.phone.valid("+393123456789"))
        for code in ["10117", "1234 AB", "D02 X285", "00-950", "1000-001"] {
            XCTAssertTrue(StripeEuFormField.postalCode.valid(StripeEuFormField.postalCode.normalized(code)), code)
        }
        for code in ["", "10117!", " 10117", "-1234", String(repeating: "1", count: 17)] {
            XCTAssertFalse(StripeEuFormField.postalCode.valid(code), code)
        }
        XCTAssertTrue(StripeEuFormField.state.valid(""))
        XCTAssertFalse(StripeEuFormField.county.valid(""))
        XCTAssertTrue(StripeEuFormField.county.valid("Dublin"))
        XCTAssertFalse(StripeEuFormField.name.valid(""), "outside the US Stripe requires the name")
        XCTAssertTrue(StripeEuFormField.nationalities.valid("DE,IT"))
        for codes in ["", "DE,", "DE,DE", "de", "DEU", Array(repeating: "DE", count: 11).enumerated().map { "D\($0.offset)" }.joined(separator: ",")] {
            XCTAssertFalse(StripeEuFormField.nationalities.valid(codes), codes)
        }
        XCTAssertEqual(StripeEuFormField.birthCountry.normalized(" de "), "DE")
        XCTAssertFalse(StripeEuFormField.birthCountry.valid("DEU"))
    }

    func testTheEuFormAsksOnlyForTheListedEuFieldsAndNeverAnIdNumber() {
        XCTAssertEqual(StripeForms.euIdentityFields([], country: "DE"),
                       [.firstName, .lastName, .birthday, .nationalities, .birthCountry, .birthCity, .line1, .line2, .city, .state, .postalCode])
        XCTAssertEqual(StripeForms.euIdentityFields(["ADDRESS_POSTAL_CODE"], country: "IE"), [.line1, .line2, .city, .county, .postalCode])
        XCTAssertEqual(StripeForms.euIdentityFields(["BIRTH_CITY", "NATIONALITIES"], country: "DE"), [.nationalities, .birthCity])
        XCTAssertEqual(StripeForms.euIdentityFields(["ID_NUMBER", "SELFIE"], country: "DE"), [])

        let input = StripeForms.euIdentity(["firstName": "Ada", "birthday": "1990-03-15", "line1": "Via Roma 1", "line2": "", "city": "Roma",
                                            "state": "", "postalCode": "00184", "nationalities": "IT,DE", "birthCity": "Roma",
                                            "birthCountry": "IT"], country: "IT")
        XCTAssertEqual(input.firstName, "Ada"); XCTAssertNil(input.lastName)
        XCTAssertEqual(input.birthYear, 1990); XCTAssertEqual(input.birthMonth, 3); XCTAssertEqual(input.birthDay, 15)
        XCTAssertEqual(input.address?.country, "IT"); XCTAssertNil(input.address?.line2); XCTAssertNil(input.address?.state)
        XCTAssertEqual(input.nationalities, ["IT", "DE"])
        XCTAssertEqual(input.birthCity, "Roma"); XCTAssertEqual(input.birthCountry, "IT")
        XCTAssertNil(StripeForms.euIdentity(["nationalities": "DE"], country: "DE").address)
    }

    func testAKnownIrishAddressAsksOnlyForItsCountyAndKeepsTheRest() async throws {
        let known = StripeEuAddressInput(line1: "1 Grafton St", line2: nil, city: "Dublin", state: nil, postalCode: "D02 X285", country: "IE")
        XCTAssertEqual(StripeForms.euIdentityFields(["ADDRESS_STATE", "BIRTH_CITY"], country: "IE", address: known), [.birthCity, .county])
        XCTAssertNil(StripeForms.euIdentity([:], country: "IE", address: known).address, "no county typed, no address")
        try await withForms { root, forms in
            let answer = Task { try await forms.euIdentity(fields: ["ADDRESS_STATE"], country: "IE", address: known) }
            let form = try await self.form(over: root)
            let labels = self.labels(in: form.view)
            XCTAssertTrue(labels.contains(Locale.current.localizedString(forRegionCode: "IE")!))
            XCTAssertFalse(labels.contains("Street address"))
            self.type(["County": "Dublin"], in: form)
            self.tapContinue(form)
            let input = try await self.answer(answer, closing: forms)
            let address = try XCTUnwrap(input.address)
            XCTAssertEqual([address.line1, address.city, address.postalCode, address.country], ["1 Grafton St", "Dublin", "D02 X285", "IE"])
            XCTAssertEqual(address.state, "Dublin"); XCTAssertNil(address.line2)
        }
    }

    func testIdentifierFormAsksForRequiredIdsAndOneSetOfEachAlternative() {
        let form = StripeForms.identifierForm(StripeIdentifierRequirements(
            completed: false, identifiers: ["it_cf", "mt_nic", "it_cf"],
            alternatives: [StripeIdentifierAlternative(original: ["mt_nic"], alternative: ["mt_pp"]),
                           StripeIdentifierAlternative(original: ["xx_one"], alternative: [])],
            invalidIdentifiers: ["it_cf", "zz_other"]))
        XCTAssertEqual(form.rows.map(\.key), ["it_cf", "xx_one", "mt_nic", "mt_pp"])
        XCTAssertEqual(form.rows.map { $0.choice.map { "\($0.group):\($0.option)" } ?? "-" }, ["-", "-", "0:0", "0:1"])
        XCTAssertEqual(form.choices, [["ID card", "Passport"]])
        XCTAssertNotNil(form.rows[0].error); XCTAssertNil(form.rows[2].error)
        XCTAssertEqual(form.rows[0].label, "Italian tax code (codice fiscale)")
        XCTAssertEqual(form.rows[1].label, "Identification number (xx_one)")

        XCTAssertEqual(StripeIdentifierField.normalized(" x1234567l "), "X1234567L")
        for (type, value) in [("es_nif", "X1234567L"), ("es_nif", "12345678Z"), ("it_cf", "RSSMRA85T10A562S"), ("ee_ik", "38001085718"),
                              ("mt_nic", "1234567M"), ("mt_nic", "123456789"), ("mt_pp", "1234567"), ("pl_pesel", "44051401359"),
                              ("pl_nip", "1234563218"), ("is_kt", "1201743399"), ("de_stn", "12345678901")] {
            XCTAssertTrue(StripeIdentifierField.valid(value, type: type), "\(type) \(value)")
        }
        for (type, value) in [("es_nif", "1234567"), ("it_cf", "RSSMRA85T10A562"), ("mt_nic", "1234567Q"), ("mt_pp", "12345678"),
                              ("pl_pesel", "4405140135"), ("de_stn", ""), ("de_stn", "12 34")] {
            XCTAssertFalse(StripeIdentifierField.valid(value, type: type), "\(type) \(value)")
        }
    }

    func testRegistrationNeedsANameAndAPhoneWithItsCountryCode() async throws {
        try await withForms { root, forms in
            let answer = Task { try await forms.euRegistration() }
            let form = try await self.form(over: root)
            XCTAssertEqual(form.title, "Create your Link account")
            self.type(["Full name": "Ada Lovelace", "Mobile number, with country code": "312 345 6789"], in: form)
            self.tapContinue(form)
            try await Task.sleep(nanoseconds: 50_000_000)
            self.type(["Mobile number, with country code": "+39 312 345 6789"], in: form)
            self.tapContinue(form)
            let input = try await self.answer(answer, closing: forms)
            XCTAssertEqual(input.name, "Ada Lovelace")
            XCTAssertEqual(input.phone, "+393123456789")
        }
    }

    func testIdentityFormPicksCountriesAndLocksTheAddressToTheOrderCountry() async throws {
        try await withForms { root, forms in
            let answer = Task { try await forms.euIdentity(fields: ["NATIONALITIES", "BIRTH_COUNTRY", "ADDRESS_LINE_1"], country: "IE") }
            let form = try await self.form(over: root)
            XCTAssertTrue(self.labels(in: form.view).contains(Locale.current.localizedString(forRegionCode: "IE")!))
            try await self.pick(["DE", "IT"], from: "Nationalities", in: form)
            try await self.pick(["IE"], from: "Country of birth", in: form)
            self.type(["Street address": "1 Grafton St", "City": "Dublin", "Postal code": "d02 x285"], in: form)
            self.tapContinue(form)
            try await Task.sleep(nanoseconds: 50_000_000)
            self.type(["County": "Dublin"], in: form)
            self.tapContinue(form)
            let input = try await self.answer(answer, closing: forms)
            XCTAssertEqual(input.nationalities, ["DE", "IT"])
            XCTAssertEqual(input.birthCountry, "IE")
            XCTAssertEqual(input.address?.country, "IE"); XCTAssertEqual(input.address?.state, "Dublin")
            XCTAssertEqual(input.address?.postalCode, "D02 X285"); XCTAssertNil(input.address?.line2)
            XCTAssertNil(input.firstName)
        }
    }

    func testIdentifierFormSubmitsOnlyTheChosenAlternative() async throws {
        try await withForms { root, forms in
            let requirements = StripeIdentifierRequirements(
                completed: false, identifiers: ["it_cf", "mt_nic"],
                alternatives: [StripeIdentifierAlternative(original: ["mt_nic"], alternative: ["mt_pp"])], invalidIdentifiers: ["it_cf"])
            let answer = Task { try await forms.identifiers(requirements) }
            let form = try await self.form(over: root)
            XCTAssertTrue(self.labels(in: form.view).contains("This number wasn't accepted. Check it and try again."))
            let choice = try XCTUnwrap(self.views(UISegmentedControl.self, in: form.view).first)
            choice.selectedSegmentIndex = 1; choice.sendActions(for: .valueChanged)
            self.type(["Italian tax code (codice fiscale)": "rssmra85t10a562s", "Maltese passport number": "1234567"], in: form)
            self.tapContinue(form)
            let submission = try await self.answer(answer, closing: forms)
            XCTAssertEqual(submission.values, ["it_cf": "RSSMRA85T10A562S", "mt_pp": "1234567"])
            XCTAssertFalse(String(describing: submission).contains("1234567"))
        }
    }

    func testCancellingAnEuFormCancelsTheAnswer() async throws {
        try await withForms { root, forms in
            let answer = Task { try await forms.euRegistration() }
            _ = try await self.form(over: root)
            forms.close()
            do { _ = try await self.answer(answer, closing: forms); XCTFail("Expected cancellation") } catch StripeNativeError.cancelled { }
        }
    }

    private func withForms(_ body: (UIViewController, StripeForms) async throws -> Void) async throws {
        UIView.setAnimationsEnabled(false)
        defer { UIView.setAnimationsEnabled(true) }
        let root = UIViewController()
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        let window = scene.map { UIWindow(windowScene: $0) } ?? UIWindow(frame: UIScreen.main.bounds)
        window.rootViewController = root; window.makeKeyAndVisible()
        defer { window.isHidden = true }
        let forms = StripeForms(root: { root })
        try await body(root, forms)
        forms.close()
        for _ in 0..<100 where root.presentedViewController != nil { try await Task.sleep(nanoseconds: 20_000_000) }
    }

    /// A form that never answers is closed after 5 s, so a broken submit fails the test instead of hanging it.
    private func answer<T>(_ task: Task<T, Error>, closing forms: StripeForms) async throws -> T {
        let timeout = Task { @MainActor in
            try await Task.sleep(nanoseconds: 5_000_000_000)
            forms.close()
        }
        defer { timeout.cancel() }
        return try await task.value
    }

    private func settle(_ navigation: UINavigationController, until done: () -> Bool) async throws {
        for _ in 0..<100 where !(done() && navigation.transitionCoordinator == nil) { try await Task.sleep(nanoseconds: 20_000_000) }
        XCTAssertTrue(done())
    }

    private func form(over root: UIViewController) async throws -> StripeEuFormViewController {
        for _ in 0..<100 {
            if let form = (root.presentedViewController as? UINavigationController)?.topViewController as? StripeEuFormViewController,
               form.isViewLoaded { return form }
            try await Task.sleep(nanoseconds: 20_000_000)
        }
        throw StripeNativeError.unavailable
    }

    private func pick(_ codes: [String], from label: String, in form: StripeEuFormViewController) async throws {
        let picker = try XCTUnwrap(views(UIButton.self, in: form.view).first { $0.accessibilityLabel == label })
        picker.sendActions(for: .touchUpInside)
        let navigation = try XCTUnwrap(form.navigationController)
        try await settle(navigation) { navigation.topViewController is UITableViewController }
        let list = try XCTUnwrap(navigation.topViewController as? UITableViewController)
        list.loadViewIfNeeded()
        for code in codes {
            let name = try XCTUnwrap(Locale.current.localizedString(forRegionCode: code))
            let count = list.tableView(list.tableView, numberOfRowsInSection: 0)
            let row = try XCTUnwrap((0..<count).first {
                (list.tableView(list.tableView, cellForRowAt: IndexPath(row: $0, section: 0)).contentConfiguration as? UIListContentConfiguration)?.text == name
            })
            list.tableView(list.tableView, didSelectRowAt: IndexPath(row: row, section: 0))
        }
        if navigation.topViewController === list { navigation.popViewController(animated: false) }
        try await settle(navigation) { navigation.topViewController === form }
        XCTAssertEqual(picker.configuration?.title, codes.map { Locale.current.localizedString(forRegionCode: $0)! }.joined(separator: ", "))
    }

    private func type(_ values: [String: String], in form: StripeEuFormViewController) {
        let fields = views(UITextField.self, in: form.view)
        for (label, value) in values {
            guard let field = fields.first(where: { $0.accessibilityLabel == label }) else { return XCTFail("No field \(label)") }
            field.text = value
        }
    }

    private func tapContinue(_ form: StripeEuFormViewController) {
        views(UIButton.self, in: form.view).first { $0.configuration?.title == "Continue" }?.sendActions(for: .touchUpInside)
    }

    private func labels(in view: UIView) -> [String] { views(UILabel.self, in: view).compactMap(\.text) }

    private func views<T: UIView>(_ type: T.Type, in view: UIView) -> [T] {
        view.subviews.flatMap { (($0 as? T).map { [$0] } ?? []) + views(type, in: $0) }
    }
}
