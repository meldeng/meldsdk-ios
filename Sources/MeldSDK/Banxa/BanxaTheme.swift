import PrimerSDK
import UIKit

/// A Meld theme as each Banxa presenter applies it: Primer's design tokens for the web component,
/// and Primer's own theme object for its native card form.
enum BanxaTheme {

    // MARK: - Web component

    /// The theme as CSS declarations for the component's `custom-styles`, or an empty string.
    ///
    /// The token names and their order are the web SDK's (`sdk/src/adapters/banxa.js`), so the same
    /// theme produces the same declarations on every platform. Only tokens travel into Primer's
    /// nested shadow roots, which is why this sets tokens rather than selecting elements.
    static func declarations(_ theme: MeldResolvedTheme?) -> String {
        guard let theme else { return "" }
        var out = ""
        func declare(_ tokens: [String], _ value: String?) {
            guard let value else { return }
            tokens.forEach { out += "\($0):\(value);" }
        }
        declare(["--primer-color-brand"], theme.primary)
        declare(["--primer-color-background-primary"], theme.background)
        declare(["--primer-color-text-primary"], theme.text)
        declare(["--primer-color-border-outlined-default"], theme.border)
        declare(["--primer-color-border-outlined-error", "--primer-color-text-negative", "--primer-color-icon-negative"],
                theme.error)
        // `--primer-radius-button` is not in Primer's token sheet but is what its buttons read first.
        declare(["--primer-radius-base", "--primer-radius-small", "--primer-radius-medium", "--primer-radius-button"],
                theme.borderRadius.map { "\(cssNumber($0))px" })
        // Primer's components read the per-style font tokens, not the brand one: set them all.
        declare(["--primer-typography-brand", "--primer-typography-body-small-font",
                 "--primer-typography-body-medium-font", "--primer-typography-title-large-font"],
                theme.fontFamily)
        return out
    }

    /// `12` rather than `12.0`, as JavaScript prints it, so the stylesheet matches the web SDK's.
    static func cssNumber(_ value: Double) -> String {
        value == value.rounded() ? String(Int(value)) : String(value)
    }

    // MARK: - Native card form

    /// The theme as Primer's own, or nil to leave Primer's default (and its dark-mode colours) alone.
    ///
    /// Primer derives most of its form from a six-colour swatch, so each Meld colour goes to the one
    /// place that carries its meaning and no further:
    ///
    /// - `primary` is the swatch's `primary`: the pay button, the focused field and tinted text.
    /// - `text` is the swatch's `dark`, which Primer uses for titles, labels and typed text.
    /// - `background` is set on the sheet and the fields directly. The swatch's `light` would do it
    ///   too, but Primer also reads `light` for the pay button's label, which must stay legible on
    ///   `primary`.
    /// - `border` is the field border at rest, which otherwise follows `dark`.
    /// - `error` is the swatch's `error`.
    /// - `borderRadius` rounds the fields and the pay button, not the sheet itself.
    ///
    /// `fontFamily` has no counterpart: Primer's native theme takes font sizes only.
    static func primerTheme(_ theme: MeldResolvedTheme?) -> PrimerTheme? {
        primerThemeData(theme).map { PrimerTheme(with: $0) }
    }

    /// The values behind `primerTheme`, separate because `PrimerTheme` keeps what it was built from private.
    static func primerThemeData(_ theme: MeldResolvedTheme?) -> PrimerThemeData? {
        guard let theme else { return nil }
        let data = PrimerThemeData()
        if let primary = theme.primary.flatMap(color) { data.colors.primary = primary }
        if let text = theme.text.flatMap(color) { data.colors.dark = text }
        if let error = theme.error.flatMap(color) { data.colors.error = error }
        if let background = theme.background.flatMap(color) {
            data.view.backgroundColor = background
            data.input.backgroundColor = background
        }
        if let border = theme.border.flatMap(color) { data.input.border.defaultColor = border }
        if let radius = theme.borderRadius {
            data.input.cornerRadius = CGFloat(radius)
            data.buttons.main.cornerRadius = CGFloat(radius)
        }
        return data
    }

    /// A validated hex colour (`#RGB`, `#RGBA`, `#RRGGBB`, `#RRGGBBAA`) as a `UIColor`.
    static func color(_ hex: String) -> UIColor? {
        var digits = String(hex.dropFirst())
        if digits.count == 3 || digits.count == 4 { digits = digits.map { "\($0)\($0)" }.joined() }
        if digits.count == 6 { digits += "ff" }
        guard digits.count == 8, let value = UInt32(digits, radix: 16) else { return nil }
        return UIColor(
            red: CGFloat((value >> 24) & 0xff) / 255, green: CGFloat((value >> 16) & 0xff) / 255,
            blue: CGFloat((value >> 8) & 0xff) / 255, alpha: CGFloat(value & 0xff) / 255)
    }
}
