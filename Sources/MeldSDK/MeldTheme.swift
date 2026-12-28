import Foundation
import os

/// How the payment form should look. Pass it to `Meld.mount(_:into:applePay:theme:handlers:)`.
///
/// The same few semantic values on every Meld SDK (web, iOS, Android, React Native), so one brand
/// definition themes every platform. Every value is optional, and a value the SDK cannot use is
/// dropped on its own with a log line: a bad theme never throws and never blocks the payment form.
/// With no theme, or one with nothing valid in it, the form looks exactly as it does today.
///
/// Applied by the surfaces that can be themed, today the Banxa card form. A provider's hosted page
/// and the Apple Pay sheet keep their own look.
public struct MeldTheme: Equatable {
    /// Colours as hex strings: `#RGB`, `#RGBA`, `#RRGGBB` or `#RRGGBBAA`. Any other notation is ignored.
    public struct Colors: Equatable {
        /// The brand colour: the pay button, the focused field and the loader.
        public var primary: String?
        /// The form's background.
        public var background: String?
        /// Labels and typed text.
        public var text: String?
        /// A field's border at rest.
        public var border: String?
        /// A field's border and message when its value is invalid.
        public var error: String?

        public init(primary: String? = nil, background: String? = nil, text: String? = nil,
                    border: String? = nil, error: String? = nil) {
            self.primary = primary
            self.background = background
            self.text = text
            self.border = border
            self.error = error
        }
    }

    public var colors: Colors
    /// Corner radius of fields and buttons, in points, from 0 to 64.
    public var borderRadius: Double?
    /// A CSS font-family list, such as `"Inter, sans-serif"`. Letters, digits, spaces, commas,
    /// quotes, hyphens and underscores only. Applies where the form is drawn by a web view; Primer's
    /// native card form has no font setting and keeps the system font.
    public var fontFamily: String?

    public init(colors: Colors = Colors(), borderRadius: Double? = nil, fontFamily: String? = nil) {
        self.colors = colors
        self.borderRadius = borderRadius
        self.fontFamily = fontFamily
    }

    /// A theme from its JSON form, the object the web and React Native SDKs take:
    /// `["colors": ["primary": "#E11D48"], "borderRadius": 12, "fontFamily": "Inter, sans-serif"]`.
    /// Unknown keys and values of the wrong type are ignored.
    public init(json: [String: Any]) {
        let colors = json["colors"] as? [String: Any] ?? [:]
        self.init(
            colors: Colors(
                primary: colors["primary"] as? String, background: colors["background"] as? String,
                text: colors["text"] as? String, border: colors["border"] as? String,
                error: colors["error"] as? String),
            // A JSON boolean bridges to NSNumber too, and `true` is not a radius.
            borderRadius: (json["borderRadius"] as? NSNumber).flatMap { number in
                CFGetTypeID(number) == CFBooleanGetTypeID() ? nil : number.doubleValue
            },
            fontFamily: json["fontFamily"] as? String)
    }
}

/// A theme with everything unusable removed: what a surface may apply without checking again.
///
/// The values end up in a stylesheet (the web component's `custom-styles`) and in Primer's native
/// theme, so nothing reaches either unvalidated. The rules are the web SDK's, to the character, so
/// one theme object gives the same result on every platform.
struct MeldResolvedTheme: Equatable {
    var primary: String?
    var background: String?
    var text: String?
    var border: String?
    var error: String?
    var borderRadius: Double?
    var fontFamily: String?

    static let maxRadius = 64.0

    private static let logger = Logger(subsystem: "io.meld.sdk", category: "Theme")

    /// Nil when `theme` is nil or holds nothing valid, so a caller can treat both as "no theme".
    static func resolve(_ theme: MeldTheme?, warn: (String) -> Void = { name in
        logger.warning("theme.\(name, privacy: .public) ignored: not a supported value.")
    }) -> MeldResolvedTheme? {
        guard let theme else { return nil }
        func color(_ value: String?, _ name: String) -> String? {
            guard let value else { return nil }
            let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
            guard isHexColor(trimmed) else { warn("colors.\(name)"); return nil }
            return trimmed
        }
        var resolved = MeldResolvedTheme(
            primary: color(theme.colors.primary, "primary"),
            background: color(theme.colors.background, "background"),
            text: color(theme.colors.text, "text"),
            border: color(theme.colors.border, "border"),
            error: color(theme.colors.error, "error"))
        if let radius = theme.borderRadius {
            if radius.isFinite, radius >= 0, radius <= maxRadius { resolved.borderRadius = radius }
            else { warn("borderRadius") }
        }
        if let font = theme.fontFamily {
            let trimmed = font.trimmingCharacters(in: .whitespacesAndNewlines)
            if isFontFamily(trimmed) { resolved.fontFamily = trimmed }
            else { warn("fontFamily") }
        }
        return resolved == MeldResolvedTheme() ? nil : resolved
    }

    /// `#RGB`, `#RGBA`, `#RRGGBB` or `#RRGGBBAA`: the one colour notation every platform reads alike.
    static func isHexColor(_ value: String) -> Bool {
        guard value.hasPrefix("#") else { return false }
        let digits = value.dropFirst()
        return [3, 4, 6, 8].contains(digits.count) && digits.allSatisfy { $0.isASCII && $0.isHexDigit }
    }

    /// A font-family list and nothing else. The value is written into a stylesheet, so anything that
    /// could end the declaration or the rule (`; { } < > \ /` and parentheses) is refused outright.
    static func isFontFamily(_ value: String) -> Bool {
        guard (1...200).contains(value.count) else { return false }
        let allowed = value.allSatisfy { character in
            character.isASCII && (character.isLetter || character.isNumber || " ,'\"_-".contains(character))
        }
        guard allowed else { return false }
        // Each family is bare, or wrapped in one matching pair of quotes. A stray quote would open a
        // CSS string that never closes and swallow every declaration written after it.
        return value.split(separator: ",", omittingEmptySubsequences: false).allSatisfy { part in
            let family = part.trimmingCharacters(in: .whitespaces)
            let quotes = family.filter { $0 == "'" || $0 == "\"" }
            if quotes.isEmpty { return true }
            guard quotes.count == 2, family.count >= 2, let first = family.first, let last = family.last else { return false }
            return first == last && (first == "'" || first == "\"")
        }
    }
}
