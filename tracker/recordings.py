"""Recordings: a saved session of raw body points with labels, and the tools to replay it.

Why this exists. Testing by punching live and watching the screen cannot be compared from
one day to the next. A recording is a fixed set of your own punches. Any version of the
detector can be run over it again and scored, so "is it better now?" becomes a number.

A recording holds every frame's 33 body points (the flat picture and the 3D estimate) with
its time, plus a list of windows. A window says what you were asked to do in a stretch of
time: "one jab with the left hand between 12.4 s and 14.0 s", or "do not punch". A session
asks for the six basic punches, and with extra=True also for the extra ones (shovel hook,
overhand, hammer fist). Scoring and training work from the windows, so they handle a
recording with or without the extra punches.

record.py makes recordings with the camera. benchmark.py scores them. train.py can also
learn from them. This file is the logic they share.
"""

import glob
import json
import os
import time

import numpy as np

import training
from detector import HANDS, L_SHOULDER, R_SHOULDER, PunchClassifier
from learner import RAW

FOLDER = os.path.join(training.FOLDER, "recordings")

COUNTDOWN = 4.0  # seconds to read the name of the next punch
READY = 0.9  # seconds in guard before each "GO"
GO = 1.6  # seconds to throw the one punch
REP = READY + GO
CHUNK = 5.0  # the "do not punch" part is cut into windows this long
# A punch counts for a window from the start of the "guard up" phase before its GO until the
# window closes. People often throw as soon as they see the name, a moment before GO.
EARLY, LATE = READY, 0.0


class RecordSession:
    """Decides what to ask for at each moment of a recording. Unlike training mode it runs
    on the clock: every repetition has a fixed "GO" window, and you throw exactly one punch
    in it. The window is the label. It does not depend on any detector, which is what makes
    the recording a fair test for all of them."""

    def __init__(self, stance="orthodox", reps=15, free_seconds=45.0, only=None, start=0.0, extra=False):
        """extra: after the six basic punches, also ask for the extra ones (training.EXTRA_PLAN)
        and add the two extra not-punching prompts. free_seconds None means the usual
        length for the prompts in use (see training.free_step)."""
        self.stance = stance
        self.steps = training.plan_steps(stance, reps, only, extra)
        free = training.free_step(free_seconds, only, extra)
        if free is not None:
            self.steps.append(free)
        self.index = 0
        self.step_start = start
        self.windows = []
        self.finished = not self.steps

    @property
    def step(self):
        return None if self.finished else self.steps[self.index]

    def _next_step(self, t):
        self.index += 1
        self.step_start = t
        self.finished = self.index >= len(self.steps)

    def _place(self, t):
        """Where we are in the current step: (phase, repetition number, seconds into it)."""
        elapsed = t - self.step_start - COUNTDOWN
        if elapsed < 0:
            return "intro", 0, elapsed
        if self.step["kind"] == "none":
            return "free", 0, elapsed
        rep = int(elapsed // REP)
        inside = elapsed - rep * REP
        return ("ready" if inside < READY else "go"), rep, inside

    def update(self, t):
        """Call once per frame. Adds a window whenever a new one opens."""
        while not self.finished:
            step = self.step
            phase, rep, _ = self._place(t)
            if phase == "intro":
                return
            begin = self.step_start + COUNTDOWN
            if step["kind"] == "none":
                # Cut into short windows so half can train a model and the other half test it.
                last = int(min(t - begin, step["seconds"] - 1e-6) // CHUNK)
                for chunk in range(last + 1):
                    if not self._has_window(self.index, chunk):
                        start = begin + chunk * CHUNK
                        self.windows.append({"step": self.index, "rep": chunk, "kind": "none", "name": "not a punch",
                                             "start": start, "end": min(start + CHUNK, begin + step["seconds"])})
                if t >= begin + step["seconds"]:
                    self._next_step(t)
                    continue
                return
            if rep >= step["reps"]:
                self._next_step(t)
                continue
            if phase == "go" and not self._has_window(self.index, rep):
                start = begin + rep * REP + READY
                self.windows.append({"step": self.index, "rep": rep, "kind": "punch",
                                     "name": step["name"].lower(), "label": step["label"],
                                     "hand": step["hand"], "lead": step["lead"],
                                     "start": start, "end": start + GO})
            return

    def _has_window(self, step, rep):
        return any(w["step"] == step and w["rep"] == rep for w in self.windows)

    def redo(self, t):
        """Throws away the current step's windows and starts it again."""
        if self.finished:
            return
        self.windows = [w for w in self.windows if w["step"] != self.index]
        self.step_start = t

    def view(self, t):
        """What to show on screen right now. "cue" is one line on how to throw an extra
        punch, and is empty for the six basic ones."""
        if self.finished:
            return {"title": "DONE", "line": "Saving...", "progress": 1.0, "count": "", "go": False, "cue": ""}
        step = self.step
        phase, rep, inside = self._place(t)
        hand = "" if step["kind"] == "none" else f"{step['hand']} hand"
        cue = step.get("cue", "")
        if phase == "intro":
            return {"title": f"NEXT: {step['name']}", "line": f"{hand}   starting in {int(-inside) + 1}".strip(),
                    "progress": 0.0, "count": "", "go": False, "cue": cue}
        if phase == "free":
            return {"title": "DO NOT PUNCH", "line": training.free_prompt(step, inside), "go": False, "cue": "",
                    "progress": inside / step["seconds"], "count": f"{int(step['seconds'] - inside)} s left"}
        count = f"{min(rep + 1, step['reps'])} of {step['reps']}"
        if phase == "ready":
            return {"title": "guard up", "line": f"{step['name'].lower()} next, {hand}",
                    "progress": inside / READY, "count": count, "go": False, "cue": cue}
        return {"title": step["name"], "line": "Throw it once, then back to guard.",
                "progress": 1.0, "count": count, "go": True, "cue": cue}


class Recording:
    def __init__(self, t, world, image, meta, hands=None):
        self.t = np.asarray(t, dtype=float)
        self.world = np.asarray(world, dtype=float)  # frames x 33 x 3, metres
        # frames x 33 x 4: x, y, visibility, picture-based depth (older files have 3 columns)
        self.image = np.asarray(image, dtype=float)
        # frames x 2 x 21 x 2: the hand model's points for the left and right hand, NaN
        # where a hand was not found. None for recordings made before hands were tracked.
        self.hands = None if hands is None else np.asarray(hands, dtype=float)
        self.meta = meta
        self.windows = meta["windows"]
        self.stance = meta.get("stance", "orthodox")
        self.aspect = float(meta.get("aspect", 4.0 / 3.0))
        self.name = meta.get("name", "")

    @property
    def fps(self):
        if len(self.t) < 2:
            return 0.0
        return (len(self.t) - 1) / max(self.t[-1] - self.t[0], 1e-6)

    def save(self, folder=FOLDER):
        os.makedirs(folder, exist_ok=True)
        path = os.path.join(folder, self.name + ".npz")
        extra = {} if self.hands is None else {"hands": self.hands.astype(np.float32)}
        np.savez_compressed(path, t=self.t, world=self.world.astype(np.float32),
                            image=self.image.astype(np.float32), meta=json.dumps(self.meta), **extra)
        return path

    @classmethod
    def load(cls, path):
        with np.load(path, allow_pickle=False) as data:
            meta = json.loads(str(data["meta"]))
            meta["name"] = os.path.splitext(os.path.basename(path))[0]
            hands = data["hands"] if "hands" in data.files else None
            return cls(data["t"], data["world"], data["image"], meta, hands)


def new_name():
    return time.strftime("recording_%Y%m%d_%H%M%S")


def all_paths(folder=FOLDER):
    return sorted(glob.glob(os.path.join(folder, "*.npz")))


def replay(rec, classifier):
    """Runs a recording through a detector as if it were live. Returns (hits, strokes)."""
    classifier.reset()
    classifier.aspect = rec.aspect
    hits, strokes = [], []
    for i in range(len(rec.t)):
        if np.isnan(rec.world[i, 0, 0]):  # no body was found in this frame
            classifier.reset()
            continue
        hands = None if rec.hands is None else rec.hands[i]
        strokes += classifier.update(rec.world[i], rec.image[i], float(rec.t[i]), hands)
        hits += classifier.hits
    return hits, strokes


def _in_window(event_time, window):
    if window["kind"] == "none":
        return window["start"] <= event_time < window["end"]
    return window["start"] - EARLY <= event_time <= window["end"] + LATE


def fastest_moment(rec, window):
    """The time in a window when the punching wrist moved fastest, measured straight from
    the recorded points with no detector involved. It is used as the reference for delay.
    In a punch the wrist is fastest shortly before the arm is fully out."""
    _, _, i_wr = HANDS[window["hand"]]
    inside = np.where((rec.t >= window["start"] - EARLY) & (rec.t <= window["end"] + LATE)
                      & ~np.isnan(rec.world[:, 0, 0]))[0]
    if len(inside) < 4:
        return None
    mid = (rec.world[inside, L_SHOULDER] + rec.world[inside, R_SHOULDER]) / 2.0
    rel = rec.world[inside, i_wr] - mid
    # Average each point with its neighbours so one shaky frame is not picked.
    smooth = (rel[:-2] + rel[1:-1] + rel[2:]) / 3.0
    times = rec.t[inside][1:-1]
    speed = np.linalg.norm(np.diff(smooth, axis=0), axis=1) / np.maximum(np.diff(times), 1e-6)
    return float(times[1:][int(np.argmax(speed))])


def evaluate(rec, classifier, keep=None):
    """Scores a detector on a recording. keep(window) can limit it to some windows.
    Returns a dictionary of counts and delays."""
    hits, strokes = replay(rec, classifier)
    punches = [s for s in strokes if s["accepted"]]
    lead_hand = classifier.lead_hand
    per_name = {}
    hit_delay, name_delay = [], []
    false_punches = false_hits = 0
    free_seconds = 0.0
    for window in rec.windows:
        if keep is not None and not keep(window):
            continue
        in_hits = [h for h in hits if _in_window(h["time"], window)]
        in_punches = [p for p in punches if _in_window(p["time"], window)]
        if window["kind"] == "none":
            false_punches += len(in_punches)
            # A hit that was then named is already counted as a false punch.
            named = {p["id"] for p in in_punches}
            false_hits += sum(h["id"] not in named for h in in_hits)
            free_seconds += window["end"] - window["start"]
            continue

        row = per_name.setdefault(window["name"], {"asked": 0, "hit": 0, "named": 0, "correct": 0,
                                                    "wrong": 0, "missed": 0, "extra": 0, "said": {}})
        row["asked"] += 1
        wanted = window["label"]
        if wanted == "straight":
            wanted = "jab" if window["hand"] == lead_hand else "cross"
        mine = [p for p in in_punches if p["hand"] == window["hand"]]
        my_hits = [h for h in in_hits if h["hand"] == window["hand"]]
        reference = fastest_moment(rec, window)
        if my_hits:
            row["hit"] += 1
            if reference is not None:
                hit_delay.append(my_hits[0]["time"] - reference)
        if mine:
            first = mine[0]
            row["named"] += 1
            row["correct" if first["technique"] == wanted else "wrong"] += 1
            if first["technique"] != wanted:
                row["said"][first["technique"]] = row["said"].get(first["technique"], 0) + 1
            if reference is not None:
                name_delay.append(first["time"] - reference)
        if not mine and not my_hits:
            row["missed"] += 1
        # Anything beyond the one punch asked for: a second report, or the other hand.
        row["extra"] += max(len(in_punches) - (1 if mine else 0), 0)
    return {"per_name": per_name, "hit_delay": hit_delay, "name_delay": name_delay,
            "false_punches": false_punches, "false_hits": false_hits, "free_seconds": free_seconds}


def merge(a, b):
    """Adds two results from evaluate() together."""
    out = {"per_name": {}, "hit_delay": a["hit_delay"] + b["hit_delay"],
           "name_delay": a["name_delay"] + b["name_delay"],
           "false_punches": a["false_punches"] + b["false_punches"],
           "false_hits": a["false_hits"] + b["false_hits"],
           "free_seconds": a["free_seconds"] + b["free_seconds"]}
    for part in (a, b):
        for name, row in part["per_name"].items():
            total = out["per_name"].setdefault(name, {"asked": 0, "hit": 0, "named": 0, "correct": 0,
                                                       "wrong": 0, "missed": 0, "extra": 0, "said": {}})
            for key, value in row.items():
                if key == "said":
                    for technique, n in value.items():
                        total["said"][technique] = total["said"].get(technique, 0) + n
                else:
                    total[key] += value
    return out


def _delay_line(label, delays):
    if not delays:
        return f"{label}: none"
    ms = np.array(delays) * 1000.0
    return (f"{label}: typically {np.median(ms):+.0f} ms, nine in ten within {np.percentile(ms, 90):+.0f} ms "
            f"({len(ms)} punches)")


def report(result):
    """Turns a result from evaluate() into text."""
    lines = [f"{'':16}{'asked':>6}{'early hit':>10}{'named':>7}{'right':>7}{'wrong':>7}{'missed':>8}{'extra':>7}"]
    total = {"asked": 0, "hit": 0, "named": 0, "correct": 0, "wrong": 0, "missed": 0, "extra": 0}
    confusions = []
    for name, row in result["per_name"].items():
        lines.append(f"{name:16}{row['asked']:>6}{row['hit']:>10}{row['named']:>7}{row['correct']:>7}"
                     f"{row['wrong']:>7}{row['missed']:>8}{row['extra']:>7}")
        for key in total:
            total[key] += row[key]
        for technique, n in sorted(row["said"].items(), key=lambda item: -item[1]):
            confusions.append(f"{n} x {name} called {technique if technique != 'punch' else 'an unnamed punch'}")
    lines.append(f"{'all':16}{total['asked']:>6}{total['hit']:>10}{total['named']:>7}{total['correct']:>7}"
                 f"{total['wrong']:>7}{total['missed']:>8}{total['extra']:>7}")
    asked = max(total["asked"], 1)
    lines.append("")
    lines.append(f"Registered (hit or named): {100 * (asked - total['missed']) / asked:.0f}%")
    lines.append(f"Named correctly:           {100 * total['correct'] / asked:.0f}%")
    if confusions:
        lines.append("Wrong names: " + ", ".join(confusions))
    if result["free_seconds"] > 0:
        per_minute = 60.0 / result["free_seconds"]
        lines.append(f"While not punching ({result['free_seconds']:.0f} s): {result['false_punches']} false punches "
                     f"({result['false_punches'] * per_minute:.1f} a minute), "
                     f"{result['false_hits']} early hits that were then rejected")
    lines.append("")
    lines.append("Delay, measured from the moment the wrist was fastest (minus means before it):")
    lines.append("  " + _delay_line("early hit", result["hit_delay"]))
    lines.append("  " + _delay_line("name     ", result["name_delay"]))
    return "\n".join(lines)


def examples(rec, keep=None, tally=None):
    """Turns a recording into training examples, the same kind training mode saves.
    In each punch window, training.pick_punch chooses the punch out of the asked hand's
    movements. That hand's other movements (wind-up, return) are "none".
    Everything in a "do not punch" window is "none".
    tally: an optional dictionary. For each punch name it is given [windows where a punch
    was picked, windows asked], so the caller can say how many repetitions were usable."""
    detector = PunchClassifier(stance=rec.stance, threshold=training.MIN_SPEED)
    _, strokes = replay(rec, detector)
    strokes = [s for s in strokes if s["peak_speed"] >= training.MIN_SPEED]
    rows = []
    for window in rec.windows:
        if keep is not None and not keep(window):
            continue
        inside = [s for s in strokes if _in_window(s["time"], window)]
        if window["kind"] == "none":
            labelled = [(s, "none") for s in inside]
        else:
            mine = [s for s in inside if s["hand"] == window["hand"]]
            punch = training.pick_punch(mine, window["label"])
            if tally is not None:
                found = tally.setdefault(window["name"], [0, 0])
                found[0] += punch is not None
                found[1] += 1
            if punch is None:
                continue  # nothing usable was thrown in this window
            # One punch was asked for, with one hand. Everything else in the window is not a
            # punch: this hand's wind-up and return, and anything the other hand did.
            labelled = [(s, window["label"] if s is punch else "none") for s in inside]
        for stroke, label in labelled:
            row = {"session": rec.name, "label": label, "prompt": window["name"],
                   "hand": stroke["hand"], "lead": int(stroke["lead"])}
            row.update({k: round(float(stroke[k]), 4) for k in RAW})
            rows.append(row)
    return rows


def all_examples(folder=FOLDER, tally=None):
    """Examples from every saved recording. Returns (rows, names of the recordings).
    tally: see examples()."""
    rows, names = [], []
    for path in all_paths(folder):
        rec = Recording.load(path)
        rows += examples(rec, tally=tally)
        names.append(rec.name)
    return rows, names


def fair_score(rec, other_rows=()):
    """Scores a trained model on a recording without letting it see the answers first.
    A model tested on the same punches it learned from looks better than it is. So the
    recording is split in two by repetition number: train on the odd ones and test on the
    even ones, then the other way round, and add the two results together.
    other_rows are examples from elsewhere (other recordings, training mode) used in both."""
    import learner

    total = None
    for half in (0, 1):
        rows = list(other_rows) + examples(rec, keep=lambda w, half=half: w["rep"] % 2 != half)
        data, _ = training.train(rows, save_to=None)
        if data is None:
            return None
        model = learner.PunchModel(data)
        classifier = PunchClassifier(stance=rec.stance, model=model, threshold=model.threshold)
        result = evaluate(rec, classifier, keep=lambda w, half=half: w["rep"] % 2 == half)
        total = result if total is None else merge(total, result)
    return total
