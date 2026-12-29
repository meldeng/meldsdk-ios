import PrimerSDK
import UIKit
import XCTest

@testable import MeldSDK

/// The integrator's theme, from the public value to what each Banxa presenter applies.
///
/// Two things must hold whatever the theme is: with no theme nothing about the form changes, and a
/// value the SDK cannot use is dropped on its own instead of failing the mount or reaching the page.
final class MeldThemeTests: XCTestCase {

    private let full = MeldTheme(
        colors: .init(primary: "#E11D48", background: "#FFF7ED", text: "#3B0764", border: "#F59E0B", error: "#7C2D12"),
        borderRadius: 20,
        fontFamily: "Georgia, serif")

    private func resolve(_ theme: MeldTheme?) -> (MeldResolvedTheme?, [String]) {
        var warnings: [String] = []
        let resolved = MeldResolvedTheme.resolve(theme) { warnings.append($0) }
        return (resolved, warnings)
    }

    // MARK: - Validation

    func testNoThemeAndAnEmptyThemeBothResolveToNothing() {
        XCTAssertNil(resolve(nil).0)
        XCTAssertNil(resolve(MeldTheme()).0)
        XCTAssertEqual(resolve(MeldTheme()).1, [])
    }

    func testAFullThemeResolvesUnchangedAndWithoutWarnings() {
        let (resolved, warnings) = resolve(full)
        XCTAssertEqual(resolved, MeldResolvedTheme(
            primary: "#E11D48", background: "#FFF7ED", text: "#3B0764", border: "#F59E0B", error: "#7C2D12",
            borderRadius: 20, fontFamily: "Georgia, serif"))
        XCTAssertEqual(warnings, [])
    }

    func testEveryHexLengthIsAcceptedAndSurroundingSpaceIsTrimmed() {
        let theme = MeldTheme(colors: .init(primary: " #abc ", background: "#ABCD", text: "#a1b2c3", border: "#A1B2C3D4"))
        let (resolved, warnings) = resolve(theme)
        XCTAssertEqual(resolved?.primary, "#abc")
        XCTAssertEqual(resolved?.background, "#ABCD")
        XCTAssertEqual(resolved?.text, "#a1b2c3")
        XCTAssertEqual(resolved?.border, "#A1B2C3D4")
        XCTAssertEqual(warnings, [])
    }

    func testInvalidValuesAreDroppedOneByOneAndTheRestStillApplies() {
        let theme = MeldTheme(
            colors: .init(
                primary: "red", background: "rgb(0,0,0)", text: "#12345", border: "#F59E0B",
                error: "#fff;} body{display:none"),
            borderRadius: 500,
            fontFamily: "Arial; } * { display: none")
        let (resolved, warnings) = resolve(theme)

        XCTAssertEqual(resolved, MeldResolvedTheme(border: "#F59E0B"))
        XCTAssertEqual(warnings, ["colors.primary", "colors.background", "colors.text", "colors.error", "borderRadius", "fontFamily"])
    }

    func testRadiusBoundsAreInclusiveAndNonFiniteValuesAreRefused() {
        XCTAssertEqual(resolve(MeldTheme(borderRadius: 0)).0?.borderRadius, 0)
        XCTAssertEqual(resolve(MeldTheme(borderRadius: 64)).0?.borderRadius, 64)
        XCTAssertNil(resolve(MeldTheme(borderRadius: -1)).0)
        XCTAssertNil(resolve(MeldTheme(borderRadius: 64.5)).0)
        XCTAssertNil(resolve(MeldTheme(borderRadius: .nan)).0)
        XCTAssertNil(resolve(MeldTheme(borderRadius: .infinity)).0)
    }

    func testAFontListMayCarryQuotesButNothingThatEndsADeclaration() {
        XCTAssertEqual(resolve(MeldTheme(fontFamily: "'Helvetica Neue', \"Open Sans\", sans-serif")).0?.fontFamily,
                       "'Helvetica Neue', \"Open Sans\", sans-serif")
        for bad in ["", "   ", "url(x)", "a;b", "a{b}", "a</style>", "a\\b", String(repeating: "a", count: 201)] {
            XCTAssertNil(resolve(MeldTheme(fontFamily: bad)).0, "\(bad) must be refused")
        }
    }

    func testAFontWithAStrayQuoteIsRefusedWithAWarning() {
        for bad in ["Inter\"", "'Open Sans", "'Open Sans\", serif", "Inter, 'Open' Sans'"] {
            let (resolved, warnings) = resolve(MeldTheme(fontFamily: bad))
            XCTAssertNil(resolved, "\(bad) must be refused")
            XCTAssertEqual(warnings, ["fontFamily"])
        }
    }

    // MARK: - JSON form (the React Native bridge)

    func testTheJSONFormReadsTheSameShapeTheWebSDKTakes() {
        let theme = MeldTheme(json: [
            "colors": ["primary": "#E11D48", "background": "#FFF7ED", "text": "#3B0764", "border": "#F59E0B", "error": "#7C2D12"],
            "borderRadius": 20,
            "fontFamily": "Georgia, serif",
        ])
        XCTAssertEqual(theme, full)
    }

    func testTheJSONFormIgnoresUnknownKeysAndWrongTypes() {
        let theme = MeldTheme(json: [
            "colors": ["primary": 0xE11D48, "text": "#3B0764", "shadow": "#000"] as [String: Any],
            "borderRadius": "20",
            "fontFamily": ["Georgia"],
            "spacing": 4,
        ])
        XCTAssertEqual(theme, MeldTheme(colors: .init(text: "#3B0764")))
        XCTAssertEqual(MeldTheme(json: ["colors": "blue"]), MeldTheme())
        XCTAssertEqual(MeldTheme(json: ["borderRadius": true]), MeldTheme(), "a boolean is not a radius")
        XCTAssertEqual(MeldTheme(json: ["borderRadius": 12.5]).borderRadius, 12.5)
    }

    // MARK: - Web component: custom-styles

    func testDeclarationsMatchTheWebSDKTokenForToken() {
        // The exact string the web SDK writes inside `primer-checkout{…}` for the same theme
        // (sdk/meld-sdk.test.js in meldsdk), so one theme renders alike on every platform.
        XCTAssertEqual(
            BanxaTheme.declarations(resolve(full).0),
            "--primer-color-brand:#E11D48;"
                + "--primer-color-background-primary:#FFF7ED;"
                + "--primer-color-text-primary:#3B0764;"
                + "--primer-color-border-outlined-default:#F59E0B;"
                + "--primer-color-border-outlined-error:#7C2D12;"
                + "--primer-color-text-negative:#7C2D12;"
                + "--primer-color-icon-negative:#7C2D12;"
                + "--primer-radius-base:20px;--primer-radius-small:20px;--primer-radius-medium:20px;--primer-radius-button:20px;"
                + "--primer-typography-brand:Georgia, serif;"
                + "--primer-typography-body-small-font:Georgia, serif;"
                + "--primer-typography-body-medium-font:Georgia, serif;"
                + "--primer-typography-title-large-font:Georgia, serif;")
    }

    func testDeclarationsCoverOnlyWhatTheThemeSets() {
        XCTAssertEqual(BanxaTheme.declarations(nil), "")
        XCTAssertEqual(BanxaTheme.declarations(resolve(MeldTheme(colors: .init(primary: "#000"))).0), "--primer-color-brand:#000;")
        XCTAssertTrue(BanxaTheme.declarations(resolve(MeldTheme(borderRadius: 12.5)).0).contains("--primer-radius-base:12.5px;"))
    }

    func testWithoutAThemeTheBootstrapPageIsUnchanged() {
        let plain = BanxaWebCheckoutPresenter.bootstrapHtml(bundleJs: "/*bundle*/", themeCss: "/*theme*/", clientToken: "tok")
        let empty = BanxaWebCheckoutPresenter.bootstrapHtml(
            bundleJs: "/*bundle*/", themeCss: "/*theme*/", clientToken: "tok", theme: resolve(MeldTheme()).0)

        XCTAssertEqual(plain, empty)
        XCTAssertFalse(plain.contains("--primer-color-brand"))
        // The SDK's own phone tuning is still the whole rule.
        XCTAssertTrue(plain.contains("'--primer-radius-button:12px;',\n      '}'"))
    }

    func testTheThemeFollowsTheBuiltInTuningInTheSameRuleSoItWins() throws {
        let html = BanxaWebCheckoutPresenter.bootstrapHtml(
            bundleJs: "/*bundle*/", themeCss: "/*theme*/", clientToken: "tok", theme: resolve(full).0)

        let builtIn = try XCTUnwrap(html.range(of: "'--primer-radius-button:12px;',"))
        let themed = try XCTUnwrap(html.range(of: "--primer-radius-button:20px;"))
        let close = try XCTUnwrap(html.range(of: "'}'\n    ].join('')"))
        XCTAssertTrue(builtIn.upperBound <= themed.lowerBound, "a later declaration wins, so the theme comes second")
        XCTAssertTrue(themed.upperBound <= close.lowerBound, "and inside the same primer-checkout rule")
        XCTAssertTrue(html.contains("--primer-color-brand:#E11D48;"))
    }

    func testWithAThemePrimersDefaultsAreDeclaredAgainOnTheThemedElement() throws {
        let css = "/* c */\n:root,primer-checkout{--primer-color-focus:var(--primer-color-brand);--primer-space-medium:12px}"
        let html = BanxaWebCheckoutPresenter.bootstrapHtml(
            bundleJs: "/*bundle*/", themeCss: css, clientToken: "tok", theme: resolve(full).0)

        let open = try XCTUnwrap(html.range(of: "'primer-checkout{',"))
        let defaults = try XCTUnwrap(
            html.range(of: "'--primer-color-focus:var(--primer-color-brand);--primer-space-medium:12px;',"))
        let builtIn = try XCTUnwrap(html.range(of: "'--primer-space-medium:14px;',"))
        let themed = try XCTUnwrap(html.range(of: "--primer-color-brand:#E11D48;"))
        // Defaults first, then the SDK's tuning, then the theme: each later one wins.
        XCTAssertTrue(open.upperBound <= defaults.lowerBound)
        XCTAssertTrue(defaults.upperBound <= builtIn.lowerBound)
        XCTAssertTrue(builtIn.upperBound <= themed.lowerBound)
    }

    func testWithoutAThemePrimersDefaultsAreNotDeclaredAgain() {
        let css = ":root,primer-checkout{--primer-color-focus:var(--primer-color-brand)}"
        let html = BanxaWebCheckoutPresenter.bootstrapHtml(bundleJs: "/*bundle*/", themeCss: css, clientToken: "tok")

        XCTAssertFalse(html.contains("'--primer-color-focus:var(--primer-color-brand);',"))
    }

    func testAQuotedFontCannotEndTheScriptStringItIsWrittenInto() {
        let html = BanxaWebCheckoutPresenter.bootstrapHtml(
            bundleJs: "/*bundle*/", themeCss: "/*theme*/", clientToken: "tok",
            theme: resolve(MeldTheme(fontFamily: "'Helvetica Neue', sans-serif")).0)

        XCTAssertTrue(html.contains("--primer-typography-title-large-font:\\'Helvetica Neue\\', sans-serif;',"))
    }

    // MARK: - Native card form: Primer's theme

    func testWithoutAThemePrimerKeepsItsOwn() {
        XCTAssertNil(BanxaTheme.primerThemeData(nil))
        XCTAssertNil(BanxaTheme.primerTheme(resolve(MeldTheme()).0))
        // Primer's result screens stay off either way.
        for settings in [BanxaPrimerCardSession.settings(), BanxaPrimerCardSession.settings(theme: resolve(full).0)] {
            XCTAssertFalse(settings.uiOptions.isSuccessScreenEnabled)
            XCTAssertFalse(settings.uiOptions.isErrorScreenEnabled)
            XCTAssertTrue(settings.uiOptions.isInitScreenEnabled)
        }
    }

    func testEachColourGoesToThePartOfPrimersThemeThatCarriesIt() throws {
        let data = try XCTUnwrap(BanxaTheme.primerThemeData(resolve(full).0))

        assertColor(data.colors.primary, 0xE1, 0x1D, 0x48)
        assertColor(data.colors.dark, 0x3B, 0x07, 0x64)
        assertColor(data.colors.error, 0x7C, 0x2D, 0x12)
        assertColor(try XCTUnwrap(data.view.backgroundColor), 0xFF, 0xF7, 0xED)
        assertColor(try XCTUnwrap(data.input.backgroundColor), 0xFF, 0xF7, 0xED)
        assertColor(try XCTUnwrap(data.input.border.defaultColor), 0xF5, 0x9E, 0x0B)
        XCTAssertEqual(data.input.cornerRadius, 20)
        XCTAssertEqual(data.buttons.main.cornerRadius, 20)
        // The sheet keeps its own corners, and the pay button's label keeps Primer's contrast colour.
        XCTAssertNil(data.view.cornerRadius)
        XCTAssertNil(data.buttons.main.text.defaultColor)
    }

    func testAPartialThemeLeavesTheRestOfPrimersDefaultsAlone() throws {
        let defaults = PrimerThemeData()
        let data = try XCTUnwrap(BanxaTheme.primerThemeData(resolve(MeldTheme(colors: .init(primary: "#E11D48"))).0))

        assertColor(data.colors.primary, 0xE1, 0x1D, 0x48)
        XCTAssertEqual(data.colors.dark, defaults.colors.dark)
        XCTAssertEqual(data.colors.error, defaults.colors.error)
        XCTAssertNil(data.view.backgroundColor)
        XCTAssertNil(data.input.backgroundColor)
        XCTAssertNil(data.input.border.defaultColor)
        XCTAssertNil(data.input.cornerRadius)
        XCTAssertNil(data.buttons.main.cornerRadius)
    }

    func testHexColoursParseInEveryLength() throws {
        assertColor(try XCTUnwrap(BanxaTheme.color("#fff")), 0xFF, 0xFF, 0xFF)
        assertColor(try XCTUnwrap(BanxaTheme.color("#1a2B3c")), 0x1A, 0x2B, 0x3C)
        assertColor(try XCTUnwrap(BanxaTheme.color("#f008")), 0xFF, 0x00, 0x00, alpha: 0x88)
        assertColor(try XCTUnwrap(BanxaTheme.color("#11223380")), 0x11, 0x22, 0x33, alpha: 0x80)
    }

    // MARK: - From mount to the presenter

    func testTheThemeGivenAtMountReachesThePresenter() throws {
        final class Recording: BanxaCheckoutPresenter {
            let capabilities = MeldCapabilities(embeddable: false, surface: "recording", requiresUserGesture: true)
            var theme: MeldTheme?
            final class Session: MeldProviderSession { func unmount() {} }
            func present(order: MeldOrder, context: MeldMountContext, handlers: MeldEventHandlers) throws -> MeldProviderSession {
                theme = context.theme
                return Session()
            }
        }
        let order = try MeldOrder.from(jsonData: JSONSerialization.data(withJSONObject: [
            "id": "order-1", "paymentMethodType": "CREDIT_DEBIT_CARD", "payload": ["serviceProvider": "BANXA"],
            "paymentMethodResponseDetails": ["renderMode": "IFRAME", "sdkSessionToken": "primer-token"],
        ]))
        let presenter = Recording()
        let adapter = BanxaCardAdapter(presenter: presenter)

        _ = try adapter.mount(order: order, context: MeldMountContext(host: nil, applePay: nil, theme: full), handlers: .init())
        XCTAssertEqual(presenter.theme, full)

        _ = try adapter.mount(order: order, context: MeldMountContext(host: nil, applePay: nil), handlers: .init())
        XCTAssertNil(presenter.theme)
    }

    private func assertColor(_ color: UIColor, _ red: Int, _ green: Int, _ blue: Int, alpha: Int = 0xFF,
                             file: StaticString = #filePath, line: UInt = #line) {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        XCTAssertTrue(color.getRed(&r, green: &g, blue: &b, alpha: &a), file: file, line: line)
        XCTAssertEqual([r, g, b, a].map { Int(($0 * 255).rounded()) }, [red, green, blue, alpha], file: file, line: line)
    }
}
