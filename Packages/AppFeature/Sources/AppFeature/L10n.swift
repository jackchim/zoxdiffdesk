import Foundation

/// Text shown by AppFeature, from the String Catalog in its own bundle (English and Simplified
/// Chinese). `ci/check-strings.sh` checks that every key used here is translated.
func L(_ key: String) -> String {
    stringsBundle().localizedString(forKey: key, value: nil, table: nil)
}

/// The bundle holding the compiled catalog; tests read its Chinese table directly (M3-08).
func stringsBundle() -> Bundle { .module }

/// The text for `key` in one localization, such as "zh-Hans", whatever the user's language.
/// SwiftPM may store the folder in lower case ("zh-hans.lproj"), so the name is matched without
/// regard to case.
func localizedText(_ key: String, in localization: String) -> String? {
    let strings = stringsBundle()
    guard let name = strings.localizations.first(where: { $0.caseInsensitiveCompare(localization) == .orderedSame }),
          let path = strings.path(forResource: name, ofType: "lproj"),
          let bundle = Bundle(path: path) else { return nil }
    return bundle.localizedString(forKey: key, value: nil, table: nil)
}

/// A localized format string filled with `args`.
func L(_ key: String, _ args: any CVarArg...) -> String {
    String(format: L(key), locale: Locale.current, arguments: args)
}
