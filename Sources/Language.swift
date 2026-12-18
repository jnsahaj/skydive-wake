import Combine
import Foundation

// Identifiers are also the .lproj names and persisted preferences. Keep them stable.
enum Language: String, CaseIterable {
    case english = "en"
    case simplifiedChinese = "zh-Hans"
    case traditionalChinese = "zh-Hant"
    case japanese = "ja"
    case spanish = "es"
    case french = "fr"
    case german = "de"

    // Endonyms stay recognizable even if the wrong interface language is selected.
    var name: String {
        switch self {
        case .english: return "English"
        case .simplifiedChinese: return "简体中文"
        case .traditionalChinese: return "繁體中文"
        case .japanese: return "日本語"
        case .spanish: return "Español"
        case .french: return "Français"
        case .german: return "Deutsch"
        }
    }

    static var interfacePreference: Language? {
        get { preference("interfaceLanguage") }
        set { UserDefaults.standard.set(newValue?.rawValue, forKey: "interfaceLanguage") }
    }

    static var wakePreference: Language {
        get { preference("wakeLanguage") ?? .english }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: "wakeLanguage") }
    }

    private static func preference(_ key: String) -> Language? {
        UserDefaults.standard.string(forKey: key).flatMap(Language.init(rawValue:))
    }
}

final class LanguageSettings: ObservableObject {
    var onChange: (() -> Void)?
    @Published var modelUnavailable = false
    @Published var interface = Language.interfacePreference {
        didSet {
            Language.interfacePreference = interface
            onChange?()
        }
    }
    @Published var wake = Language.wakePreference {
        didSet {
            Language.wakePreference = wake
            onChange?()
        }
    }

    var strings: Strings { Strings(language: interface) }
}

struct Strings {
    let language: Language?
    var bundle: Bundle = .main

    // Resolve the system choice explicitly. An empty localizations array can return English.
    func callAsFunction(_ key: String, _ arguments: String...) -> String {
        let english = bundle.localizedString(forKey: key, value: nil, table: nil,
                                             localizations: [Locale.Language(identifier: "en")])
        let id = language?.rawValue ?? bundle.preferredLocalizations.first ?? "en"
        let format = id == "en" ? english : bundle.localizedString(
            forKey: key, value: english, table: nil, localizations: [Locale.Language(identifier: id)])
        return arguments.isEmpty ? format : String(format: format, arguments: arguments)
    }
}
