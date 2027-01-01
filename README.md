# BeamClip

A lightweight, native macOS menu bar clipboard manager (inspired by Maccy) with **pinning**, **persistent history**, **password-manager exclusion**, and **Apple Vision OCR search** so you can search and copy text straight out of screenshots and images in your clipboard.

BeamClip works **100% standalone** with zero network access, and integrates cleanly with the **BeamLink** ecosystem:
- [**beamlink-macos**](https://github.com/Prince-Japheth/beamlink-macos) — E2EE cross-network & LAN clipboard, file browser, remote control, and screen sharing between macOS and Android.
- [**beamlink-android**](https://github.com/Prince-Japheth/beamlink-android) — Companion Android app.

## Features
- **Instant Clipboard History:** Text, files, and images saved locally with `0600` file permissions at `~/.config/beamclip/history.json`.
- **On-Device Vision OCR:** Automatically extracts text from copied images using Apple's `VNRecognizeTextRequest` so searching finds words inside screenshots and lets you click **OCR** to copy just the extracted text.
- **Pinning:** Pin important snippets so they stay at the top and survive **Clear Unpinned**.
- **Privacy First:** Never records clips copied while 1Password, Bitwarden, Keychain Access, or Apple Passwords is the front app, or clips any app marks as concealed or transient. This is always on. You can ignore more apps in Preferences.

## Build & Run
```bash
swift build -c release
swift run BeamClip
```

## License
MIT
