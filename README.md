# RunnerCoach 🏃‍♂️

An open-source iOS running coach app powered by Claude AI. Get real-time, voice-delivered coaching cues during your run — adjusting dynamically to your heart rate, pace, and distance.

---

## Features

| Feature | Details |
|---|---|
| 🤖 **AI Voice Coaching** | Claude AI analyses live telemetry and speaks personalised coaching cues every ~60 s |
| 💬 **Voice Q&A** | Press-and-hold mic button mid-run to ask the coach a question; spoken answer returned |
| ❤️ **Heart Rate Zones** | Connects to Garmin watch via BLE; displays zone 1–5 with colour-coded feedback |
| 📍 **GPS Route Tracking** | Live route drawn on MapKit map; Brighton Half Marathon course overlay included |
| 🎵 **Music-Friendly Audio** | Ducks music during cues then hands back full volume; works in the background |
| 📊 **Run History** | Saves pace, HR, distance, duration and all AI cues for every run |
| ⚙️ **Customisable Settings** | Target distance, coaching tone (encouraging / strict / data-driven), metric/imperial |

---

## Screenshots

> Coming soon — contributions welcome!

---

## Requirements

- **iOS 16+** (tested on iOS 17/18)
- **Xcode 15+**
- An **Anthropic API key** (get one at [console.anthropic.com](https://console.anthropic.com))
- Optional: **Garmin heart-rate strap** with Bluetooth LE broadcast mode

---

## Getting Started

### 1. Clone the repo

```bash
git clone https://github.com/YOUR_USERNAME/RunnerCoach.git
cd RunnerCoach
```

### 2. Add your API key

```bash
cp Config/Secrets.sample.plist Config/Secrets.plist
```

Open `Config/Secrets.plist` and replace `YOUR_CLAUDE_API_KEY_HERE` with your Anthropic API key:

```xml
<key>CLAUDE_API_KEY</key>
<string>sk-ant-api03-…</string>
```

> ⚠️ `Config/Secrets.plist` is in `.gitignore` — it will never be committed.

### 3. Set your signing team

Open `RunnerCoach.xcodeproj` in Xcode → select the **RunnerCoach** target → **Signing & Capabilities** → choose your personal team.

### 4. Run

Select an iPhone simulator or your physical device and press **⌘R**.

---

## Architecture

```
RunnerCoach/
├── App/                   # AppDelegate, SceneDelegate, dependency wiring
├── Background/            # AudioSessionCoordinator (BLE + audio lifecycle)
├── BLE/                   # BLEHeartRateManager (Garmin / GATT HR profile)
├── Coach/                 # CoachingLoop, FailSafeCoach, LLMClient
├── Config/                # AppConfig, Secrets.sample.plist
├── Core/                  # TelemetryModel, SpeechSynthesizer, LocationManager,
│                          #   BrightonHalfCourse (GPS waypoints), RunHistoryStore
├── Profile/               # Runner profile (age, fitness level, goals)
├── Settings/              # SettingsStore
└── UI/                    # SwiftUI views
    ├── ContentView.swift   # Tab bar + home screen
    ├── RunDashboardView.swift
    ├── HistoryView.swift / RunDetailView.swift
    ├── SettingsView.swift
    └── ProfileView.swift
```

### Key design decisions

- **SilentLooper** — an inaudible AVAudioPlayer loop keeps iOS treating the app as "actively producing audio" so `AVSpeechSynthesizer` can start new utterances in the background (Apple disallows starting new speech when backgrounded without active audio).
- **Two-mode audio session** — `activateForSpeaking()` uses `.duckOthers` so music lowers during cues; `notifyAndReactivate()` calls `setActive(false, .notifyOthersOnDeactivation)` so music apps resume at full volume after each cue.
- **Fail-safe coach** — if the Anthropic API is unavailable the app falls back to a local rule-based engine that still delivers basic HR/pace cues.

---

## Configuration

All user-facing settings live in **Settings → Coach Settings**:

| Setting | Default | Options |
|---|---|---|
| Target distance | 21.1 km | any positive value |
| Coaching tone | Encouraging | Encouraging / Strict / Data-driven |
| Units | Metric | Metric / Imperial |
| Cue interval | 60 s | configurable |

---

## Contributing

Pull requests are welcome! Please open an issue first to discuss larger changes.

1. Fork the repo
2. Create a feature branch: `git checkout -b feature/my-feature`
3. Commit your changes
4. Open a PR

---

## Roadmap

- [ ] Apple Watch companion app
- [ ] Spotify / Apple Music integration (skip track during cues)
- [ ] Strava / Garmin Connect sync
- [ ] Custom race course import (any GPX file)
- [ ] Training plan generation

---

## License

MIT © Contributors — see [LICENSE](LICENSE) for details.

---

## Acknowledgements

- [Anthropic](https://www.anthropic.com) for the Claude API
- Apple MapKit & CoreLocation
- Garmin / Bluetooth GATT heart-rate profile
