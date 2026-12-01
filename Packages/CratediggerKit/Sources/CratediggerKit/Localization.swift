import Foundation

/// A text for the user, from the kit's String Catalog (Resources/Localizable.xcstrings).
/// English is the language in the code; other languages only need translations there.
func localized(_ text: String.LocalizationValue) -> String {
    String(localized: text, bundle: .module)
}
