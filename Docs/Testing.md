# Build and verification

Use the checked-in `Drift.xcodeproj` and the Swift package in `Engine`. Xcode 27.3 and Swift 6.4.4 were used for the development checks. No generated project files, private signing configuration or additional package downloads are needed.

## Local builds

From the repository root on a Mac with Xcode selected, run the commands below. The Mac command signs locally for development. The generic iOS build checks compilation only. For a phone you own, use the **Drift** scheme in Xcode and your own signing team.

```sh
xcodebuild -project Drift.xcodeproj -scheme "Drift Host" -configuration Release \
  -destination 'platform=macOS' -derivedDataPath .build-artifacts/Derived CODE_SIGN_IDENTITY=- build
xcodebuild -project Drift.xcodeproj -scheme Drift -configuration Release \
  -destination 'generic/platform=iOS' -derivedDataPath .build-artifacts/Derived CODE_SIGNING_ALLOWED=NO build
swift test --package-path Engine
```

The Mac app is at `.build-artifacts/Derived/Build/Products/Release/Drift Host.app`. Keep a stable app location and signing identity for regular use. macOS may need you to reauthorize screen access after replacing an ad hoc build.

## Generated video and input

<p>
  <img src="Images/duo-pattern.png" height="356" alt="Duo receiving H.264 video above a keyboard. The generated test pattern reports two clicks and five keys.">
  &nbsp;&nbsp;
  <img src="Images/duo-rfb.png" height="356" alt="Duo cover screen displaying a compressed RFB test pattern and the trackpad">
  &nbsp;&nbsp;
  <img src="Images/duo-cover.png" height="356" alt="Closed Duo hiding the live session">
</p>

These are simulator captures. The first two screens show frames sent by synthetic servers. No personal Mac desktop appears in them.

### Check the local transport

Stop Drift Host before running the network checks. The route test needs a Tailscale configuration that can reach its own IPv4 address. The burst test uses paired local sockets. Neither reads the screen or posts input to macOS.

```sh
REMOTE_CHECK_TUNNEL=1 DRIFT_VIDEO_BURST=1 swift test --package-path Engine -c release
```

### Test between a Mac and a phone without sharing a desktop

1. Connect both devices to the same tailnet. The phone must be allowed to reach the Mac on TCP 58443.
2. On the Mac run `DRIFT_TEST_PATTERN=1 swift test --package-path Engine --filter patternHost`. Only start this test when the port is free.
3. The test creates the ignored, private file `.build-artifacts/pattern/pairing` containing `DRIFT1|address|key`. Read it locally. Never paste it into issues, chat or an online QR generator.
4. In Drift choose **Scan pairing code → Enter key manually**. Enter the address and key separately. Leave **Remember this Mac** off for this disposable pairing.
5. Confirm the color bars and counters appear. Tap the desktop, send a key, wait for a round trip, then rotate, fold or zoom. Disconnect within four minutes. Check the counters in `.build-artifacts/pattern/result` and the test result on the Mac.
6. The fixture stops and deletes the pairing file on normal exit. A new run makes a new secret. If interrupted, discard the previous file before restarting. Stop the test before launching Drift Host.

For a genuine remote test, use cellular on the phone and a separate network on the Mac. Tailscale must remain connected on both. Test with synthetic frames before granting any screen permissions.

## Evidence and limits

| Area | Checked |
| --- | --- |
| Native builds | arm64 iOS and macOS Release builds, ad hoc Mac signature and launch with sharing off |
| Local routing | A simulated iPhone connected to the same Mac’s Tailscale address. A wrong key failed, a second phone was refused, and stopping the listener closed the session. |
| iPhone | H.264 rendering, direct input, two-finger click and scroll, drag release, pinch with no click, 30 and 60 fps ceilings, rotation and full-screen exit |
| Duo | Outer screen, open inner display, vertical and horizontal hinge layouts, keyboard, trackpad, activity sheet, closed cover and background disconnect |
| Codec | 240 changing 1920 × 1080 frames encoded, transferred and decoded in 1.95 seconds in one local Release run. This synthetic measurement excludes screen capture, physical display timing and a remote network. |
| Screen Sharing | RFB 3.889 negotiation with a synthetic peer, password challenge handling, compressed ZRLE and Raw display, pointer and key events, refusal of anonymous sessions |
| Activity | Simulated Codex and Claude Code hook input, status transitions, field filtering and an entirely synthetic waiting alert |

<p><img src="Images/duo-verified-open.png" width="630" alt="A generated video test filling the inner Duo display when open"></p>

The next hardware checks are a physical iPhone on a second network, camera pairing, Keychain reconnect, a real Mac capture and control session, display-mode restoration, interoperability with Apple’s Screen Sharing server and measured high-refresh rendering. No App Store or TestFlight build is included.
