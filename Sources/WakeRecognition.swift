import AppKit
import AVFoundation
import Speech

enum Permission {
    case granted, denied, restricted, notAsked

    init(_ status: AVAuthorizationStatus) {
        switch status {
        case .authorized: self = .granted
        case .notDetermined: self = .notAsked
        case .denied: self = .denied
        case .restricted: self = .restricted
        @unknown default: self = .denied
        }
    }

    init(_ status: SFSpeechRecognizerAuthorizationStatus) {
        switch status {
        case .authorized: self = .granted
        case .notDetermined: self = .notAsked
        case .denied: self = .denied
        case .restricted: self = .restricted
        @unknown default: self = .denied
        }
    }
}

// Use the same readiness rules before starting and while listening. File tests
// need Speech Recognition only and never capture microphone input or control Skydive.
struct WakeAccess {
    let accessibility: Bool
    let microphone: Permission
    let speech: Permission

    static var current: WakeAccess {
        WakeAccess(accessibility: AXIsProcessTrusted(),
                   microphone: Permission(AVCaptureDevice.authorizationStatus(for: .audio)),
                   speech: Permission(SFSpeechRecognizer.authorizationStatus()))
    }

    var canListen: Bool { accessibility && microphone == .granted && speech == .granted }

    func missingPermission(_ strings: Strings) -> String? {
        if !accessibility { return strings("permission.accessibility") }
        if speech != .granted { return strings("permission.speech") }
        if microphone != .granted { return strings("permission.microphone") }
        return nil
    }
}

// Speech may silently substitute the dictation language. Never listen with the wrong model.
func localRecognizer(for language: Language) -> SFSpeechRecognizer? {
    let locale = language.speechLocale
    guard let recognizer = SFSpeechRecognizer(locale: locale),
          recognizer.locale.language.languageCode == locale.language.languageCode,
          recognizer.locale.region == locale.region,
          recognizer.supportsOnDeviceRecognition else { return nil }
    return recognizer
}

// Share the locale-specific hints and on-device policy across live and file recognition.
func configureWakeRequest(_ request: SFSpeechRecognitionRequest, language: Language) {
    request.requiresOnDeviceRecognition = true
    request.contextualStrings = language.hints
    request.taskHint = .search
}
