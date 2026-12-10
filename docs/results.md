# Results, testing and limits

All punch figures come from three timed recordings of one person (the author), made with `record.py` on a laptop camera at 30 frames a second, facing it square on. Each recording asks for 15 of each of the six punches (90 in all) and 45 seconds of not punching.

| Recording | When |
| --- | --- |
| `recording_20261206_191849` | 6 December 2026, 19:18 |
| `recording_20261206_195106` | 6 December 2026, 19:51, camera at a different height |
| `recording_20261207_225000` | 7 December 2026, 22:50, the next evening |

## Current numbers

Scored on 10 December 2026 with the code and settings in this repository.

**Tested on a session the model has never seen** (`python cross_session.py`: train on the other two recordings, test on this one). This is the number that matters for "I recorded before, does it work today?"

| Tested on | Named right (of 90) | Wrong name | Missed | Extra | False punches in 45 s of not punching |
| --- | --- | --- | --- | --- | --- |
| 6 Dec, 19:18 | 74 | 3 | 8 | 8 | 1 |
| 6 Dec, 19:51 | 73 | 9 | 6 | 4 | 0 |
| 7 Dec, 22:50 | 80 | 8 | 0 | 12 | 5 |

**Within a session** (`python benchmark.py --fair`: train on odd repetitions, test on even, then swap):

| Recording | Registered | Named right |
| --- | --- | --- |
| 6 Dec, 19:18 | 93% | 84% |
| 6 Dec, 19:51 | 94% | 88% |
| 7 Dec, 22:50 | 99% | 91% |

**Per punch, on the 7 December session, model trained only on 6 December** (right out of 15):

| Jab | Cross | Lead hook | Rear hook | Lead uppercut | Rear uppercut |
| --- | --- | --- | --- | --- | --- |
| 14 | 15 | 12 | 9 | 15 | 15 |

Five of the six rear hooks it got wrong were called a cross. That is now the weakest punch.

**Speed.** The early hit typically arrives at the moment the wrist is fastest (+0 to +33 ms), nine in ten within about 130 ms. The name arrives about 100 ms after that moment.

**What the third session shows.** It is the first test on a different evening. A model trained only on the first two sessions named 80 of its 90 punches, and 29 of its 30 jabs and crosses. Adding the third session to training did not change the scores on the first two (75 to 74 and 74 to 73, inside the noise), so it is not yet shown that more recordings make the model better.

## How it got here

| Version | Named right, 6 Dec 19:18 session | Note |
| --- | --- | --- |
| Written rules only | 31% | Depth from one webcam could not tell jabs from uppercuts |
| First trained model | 62% | Jabs 2 of 15, crosses 4 of 15 |
| Model with features chosen from the real recording | 82% | Flat-picture features: reach, forearm, elbow rise, shoulder turn |
| Current model (7 December changes) | 84% | See below |

The 7 December changes, tested on a session the model had not seen:

| Measure | Before | After |
| --- | --- | --- |
| Named right, 6 Dec 19:18 / 19:51 | 45 / 59 | 75 / 74 |
| Jabs right (of 15) | 0 / 3 | 12 / 10 |
| Extra punches, within a session | 25 / 27 | 9 / 4 |

Three things caused the gain. Training now labels the straight as the movement that takes the wrist furthest from its shoulder in the picture (the old rule, the biggest 3D elbow opening, picked different movements in different sessions). Fist size and picture depth were taken out of the model (the first session has neither, so a model trained with them rejected it). A punch is refused if the other hand landed less than 0.08 s before (most extra punches were the other hand being thrown about by the shoulders). Details are in [how-it-works.md](how-it-works.md).

## Automatic tests

All pass as of 10 December 2026. Run them all with `./run_tests.sh` from the repository root.

| Test | Checks | What it shows |
| --- | --- | --- |
| `tracker/tests/test_detector.py` | 29 | Made-up movements: each punch is found and named; dropping a hand, scratching your head, raising an arm, a slow reach and moving the whole body are not punches; combinations count each punch; works at 20, 30 and 60 frames a second |
| `tracker/tests/test_training.py` | 4 | A simulated person goes through training; the model learns their punches |
| `tracker/tests/test_benchmark.py` | 9 | Recording, replay, scoring and the fair split work |
| `godot/tests/test_planner.gd` | 26 | All 576 check-in answer sets give one plan; a worse answer never gives a harder session; wording |
| `godot/tests/test_store.gd` | 13 | Saving, loading, damaged files, deleting, history lines |
| `godot/tests/test_wording.gd` | 6 | No banned word, medicine name, exclamation mark or long dash on any check-in page |
| `godot/tests/eval_players.gd` | 168 days | Six made-up players over 28 days: every day gives the expected outcome, every rule and tip is used |

These use made-up data. They show the code does what it is meant to, not that it works for real people.

The game was also run headless against `tracker/fake_sender.py` (full rounds of Hands, Techniques and Pads, no script errors), every check-in outcome was run to the end with `--checkin`, and every page was checked as a screenshot at 1280 by 720.

## Manual testing checklist

Write down the counts, the camera position, and whether the rules or a trained model were in use.

1. **Each punch.** 20 each of the six punches in Free bag. Count named right, named wrong, missed.
2. **Not punches.** Drop the hands, scratch your head, wave, reach to the side. Ten each. Count any punches.
3. **Moving.** Bounce and step in stance for 30 s without punching. Count punches.
4. **Distance.** Repeat 1 for jab and cross at about 1.5 m and 3 m.
5. **Seated.** Repeat 1 and 2 on a chair.
6. **Combinations.** Jab cross, jab cross hook, double jab. Check every punch registers.
7. **Slips.** In Pads on easy, count slips made out of slips asked for.
8. **Check-in.** Reach each of the five outcomes, play one session to the end, stop one with Esc, open "My history" and check each line matches.

## Not tested yet

- Anyone other than the author, seated or disabled players, more than one player.
- Windows or Intel PCs (only macOS and Linux).
- A recording of real combinations. `record.py` asks for single punches only.
- Slips with a real head in front of a camera (only the arrow keys).
- The training check-in with anyone who uses these medicines, or a review by a clinician.

## Limits

- **One person.** Another player needs their own recordings.
- **Noise.** On 90 punches, differences under about 4 cannot be told apart. Settings were chosen while looking at the same recordings, so the numbers flatter it.
- **Phantom hits.** About 4 in 10 early hits are followed by no accepted punch. In Pads, one from the called hand plays the pad sound and moves the combination on.
- **Rear hook and cross** are the most confused pair on the newest session.
- **A straight thrown exactly at the lens** barely moves in the picture and can be missed.
- **Face the camera.** Standing fully side on hides one arm.
- **Punches only.** No kicks, knees or elbows yet.
- **Depth** is the weakest measurement from one webcam. The trained model leans on flat-picture measurements instead; the written rules still depend on depth.
