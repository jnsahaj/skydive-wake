// Runs against the packaged resources without starting the app or requesting permissions.
import Foundation
import AVFoundation
import Speech

let bundle = Bundle.main
let resources = bundle.resourceURL!
let languages = Language.allCases
precondition(bundle.developmentLocalization == "en")
precondition(Set(bundle.localizations) == Set(languages.map(\.rawValue)), "Unexpected bundled languages")

func read(_ table: String, _ language: Language) throws -> [String: String] {
    let url = resources.appendingPathComponent("\(language.rawValue).lproj/\(table).strings")
    let data = try Data(contentsOf: url)
    return try PropertyListSerialization.propertyList(from: data, format: nil) as! [String: String]
}

let english = try read("Localizable", .english)
// Check literal call sites too, so a key missing from every translation cannot slip through.
var used: Set<String> = []
for file in try FileManager.default.contentsOfDirectory(atPath: "Sources") where file.hasSuffix(".swift") {
    let source = try String(contentsOfFile: "Sources/" + file, encoding: .utf8)
    for match in source.matches(of: #/strings\("([^"]+)"/#) {
        used.insert(String(match.1))
    }
}
precondition(used == Set(english.keys), "Unmatched keys: \(used.symmetricDifference(english.keys))")
let privacy = try read("InfoPlist", .english)
precondition(Set(privacy.keys) == ["NSMicrophoneUsageDescription", "NSSpeechRecognitionUsageDescription"])
for (key, value) in privacy {
    precondition(bundle.infoDictionary?[key] as? String == value, "Info.plist fallback: \(key)")
}

// Exercise the OS status mappings without requesting authorization or opening a device.
precondition(Permission(SFSpeechRecognizerAuthorizationStatus.denied) == .denied)
precondition(Permission(SFSpeechRecognizerAuthorizationStatus.notDetermined) == .notAsked)
precondition(Permission(SFSpeechRecognizerAuthorizationStatus.restricted) == .restricted)
precondition(Permission(SFSpeechRecognizerAuthorizationStatus.authorized) == .granted)
precondition(Permission(AVAuthorizationStatus.denied) == .denied)
precondition(Permission(AVAuthorizationStatus.notDetermined) == .notAsked)
precondition(Permission(AVAuthorizationStatus.restricted) == .restricted)
precondition(Permission(AVAuthorizationStatus.authorized) == .granted)
let states: [Permission] = [.granted, .denied, .restricted, .notAsked]

for language in languages {
    let ui = try read("Localizable", language)
    let info = try read("InfoPlist", language)
    let strings = Strings(language: language, bundle: bundle)
    precondition(ui.keys == english.keys && info.keys == privacy.keys, "Missing keys: \(language)")
    for (key, text) in ui.merging(info, uniquingKeysWith: { _, _ in fatalError("Duplicate key") }) {
        precondition(!text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, "\(language): \(key)")
        if let original = english[key] {
            let parts = text.components(separatedBy: "%@")
            precondition(parts.count == original.components(separatedBy: "%@").count &&
                         !parts.joined().contains("%"), "Invalid arguments: \(language) \(key)")
            precondition(strings(key) == text, "Wrong lookup: \(language) \(key) got \(strings(key))")
        }
    }
    for ax in [true, false] {
        for mic in states {
            for speech in states {
                let access = WakeAccess(accessibility: ax, microphone: mic, speech: speech)
                let expected = !ax ? ui["permission.accessibility"] :
                    speech != .granted ? ui["permission.speech"] :
                    mic != .granted ? ui["permission.microphone"] : nil
                precondition(access.canListen == (expected == nil))
                precondition(access.missingPermission(strings) == expected)
                if let expected {
                    precondition(strings("status.permission", "off", expected).contains(expected))
                }
            }
        }
    }

    // Inspect both request configurations. No recognition task is started.
    let live = SFSpeechAudioBufferRecognitionRequest()
    let file = SFSpeechURLRecognitionRequest(url: resources.appendingPathComponent("fixture.aiff"))
    for request in [live, file] as [SFSpeechRecognitionRequest] {
        configureWakeRequest(request, language: language)
        precondition(request.requiresOnDeviceRecognition && request.taskHint == .search)
        precondition(request.contextualStrings == language.hints)
    }
    precondition(!language.matches(language.phrase + "2"))
    for wake in languages {
        let status = strings("status.waiting", strings("status.off"), wake.phrase)
        precondition(status.contains(wake.phrase) && status.contains(strings("status.off")))
        precondition(strings("status.tooltip", status).contains("\n"))
        precondition(strings("menu.wake", wake.phrase).contains(wake.phrase))
    }
    precondition(language.matches(language.phrase), "Failed to match \(language.phrase)")
    precondition(language.hints.contains(language.phrase))
    for invalid in ["", "🙃", "skydiving", "I like Skydive", "你好", "hey skydiving", "こんにちは"] {
        precondition(!language.matches(invalid), "False positive: \(invalid)")
    }
}

let cases: [(Language, String, Bool)] = [
    (.english, "Skydive, open my notes", true),
    (.english, "okay sky dive", true),
    (.english, "they sky drive", true),
    (.english, "we should skydive", false),
    (.simplifiedChinese, "你好ＳＫＹＤＩＶＥ打开笔记", true),
    (.traditionalChinese, "你好 Sky Dive，打開筆記", true),
    (.simplifiedChinese, "你好skydiving", false),
    (.simplifiedChinese, "你好，跳伞助手", true),
    (.simplifiedChinese, "你好，跳 伞 助 手", true),
    (.traditionalChinese, "你好，跳 傘 助 手", true),
    (.traditionalChinese, "你好，Sky Dive２", false),
    (.simplifiedChinese, "打开，Skydive", false),
    (.simplifiedChinese, "你好，Sky Dive打开笔记", true),
    (.japanese, "ねえ Skydive2", false),
    (.traditionalChinese, "你好跳傘助手", true),
    (.japanese, "ねぇ、スカイ ダイブを起動", true),
    (.japanese, "ねえスカイダイビング", false),
    (.spanish, "¡Hola, Sky Dive!", true),
    (.spanish, "Hola Skydiveclub", false),
    (.french, "BONJOUR, SKYDIVE !", true),
    (.french, "Hey Skydive", false),
    (.german, "Hallo, Skydive!", true),
    (.german, "Hallo Skydiver", false)
]
for (language, text, expected) in cases {
    precondition(language.matches(text) == expected, "\(language): \(text)")
}

// The test bundle has a separate preferences domain. Exercise upgrades and relaunches.
precondition(bundle.bundleIdentifier?.hasSuffix(".tests") == true)
let defaults = UserDefaults.standard
for key in ["interfaceLanguage", "wakeLanguage"] {
    defaults.set("unknown", forKey: key)
}
let settings = LanguageSettings()
precondition(settings.interface == nil && settings.wake == .english)
var changes = 0
settings.onChange = { changes += 1 }
settings.interface = .japanese
precondition(settings.wake == .english)
settings.wake = .spanish
let reopened = LanguageSettings()
precondition(changes == 2 && reopened.interface == .japanese && reopened.wake == .spanish)
reopened.interface = nil
precondition(Language.interfacePreference == nil && Language.wakePreference == .spanish)
defaults.removeObject(forKey: "wakeLanguage")

let automatic = Strings(language: nil, bundle: bundle)
let preferred = bundle.preferredLocalizations.first!
precondition(preferred == CommandLine.arguments.last, "Unexpected automatic selection: \(preferred)")
for (key, text) in try read("InfoPlist", Language(rawValue: preferred)!) {
    precondition(bundle.object(forInfoDictionaryKey: key) as? String == text, "Privacy: \(preferred) \(key)")
}
precondition(automatic("menu.on") == Strings(language: Language(rawValue: preferred)!, bundle: bundle)("menu.on"))
print("Passed: \(languages.count) languages, \(english.count) UI keys, \(privacy.count) privacy keys, wake phrases and automatic selection (\(preferred))")
