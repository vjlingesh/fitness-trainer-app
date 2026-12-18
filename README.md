# Fitness Trainer

A personal training app for iPhone and Android, driven by a plain-text plan.

You describe your training in a set of YAML files (the "catalog"): which exercises you do,
your weekly schedule, phases, nutrition targets, supplements, recovery work and benchmarks.
A small Python pipeline checks the catalog and compiles it into one `plan.json` file. Both
apps bundle that file and use it to run your day: what to train today, set logging,
progression prompts, a muscle "heat" map on a 3D body, meal and supplement tracking, body
composition trends, and an optional AI coach chat.

The catalog ships with a full exercise library: about 140 movements with muscles, movement
pattern, library section, gym and home variants, equipment, form notes, generic safety cues,
progression ladders (easy to hard rungs) and advance/regress rules. Around it sits a small
generic example plan (schedule, day shape, nutrition, metrics) that only exists so both apps
build and run. Edit or extend the library with your own AI assistant, and keep everything
personal (your records, your rules, your weekly plan) in the gitignored `private/` folder
(see [Use it with your own medical records](#use-it-with-your-own-medical-records)).

> This is a personal project, not a medical device. Nothing it shows is medical advice.

## Repo layout

| Path | What it is |
|---|---|
| `src/fitness_trainer/` | Python pipeline: loader, validation, exporter, markdown/HTML renderer, LAN sync server |
| `src/fitness_trainer/catalog/` | The catalog (YAML): full exercise library (`exercises.yaml`, `exercise_groups.yaml`, `progression_patterns.yaml`, `equipment.yaml`, `body.yaml`) plus a generic example plan in the other files |
| `src/fitness_trainer/bodymesh/` | 3D body model (built from BodyParts3D, see its `LICENSE-ASSETS.md`) and its web viewer |
| `tests/` | Python tests for the pipeline |
| `tools/` | `make_secrets.py` (carries your API key into the apps), body-mesh fetch script, git pre-commit hook |
| `ios/` | iOS app: Swift, SwiftUI, SwiftData. Open `ios/FitnessTrainer.xcodeproj` |
| `android/` | Android app: Kotlin, Jetpack Compose, Room. Open the `android/` folder in Android Studio |
| `private/` | Your own records and catalog. Gitignored, never committed |
| `Makefile` | Shortcuts for every step below (each target is commented) |

The two apps are separate codebases that read the same `plan.json`. The engine logic
(rotation, muscle heat, weekly deficit, session resolution, body composition) is written
twice, once in Swift and once in Kotlin, and the two are kept as mirrors of each other.

## Prerequisites

- macOS for the iOS app (the Python pipeline and Android app also work on Linux)
- Python 3.12 or newer and [Poetry](https://python-poetry.org/docs/#installation) 2.x
- iOS: Xcode 16 or newer, an Apple ID (a free one works for running on your own phone)
- Android: JDK 17 and the Android SDK (Android Studio installs both), a phone with Android 8.0 (API 26) or newer
- Optional: `swiftlint` (`brew install swiftlint`) for `make lint`

## Setup

### 1. Python pipeline

```sh
git clone <this repo>
cd fitness-trainer-app
poetry install
poetry run pytest -q              # the pipeline's tests
make export                       # writes plan.json into both apps from the bundled catalog
```

Other useful commands:

```sh
poetry run plan show week         # print this week's plan in the terminal
make site                         # render the plan as markdown + an HTML page in site/
make export CATALOG=private/catalog   # build both apps from your own catalog
```

Run `make export` again every time you change the catalog, then rebuild the app.

### 2. API key (optional)

The AI coach chat and the meal-photo estimator call [OpenRouter](https://openrouter.ai).
Everything else works without a key.

```sh
cp .env.example .env              # .env is gitignored
# edit .env and set OPENROUTER_API_KEY
make secrets                      # writes the key into both apps' generated (gitignored) source
```

You can also skip this and paste a key into the app's settings screen later.

### 3. iOS app

1. `make export secrets` (if you haven't already).
2. Open `ios/FitnessTrainer.xcodeproj` in Xcode.
3. Select the `FitnessTrainer` target, open **Signing & Capabilities**, and:
   - pick your own **Team** (your Apple ID), and
   - change the **Bundle Identifier** from `com.example.fitnesstrainer` to something unique,
     for example `com.yourname.fitnesstrainer`. Do the same for the `FitnessTrainerTests` target.
4. Pick your iPhone or a simulator and press Run.
5. On first launch the app asks for HealthKit access (it reads last night's sleep). It also asks
   for camera and photo access when you use the meal-photo feature.

Tests: `make ios-test` (runs on the iPhone 17 simulator; edit the destination in the
`Makefile` if you have a different one).

### 4. Android app

1. `make android-export secrets`.
2. Open the `android/` folder in Android Studio. It creates `android/local.properties` with
   your SDK path. Without Android Studio, copy `android/local.properties.example` to
   `android/local.properties` and set `sdk.dir`.
3. If you build from the command line, check the `JAVA_HOME` and `ANDROID_HOME` paths at the
   top of the `Makefile` match your machine, or export them in your shell.
4. Plug in your phone with USB debugging on and run `make android-install`, or press Run in
   Android Studio.
5. The greeting uses a placeholder name. Change `NAME` in
   `android/app/src/main/java/com/fitnesstrainer/droid/ui/Person.kt` to your own.

Tests: `make android-test`.

The debug build is signed with the Android debug key, which is fine for your own phone. For
a release build you need your own keystore; keep it and its passwords out of the repo (the
`.gitignore` already blocks `*.jks`, `*.keystore` and `keystore.properties`).

### 5. Optional: LAN sync server (pipeline side only)

`poetry run plan serve` starts a small token-protected server on your local network that
accepts a log upload into `logs/latest.json` and serves `plan.json`. Neither app currently
includes a client for it; logs leave the phone through the share sheet instead. The token is
generated on first run in `logs/sync-token.txt`, and the whole `logs/` folder is gitignored
because your logs are personal.

## Keys and config values

| Value | Needed for | Where to get it | Where to put it |
|---|---|---|---|
| `OPENROUTER_API_KEY` | AI coach chat, meal-photo estimate (optional) | https://openrouter.ai/keys | `.env` (copy from `.env.example`), then `make secrets`. Or paste it into the app's settings |
| Apple Team | Installing the iOS app on a device | Your Apple ID, added in Xcode > Settings > Accounts | Xcode > target > Signing & Capabilities > Team |
| iOS Bundle Identifier | Installing the iOS app on a device | Make one up, reverse-DNS style | Xcode > target > Signing & Capabilities (replace `com.example.fitnesstrainer`) |
| `sdk.dir` | Building Android from the command line | Your Android SDK install path | `android/local.properties` (copy from `android/local.properties.example`); Android Studio writes it for you |
| `JAVA_HOME`, `ANDROID_HOME` | `make android-*` targets | Your JDK 17 and SDK paths | Your shell, or the top of the `Makefile` |
| Sync token | `plan serve` (optional) | Generated automatically on first run | `logs/sync-token.txt` (gitignored) |
| Your name | Android greeting | You | `android/app/src/main/java/com/fitnesstrainer/droid/ui/Person.kt` |

There are no other keys. The apps use no Firebase, analytics or ads, so there is no
`google-services.json` or `GoogleService-Info.plist` to set up.

## Use it with your own medical records

The bundled exercise library is generic and the plan around it is a placeholder; neither
knows anything about you. The point of the app is a plan built around your body: your scans, your lab results, your injuries, what your physio told you to do and
what to avoid. Here is how to set that up without any of it ever reaching GitHub.

1. **Put your records in `private/`.** For example `private/medical/` for lab PDFs, DEXA or
   InBody scans, MRI reports and physio notes. Everything in `private/` except its README is
   gitignored.

2. **Copy the catalog into `private/`** (the exercise library comes with it):

   ```sh
   cp -R src/fitness_trainer/catalog private/catalog
   ```

3. **Point your own AI assistant (for example Claude Code, run from this repo) at both.** A
   prompt that works well:

   > Read everything in `private/medical/`. Summarise my findings, injuries, restrictions
   > and goals, and show me that summary before changing anything. Then edit the YAML in
   > `private/catalog/` so the plan fits me: choose exercises from the library in
   > `exercises.yaml` (add new ones if something I need is missing), add cautions,
   > `prehab_for` tags and avoid-lists for my injuries, tighten `progression_patterns.yaml`
   > for any joint that needs it, set my phases and weekly schedule in `schedule.yaml` and
   > `day.yaml`, and fill in `metrics.yaml` with my real baseline numbers and scans. Keep the file structure and field names
   > exactly as they are; `src/fitness_trainer/loader.py` and `models.py` define what is
   > valid. After each change run
   > `poetry run plan export --catalog private/catalog --out /tmp/plan-check.json`
   > and fix any error it reports. Cite which record each change comes from, in a YAML
   > comment. Do not write anything outside `private/`.

   To improve the shared library itself (a new exercise, better form cues), edit
   `src/fitness_trainer/catalog/exercises.yaml` directly, but keep anything about your own
   body out of it: a cue that only makes sense because of your injury belongs in your
   private copy.

4. **Build the apps from your catalog:** `make export CATALOG=private/catalog`, then rebuild
   in Xcode or run `make android-install`.

5. **Never commit your records or your catalog.** Before every commit run `git status` and
   check nothing under `private/` is staged. Note that `make export` writes your plan into
   `ios/FitnessTrainer/Resources/plan.json` and `android/app/src/main/assets/plan.json`, and
   those two files *are* tracked. Once they hold your plan, either don't commit them or keep
   your fork private. `git update-index --skip-worktree <file>` on both stops git from
   offering them for commit.

Have a clinician check anything your AI assistant writes about injuries, medications or
lab values before you train on it.

## License notes

The 3D body model is derived from BodyParts3D; see
`src/fitness_trainer/bodymesh/LICENSE-ASSETS.md` for its terms. three.js is bundled under
its MIT license.
