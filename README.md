# SkydiveWake

A tiny menu bar switch for Skydive on macOS: one click, one key, or a **wake phrase** to turn it on, and one click or key to turn it fully off, so it isn't using your usage while you're quiet.

Skydive's own shortcut cycles through several modes. SkydiveWake gives you a plain on/off instead:

| | What it does |
|---|---|
| **Left-click** the menu bar icon | Turn Skydive on / off |
| **⌃⌥Space** (Control-Option-Space) | Turn Skydive on / off, from anywhere |
| Say your wake phrase (default **"Hey Skydive"**) | Turn Skydive on (while it's off) |
| **Right-click** the icon | Menu: status, wake word on/off, launch at login, setup, quit |

"On" is Skydive's **Session ▸ Start Voice**. "Off" is **Session ▸ Stop Skydive**, which ends the whole session rather than just muting the mic. If Skydive isn't open, turning it on opens it first.

The icon shows the state:

- `mic.fill`: Skydive is listening
- `ear`: Skydive is off, waiting for the selected wake phrase
- `mic.slash`: Skydive is off and the listener is inactive
- `exclamationmark.triangle`: needs Accessibility access

## Languages

Right-click the menu bar icon and choose **Set Up…**. The two language choices are independent and take effect immediately. SkydiveWake saves both choices on this Mac.

- **Interface language** follows the macOS app language by default, with English as the fallback. Choose a language here to override the menu, setup window, status, tooltips and accessibility labels. System permission dialogs still use the macOS language preference.
- **Wake phrase language** defaults to US English to keep the original wake phrase working after an upgrade. Choose one language at a time. If the matching on-device model is unavailable, setup shows a warning and voice activation stays off. Clicks and the global shortcut still work.

| Language | Speech model | Wake phrase |
|---|---|---|
| English | `en-US` | Hey Skydive |
| 简体中文 | `zh-CN` | 你好，Skydive |
| 繁體中文 | `zh-TW` | 你好，Skydive |
| 日本語 | `ja-JP` | ねえ、スカイダイブ |
| Español | `es-ES` | Hola Skydive |
| Français | `fr-FR` | Bonjour Skydive |
| Deutsch | `de-DE` | Hallo Skydive |

For Mandarin, you can also say **你好，跳伞助手** or **你好，跳傘助手** if the recognizer struggles with the English name.

## Privacy

The wake word is recognized **on your Mac** with Apple's speech recognition (`requiresOnDeviceRecognition`). If on-device recognition isn't available, the wake word stays off rather than sending audio anywhere. SkydiveWake only listens while Skydive is off, and macOS shows the orange mic indicator while it does. Turn the wake word off from the menu if you don't want that.

## Requirements

- macOS 26 or later, Apple Silicon or Intel
- Skydive installed
- Xcode Command Line Tools (`xcode-select --install`) to build
- A matching on-device speech model for voice activation (optional)

## Install

```bash
git clone https://github.com/jnsahaj/skydive-wake.git
cd skydive-wake
make install
```

This builds `SkydiveWake.app`, copies it to `~/Applications` and starts it. It also turns on launch at login (you can switch that off in the menu).

On first launch a short setup window asks for three permissions, one button each:

<img src="docs/setup.png" width="320" alt="Setup in English"> <img src="docs/setup-zh-Hans.png" width="320" alt="Setup in Simplified Chinese">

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

**Check wake permissions and local models**

Run this on the exact app copy you plan to use. It logs the selected speech locale, current permissions and local model support without asking for access, starting the microphone or changing the login item.

```bash
open -n -W ~/Applications/SkydiveWake.app --args --check-wake
tail -1 ~/Library/Logs/skydive-wake.log
```

Live activation requires Accessibility, Microphone and Speech Recognition. When access is missing, open **Set Up…** and check the permission rows. A model marked `true` means the recognizer reports on-device support. This check does not transcribe audio.

**Test the wake phrase against an audio file**

File tests only need Speech Recognition. By default they report the current authorization status without prompting. If it is `notAsked`, grant access in **Set Up…** or explicitly add `--request-speech` after the audio path to request it. If it is `denied`, review Speech Recognition in System Settings for this build. A `restricted` status may require an administrator. The test log includes the transcript, so use non-sensitive samples.

The test uses the wake language selected in setup. For the default English setting, try

```bash
say -o /tmp/wake.aiff "hey skydive, open my notes"
```

```bash
open -n -W ~/Applications/SkydiveWake.app --args --test-file /tmp/wake.aiff && tail -1 ~/Library/Logs/skydive-wake.log
```

## How it works

- Skydive has no scripting interface, so SkydiveWake reads and presses its **Session** menu through the Accessibility API, checking every 1.5 s whether **Stop Skydive** is enabled to know if a session is running.
- ⌃⌥Space is a Carbon global hotkey, which needs no extra permission.
- The wake word uses `SFSpeechRecognizer` on a live `AVAudioEngine` tap. English matching is deliberately loose about the first word, because "hey" is often heard as "play", "hay" or "they", but it won't fire on "skydiving".

## Adding a language

1. Copy [`Resources/en.lproj`](Resources/en.lproj) to a new language directory such as `Resources/pt-BR.lproj`. Translate both UTF-8 `.strings` files. Keep the keys, `%@` argument order and line breaks. Leave product names and the external Skydive menu titles intact.
2. Add the language identifier and native name to [Language.swift](Sources/Language.swift). Set its speech locale, phrase and transcript matching rules in [WakePhrase.swift](Sources/WakePhrase.swift).
3. Add positive and negative transcripts to [Tests/main.swift](Tests/main.swift) and a regional selection case to the Makefile. Run `make test` to check the built resources, placeholders, privacy strings, language selection and phrase matching. The tests need neither speech permissions nor a microphone.
4. Check the setup window and menu with different interface and wake languages. Test real speech separately on a Mac with the corresponding model.

## Limitations

- It depends on Skydive's English menu titles (**Session**, **Start Voice**, **Stop Skydive**). If a Skydive update renames them, SkydiveWake shows the warning icon until it's updated.
- The hotkey is fixed at ⌃⌥Space. Change `kVK_Space` and the modifiers in `registerHotKey()` to pick another.
- Recognition quality depends on the local speech model and how it transcribes the name Skydive.

## Disclaimer

SkydiveWake is an independent project. It is not affiliated with or endorsed by OpenAI or the makers of Skydive.

## License

[MIT](LICENSE)
