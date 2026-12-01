# Muay Thai Simulator prototype

A webcam watches the player, a Python program finds the body in each frame and decides when a punch has been thrown and which punch it was (jab, cross, hook or uppercut), and a Godot 4 game reacts to it. The game shows the player as a figure on the left and a heavy bag or a pad-holding coach on the right. It has four modes: Free bag, Hands, Techniques and Pads. Only punches are recognised so far. Kicks, knees and elbows are not implemented.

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
   ```
   The tests should end with "All 20 tests passed" and "All 4 tests passed". The requirements are `mediapipe`, `opencv-python` and `websockets`.

The body model files (`pose_landmarker_*.task`) sit next to `tracker.py`. The `full` and `lite` models are included. The `heavy` model is not, and is downloaded with `python download_model.py heavy`. If `full` or `lite` is missing, `python download_model.py` fetches them. If the model that was asked for is not there, the tracker uses one that is and says so.

### Run

1. In the `tracker` folder run `python tracker.py`. A camera window opens. Add `--stance southpaw` for a right-hand lead.
2. Open Godot, choose Import, select `godot/project.godot`, and press F5. The game opens full screen.
3. Stand back until head and hips are in the camera picture. The tracker status at the top right of the game shows when frames are arriving.
4. The game starts in Free bag. Throw punches and read the name it gives each one.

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
| Esc | Quit |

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
| `python tracker.py --fps 30` | Ask the camera for 30 frames a second (default 60). |
| `python tracker.py --video clip.mp4` | Run on a recorded video in place of the webcam. |
| `python tracker.py --no-window` | Do not show the camera window. |

In the camera window, `+` and `-` change the threshold by 0.25, `s` swaps stance and `q` quits. The two bars show each wrist's speed and the white line across them is the threshold. The top line shows the frame rate, the body model, whether the rules or a trained model are in use, the stance, the threshold and whether the game is connected.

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

In the active state the detector records the peak speed and the furthest point reached from the start. The stroke is judged as soon as one of three things happens: the speed falls to 0.7 of its peak (after having reached at least 0.7 of the threshold), the hand has come back 0.15 shoulder widths from its furthest point, or 0.6 seconds have passed. A fist slows sharply when the arm reaches full length, so the first condition fires at about the moment of impact. This is why the hit registers when the punch lands and not after the hand is back at the guard.

After a stroke is judged the hand is in a recovery state until it slows below the start speed, turns back, or 0.5 seconds pass. The next stroke then starts from the furthest point of the last one, which is where the hand turned round. This matters for combinations and for the return of a punch: the return is measured as a full movement back from the target, so it is recognised as backward and rejected, and a second punch thrown from an extended position keeps its full length.

A judged stroke is thrown away without a trace if its peak speed was under 0.7 of the threshold. If the peak was under the threshold it is logged as rejected with the reason `slow`. Otherwise it goes to the naming step. An accepted punch from the same hand within 0.18 seconds of the last one is rejected as `cooldown`.

A hand is only tracked while its wrist, elbow and shoulder all have a visibility of at least 0.3 and the wrist is inside the picture (with a 5% margin), because a point the model cannot see is a guess. If a hand is hidden for more than 0.12 seconds its state is cleared and it starts again from wherever it reappears, so a hand that vanishes and comes back somewhere else does not register as a fast movement.

All of these numbers are in the `RULES` dictionary at the top of `detector.py`.

### Naming a punch

There are two ways to name a stroke. The written rules work with no setup. The trained model replaces them once the player has recorded examples. `tracker.py` uses the model if `tracker/training/punch_model_v2.json` exists and `--rules` was not given.

In both cases the output is one of straight, hook, uppercut, an unnamed punch, or a rejection. A straight becomes a jab if it came from the lead hand and a cross if it came from the rear hand. The lead hand is the left for orthodox and the right for southpaw, set by `--stance`. Hooks and uppercuts are sent with a `lead` flag, so the game can tell a lead hook from a rear hook.

#### The written rules

`classify` in `detector.py` looks at the movement from the start of the stroke to its furthest point, split into inward, up and forward parts, at the elbow angle at the start and at the furthest point (180 degrees is a straight arm), and at where the wrist finished. The checks run in this order and the first that matches wins.

| Order | Result | Condition |
| --- | --- | --- |
| 1 | Rejected, `short` | Travel under 0.45 shoulder widths |
| 2 | Rejected, `downward`, `retract` or `outward` | More than half the travel was down, backward, or away from the centre line |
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

Each finished stroke is described by 21 numbers, built in `features` in `learner.py`.

| Count | Source | Features |
| --- | --- | --- |
| 15 | 3D estimate | Inward, up and forward movement and total travel (4). The same three directions as fractions of the travel (3). Elbow angle at the start, at the end, and the change (3). Where the wrist finished on the three axes (3). Peak speed and duration (2). |
| 6 | Flat picture | How the wrist moved across the picture, inward and up (2). The forearm at the end of the stroke as an arrow from elbow to wrist, inward and up parts (2). The length of that arrow (1). How much the arrow shortened during the stroke (1). |

The flat-picture features are measured in the camera image, in units of the shoulder width as it appears in the image. The forearm arrow carries most of the information. At the end of a straight the forearm points at the camera, so in the picture it looks short. At the end of an uppercut it points up. At the end of a hook it points across. These three cases are easy to tell apart in 2D even when the depth estimate is wrong. Because turning side on makes the shoulders look narrow, the image shoulder width used for scaling is the widest seen recently and decays slowly.

The classifier is softmax regression (multinomial logistic regression), written in plain numpy in `learner.py`. It has one weight per feature per class plus a bias, and gives a probability for each of four classes: straight, hook, uppercut and none. Features are standardised (mean 0, standard deviation 1) using the training data. Training is 3000 steps of gradient descent with a learning rate of 0.5 and a small L2 penalty (0.02). Each class is weighted equally however many examples it has, which matters because "none" examples outnumber the others. This method was chosen because it trains in under a second, works with a few dozen examples per class, and its weights can be read.

`PunchModel.predict` turns the probabilities into a decision with two cut-offs. If "none" is the most likely class, or its probability is 0.3 or more, the stroke is rejected as not a punch. Otherwise, if the most likely class has a probability under 0.55, the stroke is sent as an unnamed punch. Otherwise it is sent as that class, with the probability as the confidence. The first cut-off is deliberately cautious: a missed punch is less annoying than a punch scored for scratching your head.

Training also sets two personal speeds from the player's punch examples. The threshold is 0.6 times the 10th percentile of their peak speeds, kept between 3.0 and 6.0, so it sits just under the player's slowest real punches. The full-power speed is the 90th percentile. With a model, intensity is peak speed divided by that full-power speed, capped at 1.

With a model in use, the direction rules in the table above are not applied. The model's "none" class does that job. The stroke detection in the previous section is the same for both.

### Training mode

`python collect.py` runs a recording session and then trains the model. It takes about five minutes. Close the tracker first, because both use the camera. Add `--stance southpaw` if needed.

The camera window asks for one punch type at a time, 15 of each by default, in this order: jab, cross, lead hook, rear hook, lead uppercut, rear uppercut. Each step starts with a 4 second countdown. The player throws one, returns to guard, waits for "Got it", and throws the next. The last step is 45 seconds of not punching, with prompts that change through the step: drop your hands and bring them back up, bounce and move around, scratch your head, reach out to the side and wave, move the guard around and feint.

During recording the detector runs with a low threshold of 3.0 and no naming, so every fast movement is captured and the labels decide what it was. Only the hand that was asked for is looked at, so a stray movement of the other hand cannot be saved under the wrong label. One repetition usually produces three strokes: a small wind-up, the punch, and the return. When the hand has been quiet for 0.6 seconds the repetition is closed. Strokes that went mostly down, backward or outward cannot be the punch itself and are ruled out as candidates. Of the rest, the fastest is labelled as the punch that was asked for. Every other stroke in the repetition, including the wind-up and the return, is saved with the label "none". This gives the model examples of the movements that always surround a punch and must not be counted as one. If no stroke went towards the target the window shows "Missed that one, throw it again" and nothing is saved.

In the not-punching step every fast movement of either hand is saved as "none". This step should not be skipped. Without enough "none" examples the model has no way to learn what is not a punch, and `train` refuses to run with fewer than 5 of them.

After recording, the examples are added to `tracker/training/examples_v2.csv` and the model is trained on everything in that file. Accuracy is measured by 5-fold cross-validation: the examples are dealt into five groups with each class spread evenly, and each group in turn is predicted by a model trained on the other four. The printed figure is therefore accuracy on examples the model had not seen. Below it is a table with one row for what was thrown and one column for what the model said, which shows exactly which pairs are confused. The final model is then trained on all examples and saved to `tracker/training/punch_model_v2.json`.

The `_v2` in both file names marks the addition of the flat-picture features. Examples recorded before that change do not contain those measurements and cannot be mixed in, so files without `_v2` are ignored and older sessions have to be recorded again.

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
| `python train.py --reset` | Delete the examples and the model |

Every session adds to the same file. Recording more helps when the table shows one punch type being confused with another or with "none": 20 more of that type with `--only`, thrown at different speeds, gives the model more of the variation it has to cover. `train.py` warns when a class has fewer than 10 examples. Recording more does not help when the camera has moved. The flat-picture features depend on the viewing angle, so examples from one camera position describe a different picture from another, and adding them together blurs both. If the camera moves, reset and record again. It also does not help if two punches are thrown so alike that their measurements overlap. The fix there is the camera position: chest height, level, and 30 to 45 degrees to one side, so that less of a straight punch is pure depth.

### The message format

Every message is one JSON object sent as WebSocket text. There are two types. A pose message is sent for each camera frame in which a body was found (shown here with 30 of the 33 points left out):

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

An event message is sent once for each accepted punch:

```json
{"type":"event","player_id":0,"action_name":"punching_jabbing",
 "technique":"jab","hand":"left","lead":true,
 "confidence":0.91,"intensity":0.623,"timestamp_ms":1796087598526}
```

| Field | Meaning |
| --- | --- |
| `player_id` | Always 0 at present |
| `action_name` | Always `"punching_jabbing"`, whatever the punch type |
| `technique` | `jab`, `cross`, `hook`, `uppercut`, or `punch` when the type was unclear |
| `hand` | `left` or `right`, the player's own |
| `lead` | `true` if thrown with the front hand |
| `confidence` | 0 to 1. The model's probability, or 1.0 (0.5 for an unnamed punch) with the written rules. |
| `intensity` | 0 to 1, from peak wrist speed |
| `timestamp_ms` | Clock time in milliseconds when the punch was judged |

The fields `player_id`, `action_name`, `confidence`, `intensity` and `timestamp_ms` follow the MultiPlay SDK design that the wider student group is building. `technique`, `hand` and `lead` are extra fields for this game. Because the game only depends on this format, it can later connect to the group's server by changing `URL` in `godot/pose_receiver.gd`. The game currently reads `technique`, `hand`, `lead` and `intensity` from an event and ignores the rest.

### The game

#### The screen

There are two things on screen. The player's figure fills the left half. The right half holds the heavy bag in Free bag, Hands and Techniques, and the coach in Pads. A thin vertical line separates the two halves. One line of plain text runs along the top: the four mode names with the current one underlined, and on the right the time left, the score and the tracker status. In Free bag, which has no timer, the number of punches thrown takes the place of the time. The tracker status reads "Tracker 30 fps" with the rate at which poses are arriving, or "No tracker, keys work". A line of key hints is shown at the bottom when no round is running, which in Free bag is always. In Pads it also shows the difficulty. There are no side panels.

Hands and Techniques show the thing to throw as plain text above the bag, in the colour of the hand to use, with a line under it that shortens as the time to answer runs out. Under that, a short message appears for 0.8 seconds after a mistake: "Wrong hand" in Hands, "That was a jab" (with the name of the punch that was thrown) in Techniques, "Too slow" when the time runs out, and "Not clear, throw it again" when the tracker could not name the punch. Free bag shows the name of the last punch above the bag for one second. In Pads the coach's speech bubble carries the call and his comments, and the mitt he holds up shows what to throw. When a round ends the bag or the coach is hidden and the summary is written in their place as plain text: the score, then accuracy and average reaction time, or in Pads the combinations done and failed, clean strikes and slips made.

#### The figure

`pose_receiver.gd` is loaded as a global node. It owns the WebSocket, parses each message and emits a `pose` or `strike` signal. `skeleton.gd` listens to both.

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

A strike is judged first on the hand. The wrong hand fails the combination, and so does running out of time. If the hand is right and the tracker named the punch that was called, the strike is clean and scores 2 points, or 3 if the intensity is 0.75 or more. If the hand is right but the tracker named something else, the strike still lands but counts as sloppy and scores 1. This keeps the drill playable when the tracker misnames a punch, and the coach says so at the end of the combination. Finishing a combination adds a bonus equal to its number of steps. A failed combination is called again. Punches thrown while the coach is calling or swinging are ignored.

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

## File map

| File | Purpose |
| --- | --- |
| `tracker/tracker.py` | Main program. Camera thread, body model, smoothing, detection, sending, camera window, session log. |
| `tracker/detector.py` | Stroke detection for each hand, the written naming rules (`classify`) and all their numbers (`RULES`). |
| `tracker/learner.py` | The trained model: the 21 features, softmax regression, cross-validation, and `PunchModel` with its cut-offs. |
| `tracker/training.py` | Logic of training mode: the plan of steps, labelling one repetition, saving examples, training and the printed report. |
| `tracker/collect.py` | Runs training mode with the camera and a prompt window. |
| `tracker/train.py` | Retrains from saved examples. `--reset` deletes them. |
| `tracker/filters.py` | One Euro filter. |
| `tracker/events.py` | WebSocket server and the two message formats. |
| `tracker/fake_sender.py` | Stand-in for the tracker: a fake figure and typed or random punches. |
| `tracker/download_model.py` | Downloads missing body model files. |
| `tracker/test_detector.py` | 20 checks of detection and the written rules, using made-up movements. |
| `tracker/test_training.py` | 4 checks of training mode, using a simulated person. |
| `tracker/requirements.txt` | Python packages needed. |
| `tracker/pose_landmarker_*.task` | MediaPipe body models. `full` and `lite` are included. `heavy` is downloaded when wanted. |
| `tracker/logs/` | Created when the tracker runs. One CSV for each session with every fast movement. |
| `tracker/training/` | Created by training mode. `examples_v2.csv` and `punch_model_v2.json`. |
| `godot/project.godot` | Godot project settings: 1280 by 720 canvas scaled to the window, full screen, `PoseReceiver` as a global. |
| `godot/main.tscn` | The one scene. It attaches the scripts below to nodes. |
| `godot/main.gd` | Modes, keys, round timer, prompts and scoring for the three bag modes. |
| `godot/pose_receiver.gd` | WebSocket client. Turns messages into `pose` and `strike` signals. Holds `URL`. |
| `godot/skeleton.gd` | Draws the player's figure. Smoothing, framing, head position and the slip warning. |
| `godot/bag.gd` | The heavy bag and its four springs. |
| `godot/pad_drill.gd` | Pad mode rules: combinations, levels, judging strikes and slips, the coach's lines. |
| `godot/trainer.gd` | Draws and animates the coach, his mitts and his speech bubble. |
| `godot/hud.gd` | The text on screen: top line, prompts, key hints, round summary. |
| `godot/sfx.gd` | Makes and plays the sounds. |

## Tuning

| What to change | Where |
| --- | --- |
| How fast, how far and how long a movement must be to count, visibility and gap limits, and every number in the written rules | `RULES` in `tracker/detector.py` |
| When the model rejects a movement (0.3) or sends it unnamed (0.55) | `PunchModel.predict` in `tracker/learner.py` |
| How the personal threshold and full-power speed are set from examples | The end of `train` in `tracker/training.py` |
| Recording speed limit, quiet time and countdown in training mode | `MIN_SPEED`, `QUIET`, `COUNTDOWN` in `tracker/training.py` |
| Skeleton smoothing | `OneEuro` defaults in `tracker/filters.py`, `FOLLOW_RATE` in `godot/skeleton.gd` |
| Pad timings and which combinations each level uses | `LEVELS` and `COMBOS` in `godot/pad_drill.gd` |
| How far the head must move for a slip | `SLIP_NEEDED` in `godot/pad_drill.gd` |
| Round lengths and prompt times | `ROUND_SECONDS`, `PADS_ROUND_SECONDS` and `_next_prompt` in `godot/main.gd` |
| How the bag reacts to each punch | `hit` and the spring constants in `godot/bag.gd` |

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

## Known limits and what has been tested

### What has been tested

`test_detector.py` has 20 checks and `test_training.py` has 4. All pass. They use made-up movements between fixed arm positions, not real people. The detector checks cover a still body, the six punches, a southpaw swap, a double jab, a three-punch combination, seven kinds of movement that must not count (dropping a hand, moving it to the side, raising an arm, scratching the head, pulling the hand back, a slow reach, the whole body moving), a hand that is hidden and reappears elsewhere, and frame rates of 20 and 60 a second. The training check has a simulated person follow a whole session with random variation and shaky tracking, trains on the result, and then tests on new simulated punches. In the current run cross-validation gives 98% on 260 simulated examples, 119 of 120 new punches are named correctly, and 120 movements that are not punches give 0 false punches. Simulated data is far cleaner than a real person, so this shows that the recording, labelling and training code works and nothing more.

On a real video of a person jumping without punching, the first version of the detector gave 11 false punches and the current one gives 0. This is the only result on real footage of the written rules, and it contains no punches.

One real training session has been recorded, by the project's owner. It was made before the flat-picture features existed, with a laptop camera placed low and tilted up. It scored 78% in cross-validation. The jabs and uppercuts both measured as roughly 90% upward movement with the elbow near 87 degrees. That finding is what led to the flat-picture features and to the advice to put the camera at chest height, level, and 30 to 45 degrees to one side.

The game was run in Godot 4.4.1 against the fake sender, with full rounds of Hands, Techniques and Pads, and no script errors. The punches in those rounds came from the fake sender and a test script, not from a person.

### What has not been tested

No session has been recorded since the flat-picture features were added, so there is no real accuracy figure for the current method. The number that `collect.py` prints after the next session will be the first.

The written rules have not been measured on real punches at all.

Slip detection has been exercised with the arrow keys. No results have been recorded for slipping with a real head in front of a camera.

Not tested: other people, seated or disabled players, Windows, and more than one player.

### Limits

- The model learns one person in one camera position. Another player, or the same player after the camera has moved, needs new examples.
- Depth is the least accurate measurement from a single webcam. The written rules depend on it for straights and uppercuts. The flat-picture features were added to reduce that dependence in the trained model, and they are unproven on real data.
- The player has to face roughly towards the camera. Standing fully side on hides one arm, and a hidden arm is not tracked.
- Only punches are recognised. Kicks, knees and elbows are not implemented.
- One player only. The tracker asks the body model for one person and always sends `player_id` 0.
- Intensity comes from wrist speed alone. With the written rules it is relative to the threshold, not to the player.
- Pad mode and the keyboard punch keys assume an orthodox stance. A southpaw can use the tracker with `--stance southpaw` in the bag modes, but in Pads the game expects lead-hand punches from the left hand.
