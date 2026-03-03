# Architecture — RunnerCoach

## Data Flow Diagram

```
Garmin Watch
    │  (BLE sync every ~5 s during run)
    ▼
Garmin Connect iOS
    │  (writes to Apple Health via HealthKit API)
    ▼
Apple Health (HealthKit store)
    │  (HKAnchoredObjectQuery updateHandler fires every 5–20 s)
    ▼
HealthKitManager          LocationManager
    │  EMA-smoothed HR         │  GPS speed (pace fallback)
    │  Delta distance (km)     │
    └──────────────┬───────────┘
                   ▼
            TelemetryModel  (@MainActor ObservableObject)
            ┌─────────────────────────────────────┐
            │  RingBuffer<HR>   (last 100 samples) │
            │  RingBuffer<pace> (last 100 samples) │
            │  totalDistanceKm                     │
            │  elapsedSeconds (Combine timer)      │
            │  snapshot() → TelemetrySnapshot      │
            └─────────────────────────────────────┘
                   │
                   ▼
            CoachingLoop  (async Task, @MainActor)
            ┌────────────────────────────────────────────┐
            │  Every N seconds (default 60):             │
            │    1. snapshot = telemetry.snapshot()      │
            │    2. payload  = Redactor.payload(snapshot) │
            │    3. cue      = try await llmClient.fetch  │
            │       on failure → failSafeCoach.cue()     │
            │    4. dedup check                          │
            │    5. telemetry.appendCue(cue)             │
            │    6. speechSynthesizer.speak(cue)         │
            └────────────────────────────────────────────┘
                   │
          ┌────────┴────────┐
          ▼                 ▼
    LLMClient          FailSafeCoach
    (REST API)         (local rules)
          │
          ▼
    AVSpeechSynthesizer ←── AudioSessionCoordinator
    (background audio)      (AVAudioSession .playback)
```

## Key Design Decisions

### 1. `@MainActor` throughout Core layer
All observable objects (`TelemetryModel`, `HealthKitManager`, `CoachingLoop`) are `@MainActor`-isolated. Delegate callbacks from HealthKit/CoreLocation arrive on arbitrary threads and use `Task { @MainActor in ... }` to hop back. This eliminates data races without explicit locking.

### 2. Push-based HealthKit (HKAnchoredObjectQuery)
Rather than polling on a timer, we use `HKAnchoredObjectQuery` with an `updateHandler`. HealthKit calls our handler when new samples arrive (typically every 5–20 s from Garmin). This is battery-efficient and avoids duplicate processing via the anchor mechanism.

### 3. EMA smoothing for HR
Raw HR samples from HealthKit (sourced from Garmin optical or chest strap) can jump ±5–10 bpm between samples. An Exponential Moving Average (α=0.3) smooths the display and trends without adding lag.

### 4. Composition root (`AppContainer`)
All dependencies are instantiated and wired in `AppContainer`, held as a `@StateObject` in `RunnerCoachApp`. Views receive typed `@EnvironmentObject` dependencies and are never responsible for object creation. This makes tests easy: just instantiate objects directly.

### 5. LLM client is model-agnostic
`LLMClient` sends requests with both `x-api-key` + `anthropic-version` headers (for Claude) and `Authorization: Bearer ...` (for OpenAI-compatible APIs). The response parser handles both JSON shapes. Switching providers requires only changing `BASE_URL` and `MODEL_ID` in `Secrets.plist`.

### 6. FailSafeCoach for offline resilience
Every LLM failure falls through to rule-based coaching. Rules are ordered by safety priority (high HR → fatigue drift → cadence → form). A 5-minute suppression window prevents the same rule from repeating annoyingly.

### 7. Background audio via `.playback` category
`AVAudioSession` category `.playback` + the `UIBackgroundModes: audio` Info.plist key allows `AVSpeechSynthesizer` to speak after the screen locks. No silent audio loop is required. The session is activated/deactivated around each utterance so Music/Podcasts can resume at full volume between cues.

## File Responsibilities

| File | Responsibility |
|---|---|
| `RunnerCoachApp.swift` | Entry point; holds `AppContainer` |
| `AppContainer.swift` | Composition root; wires all dependencies |
| `Config.swift` | Loads API keys from `Secrets.plist` |
| `HealthKitManager.swift` | HK permissions + live HR/distance streams |
| `TelemetryModel.swift` | Ring buffers, trends, snapshot factory |
| `CoachingLoop.swift` | Async timer, orchestrates LLM → speech |
| `LLMClient.swift` | REST call, multi-provider response parsing |
| `FailSafeCoach.swift` | Rule-based offline coaching |
| `SpeechSynthesizer.swift` | TTS queue, background audio |
| `LocationManager.swift` | Background eligibility, pace fallback |
| `AudioSessionCoordinator.swift` | AVAudioSession lifecycle |
| `SettingsStore.swift` | UserDefaults-backed preferences |

## Future Enhancements

- **HKLiveWorkoutBuilder**: Switch to live workout session for sub-second HR latency when the user starts a workout in-app (vs waiting for Garmin sync).
- **watchOS companion**: Render HR tile on Apple Watch face during run.
- **Local on-device LLM**: Use Core ML / mlx to run a small quantised model for fully offline coaching.
- **Workout history**: Store session summaries in CoreData; use past sessions to personalise future prompts.
