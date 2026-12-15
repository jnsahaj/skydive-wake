# SkydiveWake

A tiny menu bar switch for Skydive on macOS: one click, one key, or **"hey skydive"** to turn it on, and one click or key to turn it fully off, so it isn't using your usage while you're quiet.

Skydive's own shortcut cycles through several modes. SkydiveWake gives you a plain on/off instead:

| | What it does |
|---|---|
| **Left-click** the menu bar icon | Turn Skydive on / off |
| **⌃⌥Space** (Control-Option-Space) | Turn Skydive on / off, from anywhere |
| Say **"hey skydive"** | Turn Skydive on (while it's off) |
| **Right-click** the icon | Menu: status, wake word on/off, launch at login, setup, quit |

"On" is Skydive's **Session ▸ Start Voice**. "Off" is **Session ▸ Stop Skydive**, which ends the whole session rather than just muting the mic. If Skydive isn't open, turning it on opens it first.

The icon shows the state:

- `mic.fill`: Skydive is listening
- `ear`: Skydive is off, waiting for "hey skydive"
- `mic.slash`: Skydive is off (wake word disabled)
- `exclamationmark.triangle`: needs Accessibility access

## Privacy

The wake word is recognized **on your Mac** with Apple's speech recognition (`requiresOnDeviceRecognition`). If on-device recognition isn't available, the wake word stays off rather than sending audio anywhere. SkydiveWake only listens while Skydive is off, and macOS shows the orange mic indicator while it does. Turn the wake word off from the menu if you don't want that.

## Requirements

- macOS 26 or later, Apple Silicon or Intel
- Skydive installed
- Xcode Command Line Tools (`xcode-select --install`) to build
- English (US) system speech model, for the wake word

## Install

```bash
git clone https://github.com/jnsahaj/skydive-wake.git
cd skydive-wake
make install
```

This builds `SkydiveWake.app`, copies it to `~/Applications` and starts it. It also turns on launch at login (you can switch that off in the menu).

On first launch a short setup window asks for three permissions, one button each:

<img src="docs/setup.png" width="320" alt="SkydiveWake setup window">

1. **Accessibility** (required): to press Skydive's Session menu items.
2. **Microphone** and 3. **Speech Recognition** (optional): for the wake word. Without them, the click and hotkey still work.

Reopen it any time from the menu: right-click the icon ▸ **Set Up…**

> If you have an Apple Development certificate in your keychain, the build is signed with it and permissions survive rebuilds. Otherwise the app is signed ad-hoc and macOS will ask again after each `make install`.

## Uninstall

```bash
make uninstall
```

This removes the app, its login item, its saved settings and its permissions.

## Extras

**URL scheme**: bind these in Raycast, Shortcuts, a Stream Deck, etc.

```bash
open -g skydivewake://toggle
```

```bash
open -g skydivewake://on
```

```bash
open -g skydivewake://off
```

**Debug log**: everything goes to `~/Library/Logs/skydive-wake.log`. To also log what the wake-word listener hears (useful if it misses you), turn on:

```bash
defaults write com.sahajjain.skydive-wake debug -bool true
```

It logs *everything* said near your Mac, so turn it off again when you're done:

```bash
defaults delete com.sahajjain.skydive-wake debug
```

**Test the wake phrase against an audio file**:

```bash
say -o /tmp/wake.aiff "hey skydive, open my notes"
```

```bash
open -n -W ~/Applications/SkydiveWake.app --args --test-file /tmp/wake.aiff && tail -1 ~/Library/Logs/skydive-wake.log
```

## How it works

- Skydive has no scripting interface, so SkydiveWake reads and presses its **Session** menu through the Accessibility API, checking every 1.5 s whether **Stop Skydive** is enabled to know if a session is running.
- ⌃⌥Space is a Carbon global hotkey, which needs no extra permission.
- The wake word uses `SFSpeechRecognizer` on a live `AVAudioEngine` tap. Matching is deliberately loose about the first word, because "hey" is often heard as "play", "hay" or "they", but it won't fire on "skydiving".

All of it is two Swift files: [`Sources/main.swift`](Sources/main.swift) for the app and [`Sources/Setup.swift`](Sources/Setup.swift) for the setup window.

## Limitations

- It depends on Skydive's English menu titles (**Session**, **Start Voice**, **Stop Skydive**). If a Skydive update renames them, SkydiveWake shows the warning icon until it's updated.
- The hotkey is fixed at ⌃⌥Space. Change `kVK_Space` and the modifiers in `registerHotKey()` to pick another.
- The wake phrase is English only.

## Disclaimer

SkydiveWake is an independent project. It is not affiliated with or endorsed by OpenAI or the makers of Skydive.

## License

[MIT](LICENSE)
