# Privacy Policy & Data Handling — RunnerCoach

## What Data RunnerCoach Accesses

| Data | Source | Purpose | Leaves Device? |
|---|---|---|---|
| Heart rate (bpm) | Apple Health / HealthKit | Coaching context | Derived aggregate only (see below) |
| Running distance (km) | Apple Health / HealthKit | Pace calculation, coaching | Derived aggregate only |
| Cadence (spm) | Apple Health / HealthKit | Form coaching | Derived aggregate only |
| Active energy (kcal) | Apple Health / HealthKit | Context only (not sent to LLM) | Never |
| VO₂ max | Apple Health / HealthKit | Context only (not sent) | Never |
| Location (GPS) | CoreLocation | Background eligibility + pace fallback | Never |

## What Is Sent to the LLM API

When **Derived-only mode is ON** (default), the payload sent to the AI looks like:

```
current_hr=158; pace_min_per_km=5:15; cadence_spm=172; distance_km=3.80;
hr_trend=up; pace_trend=slower; cadence_trend=stable; hr_drift_proxy=4.2;
goal=endurance; last_cues=[ease effort, keep cadence]
```

**No PII is ever sent:**
- No name, email, or user identifier
- No raw GPS coordinates or timestamps
- No raw time-series data (only current snapshot + aggregated trends)
- No device ID or any linkable identifier

## Derived-Only Mode Toggle

In **Settings → Privacy → Derived-only mode**, users can see and control exactly what is sent:

| Toggle | Behavior |
|---|---|
| ON (default) | Only the derived payload above is sent |
| OFF | Same — there is no additional data to unlock. Raw series are never sent. |

The toggle exists for user transparency and trust. Derived-only is always on by design.

## First LLM Call Consent

On the first run session, the app informs the user:

> "RunnerCoach will send anonymised training stats (heart rate, pace, cadence) to the AI to generate coaching cues. No personal information is included. You can review and control this in Settings."

## Data Retention

- RunnerCoach does not store any data on external servers.
- LLM API providers (Anthropic / OpenAI) have their own data retention policies. Review them at:
  - Anthropic: https://www.anthropic.com/privacy
  - OpenAI: https://openai.com/policies/privacy-policy

## HealthKit Compliance

- RunnerCoach requests **read-only** access to HealthKit. It never writes health data.
- Health data is processed entirely on-device.
- Only statistical derivatives (current value + trend direction) are transmitted.

## App Store Privacy Nutrition Label (draft)

| Category | Collected? | Used For | Linked to Identity? |
|---|---|---|---|
| Health & Fitness | Yes (on-device only) | App Functionality | No |
| Location | No (not stored) | App Functionality | No |
| Usage Data | No | — | — |
| Diagnostics | No | — | — |
