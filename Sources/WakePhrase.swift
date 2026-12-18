import Foundation

extension Language {
    var speechLocale: Locale {
        let id: String
        switch self {
        case .english: id = "en-US"
        case .simplifiedChinese: id = "zh-CN"
        case .traditionalChinese: id = "zh-TW"
        case .japanese: id = "ja-JP"
        case .spanish: id = "es-ES"
        case .french: id = "fr-FR"
        case .german: id = "de-DE"
        }
        return Locale(identifier: id)
    }

    var phrase: String {
        switch self {
        case .english: return "Hey Skydive"
        case .simplifiedChinese, .traditionalChinese: return "你好，Skydive"
        case .japanese: return "ねえ、スカイダイブ"
        case .spanish: return "Hola Skydive"
        case .french: return "Bonjour Skydive"
        case .german: return "Hallo Skydive"
        }
    }

    var hints: [String] {
        // An all-Mandarin alternative for models that struggle with mixed-language speech.
        switch self {
        case .simplifiedChinese: return [phrase, "Skydive", "你好，跳伞助手"]
        case .traditionalChinese: return [phrase, "Skydive", "你好，跳傘助手"]
        default: return [phrase, "Skydive"]
        }
    }

    // A greeting is required outside English. CJK transcripts can omit all spaces.
    private var pattern: String {
        switch self {
        case .english:
            // Preserve the original English mishearings and standalone initial "Skydive".
            return #"(?:\b(?:hey|hi|hay|eh|okay|ok|play|pay|they)\s+|^\s*)sky\s*(?:dive|diver|dived|drive)\b"#
        case .simplifiedChinese, .traditionalChinese:
            return #"你\s*好\s*(?:sky\s*dive|跳\s*[伞傘]\s*助\s*手)(?![\p{Latin}\p{N}])"#
        case .japanese:
            return #"(?:ねえ|ねぇ|ねー|ネエ|ネー)\s*(?:スカイ\s*ダイ[ブヴ]|sky\s*dive)(?![\p{Latin}\p{N}])"#
        case .spanish: return #"\bhola\s+sky\s*dive\b"#
        case .french: return #"\bbonjour\s+sky\s*dive\b"#
        case .german: return #"\bhallo\s+sky\s*dive\b"#
        }
    }

    func matches(_ text: String) -> Bool {
        let normalized = text.folding(options: [.widthInsensitive, .caseInsensitive], locale: speechLocale)
            .replacingOccurrences(of: #"[^\p{L}\p{M}\p{N}]+"#, with: " ", options: .regularExpression)
        return normalized.range(of: pattern, options: .regularExpression) != nil
    }
}
