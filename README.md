<p align="center">
  <img src="SheepTune/Assets.xcassets/AppIcon.appiconset/icon-256.png" width="128" height="128" alt="SheepTune sheep wearing headphones">
</p>
<h1 align="center">SheepTune</h1>
<p align="center">Push-to-talk dictation for macOS, built with SwiftUI and AppKit.</p>

Hold <kbd>Right Option</kbd>, speak, and release. SheepTune types into the field you started in. It lives in the menu bar, so you can dictate a message, a paragraph, or a prompt without switching windows.

For longer thoughts, press <kbd>Control</kbd> + <kbd>Option</kbd> + <kbd>D</kbd> to start and again to finish. Press <kbd>Esc</kbd> to cancel.

## One voice, different apps

Optional cleanup adapts to the destination. Mail gets complete sentences, chat keeps a lighter touch, and Terminal gets minimal edits to preserve flags and paths. You can override the tone per app.

Add **SheepTune** to the dictionary with **sheep tune** as a “sounds like” entry. Even with cleanup off, “open sheep tune” becomes “open SheepTune”.

## Run from source

Use a Mac with Xcode and [XcodeGen](https://github.com/yonaskolb/XcodeGen). The app targets macOS 14 and later.

```sh
brew install xcodegen
git clone https://github.com/farique/sheeptune.git
cd sheeptune
xcodegen generate
open SheepTune.xcodeproj
```

1. Run the **SheepTune** scheme on **My Mac**. The project uses local signing by default.
2. Grant **Microphone** access for recording and **Accessibility** access for global shortcuts and text insertion.
3. For local dictation without API keys, select **On-device (WhisperKit)** under **Settings → Transcription** and turn off **Clean up transcripts before inserting** under **Settings → Cleanup**. The first run downloads the selected speech model.

## Where your data goes

| Setting | Processing |
| --- | --- |
| WhisperKit | Audio stays on your Mac. |
| OpenAI or Deepgram transcription | The provider receives audio and dictionary terms. |
| OpenAI or Anthropic cleanup | The provider receives the transcript, dictionary entries, and destination app name when available. Cleanup is enabled by default and requires your own API key. |

API keys live in macOS Keychain. SheepTune stores the dictionary, models, and dictation history, including raw and final text, under `~/Library/Application Support/SheepTune/`.

## Inside the app

- [DictationController](SheepTune/App/DictationController.swift) captures the destination before recording and keeps the transcript if cleanup fails.
- [WhisperKitProvider](SheepTune/Transcription/WhisperKitProvider.swift) shares in-flight model loads and keeps the current model in memory between dictations.
- [TextInserter](SheepTune/Insertion/TextInserter.swift) tries the Accessibility API first. When a field requires paste, it backs up the clipboard and restores it afterward.

Run the [tests](SheepTuneTests) with <kbd>⌘</kbd> + <kbd>U</kbd> in Xcode or from the project directory.

```sh
xcodebuild test -scheme SheepTune -destination 'platform=macOS'
```

## License

[MIT](LICENSE) © 2026 farique

> Pull requests are disabled. If you’d like to make changes, please [fork SheepTune](https://github.com/farique/sheeptune/fork) and develop your own version.
