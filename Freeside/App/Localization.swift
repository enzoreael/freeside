import Foundation

/// Simplified Chinese localization (zh-Hans) added 2027-01-02.
///
/// Most words on screen are plain English strings that the shared views
/// (`Row`, `Pill`, `SheetHeader`, …) look up as `LocalizedStringKey`s.
/// Sentences built with interpolation cannot be looked up after the fact,
/// so those are built through here instead: the English sentence with
/// `%@` / `%lld` placeholders is the key in `Localizable.xcstrings`,
/// and the arguments are filled into the translation.
///
/// With no translation for a key, the English key itself is used, so
/// names, Bundle IDs and other values pass through unchanged.
nonisolated func L(_ key: String, _ args: CVarArg...) -> String {
    let format = NSLocalizedString(key, comment: "")
    return args.isEmpty ? format : String(format: format, arguments: args)
}
