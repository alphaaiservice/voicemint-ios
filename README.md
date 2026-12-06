# VoiceMint iOS SDK

Let your iOS app talk to a [VoiceMint](https://voicemint.alphaaiservice.com)
agent by voice: microphone in, the agent's voice out, live transcripts, barge-in.

- Swift Package `VoiceMint` (iOS 15+). CocoaPods only from the git tag (see [Install](#install)).
- `URLSessionWebSocketTask`; events as closures, a delegate or an `AsyncStream`.
- Echo cancellation from the platform: `AVAudioSession` `.playAndRecord` +
  `.voiceChat`, `AVAudioEngine` with voice processing on the input node; the
  agent plays on the same engine so the canceller hears it.
- Barge-in: when the server says the user interrupted, queued agent audio is dropped at once.
- Interruptions: an incoming call (or Siri, or another app taking the audio
  session) ends the session.
- Implements the [mobile protocol 1](protocol/MOBILE-PROTOCOL.md), the same
  contract as the Android, React Native and Flutter SDKs.

> **Never put a VoiceMint secret key (`vm_sk_…`) in an app.** Your backend
> mints a single-use live-session token (`vm_lst_…`, valid 60 s) and gives it
> to the app. The SDK refuses anything else. See [SECURITY.md](SECURITY.md).

## Install

Swift Package Manager (Xcode → File → Add Package Dependencies):

```
https://github.com/alphaaiservice/voicemint-ios   from: 0.1.1
```

```swift
.package(url: "https://github.com/alphaaiservice/voicemint-ios", from: "0.1.1")
// target: .product(name: "VoiceMint", package: "voicemint-ios")
```

### CocoaPods

The pods are **not on CocoaPods trunk**: trunk has been read-only since
2 December 2026 and no longer accepts new podspecs. The podspecs are kept in
this repository, so a CocoaPods app can still install from the git tag. List
both pods, because `VoiceMint` depends on `VoiceMintCore` and CocoaPods cannot
look that up on trunk:

```ruby
pod 'VoiceMintCore', :git => 'https://github.com/alphaaiservice/voicemint-ios.git', :tag => 'v0.1.1'
pod 'VoiceMint',     :git => 'https://github.com/alphaaiservice/voicemint-ios.git', :tag => 'v0.1.1'
```

Prefer Swift Package Manager where you can.

## Info.plist

```xml
<key>NSMicrophoneUsageDescription</key>
<string>Talk to our assistant by voice.</string>
```

Without it iOS terminates the app when the microphone is requested.

## 1. Mint a token on your backend

Your server holds the secret key and exposes an endpoint your app calls when
the user taps "talk". With the VoiceMint server SDKs:

```ts
// Node (@voicemint/sdk)
app.post("/voicemint-token", requireUser, async (req, res) => {
  const s = await voicemint.liveSessions.create(req.body.agent_id, {
    variables: { name: req.user.firstName },   // optional: fills {name} in the agent's prompt
  });
  res.json({ ws_url: s.ws_url, token: s.token });
});
```

```python
# Python (voicemint)
@app.post("/voicemint-token")
def voicemint_token(body: dict, user=Depends(current_user)):
    s = client.live_sessions.create(body["agent_id"], variables={"name": user.first_name})
    return {"ws_url": s["ws_url"], "token": s["token"]}
```

Or plain HTTP: `POST https://api.voicemint.io/api/v1/agents/{agent_id}/live-sessions`
with `Authorization: Bearer $VOICEMINT_API_KEY` (a key with `agents.write`).
Authenticate *your* user on that endpoint: each token spends your credits.

## 2. Talk

```swift
import VoiceMint

@MainActor
final class TalkModel: ObservableObject {
    @Published var state: SessionState?
    @Published var lines: [(Speaker, String)] = []
    private var session: VoiceMintSession?

    func talk(agentId: String) async {
        guard await VoiceMintPermissions.requestMicrophone() else { return showMicSettingsHint() }
        // Fetch the token right before start(): valid 60 s, one session.
        let minted = try await myAPI.voicemintToken(agentId: agentId)   // {ws_url, token} from your backend
        let session = try VoiceMintSession.fromLiveSession(token: minted.token, wsURL: minted.wsURL)
        // or: try VoiceMintSession(token: minted.token, agentId: agentId)   // default production URL
        session.onState = { [weak self] in self?.state = $0 }
        session.onTranscript = { [weak self] role, text, isFinal in if isFinal { self?.lines.append((role, text)) } }
        session.onAgentAudioLevel = { level in /* animate */ }
        session.onError = { error in print(error.kind.rawValue, error.message ?? "") }
        session.onEnd = { reason in print("ended:", reason.rawValue) }
        self.session = session
        session.start()
    }

    func mute(_ on: Bool) { session?.mute(on) }
    func send(_ text: String) { session?.sendText(text) }
    func hangUp() { session?.stop() }
}
```

`async`/`await` instead of closures:

```swift
let stream = session.events()
session.start()
for await event in stream {
    switch event {
    case .state(let s): …
    case .transcript(let role, let text, let isFinal): …
    case .agentAudioLevel(let level): …
    case .error(let error): …
    case .end(let reason): …       // the stream finishes after .end
    }
}
// or simply: let reason = await session.run()
```

Or adopt `VoiceMintSessionDelegate` (every method optional) and set `session.delegate`.
Closures and delegate calls arrive on the main queue.

## API

| | |
|---|---|
| `init(token:agentId:baseURL:configuration:) throws` | socket `wss://…/api/v1/agents/{agentId}/live` (`baseURL` default `https://api.voicemint.io`; `http://` only for localhost) |
| `fromLiveSession(token:wsURL:configuration:) throws` | use the mint response's `ws_url` |
| `start()` | connect and talk; returns at once; once per session |
| `stop()` | hang up (`{"type":"stop"}`); safe any time, any number of times |
| `mute(_:)` / `isMuted` | stop sending the microphone (the session stays open) |
| `sendText(_:) -> Bool` | typed input while live; false if not sent |
| `onState`, `onTranscript`, `onAgentAudioLevel`, `onError`, `onEnd` | closures (main queue) |
| `delegate` | `VoiceMintSessionDelegate` (main queue) |
| `events() -> AsyncStream<VoiceMintEvent>` / `run() async -> EndReason` | async/await |
| `state`, `sessionId` | current state; the server's session id once live |

`SessionState`: `connecting`, `listening`, `speaking`, `ended`, `error`.
`Speaker`: `user`, `agent`. `EndReason`: `user` (you called `stop()`),
`server` (the server ended it, e.g. the 30-minute cap), `error`,
`audioInterrupted` (phone call, Siri, another app). `ErrorKind`:

| kind | what to do |
|---|---|
| `invalidToken` | the app was given something other than a `vm_lst_` token — fix your backend |
| `micDenied` | ask for the microphone first (`VoiceMintPermissions.requestMicrophone()`) |
| `audio` | the audio session or engine could not start (a call in progress?) |
| `unauthenticated` (4401) | token expired (> 60 s), already used, or revoked: mint a new one |
| `noCredits` (4402) | the VoiceMint account is out of credits |
| `forbidden` (4403) | key lacks `agents.write`, token for another agent, or the agent's voice is unavailable |
| `notFound` (4404) | no such agent for the key's owner |
| `busy` (4429 / 1013) | rate limit or capacity: retry in a few seconds with a new token |
| `connectionLost` / `connectFailed` | network: there is no automatic reconnect; start a new session |
| `server` | the server explained (`error.message`) before closing |

A session is single-use: after `.end`, create a new one with a new token.

## Background and audio session

- **Foreground only (v1).** Without the `audio` background mode iOS suspends
  the app (and the microphone) when it leaves the screen; stop the session in
  `sceneDidEnterBackground` / on `scenePhase == .background`.
- While a session runs the SDK owns the shared `AVAudioSession`
  (`.playAndRecord`, `.voiceChat`, loudspeaker by default, Bluetooth HFP
  allowed) and deactivates it with `.notifyOthersOnDeactivation` at the end.
  Don't change the category yourself during a session.
- Each session is billed per started minute while the socket is open
  (under 5 s is free; 30-minute cap): stop it as soon as the user is done.

## Layout and tests

| target | what | tested |
|---|---|---|
| `VoiceMintCore` | protocol codec, `SessionCore` state machine, PCM helpers, URLs — Foundation only | `swift test` on Linux and macOS against [`protocol/test-vectors`](protocol/test-vectors/README.md) |
| `VoiceMint` | `VoiceMintSession`, `URLSessionTransport`, `VoiceProcessingAudioEngine`, permissions | the session wrapper with fakes on Linux/macOS; transport + audio compile on macOS/iOS only |

```bash
swift test                     # Linux or macOS
xcodebuild build -scheme VoiceMint -destination 'generic/platform=iOS Simulator'
```

The audio layer (voice processing, interruptions, routing) needs a real
device to verify; CI builds it for iOS and runs the protocol/state-machine
tests.

## License

[MIT](LICENSE)
