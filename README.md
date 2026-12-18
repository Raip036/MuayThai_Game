# Muay Thai Simulator

A Muay Thai training game that reads your punches from an ordinary webcam. You stand facing the laptop, throw punches at a heavy bag or at a virtual coach holding pads, and slip his shots. An optional training check-in suggests a lighter or shorter session on days you feel worse, for players using GLP-1 medicines.

Final-year MEng project, UCL. It works end to end; so far it has only been tested on its author.

## What it does

- **Tracks punches from a webcam.** Jab, cross, lead hook, rear hook, lead uppercut, rear uppercut. No sensors or controllers.
- **Three more punches, new and being trained.** Shovel hook, overhand and hammer fist. The code is in, but the model has no recordings of them yet. They switch on in the game once you record them.
- **Four modes.** Free bag (hit freely), Hands (left or right on cue), Techniques (named punch on cue), Pads (a coach calls combinations and throws shots to slip, at three difficulty levels).
- **Learns your punches.** Record a five-minute session and the tracker trains a small model on how you punch.
- **Training check-in (optional).** Seven quick questions about how you feel today; it suggests a standard, easier or light session, a rest day, or to speak to a pharmacist or GP, then runs the session for you.

## How it works

```
webcam --> tracker (Python) ------------ WebSocket ----------> game (Godot)
           MediaPipe body + hand points   ws://127.0.0.1:8765    draws you, runs the mode,
           finds each fast hand movement  pose, hit, event       scores each punch
           names it with a trained model
```

The tracker sends a `pose` every frame, a `hit` the moment a punch is likely (so the game reacts instantly), and an `event` once the punch is named (used for scoring). When the game connects, the tracker first sends an `info` message listing the punches its model can name. The two programs only share this message format, so either can run without the other.

## Setup

You need Python 3.10 to 3.12 and Godot 4 (4.4 or newer, standard build).

```
cd tracker
pip install -r requirements.txt
```

MediaPipe is pinned to 1.2.3 and OpenCV to 5.1.0.95 in `requirements.txt`, the versions the punches were recorded with. A different MediaPipe places the body points slightly differently and can run at a different speed, so the trained punch model works best with the version it was recorded on. The body and hand models are already in `tracker/models/`, and a trained punch model is in `tracker/training/`.

## Run

1. Start the tracker:
   ```
   cd tracker
   python tracker.py
   ```
   A camera window opens. Add `--stance southpaw` if you lead with your right hand.
2. Open `godot/project.godot` in Godot and press F5. The game opens full screen.
3. Stand back until your head and hips are in the picture. The top right of the game shows the tracker's frame rate when it is connected.
4. Throw punches. Free bag shows the name of each one.

No camera? Run `python fake_sender.py --auto` instead of the tracker (add `--extra` for the new punches), or use the keyboard punches below.

## Keys

The game opens on a menu of four cards: Hands, Techniques, Pads and Free bag. The game opens on a "Get in position" screen. It ticks off when the tracker is connected and your head, hips and hands are in the picture, gives you a few seconds to move your hands, then opens the menu. Enter skips it, and P in the menu brings it back. A card shows your best score once you have one (Pads keeps one for each level, Free bag has none). After you press Enter there is a 5 second count before the round starts; Space skips it.

| Key in the menu | Does |
| --- | --- |
| Left, Right | Choose a card |
| Up, Down or 1 2 3 | Pad level: easy, medium, hard (Pads card only) |
| Enter or Space | Start the round |
| C, F, Esc | Training check-in, full screen, quit |

In the game:

| Key | Does |
| --- | --- |
| Space | Start a round |
| Tab | Next mode |
| M | Back to the menu (not while a timed round is running) |
| 1 2 3 | Pad difficulty: easy, medium, hard |
| C | Training check-in |
| F | Full screen |
| Esc | Quit (on a check-in page: close it; during a check-in session: stop it) |
| Q W A S Z X | Keyboard punches: jab, cross, lead hook, rear hook, lead uppercut, rear uppercut |
| D G E R | Lead shovel hook, rear shovel hook, rear overhand, rear hammer fist. Only when the model knows those punches. |
| Left, Right | Slip, for testing without a camera |

## Train it on your punches

```
cd tracker
python record.py          # about 5 minutes: throw each punch when asked, then retrains
python record.py --extra  # about 8 minutes: the same, then the three new punches
python train.py           # retrain from every recording you have
python cross_session.py   # score on a session the model has not seen
python benchmark.py --fair   # score within each session
```

`--extra` adds 15 each of lead shovel hook, rear shovel hook, rear overhand and rear hammer fist, and two more not-punching prompts. Once a recording has them, the model learns them and the game starts asking for them. Every recording is kept in `tracker/training/recordings/` and all of them train one model. Close the tracker before recording, since both use the camera.

## Training check-in

1. Press **C** when no round is running. The first time, read the page and press **Enter** to turn it on.
2. Choose **Start check-in** and answer seven questions with the number keys.
3. Read the suggestion and press **Enter** to start it, or **Esc** to play freely.
4. The session runs itself: rounds and rests on timers, a bell at each round. **Space** skips a rest, **Esc** stops.

| You get | When |
| --- | --- |
| Standard: pads, 6 × 60 s | Nothing to be careful about |
| Easier: pads, 4 × 60 s, one level down | One thing to be careful about (for example, not eaten) |
| Light: bag, 3 × 30 s | Two or three, or a little dizzy |
| Rest today | Very sick, very dizzy, wiped out, or four or more |
| Please do not train today | Any warning sign: speak to your pharmacist or GP, call NHS 111, or 999 in an emergency |

A worse answer never gives a harder session; this is tested on all 576 possible answer sets. Answers stay on your computer and can be deleted from the check-in page. It is a game feature, not medical advice, and it never asks about or advises on doses or timing. Full details: [docs/checkin.md](docs/checkin.md).

## Tests

From the repository root:

```
./run_tests.sh
```

This runs the tracker tests and the Godot tests. If Godot is not on your PATH, set it first, for example `GODOT=/Applications/Godot.app/Contents/MacOS/Godot ./run_tests.sh`. The tracker tests alone: `python tracker/tests/run_all.py`.

## Results so far

On three recordings of the author (90 punches each), with the model tested on a session it had never seen:

| Session | Punches named correctly |
| --- | --- |
| 6 December, 19:18 | 74 of 90 |
| 6 December, 19:51 | 73 of 90 |
| 7 December, 22:50 | 80 of 90 (jabs and crosses 29 of 30) |

The game reacts on the early hit, typically at the moment the wrist is fastest; the name follows about 100 ms later. More in [docs/results.md](docs/results.md).

## Repository layout

```
tracker/                 Python: camera, punch detection, training
  tracker.py             run this: tracks you and sends punches to the game
  detector.py            finds each punch and decides when it lands
  learner.py             the punch model (softmax regression in numpy)
  record.py, train.py    record a session, retrain the model
  benchmark.py, cross_session.py   score the model on recordings
  fake_sender.py         stand-in tracker for working without a camera
  paths.py               where models, training files and logs are (source or packaged app)
  tracker.spec           PyInstaller recipe for the packaged tracker
  models/                MediaPipe body and hand models
  training/              your recordings and the trained model
  tests/                 tracker tests
godot/                   the game (Godot 4)
  main.gd                modes, keys, rounds, scoring
  menu.gd                the menu of four cards the game opens on
  punches.gd             the list of punches: names, keys, which are new
  pad_drill.gd, trainer.gd   pad mode and the coach
  skeleton.gd, bag.gd, hud.gd, sfx.gd   drawing and sound
  planner_rules.gd, pages.gd, session.gd, store.gd   training check-in
  tracker_launcher.gd    starts the packaged tracker (exported app only)
  export_presets.cfg     Godot export settings for Windows, macOS and Linux
  tests/                 punch list, pad combination and check-in tests
docs/                    detailed documentation
run_tests.sh             runs every test
```

## Build an app

The game and the tracker can be packaged so a tester opens one thing and needs no Python or Godot. The tracker is built with PyInstaller (`tracker/tracker.spec`), the game is exported from Godot (`godot/export_presets.cfg`), and the tracker folder is put beside the game, which starts and stops it by itself.

This route has been proven on Linux only. The Mac and Windows builds have not been made or tested yet. The Mac build is for Apple Silicon only. The steps are in [docs/build.md](docs/build.md).

## Documentation

- [docs/how-it-works.md](docs/how-it-works.md): the tracker, punch detection, the model, recordings, the message format, the game, and every setting.
- [docs/checkin.md](docs/checkin.md): the training check-in in full.
- [docs/results.md](docs/results.md): current numbers, tests, a manual test checklist, and limits.
- [docs/build.md](docs/build.md): how to make a double-click app for Mac and Windows.
- [docs/checkin_traceability.md](docs/checkin_traceability.md): the source behind each check-in rule, and a wording audit.
- [docs/checkin_evaluation.md](docs/checkin_evaluation.md): the check-in run on six made-up players over 28 days.

## Status and limits

- Tested on one person only. Another player should record their own sessions.
- Punches only; kicks, knees and elbows are not done yet.
- The shovel hook, overhand and hammer fist have no real recordings yet, so there are no accuracy figures for them.
- Some early hits turn out not to be punches, which can play a pad sound for nothing in pad mode.
- Not yet connected to the MultiPlay SDK, not yet tested seated, one-handed or on Windows.
- The check-in has not been reviewed by a clinician; its session lengths are design choices.
