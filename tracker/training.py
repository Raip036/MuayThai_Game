"""The logic of training mode: what to ask for, which movement to keep as the example,
where examples are saved, and how the model is trained from them.

collect.py runs this with the camera. train.py retrains from the saved examples.
record.py and recordings.py use the same plan of punches and the same pick_punch rule.

The plan has two parts. PLAN is the six basic punches and is what a session asks for
unless told otherwise. EXTRA_PLAN is the shovel hook, overhand and hammer fist, added with
--extra.
"""

import csv
import json
import math
import os
import time

import numpy as np

import learner
from detector import going_away
import paths
from learner import CLASSES, RAW

FOLDER = paths.TRAINING
EXAMPLES_PATH = os.path.join(FOLDER, "examples_v6.csv")
COLUMNS = ["session", "label", "prompt", "hand", "lead"] + RAW

# Movements slower than this (shoulder widths per second) are ignored while recording.
MIN_SPEED = 3.0
# A repetition is finished when the hand has been quiet for this long (seconds).
QUIET = 0.6
COUNTDOWN = 4.0

#        what you see       class      lead hand?
PLAN = [("JAB", "straight", True), ("CROSS", "straight", False),
        ("LEAD HOOK", "hook", True), ("REAR HOOK", "hook", False),
        ("LEAD UPPERCUT", "uppercut", True), ("REAR UPPERCUT", "uppercut", False)]
# The extra punches, asked for after the six above when a session is started with --extra.
EXTRA_PLAN = [("LEAD SHOVEL HOOK", "shovel", True), ("REAR SHOVEL HOOK", "shovel", False),
              ("REAR OVERHAND", "overhand", False), ("REAR HAMMER FIST", "hammer", False)]
# One line shown with an extra punch, saying how to throw it.
CUES = {"shovel": "up and in, to the body",
        "overhand": "over the top, to head height",
        "hammer": "from above the head, down to chin height"}
# Things that are not punches. The model has to see these too, or it will call everything a punch.
NOT_PUNCHES = ["Drop your hands, then bring them back up", "Bounce and move around in your stance",
               "Scratch your head, fix your hair", "Reach out to the side and wave",
               "Move your guard around, feint, but do not punch"]
# Two more for a session with the extra punches. An overhand and a hammer fist come down
# from above, so the model must also see hands coming down from above that are not punches.
EXTRA_NOT_PUNCHES = ["Raise both hands overhead, then drop them", "Reach down to the floor and stand up"]
# How long each not-punching prompt is shown for, when --free is not given (seconds).
FREE_EACH = 9.0

# The least a movement must measure to be taken as the punch (see pick_punch). The hook
# and the uppercut are measured in 3D shoulder widths, the others in picture shoulder widths.
LEAST = {"straight": 0.15, "hook": 0.3, "uppercut": 0.3, "shovel": 0.3, "overhand": 0.3, "hammer": 0.4}
# An overhand must also come down by at least this much, so that the hand going up and
# across before the punch is not taken for it.
OVERHAND_DROP = 0.1


def punch_names():
    """Every name --only understands, in lower case: the ten punches and "none"."""
    return [name.lower() for name, _, _ in PLAN + EXTRA_PLAN] + ["none"]


def wants_extra(only):
    """True when a list given to --only names one of the extra punches."""
    return bool(only) and any(name.lower() in only for name, _, _ in EXTRA_PLAN)


def plan_steps(stance, reps, only=None, extra=False):
    """The punch steps of a session, in order. extra adds the extra punches after the six
    basic ones. only (a list of lower case names) keeps just those, and may name an extra
    punch without extra being set."""
    lead_hand = "left" if stance == "orthodox" else "right"
    rear_hand = "right" if stance == "orthodox" else "left"
    plan = PLAN + EXTRA_PLAN if extra or wants_extra(only) else PLAN
    steps = []
    for name, label, lead in plan:
        if only and name.lower() not in only:
            continue
        steps.append({"kind": "punch", "name": name, "label": label, "lead": lead,
                      "hand": lead_hand if lead else rear_hand, "reps": reps, "cue": CUES.get(label, "")})
    return steps


def free_step(free_seconds, only=None, extra=False):
    """The not-punching step that ends a session, or None if there is none. free_seconds
    None means the usual length: FREE_EACH seconds for each prompt, which is 45 seconds
    for the five basic prompts and 63 with the two extra ones."""
    prompts = NOT_PUNCHES + EXTRA_NOT_PUNCHES if extra or wants_extra(only) else NOT_PUNCHES
    if free_seconds is None:
        free_seconds = FREE_EACH * len(prompts)
    if free_seconds <= 0 or (only and "none" not in only):
        return None
    return {"kind": "none", "name": "NOT PUNCHES", "seconds": free_seconds, "prompts": prompts}


def free_prompt(step, elapsed):
    """Which not-punching prompt to show this many seconds into the step."""
    prompts = step["prompts"]
    return prompts[min(int(elapsed / step["seconds"] * len(prompts)), len(prompts) - 1)]


def away_from_target(stroke):
    """True for movements that cannot be the punch itself: down, backwards or out to the side.
    These are the wind-up before a punch and the hand coming back after it."""
    return going_away(stroke["inward"], stroke["up"], stroke["forward"])


def fall(stroke):
    """How far the wrist came down in the flat picture, from the highest point it reached
    during the movement to where the movement ended. Never negative. (As everywhere in the
    detector, "ended" means the point furthest from where the movement started.)"""
    return stroke["flat_peak_up"] - stroke["flat_up"]


def top(stroke):
    """The highest point the wrist reached in the flat picture, measured up from the
    shoulder line. Above 0 means it was above the shoulders at the start or on the way."""
    return stroke["flat_up_start"] + stroke["flat_peak_up"]


def pick_punch(strokes, label):
    """Out of the movements in one repetition, which one was the punch?
    A repetition is usually a wind-up, the punch and the return, and the camera does not
    always see the punch as going "forward". So the choice uses something that is true of
    each punch whichever way the camera sees it go:
      straight   the movement that takes the wrist furthest away from its own shoulder
                 in the picture (the hand leaving the guard)
      hook       the movement that goes furthest across the body
      uppercut   the movement that goes furthest up
      shovel     the movement that goes furthest inward and up together (a 45 degree
                 line in the picture)
      overhand   the movement that comes furthest down and inward together, having been
                 above the shoulder line
      hammer     the movement that comes furthest down, having been above the shoulder line
    Each has a least amount (LEAST). Returns the chosen stroke, or None if nothing in the
    repetition fits. A label that is not in this list is a mistake in the plan and raises
    an error, so a new punch cannot be labelled by another punch's rule without anyone
    noticing.

    The last three are measured in the flat picture, like the straight. "Down" for the
    overhand and the hammer is measured from the highest point of the movement (fall), so
    it does not matter whether the detector saw the hand going up and coming down as one
    movement or as two. If it saw two, the one going up has no fall and the one coming
    down is the punch.

    The straight used to be "the movement where the elbow straightens most". The elbow angle
    comes from the 3D estimate, which is at its worst for an arm pointing at the camera. In
    one real session it picked the hand going out, in the next it picked a small second
    movement after the hand was already out. The two sessions then disagreed about what a
    straight looks like, and a model trained on one could not name the straights of the
    other. The distance from wrist to shoulder is measured in the flat picture, and it
    picked the hand going out in both sessions.

    Its one blind spot: a fist thrown exactly along the line from the shoulder to the lens
    stays over the shoulder in the picture, so the hand going out does not fit and the
    repetition is missed or the wrong movement is taken. If straights keep being missed,
    raise or lower the camera by a hand's width."""
    allowed = list(strokes)
    if label == "straight":
        # In picture shoulder widths. In guard the wrist sits about 0.1 from its shoulder.
        measure = lambda s: s["reach_end"] - s["reach_start"]
    elif label == "hook":
        measure = lambda s: s["inward"]
    elif label == "uppercut":
        measure = lambda s: s["up"]
    elif label == "shovel":
        measure = lambda s: (s["flat_inward"] + s["flat_up"]) / math.sqrt(2.0)
    elif label == "overhand":
        measure = lambda s: (s["flat_inward"] + fall(s)) / math.sqrt(2.0)
        allowed = [s for s in strokes if top(s) > 0.0 and fall(s) >= OVERHAND_DROP]
    elif label == "hammer":
        measure = fall
        allowed = [s for s in strokes if top(s) > 0.0]
    else:
        raise ValueError(f"pick_punch has no rule for the label '{label}'. It knows: {', '.join(LEAST)}.")
    fits = [s for s in allowed if measure(s) >= LEAST[label]]
    return max(fits, key=measure) if fits else None


class CollectSession:
    """Walks through the plan. Feed it the detector's finished movements with update()."""

    def __init__(self, stance="orthodox", reps=15, free_seconds=45.0, only=None, start=0.0, extra=False):
        """extra: also ask for the extra punches (EXTRA_PLAN) and the extra not-punching prompts."""
        self.session_id = time.strftime("%Y%m%d_%H%M%S")
        self.steps = plan_steps(stance, reps, only, extra)
        free = free_step(free_seconds, only, extra)
        if free is not None:
            self.steps.append(free)
        for step in self.steps:
            step["done"] = 0
        self.index = 0
        self.examples = []  # rows to save; each has a "rep" number so the last one can be undone
        self.rep_counter = 0
        self.window = []
        self.window_last = 0.0
        self.flash = ("", 0.0, True)  # message, time shown, good or bad
        self.phase_start = start
        self.finished = not self.steps

    @property
    def step(self):
        return None if self.finished else self.steps[self.index]

    def in_countdown(self, t):
        return t - self.phase_start < COUNTDOWN

    def _row(self, stroke, label, prompt):
        row = {"session": self.session_id, "label": label, "prompt": prompt,
               "hand": stroke["hand"], "lead": int(stroke["lead"]), "rep": self.rep_counter}
        row.update({k: round(float(stroke[k]), 4) for k in RAW})
        return row

    def _next_step(self, t):
        self.window = []
        self.index += 1
        self.phase_start = t
        if self.index >= len(self.steps):
            self.finished = True

    def update(self, strokes, t):
        step = self.step
        if step is None or self.in_countdown(t):
            return
        strokes = [s for s in strokes if s["peak_speed"] >= MIN_SPEED]

        if step["kind"] == "none":
            for s in strokes:
                self.rep_counter += 1
                self.examples.append(self._row(s, "none", "not a punch"))
                step["done"] += 1
            if t - self.phase_start - COUNTDOWN >= step["seconds"]:
                self._next_step(t)
            return

        # A punch step. Only the hand being asked for is looked at, so a stray movement of
        # the other hand cannot be saved with the wrong label.
        for s in strokes:
            if s["hand"] == step["hand"]:
                self.window.append(s)
                self.window_last = t
        if self.window and t - self.window_last > QUIET:
            self._close_repetition(step, t)

    def _close_repetition(self, step, t):
        # One repetition is usually three movements: a small wind-up, the punch, the return.
        # pick_punch chooses the punch. The others are saved as "none", which teaches the
        # model that winding up and pulling the hand back are not punches.
        punch = pick_punch(self.window, step["label"])
        if punch is None:
            self.flash = ("Missed that one, throw it again", t, False)
            self.window = []
            return
        self.rep_counter += 1
        for s in self.window:
            label = step["label"] if s is punch else "none"
            self.examples.append(self._row(s, label, step["name"].lower()))
        self.window = []
        step["done"] += 1
        self.flash = ("Got it", t, True)
        if step["done"] >= step["reps"]:
            self._next_step(t)

    def undo(self, t):
        """Removes the last repetition (use it when you threw the wrong punch)."""
        if not self.examples or self.finished:
            return
        last = self.examples[-1]["rep"]
        prompt = self.examples[-1]["prompt"]
        step = self.step
        if step["done"] == 0 or (step["kind"] == "punch" and prompt != step["name"].lower()):
            return  # only undo within the current step
        self.examples = [e for e in self.examples if e["rep"] != last]
        step["done"] -= 1
        self.flash = ("Removed the last one", t, False)

    def skip(self, t):
        if not self.finished:
            self._next_step(t)

    def view(self, t):
        """What to show on screen right now."""
        if self.finished:
            return {"title": "DONE", "line": "Saving and training...", "progress": 1.0, "count": ""}
        step = self.step
        hand = "" if step["kind"] == "none" else f"{step['hand']} hand"
        if self.in_countdown(t):
            left = int(COUNTDOWN - (t - self.phase_start)) + 1
            return {"title": f"NEXT: {step['name']}", "line": f"{hand}   starting in {left}".strip(),
                    "progress": 0.0, "count": ""}
        if step["kind"] == "none":
            elapsed = t - self.phase_start - COUNTDOWN
            return {"title": "DO NOT PUNCH", "line": free_prompt(step, elapsed),
                    "progress": elapsed / step["seconds"], "count": f"{int(step['seconds'] - elapsed)} s left"}
        # An extra punch shows how to throw it in place of the usual reminder.
        reminder = step["cue"].capitalize() if step["cue"] else "Back to guard after each one"
        return {"title": step["name"], "line": f"{hand}. {reminder}.",
                "progress": step["done"] / step["reps"], "count": f"{step['done']} of {step['reps']}"}

    def save(self, path=EXAMPLES_PATH):
        """Adds this session's examples to the file. Returns how many were added."""
        if not self.examples:
            return 0
        os.makedirs(os.path.dirname(path), exist_ok=True)
        new_file = not os.path.exists(path)
        with open(path, "a", newline="") as f:
            writer = csv.DictWriter(f, fieldnames=COLUMNS, extrasaction="ignore")
            if new_file:
                writer.writeheader()
            writer.writerows(self.examples)
        return len(self.examples)


def load_examples(path=EXAMPLES_PATH):
    if not os.path.exists(path):
        return []
    with open(path, newline="") as f:
        return list(csv.DictReader(f))


def train(rows, save_to=learner.MODEL_PATH, info=None):
    """Trains the model from example rows. Returns (model data or None, report as text).
    The model gets the four basic classes, plus each extra class (shovel, overhand, hammer)
    that has at least 5 examples. Rows without any of an extra class therefore train
    exactly the model they always did."""
    rows = [r for r in rows if r["label"] in CLASSES]
    held = sum(r["label"] in learner.HELD_BACK for r in rows)
    # Held-back punches are still recorded and kept, but taught as "none" (see learner.py).
    rows = [dict(r, label="none") if r["label"] in learner.HELD_BACK else r for r in rows]
    counts = {c: sum(r["label"] == c for r in rows) for c in CLASSES}
    classes = learner.model_classes(counts, least=5)
    lines = ["Examples:  " + "   ".join(f"{c} {counts[c]}" for c in CLASSES if c in classes or counts[c])]
    if held:
        lines.append(f"Held back for now: {', '.join(learner.HELD_BACK)} ({held} examples, trained as "
                     "'none'). See HELD_BACK in learner.py.")
    usable = [c for c in classes if counts[c] >= 5]
    if len(usable) < 2 or counts["none"] < 5:
        lines.append("Not enough to train yet. Need at least 5 examples of 'none' and of one punch type.")
        return None, "\n".join(lines)
    for c in CLASSES:
        if c not in classes and counts[c]:
            lines.append(f"Left out: '{c}' has only {counts[c]} examples and needs at least 5.")
    for c in classes:
        if counts[c] < 10:
            lines.append(f"Warning: only {counts[c]} examples of '{c}'. Aim for 20 or more.")
    rows = [r for r in rows if r["label"] in classes]
    counts = {c: counts[c] for c in classes}

    # A model without the extra classes does not look at the two height features.
    X = np.array([learner.features(r) for r in rows])[:, :learner.feature_count(classes)]
    y = np.array([classes.index(r["label"]) for r in rows])

    # How good is it? Test on examples the model was not trained on.
    truth, guess = learner.cross_validate(X, y, len(classes))
    accuracy = float((truth == guess).mean())
    lines.append(f"Accuracy on examples it had not seen: {accuracy * 100:.0f}%  ({len(rows)} examples, 5 rounds)")
    lines.append("")
    lines.append("Rows = what you threw, columns = what the model said")
    lines.append(" " * 11 + "".join(f"{c:>10}" for c in classes))
    for i, c in enumerate(classes):
        lines.append(f"{c:>10} " + "".join(f"{int(((truth == i) & (guess == j)).sum()):>10}" for j in range(len(classes))))

    mean, std = learner.scale(X)
    W, b = learner.fit((X - mean) / std, y, len(classes))
    speeds = np.array([float(r["peak_speed"]) for r in rows if r["label"] != "none"])
    data = {
        "classes": classes, "mean": mean.tolist(), "std": std.tolist(), "W": W.tolist(), "b": b.tolist(),
        # Your own speeds: a punch at your 90th percentile scores full intensity, and the
        # minimum speed for a punch is set a little under your slowest punches.
        "speed_ref": float(np.percentile(speeds, 90)),
        "threshold": float(np.clip(0.6 * np.percentile(speeds, 10), MIN_SPEED, 6.0)),
        "info": {"trained": time.strftime("%Y-%m-%d %H:%M"), "examples": counts, "accuracy": round(accuracy, 3)},
    }
    data["info"].update(info or {})
    if save_to:
        os.makedirs(os.path.dirname(save_to), exist_ok=True)
        with open(save_to, "w") as f:
            json.dump(data, f)
        lines.append("")
        lines.append(f"Model saved. Punch speed threshold {data['threshold']:.1f}, full power at {data['speed_ref']:.1f}.")
    return data, "\n".join(lines)
