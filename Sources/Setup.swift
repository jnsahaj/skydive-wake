// First-run setup window: permissions, how to use it, launch at login.
import AppKit
import AVFoundation
import Speech
import SwiftUI

enum Permission {
    case granted, denied, notAsked

    init(_ status: AVAuthorizationStatus) {
        switch status {
        case .authorized: self = .granted
        case .notDetermined: self = .notAsked
        case .denied, .restricted: self = .denied
        @unknown default: self = .denied
        }
    }

    init(_ status: SFSpeechRecognizerAuthorizationStatus) {
        switch status {
        case .authorized: self = .granted
        case .notDetermined: self = .notAsked
        case .denied, .restricted: self = .denied
        @unknown default: self = .denied
        }
    }
}

final class SetupModel: ObservableObject {
    @Published var accessibility = Permission.notAsked
    @Published var microphone = Permission.notAsked
    @Published var speech = Permission.notAsked
    @Published var launchAtLoginOn = false
    @Published var skydiveInstalled = true
    @Published var hotKeyAvailable = true
    private var askedAccessibility = false
    private var timer: Timer?

    func startPolling() {
        launchAtLoginOn = launchAtLogin
        skydiveInstalled = Skydive.isInstalled
        refresh()
        timer?.invalidate()
        // Accessibility has no change notification, so poll while the window is open.
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in self?.refresh() }
    }

    func stopPolling() { timer?.invalidate(); timer = nil }

    /// Re-reads the permissions, which can change in System Settings while the window is open.
    func refresh() {
        let ax: Permission = AXIsProcessTrusted() ? .granted : (askedAccessibility ? .denied : .notAsked)
        if ax == .granted && accessibility != .granted && askedAccessibility {
            NSApp.activate(ignoringOtherApps: true)  // back from System Settings
        }
        let mic = Permission(AVCaptureDevice.authorizationStatus(for: .audio))
        let sp = Permission(SFSpeechRecognizer.authorizationStatus())
        // Assign only on change: every @Published write redraws the window.
        if accessibility != ax { accessibility = ax }
        if microphone != mic { microphone = mic }
        if speech != sp { speech = sp }
    }

    func requestAccessibility() {
        if accessibility == .notAsked {
            askedAccessibility = true
            let opts = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
            _ = AXIsProcessTrustedWithOptions(opts)
        } else {
            openPrivacy("Privacy_Accessibility")
        }
        refresh()
    }

    func requestMicrophone() {
        guard microphone == .notAsked else { return openPrivacy("Privacy_Microphone") }
        AVCaptureDevice.requestAccess(for: .audio) { _ in DispatchQueue.main.async { self.refresh() } }
    }

    func requestSpeech() {
        guard speech == .notAsked else { return openPrivacy("Privacy_SpeechRecognition") }
        SFSpeechRecognizer.requestAuthorization { _ in DispatchQueue.main.async { self.refresh() } }
    }

    func toggleLaunchAtLogin(_ on: Bool) {
        launchAtLogin = on
        launchAtLoginOn = launchAtLogin
    }

    private func openPrivacy(_ pane: String) {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane)")!)
    }
}

struct SetupView: View {
    @ObservedObject var model: SetupModel
    @ObservedObject var languages: LanguageSettings
    private var strings: Strings { languages.strings }
    let onDone: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Image(systemName: "ear")
                    .font(.system(size: 28, weight: .light))
                    .foregroundStyle(.secondary)
                VStack(alignment: .leading, spacing: 4) {
                    Text(verbatim: "SkydiveWake").font(.title2.weight(.semibold))
                    Text(strings("setup.subtitle")).foregroundStyle(.secondary)
                }
            }
            .padding(.top, 32)
            .padding(.bottom, 12)

            Form {
                Section {
                    Picker(strings("language.interface"), selection: $languages.interface) {
                        Text(strings("language.system")).tag(nil as Language?)
                        ForEach(Language.allCases, id: \.self) { language in
                            Text(language.name).tag(Optional(language))
                        }
                    }
                    Picker(strings("language.wake"), selection: $languages.wake) {
                        ForEach(Language.allCases, id: \.self) { language in
                            Text(language.name).tag(language)
                        }
                    }
                    if languages.modelUnavailable {
                        Text(strings("language.unavailable", languages.wake.speechLocale.identifier))
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                Section(strings("permissions")) {
                    permission(strings("permission.accessibility"), strings("permission.accessibility.detail"),
                               model.accessibility, model.requestAccessibility)
                    permission(strings("permission.microphone"), strings("permission.microphone.detail", languages.wake.phrase),
                               model.microphone, model.requestMicrophone)
                    permission(strings("permission.speech"), strings("permission.speech.detail"),
                               model.speech, model.requestSpeech)
                }
                Section(strings("usage")) {
                    LabeledContent(strings("usage.toggle"), value: model.hotKeyAvailable
                                   ? strings("usage.shortcut", hotKeyLabel) : strings("usage.click"))
                    LabeledContent(strings("usage.wake"), value: strings("usage.say", languages.wake.phrase))
                    LabeledContent(strings("usage.options"), value: strings("usage.rightClick"))
                }
                Section {
                    Toggle(strings("login"), isOn: Binding(
                        get: { model.launchAtLoginOn }, set: { model.toggleLaunchAtLogin($0) }))
                }
            }
            .formStyle(.grouped)
            .frame(height: min(600, (NSScreen.main?.visibleFrame.height ?? 750) - 180))

            HStack {
                if !model.skydiveInstalled {
                    Text(strings("setup.missing")).foregroundStyle(.secondary)
                } else if model.accessibility != .granted {
                    Text(strings("setup.required")).foregroundStyle(.secondary)
                }
                Spacer()
                Button(strings("setup.done"), action: onDone)
                    .keyboardShortcut(.defaultAction)
                    .disabled(model.accessibility != .granted)
            }
            .font(.callout)
            .padding(.horizontal, 20)
            .padding(.top, 10)
            .padding(.bottom, 20)
        }
        .frame(width: 530)
    }

    @ViewBuilder
    private func permission(_ title: String, _ detail: String, _ state: Permission,
                            _ request: @escaping () -> Void) -> some View {
        LabeledContent {
            switch state {
            case .granted:
                Image(systemName: "checkmark.circle.fill")
                    .foregroundStyle(.green)
                    .imageScale(.large)
                    .accessibilityLabel(strings("permission.allowed"))
            case .notAsked:
                Button(strings("permission.allow"), action: request)
            case .denied:
                Button(strings("permission.settings"), action: request)
            }
        } label: {
            Text(title)
            Text(detail).fixedSize(horizontal: false, vertical: true)
        }
    }
}

final class SetupWindow: NSObject, NSWindowDelegate {
    private var window: NSWindow?
    private let model = SetupModel()

    static var isDone: Bool {
        get { UserDefaults.standard.bool(forKey: "setupDone") }
        set { UserDefaults.standard.set(newValue, forKey: "setupDone") }
    }

    func show(hotKeyAvailable: Bool, languages: LanguageSettings) {
        model.hotKeyAvailable = hotKeyAvailable
        if window == nil {
            let view = SetupView(model: model, languages: languages) { [weak self] in
                SetupWindow.isDone = true
                self?.window?.close()
            }
            let w = NSWindow(contentViewController: NSHostingController(rootView: view))
            w.styleMask = [.titled, .closable, .fullSizeContentView]
            w.titlebarAppearsTransparent = true
            w.titleVisibility = .hidden
            w.isMovableByWindowBackground = true
            w.isReleasedWhenClosed = false
            w.delegate = self
            w.center()
            window = w
        }
        model.startPolling()
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ notification: Notification) {
        model.stopPolling()
    }
}
