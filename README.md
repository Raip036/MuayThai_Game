# Muay Thai Simulator prototype

A webcam watches the player, a Python program finds the body in each frame and decides when a punch has been thrown and which punch it was (jab, cross, hook or uppercut), and a Godot 4 game reacts to it. The game shows the player as a figure on the left and a heavy bag or a pad-holding coach on the right. It has four modes: Free bag, Hands, Techniques and Pads. Only punches are recognised so far. Kicks, knees and elbows are not implemented. There is also an optional training check-in, opened with C and off until the player turns it on, which is described in its own section.

## The pipeline

```
 webcam
   |  frames (640 x 480, up to 60 a second)
   v
 tracker/tracker.py
   |  1. MediaPipe Pose Landmarker: 33 body points per frame
   |  2. One Euro filter: steadies the points that are drawn
   |  3. detector.py: finds each fast hand movement (a "stroke")
   |  4. written rules or trained model: names it, or rejects it
   v
 WebSocket  ws://127.0.0.1:8765   (JSON text messages)
   |  "pose" message every frame, "event" message for every punch
   v
 godot/  (the game)
      pose_receiver.gd -> skeleton.gd   draws the player
                       -> main.gd       modes, prompts, score
                       -> bag.gd or pad_drill.gd + trainer.gd
```

| Stage | What it does |
| --- | --- |
| Webcam | Read on its own thread so the tracker always works on the newest frame. |
| Tracker | Runs the body model, smooths the points for drawing, detects strokes, names punches, writes a log of every fast movement. |
| WebSocket | The tracker is the server and the game is the client. The two can be started in either order. The game retries every second until it connects. |
| Game | Draws the figure, runs the mode that is selected, and judges each punch event against what was asked for. |

The tracker and the game are separate programs that share only the message format, so either side can be replaced. `fake_sender.py` replaces the tracker for working on the game without a camera.

## Quick start

### Install (once)

1. Install Godot 4.3 or newer, standard build. The project was developed and run on 4.4.1.
2. Install Python 3.10 to 3.12.
3. In a terminal, inside the `tracker` folder:
   ```
   pip install -r requirements.txt
   python test_detector.py
   python test_training.py
   python test_benchmark.py
   ```
   The tests should end with "All 29 tests passed", "All 4 tests passed" and "All 9 tests passed". The requirements are `mediapipe`, `opencv-python` and `websockets`.

The body model files (`pose_landmarker_*.task`) and the hand model (`hand_landmarker.task`) sit next to `tracker.py`. The hand model is included. If it is missing, `python download_model.py hands` fetches it, and without it the tracker still runs but cannot measure fist size. The `full` and `lite` models are included. The `heavy` model is not, and is downloaded with `python download_model.py heavy`. If `full` or `lite` is missing, `python download_model.py` fetches them. If the model that was asked for is not there, the tracker uses one that is and says so.

### Run

1. In the `tracker` folder run `python tracker.py`. A camera window opens. Add `--stance southpaw` for a right-hand lead.
2. Open Godot, choose Import, select `godot/project.godot`, and press F5. The game opens full screen.
3. Stand back until head and hips are in the camera picture. The tracker status at the top right of the game shows when frames are arriving.
4. The game starts in Free bag. Throw punches and read the name it gives each one.
5. Optional: press C for the training check-in. It is off until it is turned on there. See "Training check-in" below.

Before judging how well it names punches, run `python record.py` once (about five minutes, with the tracker closed). It records a labelled session, trains the model on it and prints a score. Until then the tracker uses the written rules, which are not fitted to any one person or camera position.

After updating the tracker code, run `python train.py` once. The model file name changed to `punch_model_v5.json`, and a model saved by an earlier version (`punch_model_v4.json`) is ignored. Until the model is rebuilt the tracker says so when it starts and uses the written rules. `train.py` rebuilds the model from the recordings in `tracker/training/recordings/`, which are all kept and used again. Nothing has to be recorded again.

### Keys in the game

| Key | Action |
| --- | --- |
| Space | Start a round. In Free bag, reset the punch count and the score. |
| Tab | Next mode |
| 1 2 3 | Pad difficulty: easy, medium, hard (in Pads, when no round is running) |
| Q W | Jab, cross |
| A S | Lead hook, rear hook |
| Z X | Lead uppercut, rear uppercut |
| Left, Right | Slip left or right (hold the key), for testing without a camera |
| F | Full screen on or off |
| C | Open the training check-in (when no round is running) |
| Esc | Quit. While a check-in page is open it closes or cancels the page, and while a check-in session is running it stops the session. |

The check-in pages have their own keys, listed under "Training check-in".

### Without a camera

The punch keys and arrow keys above work with no tracker running. A key punch is sent with a fixed intensity of 0.6 and assumes an orthodox stance.

To see a moving figure as well, run `python fake_sender.py` in place of the tracker. It sends a standing figure 30 times a second and takes typed commands: `j`, `c`, `lh`, `rh`, `lu`, `ru` for the six punches, `a` to switch automatic punches on or off, `q` to quit. `python fake_sender.py --auto` throws random punches from the start.

### Tracker options

| Command | Use |
| --- | --- |
| `python tracker.py --stance southpaw` | Right hand in front. Decides which hand's straight is the jab. |
| `python tracker.py --model lite` | Faster, less accurate body model. `full` is the default. `heavy` is the most accurate and the slowest. |
| `python tracker.py --threshold 5.5` | Wrist speed needed for a punch (default 4.5, or the trained model's own value). |
| `python tracker.py --rules` | Ignore a trained model and use the written rules. |
| `python tracker.py --rules --angle 30` | Written rules only: the camera is 30 degrees to the player's left (negative for right). |
| `python tracker.py --camera 1` | Use a different camera. |
| `python tracker.py --list-cameras` | Try cameras 0 to 5 and print the picture size and measured frame rate of each, then stop. |
| `python tracker.py --no-hands` | Do not run the hand model. Faster. Fist size is then not recorded. The model does not use it at present. |
| `python tracker.py --fps 30` | Ask the camera for 30 frames a second (default 60). |
| `python tracker.py --video clip.mp4` | Run on a recorded video in place of the webcam. |
| `python tracker.py --no-window` | Do not show the camera window. |

In the camera window, `+` and `-` change the threshold by 0.25, `s` swaps stance and `q` quits. The two bars show each wrist's speed and the white line across them is the threshold. Small dots on a hand show that the hand model has found it. The top line shows the frame rate, the body model, whether the rules or a trained model are in use, the stance, the threshold and whether the game is connected.

## How it works

### Tracking

`tracker.py` uses the MediaPipe Pose Landmarker in video mode for one person. For every frame it returns 33 body points in two forms. The image landmarks are positions in the camera picture (x and y from 0 to 1) with a visibility score for each point. The world landmarks are an estimate of the same points in 3D, in metres. The image landmarks are what the game draws. The world landmarks are what the punch detector measures, together with a few measurements from the image landmarks (explained under "Naming a punch").

The camera is read by the `Camera` class on its own thread. It keeps only the newest frame and asks the camera driver for a buffer of one frame. Without this, frames queue up whenever the body model takes longer than one frame time, and the figure on screen falls further and further behind the player. With it, a slow computer drops frames and stays current.

Raw landmarks shake slightly even when the player stands still. Averaging over several frames removes the shake but makes the figure lag behind fast movement, and in this game the fast movement is the point. The One Euro filter in `filters.py` (Casiez, Roussel and Vogel, 2012) is a low-pass filter whose cut-off rises with the speed of the point: it smooths hard when a point is nearly still, where shake is visible, and hardly at all when it moves fast, where lag is visible. The settings are a minimum cut-off of 1.5, a speed coefficient of 8.0 and a derivative cut-off of 1.0. The filter is applied only to the x and y that are sent for drawing. The punch detector takes the unfiltered landmarks and does its own lighter smoothing, so the two can be tuned separately.

Before sending, x is flipped so that the game shows the player as a mirror would. Each point is sent as `[x, y, visibility]`. If no body is found in a frame, the filter and the detector are reset so that a person stepping back into view does not produce a jump that looks like a punch.

### Detecting a punch

`detector.py` handles each hand separately. On every frame it takes the wrist position from the world landmarks, subtracts the midpoint of the shoulders and divides by the shoulder width. Measuring from the shoulders means that stepping, bouncing or jumping with the whole body moves the origin with the hand and does not count. Measuring in shoulder widths means the numbers do not depend on how far the player stands from the camera or how big they are. The position is expressed on three axes that suit punching: inward (towards the body's centre line), up, and forward (towards the camera).

The position is smoothed a little (each frame moves 0.6 of the way to the new reading) and so is the velocity, so that one bad frame cannot start or end a punch. From then on the hand is in one of three states.

In the idle state the detector waits for the wrist speed to pass half the threshold. The threshold is 4.5 shoulder widths per second, so a stroke starts at 2.25. The start point of the stroke is taken from a short history, up to 0.1 seconds back, so it is where the hand was before it began to speed up. While the hand is idle and nearly still (under 1.0 shoulder widths per second) its position is averaged into a "rest" position, which is the player's guard for that hand.

In the active state the detector records the peak speed and the furthest point reached from the start. The stroke is judged as soon as one of three things happens: the speed has been under 0.7 of its peak for two frames in a row (after having reached at least 0.7 of the threshold), the hand has come back 0.15 shoulder widths from its furthest point, or 0.6 seconds have passed. A fist slows sharply when the arm reaches full length, so the first condition fires at about the moment of impact. Waiting for a second frame costs one frame of delay. It is there because on a real recording a single shaky frame often cut one punch into two or three pieces, each too short to count. This is why the hit registers when the punch lands and not after the hand is back at the guard.

After a stroke is judged the hand is in a recovery state until it slows below the start speed, turns back, or 0.5 seconds pass. The next stroke then starts from the furthest point of the last one, which is where the hand turned round. This matters for combinations and for the return of a punch: the return is measured as a full movement back from the target, so it is recognised as backward and rejected, and a second punch thrown from an extended position keeps its full length.

Waiting until the hand slows costs a few frames, so the detector also makes a quicker guess called an early hit. While a stroke is still in progress, a hit is reported as soon as the peak speed has reached the threshold, the wrist has gone 0.3 shoulder widths from its start (`hit_travel`), and the movement so far is not mainly downward, backward or outward. A hand that started away from its guard and is closing on it is treated as coming home and gets no early hit. That also holds back the early hit for an uppercut thrown from low, which is then reported only when it is named. In the simulated punches and in the one real recording the early hit arrives about 100 milliseconds before the name. The game reacts to the hit (sound, bag or mitt moving) and uses the name for scoring. An early hit is a guess and can be wrong: some are followed by a stroke that is then rejected.

A judged stroke is thrown away without a trace if its peak speed was under 0.7 of the threshold. If the peak was under the threshold it is logged as rejected with the reason `slow`. Otherwise it goes to the naming step. An accepted punch from the same hand within 0.18 seconds of the last one is rejected as `cooldown`.

One more check runs after the naming step, in `_blocked`. A punch from one hand is refused, with the reason `other hand`, if the other hand had a punch accepted less than 0.08 seconds before (`other_hand_gap`). When one hand punches, the shoulders turn and the other hand is thrown about at the same moment, and the model sometimes calls that a punch. In the two recordings most of the extra punches came from the hand that was not asked to punch, and about half of those came within 0.10 seconds of the real punch. In Pads a punch from the wrong hand fails the combination, so they matter. The window is short on purpose. The second punch of a fast one-two lands 0.2 to 0.3 seconds after the first, and the two are not always judged with the same delay, so the gap between the two reports can be about 0.07 seconds shorter than that. At 0.15 the check refused some real crosses in the combination trials described under "Known limits". At 0.08 it refused none.

Two more checks of this kind are in the code and switched off. `dragged` refuses a hand whose wrist hardly moved in the picture for a while after the other hand landed (`drag_window`, `drag_move`). `same trip` refuses a second punch from a hand that has not come a quarter of the way back since its last one (`trip_window`, `trip_return`). Each removed 1 extra punch in 180 on the recordings. In the combination trials each also refused real punches: `dragged` refused crosses thrown towards the lens straight after a jab, and `same trip` refused lead hooks that followed a jab. They are off until a recording of real combinations shows they are safe. The early hit is not held back by any of these checks.

A hand is only tracked while its wrist, elbow and shoulder all have a visibility of at least 0.3 and the wrist is inside the picture (with a 5% margin), because a point the model cannot see is a guess. If a hand is hidden for more than 0.12 seconds its state is cleared and it starts again from wherever it reappears, so a hand that vanishes and comes back somewhere else does not register as a fast movement.

All of these numbers are in the `RULES` dictionary at the top of `detector.py`.

### Naming a punch

There are two ways to name a stroke. The written rules work with no setup. The trained model replaces them once the player has recorded examples. `tracker.py` uses the model if `tracker/training/punch_model_v5.json` exists and `--rules` was not given.

In both cases the output is one of straight, hook, uppercut, an unnamed punch, or a rejection. A straight becomes a jab if it came from the lead hand and a cross if it came from the rear hand. The lead hand is the left for orthodox and the right for southpaw, set by `--stance`. Hooks and uppercuts are sent with a `lead` flag, so the game can tell a lead hook from a rear hook.

#### The written rules

`classify` in `detector.py` looks at the movement from the start of the stroke to its furthest point, split into inward, up and forward parts, at the elbow angle at the start and at the furthest point (180 degrees is a straight arm), and at where the wrist finished. The checks run in this order and the first that matches wins.

| Order | Result | Condition |
| --- | --- | --- |
| 1 | Rejected, `short` | Travel under 0.45 shoulder widths |
| 2 | Rejected, `downward`, `retract` or `outward` | The biggest of the three directions of travel was down, backward, or away from the centre line (`going_away`) |
| 3 | Uppercut | At least 55% of the travel was up, the elbow finished under 135 degrees, and the wrist finished at least 0.7 shoulder widths in front of the shoulders |
| 4 | Rejected, `return` | The wrist finished within 0.35 shoulder widths of that hand's rest position (the hand came back to the guard) |
| 5 | Straight | The elbow finished at 140 degrees or more, having opened by at least 25 degrees, with at least 25% of the travel forward. Or at least 60% of the travel was forward and the elbow finished at 120 degrees or more. |
| 6 | Hook | At least 45% of the travel was inward, the elbow finished under 140 degrees, and the wrist reached about the centre line (`hook_cross`, -0.1) |
| 7 | Rejected, `raise` | At least 70% of the travel was up (an arm lifted, not a punch) |
| 8 | Unnamed punch | At least 35% forward, or at least 35% inward and reaching the centre line |
| 9 | Rejected, `unclear` | Anything else |

The uppercut check comes before the guard check on purpose. An uppercut finishes just in front of the guard, and what separates it from "hands back up" is how far forward it reaches.

With the rules, intensity is the peak wrist speed divided by 2.5 times the threshold, capped at 1. Confidence is 1.0 for a named punch and 0.5 for an unnamed one.

#### The trained model

The rules lean on depth, and depth is the least reliable thing one webcam gives. In the first real session recorded for this project, the jabs and the uppercuts both came out of the 3D estimate as roughly 90% upward movement with the elbow near 87 degrees, so no rule on those numbers could separate them. The model was given extra measurements that do not use depth at all, and it learns the player's own punches from the player's own camera position.

Each finished stroke is described by 28 numbers, built in `features` in `learner.py`.

| Count | Source | Features |
| --- | --- | --- |
| 15 | 3D estimate | Inward, up and forward movement and total travel (4). The same three directions as fractions of the travel (3). Elbow angle at the start, at the end, and the change (3). Where the wrist finished on the three axes (3). Peak speed and duration (2). |
| 6 | Flat picture | How the wrist moved across the picture, inward and up (2). The forearm at the end of the stroke as an arrow from elbow to wrist, inward and up parts (2). The length of that arrow (1). How much the arrow shortened during the stroke (1). |
| 1 | Looming | How much the hand grew in the picture, from the body model's three rough hand points (1). |
| 6 | Chosen from a real recording | How far the wrist was from its own shoulder in the picture at the start, and how much that changed (2). How much the elbow rose in the picture (1). How much the upper arm shortened in the picture (1). How far the punching shoulder turned towards the camera (1). How fast the elbow straightened (1). |

The flat-picture features are measured in the camera image, in units of the shoulder width as it appears in the image. The forearm arrow carries most of the information. At the end of a straight the forearm points at the camera, so in the picture it looks short. At the end of an uppercut it points up. At the end of a hook it points across. These three cases are easy to tell apart in 2D even when the depth estimate is wrong. Because turning side on makes the shoulders look narrow, the image shoulder width used for scaling is the widest seen recently and decays slowly.

The looming feature exists because the player faces the camera, so a straight punch is almost all depth, and depth is what one webcam measures worst. Something coming at the lens looks bigger, and size in the picture needs no depth estimate. The body model gives three rough points on each hand, and the spread of those three is the feature.

Four more looming measurements are taken and saved for every stroke but are not given to the model for now: the body model's second, picture-based depth estimate for the wrist (its change and where it ended), whether the hand model saw the fist, and how much the fist grew. For the fist a second MediaPipe model, the Hand Landmarker, is run on every frame (`hands.py`). It gives 21 points on each hand. Each hand it finds is matched to the nearer of the body's two wrists. The size of the fist is the spread of five palm points (the wrist and the four knuckles at the base of the fingers), in picture shoulder widths. The fingertips are left out so that opening the hand does not change it.

They were taken out of the model because of what happened across two sessions. The first recording was made before these measurements existed, so it has 0 in every one of them. The second has real values. A model trained on the second session then learned to lean on them, and in the first session, where they are all 0, it rejected real punches: with these four in, it named 54 of the first session's 90 punches. With them out it names 75. On the session that has them, leaving them out changed the fair score from 76 to 77 of 90, which is no change. So a session without them broke a model trained with them, and they bought nothing where they were present. They are still measured and written to every recording and example, so they can be tried again when there are several recordings that all have them.

The last six were added after the first timed recording of a real person. In that recording the 3D forward movement did not separate straight punches from other movements at all, while these did: a straight starts from the guard with the wrist close to its shoulder, the elbow lifts and the upper arm foreshortens as the arm goes out towards the lens, the punching shoulder turns forward, and the elbow straightens fast.

The classifier is softmax regression (multinomial logistic regression), written in plain numpy in `learner.py`. It has one weight per feature per class plus a bias, and gives a probability for each of four classes: straight, hook, uppercut and none. Features are standardised (mean 0, standard deviation 1) using the training data. Training is 3000 steps of gradient descent with a learning rate of 0.5 and a small L2 penalty (0.02). Each class is weighted equally however many examples it has, which matters because "none" examples outnumber the others. This method was chosen because it trains in under a second, works with a few dozen examples per class, and its weights can be read.

`PunchModel.predict` turns the probabilities into a decision with two cut-offs. If "none" is the most likely class, or its probability is 0.3 or more, the stroke is rejected as not a punch. Otherwise, if the most likely class has a probability under 0.55, the stroke is sent as an unnamed punch. Otherwise it is sent as that class, with the probability as the confidence. The first cut-off is deliberately cautious: a missed punch is less annoying than a punch scored for scratching your head.

Training also sets two personal speeds from the player's punch examples. The threshold is 0.6 times the 10th percentile of their peak speeds, kept between 3.0 and 6.0, so it sits just under the player's slowest real punches. The full-power speed is the 90th percentile. With a model, intensity is peak speed divided by that full-power speed, capped at 1.

With a model in use, the direction rules in the table above are not applied. The model's "none" class does that job. The stroke detection in the previous section is the same for both.

### Training mode

`python collect.py` runs a recording session and then trains the model. It takes about five minutes. Close the tracker first, because both use the camera. Add `--stance southpaw` if needed.

The camera window asks for one punch type at a time, 15 of each by default, in this order: jab, cross, lead hook, rear hook, lead uppercut, rear uppercut. Each step starts with a 4 second countdown. The player throws one, returns to guard, waits for "Got it", and throws the next. The last step is 45 seconds of not punching, with prompts that change through the step: drop your hands and bring them back up, bounce and move around, scratch your head, reach out to the side and wave, move the guard around and feint.

During recording the detector runs with a low threshold of 3.0 and no naming, so every fast movement is captured and the labels decide what it was. Only the hand that was asked for is looked at, so a stray movement of the other hand cannot be saved under the wrong label. One repetition usually produces three strokes: a small wind-up, the punch, and the return. When the hand has been quiet for 0.6 seconds the repetition is closed. The punch is then picked out by what that punch is by definition (`pick_punch` in `training.py`): for a straight, the stroke that takes the wrist furthest away from its own shoulder in the flat picture (the hand leaving the guard, by at least 0.15 picture shoulder widths), for a hook, the one that goes furthest across the body, and for an uppercut, the one that goes furthest up. The straight used to be the stroke in which the 3D elbow angle opened most. The elbow angle comes from the 3D estimate, which is at its worst for an arm pointing at the camera, and it picked different movements in different sessions: the hand going out in one, a small second movement after the hand was already out in the other. The two sessions then disagreed about what a straight looks like, and a model trained on one could not name the straights of the other: 1 and 7 of the 30 straights in each session, against 24 and 20 now. The distance from wrist to shoulder is measured in the picture and picked the hand going out in both. It has one blind spot: a fist thrown exactly along the line from the shoulder to the lens stays over the shoulder in the picture, shows little growth in reach, and the repetition is missed. An even earlier version picked the fastest stroke that went "towards the target", which failed on real data, because a jab aimed at a camera below shoulder height is seen as the hand going down. Every other stroke in the repetition, including the wind-up and the return, is saved with the label "none". This gives the model examples of the movements that always surround a punch and must not be counted as one. If no stroke fits the window shows "Missed that one, throw it again" and nothing is saved.

In the not-punching step every fast movement of either hand is saved as "none". This step should not be skipped. Without enough "none" examples the model has no way to learn what is not a punch, and `train` refuses to run with fewer than 5 of them.

After recording, the examples are added to `tracker/training/examples_v5.csv` and the model is trained on everything in that file. Accuracy is measured by 5-fold cross-validation: the examples are dealt into five groups with each class spread evenly, and each group in turn is predicted by a model trained on the other four. The printed figure is therefore accuracy on examples the model had not seen. Below it is a table with one row for what was thrown and one column for what the model said, which shows exactly which pairs are confused. The final model is then trained on all examples and saved to `tracker/training/punch_model_v5.json`.

The `_v5` in both file names marks the current list of features and the current rule for picking the punch. Training mode examples and models saved by an earlier version cannot be mixed in, so files without `_v5` are ignored. The tracker and `train.py` say so when they find one. Recordings made by `record.py` do not have this problem. They hold the raw body points, so their examples are worked out again from scratch every time the model is trained. After an update, `python train.py` is all that is needed. A recording made before the hand model was added has no hand points or picture-based depth. It is used like any other, because the model does not look at those measurements.

| Key in the training window | Use |
| --- | --- |
| `u` | Undo the last repetition, if the wrong punch was thrown |
| `n` | Skip to the next step |
| `q` | Finish early. What was recorded is still saved and trained on. |

| Command | Use |
| --- | --- |
| `python collect.py --reps 25` | More examples of each punch |
| `python collect.py --free 60` | Longer not-punching step, in seconds |
| `python collect.py --only "lead uppercut,rear uppercut,none"` | Record only some steps |
| `python train.py` | Retrain from the saved examples and print the report again |
| `python train.py --reset` | Delete the training mode examples and the model. Recordings are kept. |

Every session adds to the same file. Recording more helps when the table shows one punch type being confused with another or with "none": 20 more of that type with `--only`, thrown at different speeds, gives the model more of the variation it has to cover. `train.py` warns when a class has fewer than 10 examples. The flat-picture features depend on where the camera is, so a model that has seen one camera position knows only that picture. The answer is more sessions, not fewer: keep every recording, and add sessions from the positions the camera will really be in, so the model learns what stays the same between them. `python cross_session.py` shows whether that is working. Recording more does not help if two punches are thrown so alike that their measurements overlap.

### Recordings and the benchmark

Testing by punching live and watching the screen cannot be compared from one day to the next. A recording is a fixed set of the player's own punches that any version of the detector can be run over again and scored.

`python record.py` runs a session on the clock. For each punch type it shows the name, then for each repetition a short "guard up" phase (0.9 seconds) and a GO window (1.6 seconds), in which the player throws that punch once. A punch thrown slightly early, during the "guard up" phase, still counts for that repetition. It ends with 45 seconds of not punching, cut into 5 second windows. Every frame's 33 body points are saved, both the flat picture (with its picture-based depth) and the 3D estimate, along with the hand model's 21 points for each hand and the time, and the list of windows is saved with them. The window is the label: "one jab with the left hand between these two times". It does not come from any detector, which is what makes the recording a fair test for all of them. Recordings are saved as `.npz` files in `tracker/training/recordings/`. Keys in the window: `r` redoes the current punch type, `q` finishes early.

`python benchmark.py` replays each recording through the detector frame by frame, exactly as the tracker would have seen it, and prints a table with one row for each punch type: how many were asked for, how many got an early hit, how many were named, how many names were right and wrong, how many were missed, and how many extra punches were reported that were not thrown. Under the table it gives the false punches in the not-punching part, and the delay of the early hit and of the name. Delay is measured from the moment the punching wrist was moving fastest, taken straight from the recorded points. In a punch that moment comes shortly before the arm is fully out.

| Command | Use |
| --- | --- |
| `python benchmark.py` | Score with what the tracker would use: the trained model if there is one, otherwise the rules |
| `python benchmark.py --rules` | Score the written rules |
| `python benchmark.py --fair` | Score a trained model on punches it has not seen |
| `python benchmark.py --threshold 5` | Try a different speed threshold |
| `python cross_session.py` | For every recording: train on all the other recordings and test on this one |
| `python cross_session.py --pairs` | Train on one recording only and test on one other, for every pair |

A model scored on the same punches it learned from looks better than it is. `--fair` avoids that: it trains on the odd-numbered repetitions of a recording and tests on the even ones, then the other way round, and adds the two results. `record.py` prints this fair score at the end of each session. `benchmark.py` says so when the model in use has learned from the recording it is scoring.

The fair score still flatters the model in one way. Both halves come from the same session: same camera position, same distance, same light, same clothes. `python cross_session.py` removes that. It needs at least two recordings. For each one it trains on all the others and tests on that one, so the model is scored on a session it has never seen, and prints the same table. This is the number that answers "I recorded yesterday, will it work today?". The fair score cannot answer that. With the two sessions recorded so far the earlier version scored 71 and 70 of 90 on the fair test and 45 and 59 across sessions, and nothing in the fair score gave that away.

`train.py` learns from recordings as well as from training mode. For each punch window it replays the recording, picks the punch out of the asked hand's movements with the same `pick_punch` rule training mode uses, and saves everything else in the window as "none": that hand's wind-up and return, and anything the other hand did. One recording session therefore both trains the model and tests it, and `record.py` can be used in place of `collect.py`.

### The message format

Every message is one JSON object sent as WebSocket text. There are three types. A pose message is sent for each camera frame in which a body was found (shown here with 30 of the 33 points left out):

```json
{"type":"pose","player_id":0,"aspect":1.3333,
 "points":[[0.5,0.2,1.0],[0.485,0.185,1.0],[0.48,0.185,1.0]]}
```

| Field | Meaning |
| --- | --- |
| `type` | `"pose"` |
| `player_id` | Always 0 at present |
| `aspect` | Width divided by height of the camera picture, so the game can draw the figure in proportion |
| `points` | 33 items of `[x, y, visibility]` in MediaPipe's landmark order. x and y run from 0 to 1 in the mirrored picture. |

A hit message is sent for each early hit, while the punch is still on its way:

```json
{"type":"hit","player_id":0,"id":17,"hand":"left","lead":true,
 "intensity":0.58,"timestamp_ms":1796087598460}
```

It has no technique, because the punch has not been named yet. `id` is the number of the stroke.

An event message is sent once for each accepted punch, when it has been named:

```json
{"type":"event","player_id":0,"id":17,"early":true,"action_name":"punching_jabbing",
 "technique":"jab","hand":"left","lead":true,
 "confidence":0.91,"intensity":0.623,"timestamp_ms":1796087598526}
```

| Field | Meaning |
| --- | --- |
| `player_id` | Always 0 at present |
| `id` | The stroke's number. It matches the `id` of the hit message for the same punch, if there was one. |
| `early` | `true` if a hit message was already sent for this punch, so the game does not play it twice |
| `action_name` | Always `"punching_jabbing"`, whatever the punch type |
| `technique` | `jab`, `cross`, `hook`, `uppercut`, or `punch` when the type was unclear |
| `hand` | `left` or `right`, the player's own |
| `lead` | `true` if thrown with the front hand |
| `confidence` | 0 to 1. The model's probability, or 1.0 (0.5 for an unnamed punch) with the written rules. |
| `intensity` | 0 to 1, from peak wrist speed |
| `timestamp_ms` | Clock time in milliseconds when the punch was judged |

The fields `player_id`, `action_name`, `confidence`, `intensity` and `timestamp_ms` follow the MultiPlay SDK design that the wider student group is building. `technique`, `hand`, `lead`, `id`, `early` and the whole hit message are extra for this game. Because the game only depends on this format, it can later connect to the group's server by changing `URL` in `godot/pose_receiver.gd`. The game currently reads `technique`, `hand`, `lead`, `intensity`, `id` and `early` from an event and ignores the rest. A server that sends only event messages still works: without a hit, the game reacts when the event arrives.

### The game

#### The screen

There are two things on screen. The player's figure fills the left half. The right half holds the heavy bag in Free bag, Hands and Techniques, and the coach in Pads. A thin vertical line separates the two halves. One line of plain text runs along the top: the four mode names with the current one underlined, and on the right the time left, the score and the tracker status. In Free bag, which has no timer, the number of punches thrown takes the place of the time. The tracker status reads "Tracker 30 fps" with the rate at which poses are arriving, or "No tracker, keys work". A line of key hints is shown at the bottom when no round is running, which in Free bag is always. In Pads it also shows the difficulty. There are no side panels. A check-in page is written as plain text in the right half, in place of the bag or the coach, and the key hints at the bottom are replaced by the page's own.

Hands and Techniques show the thing to throw as plain text above the bag, in the colour of the hand to use, with a line under it that shortens as the time to answer runs out. Under that, a short message appears for 0.8 seconds after a mistake: "Wrong hand" in Hands, "That was a jab" (with the name of the punch that was thrown) in Techniques, "Too slow" when the time runs out, and "Not clear, throw it again" when the tracker could not name the punch. Free bag shows the name of the last punch above the bag for one second. In Pads the coach's speech bubble carries the call and his comments, and the mitt he holds up shows what to throw. When a round ends the bag or the coach is hidden and the summary is written in their place as plain text: the score, then accuracy and average reaction time, or in Pads the combinations done and failed, clean strikes and slips made.

#### The figure

`pose_receiver.gd` is loaded as a global node. It owns the WebSocket, parses each message and emits a `pose`, `hit` or `strike` signal. `skeleton.gd` listens to all three.

Pose frames arrive at the camera's rate, which is usually lower than the screen's. Drawing each frame as it arrives would make the figure move in steps. Instead the newest frame is stored as a target and on every screen frame each drawn point moves towards its target by an exponential step (rate 34 per second), which closes most of the gap within a few screen frames. Points with a visibility under 0.35, or outside the picture, are not drawn.

The figure is also framed automatically. A box is fitted around the head, shoulders, hips, knees and ankles, widened by 1.5 shoulder widths at each side for reach, and the view moves and zooms towards that box slowly (rate 2.5 per second). The arms are left out of the box on purpose so that the view does not jump with every punch. The result is that the player fills the left half wherever they stand. Limb thickness, head size and glove size are all based on the drawn shoulder width. The gloves are drawn in two colours, one for each hand, and the same two colours are used wherever the game refers to a hand. A ring opens for 0.3 seconds around the glove that threw a punch. When no pose has arrived for a second, the left half shows "Waiting for the tracker" or "No body found" in place of the figure.

#### The bag

`bag.gd` moves the bag with four damped springs, integrated in fixed steps of about 4 milliseconds so that the motion is stable at any frame rate.

| Spring | What it models | Pushed mainly by |
| --- | --- | --- |
| Angle | The chain swinging as a pendulum | Hooks |
| Tilt | The bag itself, which lags behind the chain and then catches up | Hooks, uppercuts |
| Hop | The bag jumping upward. It cannot stretch the chain, so it bounces when it falls back. | Uppercuts |
| Squash | The bag being pushed away from the player | Jabs and crosses |

Each punch type adds a different mix of impulses to the four springs, scaled by intensity, so a jab makes a small dent, a cross a bigger one, a hook swings the bag sideways and an uppercut lifts it. The side of the push follows the hand, mirrored like the figure. Each punch also leaves one ring on the bag, in the colour of the hand, that grows for 0.3 seconds.

#### Modes and scoring

| Mode | What happens | Round |
| --- | --- | --- |
| Free bag | No prompts. Every punch is named and counted. Use this first, to check the tracker is naming punches correctly. | No timer. Space resets. |
| Hands | Asks for Left or Right. Only the hand is judged. 2.0 seconds to answer. | 30 seconds |
| Techniques | Asks for one of the six punches, never the same twice in a row. Technique and lead or rear hand must both match. 2.5 seconds to answer. | 30 seconds |
| Pads | The coach calls combinations and throws shots to slip. | 60 seconds |

In the first three modes a punch scores 1, 2 or 3 points by intensity (2 from 0.4, 3 from 0.75). In Free bag every punch scores. In Hands and Techniques only a correct punch scores, and it brings up the next prompt. An unnamed punch in Hands is judged like any other, because only the hand matters there. A wrong punch or a prompt that times out is counted against accuracy, which is correct answers divided by correct, wrong and missed together. Reaction time is measured from the prompt appearing to the correct punch. In Techniques an unnamed punch is neither right nor wrong, because the fault is the tracker's and not the player's. At the end of a round the result is also printed to Godot's output as a line starting `ROUND RESULT`.

#### Pad mode

`pad_drill.gd` holds the rules, `trainer.gd` draws the coach, and the round timer and score stay in `main.gd`.

The coach calls a combination in his speech bubble, for example "Jab, cross, lead hook!", waits a moment for it to be read, and then holds up one mitt at a time. As in real pad work the punches go across. He faces the player, so his left hand is on the right of the screen. Lead-hand punches (jab, lead hook, lead uppercut) go to his left mitt, on the right of the screen. Rear-hand punches go to the mitt on the left. The way the mitt is held shows the punch: square on and pushed forward for a straight, turned side on near the centre line for a hook, low and face down for an uppercut. A ring around the mitt is in the colour of the hand to use, matching the glove colours on the figure.

A strike lands on the early hit. If the hit comes from the hand that was called, the pad sound plays, the mitt is knocked back and the next step starts at once, without waiting for the punch to be named. The strike counts as clean for the moment and scores 2 points. When the name arrives a few frames later it is checked against the call: the right name with an intensity of 0.75 or more adds a third point, and a different name turns the strike into a sloppy one worth 1. If no name ever arrives, because the stroke was rejected when judged, the strike stays as it was. A punch that had no early hit lands when it is named, on the same rules. The wrong hand fails the combination, but only when the named punch confirms it, because an early hit is a guess. Running out of time also fails it. This keeps the drill playable when the tracker misnames a punch, and the coach says so at the end of the combination. Finishing a combination adds a bonus equal to its number of steps. A failed combination is called again, up to three tries in all. After the third failed try the coach adds "Next one." and calls a different combination, so a combination the tracker keeps missing cannot use up the whole round. Punches thrown while the coach is calling or swinging are ignored.

A slip step works differently. The coach shouts "SLIP LEFT!" or "SLIP RIGHT!" and swings the mitt from the opposite side at the player's head. On the player's figure a red ring closes in on where the head was, and a green circle with an arrow marks the side to move to. The head position is the midpoint of the ears when both are visible, which is steadier than the nose, and the nose otherwise. Its normal place is a slow running average (the baseline). The baseline is frozen from the moment the shot starts until it arrives. If it kept following the head, a player who moved early would drag the baseline along and the slip would measure as nothing. The sideways distance between head and baseline is measured in the picture and divided by the shoulder width. During the last 40% of the shot's flight the furthest distance reached to the called side is kept, so a slip that is slightly early or late still counts. When the shot arrives, the slip succeeds if that distance is at least 0.28 shoulder widths (`SLIP_NEEDED`). A successful slip scores 2 points. If either wrist is lower than half a shoulder width below the shoulders when the slip is judged, the coach says to keep the hands up. A failed slip plays the sound of a hit, shows a thin red frame around the screen for 0.3 seconds and fails the combination, with a different comment if the head moved the wrong way by the same distance. For half a second after the shot the ring on the head is green for a slip that worked and red for one that did not.

The combinations are written so that the counter after a slip is the punch the slip loads: usually the cross after a slip right and the lead hook after a slip left. There are 18 combinations in `COMBOS`, in order of difficulty, from a single jab to a seven-step combination with two slips. Each difficulty level uses a range of that list. A round starts at the easy end of the range and unlocks one harder combination for every two completed. Each new call is picked at random from the hardest few unlocked and is never the same as the one before.

| Level | Time per strike | Slip shot flight | Time to read the call | Rest between combinations | Combinations used |
| --- | --- | --- | --- | --- | --- |
| Easy (key 1) | 3.0 s | 1.4 s | 0.9 s | 1.6 s | 1st to 8th |
| Medium (key 2) | 2.2 s | 1.0 s | 0.7 s | 1.2 s | 3rd to 14th |
| Hard (key 3) | 1.5 s | 0.7 s | 0.45 s | 0.8 s | 7th to 18th |

Medium is the default. These values are in `LEVELS` in `pad_drill.gd`.

Sounds are synthesised in code by `sfx.gd` when the game starts, so the project has no sound files. There are seven: a pad hit, a bag hit, a whoosh for the incoming shot, a hit on the player, a bell for the start and end of a pad round, and two short tones for a clean combination and a failed one. The hits are a burst of filtered noise over a falling low tone. The coach does not speak aloud. His calls are text.

Holding the left or right arrow key stands in for moving the head, so pad mode can be tested from the keyboard.

### Training check-in

The training check-in is an optional page for players who use a weight-loss or diabetes injection (the GLP-1 medicines, such as semaglutide or tirzepatide). Before training, the player answers seven questions about how they feel today, and a small table of rules suggests a session of rounds and rests, a rest day, or a message to speak to a pharmacist or GP. A suggested session then runs by itself on timers, so the player can stand back from the computer.

It is off until the player turns it on. Nothing about it appears in the game except "C check-in" in the key hints, and a player who never presses C is never asked anything. `planner_rules.gd` holds the questions, the rules and the wording of the first page and of every suggestion and tip. `pages.gd` shows the pages, `session.gd` runs the session and writes the log, and `store.gd` reads and writes the two files.

#### How to use it

1. Start the game as usual. No tracker is needed to look at the pages.
2. Press C when no round is running. In Hands, Techniques and Pads that means before a round or after one. In Free bag it works at any time.
3. The first time, a page explains what the check-in is. Press Enter to turn it on, or Esc to close the page and leave it off.
4. The check-in page opens with four choices: "Start check-in", "My history", "Delete my history" and "Turn check-in off". "Start check-in" is already underlined. Press Enter.
5. Answer the seven questions. Press the number next to an answer, or move with Up and Down and press Enter. Nothing is underlined at first, so Enter alone cannot answer for you. Backspace goes back one question. Esc cancels, and the answers given so far are thrown away.
6. Read the suggestion. It is one of: today's session, a session a bit easier, a session kept light, "Rest today", or "Please do not train today" with who to speak to. Up to two tips are shown under it.
7. If a session is suggested, press Enter to start it, or Esc to close the page and play freely. A rest day and the "Please do not train today" page cannot be started. Enter does nothing on them and Esc closes them.
8. A session starts with a "Get ready" page that counts down 5 seconds. Then each round is played, with a rest page between rounds that counts down and shows the score of the round just played. The top line shows "Session", the round number and the mode in place of the mode names. The bell rings at the start and end of every round.
9. During a rest, Space skips the rest of it. At any point Esc stops the session. A round that is stopped is still counted, as not completed.
10. The last page shows the total score and how many rounds were completed. Enter or Esc closes it, and the game goes back to the mode and pad difficulty it had before the session.

"My history" lists the last 8 check-ins, newest first, one line each: the date and time, the kind of session suggested, and how many rounds were played and the score, or "played freely instead" when a suggested session was not started. Esc or Backspace goes back.

Pressing C again later opens the check-in page directly. From there the check-in can be turned off again, which brings back the first page the next time C is pressed. Turning it off does not delete the history.

#### Keys on each page

While a check-in page is open or a session is running, Tab and 1 2 3 do nothing, Space only skips a rest, and Esc closes the page or stops the session. Esc does not quit the game there. F still switches full screen. The punch keys and the tracker only work during the rounds of a session.

| Page | Keys |
| --- | --- |
| First page (turn on) | Enter turns the check-in on. Esc closes. |
| Check-in page | Up and Down move. Enter chooses. Esc closes. After choosing "Delete my history": Enter deletes, Esc keeps. |
| My history | Esc or Backspace goes back to the check-in page. |
| Question | 1 to 4 answer (as many numbers as there are answers). Up and Down move, Enter answers with the underlined one. Backspace goes back. Esc cancels. |
| Suggestion with a session | Enter starts the session. Esc closes and returns to ordinary play. |
| Rest day, or "Please do not train today" | Esc closes. |
| Get ready | Esc stops the session. |
| Round | Punch keys and arrow keys as usual. Esc stops the session. |
| Rest | Space skips the rest. Esc stops the session. |
| Last page | Enter or Esc closes. |

#### The questions

| No. | Question | Answers, best first |
| --- | --- | --- |
| 1 | Do you have any of these today? Severe tummy pain that will not go away. Being sick so much you cannot keep drinks down. Fainting, or dizziness that does not ease. A sudden change in your eyesight. Feeling shaky, sweaty and confused. | None of these. Yes, one or more. |
| 2 | How is your energy? | Good. OK. Low. Wiped out. |
| 3 | Do you feel sick? | No. A bit. Yes, or I have been sick today. |
| 4 | Do you feel dizzy or light-headed? | No. A little. Yes. |
| 5 | Have you eaten in the last 4 hours? | Yes. No. |
| 6 | Have you had plenty to drink today? | Yes. Not much. |
| 7 | Did you start your injection, or go up a dose, in the last 2 weeks? | No. Yes. |

Six of the answers are "caution flags", the mild problems: low energy, feeling a bit sick, a little dizzy, not eaten, not had much to drink, and "yes" to question 7. The serious answers (a warning sign, being sick, dizzy, wiped out) are not flags. They are dealt with by rules R1 and R2 before the flags are counted.

#### The rules

The first rule that matches wins. This table is the `RULES` constant in `planner_rules.gd`. The "usual level" is the pad difficulty that was set when the check-in was answered (medium unless changed with 1 2 3).

| Rule | When | Outcome | Basis |
| --- | --- | --- | --- |
| R1 | Any warning sign | No session. The page says to speak to a pharmacist or GP, or call NHS 111, and to call 999 in an emergency. | Evidence-based |
| R2 | Has been sick or feels very sick, or is dizzy, or is wiped out | Rest: no session today | Cautious default |
| R3 | Four or more caution flags | Rest: no session today | Cautious default |
| R4 | Two or three caution flags, or a little dizzy | Light: 3 rounds of 30 seconds on the heavy bag, 60 seconds rest | Design choice |
| R5 | Exactly one caution flag | Easier: 4 rounds of 60 seconds on the pads, one level easier, 45 seconds rest | Cautious default |
| R6 | No caution flags | Standard: 6 rounds of 60 seconds on the pads at the usual level, 30 seconds rest | Design choice |

A little dizzy gives the light session even when it is the only flag, because pad work asks for slips. In R5 a player who is already on easy stays on easy, and the page says "at the easiest level". The heavy bag rounds of the light session are Free bag with a timer: no prompts, every punch counts.

At most two tips are shown, taken in this order. This table is the `PROMPT_RULES` constant with the sentences from the `PROMPT_` constants.

| Tip | When | What the player reads | Basis |
| --- | --- | --- | --- |
| P1 | Not had much to drink, or feels sick, or started or went up in the last 2 weeks. Never with a warning sign. | "Have a drink first and keep one nearby." On a rest day: "Sip water through the day." | Evidence-based |
| P2 | Not eaten in the last 4 hours, and there is a session | "Eat something small before you start." | Cautious default |
| P3 | Standard or easier session | "Aim for strength exercises on two days this week." | Evidence-based (general) |
| P4 | Any session with rounds | "Have some protein with your next meal." | Evidence-based (consensus) |

The tips are shown on the suggestion page. The first is repeated on the "Get ready" page and the second on the rest pages. The protein tip is shown on the last page if no earlier page of the session showed it. With a warning sign no tip is shown at all, so that nothing on the page reads as advice about the warning sign.

Of the 576 possible sets of answers, 288 give R1, 192 give R2, 28 give R3, 57 give R4, 9 give R5 and 2 give R6. `test_planner.gd` prints this table.

#### What the rules are based on

The check-in asks how the player feels and never asks when they inject. The header of `planner_rules.gd` gives the reason: no published evidence was found for a day-by-day pattern after an injection, so a calendar would have been invented. Each rule is marked with one of three labels. "Evidence-based" means a published source says it, and the sources named in that header are the MHRA guidance on GLP-1 medicines, the Wegovy and Mounjaro product information, the NHS pages on dehydration and low blood sugar, the UK Chief Medical Officers' physical activity guidelines and the 2025 joint advisory on nutrition with GLP-1 therapy. They cover the warning signs in question 1, the drink, strength and protein tips, and the fact that side effects are more likely when starting or going up, which is why question 7 exists. "Cautious default" means no source gives a number, so the rule errs towards doing less. "Design choice" means it was picked to fit the game, with no health claim behind it. The round counts, round lengths and rest lengths have no published basis. Only the direction is supported: feel worse, do less. The check-in has not been tested with people who use these medicines and has not been reviewed by a clinician.

`docs/checkin_traceability.md` goes through every warning sign, rule, caution flag and tip with the source it rests on, each source opened and checked on 8 December 2026, and audits every sentence on screen against the wording rules. Four of the five warning signs are supported directly; fainting is only partly supported. It raises two wording points for the supervisor that have not been changed in the code: the first page names two medicines, and the warning-sign page puts the pharmacist and GP before NHS 111, while the MHRA asks for urgent help for severe stomach pain and sudden changes in eyesight.

#### What is stored and where

Two plain text files are written, and only on this computer. `store.gd` has no network code.

| File | Contents | Written when |
| --- | --- | --- |
| `settings.json` | Whether the check-in is turned on, and the date it was last turned on | The check-in is turned on or off |
| `sessions.jsonl` | One line of JSON for each snapshot of a check-in: the seven answers, the suggestion, each round played and how it ended | The player leaves the suggestion page, after every round, and when the session ends |

Nothing is written while the questions are being answered, so a cancelled check-in leaves no trace. A session is written again after each round with the same `id`, and a reader keeps the last line for each `id` (`load_sessions` in `store.gd` does this). A session that is cut short therefore still has a true record. Each record says how it ended in `ended_by`: `finished`, `stopped` (Esc during the session), `declined` (Esc on a suggested session), `rest`, `see_professional`, or `quit` (the window was closed part way through).

The files are in Godot's user data folder, `user://`. The project does not set a custom folder, so for this project (named "Muay Thai Prototype" in `project.godot`) it is:

| System | Folder |
| --- | --- |
| macOS | `~/Library/Application Support/Godot/app_userdata/Muay Thai Prototype/` |
| Windows | `%APPDATA%\Godot\app_userdata\Muay Thai Prototype\` |
| Linux | `~/.local/share/godot/app_userdata/Muay Thai Prototype/` |

The check-in page also shows the folder in full. Godot keeps its own `logs` and `shader_cache` folders in the same place.

One line of `sessions.jsonl`, from a light session that was played to the end with no punches thrown:

```json
{"accepted":true,"answers":{"dizzy":"none","dose_up":"no","drunk":"yes","eaten":"yes","energy":"low","nausea":"bit","warning":"none"},"ended":"2026-12-07T17:15:47","ended_by":"finished","id":"2026-12-07T17:15:20-266","plan":{"kind":"light","prompts":["Have a drink first and keep one nearby.","Have some protein with your next meal."],"rest_seconds":60,"rounds":[{"level":0,"mode":"free","seconds":30},{"level":0,"mode":"free","seconds":30},{"level":0,"mode":"free","seconds":30}],"rule":"R4"},"rounds":[{"completed":true,"level":0,"mode":"free","score":0,"seconds_done":30,"seconds_planned":30},{"completed":true,"level":0,"mode":"free","score":0,"seconds_done":30,"seconds_planned":30},{"completed":true,"level":0,"mode":"free","score":0,"seconds_done":30,"seconds_planned":30}],"rounds_completed":3,"score":0,"started":"2026-12-07T17:15:20","v":1}
```

To delete the history, press C, move down to "Delete my history", press Enter, and press Enter again when asked. That removes `sessions.jsonl`. `settings.json` stays, because it only says whether the check-in is on. Both files can also be deleted by hand from the folder above, with the game closed.

#### What it is not

It is not a medical product and it gives no medical advice. It knows nothing about the player beyond the seven answers of the day. It never asks about and never advises on dose amounts, when a medicine is taken, or changing a medicine. The one question that mentions a dose is a yes or no question whose "yes" can only make the session easier. It does not try to say what is wrong with the player. With a warning sign it does one thing: it says who to speak to. The rules for wording are written at the top of `planner_rules.gd`, with the reason for them: as that header puts it, UK medical device guidance counts software with a medical purpose as a medical device, and a disclaimer does not undo that.

#### Tests

The rules and the storage have their own tests, which run without a window, a tracker or a camera. From the project root, where `godot` stands for the Godot 4 program:

```
godot --headless --path godot --script res://tests/test_planner.gd
godot --headless --path godot --script res://tests/test_store.gd
godot --headless --path godot --script res://tests/test_wording.gd
```

They should end with "All 26 tests passed", "All 13 tests passed" and "All 6 tests passed". The exit code is the number of failures. If Godot has never opened the project and the scripts are not found, run `godot --headless --path godot --import` once first.

`test_planner.gd` checks `planner_rules.gd`. The table is small enough to check every one of the 576 combinations of answers and not a sample. It proves that there are exactly 576, that every one gives a complete plan, that a warning sign gives R1 whatever the other answers are, that every rule is reached, and that the rounds, levels and rests of each kind of plan are the ones in the table above. The most important check is that a worse answer never gives a harder session: for every combination, every question and every worse answer to that question, the new plan is no harder than the old one. It also checks that there are never more than two tips, that the `RULES` and `PROMPT_RULES` tables describe every rule the code applies, and the wording: no sentence in `planner_rules.gd` that the player can read contains a banned word (`BANNED_WORDS`, with question 7 and one line of the first page as the only named exceptions), an exclamation mark, an em dash or an en dash. `test_wording.gd` does the same for the text written in `pages.gd` and `session.gd`: the key hints, page headings and history lines. It reads those files and checks every piece of text in quotes that holds a space for the banned words, medicine names, exclamation marks, long dashes and sentence case.

`test_store.gd` checks `store.gd`: defaults when there is no file, saving and loading, numbers coming back from JSON as whole numbers where they should, a damaged settings file or a damaged line being survived, the last snapshot of each session being the one kept, appending not wiping earlier lines, deleting, and a saved session read back as a line of the history page. It works in a temporary folder inside `user://` and removes it at the end, so it does not touch real settings or history.

#### Evaluation with made-up players

```
godot --headless --path godot --script res://tests/eval_players.gd -- --out=../docs/checkin_evaluation.md
```

This runs six invented players through 28 days of check-ins each: a stable user, a new starter, two dose increases, a run of bad days, poor eating and drinking, and two warning-sign days. Each player's usual day, any stretches (such as days 1 to 14 after starting) and single unusual days are written in the script with the outcome expected for them, worked out from the player's story. The script compares the rules with those expectations day by day, counts how often each rule and tip is used, and writes the result to `docs/checkin_evaluation.md`. It exits with the number of problems: a day that does not match, or a rule or tip used on fewer than two days.

On 8 December 2026 the rules matched on all 168 days and every rule and tip was used at least twice. That shows the rules do what the design intends for these stories. It does not show the design is right for real people, because the expected outcomes come from the same design. None of the players is a real person; real check-ins would be health data and need ethics approval.

#### Test arguments

These go after `--` on the Godot command line, like `--mode=` and `--autostart`. They are for demonstrations, screenshots and automatic runs.

| Argument | Use |
| --- | --- |
| `--data-dir=<folder>` | Read and write `settings.json` and `sessions.jsonl` in this folder and not in `user://`. Use it for any demonstration, so real history is not touched. |
| `--checkin=<answers>` | Skip the pages and run a check-in with these answers. A session is started at once. A rest day or a warning sign is logged and nothing starts. |
| `--page=<name>` | Open one page for a screenshot: `optin`, `home`, `history`, `question1` to `question7`, or `plan:<answers>`. The page is a preview and cannot save, delete or start anything. |
| `--fast` | Run the game clock 8 times faster. |
| `--quit-when-done` | Quit when the session reaches its last page, or at once if there is no session to run. |
| `--mode=hands`, `--mode=techniques`, `--mode=pads` | Start in that mode. |
| `--autostart` | Start a round at once (not in Free bag). |

`<answers>` is the seven answers in question order, separated by commas, using these words: `none` or `yes`, then `good`, `ok`, `low` or `wiped`, then `none`, `bit` or `bad`, then `none`, `little` or `yes`, then `yes` or `no`, then `yes` or `little`, then `no` or `yes`. For example, a standard session played at 8 times speed with a throwaway data folder:

```
godot --path godot -- --data-dir=/tmp/checkin_demo --checkin=none,good,none,none,yes,yes,no --fast --quit-when-done
```

When a check-in ends, a line starting `SESSION RESULT` is printed to Godot's output, for example `SESSION RESULT: kind=standard rule=R6 rounds=6/6 score=0 ended_by=finished`. Every round of a session also prints its usual `ROUND RESULT` line.

## File map

| File | Purpose |
| --- | --- |
| `tracker/tracker.py` | Main program. Camera thread, body model, smoothing, detection, sending, camera window, session log. |
| `tracker/detector.py` | Stroke detection for each hand, the written naming rules (`classify`) and all their numbers (`RULES`). |
| `tracker/learner.py` | The trained model: the 28 features, softmax regression, cross-validation, and `PunchModel` with its cut-offs. |
| `tracker/training.py` | Logic of training mode: the plan of steps, labelling one repetition, saving examples, training and the printed report. |
| `tracker/collect.py` | Runs training mode with the camera and a prompt window. |
| `tracker/train.py` | Retrains from training mode examples and from recordings. `--reset` deletes the examples and the model. |
| `tracker/record.py` | Records a labelled session of raw body points with the camera, then retrains and prints a fair score. |
| `tracker/benchmark.py` | Replays recordings through the detector and prints the score table and delays. |
| `tracker/cross_session.py` | Trains on some recordings and scores on another one, to show how well the model carries to a session it has not seen. |
| `tracker/recordings.py` | Logic behind both: the timed session, saving and loading, replay, scoring, the fair split, examples from a recording. |
| `tracker/filters.py` | One Euro filter. |
| `tracker/events.py` | WebSocket server and the three message formats. |
| `tracker/fake_sender.py` | Stand-in for the tracker: a fake figure and typed or random punches. |
| `tracker/download_model.py` | Downloads missing body and hand model files. |
| `tracker/hands.py` | Runs the hand model, matches each hand to a wrist, and measures fist size. |
| `tracker/test_detector.py` | 29 checks of detection and the written rules, using made-up movements. |
| `tracker/test_training.py` | 4 checks of training mode, using a simulated person. |
| `tracker/test_benchmark.py` | 9 checks of the recorder, replay, scoring, the fair split and the early hit, using a simulated person. |
| `tracker/requirements.txt` | Python packages needed. |
| `tracker/pose_landmarker_*.task` | MediaPipe body models. `full` and `lite` are included. `heavy` is downloaded when wanted. |
| `tracker/hand_landmarker.task` | MediaPipe hand model, included. |
| `tracker/logs/` | Created when the tracker runs. One CSV for each session with every fast movement, whether it had an early hit, and the frame rate and body model time when it happened. |
| `tracker/training/recordings/` | Created by `record.py`. One `.npz` file for each recorded session. |
| `tracker/training/` | Created by training mode. `examples_v5.csv` and `punch_model_v5.json`. |
| `godot/project.godot` | Godot project settings: 1280 by 720 canvas scaled to the window, full screen, `PoseReceiver` as a global. |
| `godot/main.tscn` | The one scene. It attaches the scripts below to nodes. |
| `godot/main.gd` | Modes, keys, round timer, prompts and scoring for the three bag modes. Sends keys to the check-in while it is open and plays the rounds of a session. |
| `godot/pose_receiver.gd` | WebSocket client. Turns messages into `pose` and `strike` signals. Holds `URL`. |
| `godot/skeleton.gd` | Draws the player's figure. Smoothing, framing, head position and the slip warning. |
| `godot/bag.gd` | The heavy bag and its four springs. |
| `godot/pad_drill.gd` | Pad mode rules: combinations, levels, judging strikes and slips, the coach's lines. |
| `godot/trainer.gd` | Draws and animates the coach, his mitts and his speech bubble. |
| `godot/hud.gd` | The text on screen: top line, prompts, key hints, round summary, and the check-in pages. |
| `godot/sfx.gd` | Makes and plays the sounds. |
| `godot/planner_rules.gd` | Training check-in: the seven questions, the rules R1 to R6, the tips and the wording of the first page and the suggestions. Constants and pure functions only. |
| `godot/pages.gd` | Training check-in: which page is open, what it says and what each key does on it. |
| `godot/session.gd` | Training check-in: runs an accepted session (get ready, rounds, rests, last page) and writes the log. |
| `godot/store.gd` | Training check-in: reads and writes `settings.json` and `sessions.jsonl` in the user data folder. |
| `godot/tests/test_planner.gd` | 26 checks of the rules over all 576 combinations of answers, and of the wording. |
| `godot/tests/test_store.gd` | 13 checks of saving, loading, deleting and the history lines. |
| `godot/tests/test_wording.gd` | 6 checks of the text on the check-in pages and session pages. |
| `godot/tests/eval_players.gd` | Six made-up players over 28 days, with rule and tip coverage. Writes `docs/checkin_evaluation.md`. |
| `docs/checkin_evaluation.md` | The report written by `eval_players.gd`. |
| `docs/checkin_traceability.md` | Each warning sign, rule, flag and tip with its source, and the wording audit. |

## Tuning

| What to change | Where |
| --- | --- |
| How fast, how far and how long a movement must be to count, visibility and gap limits, and every number in the written rules | `RULES` in `tracker/detector.py` |
| How close together two hands may land. A punch is refused if the other hand landed less than this many seconds before. Now 0.08. Do not raise it past 0.1: at 0.15 it refused real crosses in a fast jab cross. 0 switches it off. | `other_hand_gap` in `RULES` |
| The "dragged" check, switched off. For `drag_window` seconds after one hand lands, the other only counts if its wrist moved `drag_move` (0.2) picture shoulder widths. Now 0, which is off. It was tried at 0.5 and refused real crosses. | `drag_window`, `drag_move` in `RULES` |
| The "same trip" check, switched off. For `trip_window` seconds after a hand lands, its next punch must start `trip_return` (0.25) of the way back. Now 0, which is off. To try it use 0.3, not more: at 0.6 it refused lead hooks that followed a jab. | `trip_window`, `trip_return` in `RULES` |
| When the model rejects a movement (0.3) or sends it unnamed (0.55) | `PunchModel.predict` in `tracker/learner.py` |
| How the personal threshold and full-power speed are set from examples | The end of `train` in `tracker/training.py` |
| Recording speed limit, quiet time and countdown in training mode | `MIN_SPEED`, `QUIET`, `COUNTDOWN` in `tracker/training.py` |
| Skeleton smoothing | `OneEuro` defaults in `tracker/filters.py`, `FOLLOW_RATE` in `godot/skeleton.gd` |
| Pad timings and which combinations each level uses | `LEVELS` and `COMBOS` in `godot/pad_drill.gd` |
| How far the head must move for a slip | `SLIP_NEEDED` in `godot/pad_drill.gd` |
| Round lengths and prompt times | `ROUND_SECONDS`, `PADS_ROUND_SECONDS` and `_next_prompt` in `godot/main.gd` |
| How the bag reacts to each punch | `hit` and the spring constants in `godot/bag.gd` |
| Check-in questions, rules, and the rounds and rests of each suggested session | `QUESTIONS`, `_match_rule` and `_session_for` in `godot/planner_rules.gd`. Keep `RULES` in step and run `tests/test_planner.gd`. |
| Length of the "Get ready" countdown before a session | `GET_READY_SECONDS` in `godot/session.gd` |

Every fast movement is saved in `tracker/logs/`, including the rejected ones, with the result, the reason, and the measurements (peak speed, travel, inward, up, forward, elbow angles, threshold). With the written rules in use, the log shows which number to change:

| What the log shows | Change in `RULES` |
| --- | --- |
| Real punches rejected as `slow` | Lower `threshold` |
| Real punches rejected as `short` | Lower `min_travel` |
| Uppercuts rejected as `return` or `raise` | Lower `uppercut_reach` |
| Raising the hands counted as an uppercut | Raise `uppercut_reach` |
| Hooks sent as unnamed punches | Lower `hook_cross` (for example -0.3) |
| Jabs named as hooks or unnamed | Lower `straight_elbow` and `min_extension` |
| Too many false punches | Raise `threshold` |

With a trained model the answer to a misnamed punch is more examples or a better camera position, not `RULES`, because the model does the naming. Only the stroke detection numbers (threshold, cooldown, visibility and so on) still apply.

## Testing checklist

Run these in Free bag and write down the counts. They are the evaluation data the project does not have yet. Record the camera position and whether the rules or a trained model were in use.

1. Each punch type. Throw 20 each of jab, cross, lead hook, rear hook, lead uppercut, rear uppercut. Count named correctly, named wrongly and missed.
2. Things that are not punches. Drop the hands and bring them back up, scratch your head, wave, reach to the side, fix your hair. Ten of each. Count any punches.
3. Moving. Bounce and step around in stance for 30 seconds without punching. Count punches.
4. Distance. Repeat test 1 for jab and cross at about 1.5 m and 3 m.
5. Seated. Repeat tests 1 and 2 sitting on a chair.
6. Combinations. Jab cross, jab cross hook, double jab. Check every punch registers.
7. Rounds. Play three Techniques rounds and note accuracy and reaction time.
8. Slips. In Pads on easy, count slips made out of slips asked for, and note any that were judged wrongly in either direction.
9. Check-in, off by default. With no `settings.json` in the user data folder, play each mode without pressing C and confirm nothing about the check-in appears except the key hint. Press C, then Esc, and confirm no file was written.
10. Check-in, each outcome. Turn it on and go through the questions five times to reach a standard, an easier and a light session, a rest day and the warning sign page. Confirm Enter does nothing on the last two. Play one session to the end and stop another with Esc, then open `sessions.jsonl` and check that each line matches what happened.
11. Check-in, leaving. During a session confirm that Tab, 1 2 3 and C do nothing, that Esc stops the session and does not quit, and that after the last page the game is back in the mode and difficulty it had before and an ordinary round starts with Space. Close the window in the middle of a round and check that the last line of the log says `quit`.
12. Check-in, deleting. Use "Delete my history" and confirm `sessions.jsonl` is gone. Turn the check-in off, press C and confirm the first page is shown again.
13. Check-in, history. After a few check-ins open "My history" and check that each line matches what happened, newest first.

## Known limits and what has been tested

### What has been tested

`test_detector.py` has 29 checks, `test_training.py` has 4 and `test_benchmark.py` has 9. All pass. They use made-up movements between fixed arm positions, not real people. The detector checks cover a still body, the six punches, a southpaw swap, a double jab, a three-punch combination, both hands moving at the same moment, a punch cut into two movements, five made-up combinations each thrown at twelve speeds (jab cross with 0.15 to 0.5 seconds between the two landing, jab cross lead hook, cross lead hook, a double jab with a full return and with a half return), seven kinds of movement that must not count (dropping a hand, moving it to the side, raising an arm, scratching the head, pulling the hand back, a slow reach, the whole body moving), a hand that is hidden and reappears elsewhere, frame rates of 20 and 60 a second, and a made-up hand that grows as the fist comes forward. The made-up camera has perspective, so a straight punch moves in the picture as it does for a real camera. The training check has a simulated person follow a whole session with random variation and shaky tracking, trains on the result, and then tests on new simulated punches. In the current run cross-validation gives 99% on 260 simulated examples, 120 of 120 new punches are named correctly, and 120 movements that are not punches give 0 false punches. The benchmark checks have a simulated person follow a timed recording session, then save, load, replay and score it. On that recording the written rules register and correctly name all 36 punches, 24 of the 36 get an early hit (none of the 12 uppercuts, as explained above), there are no false punches in 20 seconds of other movement, and 3 early hits in that time are followed by a rejected stroke. Simulated data is far cleaner than a real person, so all of this shows that the recording, labelling, training and scoring code works and nothing more.

On a real video of a person jumping without punching, the first version of the detector gave 11 false punches and the current one gives 0. This is the only result on real footage of the written rules, and it contains no punches.

Three real sessions have been recorded, all by the project's owner with a laptop camera, facing it square on.

The first was a training mode session, made before the flat-picture features existed. It scored 78% in cross-validation. The jabs and uppercuts both measured as roughly 90% upward movement with the elbow near 87 degrees, which showed that depth from one webcam could not be relied on.

The second was a timed recording with `record.py` on 6 December 2026 at 19:18: 15 of each of the six punches and 45 seconds of not punching, at 30 frames a second. It was the first data that could be replayed, and three versions of the method were scored on it at the time. The trained model figures are fair scores, tested only on punches the model had not seen.

| Method | Registered | Named correctly | Jabs right | Crosses right | False punches a minute while not punching |
| --- | --- | --- | --- | --- | --- |
| Written rules | 68% | 31% | 0 of 15 | 0 of 15 | 0 |
| Trained model as it was when recorded | 74% | 62% | 2 of 15 | 4 of 15 | 16 |
| Trained model now | 92% | 82% | 10 of 15 | 10 of 15 | 5 |

Hooks and uppercuts were named well from the start. Straight punches were the problem, for four reasons that the replay made visible. A jab aimed at a camera below shoulder height was seen as the hand going down with the elbow straightening, so it was rejected as a dropped hand and its return was saved as the example. Single shaky frames cut punches into pieces. Movements of the other hand were never shown to the model as non-punches. And nothing in the features described a straight in a way that did not depend on depth. The four changes that followed are described above: `pick_punch`, the two-frame end condition, the other hand's movements as "none", and the six features chosen from this recording.

Those numbers came with two warnings. The settings were tuned on the same recording they were scored on, so a second recording was needed to confirm them. And 23 extra punches were still reported inside the punch windows, mostly wind-ups and returns called as punches.

The third session was a second timed recording: the same plan again at 19:51 on the same evening, with the camera at a different height, and with the hand model and the picture depth recorded. It did not confirm the earlier numbers. Tested within each session the model still looked fine. Trained on one session and tested on the other, it named 45 and 59 of 90 punches, and of the 30 straights in each session it named 1 and 7. Three changes followed, described above: the straight is picked by reach in the picture and not by the 3D elbow, the fist and picture depth measurements were taken out of the model, and a punch is refused if the other hand landed less than 0.08 seconds before. Neither model change is enough alone. Across sessions the new way of picking the straight gives 54 and 74 with the old features, the new features give 56 and 59 with the old way of picking, and both together give 75 and 74. The table shows both recordings before and after, scored with `benchmark.py --fair` (within a session) and `cross_session.py` (trained on the other session only). Each cell is out of 90 punches, or out of 15 for jabs and crosses. False punches are counted over 45 seconds of not punching.

| Test | Recording | Version | Named correctly | Wrong name | Missed | Extra | Jabs right | Crosses right | False punches |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| Fair, within the session | 19:18 | Before | 71 | 7 | 9 | 25 | 7 | 11 | 4 |
| Fair, within the session | 19:18 | Now | 81 | 3 | 4 | 9 | 14 | 13 | 2 |
| Fair, within the session | 19:51 | Before | 70 | 5 | 7 | 27 | 7 | 8 | 5 |
| Fair, within the session | 19:51 | Now | 77 | 6 | 7 | 4 | 10 | 13 | 0 |
| Across sessions | 19:18 | Before | 45 | 4 | 19 | 12 | 0 | 1 | 0 |
| Across sessions | 19:18 | Now | 75 | 2 | 9 | 6 | 12 | 12 | 2 |
| Across sessions | 19:51 | Before | 59 | 7 | 8 | 9 | 3 | 4 | 0 |
| Across sessions | 19:51 | Now | 74 | 6 | 8 | 4 | 10 | 10 | 0 |

The delays did not change. The early hit typically comes at the moment the wrist is fastest and nine in ten come within 100 milliseconds of it. The name typically comes 100 milliseconds after that moment and nine in ten within 170. The model changes account for all of the gain in names and for part of the drop in extras (to 16 and 4 on the fair test). The other-hand check accounts for the rest (16 to 9 on the 19:18 recording, no change on the other).

The recordings hold single punches with a pause between them, and the game's main mode is combinations. So the other-hand check, and the two checks that are switched off, were also tried on combinations built two ways. Neither is a recording of a real combination. First, made-up arm movements with the second hand starting while the first is still coming back: these are the five combination checks in `test_detector.py`, and all pass. Second, recorded single punches moved closer together in time, each arm taken from the repetition where that arm punched. With 0.2 seconds or more between the two punches landing, the other-hand check at 0.08 refused no punch in any of these. At 0.15 it refused 5 of 63 recorded crosses placed 0.2 seconds after a jab and 3 of 63 at 0.25. The "dragged" check refused 8 of 63 at 0.2. The "same trip" check at 0.6 seconds refused 10 of 63 lead hooks that followed a jab cross. That is why one is short and two are off. The same trial showed something the checks have nothing to do with: with every check off, about a quarter of these built jab cross pairs still lost one of the two punches. Some of that comes from the way they were built, and how much is not known.

The game was run in Godot 4.4.1 against the fake sender, with full rounds of Hands, Techniques and Pads, and no script errors. The punches in those rounds came from the fake sender and a test script, not from a person.

The training check-in was run in Godot 4.4.1 on Linux. `test_planner.gd` (26 checks), `test_store.gd` (13 checks) and `test_wording.gd` (6 checks) pass, and `eval_players.gd` matches on all 168 made-up days. Each of the five outcomes was run from the answers to the end with `--checkin` at 8 times speed, and the log was read afterwards. A test script pressed the keys to go through every page, start a session, stop one with Esc, send the window's close request during a round, during a rest and on the suggestion page, delete the history, and turn the check-in off and on. The pages were looked at as screenshots at 1280 by 720. No person threw a punch in any of these runs.

### What has not been tested

The current method has been scored on two recordings, and its settings were chosen while looking at both, so a third session is needed to confirm the numbers above. It has not been scored on a session from another day, on a recording of real combinations, or on live play in the game. In the two recordings the early hit fired for 54 and 60 of the 90 punches. An early hit is a guess, and many are wrong: counting every early hit in each recording, 32 of 82 and 33 of 89 were followed by no accepted punch (7 and 15 of them in the 45 seconds of not punching, the rest around the punches). The game reacts to the early hit at once, and in Pads it plays the pad sound and moves to the next punch, so each of these is a hit with no punch behind it. This was measured and has not been worked on.

The written rules have not been measured on real punches at all.

Slip detection has been exercised with the arrow keys. No results have been recorded for slipping with a real head in front of a camera.

The training check-in has not been used by anyone who takes the medicines it is meant for, and it has not been reviewed by a clinician. Its sessions have not been played by a person in front of a camera. The data folders given for macOS and Windows are the ones Godot documents. They were not checked on those systems.

Not tested: other people, seated or disabled players, Windows, and more than one player.

### Limits

- The model has learned one person, from two sessions recorded about half an hour apart on one evening. Another player needs their own recordings. How well it carries to another day is not known.
- On 90 punches a difference of fewer than about 4 is noise. Most of the single figures in the tables above cannot be told apart at that level. The large changes can: straights across sessions, and the extra punches.
- The camera height changed between the two sessions, and straights look different in the picture because of it. That is the likely reason a model trained on one session still misses straights in the other (5 of 15 jabs missed in the 19:51 recording across sessions). It has not been checked by recording at two known heights.
- A straight thrown exactly at the lens shows little growth in reach in the picture. Training may not pick it as the example, and the model may not name it.
- Combinations are not in the recordings. Everything said about them comes from made-up movements and from single recorded punches moved closer together. In the made-up trials with the written rules, a double jab in which the hand comes only half way back is usually counted once. That was the same before these changes.
- What to record next, in this order of use: a session on a different day, a session with the camera slightly higher or lower than before, and a session of combinations (jab cross, jab cross lead hook, double jab). `record.py` asks for single punches only, so it needs a combination step added before the third can be made. Keep every recording. After each new one run `python train.py` and `python cross_session.py`.
- Depth is the least accurate measurement from a single webcam. The written rules depend on it for straights and uppercuts. The flat-picture features were added to reduce that dependence in the trained model, and they have been tried on two sessions of one person only.
- The player has to face roughly towards the camera. Standing fully side on hides one arm, and a hidden arm is not tracked.
- Only punches are recognised. Kicks, knees and elbows are not implemented.
- One player only. The tracker asks the body model for one person and always sends `player_id` 0.
- Intensity comes from wrist speed alone. With the written rules it is relative to the threshold, not to the player.
- The round counts, round lengths and rest lengths of the training check-in are design choices and cautious defaults. They have no published basis.
- The standard and easier check-in sessions are pad rounds, so they share pad mode's limits.
- Pad mode and the keyboard punch keys assume an orthodox stance. A southpaw can use the tracker with `--stance southpaw` in the bag modes, but in Pads the game expects lead-hand punches from the left hand.
