<p align="center"><a href="https://github.com/joeysayshi/life-dashboard-app/releases/latest"><img src="assets/hero.svg" width="100%" alt="Life Dashboard: your whole day on one Mac screen, with Joey, an AI assistant"></a></p>

<p align="center">
  <a href="https://github.com/joeysayshi/life-dashboard-app/releases/latest/download/Life-Dashboard-mac.zip"><img src="https://img.shields.io/badge/Download-for_Mac-ffc83d?style=for-the-badge&labelColor=0b0f1a&logo=apple&logoColor=ffc83d" alt="Download for Mac"></a>
  <a href="https://joeysbarmitzvah.com/life-dashboard/"><img src="https://img.shields.io/badge/Website-what's_new-5bc8ff?style=for-the-badge&labelColor=0b0f1a" alt="Website"></a>
  <img src="https://img.shields.io/badge/macOS_15+-Apple_Silicon-9aa5bd?style=for-the-badge&labelColor=0b0f1a" alt="macOS 15 or later, Apple Silicon">
</p>

## What's on board

<p align="center">
  <img src="assets/joey.svg" width="49%" alt="Joey: say Hey Joey. He answers out loud, runs your Mac and works your iPhone.">
  <img src="assets/today.svg" width="49%" alt="Today: tasks, habits, journal and check-in, with your calendar and the weather.">
  <img src="assets/focus.svg" width="49%" alt="Focus: a focus timer with goals, streaks and music that fits the work.">
  <img src="assets/tapin.svg" width="49%" alt="Tap In: your Mac locks itself when you leave and welcomes you back.">
  <img src="assets/launcher.svg" width="49%" alt="Command K for everything: apps, maths, timers, clipboard history and window tiling.">
  <img src="assets/jarvis.svg" width="49%" alt="Full-screen Joey: a JARVIS-style home screen with live widgets.">
</p>

## Install

**With Homebrew:**

```sh
brew tap joeysayshi/tap && brew trust joeysayshi/tap
brew install --cask joeysayshi/tap/life-dashboard
```

**Or by hand:**

1. **[Download Life-Dashboard-mac.zip](https://github.com/joeysayshi/life-dashboard-app/releases/latest/download/Life-Dashboard-mac.zip)** and open it.
2. Drag **Life Dashboard** into your **Applications** folder.
3. The first time, **right-click it and choose Open**, then **Open** again. macOS asks because the app isn't from the App Store. After that it opens normally.
4. Sign in with a Life Dashboard account, or paste your own [Anthropic API key](https://console.anthropic.com/) so Joey can think.

Everything else (Calendar, Contacts, the microphone, controlling the screen) asks for permission the first time it's needed, and only if you switch it on.

## Good to know

- 🔒 **Your data stays on your Mac.** The only things that leave it are what you ask Joey (sent to the AI to answer you) and, if you sign in, your synced list, habits and journal. Keys are kept in a private file only you can read.
- 🎙️ **"Hey Joey" is off until you turn it on**, and listening happens on your Mac, not in the cloud.
- 📱 **The iPhone app isn't downloadable yet.** It needs a paid Apple developer account to share.
- 🧪 **It's a beta** made by one person in Sydney. Things change fast; see [what's new](https://joeysbarmitzvah.com/life-dashboard/).

## Build it yourself

The full source is here: open `LifeDashboard.xcodeproj` in Xcode 27 or later and press Run. The first build downloads the voice packages and needs Xcode's Metal toolchain (`xcodebuild -downloadComponent MetalToolchain`).

| Folder | What's in it |
| --- | --- |
| `LifeDashboard/` | The Mac app (SwiftUI) |
| `iPhone/` | The iPhone app, its share extension and widgets (set your own team and bundle IDs to run it) |
| `Tools/` | Tests, the Stream Deck plugin and the relay server |
| `Web/` | The web pages for using the Mac from a phone or another computer |

The source is here to read and learn from; it isn't licensed for reuse.

## Updates

New versions show up under [Releases](https://github.com/joeysayshi/life-dashboard-app/releases). Download the new zip and replace the old app.

<sub>Made by <a href="https://github.com/joeysayshi">Joey Summers</a> · <a href="https://joeysayshi.github.io/joey-apps/">more of my stuff</a></sub>
