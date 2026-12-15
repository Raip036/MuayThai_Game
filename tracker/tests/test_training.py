"""Checks training mode from end to end with a made-up person. Run from the tracker folder: python tests/test_training.py

A "virtual user" follows the prompts of a training session and throws each punch with random
variation and shaky tracking. The model is trained on that, then tested on new punches.
This proves the recording, labelling and training code works. It does not prove anything
about a real person: for that, read the accuracy that collect.py prints after your session.

The virtual user can also throw the extra punches (shovel hook, overhand, hammer fist).
The checks in this file only ask for the six basic ones. test_extra_punches.py asks for all ten.
"""

import os
import sys

# The tests live in tracker/tests; the code they test is one folder up.
sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))

import tempfile

import numpy as np

import learner
import training
from detector import PunchClassifier
from test_detector import POSES, blend, frame

FPS = 30
END_POSE = {"straight": "straight", "hook": "hook", "uppercut": "uppercut",
            "shovel": "shovel_end", "overhand": "overhand_end", "hammer": "hammer_end"}
# Where the hand goes first, slowly, for the punches that are loaded before they are thrown.
WIND_UP = {"uppercut": "low", "shovel": "shovel_low", "overhand": "overhand_top", "hammer": "hammer_top"}
NOT_PUNCH_POSES = ["dropped", "side", "scratch", "overhead", "low"]


class VirtualUser:
    """Produces body positions frame by frame, with every repetition a little different."""

    def __init__(self, seed, shake=0.007):
        self.rng = np.random.default_rng(seed)
        self.shake = shake
        self.t = 0.0
        self.arms = {"left": POSES["guard"], "right": POSES["guard"]}

    def _vary(self, pose, amount=0.03):
        return tuple(tuple(np.array(p) + self.rng.normal(0, amount, 3)) for p in pose)

    def move(self, hand, pose_name, seconds, vary=True):
        """Moves one arm to a pose. Yields (world, image, time) for every frame."""
        start = self.arms[hand]
        end = self._vary(POSES[pose_name]) if vary else POSES[pose_name]
        n = max(1, round(seconds * FPS))
        for i in range(1, n + 1):
            self.arms[hand] = blend(start, end, i / n)
            self.t += 1.0 / FPS
            world, image = frame(self.arms["left"], self.arms["right"])
            world = world + self.rng.normal(0, self.shake, world.shape) * np.array([1.0, 1.0, 2.0])
            yield world, image, self.t
        self.arms[hand] = end

    def punch(self, hand, label):
        if label in WIND_UP:
            yield from self.move(hand, WIND_UP[label], self.rng.uniform(0.3, 0.45))
        yield from self.move(hand, END_POSE[label], self.rng.uniform(0.12, 0.2))
        yield from self.move(hand, "guard", self.rng.uniform(0.18, 0.3))
        yield from self.move(hand, "guard", self.rng.uniform(0.8, 1.0))

    def not_a_punch(self):
        hand = self.rng.choice(["left", "right"])
        yield from self.move(hand, self.rng.choice(NOT_PUNCH_POSES), self.rng.uniform(0.15, 0.4))
        yield from self.move(hand, "guard", self.rng.uniform(0.2, 0.5))
        yield from self.move(hand, "guard", self.rng.uniform(0.3, 0.6))


def run_session(seed, reps=15, free_seconds=45.0, extra=False):
    """extra: the session also asks for the extra punches."""
    user = VirtualUser(seed)
    detector = PunchClassifier(threshold=training.MIN_SPEED)
    detector.aspect = 1.0
    session = training.CollectSession("orthodox", reps, free_seconds, start=0.0, extra=extra)
    while not session.finished:
        step = session.step
        if session.in_countdown(user.t):
            frames = user.move("left", "guard", 0.2, vary=False)
        elif step["kind"] == "punch":
            frames = user.punch(step["hand"], step["label"])
        else:
            frames = user.not_a_punch()
        for world, image, t in frames:
            session.update(detector.update(world, image, t), t)
            if session.finished:
                break
    return session


def test_training_mode_end_to_end():
    session = run_session(seed=1)
    labels = [e["label"] for e in session.examples]
    # Every step reached its target, and each repetition gave exactly one labelled punch.
    assert all(s["done"] >= s.get("reps", 1) for s in session.steps), session.steps
    for label in ("straight", "hook", "uppercut"):
        assert labels.count(label) == 30, (label, labels.count(label))
    assert labels.count("none") >= 30, labels.count("none")

    with tempfile.TemporaryDirectory() as folder:
        examples = os.path.join(folder, "examples.csv")
        model_file = os.path.join(folder, "punch_model.json")
        assert session.save(examples) == len(session.examples)
        rows = training.load_examples(examples)
        data, report = training.train(rows, save_to=model_file)
        print(report)
        assert data is not None and data["info"]["accuracy"] >= 0.9, report
        model = learner.PunchModel.load(model_file)

    # Now play with the trained model, on new punches it has never seen.
    user = VirtualUser(seed=99)
    detector = PunchClassifier(model=model, threshold=model.threshold)
    detector.aspect = 1.0
    wanted = [("left", "straight", "jab"), ("right", "straight", "cross"), ("left", "hook", "hook"),
              ("right", "hook", "hook"), ("left", "uppercut", "uppercut"), ("right", "uppercut", "uppercut")]
    right = total = false_punches = 0
    for hand, label, name in wanted * 20:
        got = []
        for world, image, t in user.punch(hand, label):
            got += [(s["hand"], s["technique"]) for s in detector.update(world, image, t) if s["accepted"]]
        total += 1
        right += got == [(hand, name)]
    for _ in range(120):
        for world, image, t in user.not_a_punch():
            false_punches += sum(s["accepted"] for s in detector.update(world, image, t))
    print(f"\nNew punches named correctly: {right} of {total}")
    print(f"False punches in 120 movements that were not punches: {false_punches}")
    assert right >= 0.9 * total, (right, total)
    assert false_punches <= 6, false_punches


def test_undo_removes_the_last_repetition():
    user = VirtualUser(seed=3)
    detector = PunchClassifier(threshold=training.MIN_SPEED)
    session = training.CollectSession("orthodox", reps=5, free_seconds=0, start=-10.0)
    for _ in range(2):
        for world, image, t in user.punch("left", "straight"):
            session.update(detector.update(world, image, t), t)
    assert session.step["done"] == 2
    before = len(session.examples)
    session.undo(user.t)
    assert session.step["done"] == 1 and len(session.examples) < before


def test_southpaw_asks_for_the_other_hand():
    session = training.CollectSession("southpaw", reps=1, free_seconds=0)
    assert session.steps[0]["name"] == "JAB" and session.steps[0]["hand"] == "right"


def test_too_few_examples_does_not_train():
    data, report = training.train([], save_to=None)
    assert data is None and "Not enough" in report


if __name__ == "__main__":
    tests = [(name, fn) for name, fn in sorted(globals().items()) if name.startswith("test_")]
    failed = 0
    for name, fn in tests:
        try:
            fn()
            print("ok   ", name)
        except AssertionError as error:
            failed += 1
            print("FAIL ", name, "->", error)
    print(f"{len(tests) - failed} of {len(tests)} tests passed" if failed else f"All {len(tests)} tests passed")
    raise SystemExit(1 if failed else 0)
