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
    let onDone: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            VStack(spacing: 4) {
                Image(systemName: "ear")
                    .font(.system(size: 28, weight: .light))
                    .foregroundStyle(.secondary)
                    .padding(.bottom, 6)
                Text("SkydiveWake").font(.title2.weight(.semibold))
                Text("A plain on/off switch for Skydive.").foregroundStyle(.secondary)
            }
            .padding(.top, 32)

            Form {
                Section("Permissions") {
                    permission("Accessibility", "Starts and stops Skydive from its menu.",
                               model.accessibility, model.requestAccessibility)
                    permission("Microphone", "Hears “hey skydive”, only while Skydive is off.",
                               model.microphone, model.requestMicrophone)
                    permission("Speech Recognition", "Runs on this Mac. Audio is never sent anywhere.",
                               model.speech, model.requestSpeech)
                }
                Section("Using it") {
                    LabeledContent("Turn on or off", value: model.hotKeyAvailable
                                   ? "Click the icon or press \(hotKeyLabel)" : "Click the icon")
                    LabeledContent("Turn on hands-free", value: "Say “hey skydive”")
                    LabeledContent("More options", value: "Right-click the icon")
                }
                Section {
                    Toggle("Launch at login", isOn: Binding(
                        get: { model.launchAtLoginOn }, set: { model.toggleLaunchAtLogin($0) }))
                }
            }
            .formStyle(.grouped)
            .scrollDisabled(true)
            .frame(height: 448)

            HStack {
                if !model.skydiveInstalled {
                    Text("Skydive isn't installed.").foregroundStyle(.secondary)
                } else if model.accessibility != .granted {
                    Text("Allow Accessibility to continue.").foregroundStyle(.secondary)
                }
                Spacer()
                Button("Done", action: onDone)
                    .keyboardShortcut(.defaultAction)
                    .disabled(model.accessibility != .granted)
            }
            .font(.callout)
            .padding(.horizontal, 20)
            .padding(.bottom, 20)
        }
        .frame(width: 460)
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
                    .accessibilityLabel("Allowed")
            case .notAsked:
                Button("Allow", action: request)
            case .denied:
                Button("Open Settings", action: request)
            }
        } label: {
            Text(title)
            Text(detail)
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

    func show(hotKeyAvailable: Bool) {
        model.hotKeyAvailable = hotKeyAvailable
        if window == nil {
            let view = SetupView(model: model) { [weak self] in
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
