# How it works

The detailed reference for the tracker, the punch detector, training and the game. The [README](../README.md) has the short version; the training check-in has [its own page](checkin.md); test results and limits are in [results.md](results.md).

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
   |  "info" once on connect, "pose" every frame, "hit" and "event" for punches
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

## Tracker options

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


## Tracking

`tracker.py` uses the MediaPipe Pose Landmarker in video mode for one person. For every frame it returns 33 body points in two forms. The image landmarks are positions in the camera picture (x and y from 0 to 1) with a visibility score for each point. The world landmarks are an estimate of the same points in 3D, in metres. The image landmarks are what the game draws. The world landmarks are what the punch detector measures, together with a few measurements from the image landmarks (explained under "Naming a punch").

The camera is read by the `Camera` class on its own thread. It keeps only the newest frame and asks the camera driver for a buffer of one frame. Without this, frames queue up whenever the body model takes longer than one frame time, and the figure on screen falls further and further behind the player. With it, a slow computer drops frames and stays current.

Raw landmarks shake slightly even when the player stands still. Averaging over several frames removes the shake but makes the figure lag behind fast movement, and in this game the fast movement is the point. The One Euro filter in `filters.py` (Casiez, Roussel and Vogel, 2012) is a low-pass filter whose cut-off rises with the speed of the point: it smooths hard when a point is nearly still, where shake is visible, and hardly at all when it moves fast, where lag is visible. The settings are a minimum cut-off of 1.5, a speed coefficient of 8.0 and a derivative cut-off of 1.0. The filter is applied only to the x and y that are sent for drawing. The punch detector takes the unfiltered landmarks and does its own lighter smoothing, so the two can be tuned separately.

Before sending, x is flipped so that the game shows the player as a mirror would. Each point is sent as `[x, y, visibility]`. If no body is found in a frame, the filter and the detector are reset so that a person stepping back into view does not produce a jump that looks like a punch.

## Detecting a punch

`detector.py` handles each hand separately. On every frame it takes the wrist position from the world landmarks, subtracts the midpoint of the shoulders and divides by the shoulder width. Measuring from the shoulders means that stepping, bouncing or jumping with the whole body moves the origin with the hand and does not count. Measuring in shoulder widths means the numbers do not depend on how far the player stands from the camera or how big they are. The position is expressed on three axes that suit punching: inward (towards the body's centre line), up, and forward (towards the camera).

The position is smoothed a little (each frame moves 0.6 of the way to the new reading) and so is the velocity, so that one bad frame cannot start or end a punch. From then on the hand is in one of three states.

In the idle state the detector waits for the wrist speed to pass half the threshold. The threshold is 4.5 shoulder widths per second, so a stroke starts at 2.25. The start point of the stroke is taken from a short history, up to 0.1 seconds back, so it is where the hand was before it began to speed up. While the hand is idle and nearly still (under 1.0 shoulder widths per second) its position is averaged into a "rest" position, which is the player's guard for that hand.

In the active state the detector records the peak speed and the furthest point reached from the start. The stroke is judged as soon as one of three things happens: the speed has been under 0.7 of its peak for two frames in a row (after having reached at least 0.7 of the threshold), the hand has come back 0.15 shoulder widths from its furthest point, or 0.6 seconds have passed. A fist slows sharply when the arm reaches full length, so the first condition fires at about the moment of impact. Waiting for a second frame costs one frame of delay. It is there because on a real recording a single shaky frame often cut one punch into two or three pieces, each too short to count. This is why the hit registers when the punch lands and not after the hand is back at the guard.

After a stroke is judged the hand is in a recovery state until it slows below the start speed, turns back, or 0.5 seconds pass. The next stroke then starts from the furthest point of the last one, which is where the hand turned round. This matters for combinations and for the return of a punch: the return is measured as a full movement back from the target, so it is recognised as backward and rejected, and a second punch thrown from an extended position keeps its full length.

Waiting until the hand slows costs a few frames, so the detector also makes a quicker guess called an early hit. While a stroke is still in progress, a hit is reported as soon as the peak speed has reached the threshold, the wrist has gone 0.3 shoulder widths from its start (`hit_travel`), and the movement so far is not mainly downward, backward or outward. A hand that started away from its guard and is closing on it is treated as coming home and gets no early hit. That also holds back the early hit for an uppercut thrown from low, which is then reported only when it is named. In the simulated punches and in the real recordings the early hit arrives about 100 milliseconds before the name. The game reacts to the hit (sound, bag or mitt moving) and uses the name for scoring. An early hit is a guess and can be wrong: some are followed by a stroke that is then rejected.

The early hit does not suit the punches that come down from above. An overhand and a hammer fist travel mainly downward, so the punch itself gets no early hit and is reported only when it is named. Worse, raising the hand to throw one is a fast upward movement, and that usually does set off an early hit, for a stroke that is then rejected. With the made-up person in the tests this stray hit came on 155 of 160 overhands and hammer fists, about 0.4 seconds before the punch was named, and the raised hand itself was never named as a punch. Whether a real wind-up behaves the same is not known until there are recordings. The detector was not changed for this. The game deals with it in Pads (see "Pad mode"), and in the other modes the bag is heard twice for one such punch.

A judged stroke is thrown away without a trace if its peak speed was under 0.7 of the threshold. If the peak was under the threshold it is logged as rejected with the reason `slow`. Otherwise it goes to the naming step. An accepted punch from the same hand within 0.18 seconds of the last one is rejected as `cooldown`.

One more check runs after the naming step, in `_blocked`. A punch from one hand is refused, with the reason `other hand`, if the other hand had a punch accepted less than 0.08 seconds before (`other_hand_gap`). When one hand punches, the shoulders turn and the other hand is thrown about at the same moment, and the model sometimes calls that a punch. In the two recordings most of the extra punches came from the hand that was not asked to punch, and about half of those came within 0.10 seconds of the real punch. In Pads a punch from the wrong hand fails the combination, so they matter. The window is short on purpose. The second punch of a fast one-two lands 0.2 to 0.3 seconds after the first, and the two are not always judged with the same delay, so the gap between the two reports can be about 0.07 seconds shorter than that. At 0.15 the check refused some real crosses in combination trials (recorded single punches moved closer together in time). At 0.08 it refused none.

Two more checks of this kind are in the code and switched off. `dragged` refuses a hand whose wrist hardly moved in the picture for a while after the other hand landed (`drag_window`, `drag_move`). `same trip` refuses a second punch from a hand that has not come a quarter of the way back since its last one (`trip_window`, `trip_return`). Each removed 1 extra punch in 180 on the recordings. In the combination trials each also refused real punches: `dragged` refused crosses thrown towards the lens straight after a jab, and `same trip` refused lead hooks that followed a jab. They are off until a recording of real combinations shows they are safe. The early hit is not held back by any of these checks.

A hand is only tracked while its wrist, elbow and shoulder all have a visibility of at least 0.3 and the wrist is inside the picture (with a 5% margin), because a point the model cannot see is a guess. If a hand is hidden for more than 0.12 seconds its state is cleared and it starts again from wherever it reappears, so a hand that vanishes and comes back somewhere else does not register as a fast movement.

All of these numbers are in the `RULES` dictionary at the top of `detector.py`.

## Naming a punch

There are two ways to name a stroke. The written rules work with no setup. The trained model replaces them once the player has recorded examples. `tracker.py` uses the model if `tracker/training/punch_model_v6.json` exists and `--rules` was not given.

In both cases the output is one of straight, hook, uppercut, an unnamed punch, or a rejection. A straight becomes a jab if it came from the lead hand and a cross if it came from the rear hand. The lead hand is the left for orthodox and the right for southpaw, set by `--stance`. Every other punch is sent with a `lead` flag, so the game can tell a lead hook from a rear hook.

A trained model can also name three more punches, called the extra punches in the code: the shovel hook (`shovel`, a hook dug upward at 45 degrees into the body), the overhand (`overhand`, over the top and down to head height) and the hammer fist (`hammer`, the bottom of the fist brought down from above the head). It can only do so if it was trained on examples of them. The written rules never produce them. As of 15 December 2026 there are no real recordings of these three, so the model in the repository does not have them and nothing in this section about them has been measured on a real person.

### The written rules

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

### The trained model

The rules lean on depth, and depth is the least reliable thing one webcam gives. In the first real session recorded for this project, the jabs and the uppercuts both came out of the 3D estimate as roughly 90% upward movement with the elbow near 87 degrees, so no rule on those numbers could separate them. The model was given extra measurements that do not use depth at all, and it learns the player's own punches from the player's own camera position.

Each finished stroke is described by 28 numbers, or 30 for a model that knows an extra punch. They are built in `features` in `learner.py`.

| Count | Source | Features |
| --- | --- | --- |
| 15 | 3D estimate | Inward, up and forward movement and total travel (4). The same three directions as fractions of the travel (3). Elbow angle at the start, at the end, and the change (3). Where the wrist finished on the three axes (3). Peak speed and duration (2). |
| 6 | Flat picture | How the wrist moved across the picture, inward and up (2). The forearm at the end of the stroke as an arrow from elbow to wrist, inward and up parts (2). The length of that arrow (1). How much the arrow shortened during the stroke (1). |
| 1 | Looming | How much the hand grew in the picture, from the body model's three rough hand points (1). |
| 6 | Chosen from a real recording | How far the wrist was from its own shoulder in the picture at the start, and how much that changed (2). How much the elbow rose in the picture (1). How much the upper arm shortened in the picture (1). How far the punching shoulder turned towards the camera (1). How fast the elbow straightened (1). |
| 2 | Height in the flat picture, only for a model with an extra class | How high the wrist was when the stroke started, measured up from the line through the shoulders (`flat_up_start`). How far above that start it got at its highest during the stroke (`flat_peak_up`). |

The flat-picture features are measured in the camera image, in units of the shoulder width as it appears in the image. The forearm arrow carries most of the information. At the end of a straight the forearm points at the camera, so in the picture it looks short. At the end of an uppercut it points up. At the end of a hook it points across. These three cases are easy to tell apart in 2D even when the depth estimate is wrong. Because turning side on makes the shoulders look narrow, the image shoulder width used for scaling is the widest seen recently and decays slowly.

The looming feature exists because the player faces the camera, so a straight punch is almost all depth, and depth is what one webcam measures worst. Something coming at the lens looks bigger, and size in the picture needs no depth estimate. The body model gives three rough points on each hand, and the spread of those three is the feature.

Four more looming measurements are taken and saved for every stroke but are not given to the model for now: the body model's second, picture-based depth estimate for the wrist (its change and where it ended), whether the hand model saw the fist, and how much the fist grew. For the fist a second MediaPipe model, the Hand Landmarker, is run on every frame (`hands.py`). It gives 21 points on each hand. Each hand it finds is matched to the nearer of the body's two wrists. The size of the fist is the spread of five palm points (the wrist and the four knuckles at the base of the fingers), in picture shoulder widths. The fingertips are left out so that opening the hand does not change it.

They were taken out of the model because of what happened across two sessions. The first recording was made before these measurements existed, so it has 0 in every one of them. The second has real values. A model trained on the second session then learned to lean on them, and in the first session, where they are all 0, it rejected real punches: with these four in, it named 54 of the first session's 90 punches. With them out it names 75. On the session that has them, leaving them out changed the fair score from 76 to 77 of 90, which is no change. So a session without them broke a model trained with them, and they bought nothing where they were present. They are still measured and written to every recording and example, so they can be tried again when there are several recordings that all have them.

The last six were added after the first timed recording of a real person. In that recording the 3D forward movement did not separate straight punches from other movements at all, while these did: a straight starts from the guard with the wrist close to its shoulder, the elbow lifts and the upper arm foreshortens as the arm goes out towards the lens, the punching shoulder turns forward, and the elbow straightens fast.

The two height measurements exist for the punches that come down from above. A hammer fist starts above the head, and an overhand rises before it drops, while a hand that simply falls back to the guard does neither. Every stroke records them, but a model only looks at them if it has at least one extra class (`feature_count` in `learner.py`). The six basic punches do not need them, and on the three real recordings they gained nothing: tested on a session the model had not seen, it named 71, 73 and 79 of 90 with them against 74, 73 and 80 without, which is inside the noise. So a model without the extra classes is trained exactly as it was before they were added. The first model that does have an extra class will use them for every punch, so its scores on the six basic punches should be checked again with `cross_session.py`.

The classifier is softmax regression (multinomial logistic regression), written in plain numpy in `learner.py`. It has one weight per feature per class plus a bias, and gives a probability for each class. There are seven possible classes: straight, hook, uppercut, shovel, overhand, hammer and none. The first three and none are always in a model. Each of the other three is in only if the training examples include at least 5 of it, so recordings of the six basic punches give a four-class model, as before. Features are standardised (mean 0, standard deviation 1) using the training data. Training is 3000 steps of gradient descent with a learning rate of 0.5 and a small L2 penalty (0.02). Each class is weighted equally however many examples it has, which matters because "none" examples outnumber the others. This method was chosen because it trains in under a second, works with a few dozen examples per class, and its weights can be read.

`PunchModel.predict` turns the probabilities into a decision with three cut-offs, which are constants at the top of `learner.py`. If "none" is the most likely class, or its probability is 0.3 or more (`NONE_CUT`), the stroke is rejected as not a punch. Otherwise, if the most likely class has a probability under 0.55 (`NAME_CUT`), the stroke is sent as an unnamed punch. Otherwise it is sent as that class, with the probability as the confidence. The first cut-off is deliberately cautious: a missed punch is less annoying than a punch scored for scratching your head.

The overhand and the hammer fist need 0.65, not 0.55 (`NAME_CUT_FOR`). Both come down from above, and so does a hand dropping back to the guard, which happens far more often than either punch. If one of these two is the most likely class but under 0.65, and "none" is the next most likely, the stroke is rejected and not sent as an unnamed punch. The 0.65 was chosen on made-up punches and has to be checked on real ones.

Training also sets two personal speeds from the player's punch examples. The threshold is 0.6 times the 10th percentile of their peak speeds, kept between 3.0 and 6.0, so it sits just under the player's slowest real punches. The full-power speed is the 90th percentile. With a model, intensity is peak speed divided by that full-power speed, capped at 1.

With a model in use, the direction rules in the table above are not applied. The model's "none" class does that job. The stroke detection in the previous section is the same for both.

## Training mode

`python collect.py` runs a recording session and then trains the model. It takes about five minutes. Close the tracker first, because both use the camera. Add `--stance southpaw` if needed.

The camera window asks for one punch type at a time, 15 of each by default, in this order: jab, cross, lead hook, rear hook, lead uppercut, rear uppercut. Each step starts with a 4 second countdown. The player throws one, returns to guard, waits for "Got it", and throws the next. The last step is 45 seconds of not punching, with prompts that change through the step: drop your hands and bring them back up, bounce and move around, scratch your head, reach out to the side and wave, move the guard around and feint.

With `--extra` (in `collect.py` and in `record.py`) four more steps follow the six: lead shovel hook, rear shovel hook, rear overhand and rear hammer fist, each with one line on screen saying how to throw it. The overhand and the hammer fist are asked for from the rear hand only. The not-punching step then lasts 63 seconds and has two more prompts: raise both hands overhead and drop them, and reach down to the floor and stand up. They are there because the model must also see hands coming down from above that are not punches. The two lists are `PLAN` and `EXTRA_PLAN` in `training.py`.

During recording the detector runs with a low threshold of 3.0 and no naming, so every fast movement is captured and the labels decide what it was. Only the hand that was asked for is looked at, so a stray movement of the other hand cannot be saved under the wrong label. One repetition usually produces three strokes: a small wind-up, the punch, and the return. When the hand has been quiet for 0.6 seconds the repetition is closed. The punch is then picked out by what that punch is by definition (`pick_punch` in `training.py`): for a straight, the stroke that takes the wrist furthest away from its own shoulder in the flat picture (the hand leaving the guard, by at least 0.15 picture shoulder widths), for a hook, the one that goes furthest across the body, and for an uppercut, the one that goes furthest up. The three extra punches are picked in the flat picture, like the straight. A shovel hook is the stroke that goes furthest inward and up together (along a 45 degree line, at least 0.3). An overhand is the stroke that comes furthest down and inward together (at least 0.3), having been above the shoulder line and having come down by at least 0.1. A hammer fist is the stroke that comes furthest down (at least 0.4), having been above the shoulder line. "Down" is measured from the highest point the wrist reached during the stroke, so it does not matter whether the detector saw the hand going up and coming down as one stroke or as two. A label `pick_punch` has no rule for raises an error. The straight used to be the stroke in which the 3D elbow angle opened most. The elbow angle comes from the 3D estimate, which is at its worst for an arm pointing at the camera, and it picked different movements in different sessions: the hand going out in one, a small second movement after the hand was already out in the other. The two sessions then disagreed about what a straight looks like, and a model trained on one could not name the straights of the other: 1 and 7 of the 30 straights in each session, against 24 and 20 now. The distance from wrist to shoulder is measured in the picture and picked the hand going out in both. It has one blind spot: a fist thrown exactly along the line from the shoulder to the lens stays over the shoulder in the picture, shows little growth in reach, and the repetition is missed. An even earlier version picked the fastest stroke that went "towards the target", which failed on real data, because a jab aimed at a camera below shoulder height is seen as the hand going down. Every other stroke in the repetition, including the wind-up and the return, is saved with the label "none". This gives the model examples of the movements that always surround a punch and must not be counted as one. If no stroke fits the window shows "Missed that one, throw it again" and nothing is saved.

In the not-punching step every fast movement of either hand is saved as "none". This step should not be skipped. Without enough "none" examples the model has no way to learn what is not a punch, and `train` refuses to run with fewer than 5 of them.

After recording, the examples are added to `tracker/training/examples_v6.csv` and the model is trained on everything in that file. Accuracy is measured by 5-fold cross-validation: the examples are dealt into five groups with each class spread evenly, and each group in turn is predicted by a model trained on the other four. The printed figure is therefore accuracy on examples the model had not seen. Below it is a table with one row for what was thrown and one column for what the model said, which shows exactly which pairs are confused. The final model is then trained on all examples and saved to `tracker/training/punch_model_v6.json`.

The `_v6` in both file names marks the current list of features and the current rule for picking the punch (v6 added the two height measurements). Training mode examples and models saved by an earlier version cannot be mixed in, so files without `_v6` are ignored, including the `punch_model_v5.json` that is still in the folder. The tracker and `train.py` say so when they find one. Recordings made by `record.py` do not have this problem. They hold the raw body points, so their examples are worked out again from scratch every time the model is trained. After an update, `python train.py` is all that is needed. A recording made before the hand model was added has no hand points or picture-based depth. It is used like any other, because the model does not look at those measurements.

| Key in the training window | Use |
| --- | --- |
| `u` | Undo the last repetition, if the wrong punch was thrown |
| `n` | Skip to the next step |
| `q` | Finish early. What was recorded is still saved and trained on. |

| Command | Use |
| --- | --- |
| `python collect.py --reps 25` | More examples of each punch |
| `python collect.py --free 60` | Longer not-punching step, in seconds |
| `python collect.py --extra` | Also ask for the shovel hook, overhand and hammer fist |
| `python collect.py --only "lead uppercut,rear uppercut,none"` | Record only some steps |
| `python train.py` | Retrain from the saved examples and print the report again |
| `python train.py --reset` | Delete the training mode examples and the model. Recordings are kept. |

Every session adds to the same file. Recording more helps when the table shows one punch type being confused with another or with "none": 20 more of that type with `--only`, thrown at different speeds, gives the model more of the variation it has to cover. `train.py` warns when a class has fewer than 10 examples. The flat-picture features depend on where the camera is, so a model that has seen one camera position knows only that picture. The answer is more sessions, not fewer: keep every recording, and add sessions from the positions the camera will really be in, so the model learns what stays the same between them. `python cross_session.py` shows whether that is working. Recording more does not help if two punches are thrown so alike that their measurements overlap.

## Recordings and the benchmark

Testing by punching live and watching the screen cannot be compared from one day to the next. A recording is a fixed set of the player's own punches that any version of the detector can be run over again and scored.

`python record.py` runs a session on the clock. For each punch type it shows the name, then for each repetition a short "guard up" phase (0.9 seconds) and a GO window (1.6 seconds), in which the player throws that punch once. A punch thrown slightly early, during the "guard up" phase, still counts for that repetition. It ends with 45 seconds of not punching, cut into 5 second windows. `python record.py --extra` adds the four extra punch steps and the longer not-punching step described under "Training mode", and takes about eight minutes. The player should stand so there is space above the head in the picture, because the overhand and the hammer fist start up there and a hand that leaves the picture is not tracked. Every frame's 33 body points are saved, both the flat picture (with its picture-based depth) and the 3D estimate, along with the hand model's 21 points for each hand and the time, and the list of windows is saved with them. The window is the label: "one jab with the left hand between these two times". It does not come from any detector, which is what makes the recording a fair test for all of them. Recordings are saved as `.npz` files in `tracker/training/recordings/`. Keys in the window: `r` redoes the current punch type, `q` finishes early.

`python benchmark.py` replays each recording through the detector frame by frame, exactly as the tracker would have seen it, and prints a table with one row for each punch type the recording asked for (six rows, or ten for a recording made with `--extra`): how many were asked for, how many got an early hit, how many were named, how many names were right and wrong, how many were missed, and how many extra punches were reported that were not thrown. Under the table it gives the false punches in the not-punching part, and the delay of the early hit and of the name. Delay is measured from the moment the punching wrist was moving fastest, taken straight from the recorded points. In a punch that moment comes shortly before the arm is fully out.

| Command | Use |
| --- | --- |
| `python benchmark.py` | Score with what the tracker would use: the trained model if there is one, otherwise the rules |
| `python benchmark.py --rules` | Score the written rules |
| `python benchmark.py --fair` | Score a trained model on punches it has not seen |
| `python benchmark.py --threshold 5` | Try a different speed threshold |
| `python cross_session.py` | For every recording: train on all the other recordings and test on this one |
| `python cross_session.py --pairs` | Train on one recording only and test on one other, for every pair |

A model scored on the same punches it learned from looks better than it is. `--fair` avoids that: it trains on the odd-numbered repetitions of a recording and tests on the even ones, then the other way round, and adds the two results. `record.py` prints this fair score at the end of each session. `benchmark.py` says so when the model in use has learned from the recording it is scoring.

The fair score still flatters the model in one way. Both halves come from the same session: same camera position, same distance, same light, same clothes. `python cross_session.py` removes that. It needs at least two recordings. For each one it trains on all the others and tests on that one, so the model is scored on a session it has never seen, and prints the same table. This is the number that answers "I recorded yesterday, will it work today?". The fair score cannot answer that. With the two sessions recorded so far the earlier version scored 71 and 70 of 90 on the fair test and 45 and 59 across sessions, and nothing in the fair score gave that away. For the extra punches this needs two recordings that contain them: while only one does, the model trained on the others has never seen them and gets none of them right on that one.

`train.py` learns from recordings as well as from training mode. For each punch window it replays the recording, picks the punch out of the asked hand's movements with the same `pick_punch` rule training mode uses, and saves everything else in the window as "none": that hand's wind-up and return, and anything the other hand did. One recording session therefore both trains the model and tests it, and `record.py` can be used in place of `collect.py`.

## The message format

Every message is one JSON object sent as WebSocket text. There are four types. An info message is the first thing a game receives when it connects, and it is sent once:

```json
{"type":"info","techniques":["jab","cross","hook","uppercut"]}
```

`techniques` lists the punch names this tracker can put in an event: the model's own, or the four above with the written rules. A model trained on the extra punches adds `shovel`, `overhand` and `hammer`, always in that order. The game uses the list to decide which punches to ask for. A tracker that sends no info message is taken to know only the first four.

A pose message is sent for each camera frame in which a body was found (shown here with 30 of the 33 points left out):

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
| `technique` | `jab`, `cross`, `hook`, `uppercut`, or `punch` when the type was unclear. Also `shovel`, `overhand` or `hammer` from a model trained on them. |
| `hand` | `left` or `right`, the player's own |
| `lead` | `true` if thrown with the front hand |
| `confidence` | 0 to 1. The model's probability, or 1.0 (0.5 for an unnamed punch) with the written rules. |
| `intensity` | 0 to 1, from peak wrist speed |
| `timestamp_ms` | Clock time in milliseconds when the punch was judged |

The fields `player_id`, `action_name`, `confidence`, `intensity` and `timestamp_ms` follow the MultiPlay SDK design that the wider student group is building. `technique`, `hand`, `lead`, `id`, `early`, the whole hit message and the info message are extra for this game. Because the game only depends on this format, it can later connect to the group's server by changing `URL` in `godot/pose_receiver.gd`. The game currently reads `technique`, `hand`, `lead`, `intensity`, `id` and `early` from an event and ignores the rest. A server that sends only event messages still works: without a hit, the game reacts when the event arrives, and without an info message it plays with the first four punch names.

## The game

### Which punches are in use

`punches.gd` is the one list of punches the game knows: names, keyboard keys, Techniques prompts, and which are extra. The four names it started with (jab, cross, hook, uppercut) are always in use. The three extra ones (shovel, overhand, hammer) are used only for the names in the tracker's info message, so the game never asks for a punch the tracker cannot name. `pose_receiver.gd` keeps the list in `techniques` and goes back to the first four when the tracker disconnects. `main.gd` keeps the extra ones that are switched on in `extra_punches`. Starting the game with `-- --extra-punches` switches all three on without a tracker, for the keyboard and for testing. With none switched on the game plays exactly as it did before they were added. `fake_sender.py` always lists all seven names, so it switches them on.

When they are on: the keys D, G, E and R throw a lead shovel hook, rear shovel hook, rear overhand and rear hammer fist, Techniques adds those four to what it asks for, and Pads adds six combinations. The line of key hints at the bottom adds the four keys when it fits. There is no lead overhand or lead hammer fist, because `record.py` only asks for those two from the rear hand.

### The screen

There are two things on screen. The player's figure fills the left half. The right half holds the heavy bag in Free bag, Hands and Techniques, and the coach in Pads. A thin vertical line separates the two halves. One line of plain text runs along the top: the four mode names with the current one underlined, and on the right the time left, the score and the tracker status. In Free bag, which has no timer, the number of punches thrown takes the place of the time. The tracker status reads "Tracker 30 fps" with the rate at which poses are arriving, or "No tracker, keys work". A line of key hints is shown at the bottom when no round is running, which in Free bag is always. In Pads it also shows the difficulty. There are no side panels. A check-in page is written as plain text in the right half, in place of the bag or the coach, and the key hints at the bottom are replaced by the page's own.

Hands and Techniques show the thing to throw as plain text above the bag, in the colour of the hand to use, with a line under it that shortens as the time to answer runs out. Under that, a short message appears for 0.8 seconds after a mistake: "Wrong hand" in Hands, "That was a jab" (with the name of the punch that was thrown) in Techniques, "Too slow" when the time runs out, and "Not clear, throw it again" when the tracker could not name the punch. Free bag shows the name of the last punch above the bag for one second. In Pads the coach's speech bubble carries the call and his comments, and the mitt he holds up shows what to throw. When a round ends the bag or the coach is hidden and the summary is written in their place as plain text: the score, then accuracy and average reaction time, or in Pads the combinations done and failed, clean strikes and slips made.

### The figure

`pose_receiver.gd` is loaded as a global node. It owns the WebSocket, parses each message and emits a `pose`, `hit` or `strike` signal, and `techniques_changed` when an info message changes the list of punches. `skeleton.gd` listens to the first three.

Pose frames arrive at the camera's rate, which is usually lower than the screen's. Drawing each frame as it arrives would make the figure move in steps. Instead the newest frame is stored as a target and on every screen frame each drawn point moves towards its target by an exponential step (rate 34 per second), which closes most of the gap within a few screen frames. Points with a visibility under 0.35, or outside the picture, are not drawn.

The figure is also framed automatically. A box is fitted around the head, shoulders, hips, knees and ankles, widened by 1.5 shoulder widths at each side for reach, and the view moves and zooms towards that box slowly (rate 2.5 per second). The arms are left out of the box on purpose so that the view does not jump with every punch. The result is that the player fills the left half wherever they stand. Limb thickness, head size and glove size are all based on the drawn shoulder width. The gloves are drawn in two colours, one for each hand, and the same two colours are used wherever the game refers to a hand. A ring opens for 0.3 seconds around the glove that threw a punch. When no pose has arrived for a second, the left half shows "Waiting for the tracker" or "No body found" in place of the figure.

### The bag

`bag.gd` moves the bag with four damped springs, integrated in fixed steps of about 4 milliseconds so that the motion is stable at any frame rate.

| Spring | What it models | Pushed mainly by |
| --- | --- | --- |
| Angle | The chain swinging as a pendulum | Hooks |
| Tilt | The bag itself, which lags behind the chain and then catches up | Hooks, uppercuts |
| Hop | The bag jumping upward. It cannot stretch the chain, so it bounces when it falls back. | Uppercuts |
| Squash | The bag being pushed away from the player | Jabs and crosses |

Each punch type adds a different mix of impulses to the four springs, scaled by intensity, so a jab makes a small dent, a cross a bigger one, a hook swings the bag sideways and an uppercut lifts it. A shovel hook is between a hook and an uppercut. An overhand makes a heavy dent high on the bag, and a hammer fist jolts it down against the chain with hardly any swing. The side of the push follows the hand, mirrored like the figure. Each punch also leaves one ring on the bag, in the colour of the hand, that grows for 0.3 seconds.

### Modes and scoring

| Mode | What happens | Round |
| --- | --- | --- |
| Free bag | No prompts. Every punch is named and counted. Use this first, to check the tracker is naming punches correctly. | No timer. Space resets. |
| Hands | Asks for Left or Right. Only the hand is judged. 2.0 seconds to answer. | 30 seconds |
| Techniques | Asks for one of the six punches (ten with the extra punches on), never the same twice in a row. Technique and lead or rear hand must both match. 2.5 seconds to answer. | 30 seconds |
| Pads | The coach calls combinations and throws shots to slip. | 60 seconds |

In the first three modes a punch scores 1, 2 or 3 points by intensity (2 from 0.4, 3 from 0.75). In Free bag every punch scores. In Hands and Techniques only a correct punch scores, and it brings up the next prompt. An unnamed punch in Hands is judged like any other, because only the hand matters there. A wrong punch or a prompt that times out is counted against accuracy, which is correct answers divided by correct, wrong and missed together. Reaction time is measured from the prompt appearing to the correct punch. In Techniques an unnamed punch is neither right nor wrong, because the fault is the tracker's and not the player's. At the end of a round the result is also printed to Godot's output as a line starting `ROUND RESULT`.

### Pad mode

`pad_drill.gd` holds the rules, `trainer.gd` draws the coach, and the round timer and score stay in `main.gd`.

The coach calls a combination in his speech bubble, for example "Jab, cross, lead hook!", waits a moment for it to be read, and then holds up one mitt at a time. As in real pad work the punches go across. He faces the player, so his left hand is on the right of the screen. Lead-hand punches (jab, lead hook, lead uppercut) go to his left mitt, on the right of the screen. Rear-hand punches go to the mitt on the left. The way the mitt is held shows the punch: square on and pushed forward for a straight, turned side on near the centre line for a hook, low and face down for an uppercut, low by the centre line and turned 45 degrees for a shovel hook, high beside his head and tipped over for an overhand, and flat and face up in front of his chest for a hammer fist. A ring around the mitt is in the colour of the hand to use, matching the glove colours on the figure.

A strike lands on the early hit. If the hit comes from the hand that was called, the pad sound plays, the mitt is knocked back and the next step starts at once, without waiting for the punch to be named. The strike counts as clean for the moment and scores 2 points. When the name arrives a few frames later it is checked against the call: the right name with an intensity of 0.75 or more adds a third point, and a different name turns the strike into a sloppy one worth 1. If no name ever arrives, because the stroke was rejected when judged, the strike stays as it was. A punch that had no early hit lands when it is named, on the same rules. The wrong hand fails the combination, but only when the named punch confirms it, because an early hit is a guess. Running out of time also fails it. This keeps the drill playable when the tracker misnames a punch, and the coach says so at the end of the combination. Finishing a combination adds a bonus equal to its number of steps. A failed combination is called again, up to three tries in all. After the third failed try the coach adds "Next one." and calls a different combination, so a combination the tracker keeps missing cannot use up the whole round. Punches thrown while the coach is calling or swinging are ignored.

A step that asks for a shovel hook, an overhand or a hammer fist lands only on the named punch, never on an early hit (`LANDS_ON_NAME` in `punches.gd`). An early hit on such a step does nothing: no sound, no move to the next step. If that hit is later named as some other punch, that is ignored too, because it is most likely the hand being raised. The step then lands when the called punch is named, inside the same time allowed. A different punch that arrives with no early hit still lands the step as sloppy, as it does for any step. This was checked with the messages the made-up person produces, not with a real overhand. One case is not covered: a stray early hit from the same hand while a step for one of the four basic punches is waiting lands that step, as it always has. The hand coming back up after a shovel hook can do that to the step after it.

A slip step works differently. The coach shouts "SLIP LEFT!" or "SLIP RIGHT!" and swings the mitt from the opposite side at the player's head. On the player's figure a red ring closes in on where the head was, and a green circle with an arrow marks the side to move to. The head position is the midpoint of the ears when both are visible, which is steadier than the nose, and the nose otherwise. Its normal place is a slow running average (the baseline). The baseline is frozen from the moment the shot starts until it arrives. If it kept following the head, a player who moved early would drag the baseline along and the slip would measure as nothing. The sideways distance between head and baseline is measured in the picture and divided by the shoulder width. During the last 40% of the shot's flight the furthest distance reached to the called side is kept, so a slip that is slightly early or late still counts. When the shot arrives, the slip succeeds if that distance is at least 0.28 shoulder widths (`SLIP_NEEDED`). A successful slip scores 2 points. If either wrist is lower than half a shoulder width below the shoulders when the slip is judged, the coach says to keep the hands up. A failed slip plays the sound of a hit, shows a thin red frame around the screen for 0.3 seconds and fails the combination, with a different comment if the head moved the wrong way by the same distance. For half a second after the shot the ring on the head is green for a slip that worked and red for one that did not.

The combinations are written so that the counter after a slip is the punch the slip loads: usually the cross after a slip right and the lead hook after a slip left. There are 18 combinations in `COMBOS`, in order of difficulty, from a single jab to a seven-step combination with two slips. Each difficulty level uses a range of that list. A round starts at the easy end of the range and unlocks one harder combination for every two completed. Each new call is picked at random from the hardest few unlocked and is never the same as the one before.

Six more are in `EXTRA_COMBOS`, each with one extra punch: jab, rear overhand; slip right, rear overhand; lead shovel hook, lead hook; jab, cross, rear hammer fist; jab, rear shovel hook, lead hook; jab, cross, lead hook, rear overhand. One is used only when the extra punch in it is switched on. Easy may call the first of them, medium the first four and hard all six. When any are allowed, about a third of the calls (`EXTRA_SHARE`, 0.35) come from this list and the rest from the 18 as before.

| Level | Time per strike | Slip shot flight | Time to read the call | Rest between combinations | Combinations used |
| --- | --- | --- | --- | --- | --- |
| Easy (key 1) | 3.0 s | 1.4 s | 0.9 s | 1.6 s | 1st to 8th |
| Medium (key 2) | 2.2 s | 1.0 s | 0.7 s | 1.2 s | 3rd to 14th |
| Hard (key 3) | 1.5 s | 0.7 s | 0.45 s | 0.8 s | 7th to 18th |

Medium is the default. These values are in `LEVELS` in `pad_drill.gd`.

Sounds are synthesised in code by `sfx.gd` when the game starts, so the project has no sound files. There are seven: a pad hit, a bag hit, a whoosh for the incoming shot, a hit on the player, a bell for the start and end of a pad round, and two short tones for a clean combination and a failed one. The hits are a burst of filtered noise over a falling low tone. The coach does not speak aloud. His calls are text.

Holding the left or right arrow key stands in for moving the head, so pad mode can be tested from the keyboard.

## Tuning

| What to change | Where |
| --- | --- |
| How fast, how far and how long a movement must be to count, visibility and gap limits, and every number in the written rules | `RULES` in `tracker/detector.py` |
| How close together two hands may land. A punch is refused if the other hand landed less than this many seconds before. Now 0.08. Do not raise it past 0.1: at 0.15 it refused real crosses in a fast jab cross. 0 switches it off. | `other_hand_gap` in `RULES` |
| The "dragged" check, switched off. For `drag_window` seconds after one hand lands, the other only counts if its wrist moved `drag_move` (0.2) picture shoulder widths. Now 0, which is off. It was tried at 0.5 and refused real crosses. | `drag_window`, `drag_move` in `RULES` |
| The "same trip" check, switched off. For `trip_window` seconds after a hand lands, its next punch must start `trip_return` (0.25) of the way back. Now 0, which is off. To try it use 0.3, not more: at 0.6 it refused lead hooks that followed a jab. | `trip_window`, `trip_return` in `RULES` |
| When the model rejects a movement (0.3) or sends it unnamed (0.55, or 0.65 for an overhand and a hammer fist) | `NONE_CUT`, `NAME_CUT`, `NAME_CUT_FOR` in `tracker/learner.py` |
| What a recording session asks for, the extra punches and their not-punching prompts | `PLAN`, `EXTRA_PLAN`, `NOT_PUNCHES`, `EXTRA_NOT_PUNCHES` in `tracker/training.py` |
| The least a movement must measure to be picked as the punch in a repetition | `LEAST`, `OVERHAND_DROP` in `tracker/training.py` |
| How the personal threshold and full-power speed are set from examples | The end of `train` in `tracker/training.py` |
| Recording speed limit, quiet time and countdown in training mode | `MIN_SPEED`, `QUIET`, `COUNTDOWN` in `tracker/training.py` |
| Skeleton smoothing | `OneEuro` defaults in `tracker/filters.py`, `FOLLOW_RATE` in `godot/skeleton.gd` |
| Pad timings and which combinations each level uses | `LEVELS`, `COMBOS` and `EXTRA_COMBOS` in `godot/pad_drill.gd` |
| How often a call uses an extra punch | `EXTRA_SHARE` in `godot/pad_drill.gd` |
| Punch names, keys, Techniques prompts, and which punches land only on their name in Pads | `godot/punches.gd` |
| How the coach holds the mitt for each punch | `present` in `godot/trainer.gd` |
| How far the head must move for a slip | `SLIP_NEEDED` in `godot/pad_drill.gd` |
| Round lengths and prompt times | `ROUND_SECONDS`, `PADS_ROUND_SECONDS` and `_next_prompt` in `godot/main.gd` |
| How the bag reacts to each punch | `hit` and the spring constants in `godot/bag.gd` |
| Check-in questions, rules, and the rounds and rests of each suggested session | `QUESTIONS`, `_match_rule` and `_session_for` in `godot/planner_rules.gd`. Keep `RULES` in step and run `tests/test_planner.gd`. |
| Length of the "Get ready" countdown before a session | `GET_READY_SECONDS` in `godot/session.gd` |

Every fast movement is saved in `tracker/logs/` (or `~/MuayThaiSim/logs` for the packaged app, see [build.md](build.md)), including the rejected ones, with the result, the reason, and the measurements (peak speed, travel, inward, up, forward, elbow angles, threshold). With the written rules in use, the log shows which number to change:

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

## File map

| File | Purpose |
| --- | --- |
| `tracker/tracker.py` | Main program. Camera thread, body model, smoothing, detection, sending, camera window, session log. |
| `tracker/detector.py` | Stroke detection for each hand, the written naming rules (`classify`) and all their numbers (`RULES`). |
| `tracker/learner.py` | The trained model: the classes, the 28 features (30 with an extra class), softmax regression, cross-validation, and `PunchModel` with its cut-offs. |
| `tracker/training.py` | Logic of training mode: the plan of steps, labelling one repetition, saving examples, training and the printed report. |
| `tracker/collect.py` | Runs training mode with the camera and a prompt window. |
| `tracker/train.py` | Retrains from training mode examples and from recordings. `--reset` deletes the examples and the model. |
| `tracker/record.py` | Records a labelled session of raw body points with the camera, then retrains and prints a fair score. |
| `tracker/benchmark.py` | Replays recordings through the detector and prints the score table and delays. |
| `tracker/cross_session.py` | Trains on some recordings and scores on another one, to show how well the model carries to a session it has not seen. |
| `tracker/recordings.py` | Logic behind both: the timed session, saving and loading, replay, scoring, the fair split, examples from a recording. |
| `tracker/filters.py` | One Euro filter. |
| `tracker/events.py` | WebSocket server and the four message formats. |
| `tracker/paths.py` | Where the models, the training folder and the logs are, run from source or as a packaged app. |
| `tracker/tracker.spec` | PyInstaller recipe for the packaged tracker (see [build.md](build.md)). |
| `tracker/fake_sender.py` | Stand-in for the tracker: a fake figure and typed or random punches. `--auto --extra` mixes in the extra punches. |
| `tracker/download_model.py` | Downloads missing body and hand model files. |
| `tracker/hands.py` | Runs the hand model, matches each hand to a wrist, and measures fist size. |
| `tracker/tests/test_detector.py` | 33 checks of detection and the written rules, using made-up movements. |
| `tracker/tests/test_training.py` | 4 checks of training mode, using a simulated person. |
| `tracker/tests/test_benchmark.py` | 9 checks of the recorder, replay, scoring, the fair split and the early hit, using a simulated person. |
| `tracker/tests/test_extra_punches.py` | 14 checks of the extra punches: picking them out of a repetition, training with and without them, the cut-offs, the session plan, scoring, and the info message. Simulated person. |
| `tracker/tests/run_all.py` | Runs the four tracker test files. |
| `tracker/requirements.txt` | Python packages needed. MediaPipe is pinned to 1.2.3 and OpenCV to 5.1.0.95. |
| `tracker/models/pose_landmarker_*.task` | MediaPipe body models. `full` and `lite` are included. `heavy` is downloaded when wanted. |
| `tracker/models/hand_landmarker.task` | MediaPipe hand model, included. |
| `tracker/logs/` | Created when the tracker runs. One CSV for each session with every fast movement, whether it had an early hit, and the frame rate and body model time when it happened. |
| `tracker/training/recordings/` | Created by `record.py`. One `.npz` file for each recorded session. |
| `tracker/training/punch_model_v6.json` | The trained model, rebuilt by `train.py` and `record.py`. |
| `tracker/training/punch_model_v5.json` | The model from before 15 December 2026, kept for reference. Nothing reads it, and `train.py` says so. |
| `tracker/training/examples_v6.csv` | Examples saved by training mode (`collect.py`), if used. |
| `godot/project.godot` | Godot project settings: 1280 by 720 canvas scaled to the window, full screen, `TrackerLauncher` and `PoseReceiver` as globals. |
| `godot/export_presets.cfg` | Export settings for Windows, macOS and Linux (see [build.md](build.md)). |
| `godot/tracker_launcher.gd` | In an exported game only: starts the packaged tracker and stops it when the game quits. |
| `godot/punches.gd` | The list of punches: names, keys, Techniques prompts, which are extra, which land only on their name. |
| `godot/main.tscn` | The one scene. It attaches the scripts below to nodes. |
| `godot/main.gd` | Modes, keys, round timer, prompts and scoring for the three bag modes. Sends keys to the check-in while it is open and plays the rounds of a session. |
| `godot/pose_receiver.gd` | WebSocket client. Turns messages into `pose`, `hit` and `strike` signals and keeps the tracker's list of punches. Holds `URL`. |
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
| `godot/tests/test_punches.gd` | 22 checks of the punch list and the pad combinations, with the extra punches off and on. |
| `godot/tests/eval_players.gd` | Six made-up players over 28 days, with rule and tip coverage. Writes `docs/checkin_evaluation.md`. |
| `docs/checkin_evaluation.md` | The report written by `eval_players.gd`. |
| `docs/checkin_traceability.md` | Each warning sign, rule, flag and tip with its source, and the wording audit. |
| `docs/checkin.md` | Reference for the training check-in. |
| `docs/results.md` | Current numbers, tests, manual checklist and limits. |
| `docs/build.md` | How to package the game and the tracker as one app. |
| `run_tests.sh` | Runs every tracker and Godot test. |
