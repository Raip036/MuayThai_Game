"""Checks for the extra punches: shovel hook, overhand and hammer fist. Run from the tracker folder: python tests/test_extra_punches.py

What is covered: the rule that picks each one out of a repetition (pick_punch), training
with and without examples of them, a model that knows them naming new ones, the higher
cut-off for the overhand and the hammer fist, the session plan with --extra, scoring a
recording that contains them, and the message that tells the game which punches to expect.

The person is made up, as in the other test files. These checks prove the code does what it
says. Whether a real overhand looks to a real camera the way the made-up one does is only
known once real ones have been recorded.
"""

import json
import os
import socket
import sys

# The tests live in tracker/tests; the code they test is one folder up.
sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))

import tempfile
import time

import events
import learner

# These tests check that the code can learn all three extra punches. Which of them the real
# model uses is a setting (learner.HELD_BACK), so it is switched off here.
learner.HELD_BACK = []
import recordings
import training
from detector import PunchClassifier
from test_benchmark import make_recording
from test_training import VirtualUser, run_session

BASE_TECHNIQUES = ["jab", "cross", "hook", "uppercut"]
EXTRA_NAMES = ["lead shovel hook", "rear shovel hook", "rear overhand", "rear hammer fist"]


def made_up(**values):
    """One stroke with every measurement 0 except the ones given."""
    stroke = {key: 0.0 for key in learner.RAW}
    stroke.update(values)
    return stroke


def test_pick_shovel_takes_the_movement_going_up_and_in():
    wind_up = made_up(flat_inward=-0.3, flat_up=-1.0, flat_up_start=0.4)
    shovel = made_up(flat_inward=0.7, flat_up=0.8, flat_up_start=-0.7, flat_peak_up=0.8)
    back = made_up(flat_inward=-0.4, flat_up=0.3, flat_up_start=0.1, flat_peak_up=0.3)
    assert training.pick_punch([wind_up, shovel, back], "shovel") is shovel
    # Too little of it, or going up and outward, is not a shovel hook.
    assert training.pick_punch([made_up(flat_inward=0.2, flat_up=0.2)], "shovel") is None
    assert training.pick_punch([wind_up, back], "shovel") is None


def test_pick_overhand_takes_the_falling_movement_when_the_detector_split_it():
    rising = made_up(flat_inward=0.3, flat_up=0.9, flat_up_start=0.4, flat_peak_up=0.9)
    falling = made_up(flat_inward=0.6, flat_up=-0.5, flat_up_start=1.3, flat_peak_up=0.0)
    back = made_up(flat_inward=-0.4, flat_up=-0.4, flat_up_start=0.9)
    assert training.pick_punch([rising, falling, back], "overhand") is falling
    # On its own the rising one is not taken, although it also went inward.
    assert training.pick_punch([rising], "overhand") is None


def test_pick_overhand_takes_one_movement_that_rises_and_then_falls():
    # Not split: it starts at the guard, gets 0.6 above it and ends 0.1 below where it started.
    whole = made_up(flat_inward=0.6, flat_up=-0.1, flat_up_start=0.4, flat_peak_up=0.6)
    assert training.pick_punch([whole], "overhand") is whole
    # The same movement entirely below the shoulder line is not an overhand.
    low = made_up(flat_inward=0.6, flat_up=-0.7, flat_up_start=-1.2, flat_peak_up=0.6)
    assert training.pick_punch([low], "overhand") is None
    # Neither is one that comes down and in by too little.
    small = made_up(flat_inward=0.1, flat_up=-0.2, flat_up_start=0.5)
    assert training.pick_punch([small], "overhand") is None


def test_pick_hammer_takes_the_falling_movement_from_above_the_shoulders():
    rising = made_up(flat_up=1.1, flat_up_start=0.4, flat_peak_up=1.1)
    falling = made_up(flat_up=-0.8, flat_up_start=1.5)
    back = made_up(flat_up=-0.3, flat_up_start=0.7)
    assert training.pick_punch([rising, falling, back], "hammer") is falling
    assert training.pick_punch([rising, back], "hammer") is None  # the fall of 0.3 is under 0.4
    # A hand dropped from below the shoulder line falls far enough but is not a hammer fist.
    dropped = made_up(flat_up=-0.9, flat_up_start=-0.2)
    assert training.pick_punch([dropped], "hammer") is None
    # Raised and brought down in one movement: the fall is measured from the highest point.
    whole = made_up(flat_up=0.2, flat_up_start=0.4, flat_peak_up=1.0)
    assert training.pick_punch([whole], "hammer") is whole


def test_pick_punch_refuses_a_label_it_does_not_know():
    # Before, any label other than straight or hook was quietly treated as an uppercut.
    try:
        training.pick_punch([made_up(up=1.0)], "elbow")
    except ValueError as error:
        assert "elbow" in str(error), error
    else:
        raise AssertionError("an unknown label did not raise an error")
    # The three old labels still work as they did.
    assert training.pick_punch([made_up(up=1.0)], "uppercut") is not None
    assert training.pick_punch([made_up(inward=1.0)], "hook") is not None
    assert training.pick_punch([made_up(reach_start=0.1, reach_end=0.5)], "straight") is not None


def test_detector_strokes_of_each_extra_punch_are_picked():
    # A whole made-up repetition of each, through the real detector, then pick_punch.
    user = VirtualUser(seed=11)
    detector = PunchClassifier(threshold=training.MIN_SPEED)
    detector.aspect = 1.0
    for hand, label in [("left", "shovel"), ("right", "shovel"), ("right", "overhand"), ("right", "hammer")] * 5:
        strokes = []
        for world, image, t in user.punch(hand, label):
            strokes += [s for s in detector.update(world, image, t) if s["hand"] == hand]
        punch = training.pick_punch(strokes, label)
        assert punch is not None, (hand, label, strokes)
        if label == "shovel":
            assert punch["flat_up"] > 0 and punch["flat_inward"] > 0, punch
        else:
            assert training.fall(punch) > 0.3 and training.top(punch) > 0.5, punch


def test_training_without_the_extra_classes_gives_the_old_four_class_model():
    session = run_session(seed=1)  # the six basic punches only
    data, report = training.train(session.examples, save_to=None)
    assert data["classes"] == ["straight", "hook", "uppercut", "none"], data["classes"]
    # Such a model does not look at the two height features (see learner.feature_count).
    assert len(data["mean"]) == learner.FEATURE_COUNT - learner.HEIGHT_FEATURES
    assert "shovel" not in report and "overhand" not in report and "hammer" not in report, report
    model = learner.PunchModel(data)
    assert model.techniques == BASE_TECHNIQUES, model.techniques
    # It can still be saved, loaded and asked about a stroke.
    with tempfile.TemporaryDirectory() as folder:
        path = os.path.join(folder, "punch_model.json")
        with open(path, "w") as f:
            json.dump(data, f)
        loaded = learner.PunchModel.load(path)
    assert loaded is not None and set(loaded.probabilities(session.examples[0])) == set(data["classes"])


def test_an_extra_class_with_too_few_examples_is_left_out():
    rows = list(run_session(seed=1).examples)
    hammer = dict(next(r for r in rows if r["label"] == "none"), label="hammer")
    data, report = training.train(rows + [hammer] * 3, save_to=None)
    assert data["classes"] == ["straight", "hook", "uppercut", "none"], data["classes"]
    assert "Left out: 'hammer' has only 3 examples" in report, report


def test_a_model_trained_on_the_extra_punches_names_new_ones():
    session = run_session(seed=2, extra=True)
    labels = [e["label"] for e in session.examples]
    assert all(s["done"] >= s.get("reps", 1) for s in session.steps), session.steps
    assert labels.count("shovel") == 30 and labels.count("overhand") == 15 and labels.count("hammer") == 15, \
        {label: labels.count(label) for label in set(labels)}
    data, report = training.train(session.examples, save_to=None)
    print(report)
    assert data["classes"] == learner.CLASSES and len(data["mean"]) == learner.FEATURE_COUNT
    model = learner.PunchModel(data)
    assert model.techniques == events.ALL_TECHNIQUES, model.techniques

    # New punches it has never seen, the six basic ones as well as the extra ones.
    user = VirtualUser(seed=98)
    detector = PunchClassifier(model=model, threshold=model.threshold)
    detector.aspect = 1.0
    wanted = [("left", "straight", "jab"), ("right", "straight", "cross"), ("left", "hook", "hook"),
              ("right", "hook", "hook"), ("left", "uppercut", "uppercut"), ("right", "uppercut", "uppercut"),
              ("left", "shovel", "shovel"), ("right", "shovel", "shovel"),
              ("right", "overhand", "overhand"), ("right", "hammer", "hammer")]
    right = {name: 0 for _, _, name in wanted}
    asked = {name: 0 for _, _, name in wanted}
    for hand, label, name in wanted * 15:
        got = []
        for world, image, t in user.punch(hand, label):
            got += [(s["hand"], s["technique"], s["lead"]) for s in detector.update(world, image, t) if s["accepted"]]
        asked[name] += 1
        right[name] += got == [(hand, name, hand == "left")]
    false_punches = 0
    for _ in range(120):  # these include raising a hand overhead and bringing it down
        for world, image, t in user.not_a_punch():
            false_punches += sum(s["accepted"] for s in detector.update(world, image, t))
    print("\nNew punches named correctly:", {name: f"{right[name]} of {asked[name]}" for name in asked})
    print(f"False punches in 120 movements that were not punches: {false_punches}")
    for name in asked:
        assert right[name] >= 0.85 * asked[name], (name, right[name], asked[name])
    assert false_punches <= 8, false_punches


def test_overhand_and_hammer_need_more_certainty_than_the_others():
    decide = learner.decide
    assert learner.NAME_CUT == 0.55 and learner.NONE_CUT == 0.3
    assert learner.NAME_CUT_FOR == {"overhand": 0.65, "hammer": 0.65}
    # 0.6 is enough for a hook, not for an overhand or a hammer fist.
    assert decide({"hook": 0.6, "straight": 0.3, "none": 0.1}) == ("hook", 0.6)
    assert decide({"overhand": 0.6, "straight": 0.3, "none": 0.1}) == ("punch", 0.6)
    assert decide({"hammer": 0.6, "straight": 0.3, "none": 0.1}) == ("punch", 0.6)
    assert decide({"overhand": 0.66, "straight": 0.24, "none": 0.1}) == ("overhand", 0.66)
    assert decide({"hammer": 0.7, "straight": 0.2, "none": 0.1}) == ("hammer", 0.7)
    # Below its cut-off with "none" next in line, it is rejected, not sent without a name.
    assert decide({"overhand": 0.6, "none": 0.25, "straight": 0.15}) == (None, 0.25)
    assert decide({"hammer": 0.5, "none": 0.29, "hook": 0.21}) == (None, 0.29)
    # The other classes are sent without a name in the same situation, as before.
    assert decide({"hook": 0.5, "none": 0.29, "straight": 0.21}) == ("punch", 0.5)
    assert decide({"shovel": 0.56, "hook": 0.34, "none": 0.1}) == ("shovel", 0.56)
    # The "none" cut-off is unchanged and comes first.
    assert decide({"hammer": 0.69, "none": 0.3, "hook": 0.01}) == (None, 0.3)
    assert decide({"none": 0.5, "hook": 0.4, "straight": 0.1}) == (None, 0.5)


def test_session_plan_with_and_without_extra():
    basic = recordings.RecordSession("orthodox", reps=15, free_seconds=None)
    assert [s["name"] for s in basic.steps] == ["JAB", "CROSS", "LEAD HOOK", "REAR HOOK", "LEAD UPPERCUT",
                                                "REAR UPPERCUT", "NOT PUNCHES"]
    assert basic.steps[-1]["seconds"] == 45.0 and basic.steps[-1]["prompts"] == training.NOT_PUNCHES
    assert all(s.get("cue", "") == "" for s in basic.steps)

    extra = recordings.RecordSession("orthodox", reps=15, free_seconds=None, extra=True)
    names = [s["name"] for s in extra.steps]
    assert names[:6] == [s["name"] for s in basic.steps[:6]]  # the six basic ones first, unchanged
    assert names[6:] == ["LEAD SHOVEL HOOK", "REAR SHOVEL HOOK", "REAR OVERHAND", "REAR HAMMER FIST", "NOT PUNCHES"]
    assert [s["hand"] for s in extra.steps[6:10]] == ["left", "right", "right", "right"]
    assert [s["label"] for s in extra.steps[6:10]] == ["shovel", "shovel", "overhand", "hammer"]
    free = extra.steps[-1]
    assert free["seconds"] == 63.0 and len(free["prompts"]) == 7
    assert "Raise both hands overhead, then drop them" in free["prompts"]
    assert "Reach down to the floor and stand up" in free["prompts"]
    # Southpaw: the rear hand is the left.
    assert recordings.RecordSession("southpaw", extra=True).steps[8]["hand"] == "left"

    # --only can name an extra punch without --extra, and then the extra prompts come too.
    only = recordings.RecordSession("orthodox", reps=5, free_seconds=None, only=["rear overhand", "none"])
    assert [s["name"] for s in only.steps] == ["REAR OVERHAND", "NOT PUNCHES"]
    assert len(only.steps[-1]["prompts"]) == 7
    assert set(EXTRA_NAMES) <= set(training.punch_names()) and "jab" in training.punch_names()


def test_cue_is_shown_for_extra_punches_only():
    session = recordings.RecordSession("orthodox", reps=2, free_seconds=5.0, extra=True, start=0.0)
    cues = {}
    t = 0.0
    while not session.finished:
        session.update(t)
        if not session.finished:
            view = session.view(t)
            cues.setdefault(session.step["name"], set()).add(view["cue"])
        t += 0.1
    assert cues["JAB"] == {""} and cues["REAR UPPERCUT"] == {""} and cues["NOT PUNCHES"] == {""}
    assert cues["LEAD SHOVEL HOOK"] == {"up and in, to the body"} == cues["REAR SHOVEL HOOK"]
    assert cues["REAR OVERHAND"] == {"over the top, to head height"}
    assert cues["REAR HAMMER FIST"] == {"from above the head, down to chin height"}
    # The windows carry the lower case name, which is the row name in the score table.
    assert {w["name"] for w in session.windows if w["kind"] == "punch"} >= set(EXTRA_NAMES)


def test_scoring_handles_recordings_with_and_without_the_extra_punches():
    with_extra = make_recording(seed=8, reps=12, free_seconds=35.0, extra=True)
    result = recordings.fair_score(with_extra)
    assert result is not None
    print(recordings.report(result))
    rows = result["per_name"]
    assert list(rows) == ["jab", "cross", "lead hook", "rear hook", "lead uppercut", "rear uppercut"] + EXTRA_NAMES
    assert all(row["asked"] == 12 for row in rows.values()), rows
    for name in EXTRA_NAMES:
        assert rows[name]["correct"] >= 9, (name, rows[name])
    assert sum(row["correct"] for row in rows.values()) >= 0.85 * 120, rows

    # A recording without them gives the six rows it always did, and its examples train a
    # four class model. That model scores the recording that has the extra punches too:
    # it has rows for them, and gets none of them right, because it cannot name them.
    without = make_recording(seed=7, reps=12, free_seconds=30.0)
    assert len(recordings.fair_score(without)["per_name"]) == 6
    tally = {}
    data, _ = training.train(recordings.examples(without, tally=tally), save_to=None)
    assert data["classes"] == learner.BASE_CLASSES and set(tally) == set(training.punch_names()[:6]), tally
    model = learner.PunchModel(data)
    result = recordings.evaluate(with_extra, PunchClassifier(stance="orthodox", model=model, threshold=model.threshold))
    assert len(result["per_name"]) == 10
    assert sum(result["per_name"][name]["correct"] for name in EXTRA_NAMES) == 0
    assert sum(result["per_name"][name]["correct"] for name in list(rows)[:6]) >= 0.85 * 72, result["per_name"]


def free_port():
    with socket.socket() as s:
        s.bind(("127.0.0.1", 0))
        return s.getsockname()[1]


def test_info_message_lists_what_the_tracker_can_name():
    from websockets.sync.client import connect

    assert events.ALL_TECHNIQUES == ["jab", "cross", "hook", "uppercut", "shovel", "overhand", "hammer"]
    assert events.RULE_TECHNIQUES == BASE_TECHNIQUES
    # Always a flat list in the fixed order, whatever order the names were given in.
    assert events.info_message(["hammer", "jab", "cross"]) == {"type": "info", "techniques": ["jab", "cross", "hammer"]}
    assert learner.techniques_for(["straight", "hook", "uppercut", "none"]) == BASE_TECHNIQUES
    assert learner.techniques_for(["straight", "hook", "uppercut", "hammer", "none"]) == BASE_TECHNIQUES + ["hammer"]
    assert learner.techniques_for(learner.CLASSES) == events.ALL_TECHNIQUES

    # A game that connects gets it as its first message, before any pose or punch.
    for techniques in (None, events.ALL_TECHNIQUES):
        port = free_port()
        server = events.EventServer(port=port) if techniques is None else events.EventServer(port=port, techniques=techniques)
        try:
            with connect(f"ws://127.0.0.1:{port}") as game:
                first = json.loads(game.recv(timeout=5))
                assert first == {"type": "info", "techniques": techniques or BASE_TECHNIQUES}, first
                # Wait until the server has the game on its list, then send a punch.
                for _ in range(200):
                    if server.connected:
                        break
                    time.sleep(0.01)
                server.strike("right", "overhand", False, 0.8, 0.9, hit_id=3)
                event = json.loads(game.recv(timeout=5))
                assert event["type"] == "event" and event["technique"] == "overhand", event
                assert event["hand"] == "right" and event["lead"] is False and event["early"] is False, event
        finally:
            server.close()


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
