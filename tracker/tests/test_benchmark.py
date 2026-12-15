"""Checks the recorder, the replay benchmark and the early hit. Run from the tracker folder: python tests/test_benchmark.py

A made-up person follows a recording session on the clock: guard, then one punch at each GO.
The result is saved, loaded, replayed and scored. Like the other tests this proves the code
does what it says. It says nothing about how well a real person is tracked.
"""

import os
import sys

# The tests live in tracker/tests; the code they test is one folder up.
sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))

import tempfile

import numpy as np

import recordings
from detector import PunchClassifier
from test_detector import FAST, POSES, REST, blend, frame
from test_training import END_POSE, FPS, WIND_UP, VirtualUser


def make_recording(seed=5, reps=6, free_seconds=20.0, extra=False):
    """Plays a whole recording session with the virtual user. Returns a Recording.
    extra: the session also asks for the extra punches."""
    user = VirtualUser(seed)
    session = recordings.RecordSession("orthodox", reps, free_seconds, start=0.0, extra=extra)
    times, worlds, images = [], [], []
    done = set()

    def feed(frames):
        for world, image, t in frames:
            times.append(t)
            worlds.append(world)
            images.append(image)
            session.update(t)

    while not session.finished:
        step = session.step
        view = session.view(user.t)
        key = (session.index, view["count"])
        if step["kind"] == "none" and not view["title"].startswith("NEXT"):
            feed(user.not_a_punch())
        elif view["go"] and key not in done:
            done.add(key)
            feed(user.move(step["hand"], "guard", user.rng.uniform(0.1, 0.25), vary=False))  # reaction time
            if step["label"] in WIND_UP:
                feed(user.move(step["hand"], WIND_UP[step["label"]], user.rng.uniform(0.3, 0.4)))
            feed(user.move(step["hand"], END_POSE[step["label"]], user.rng.uniform(0.12, 0.2)))
            feed(user.move(step["hand"], "guard", user.rng.uniform(0.18, 0.3)))
        else:
            feed(user.move("left", "guard", 2.0 / FPS, vary=False))  # hold the guard and wait
    meta = {"name": "test_recording", "stance": "orthodox", "aspect": 1.0, "windows": session.windows}
    return recordings.Recording(times, worlds, images, meta)


def test_session_makes_one_window_per_punch():
    rec = make_recording()
    punch_windows = [w for w in rec.windows if w["kind"] == "punch"]
    assert len(punch_windows) == 6 * 6, len(punch_windows)
    assert sum(w["kind"] == "none" for w in rec.windows) == 4  # 20 seconds in 5 second pieces
    assert all(abs(w["end"] - w["start"] - recordings.GO) < 1e-6 for w in punch_windows)


def test_save_and_load_keeps_everything():
    rec = make_recording(reps=2, free_seconds=5.0)
    with tempfile.TemporaryDirectory() as folder:
        loaded = recordings.Recording.load(rec.save(folder))
    assert loaded.windows == rec.windows and loaded.stance == "orthodox"
    assert np.allclose(loaded.world, rec.world, atol=1e-5) and np.allclose(loaded.t, rec.t)


def test_rules_score_on_a_clean_recording():
    rec = make_recording()
    result = recordings.evaluate(rec, PunchClassifier(stance=rec.stance))
    print(recordings.report(result))
    rows = result["per_name"]
    # The made-up punches vary, so allow the odd one to fall outside the rules.
    assert sum(r["missed"] for r in rows.values()) <= 2, rows
    assert sum(r["correct"] for r in rows.values()) >= 33, rows  # of 36
    assert result["false_punches"] <= 2, result["false_punches"]


def test_early_hit_comes_before_the_name():
    rec = make_recording()
    result = recordings.evaluate(rec, PunchClassifier(stance=rec.stance))
    assert len(result["hit_delay"]) >= 20, len(result["hit_delay"])
    # The hit is the quick guess, so it must not arrive after the full judgement.
    assert np.median(result["hit_delay"]) < np.median(result["name_delay"])


def test_no_early_hit_for_movements_that_are_not_punches():
    clf = PunchClassifier()
    clf.aspect = 1.0
    hits = []
    left = right = POSES["guard"]
    t = 0.0
    steps = [REST, (FAST, "dropped", "guard"), (0.3, "dropped", "guard"), REST,
             (FAST, "side", "guard"), (0.3, "side", "guard"), REST,
             (0.3, "scratch", "guard"), (0.3, "guard", "guard"), REST]
    for seconds, left_name, right_name in steps:
        n = max(1, round(seconds * 30))
        for i in range(1, n + 1):
            t += 1 / 30
            world, image = frame(blend(left, POSES[left_name], i / n), blend(right, POSES[right_name], i / n))
            clf.update(world, image, t)
            hits += clf.hits
        left, right = POSES[left_name], POSES[right_name]
    assert hits == [], hits


def test_recording_gives_training_examples():
    rec = make_recording()
    rows = recordings.examples(rec)
    labels = [r["label"] for r in rows]
    for label in ("straight", "hook", "uppercut"):
        assert 10 <= labels.count(label) <= 12, (label, labels.count(label))
    assert labels.count("none") >= 20, labels.count("none")


def test_fair_score_trains_on_one_half_and_tests_the_other():
    rec = make_recording(seed=7, reps=12, free_seconds=30.0)
    result = recordings.fair_score(rec)
    assert result is not None
    asked = sum(r["asked"] for r in result["per_name"].values())
    assert asked == 72, asked  # every punch is tested exactly once
    assert sum(r["correct"] for r in result["per_name"].values()) >= 0.9 * asked, result["per_name"]


def test_frames_with_no_body_do_not_break_replay():
    rec = make_recording(reps=2, free_seconds=5.0)
    rec.world[40:46] = np.nan
    rec.image[40:46] = np.nan
    recordings.evaluate(rec, PunchClassifier(stance=rec.stance))


def test_redo_discards_the_current_step():
    session = recordings.RecordSession("orthodox", reps=3, free_seconds=0, start=0.0)
    for t in np.arange(0, recordings.COUNTDOWN + 2 * recordings.REP, 1 / 30):
        session.update(float(t))
    assert len(session.windows) == 2
    session.redo(20.0)
    assert session.windows == [] and session.view(20.5)["title"].startswith("NEXT")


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
