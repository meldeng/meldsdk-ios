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

/// Stripe's EU identifier types by raw value. Values are typed without spaces and in capitals.
enum StripeIdentifierField {
    static func label(_ type: String) -> String { names[type]?.long ?? "Identification number (\(type))" }

    static func shortLabel(_ type: String) -> String {
        names[type]?.short ?? String(type.split(separator: "_").last ?? Substring(type)).uppercased()
    }

    static func normalized(_ text: String) -> String { text.filter { !$0.isWhitespace }.uppercased() }

    static func valid(_ text: String, type: String) -> Bool {
        guard StripeNativeValue.text(text, limit: 64) != nil else { return false }
        return StripeNativeValue.matches(text, patterns[type] ?? "[A-Za-z0-9./-]{1,64}")
    }

    /// Stripe's documented MiCA formats; Stripe checks the checksums.
    private static let patterns: [String: String] = [
        "ee_ik": "[0-9]{11}", "es_nif": "[KLMXYZ]?[0-9]{7}[A-Z]|[0-9]{8}[A-Z]", "is_kt": "[0-9]{10}",
        "it_cf": "[A-Z]{6}[0-9]{2}[A-Z][0-9]{2}[A-Z][0-9]{3}[A-Z]", "mt_nic": "[0-9]{7}[MGAPLHBZ]|[0-9]{9}", "mt_pp": "[0-9]{7}",
        "pl_pesel": "[0-9]{11}", "pl_nip": "[0-9]{10}",
    ]

    private static let names: [String: (short: String, long: String)] = [
        "at_stn": ("Steuernummer", "Austrian tax number (Steuernummer)"),
        "be_nrn": ("NRN", "Belgian national registration number"),
        "bg_ucn": ("EGN", "Bulgarian unified civil number (EGN)"),
        "hr_oib": ("OIB", "Croatian personal identification number (OIB)"),
        "cy_tic": ("TIC", "Cypriot tax identification code"),
        "cz_rc": ("Rodné číslo", "Czech birth number (rodné číslo)"),
        "dk_cpr": ("CPR", "Danish CPR number"),
        "ee_ik": ("Isikukood", "Estonian personal identification code (isikukood)"),
        "es_nif": ("NIF", "Spanish tax ID (NIF or NIE)"),
        "fi_hetu": ("HETU", "Finnish personal identity code (HETU)"),
        "fr_spi": ("SPI", "French tax number (SPI)"),
        "fr_nir": ("NIR", "French social security number (NIR)"),
        "de_stn": ("Steuer-ID", "German tax ID (Steuer-ID)"),
        "gr_afm": ("AFM", "Greek tax ID (AFM)"),
        "hu_ad": ("Adóazonosító", "Hungarian tax ID (adóazonosító jel)"),
        "is_kt": ("Kennitala", "Icelandic ID number (kennitala)"),
        "ie_ppsn": ("PPSN", "Irish PPS number"),
        "it_cf": ("Codice fiscale", "Italian tax code (codice fiscale)"),
        "lv_pk": ("Personas kods", "Latvian personal code (personas kods)"),
        "lt_ak": ("Asmens kodas", "Lithuanian personal code (asmens kodas)"),
        "lu_nif": ("NIF", "Luxembourg national ID number"),
        "mt_nic": ("ID card", "Maltese ID card number"),
        "mt_pp": ("Passport", "Maltese passport number"),
        "nl_bsn": ("BSN", "Dutch citizen service number (BSN)"),
        "pl_pesel": ("PESEL", "Polish PESEL number"),
        "pl_nip": ("NIP", "Polish tax ID (NIP)"),
        "pt_nif": ("NIF", "Portuguese tax ID (NIF)"),
        "ro_cnp": ("CNP", "Romanian personal numeric code (CNP)"),
        "sk_rc": ("Rodné číslo", "Slovak birth number (rodné číslo)"),
        "si_pin": ("EMŠO", "Slovenian personal ID number (EMŠO)"),
        "se_pin": ("Personnummer", "Swedish personal identity number (personnummer)"),
    ]
}

extension StripeForms {
    func euRegistration() async throws -> StripeRegistrationInput {
        let values = try await euCollect([StripeEuFormField.name, .phone].map(Self.row), title: "Create your Link account")
        return StripeRegistrationInput(name: values[StripeEuFormField.name.rawValue], phone: values[StripeEuFormField.phone.rawValue]!)
    }

    func euIdentity(fields: [String], country: String) async throws -> StripeEuIdentityInput {
        let wanted = Self.euIdentityFields(fields, country: country)
        guard !wanted.isEmpty else { throw StripeNativeError.invalidResponse }
        var rows = wanted.map(Self.row)
        if let index = wanted.firstIndex(of: .line1) {
            let name = Locale.current.localizedString(forRegionCode: country) ?? country
            rows.insert(StripeEuFormViewController.Row(key: "country", label: "Country of residence", kind: .fixed(name)), at: index)
        }
        return Self.euIdentity(try await euCollect(rows, title: "Verify your identity"), country: country)
    }

    func identifiers(_ requirements: StripeIdentifierRequirements) async throws -> StripeIdentifierSubmission {
        let form = Self.identifierForm(requirements)
        guard !form.rows.isEmpty else { throw StripeNativeError.invalidResponse }
        return StripeIdentifierSubmission(values: try await euCollect(form.rows, choices: form.choices, title: "Confirm your ID numbers"))
    }

    /// An empty list asks for every EU field. The EU form never asks for an ID number.
    static func euIdentityFields(_ fields: [String], country: String) -> [StripeEuFormField] {
        let all = fields.isEmpty
        var wanted: [StripeEuFormField] = []
        let named: [(String, StripeEuFormField)] = [("FIRST_NAME", .firstName), ("LAST_NAME", .lastName), ("DATE_OF_BIRTH", .birthday),
                                                    ("NATIONALITIES", .nationalities), ("BIRTH_COUNTRY", .birthCountry),
                                                    ("BIRTH_CITY", .birthCity)]
        for (name, field) in named where all || fields.contains(name) { wanted.append(field) }
        if all || fields.contains(where: { $0.hasPrefix("ADDRESS_") }) {
            wanted += [.line1, .line2, .city, country == "IE" ? .county : .state, .postalCode]
        }
        return wanted
    }

    static func euIdentity(_ values: [String: String], country: String) -> StripeEuIdentityInput {
        func value(_ field: StripeEuFormField) -> String? { values[field.rawValue].flatMap { $0.isEmpty ? nil : $0 } }
        var input = StripeEuIdentityInput()
        input.firstName = value(.firstName); input.lastName = value(.lastName)
        if let birthday = value(.birthday).flatMap(StripeFormField.birthDate) {
            input.birthDay = birthday.day; input.birthMonth = birthday.month; input.birthYear = birthday.year
        }
        if let line1 = value(.line1), let city = value(.city), let postalCode = value(.postalCode) {
            input.address = StripeEuAddressInput(line1: line1, line2: value(.line2), city: city, state: value(.county) ?? value(.state),
                                                 postalCode: postalCode, country: country)
        }
        input.nationalities = value(.nationalities).map { $0.split(separator: ",").map(String.init) }
        input.birthCity = value(.birthCity); input.birthCountry = value(.birthCountry)
        return input
    }

    /// Required identifiers first, then each alternative group as a choice between its two sets.
    static func identifierForm(_ requirements: StripeIdentifierRequirements)
        -> (rows: [StripeEuFormViewController.Row], choices: [[String]]) {
        let invalid = Set(requirements.invalidIdentifiers)
        let groups = requirements.alternatives.filter { !$0.original.isEmpty && !$0.alternative.isEmpty }
        let grouped = Set(groups.flatMap { $0.original + $0.alternative })
        var seen = Set<String>()
        let single = (requirements.identifiers + requirements.alternatives.filter { !groups.contains($0) }.flatMap { $0.original + $0.alternative })
            .filter { !grouped.contains($0) && seen.insert($0).inserted }
        var rows = single.map { identifierRow($0, invalid: invalid, choice: nil) }
        var choices: [[String]] = []
        for (index, group) in groups.enumerated() {
            choices.append([group.original, group.alternative].map { $0.map(StripeIdentifierField.shortLabel).joined(separator: " + ") })
            rows += group.original.map { identifierRow($0, invalid: invalid, choice: (index, 0)) }
            rows += group.alternative.map { identifierRow($0, invalid: invalid, choice: (index, 1)) }
        }
        return (rows, choices)
    }

    private static func identifierRow(_ type: String, invalid: Set<String>, choice: (group: Int, option: Int)?)
        -> StripeEuFormViewController.Row {
        var row = StripeEuFormViewController.Row(key: type, label: StripeIdentifierField.label(type))
        row.keyboard = .asciiCapable; row.capitalization = .allCharacters
        row.error = invalid.contains(type) ? "This number wasn't accepted. Check it and try again." : nil
        row.choice = choice
        row.normalize = StripeIdentifierField.normalized
        row.valid = { StripeIdentifierField.valid($0, type: type) }
        return row
    }

    private static func row(_ field: StripeEuFormField) -> StripeEuFormViewController.Row {
        var row = StripeEuFormViewController.Row(key: field.rawValue, label: field.label)
        row.normalize = field.normalized; row.valid = field.valid
        switch field {
        case .name: row.content = .name; row.capitalization = .words
        case .phone: row.keyboard = .phonePad; row.content = .telephoneNumber; row.placeholder = "+49 151 23456789"
        case .firstName: row.content = .givenName; row.capitalization = .words
        case .lastName: row.content = .familyName; row.capitalization = .words
        case .birthday: row.keyboard = .numbersAndPunctuation; row.placeholder = "1990-03-15"
        case .line1: row.content = .streetAddressLine1; row.capitalization = .words
        case .line2: row.content = .streetAddressLine2; row.capitalization = .words
        case .city: row.content = .addressCity; row.capitalization = .words
        case .state, .county: row.content = .addressState; row.capitalization = .words
        case .postalCode: row.content = .postalCode; row.keyboard = .asciiCapable; row.capitalization = .allCharacters
        case .birthCity: row.capitalization = .words
        case .birthCountry: row.kind = .country(multiple: false)
        case .nationalities: row.kind = .country(multiple: true)
        }
        return row
    }

    private func euCollect(_ rows: [StripeEuFormViewController.Row], choices: [[String]] = [],
                           title: String) async throws -> [String: String] {
        let form = StripeEuFormViewController(rows: rows, choices: choices, title: title) { [weak self] in self?.onCancelWhileBusy?() }
        return try await show(form) { try await form.values() }
    }
}

/// The EU forms: text fields, country pickers, a fixed value, and choices between alternative identifier sets.
@MainActor
final class StripeEuFormViewController: UIViewController, UITextFieldDelegate, StripeFormScreen {
    struct Row {
        enum Kind { case text, country(multiple: Bool), fixed(String) }
        let key: String
        let label: String
        var kind = Kind.text
        var keyboard = UIKeyboardType.default
        var content: UITextContentType?
        var capitalization = UITextAutocapitalizationType.none
        var placeholder: String?
        /// Shown under the field from the start, for a value Stripe refused.
        var error: String?
        /// Shown only while the group's choice is this option.
        var choice: (group: Int, option: Int)?
        var normalize: (String) -> String = { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        var valid: (String) -> Bool = { _ in true }
    }

    private let rows: [Row]
    private let choices: [[String]]
    private var inputs: [String: UITextField] = [:]
    private var pickers: [String: UIButton] = [:]
    private var selections: [String: [String]] = [:]
    private var views: [String: [UIView]] = [:]
    private var segments: [UISegmentedControl] = []
    private let errorLabel = UILabel()
    private let button = UIButton(configuration: .filled())
    private var continuation: CheckedContinuation<[String: String], Error>?
    private var early: Result<[String: String], Error>?
    private var answered = false
    private var busy = false
    private var focused = false
    private let onBusyCancel: () -> Void

    init(rows: [Row], choices: [[String]] = [], title: String, onBusyCancel: @escaping () -> Void) {
        self.rows = rows; self.choices = choices; self.onBusyCancel = onBusyCancel
        super.init(nibName: nil, bundle: nil); self.title = title
    }
    required init?(coder: NSCoder) { nil }

    /// The customer's answer, once, keyed by row. Installed right after presentation, before any input can arrive.
    func values() async throws -> [String: String] {
        if let early { return try early.get() }
        return try await withCheckedThrowingContinuation { continuation = $0 }
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground
        navigationItem.largeTitleDisplayMode = .always
        navigationItem.leftBarButtonItem = UIBarButtonItem(systemItem: .cancel, primaryAction: UIAction { [weak self] _ in self?.cancel() })
        let scroll = UIScrollView(); scroll.translatesAutoresizingMaskIntoConstraints = false
        scroll.keyboardDismissMode = .interactive
        let stack = UIStackView(); stack.axis = .vertical; stack.spacing = 8; stack.translatesAutoresizingMaskIntoConstraints = false
        var configuration = button.configuration ?? .filled()
        configuration.title = "Continue"; configuration.cornerStyle = .large
        configuration.buttonSize = .large; configuration.imagePadding = 8
        button.configuration = configuration
        button.translatesAutoresizingMaskIntoConstraints = false
        button.addAction(UIAction { [weak self] _ in self?.submit() }, for: .touchUpInside)
        view.addSubview(scroll); scroll.addSubview(stack); view.addSubview(button)
        NSLayoutConstraint.activate([
            scroll.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor), scroll.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: view.trailingAnchor), scroll.bottomAnchor.constraint(equalTo: button.topAnchor, constant: -12),
            stack.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor, constant: 12),
            stack.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor, constant: -12),
            stack.leadingAnchor.constraint(equalTo: scroll.contentLayoutGuide.leadingAnchor, constant: 20),
            stack.trailingAnchor.constraint(equalTo: scroll.contentLayoutGuide.trailingAnchor, constant: -20),
            stack.widthAnchor.constraint(equalTo: scroll.frameLayoutGuide.widthAnchor, constant: -40),
            button.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 20),
            button.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -20),
            button.bottomAnchor.constraint(equalTo: view.keyboardLayoutGuide.topAnchor, constant: -12),
            button.heightAnchor.constraint(greaterThanOrEqualToConstant: 50)
        ])
        for row in rows {
            if let choice = row.choice, choice.group == segments.count, choice.group < choices.count {
                let control = UISegmentedControl(items: choices[choice.group])
                control.selectedSegmentIndex = 0
                control.addAction(UIAction { [weak self] _ in self?.refreshChoices() }, for: .valueChanged)
                segments.append(control); stack.addArrangedSubview(control); stack.setCustomSpacing(16, after: control)
            }
            let label = UILabel(); label.text = row.label; label.font = .preferredFont(forTextStyle: .footnote)
            label.textColor = .secondaryLabel; label.adjustsFontForContentSizeCategory = true; label.numberOfLines = 0
            let control: UIView
            switch row.kind {
            case .text: control = field(row)
            case let .country(multiple): control = picker(row, multiple: multiple)
            case let .fixed(value):
                let fixed = UILabel(); fixed.text = value; fixed.font = .preferredFont(forTextStyle: .body)
                fixed.adjustsFontForContentSizeCategory = true; fixed.numberOfLines = 0
                control = fixed
            }
            var rowViews: [UIView] = [label, control]
            stack.addArrangedSubview(label); stack.addArrangedSubview(control)
            if let error = row.error {
                let hint = UILabel(); hint.text = error; hint.textColor = .systemRed; hint.numberOfLines = 0
                hint.font = .preferredFont(forTextStyle: .footnote); hint.adjustsFontForContentSizeCategory = true
                stack.addArrangedSubview(hint); rowViews.append(hint)
            }
            stack.setCustomSpacing(16, after: rowViews.last!)
            views[row.key, default: []] += rowViews
        }
        errorLabel.textColor = .systemRed; errorLabel.numberOfLines = 0; errorLabel.font = .preferredFont(forTextStyle: .footnote)
        stack.addArrangedSubview(errorLabel)
        refreshChoices()
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        guard !answered, !focused else { return }
        focused = true
        textFields.first?.becomeFirstResponder()
    }

    func textFieldShouldReturn(_ textField: UITextField) -> Bool {
        let fields = textFields
        guard let index = fields.firstIndex(where: { $0 === textField }) else { return true }
        if index + 1 < fields.count { fields[index + 1].becomeFirstResponder() } else { submit() }
        return true
    }

    func showBusy(_ message: String?) {
        var configuration = button.configuration ?? .filled()
        configuration.showsActivityIndicator = true
        configuration.title = message ?? "Continue"
        button.configuration = configuration
        button.isUserInteractionEnabled = false
        busy = true
        inputs.values.forEach { $0.isEnabled = false }
        pickers.values.forEach { $0.isEnabled = false }
        segments.forEach { $0.isEnabled = false }
        UIAccessibility.post(notification: .announcement, argument: message ?? "Working")
    }

    func abandon() { if !answered { finish(.failure(StripeNativeError.cancelled)) } }

    private func cancel() {
        if !answered { finish(.failure(StripeNativeError.cancelled)) } else if busy { onBusyCancel() }
    }

    private var textFields: [UITextField] {
        rows.filter { visible($0) }.compactMap { inputs[$0.key] }
    }

    private func visible(_ row: Row) -> Bool {
        guard let choice = row.choice, choice.group < segments.count else { return true }
        return segments[choice.group].selectedSegmentIndex == choice.option
    }

    private func refreshChoices() {
        for row in rows { views[row.key]?.forEach { $0.isHidden = !visible(row) } }
    }

    private func field(_ row: Row) -> UITextField {
        let input = UITextField(); input.borderStyle = .none; input.accessibilityLabel = row.label
        input.backgroundColor = .secondarySystemBackground; input.layer.cornerRadius = 12
        input.leftView = UIView(frame: CGRect(x: 0, y: 0, width: 14, height: 1)); input.leftViewMode = .always
        input.font = .preferredFont(forTextStyle: .body); input.adjustsFontForContentSizeCategory = true
        input.autocorrectionType = .no; input.spellCheckingType = .no
        input.autocapitalizationType = row.capitalization; input.keyboardType = row.keyboard
        input.textContentType = row.content; input.placeholder = row.placeholder
        input.heightAnchor.constraint(greaterThanOrEqualToConstant: 50).isActive = true
        input.returnKeyType = .next; input.delegate = self
        inputs[row.key] = input
        return input
    }

    private func picker(_ row: Row, multiple: Bool) -> UIButton {
        var configuration = UIButton.Configuration.gray()
        configuration.cornerStyle = .large; configuration.baseForegroundColor = .label
        let control = UIButton(configuration: configuration)
        control.contentHorizontalAlignment = .leading; control.accessibilityLabel = row.label
        control.heightAnchor.constraint(greaterThanOrEqualToConstant: 50).isActive = true
        control.addAction(UIAction { [weak self] _ in
            guard let self else { return }
            let list = StripeCountryListViewController(title: row.label, multiple: multiple,
                                                       selected: self.selections[row.key] ?? []) { [weak self] codes in
                self?.selections[row.key] = codes; self?.refreshPicker(row.key)
            }
            self.view.endEditing(true)
            self.navigationController?.pushViewController(list, animated: true)
        }, for: .touchUpInside)
        pickers[row.key] = control
        refreshPicker(row.key)
        return control
    }

    private func refreshPicker(_ key: String) {
        let codes = selections[key] ?? []
        let names = codes.map { Locale.current.localizedString(forRegionCode: $0) ?? $0 }
        pickers[key]?.configuration?.title = names.isEmpty ? "Choose" : names.joined(separator: ", ")
    }

    private func submit() {
        guard !answered else { return }
        var values: [String: String] = [:]
        for row in rows where visible(row) {
            let raw: String
            switch row.kind {
            case .fixed: continue
            case .text: raw = inputs[row.key]?.text ?? ""
            case .country: raw = (selections[row.key] ?? []).joined(separator: ",")
            }
            let value = row.normalize(raw)
            guard row.valid(value) else {
                errorLabel.text = "Check this entry: \(row.label)."
                inputs[row.key]?.becomeFirstResponder()
                UIAccessibility.post(notification: .announcement, argument: errorLabel.text)
                return
            }
            values[row.key] = value
        }
        errorLabel.text = nil
        view.endEditing(true)
        showBusy(nil)
        finish(.success(values))
    }

    private func finish(_ result: Result<[String: String], Error>) {
        guard !answered else { return }
        answered = true
        inputs.values.forEach { $0.text = nil }
        selections = [:]
        guard let continuation else { early = result; return }
        self.continuation = nil
        continuation.resume(with: result)
    }
}

/// Every ISO region the device can name, searchable; one or several picked.
@MainActor
private final class StripeCountryListViewController: UITableViewController, UISearchResultsUpdating {
    private static let countries: [(code: String, name: String)] = Locale.isoRegionCodes
        .filter { StripeNativeValue.matches($0, "[A-Z]{2}") }
        .compactMap { code in Locale.current.localizedString(forRegionCode: code).map { (code, $0) } }
        .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    private static let limit = 10
    private let multiple: Bool
    private var selected: [String]
    private var shown = countries
    private let onChange: ([String]) -> Void

    init(title: String, multiple: Bool, selected: [String], onChange: @escaping ([String]) -> Void) {
        self.multiple = multiple; self.selected = selected; self.onChange = onChange
        super.init(style: .insetGrouped); self.title = title
    }
    required init?(coder: NSCoder) { nil }

    override func viewDidLoad() {
        super.viewDidLoad()
        navigationItem.largeTitleDisplayMode = .never
        tableView.register(UITableViewCell.self, forCellReuseIdentifier: "country")
        let search = UISearchController(searchResultsController: nil)
        search.searchResultsUpdater = self; search.obscuresBackgroundDuringPresentation = false
        search.hidesNavigationBarDuringPresentation = false
        navigationItem.searchController = search; navigationItem.hidesSearchBarWhenScrolling = false
    }

    func updateSearchResults(for searchController: UISearchController) {
        let query = searchController.searchBar.text?.trimmingCharacters(in: .whitespaces) ?? ""
        shown = query.isEmpty ? Self.countries : Self.countries.filter {
            $0.name.localizedCaseInsensitiveContains(query) || $0.code.caseInsensitiveCompare(query) == .orderedSame
        }
        tableView.reloadData()
    }

    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int { shown.count }

    override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(withIdentifier: "country", for: indexPath)
        var content = cell.defaultContentConfiguration()
        content.text = shown[indexPath.row].name
        cell.contentConfiguration = content
        cell.accessoryType = selected.contains(shown[indexPath.row].code) ? .checkmark : .none
        return cell
    }

    override func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        let code = shown[indexPath.row].code
        guard multiple else {
            selected = [code]; onChange(selected)
            navigationController?.popViewController(animated: true)
            return
        }
        if let index = selected.firstIndex(of: code) { selected.remove(at: index) }
        else if selected.count < Self.limit { selected.append(code) }
        onChange(selected)
        tableView.reloadRows(at: [indexPath], with: .none)
    }
}
