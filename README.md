<p align="center">
  <img src="docs/banner.png" width="100%" alt="SkydivePad: say it, your iPad does it">
</p>
<p align="center">
  <b>Voice control for iPad.</b> Say what you want; SkydivePad taps, types, scrolls and switches apps for you.
</p>
<p align="center">
  <img alt="Platform" src="https://img.shields.io/badge/platform-iPadOS-000000?logo=apple">
  <img alt="Speech" src="https://img.shields.io/badge/speech-on--device-2ea44f">
  <img alt="License" src="https://img.shields.io/badge/license-Apache--2.0-blue">
  <img alt="PRs welcome" src="https://img.shields.io/badge/PRs-welcome-8a63d2">
  <a href="README.zh-CN.md"><img alt="Chinese" src="https://img.shields.io/badge/docs-Chinese-red"></a>
</p>
<p align="center">
  <a href="#demo">🎬 Demo</a> ·
  <a href="#what-it-can-do">✨ Features</a> ·
  <a href="#install">🚀 Install</a> ·
  <a href="#architecture">🧠 Architecture</a> ·
  <a href="#community">🤝 Community</a>
</p>

## Demo

<p align="center">
  <a href="

https://github.com/user-attachments/assets/e6d368a4-0b2d-4969-87e6-4ff7271ec2bd

"><b>▶ Watch the demo (90 s, with sound)</b></a>
</p>

> 🗣️ *"Open YouTube and search Michael Jackson and play the first video."*<br>
> 🗣️ *"Stop the video and start a 5 second timer."*

## Why SkydivePad

| 🎙️ Just talk | 📱 Works across apps | 🔒 On-device speech | 🔌 Your own model |
|:---:|:---:|:---:|:---:|
| Several steps in one sentence | A floating bar follows you everywhere | Recognised on-device by SenseVoice | Any OpenAI-compatible vision endpoint |

SkydivePad is an iPadOS take on [MiniSkydive](https://github.com/MiG-NJU/MiniSkydive): a small agent that
looks at the screen, asks a vision model what to do next, and performs the touch itself. You talk, it acts.
A small floating bar stays on top of whatever app you are in and shows what it heard and what it is doing.

## What it can do

| You say | What happens |
|---|---|
| "Open Clock" | Launches the app |
| "Set a 10 second timer and start it" | Turns the picker wheels to the value, presses Start |
| "What is 3.5 plus 2.25" in Calculator | Presses the keys and reads the result |
| "Turn off Dark roast", "set volume to 70" | Flips the switch or drags the slider, then checks the new value |
| "Scroll down", "go to row 35" | Scrolls, or scrolls until the item is on screen |
| "Pause" / "resume" | Pauses or resumes the playing video |
| "Next video", "previous", "full screen", "skip ad" | Presses the player's own control |
| "Go home" / "exit YouTube" | Presses Home |
| "Louder", "quieter", "mute", "full volume" | Sets the system volume, in any app |
| "Open YouTube, search for … and play the fourth video" | Works through the steps one by one |
| "Stop" | Cancels the running task |

Commands can be spoken in English or Chinese. The app only listens and acts; it does not talk back.

## Architecture

Speech is understood on the iPad, language understanding and visual decisions are made by cloud models, and
everything that touches the screen is done and checked by code on the iPad.

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/arch-en-dark.svg">
    <img src="docs/arch-en.svg" width="800" alt="SkydivePad architecture: listen, route, observe, decide, act">
  </picture>
</p>

### Three model roles

| Role | Default on OpenAI | Sees | Job |
|---|---|---|---|
| Router | `gpt-4o-mini` | the words only | Decides what kind of request this is. Simple ones are then carried out with no further model call |
| Step model | the model you configure (`gpt-6.1-sol`) | screenshot, on-screen text, control list, plan, history | Chooses the next action in a small grammar |
| Planner | `gpt-6.1-sol`, low reasoning effort | the same, plus why it is being asked | Lays out the steps, verifies "done", and replans when stuck. After the act-then-reflect design of [MiniSkydive](https://github.com/MiG-NJU/MiniSkydive) |

On other OpenAI-compatible endpoints all three use the configured model.

### 1. Listen
Audio is transcribed on the iPad by SenseVoice-Small through
[sherpa-onnx](https://github.com/k2-fsa/sherpa-onnx), with Silero VAD cutting the stream into utterances and echo
cancellation on. Pieces separated by a short pause are joined into one request. Explicit stop words ("stop" and its Chinese equivalents)
are acted on at once, without a model. Requests spoken while a task runs are queued, up to three.

### 2. Route
The router answers with one line: a player command, a volume command, `home`, `open APP`, `screen`, `task` or
`ignore`. A sentence that asks for two or more things is always a `task`.

### 3. Observe
iPadOS gives ordinary apps no way to see or control other apps. SkydivePad uses the channel Xcode's UI tests use:
it loads Apple's XCTest automation framework from the developer disk image and opens an automation session from
inside the app. Each step reads a screenshot, the text on it (on-device OCR) and the **control list** of the app
in front, with every control's name, value and position. Before the models see it:

- System status bar controls and controls scrolled off sideways are left out.
- Icons with no usable name get a numbered tag drawn on the screenshot.
- Whether a video is full screen and whether an ad is playing are measured and stated.
- The assistant's own floating bar is recognised, dragged out of the way if it covers what is needed, and its
  text is removed.

### 4. Decide
The step model replies in a one-line action grammar, for example `click_el 14 Start`, `set_el 3 10`,
`type hello`, `scroll_to Row 35`, `open_app Clock`, `media pause`, `done`. For a `task`, the planner works beside
the first actions and its plan is added to later steps.

### 5. Act, then check
- A control is addressed by number **and** name. If they disagree, the name wins.
- After a tap the app waits until the screen stops changing before it looks again.
- Wheels, switches and sliders are read back and corrected.
- A tap that changes nothing is retried at the ends of the control.
- The same target is not scrolled for twice once both ends have been reached.
- Player commands are pressed by the app itself, because player controls fade out before a screenshot could go to
  a model and back.
- Volume is set directly through the system volume slider.
- Repeating without progress counts as stuck: the planner is asked before the task gives up. It is consulted at
  most three times per task.

### The floating bar
A Picture in Picture window styled as a status strip. It shows the live caption and each step, and keeps the app
and its microphone alive over other apps.

### Source map

| File | Role |
|---|---|
| `app/Sources/Voice.swift` | Microphone, VAD, on-device and cloud speech recognition, stop words |
| `app/Sources/Router.swift` | Sorting a request |
| `app/Sources/Brain.swift` | Step model, action grammar, built-in rules used without a model |
| `app/Sources/Planner.swift` | Planning and verification |
| `app/Sources/Agent.swift` | Agent loop, checks, guards, player and volume commands |
| `app/Sources/Device.swift` | Screenshot, OCR, control list, touch, floating-bar avoidance |
| `app/Sources/Overlay.swift` | The Picture in Picture bar |
| `app/Sources/UI.swift`, `App.swift` | Interface and task queue |
| `app/Sources/SDEngine.m`, `SDSpeech.m` | Bridges to XCTest automation and sherpa-onnx |

## Requirements

- An iPad that can run iPadOS 18 or later, in Developer Mode (built on an iPad Air 13-inch (M3), iPadOS 27.2)
- A Mac with Xcode, needed once for setup and again after each iPad restart
- An Apple Account for signing (a free one works; apps signed with it expire after 7 days)
- An API key for an OpenAI-compatible vision model (such as `gpt-6.1-sol`)

## Install

```sh
git clone https://github.com/jacksonfang-mlsys/SkydivePad.git
cd SkydivePad/app
brew install xcodegen
./fetch_deps.sh                                   # speech model + libraries, about 290 MB
echo 'DEVELOPMENT_TEAM = <your team id>' > Local.xcconfig
xcrun devicectl list devices                      # find your iPad's identifier
UDID=<your ipad identifier> ./build.sh            # builds and installs
```

## First launch

1. **Trust the computer.** Connect the iPad to the Mac and tap **Trust**.
2. **Turn on Developer Mode.** Settings > Privacy & Security > Developer Mode, restart, confirm. If the switch
   is missing, open Xcode's *Devices and Simulators* window with the iPad connected.
3. **Trust your developer profile.** Settings > General > VPN & Device Management.
4. **Open SkydivePad** and expand **Access**. Allow the microphone, and approve **Enable UI Automation** when
   iPadOS asks (Touch ID or passcode).
5. The Access panel shows **All set** when the automation service is reachable.

After an iPad restart, connect it to the Mac once (opening Xcode's Devices window is enough) and reopen
SkydivePad.

## Configure the model

Expand **Model** in the app and fill in:

| Field | Example |
|---|---|
| Base URL | `https://api.openai.com/v1` |
| Model | `gpt-6.1-sol` |
| API Key | your key (stored in the iPad's Keychain) |

Any OpenAI-compatible endpoint that accepts images works. Settings are saved as you type. Without a model, a small set of built-in rules still handles `open <app>`, `go home`,
`tap <text>` and `scroll up/down`.

**Speech** defaults to on-device recognition and needs no setup. A cloud transcription endpoint can be used
instead (ASR URL / ASR Model / ASR Key).

**Appearance** follows the system, or can be fixed to light or dark. The interface language switches between
English and Chinese from the top-right corner.

## Use it

1. Tap **Start**. The floating bar appears and the app starts listening.
2. Switch to any app and speak.
3. The bar shows the live caption, then each step as it is carried out.
4. Say **stop** to cancel. Volume, pause and similar commands work the same way.
5. Tap **Stop** in SkydivePad to turn listening off.

Tips: one sentence can hold several steps; say it without long pauses. Name things as they appear on screen.
Commands given while a task is running are queued (up to three).

## Privacy

- Speech recognition runs on the iPad by default.
- The transcribed words are sent to the endpoint you configured, including speech that turns out not to be a
  request. A wake word can be turned on so that only requests that start with it are used.
- Every model step sends **a screenshot of your screen and the names of on-screen controls** to the endpoint
  you configured, so you decide where your data goes.
- The API key is kept in the Keychain. A local activity log (commands and actions, no screenshots) is kept in
  the app's Documents folder.

## Develop and test

```
app/Sources/      the app: Voice (speech), Device (observe + touch), Brain (model + grammar),
                  Agent (loop and checks), Overlay (floating bar), UI, SDEngine.m (XCTest bridge)
app/Gallery/      a test app with one of every common control and a readable state string
host/             test runners and an older Mac-driven variant
```

- `host/gallery_test.py`: 22 deterministic cases against the Gallery app, no model, no cost.
  Run `app/build_gallery.sh` first.
- `host/route_cases.tsv`: held-out phrases for checking the router.
- `host/regress.py [gallery|apps|all]`: the same idea with the real model. **Costs API credit.**
- `app/run_script.sh "<commands>" <seconds>`: drive the app with scripted commands and read back the log.
- `app/package_ipa.sh`: build the unsigned IPA.

Write your iPad's identifier to `app/.udid` (ignored by git) or pass `UDID=...` to these scripts.

## Community

SkydivePad is built in the open, and every iPad and every app teaches it something new.

- 💡 **Share an idea** or a command you wish it understood: [open an issue](https://github.com/jacksonfang-mlsys/SkydivePad/issues/new/choose)
- 🐛 **Report a moment it got lost**: what you said, the app, and the activity log
- 🔧 **Send a pull request**: start with [CONTRIBUTING.md](CONTRIBUTING.md)
- ⭐ **Star the repo** if talking to your iPad makes you smile

## Acknowledgements

- [MiniSkydive](https://github.com/MiG-NJU/MiniSkydive) (Apache-2.0): the idea, the in-app model setup and
  the one-line action grammar follow its design.
- [sherpa-onnx](https://github.com/k2-fsa/sherpa-onnx) (Apache-2.0), SenseVoice-Small and Silero VAD: on-device speech.
- [WebDriverAgent](https://github.com/appium/WebDriverAgent) (BSD-3-Clause): its published headers of Apple's
  XCTest automation classes were the reference for the calls in `app/Sources/SDEngine.m`.

## License

[Apache-2.0](LICENSE). Third-party components keep their own licenses; see [NOTICE](NOTICE).
