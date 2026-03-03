# Background Runtime — Notes & Entitlements

## Required Xcode Capabilities

Open your target → **Signing & Capabilities** → **+ Capability**:

| Capability | Purpose |
|---|---|
| **HealthKit** | Read live HR, distance, cadence from Apple Health |
| **Background Modes → Audio, AirPlay, and Picture in Picture** | Keeps AVSpeechSynthesizer alive on lock screen |
| **Background Modes → Location updates** | Keeps process eligible for runtime while moving |

## Required Info.plist Keys

Add these to your target's Info.plist (or directly to the XML):

```xml
<!-- HealthKit -->
<key>NSHealthShareUsageDescription</key>
<string>RunnerCoach reads your heart rate, distance, and cadence from Apple Health to power real-time coaching during runs.</string>

<!-- Location -->
<key>NSLocationWhenInUseUsageDescription</key>
<string>RunnerCoach uses your location to keep coaching active while running with the screen locked, and as a pace fallback when HealthKit data lags.</string>

<!-- Background modes (must also enable in Signing & Capabilities) -->
<key>UIBackgroundModes</key>
<array>
    <string>audio</string>
    <string>location</string>
</array>
```

## How Background Audio Works

1. `AudioSessionCoordinator.activate()` sets `AVAudioSession` category to `.playback` with `.duckOthers`.
2. iOS's Background Audio mode (set in Info.plist `UIBackgroundModes: audio`) allows `.playback` sessions to continue after the app backgrounds.
3. `AVSpeechSynthesizer` uses the active audio session; it inherits background eligibility.
4. When the speech queue empties, `AudioSessionCoordinator.deactivate()` notifies other apps to resume full volume.

**No silent audio loop is needed.** The `.playback` category combined with the Background Audio mode entitlement is sufficient for TTS.

## How Background Location Works

- `LocationManager` sets `allowsBackgroundLocationUpdates = true`.
- iOS keeps the process alive as long as significant location changes arrive.
- The blue status bar pill is hidden (`showsBackgroundLocationIndicator = false`).
- Uses `kCLLocationAccuracyHundredMeters` + 10 m filter for minimal battery draw.

## Apple Policy Notes

- **No silent audio abuse:** RunnerCoach only plays audio when a coaching cue is ready. It does not play a silent loop. This is consistent with App Store Review Guidelines §2.5.4.
- **Location scope:** Only "When In Use" is requested. No "Always" access.
- **HealthKit:** Read-only; no write access requested.

## Battery Impact Estimate (60-min run)

| Component | Approx. extra drain |
|---|---|
| HealthKit queries (polling off; push-based) | ~1–2% |
| Location (100 m accuracy, 10 m filter) | ~3–5% |
| LLM API call (1/min, tiny payload) | ~1% |
| TTS playback (1–2 s/min) | ~0.5% |
| **Total overhead** | **~5–8%** above baseline GPS running |
