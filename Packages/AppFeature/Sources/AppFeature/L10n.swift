import Foundation

/// Text shown by AppFeature, from its own bundle (English and Simplified Chinese).
/// `ci/check-strings.sh` checks that every key used here exists in both tables.
func L(_ key: String) -> String {
    Bundle.module.localizedString(forKey: key, value: nil, table: nil)
}

/// A localized format string filled with `args`.
func L(_ key: String, _ args: any CVarArg...) -> String {
    String(format: L(key), locale: Locale.current, arguments: args)
}
