<div align="center">
  <img src="Examples/CellUseDemo/App.xcassets/AppIcon.appiconset/Skydive.png" width="112" alt="">
  <h1>SkyPhone for iOS</h1>
  <p>Control your iPhone by voice.</p>
  <strong>iOS 27</strong> &nbsp; · &nbsp; Swift 6 &nbsp; · &nbsp; SwiftUI &nbsp; · &nbsp; Metal &nbsp; · &nbsp; WebRTC
  <br><br>
  <a href="#first-session">First session</a> &nbsp; · &nbsp;
  <a href="#build-for-iphone">Build for iPhone</a> &nbsp; · &nbsp;
  <a href="#privacy-and-control">Privacy</a> &nbsp; · &nbsp;
  <a href="#inside-the-app">Inside the app</a>
</div>

<br>

> **“Open Spotify and go to Your Library.”**<br>
> **“Keep the music playing and open Calculator.”**

SkyPhone lets you talk to your iPhone across apps. The assistant you choose sees the screen, and its commands become taps, swipes, typing, and Home presses. Once you’ve installed and paired the app, you can unplug the Mac.

> [!NOTE]
> **Unofficial iOS client**<br>
> This independent project has no affiliation with or endorsement from OpenAI or Apple. It works with a Claude API key or a ChatGPT account with SkyPhone access. The connection is experimental, and service changes can break sign-in or live sessions.

## Choose an assistant

Open **Settings → Assistant** and pick **Claude** or **ChatGPT**.

With Claude, iOS turns your voice into text, on the iPhone when your language supports it. Opening apps, scrolling, typing and tapping words you name need no key and cost nothing. For anything else, add a Claude API key. It stays in the iPhone’s Keychain, and usage is billed to your own account. Claude sees your screen only while it works on a request. It is instructed to ask before it sends, posts, buys or deletes anything. Say “stop” to cancel.

You can speak English or Turkish, choose what the assistant calls you, and type a request instead of saying it.

The steps below describe a ChatGPT session. With Claude, skip step 1.

## First session

| | On your iPhone |
|:--:|:--|
| **01** | **Connect ChatGPT.** Approve sign-in on OpenAI’s page. The app saves your session in the iPhone Keychain. |
| **02** | **Set up phone control.** Keep Wi-Fi on and your phone upright. Allow Local Network access and the local VPN. If prompted, follow the pairing instructions below. |
| **03** | **Start session.** Allow microphone access if prompted. Wait for **Listening**, then say *“Open Calculator and tap seven.”* |
| **04** | **Check the result.** Tap the Live Activity to return to SkyPhone. Choose **Pause** to take a break or **Stop session** to finish. |

<details>
<summary><strong>Pair this iPhone for the first time</strong></summary>

In **Settings → Phone control**, allow the local VPN and Local Network access, then turn on Developer Mode. If the setting is missing, tap [Developer Mode not showing?](Docs/setup.md#check-developer-mode-before-pairing-on-ios-27). Once setup is complete, tap **Start pairing**. Wait for six digits to appear before leaving SkyPhone. Open the iPhone’s **Settings → Privacy & Security → Developer Mode**, select **SkyPhone**, and enter the code. Keep it private.

Return to SkyPhone. If prompted, tap **Prepare iPhone** to download and personalize the [developer image](Docs/setup.md#prepare-developer-services), or use Xcode on a Mac. Tap **Done** when the screen and touch checks finish. Future sessions reuse the saved pairing.

</details>

<details>
<summary><strong>Using Tailscale or another VPN?</strong></summary>

SkyPhone’s [embedded tunnel](Docs/embedded-tunnel.md) routes phone-control traffic back to the iPhone. Activating it can disconnect another VPN, including Tailscale. Stopping voice control leaves the tunnel available for the next session.

To turn it off, open **Settings → Phone control → … → Disconnect** in SkyPhone. Reconnect your usual VPN if needed.

</details>

## Build for iPhone

Use a **physical iPhone running iOS 27** with Developer Mode enabled. On the Mac, select Xcode 27, prepare the phone in Xcode, and use an Apple development team that supports the Network Extensions capability.

Install Git, Python 3, XcodeGen, ripgrep and Rust via rustup. Ensure both `cargo` and `rustup` are on your path.

```sh
git clone https://github.com/JuanQuenga/skydive-ios.git
cd skydive-ios
cp Config/Local.xcconfig.example Config/Local.xcconfig
```

For a free Apple account, run `python3 Scripts/configure-free-signing.py` before building and connect [LocalDevVPN](Docs/setup.md#while-an-agent-runs) on the iPhone.

Set your unique bundle ID and team ID in the ignored local configuration.

```xcconfig
PROBE_BUNDLE_ID = com.example.skydive
PROBE_TEAM = YOUR_TEAM_ID
```

```sh
bash Scripts/build-macos.sh
open CellUseDemo.xcodeproj
```

The [build script](Scripts/build-macos.sh) fetches the pinned dependencies, builds the Rust bridge, generates the Xcode project, compiles an unsigned device build, and runs the Swift package tests. Select the **CellUseDemo** scheme and your iPhone in Xcode. Choose **Product → Run** to sign and install **SkyPhone**.

## Opening apps

Try “Open Calendar”, “Open Spotify” or “Open any other installed app by name”. SkyPhone keeps one app-service connection per paired session and handles launches alongside screenshot capture. If direct launch is unavailable or the app name has no unique match, SkyPhone can still use Home or Search. It checks the next screen to verify which app came to the front.

Direct launch is automatic when the app service is available. **Usage & history** separates time waiting for a launch request to be picked up, time spent in the app service and time waiting for the next screen.

## Privacy and control

> [!IMPORTANT]
> **Start session** shares your entire screen, including visible notifications, with your chosen assistant. ChatGPT also receives your microphone. Sharing starts with one tap once permissions are granted. Returning to the app keeps sharing active until you pause or stop.

- **Your controls** · Use **Settings → Ask next time I use the shortcut** to restore shortcut confirmation. Sign out in Settings to remove the saved ChatGPT session.
- **Your data** · The local report records timings, command categories and outcomes. It excludes screenshots, audio, transcripts, typed text and coordinates. SkyPhone keeps the latest 20 reports on this iPhone, including start dates and build numbers. Use **Settings → Usage & history → Delete history** to clear them.
- **Your usage** · **Settings → Usage & history** shows available account limits and estimates the change during a session. Rounding, delayed updates and other activity can affect the estimate.
- **Usage analytics** · Builds configured for Mixpanel share app opens, Skydive availability check outcomes, [setup steps, retries and failure categories](Docs/onboarding-analytics.md), and session outcomes using a random installation ID. Events include app version and build, device and OS details, and approximate location inferred from the IP address. Screen, audio and conversation content are excluded.
- **Your safety** · A delivered tap can still hit the wrong target. Supervise actions, silence sensitive notifications and pause before opening private screens. Avoid purchases, passwords and destructive actions.

### Starting with the Action Button

On supported iPhones, open **Settings → Action Button → Shortcut → Choose a Shortcut** and select **Start SkyPhone**. Press and hold the button to launch the app. The shortcut requires local authentication and the same sign-in and setup as the Start button. It asks for sharing confirmation on first use. It leaves an active or paused session alone.

### Reading feedback and reviewing a run

The compact Dynamic Island shows five microphone bars while listening, and switches to a short preview when SkyPhone replies. The app checks the latest sound levels every 40 ms while backgrounded and skips redundant updates. The flower turns as SkyPhone performs actions or changes state. iOS controls how often the display refreshes. Press and hold to read the full preview. SkyPhone asks iOS to expand the Island only for answers, explicit spoken replies, and issues or questions for you—routine UI actions stay quiet. Progress updates stay quiet. iOS controls expansion and may play a sound. If screen updates or touch control stall, press and hold the Island for recovery instructions.

If Live Activities are unavailable, you can still read answers in the app.

Tap the **speech bubbles** at the top left to read, copy or share a reply. The latest 30 replies are stored in a protected file on this iPhone, excluded from backups and separate from run reports. Swipe to delete one, use the trash button to clear all, or sign out to erase history. Opening replies keeps the current session sharing. Pause first to keep past answers off the shared screen.

Open **Settings → Usage & history** and choose a run. The timeline shows when a command arrived for processing, how long it spent waiting in the queue, and how long the app waited for a new screen after delivery. The scroll categories describe finger travel as a fraction of the screen (8%, 25%, or 64%). Actual list movement depends on the app. The timeline keeps the latest 512 events per run. Help and reply events record their category only.

### Screen capture and microphone

SkyPhone streams a sequence of screenshots over WebRTC. It skips duplicate frames, waits for fresh images after taps and checks whether a list is still moving after a scroll. Fast animations can still make the next action take longer.

Use **Settings → Test microphone** to check sound locally without starting a session. **Test phone control** checks screenshot capture over the local VPN. Neither test sends audio or screenshots to OpenAI.

<details>
<summary><strong>Why we left out HEVC capture and Automation Mode</strong></summary>

- **HEVC display streaming.** During testing, both SkyPhone and Voice Memos received silence, even after SkyPhone closed. Restarting the iPhone restored sound. An [Apple engineer explains](https://developer.apple.com/forums/thread/837948) that interactive Device Hub sessions disable microphone and camera input for privacy. That makes the display service a likely cause. We couldn't confirm why the silence persisted or isolate the codec itself.
- **Automation Mode.** We tried reading the accessibility state of switches before tapping them. iOS sometimes requested a passcode on every session, startup could stall, and the automation indicator sometimes remained after Stop. This build uses screenshots to locate controls. Check important results, especially alarms.

</details>

## Inside the app

| Layer | What it does |
|---|---|
| [SwiftUI](Examples/CellUseDemo/GlideHome.swift) · [Metal](Examples/CellUseDemo/SkydiveGlass.swift) | Renders the glass mark and manages session controls. The animation respects Reduce Motion. |
| [WebRTC](Examples/CellUseDemo/GlideLive.swift) | Carries microphone audio, screen frames, commands and acknowledgments directly between the phone and SkyPhone. |
| [Frame processing](Examples/CellUseDemo/SkydiveRenderer.swift) | Resizes screen images off the main thread and skips identical frames when the screen is idle. |
| [Touch delivery](Examples/CellUseDemo/GlideCommands.swift) | Maintains contact through a drag and rejects queued input from an earlier screen after navigation. |
| [Live Activity](Examples/SkydiveActivity/SkydiveWidget.swift) | Shows sharing status on the Lock Screen and short replies in the expanded Dynamic Island. |
| [Local diagnostics](Examples/CellUseDemo/GlideDiagnostics.swift) | Records the last run and separates screen processing time from command execution. |

<details>
<summary><strong>Run the app checks on macOS</strong></summary>

```sh
set -e
for check in audio live reconnect login diagnostics renderer glass; do
  bash "Scripts/test-${check}.sh"
done
```

The glass test needs a Metal-capable Mac. These checks cover local behavior. Voice recognition, account access and accurate placement on the Home Screen still require a physical-device test.

</details>

## Future features

**Optional spoken replies** · SkyPhone could use Grok text-to-speech to read replies aloud while you’re using another app. Only the reply text would go to Grok. SkyPhone would keep handling microphone input and phone control, and you could still read each reply in your inbox.

## Credits

Built on [cell-use](https://github.com/Raynan00/cell-use/tree/61871a1df2ffe9850c13b599318b6c4e4292daee), [DeviceHub](https://github.com/JaviSoto/device-hub-ios), [idevice](https://github.com/jkcoxson/idevice) and [WebRTC](https://github.com/stasel/WebRTC). The live connection follows [Freefall’s protocol notes](https://github.com/colonelpanic8/freefall/blob/main/docs/protocol.md).

The artwork comes from Skydive in the ChatGPT Mac app. This project is independent of OpenAI. See [LICENSE](LICENSE), [NOTICE](NOTICE) and [third-party notices](THIRD_PARTY_NOTICES.md) for attribution.
