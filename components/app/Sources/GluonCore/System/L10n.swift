import Foundation

/// Localized string lookup. Keys are the English text; `pt-BR.lproj/Localizable.strings` holds translations.
/// Format arguments use `%@` / `%lld` style specifiers.
public func L(_ key: String, _ args: CVarArg...) -> String {
    let format = Bundle.main.localizedString(forKey: key, value: key, table: nil)
    return args.isEmpty ? format : String(format: format, arguments: args)
}
