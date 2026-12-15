// SkydiveWake: menu bar switch for Skydive.
//
// - Left-click the menu bar icon (or press ⌃⌥Space) to turn Skydive on/off.
//   On  = Skydive ▸ Session ▸ Start Voice
//   Off = Skydive ▸ Session ▸ Stop Skydive (ends the whole session, so nothing runs in the background)
// - Right-click for the menu.
// - While Skydive is off, listens on-device for "hey skydive" and turns it on. Audio never leaves the Mac.
// - URL scheme: skydivewake://on | off | toggle
//
// Skydive is driven through the Accessibility API, so this app needs Accessibility access.
import AppKit
import AVFoundation
import Carbon.HIToolbox
import ServiceManagement
import Speech

// MARK: - Logging

let logURL = FileManager.default.homeDirectoryForCurrentUser
    .appendingPathComponent("Library/Logs/skydive-wake.log")
// `defaults write com.sahajjain.skydive-wake debug -bool true` logs everything the listener hears.
var debugLogging: Bool { UserDefaults.standard.bool(forKey: "debug") }

func log(_ s: String) {
    let line = "\(ISO8601DateFormatter().string(from: Date())) \(s)\n"
    if let h = try? FileHandle(forWritingTo: logURL) {
        h.seekToEndOfFile(); h.write(line.data(using: .utf8)!); try? h.close()
    } else {
        try? line.write(to: logURL, atomically: true, encoding: .utf8)
    }
}

var lastWarning = ""
func warnOnce(_ s: String) {
    if s != lastWarning { lastWarning = s; log(s) }
}

// MARK: - Wake phrase

// "hey" is often heard as play/pay/they/hay; "Skydive" alone at the start of an utterance counts too.
let wakePattern = try! NSRegularExpression(
    pattern: #"(\b(hey|hi|hay|eh|okay|ok|play|pay|they)\s+|^\s*)sky\s?(dive|diver|dived|drive)\b"#)

func isWakePhrase(_ text: String) -> Bool {
    let norm = text.lowercased()
        .replacingOccurrences(of: #"[^a-z ]"#, with: " ", options: .regularExpression)
    return wakePattern.firstMatch(in: norm, range: NSRange(norm.startIndex..., in: norm)) != nil
}

// MARK: - Skydive (via Accessibility)

enum SkydiveState { case notRunning, off, on, unreadable }

enum Skydive {
    static let bundleID = "com.openai.sky.dive"
    static var appURL: URL {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID)
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".codex/skydive/Skydive.app")
    }

    // Skydive's pid. The running-apps list can briefly drop Skydive while it changes how it
    // presents itself (e.g. right after voice starts), so trust a known pid until that process exits.
    private static var knownPid: pid_t?

    static var pid: pid_t? {
        if let p = knownPid, kill(p, 0) == 0 { return p }
        knownPid = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first?.processIdentifier
        return knownPid
    }

    static func attr<T>(_ el: AXUIElement, _ name: String) -> T? {
        var v: CFTypeRef?
        guard AXUIElementCopyAttributeValue(el, name as CFString, &v) == .success else { return nil }
        return v as? T
    }

    /// Items of Skydive's "Session" menu, by title.
    static func sessionItems() -> [String: AXUIElement]? {
        guard let pid else { return nil }
        let axApp = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(axApp, 1.0)
        guard let menuBar: AXUIElement = attr(axApp, kAXMenuBarAttribute),
              let barItems: [AXUIElement] = attr(menuBar, kAXChildrenAttribute),
              let session = barItems.first(where: { (attr($0, kAXTitleAttribute) as String?) == "Session" }),
              let menu = (attr(session, kAXChildrenAttribute) as [AXUIElement]?)?.first,
              let items: [AXUIElement] = attr(menu, kAXChildrenAttribute)
        else { return nil }
        var out: [String: AXUIElement] = [:]
        for item in items {
            if let title: String = attr(item, kAXTitleAttribute) { out[title] = item }
        }
        return out
    }

    static var state: SkydiveState {
        guard pid != nil else { return .notRunning }
        guard AXIsProcessTrusted(), let stop = sessionItems()?["Stop Skydive"] else { return .unreadable }
        return (attr(stop, kAXEnabledAttribute) as Bool?) == true ? .on : .off
    }

    @discardableResult
    static func press(_ title: String) -> Bool {
        guard let item = sessionItems()?[title] else { log("menu item not found: \(title)"); return false }
        return AXUIElementPerformAction(item, kAXPressAction as CFString) == .success
    }
}

// MARK: - Wake word listener (on-device speech recognition)

final class WakeListener {
    var onWake: (() -> Void)?
    private let recognizer = SFSpeechRecognizer(locale: Locale(identifier: "en-US"))
    private var engine = AVAudioEngine()
    private let lock = NSLock()
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    private var generation = 0
    private var lastTrigger = Date.distantPast
    private var recycleTimer: Timer?
    private(set) var running = false

    init() {
        // Input device changed (headphones, AirPods...): restart on the new default device.
        NotificationCenter.default.addObserver(
            forName: .AVAudioEngineConfigurationChange, object: nil, queue: .main
        ) { [weak self] _ in
            guard let self, self.running else { return }
            self.stop(); self.start()
        }
    }

    var authorized: Bool {
        SFSpeechRecognizer.authorizationStatus() == .authorized
            && AVCaptureDevice.authorizationStatus(for: .audio) == .authorized
    }

    var denied: Bool {
        [.denied, .restricted].contains(SFSpeechRecognizer.authorizationStatus())
            || [.denied, .restricted].contains(AVCaptureDevice.authorizationStatus(for: .audio))
    }

    func requestAccess(_ done: @escaping () -> Void) {
        SFSpeechRecognizer.requestAuthorization { _ in
            AVCaptureDevice.requestAccess(for: .audio) { _ in DispatchQueue.main.async(execute: done) }
        }
    }

    private func newRequest() -> SFSpeechAudioBufferRecognitionRequest {
        let r = SFSpeechAudioBufferRecognitionRequest()
        r.requiresOnDeviceRecognition = true
        r.shouldReportPartialResults = true
        r.contextualStrings = ["hey Skydive", "Skydive"]
        r.taskHint = .search
        return r
    }

    // Start a fresh recognition task (old transcript is dropped).
    private func recycle() {
        guard let recognizer else { return }
        task?.cancel()
        lock.lock(); request?.endAudio(); let r = newRequest(); request = r; lock.unlock()
        generation += 1
        let gen = generation
        task = recognizer.recognitionTask(with: r) { [weak self] result, error in
            DispatchQueue.main.async { self?.handle(gen: gen, result: result, error: error) }
        }
    }

    private func handle(gen: Int, result: SFSpeechRecognitionResult?, error: Error?) {
        guard gen == generation, running else { return }
        let text = result?.bestTranscription.formattedString
        if debugLogging {
            if let text { log("heard: \"\(text)\"") }
            if let error { log("task ended: \(error.localizedDescription)") }
        }
        if let text, isWakePhrase(text) {
            if Date().timeIntervalSince(lastTrigger) > 4 {
                lastTrigger = Date()
                log("wake: \"\(text)\"")
                onWake?()
            }
            recycle(); return
        }
        if error != nil || result?.isFinal == true { recycle() }
    }

    func start() {
        guard !running, authorized else { return }
        guard let recognizer, recognizer.supportsOnDeviceRecognition else {
            warnOnce("on-device speech recognition unavailable for en-US; wake word disabled")
            return
        }
        engine = AVAudioEngine()
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0 else { warnOnce("no microphone available"); return }
        input.installTap(onBus: 0, bufferSize: 2048, format: format) { [weak self] buf, _ in
            guard let self else { return }
            self.lock.lock(); self.request?.append(buf); self.lock.unlock()
        }
        do { engine.prepare(); try engine.start() } catch {
            warnOnce("audio engine failed: \(error)"); input.removeTap(onBus: 0); return
        }
        running = true
        recycle()
        // On-device tasks get sluggish when very long; start fresh every minute.
        recycleTimer = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in
            self?.recycle()
        }
        log("wake word: listening")
    }

    func stop() {
        guard running else { return }
        running = false
        recycleTimer?.invalidate(); recycleTimer = nil
        task?.cancel(); task = nil
        lock.lock(); request?.endAudio(); request = nil; lock.unlock()
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        log("wake word: paused")
    }
}

// MARK: - Global hotkey (⌃⌥Space), Carbon: needs no extra permission

var hotKeyAction: (() -> Void)?
var hotKeyRef: EventHotKeyRef?

func registerHotKey() -> Bool {
    var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
    InstallEventHandler(GetApplicationEventTarget(), { _, _, _ -> OSStatus in
        DispatchQueue.main.async { hotKeyAction?() }
        return noErr
    }, 1, &spec, nil, nil)
    let id = EventHotKeyID(signature: OSType(0x534B_5957), id: 1)  // 'SKYW'
    let status = RegisterEventHotKey(
        UInt32(kVK_Space), UInt32(controlKey | optionKey), id, GetApplicationEventTarget(), 0, &hotKeyRef)
    if status != noErr { log("couldn't register ⌃⌥Space (status \(status)); another app may own it") }
    return status == noErr
}

// MARK: - Menu bar controller

final class Controller: NSObject {
    let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    let listener = WakeListener()
    var state: SkydiveState = .notRunning
    var hotKeyOK = false
    var launchRequestedAt: Date?  // we launched Skydive and should start voice once it's ready
    var askedForAccessibility = false

    var wakeEnabled: Bool {
        get { UserDefaults.standard.object(forKey: "wakeWordEnabled") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "wakeWordEnabled") }
    }

    func start() {
        if let button = statusItem.button {
            button.target = self
            button.action = #selector(clicked)
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        }
        hotKeyAction = { [weak self] in self?.toggle() }
        hotKeyOK = registerHotKey()
        listener.onWake = { [weak self] in self?.turnOn() }

        if !UserDefaults.standard.bool(forKey: "loginItemConfigured") {
            UserDefaults.standard.set(true, forKey: "loginItemConfigured")
            setLaunchAtLogin(true)
        }
        if !AXIsProcessTrusted() { askForAccessibility() }
        listener.requestAccess { [weak self] in self?.refresh() }

        Timer.scheduledTimer(withTimeInterval: 1.5, repeats: true) { [weak self] _ in self?.refresh() }
        refresh()
        log("started (launch at login: \(SMAppService.mainApp.status == .enabled ? "on" : "off"))")
    }

    // MARK: State

    func refresh() {
        let previous = state
        state = Skydive.state
        if state != previous { log("skydive: \(state)") }
        if let t = launchRequestedAt {
            if state == .off {
                launchRequestedAt = nil
                Skydive.press("Start Voice")
                state = Skydive.state
            } else if state == .on || Date().timeIntervalSince(t) > 20 {
                launchRequestedAt = nil
            }
        }
        let shouldListen = wakeEnabled && (state == .off || state == .notRunning) && launchRequestedAt == nil
        if shouldListen { listener.start() } else { listener.stop() }
        updateIcon()
    }

    func refreshSoon() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in self?.refresh() }
    }

    func updateIcon() {
        let symbol: String
        switch state {
        case .on: symbol = "mic.fill"
        case .unreadable: symbol = "exclamationmark.triangle"
        case .off, .notRunning: symbol = listener.running ? "ear" : "mic.slash"
        }
        let image = NSImage(systemSymbolName: symbol, accessibilityDescription: statusText)
        image?.isTemplate = true
        statusItem.button?.image = image
        statusItem.button?.toolTip = statusText + "\nClick: turn on/off · Right-click: menu"
    }

    var statusText: String {
        let waiting = listener.running ? " · waiting for “hey skydive”" : ""
        switch state {
        case .on: return "Skydive is listening"
        case .off: return "Skydive is off" + waiting
        case .notRunning: return "Skydive isn't open" + waiting
        case .unreadable:
            return AXIsProcessTrusted() ? "Can't read Skydive's Session menu" : "Needs Accessibility access"
        }
    }

    // MARK: Actions

    func turnOn() {
        switch Skydive.state {
        case .off:
            Skydive.press("Start Voice")
        case .notRunning:
            launchRequestedAt = Date()
            listener.stop()
            let cfg = NSWorkspace.OpenConfiguration(); cfg.activates = false
            NSWorkspace.shared.openApplication(at: Skydive.appURL, configuration: cfg) { _, error in
                if let error { log("couldn't open Skydive: \(error.localizedDescription)") }
            }
        case .unreadable:
            askForAccessibility()
        case .on:
            break
        }
        refreshSoon()
    }

    func turnOff() {
        if Skydive.state == .on { Skydive.press("Stop Skydive") }
        refreshSoon()
    }

    func toggle() {
        let st = Skydive.state
        log("toggle from \(st)")
        st == .on ? turnOff() : turnOn()
    }

    @objc func clicked() {
        let event = NSApp.currentEvent
        let wantsMenu = event?.type == .rightMouseUp || event?.modifierFlags.contains(.control) == true
        if wantsMenu {
            statusItem.menu = buildMenu()
            statusItem.button?.performClick(nil)
            statusItem.menu = nil
        } else {
            toggle()
        }
    }

    func buildMenu() -> NSMenu {
        let menu = NSMenu()
        let status = NSMenuItem(title: statusText, action: nil, keyEquivalent: "")
        status.isEnabled = false
        menu.addItem(status)

        let toggleItem = NSMenuItem(
            title: state == .on ? "Turn Skydive Off" : "Turn Skydive On",
            action: #selector(toggleAction), keyEquivalent: hotKeyOK ? " " : "")
        toggleItem.keyEquivalentModifierMask = [.control, .option]
        menu.addItem(toggleItem)
        menu.addItem(.separator())

        let wake = NSMenuItem(title: "Listen for “Hey Skydive”", action: #selector(toggleWake), keyEquivalent: "")
        wake.state = wakeEnabled ? .on : .off
        menu.addItem(wake)

        let login = NSMenuItem(title: "Launch at Login", action: #selector(toggleLogin), keyEquivalent: "")
        login.state = SMAppService.mainApp.status == .enabled ? .on : .off
        menu.addItem(login)

        if !AXIsProcessTrusted() {
            menu.addItem(.separator())
            menu.addItem(NSMenuItem(title: "Allow Accessibility Access…", action: #selector(openAccessibility), keyEquivalent: ""))
        }
        if listener.denied {
            menu.addItem(NSMenuItem(title: "Allow Microphone & Speech Recognition…", action: #selector(openSpeechPrivacy), keyEquivalent: ""))
        }

        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: "Quit SkydiveWake", action: #selector(quit), keyEquivalent: "q"))
        for item in menu.items where item.action != nil { item.target = self }
        return menu
    }

    @objc func toggleAction() { toggle() }

    @objc func toggleWake() {
        wakeEnabled.toggle()
        refresh()
    }

    @objc func toggleLogin() {
        setLaunchAtLogin(SMAppService.mainApp.status != .enabled)
    }

    func setLaunchAtLogin(_ on: Bool) {
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
        } catch {
            log("launch at login (\(on)) failed: \(error.localizedDescription)")
        }
    }

    func askForAccessibility() {
        guard !askedForAccessibility else { openAccessibility(); return }
        askedForAccessibility = true
        let opts = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(opts)
    }

    @objc func openAccessibility() {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
    }

    @objc func openSpeechPrivacy() {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_SpeechRecognition")!)
    }

    @objc func quit() { NSApp.terminate(nil) }

    @objc func handleURL(_ event: NSAppleEventDescriptor, reply: NSAppleEventDescriptor) {
        guard let s = event.paramDescriptor(forKeyword: keyDirectObject)?.stringValue,
              let host = URL(string: s)?.host else { return }
        switch host {
        case "on": turnOn()
        case "off": turnOff()
        case "toggle": toggle()
        default: log("unknown URL: \(s)")
        }
    }
}

// MARK: - Main

let args = CommandLine.arguments

// --test-file <audio>: transcribe a file once, log whether it matched, exit.
if let i = args.firstIndex(of: "--test-file"), i + 1 < args.count {
    SFSpeechRecognizer.requestAuthorization { status in
        guard status == .authorized else { log("test: speech not authorized (\(status.rawValue))"); exit(2) }
        let rec = SFSpeechRecognizer(locale: Locale(identifier: "en-US"))!
        let req = SFSpeechURLRecognitionRequest(url: URL(fileURLWithPath: args[i + 1]))
        req.requiresOnDeviceRecognition = true
        req.contextualStrings = ["hey Skydive", "Skydive"]
        rec.recognitionTask(with: req) { result, error in
            if let error { log("test: error \(error)"); exit(1) }
            if let result, result.isFinal {
                let t = result.bestTranscription.formattedString
                log("test: \"\(t)\" match=\(isWakePhrase(t))")
                exit(isWakePhrase(t) ? 0 : 3)
            }
        }
    }
    RunLoop.main.run()
}

// --unregister: remove the login item (used by `make uninstall`).
if args.contains("--unregister") {
    try? SMAppService.mainApp.unregister()
    exit(0)
}

// One copy only.
let me = ProcessInfo.processInfo.processIdentifier
if NSRunningApplication.runningApplications(withBundleIdentifier: Bundle.main.bundleIdentifier ?? "")
    .contains(where: { $0.processIdentifier != me && !$0.isTerminated }) {
    exit(0)
}

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let controller = Controller()
NSAppleEventManager.shared().setEventHandler(
    controller, andSelector: #selector(Controller.handleURL(_:reply:)),
    forEventClass: AEEventClass(kInternetEventClass), andEventID: AEEventID(kAEGetURL))
controller.start()
app.run()
