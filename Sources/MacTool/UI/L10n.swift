import Foundation

/// Bilingual strings. The app follows the system language: Chinese (any
/// variant) gets Traditional Chinese, everything else gets English.
enum L10n {
    static let isChinese: Bool = {
        if let forced = ProcessInfo.processInfo.environment["MACTOOL_LANG"] {
            return forced.hasPrefix("zh")
        }
        return Locale.preferredLanguages.first?.hasPrefix("zh") ?? false
    }()
}

/// `L("繁中", "English")`
@inline(__always)
func L(_ zh: String, _ en: String) -> String {
    L10n.isChinese ? zh : en
}
