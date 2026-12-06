# Changelog

This project follows [semantic versioning](https://semver.org). While the
major version is 0, a breaking change bumps the minor version.

## Unreleased

- Distribution: Swift Package Manager only. CocoaPods trunk has been
  read-only since 2 December 2026 and no longer accepts new podspecs, so the
  release workflow no longer pushes to trunk (no version of `VoiceMint` or
  `VoiceMintCore` was ever published there) and the GitHub Release now only
  waits for CI and the SwiftPM check. The podspecs stay in the repository:
  CocoaPods apps install from the git tag,
  `pod 'VoiceMintCore', :git => 'https://github.com/alphaaiservice/voicemint-ios.git', :tag => 'v0.1.1'`
  and the same for `VoiceMint`. No code change.

## 0.1.1 — 2026-12-06

- The default `baseURL` is now `https://api.voicemint.io`, the VoiceMint
  developer API address. The previous default,
  `https://voicemint-api.alphaaiservice.com`, still works: it serves the same
  API, so apps that pass it explicitly keep working.
- `protocol/` re-synced with the canonical copy: the example host in
  MOBILE-PROTOCOL.md and `test-vectors/urls.json` is now `api.voicemint.io`
  (still protocol 1; no wire change).

## 0.1.0 — 2026-12-05

First release. Implements mobile protocol 1.

- `VoiceMintSession` (`start`, `stop`, `mute`, `sendText`) with events as
  main-queue closures, a `VoiceMintSessionDelegate` and an `AsyncStream`
  (`events()`, `run()`).
- Live-session tokens only (`vm_lst_…`, sent as a WebSocket subprotocol);
  secret keys are refused.
- Audio: `AVAudioSession` `.playAndRecord` / `.voiceChat`, `AVAudioEngine`
  voice processing (echo cancellation), capture converted to 16 kHz PCM16 in
  100 ms frames, 24 kHz playback on an `AVAudioPlayerNode`, barge-in flush.
- Audio session interruptions (incoming call) end the session
  (`audioInterrupted`).
- `VoiceMintCore`: the platform-independent protocol, state machine and PCM
  helpers, tested on Linux and macOS against the shared protocol test vectors.
- Swift Package and CocoaPods (`VoiceMint`, `VoiceMintCore`). Foreground only.
