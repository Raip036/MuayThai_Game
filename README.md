# Muay Thai Simulator prototype, version 2

A webcam tracks your body, names each punch you throw (jab, cross, hook, uppercut) and sends it to a Godot game with a heavy bag.

```
webcam -> tracker/tracker.py (MediaPipe + punch classifier) -> WebSocket ws://127.0.0.1:8765 -> godot/ (the game)
```

The WebSocket link and event fields follow the MultiPlay group's plan, so the game can later
connect to the group's server by changing `URL` in `godot/pose_receiver.gd`.

## What changed from version 1

| Problem in version 1 | What version 2 does |
| --- | --- |
| Dropping a hand or moving it elsewhere counted as a punch, and real punches were sometimes lost | A punch is now a whole movement with a start and an end. Its direction is checked. Down, backwards, out to the side, and back to your guard are all rejected. |
| No punch types | Each punch is named jab, cross, hook or uppercut from its 3D direction and what the elbow did. |
| Skeleton was shaky and behind your movement | More accurate body model, camera read on its own thread at up to 60 frames a second, a filter that removes shake without adding lag, and the game moves the figure every screen frame. |
| Only 13 points drawn | All 33 points are sent. The figure has a head, hands, feet and a filled torso. |
| Bag was a rectangle with a fixed animation | The bag swings with real pendulum physics. Each punch type moves it differently. |
| Plain labels | New screen with modes, score, combo, punch counts and recent punches. |

## What is in here

| Path | What it does |
| --- | --- |
| `tracker/tracker.py` | Reads the webcam, finds your body, names punches, sends everything to the game. Shows a camera window. Logs every movement to `tracker/logs/`. |
| `tracker/detector.py` | The punch rules. All the numbers that decide things are in `RULES` at the top. |
| `tracker/collect.py` | Training mode. Asks for each punch, records your examples, trains the model. |
| `tracker/train.py` | Retrains from the saved examples and prints the accuracy. `--reset` deletes them. |
| `tracker/training.py`, `tracker/learner.py` | The code behind training mode and the model itself. |
| `tracker/filters.py` | The smoothing filter for the skeleton. |
| `tracker/events.py` | The WebSocket server the game connects to. |
| `tracker/fake_sender.py` | Sends a fake figure and fake punches, for working on the game without a camera. |
| `tracker/test_detector.py`, `tracker/test_training.py` | Checks for the punch rules and for training mode, using made-up movements. |
| `tracker/download_model.py` | Downloads body models if they are missing. |
| `godot/` | The Godot 4 project. `main.gd` is the rules, `skeleton.gd` draws you, `bag.gd` is the bag, `hud.gd` is the rest of the screen. For pad mode: `pad_drill.gd` is the rules, `trainer.gd` draws the padman, `sfx.gd` makes the sounds. |

## Setup (once)

1. Install Godot 4 (standard build, 4.3 or newer) and Python 3.10 to 3.12.
2. In a terminal, inside the `tracker` folder:
   ```
   pip install -r requirements.txt
   python test_detector.py
   ```
   The second line should finish with "All 20 tests passed". `python test_training.py` checks training mode and takes about a minute.
3. Two body models are included (`full` and `lite`). No download is needed.

## Run it

1. In a terminal, inside the `tracker` folder: `python tracker.py`
   If you fight southpaw: `python tracker.py --stance southpaw`
2. Open Godot, choose Import, select `godot/project.godot`, and press F5.
3. The game shows "Tracker" with a green dot and a frame rate at the top right.
4. Stand back until your head and hips are in the camera picture, and face the camera.
5. The game opens in FREE BAG mode. Throw punches and watch what it calls them.

You can start either program first. The game keeps retrying until the tracker is running.

## Training mode: teach it your punches

Out of the box the tracker uses rules I wrote by hand. Training mode replaces them with a model learned from your own punches, in your own room, with your own camera position. It takes about five minutes.

1. Close the tracker if it is running. In the `tracker` folder run:
   ```
   python collect.py
   ```
   Add `--stance southpaw` if that is how you fight.
2. A camera window opens and asks for one punch type at a time, 15 of each: jab, cross, lead hook, rear hook, lead uppercut, rear uppercut. Throw one, come back to guard, wait for "Got it", throw the next. Throw them the way you really throw them, at different speeds.
3. The last step is 45 seconds of NOT punching: drop your hands, move around, scratch your head, wave. Do not skip it. Without it the model thinks every movement is a punch.
4. It then trains and prints how accurate it is on examples it did not train on, with a table of which punches it confuses.
5. Run `python tracker.py` as normal. It finds the model by itself and says "Using your trained model".

| Key in the training window | Use |
| --- | --- |
| `u` | Undo the last one, if you threw the wrong punch |
| `n` | Skip to the next punch type |
| `q` | Finish early. What you recorded is still saved. |

Every session adds to the same file, so the model improves each time. Useful commands:

| Command | Use |
| --- | --- |
| `python collect.py --reps 25` | More examples of each punch |
| `python collect.py --only "lead uppercut,rear uppercut,none"` | Record only the ones it gets wrong |
| `python train.py` | Retrain and print the accuracy again |
| `python train.py --reset` | Delete all examples and the model and start again |
| `python tracker.py --rules` | Ignore the model and use the written rules |

Rules for good examples:
- Keep the camera where it will be when you play. If you move it, record again.
- If you put the camera a little to one side (about 30 degrees), straights are easier to tell apart, because less of the punch is pure depth. Train and play at the same angle.
- If one punch type is often wrong in the table, record 20 more of just that type with `--only`.

Training also sets two personal numbers: the minimum speed that counts as a punch, set just under your slowest examples, and the speed that scores full intensity, set from your hardest ones.

Examples are saved in `tracker/training/examples_v2.csv` and the model in `punch_model_v2.json`. Files without `_v2` are from before the flat-picture measurements were added and are no longer used, so anything recorded before that update has to be recorded again.

How the model works: each finished hand movement is described by 21 numbers. Fifteen come from the 3D estimate (direction, distance, elbow angles at the start and end, where the hand finished, speed, duration). Six come from the flat camera picture and do not depend on depth, which is what a single webcam measures worst: how the wrist moved across the picture, and the forearm as an arrow from elbow to wrist. At the end of a straight the forearm points at the camera, so it looks short. At the end of an uppercut it points up. At the end of a hook it points across. A softmax regression, the simplest classifier that gives a probability for each class, sorts it into straight, hook, uppercut or not a punch. It is written in plain numpy in `learner.py`.

### Game modes (Tab changes mode)

| Mode | What it does |
| --- | --- |
| FREE BAG | No prompts and no timer. Every punch is named and counted. Use this first, to see whether the tracker names your punches correctly. Space resets the counts. |
| HANDS | The screen calls LEFT or RIGHT. Space starts a 30 second round. |
| TECHNIQUES | The screen calls JAB, CROSS, LEAD HOOK, REAR HOOK, LEAD UPPERCUT or REAR UPPERCUT. Space starts a 30 second round. |
| PADS | A trainer holds focus mitts, calls combinations and throws shots for you to slip. Space starts a 60 second round. |

### Pad mode

The bag is replaced by a trainer in close-up holding two mitts. Your figure stays on the left.

1. The trainer calls a combination in a speech bubble, for example "Jab, cross, lead hook!". The same combination is shown as chips at the top right.
2. He holds up one mitt at a time. As in real pad work your punches go across: the jab, lead hook and lead uppercut go to his left mitt (right of the screen), and the cross and other rear-hand punches go to his right mitt (left of the screen). The ring around the mitt is the colour of the hand to throw (yellow left, blue right). A mitt square on is a straight, turned side on is a hook, held low and face down is an uppercut.
3. Each punch that lands plays a pad sound and knocks the mitt back. Finish the combination and he comments ("Good shot!", "That's power!").
4. When he shouts "SLIP LEFT!" or "SLIP RIGHT!", a mitt swings at your head from the other side. On your figure a red ring closes in on where your head was, and a green circle and arrow show where to put it. Move your head that way before the ring arrives. If you do not, or you go the wrong way, the screen flashes red and he tells you. The counter that follows is usually the cross after a slip right and the lead hook after a slip left.
5. A failed combination is called again.

How it is judged:

| Thing | Rule |
| --- | --- |
| Strike | The correct hand must throw it. If the tracker names the punch type you were asked for, it is clean (2 or 3 points by power). If the hand is right but the type is different, it still lands but counts as sloppy (1 point) and the trainer says so. |
| Wrong hand, or slower than 2.5 seconds | The combination fails. |
| Slip | Your head (middle of the ears, or the nose) must move at least 0.28 shoulder widths from where it normally is, to the side that was called, when the shot arrives. If you slip with your hands down he tells you to get them up. |
| Difficulty | Keys 1, 2 and 3 choose easy, medium or hard before the round. Each level sets how long you get for each strike (3.0, 2.2, 1.5 seconds), how fast the shot to slip arrives (1.4, 1.0, 0.7 seconds), the rest between combinations, and which combinations are used. Within a level it starts with the shorter ones and unlocks longer ones as you complete them. |

The difficulty levels and the list of combinations are at the top of `godot/pad_drill.gd`. The lines the trainer says are there too.

Testing pad mode without a camera: punch keys as above, and hold the left or right arrow key to slip.

Sounds are made in code by `godot/sfx.gd`, so there are no sound files. The trainer does not speak aloud yet. His calls are text in the bubble.

### Without a camera

Press these keys in the game window: Q jab, W cross, A lead hook, S rear hook, Z lead uppercut, X rear uppercut.

Or run `python fake_sender.py` instead of the tracker. It shows a figure in the game and takes commands (`j`, `c`, `lh`, `rh`, `lu`, `ru`). `python fake_sender.py --auto` throws random punches by itself.

### Tracker options

| Command | Use |
| --- | --- |
| `python tracker.py --stance southpaw` | Right hand in front. Decides which hand's straight punch is the jab. |
| `python tracker.py --model lite` | Faster, less accurate model. Use this if the frame rate in the camera window is under 25. |
| `python tracker.py --model heavy` | Most accurate, needs a strong computer. Run `python download_model.py heavy` first. |
| `python tracker.py --threshold 5.5` | Make punches harder to trigger (default 4.5). |
| `python tracker.py --camera 1` | Use a different camera. |
| `python tracker.py --rules --angle 30` | Rules only: tell them the camera is 30 degrees to your left (negative for right). Not needed with a trained model. |
| `python tracker.py --fps 30` | Ask the camera for 30 frames a second instead of 60. |
| `python tracker.py --video clip.mp4` | Run on a recorded video instead of the webcam. |

In the camera window: `+` and `-` change the threshold, `s` swaps stance, `q` quits.
The two bars show each wrist's speed and the white line is the threshold.

## How a punch is named (written rules, used until you train a model)

Each wrist is tracked in 3D relative to the middle of your shoulders, in shoulder widths. That makes it independent of how far you stand from the camera, and moving your whole body does not count.

A movement starts when the wrist speeds up. It is judged the moment the wrist starts to slow, which is about when the arm reaches full length, so the hit registers at impact and not after the hand has come back. Then:

| Result | Rule |
| --- | --- |
| Straight | The hand went towards the camera and the arm ended nearly straight. From the lead hand it is a jab, from the rear hand a cross. |
| Hook | The hand went across the body to about the centre line, with the elbow still bent. |
| Uppercut | The hand went up, with the elbow still bent, and finished well in front of the shoulders. |
| Rejected | Too slow, too short, downward (hand dropped), backward (hand pulled back), outward (hand moved to the side), or it ended where that hand normally rests (back to guard). |

If a fast forward or inward movement fits none of the three types, it is sent as an unnamed punch.

## Testing checklist

Do this in FREE BAG mode and write down the results. They are your first evaluation data.

1. **Each punch type.** Throw 20 of each: jab, cross, lead hook, rear hook, lead uppercut, rear uppercut. For each, count how many were named correctly, named wrongly, and missed.
2. **Things that are not punches.** Drop your hands and bring them back up. Scratch your head. Wave. Reach to the side. Fix your hair. Do each 10 times and count any punches.
3. **Moving.** Bounce and step around in your stance for 30 seconds without punching. Count punches.
4. **Distance.** Repeat test 1 for jab and cross at about 1.5 m and 3 m.
5. **Seated.** Repeat tests 1 and 2 sitting on a chair.
6. **Combinations.** Jab cross, jab cross hook, double jab. Check each punch in the combination registers.
7. **Rounds.** Play three TECHNIQUES rounds and note accuracy and reaction time.

### Tuning from the log

Every fast movement is saved in `tracker/logs/`, including the rejected ones, with the reason and the measurements (travel, inward, up, forward, elbow angles, peak speed). After a session, open the newest file:

| What you see | What to change in `RULES` in `detector.py` |
| --- | --- |
| Real punches rejected as `slow` | Lower `threshold` |
| Real punches rejected as `short` | Lower `min_travel` |
| Uppercuts rejected as `return` or `raise` | Lower `uppercut_reach` |
| Raising your hands counted as an uppercut | Raise `uppercut_reach` |
| Hooks sent as unnamed punches | Lower `hook_cross` (for example -0.3) |
| Jabs named as hooks or unnamed | Lower `straight_elbow` and `min_extension` |
| Too many false punches | Raise `threshold` |

If you send me a log file with a note of what you actually threw, the numbers can be set from your data instead of guessed.

## Known limits

- Neither the written rules nor training mode have been tested on real punches, because I had no punching footage. The accuracy that `collect.py` prints after your session is the first real measurement.
- The model learns one person in one camera position. For other players it will need their examples too, which is something to plan for in the project.
- Depth (towards the camera) is the least accurate thing a single webcam measures, and straights and uppercuts both rely on it. Hooks rely on it least.
- You need to face the camera. Standing side on hides one arm.
- No kicks, knees or elbows yet, and one player only.
- Intensity comes from wrist speed, not from each player's calibrated reach.

## What was tested

- The punch rules pass all 20 checks in `test_detector.py`, at 20, 30 and 60 frames a second.
- Training mode passes the 4 checks in `test_training.py`. A simulated person followed a full session with random variation and shaky tracking. The trained model then named 119 of 120 new simulated punches correctly and gave 2 false punches in 120 movements that were not punches. Simulated data is far cleaner than a real person, so treat this as proof the code works and nothing more.
- With random noise of 1 cm added to every point (2 cm in depth), 100 runs of each punch type were all named correctly, and dropping a hand or moving it to the side and back gave no punches in 100 runs each.
- On a real video of a person jumping without punching (from the MultiPlay group chat), version 1 counted 11 false punches. Version 2 counts 0.
- The tracker ran on that real video with MediaPipe 0.10.32 and the `full` model, and the game drew the tracked person correctly.
- The Godot project was imported and run in Godot 4.4.1 with no script errors, a full TECHNIQUES round was played against the fake sender, and the screen was checked from rendered screenshots.
- Pad mode was played through full rounds by a test script that threw the called punches and slipped with the arrow keys, with no script errors, and checked from screenshots. Slipping with a real head in front of a camera has not been tested, and I could not listen to the sounds.
- Not tested by me: a live webcam, Windows or macOS, and real punches.
