<p align="center">
  <img src="Sources/Viewer/Assets.xcassets/AppIcon.appiconset/Drift-1024@1x.png" width="84" alt="">
</p>

<h1 align="center">Drift</h1>
<p align="center"><strong>Control your Mac from iPhone or iPhone Duo over your tailnet.</strong></p>
<p align="center">
  <img src="Docs/Images/iphone-welcome.png" height="412" alt="Drift connection screen on iPhone">
  &nbsp;&nbsp;
  <img src="Docs/Images/duo-practice.png" height="412" alt="Local practice desktop above the keyboard and trackpad on iPhone Duo">
</p>
<p align="center"><em>A sample saved Mac on iPhone and the offline practice desktop on Duo.</em></p>

Drift takes its name from the way two pilots sync with their machine in *Pacific Rim*. On iPhone, swipe anywhere on the desktop or trackpad to steer the pointer. On Duo, bend the screen to bring up a keyboard below the desktop. Open it flat to get your whole screen back.

**Developer preview · 0.1.0** — Build from source in Xcode. [See the live video tests and current limits](Docs/Testing.md).

## Setup

Open `Drift.xcodeproj` in Xcode 27.3. The project has two shared schemes and a local Swift package. The viewer targets iOS 17.4 or later. Automatic hinge behavior needs iOS 27.1 or later on Duo. The host targets macOS 14 or later.

Run **Drift** in the simulator. Spin the laptop with a swipe, choose a finish, then tap **Try the controls** to open an offline desktop. With a Mac saved, find **Try the controls** in the ••• menu. Reduce Motion skips the opening animation. [Watch the transition into Practice](Docs/Images/drift-open.mp4).

### Pair with Drift Host

1. Connect the iPhone and Mac to the same [Tailscale network](https://tailscale.com/download). Allow the intended phone to reach the Mac on TCP 58443 in your [tailnet policy](https://tailscale.com/docs/features/access-control/grants). Leave router port forwarding off.
2. Run **Drift Host** on the Mac. Grant Screen Recording when you’re ready to share. For remote input, also grant Accessibility and turn on **Allow keyboard and pointer**. Follow any macOS prompt to reopen the app.
3. Choose **Start sharing** → **Show pairing code**. Keep the Mac awake. Closing the window leaves sharing active. Use the Drift menu bar icon to reopen the window, stop sharing or quit. A dot beside the icon indicates a connected iPhone. The Mac’s screen stays visible locally.
4. Run **Drift** on your iPhone. For device signing, configure your team and [the shared widget App Group](Docs/Testing.md#widget-signing) for both iOS targets. You can keep a local team setting in the ignored `Config/Local.xcconfig` using `DEVELOPMENT_TEAM = YOUR_TEAM_ID`.
5. Tap **Scan pairing code**, check the Mac’s displayed address and connect. For manual pairing, choose **Manual key** on the Mac and **Enter key manually** on iPhone. Treat the code like a password.

**Remember this Mac** saves the key in the iPhone Keychain with device authentication. When you have several saved Macs, select the name to switch between them. Tap the laptop or **Connect** to reconnect. Use **Forget** in the ••• menu to remove the local entry and its widget snapshot. **Revoke pairing** on the Mac stops sharing and invalidates all phones using that key.

### Use macOS Screen Sharing

If your Mac already permits [VNC password access](https://support.apple.com/guide/remote-desktop/virtual-network-computing-access-and-control-apde0dd523e/mac), tap **Use Screen Sharing**. Enter its Tailscale IPv4 address or full [MagicDNS](https://tailscale.com/docs/features/magicdns) name ending in `.ts.net` and its separate VNC password. This route needs TCP 5900 and works without Drift Host.

The legacy viewer accepts 1–8 printable ASCII characters. It never saves the password. Keep your Mac account password separate. This mode relies on Tailscale for transport protection, and macOS Screen Sharing may also listen on other networks. See [security and access boundaries](SECURITY.md).

## System activity and widgets

<p align="center">
  <img src="Docs/Images/iphone-activity.png" height="412" alt="The Practice dashboard with four simulated readings and a CPU history chart">
  &nbsp;&nbsp;
  <img src="Docs/Images/iphone-widget.png" height="412" alt="A Drift widget pinned to a sample Mac showing Memory and the time of its last reading">
</p>
<p align="center"><em>Simulator previews with sample readings.</em></p>

In **Drift Host**, turn on **Show system activity** before starting sharing. During a session, open **Session options → System activity**. Select a card for a closer look at up to 30 readings, about one minute. The Practice dashboard uses labeled sample data. [See the Duo layout](Docs/Images/duo-activity.png).

- **CPU** shows the percentage of time all cores spent working over the sampling interval.
- **Memory** estimates used physical memory from nonpurgeable anonymous pages, wired pages and compressed pages.
- **Battery temp** shows battery pack temperature in °C. The detail view also reports the Mac’s system-wide thermal state.
- **Power** shows the Mac’s total system load in watts when available. The detail view shows battery level and power source on supported hardware.

Missing readings appear as a dash. Older hosts and Apple Screen Sharing do not send these readings.

Save a Mac and open **System activity** from Home for the last reading. To add a widget, open the iPhone widget gallery and choose **Drift → Mac activity**. Edit the widget to pin a Mac and choose the featured reading. With no pin it follows the selected Mac. Tap to reconnect with device authentication. The medium widget also opens the activity view from the smaller readings. On the Lock Screen, choose the rectangular reading or the circular reconnect shortcut.

Widget readings carry a timestamp. Drift requests an update at the first reading, about once a minute during a session and on disconnect. [WidgetKit schedules refreshes](https://developer.apple.com/documentation/widgetkit/keeping-a-widget-up-to-date). The widget never polls the Mac.

## Controls

In landscape, the controls move to the side opposite the camera. The compact trackpad uses the space beside the desktop. In portrait, the picture fills the available width. Drift preserves the Mac’s proportions, so a different display shape can leave space on two sides.

<p align="center"><img src="Docs/Images/iphone-landscape.png" width="690" alt="iPhone in landscape with the Practice desktop, narrow trackpad and session controls along the right edge"></p>

The ring marks where a click will land. Drift groups taps within 16 points of one another on the same surface. The updated Drift Host uses the phone’s click count. Older hosts and macOS Screen Sharing use their own timing. Once a swipe starts, you can rest your finger without clicking. Lift and press again to start a new hold.

| Action | Gesture or control |
| --- | --- |
| Move the pointer | Swipe on the desktop or trackpad. Lift and reposition your finger to keep moving |
| Left-click | Tap anywhere on either surface to click at the pointer |
| Double-click | Tap twice in the same spot. Start the second touch within 220 ms of lifting the first |
| Right-click | Hold still for 0.4 seconds or tap with two fingers. Slide after the right-click to steer through the menu |
| Hold and drag | Tap, touch down again in the same spot within 220 ms and move immediately or hold first. Lift to release |
| Scroll | Swipe with two fingers |
| Inspect detail | Pinch the desktop. The view follows the pointer. In View only, swipe to pan. Tap **Fit** to reset |
| Type a shortcut | Tap a modifier such as ⌘, then a key |
| Change layout | Use **Layout** for Automatic, Desktop, Laptop, Trackpad or Full screen |
| Exit full screen | Tap the top-right chevron |
| End a session | Tap ×, switch apps or stop sharing on the Mac |

On Duo, closing the hinge hides the desktop and activity panel behind a cover. The connection stays active while Drift is in the foreground. Reopen the phone, tap **Open desktop** or disconnect from the cover.

## Picture and activity

Drift Host uses ScreenCaptureKit and low-latency H.264. Switch displays and change quality in **Session options**. The stream adapts to the available area and requests more detail when you zoom.

| Quality | Maximum long edge | Requested frame rate ceiling |
| --- | ---: | ---: |
| Economy | 1280 px | 30 fps |
| Balanced | 1920 px | 60 fps |
| Fluid | 2560 px | 120 fps |

Actual updates depend on the display, content, hardware and tailnet path. Static desktops may send no updates for several seconds.

- **Fit Mac resolution** optionally picks a smaller, compatible desktop mode on a single unmirrored landscape display. It aims to make text larger and restores the previous mode on disconnect. Windows may move. Leave it off to change the video size alone.
- **Show coding activity** shares recent status from configured Codex or Claude Code hooks. An amber terminal icon means a session is waiting. [Configure the optional local hooks](Docs/Coding.md).

Drift has no hosted account service, analytics, clipboard sync or audio capture. Connections require the Tailscale tunnel. There is no direct LAN, USB or public-internet fallback.

## Development

```sh
swift test --package-path Engine
```

[Build and verification guide](Docs/Testing.md) · [Security notes](SECURITY.md) · [Optional coding hooks](Docs/Coding.md)
