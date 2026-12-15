"""Checks for the punch rules using made-up body positions. Run from the tracker folder: python tests/test_detector.py

These use ideal, noise-free movements. They prove the logic does what it says; they do not
prove it works on a real person. Use the testing checklist in the README for that.

POSES also holds the wind-ups and finishes of the extra punches (shovel hook, overhand,
hammer fist). The written rules do not name those. The checks here only cover what the
detector measures for them. Labelling and the trained model are in test_extra_punches.py.
"""

import os
import sys

# The tests live in tracker/tests; the code they test is one folder up.
sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))

import numpy as np

from detector import PunchClassifier

# Positions in metres for the LEFT arm: (x, y, z) with x = image right, y = down, z = away
# from the camera. Hips are at the origin. The right arm uses the same numbers mirrored in x.
SHOULDER = (0.19, -0.50, 0.0)
POSES = {
    #             wrist                    elbow
    "guard":     ((0.12, -0.58, -0.22), (0.24, -0.28, -0.08)),
    "straight":  ((0.15, -0.52, -0.62), (0.18, -0.50, -0.32)),
    "hook":      ((-0.14, -0.52, -0.30), (0.20, -0.50, -0.24)),
    "low":       ((0.16, -0.22, -0.12), (0.26, -0.20, 0.10)),
    "uppercut":  ((0.08, -0.64, -0.36), (0.20, -0.32, -0.22)),
    "dropped":   ((0.22, -0.02, -0.04), (0.23, -0.24, 0.02)),
    "side":      ((0.72, -0.48, -0.04), (0.46, -0.49, -0.02)),
    "overhead":  ((0.22, -1.08, -0.04), (0.21, -0.80, -0.02)),
    "scratch":   ((0.10, -0.74, -0.10), (0.30, -0.52, -0.06)),
    # The arm pushed even further out than "straight", for a punch cut into two movements.
    "long":      ((0.15, -0.50, -0.84), (0.17, -0.50, -0.46)),
    # The extra punches, each as a wind-up and a finish.
    # Shovel hook: the hand dips low on its own side, then drives up and in to body height.
    "shovel_low":    ((0.26, -0.18, -0.10), (0.30, -0.24, 0.10)),
    "shovel_end":    ((-0.04, -0.42, -0.34), (0.20, -0.26, -0.18)),
    # Overhand: the wrist rises above the shoulder, then drops down and inward.
    "overhand_top":  ((0.24, -1.00, -0.06), (0.32, -0.68, -0.02)),
    "overhand_end":  ((-0.02, -0.60, -0.46), (0.16, -0.64, -0.24)),
    # Hammer fist: from above the head (its top is at about -0.8) almost straight down to the chin.
    "hammer_top":    ((0.10, -1.05, -0.10), (0.22, -0.78, -0.06)),
    "hammer_end":    ((0.08, -0.62, -0.38), (0.20, -0.42, -0.20)),
}

CAMERA = 1.5  # how far the made-up camera is from the body, in metres


def frame(left, right, shift=(0.0, 0.0, 0.0), hidden=()):
    """Builds the 33 landmarks MediaPipe would give for these arm positions."""
    world = np.zeros((33, 3))
    world[11], world[12] = SHOULDER, (-SHOULDER[0], SHOULDER[1], SHOULDER[2])
    world[23], world[24] = (0.12, 0.0, 0.0), (-0.12, 0.0, 0.0)
    world[15], world[13] = left
    rw, re = right
    world[16], world[14] = (-rw[0], rw[1], rw[2]), (-re[0], re[1], re[2])
    world += np.array(shift)
    image = np.ones((33, 3))
    # Changed on purpose: the made-up camera now has perspective, like a real one. It is
    # CAMERA metres away, level with the hips, and things nearer to it look bigger. Before,
    # depth was simply dropped, so a straight punch left the fist sitting over the shoulder
    # in the picture. Training now picks the straight as the movement that takes the wrist
    # away from its shoulder in the picture (pick_punch in training.py), which a real
    # camera shows and the old flat picture could not.
    bigger = CAMERA / (CAMERA + world[:, 2])
    image[:, 0] = 0.5 + world[:, 0] * 0.5 * bigger
    image[:, 1] = 0.6 + world[:, 1] * 0.5 * bigger
    for i in hidden:
        image[i, 2] = 0.0
    return world, image


def towards_lens(pose, z):
    """The same arm with the wrist slid along the line from where it is to the lens, until
    it is at depth z. In the picture the wrist does not move at all."""
    wrist = np.array(pose[0])
    k = (CAMERA + z) / (CAMERA + wrist[2])
    new_wrist = (wrist[0] * k, wrist[1] * k, z)
    elbow = tuple((np.array(SHOULDER) + np.array(new_wrist)) / 2 + np.array([0.0, 0.03, 0.0]))
    return new_wrist, elbow


# The fist pushed dead at the lens from the guard: it does not move in the picture.
POSES["poke"] = towards_lens(POSES["guard"], -0.62)
# Half way between the guard and a straight, for a double jab that does not come all the way back.
POSES["half"] = tuple(tuple((np.array(a) + np.array(b)) / 2) for a, b in zip(POSES["guard"], POSES["straight"]))


def blend(a, b, k):
    k = k * k * (3 - 2 * k)  # ease in and out, like a real movement
    return tuple(tuple(np.array(pa) + k * (np.array(pb) - np.array(pa))) for pa, pb in zip(a, b))


def play(steps, stance="orthodox", fps=30, shift_speed=(0.0, 0.0, 0.0), hide=None, **rules):
    """steps: list of (seconds, left_pose_name, right_pose_name). Returns accepted punches and all strokes.
    rules: any numbers in detector.RULES to change for this run."""
    clf = PunchClassifier(stance=stance, **rules)
    clf.aspect = 1.0  # the made-up picture has the same scale both ways
    left, right = POSES[steps[0][1]], POSES[steps[0][2]]
    t, accepted, strokes = 0.0, [], []
    for seconds, left_name, right_name in steps:
        n = max(1, round(seconds * fps))
        for i in range(1, n + 1):
            now_left = blend(left, POSES[left_name], i / n)
            now_right = blend(right, POSES[right_name], i / n)
            t += 1.0 / fps
            hidden = hide(t) if hide else ()
            world, image = frame(now_left, now_right, shift=np.array(shift_speed) * t, hidden=hidden)
            for s in clf.update(world, image, t):
                strokes.append(s)
                if s["accepted"]:
                    accepted.append((s["hand"], s["technique"], s["lead"]))
        left, right = POSES[left_name], POSES[right_name]
    return accepted, strokes


def play_hands(left, right, fps=30, **rules):
    """Like play, but each hand has its own timetable, so one hand can start while the
    other is still on its way back. left, right: lists of (start time, seconds, pose name).
    Both hands begin in guard. Returns the accepted punches and all strokes."""
    clf = PunchClassifier(**rules)
    clf.aspect = 1.0

    def place(moves, t):
        now = POSES["guard"]
        for start, seconds, name in moves:
            if t >= start + seconds:
                now = POSES[name]
            elif t > start:
                return blend(now, POSES[name], (t - start) / seconds)
        return now

    end = max(start + seconds for start, seconds, _ in left + right) + 0.4
    accepted, strokes = [], []
    for i in range(1, int(end * fps) + 1):
        t = i / fps
        world, image = frame(place(left, t), place(right, t))
        for s in clf.update(world, image, t):
            strokes.append(s)
            if s["accepted"]:
                accepted.append((s["hand"], s["technique"], s["lead"]))
    return accepted, strokes


def punch(start, pose, fast, back):
    """One punch on a timetable for play_hands: out to the pose, then back to guard."""
    return [(start, fast, pose), (start + fast, back, "guard")]


REST = (0.4, "guard", "guard")
FAST, BACK = 0.15, 0.22
# How fast the made-up punches in the combination checks go out and come back (seconds).
SPEEDS = [(fast, back) for fast in (0.10, 0.12, 0.15, 0.18) for back in (0.18, 0.22, 0.30)]
# Every rule in detector._blocked switched off, to compare against.
NO_RULES = {"other_hand_gap": 0, "drag_window": 0, "trip_window": 0}
JAB, CROSS, LEAD_HOOK = ("left", "jab", True), ("right", "cross", False), ("left", "hook", True)


def test_still_body_gives_nothing():
    assert play([REST, (2.0, "guard", "guard")])[0] == []


def test_jab():
    got, _ = play([REST, (FAST, "straight", "guard"), (BACK, "guard", "guard"), REST])
    assert got == [("left", "jab", True)], got


def test_cross():
    got, _ = play([REST, (FAST, "guard", "straight"), (BACK, "guard", "guard"), REST])
    assert got == [("right", "cross", False)], got


def test_southpaw_swaps_jab_and_cross():
    got, _ = play([REST, (FAST, "straight", "guard"), (BACK, "guard", "guard"), REST,
                   (FAST, "guard", "straight"), (BACK, "guard", "guard"), REST], stance="southpaw")
    assert got == [("left", "cross", False), ("right", "jab", True)], got


def test_lead_hook():
    got, _ = play([REST, (FAST, "hook", "guard"), (BACK, "guard", "guard"), REST])
    assert got == [("left", "hook", True)], got


def test_rear_hook():
    got, _ = play([REST, (FAST, "guard", "hook"), (BACK, "guard", "guard"), REST])
    assert got == [("right", "hook", False)], got


def test_lead_uppercut():
    # The hand dips first (slowly, like loading the punch), then drives up.
    got, _ = play([REST, (0.35, "low", "guard"), (FAST, "uppercut", "guard"), (BACK, "guard", "guard"), REST])
    assert got == [("left", "uppercut", True)], got


def test_rear_uppercut():
    got, _ = play([REST, (0.35, "guard", "low"), (FAST, "guard", "uppercut"), (BACK, "guard", "guard"), REST])
    assert got == [("right", "uppercut", False)], got


def test_dropping_the_hand_is_not_a_punch():
    got, strokes = play([REST, (FAST, "dropped", "guard"), REST])
    assert got == [], got
    assert any(s["reason"] == "downward" for s in strokes), strokes


def test_moving_the_hand_out_to_the_side_is_not_a_punch():
    got, strokes = play([REST, (FAST, "side", "guard"), REST])
    assert got == [], got
    assert any(s["reason"] == "outward" for s in strokes), strokes


def test_raising_the_arm_is_not_a_punch():
    got, _ = play([(0.4, "dropped", "guard"), (0.2, "overhead", "guard"), REST])
    assert got == [], got


def test_scratching_your_head_is_not_a_punch():
    got, _ = play([REST, (0.3, "scratch", "guard"), (0.3, "guard", "guard"), REST])
    assert got == [], got


def test_pulling_the_hand_back_is_not_a_second_punch():
    got, strokes = play([REST, (FAST, "straight", "guard"), (0.12, "guard", "guard"), REST])
    assert got == [("left", "jab", True)], got
    assert any(s["reason"] == "retract" for s in strokes), strokes


def test_slow_reach_is_not_a_punch():
    got, _ = play([REST, (1.0, "straight", "guard"), (1.0, "guard", "guard")])
    assert got == [], got


def test_double_jab_counts_twice():
    got, _ = play([REST, (FAST, "straight", "guard"), (0.16, "guard", "guard"),
                   (FAST, "straight", "guard"), (BACK, "guard", "guard"), REST])
    assert got == [("left", "jab", True)] * 2, got


def test_jab_cross_hook_combination():
    got, _ = play([REST,
                   (FAST, "straight", "guard"), (BACK, "guard", "guard"),
                   (FAST, "guard", "straight"), (BACK, "guard", "guard"),
                   (FAST, "hook", "guard"), (BACK, "guard", "guard"), REST])
    assert got == [("left", "jab", True), ("right", "cross", False), ("left", "hook", True)], got


def test_both_hands_at_the_same_moment_is_one_punch():
    # Rule 1 (other_hand_gap). Nobody lands both hands at once. On real recordings the
    # second one was the other hand being thrown about as the shoulders turned.
    steps = [REST, (FAST, "straight", "straight"), (BACK, "guard", "guard"), REST]
    got, strokes = play(steps)
    assert got == [("left", "jab", True)], got
    assert any(s["reason"] == "other hand" for s in strokes), strokes
    assert len(play(steps, other_hand_gap=0)[0]) == 2  # without the rule it counted twice


def test_same_trip_rule_is_off_and_what_it_does_when_on():
    # Rule 3 (trip_window) is switched off by default, see RULES in detector.py for why.
    # The arm goes out, stalls for a moment and goes on. The second piece starts where the
    # first one ended, not from the guard. With the rule on it is the same trip and counts
    # once. With it off (the default) it counts twice.
    steps = [REST, (0.1, "straight", "guard"), (0.1, "straight", "guard"), (0.1, "long", "guard"),
             (BACK, "guard", "guard"), REST]
    assert len(play(steps)[0]) == 2
    got, strokes = play(steps, trip_window=0.3)
    assert got == [("left", "jab", True)], got
    assert any(s["reason"] == "same trip" for s in strokes), strokes


def test_dragged_rule_is_off_and_what_it_would_refuse():
    # Rule 2 (drag_window) is switched off by default. This shows why. A cross thrown dead
    # at the lens does not move in the picture. Thrown straight after a jab it is a real
    # punch, and the rule refuses it.
    jab = [REST, (FAST, "straight", "guard"), (BACK, "guard", "guard")]
    poke = [(FAST, "guard", "poke"), (BACK, "guard", "guard"), REST]
    assert play(jab + poke)[0] == [("left", "jab", True), ("right", "cross", False)]
    got, strokes = play(jab + poke, drag_window=0.5)
    assert got == [("left", "jab", True)], got
    assert any(s["reason"] == "dragged" for s in strokes), strokes
    # Even switched on, it lets the same movement through on its own, or after a pause.
    assert play([REST] + poke, drag_window=0.5)[0] == [("right", "cross", False)]
    late = play(jab + [(0.3, "guard", "guard")] + poke, drag_window=0.5)[0]
    assert late == [("left", "jab", True), ("right", "cross", False)], late


# The next five checks throw combinations, which the real recordings do not contain. The
# second hand starts while the first is still coming back. Each is tried at twelve punch
# speeds. They are here because every rule in detector._blocked works by refusing a punch
# that follows another one closely, and pad work is made of exactly that. If one of them
# fails after a change to RULES, the change loses real punches in combinations.

def test_jab_cross_at_any_gap_counts_both():
    # The gap is the time from the jab landing to the cross landing. A fast real one-two
    # has 0.2 to 0.3 seconds. 0.15 is faster than anyone throws it and is here as a margin.
    for gap in (0.15, 0.2, 0.25, 0.35, 0.5):
        for fast, back in SPEEDS:
            got, strokes = play_hands(punch(0.5, "straight", fast, back), punch(0.5 + gap, "straight", fast, back))
            assert got == [JAB, CROSS], (gap, fast, back, got, [s["reason"] for s in strokes])


def test_jab_cross_lead_hook_counts_all_three():
    for gap in (0.25, 0.35, 0.5):
        for fast, back in SPEEDS:
            # The jab comes back quickly enough to be home before the hook starts.
            left = punch(0.5, "straight", fast, min(back, 2 * gap - 2 * fast)) + punch(0.5 + 2 * gap, "hook", fast, back)
            got, strokes = play_hands(left, punch(0.5 + gap, "straight", fast, back))
            assert got == [JAB, CROSS, LEAD_HOOK], (gap, fast, back, got, [s["reason"] for s in strokes])


def test_cross_lead_hook_counts_both():
    for gap in (0.25, 0.35, 0.5):
        for fast, back in SPEEDS:
            got, strokes = play_hands(punch(0.5 + gap, "hook", fast, back), punch(0.5, "straight", fast, back))
            assert got == [CROSS, LEAD_HOOK], (gap, fast, back, got, [s["reason"] for s in strokes])


def test_double_jab_with_full_return_counts_twice_at_any_speed():
    for pause in (0.0, 0.1):
        for fast, back in SPEEDS:
            left = punch(0.5, "straight", fast, back) + punch(0.5 + fast + back + pause, "straight", fast, back)
            got, strokes = play_hands(left, [])
            assert got == [JAB, JAB], (pause, fast, back, got, [s["reason"] for s in strokes])


def test_double_jab_with_half_return_is_no_worse_with_the_rules_on():
    # The hand comes only half way back before the second jab. The detector itself often
    # counts this once, with or without the rules (the second jab is short). That is an
    # old limit and is not checked here. What is checked: the rules never lose a second
    # jab that is found without them. Tried with the defaults and with rule 3 switched on,
    # because rule 3 is the one that looks at how far the hand came back.
    found = 0
    for pause in (0.0, 0.07, 0.13):
        for fast, back in SPEEDS:
            left = [(0.5, fast, "straight"), (0.5 + fast, back / 2, "half"),
                    (0.5 + fast + back / 2 + pause, fast, "straight"), (0.5 + 2 * fast + back / 2 + pause, back, "guard")]
            for fps in (30, 60):
                without, _ = play_hands(left, [], fps=fps, **NO_RULES)
                for rules in ({}, {"trip_window": 0.3}):
                    got, strokes = play_hands(left, [], fps=fps, **rules)
                    assert got == without, (pause, fast, back, fps, rules, got, without, [s["reason"] for s in strokes])
                found += without == [JAB, JAB]
    assert found > 0  # it is found at least sometimes, so the comparison means something


def test_whole_body_moving_is_not_a_punch():
    # Jumping or stepping moves every point together.
    got, _ = play([REST, (1.5, "guard", "guard")], shift_speed=(0.8, -1.5, 0.5))
    assert got == [], got


def test_hand_hidden_then_reappearing_elsewhere_is_not_a_punch():
    # The left wrist disappears for half a second while it moves, like going behind the body.
    hide = lambda t: (15,) if 0.45 < t < 0.95 else ()
    got, _ = play([REST, (0.1, "dropped", "guard"), (0.5, "dropped", "guard"), REST], hide=hide)
    assert got == [], got


def test_works_at_60_frames_per_second():
    got, _ = play([REST, (FAST, "straight", "guard"), (BACK, "guard", "guard"),
                   (FAST, "guard", "hook"), (BACK, "guard", "guard"), REST], fps=60)
    assert got == [("left", "jab", True), ("right", "hook", False)], got


def test_works_at_20_frames_per_second():
    got, _ = play([REST, (FAST, "straight", "guard"), (BACK, "guard", "guard"),
                   (FAST, "guard", "straight"), (BACK, "guard", "guard"), REST], fps=20)
    assert got == [("left", "jab", True), ("right", "cross", False)], got


def falling_stroke(strokes, hand):
    """The stroke of this hand that came down furthest in the picture."""
    return min((s for s in strokes if s["hand"] == hand), key=lambda s: s["flat_up"])


def test_shovel_hook_measures_as_starting_low_and_going_up_and_in():
    _, strokes = play([REST, (0.35, "shovel_low", "guard"), (FAST, "shovel_end", "guard"), (BACK, "guard", "guard"), REST])
    shovel = max((s for s in strokes if s["hand"] == "left"), key=lambda s: s["flat_inward"])
    assert shovel["flat_up_start"] < -0.3, shovel  # it starts below the shoulder line
    assert shovel["flat_inward"] > 0.4 and shovel["flat_up"] > 0.4, shovel
    # It only goes up, so its highest point is where it ended.
    assert abs(shovel["flat_peak_up"] - shovel["flat_up"]) < 0.05, shovel


def test_overhand_measures_as_starting_high_and_coming_down_and_in():
    _, strokes = play([REST, (0.3, "guard", "overhand_top"), (FAST, "guard", "overhand_end"), (BACK, "guard", "guard"), REST])
    rise = max((s for s in strokes if s["hand"] == "right"), key=lambda s: s["flat_up"])
    drop = falling_stroke(strokes, "right")
    # The wind-up rises: its highest point is well above where it started.
    assert rise["flat_peak_up"] > 0.5 and rise["flat_up"] > 0.5, rise
    # The punch starts above the shoulder line, comes down and goes inward. It never gets
    # above its own start, so flat_peak_up is 0.
    assert drop["flat_up_start"] > 0.8 and drop["flat_up"] < -0.3 and drop["flat_inward"] > 0.4, drop
    assert drop["flat_peak_up"] < 0.05, drop


def test_hammer_fist_measures_as_starting_above_the_head_and_falling_straight():
    _, strokes = play([REST, (0.3, "guard", "hammer_top"), (FAST, "guard", "hammer_end"), (BACK, "guard", "guard"), REST])
    drop = falling_stroke(strokes, "right")
    # The head is about 1 picture shoulder width above the shoulder line.
    assert drop["flat_up_start"] > 1.2, drop
    assert drop["flat_up"] < -0.5 and abs(drop["flat_inward"]) < 0.2, drop
    assert drop["flat_peak_up"] < 0.05, drop


def test_a_guard_level_punch_has_small_height_measurements():
    # A jab starts at guard height, a little above the shoulder line, and does not rise much.
    _, strokes = play([REST, (FAST, "straight", "guard"), (BACK, "guard", "guard"), REST])
    jab = [s for s in strokes if s["accepted"]][0]
    assert 0.0 < jab["flat_up_start"] < 0.8 and 0.0 <= jab["flat_peak_up"] < 0.5, jab


def test_fist_growing_is_measured_when_the_hand_model_sees_it():
    # A jab, with a made-up hand that doubles in size as the fist comes at the camera.
    # With no hand data the fist measurements must be marked as not seen.
    for with_hands in (True, False):
        clf = PunchClassifier()
        clf.aspect = 1.0
        left, t, strokes = POSES["guard"], 0.0, []
        for seconds, name in [(0.4, "guard"), (FAST, "straight"), (BACK, "guard"), (0.4, "guard")]:
            n = max(1, round(seconds * 30))
            for i in range(1, n + 1):
                t += 1 / 30
                now = blend(left, POSES[name], i / n)
                world, image = frame(now, POSES["guard"])
                out = 1.0 + (-now[0][2] - 0.22) / 0.40  # 1 in guard, 2 with the arm fully out
                palm = np.array([[0.0, 0.0], [0.02, 0.03], [0.0, 0.035], [-0.02, 0.03], [-0.035, 0.02]]) * out
                hands = np.full((2, 21, 2), np.nan)
                hands[0, [0, 5, 9, 13, 17]] = image[15, :2] + palm
                strokes += clf.update(world, image, t, hands if with_hands else None)
            left = POSES[name]
        jab = [s for s in strokes if s["accepted"]][0]
        if with_hands:
            assert jab["fist_seen"] == 1 and jab["fist_max"] > 1.3 * jab["fist_start"], jab
        else:
            assert jab["fist_seen"] == 0, jab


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
