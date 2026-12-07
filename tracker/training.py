"""The logic of training mode: what to ask for, which movement to keep as the example,
where examples are saved, and how the model is trained from them.

collect.py runs this with the camera. train.py retrains from the saved examples.
"""

import csv
import json
import os
import time

import numpy as np

import learner
from detector import going_away
from learner import CLASSES, RAW

HERE = os.path.dirname(os.path.abspath(__file__))
FOLDER = os.path.join(HERE, "training")
EXAMPLES_PATH = os.path.join(FOLDER, "examples_v5.csv")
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
# Things that are not punches. The model has to see these too, or it will call everything a punch.
NOT_PUNCHES = ["Drop your hands, then bring them back up", "Bounce and move around in your stance",
               "Scratch your head, fix your hair", "Reach out to the side and wave",
               "Move your guard around, feint, but do not punch"]


def away_from_target(stroke):
    """True for movements that cannot be the punch itself: down, backwards or out to the side.
    These are the wind-up before a punch and the hand coming back after it."""
    return going_away(stroke["inward"], stroke["up"], stroke["forward"])


def pick_punch(strokes, label):
    """Out of the movements in one repetition, which one was the punch?
    A repetition is usually a wind-up, the punch and the return, and the camera does not
    always see the punch as going "forward". So the choice uses something that is true of
    each punch whichever way the camera sees it go:
      straight   the movement that takes the wrist furthest away from its own shoulder
                 in the picture (the hand leaving the guard)
      hook       the movement that goes furthest across the body
      uppercut   the movement that goes furthest up
    Returns the chosen stroke, or None if nothing in the repetition fits.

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
    if label == "straight":
        # In picture shoulder widths. In guard the wrist sits about 0.1 from its shoulder.
        measure, least = (lambda s: s["reach_end"] - s["reach_start"]), 0.15
    elif label == "hook":
        measure, least = (lambda s: s["inward"]), 0.3
    else:
        measure, least = (lambda s: s["up"]), 0.3
    fits = [s for s in strokes if measure(s) >= least]
    return max(fits, key=measure) if fits else None


class CollectSession:
    """Walks through the plan. Feed it the detector's finished movements with update()."""

    def __init__(self, stance="orthodox", reps=15, free_seconds=45.0, only=None, start=0.0):
        lead_hand = "left" if stance == "orthodox" else "right"
        rear_hand = "right" if stance == "orthodox" else "left"
        self.session_id = time.strftime("%Y%m%d_%H%M%S")
        self.steps = []
        for name, label, lead in PLAN:
            if only and name.lower() not in only:
                continue
            self.steps.append({"kind": "punch", "name": name, "label": label, "lead": lead,
                               "hand": lead_hand if lead else rear_hand, "reps": reps, "done": 0})
        if free_seconds > 0 and (not only or "none" in only):
            self.steps.append({"kind": "none", "name": "NOT PUNCHES", "seconds": free_seconds, "done": 0})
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
            slot = min(int(elapsed / step["seconds"] * len(NOT_PUNCHES)), len(NOT_PUNCHES) - 1)
            return {"title": "DO NOT PUNCH", "line": NOT_PUNCHES[slot],
                    "progress": elapsed / step["seconds"], "count": f"{int(step['seconds'] - elapsed)} s left"}
        return {"title": step["name"], "line": f"{hand}. Back to guard after each one.",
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
    """Trains the model from example rows. Returns (model data or None, report as text)."""
    rows = [r for r in rows if r["label"] in CLASSES]
    counts = {c: sum(r["label"] == c for r in rows) for c in CLASSES}
    lines = ["Examples:  " + "   ".join(f"{c} {counts[c]}" for c in CLASSES)]
    usable = [c for c in CLASSES if counts[c] >= 5]
    if len(usable) < 2 or counts["none"] < 5:
        lines.append("Not enough to train yet. Need at least 5 examples of 'none' and of one punch type.")
        return None, "\n".join(lines)
    for c in CLASSES:
        if counts[c] < 10:
            lines.append(f"Warning: only {counts[c]} examples of '{c}'. Aim for 20 or more.")

    X = np.array([learner.features(r) for r in rows])
    y = np.array([CLASSES.index(r["label"]) for r in rows])

    # How good is it? Test on examples the model was not trained on.
    truth, guess = learner.cross_validate(X, y, len(CLASSES))
    accuracy = float((truth == guess).mean())
    lines.append(f"Accuracy on examples it had not seen: {accuracy * 100:.0f}%  ({len(rows)} examples, 5 rounds)")
    lines.append("")
    lines.append("Rows = what you threw, columns = what the model said")
    lines.append(" " * 11 + "".join(f"{c:>10}" for c in CLASSES))
    for i, c in enumerate(CLASSES):
        lines.append(f"{c:>10} " + "".join(f"{int(((truth == i) & (guess == j)).sum()):>10}" for j in range(len(CLASSES))))

    mean, std = learner.scale(X)
    W, b = learner.fit((X - mean) / std, y, len(CLASSES))
    speeds = np.array([float(r["peak_speed"]) for r in rows if r["label"] != "none"])
    data = {
        "classes": CLASSES, "mean": mean.tolist(), "std": std.tolist(), "W": W.tolist(), "b": b.tolist(),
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
