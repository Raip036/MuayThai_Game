"""Checks for the punch rules using made-up body positions. Run: python test_detector.py

These use ideal, noise-free movements. They prove the logic does what it says; they do not
prove it works on a real person. Use the testing checklist in the README for that.
"""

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
}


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
    image[:, 0] = 0.5 + world[:, 0] * 0.5
    image[:, 1] = 0.6 + world[:, 1] * 0.5
    for i in hidden:
        image[i, 2] = 0.0
    return world, image


def blend(a, b, k):
    k = k * k * (3 - 2 * k)  # ease in and out, like a real movement
    return tuple(tuple(np.array(pa) + k * (np.array(pb) - np.array(pa))) for pa, pb in zip(a, b))


def play(steps, stance="orthodox", fps=30, shift_speed=(0.0, 0.0, 0.0), hide=None):
    """steps: list of (seconds, left_pose_name, right_pose_name). Returns accepted punches and all strokes."""
    clf = PunchClassifier(stance=stance)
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


REST = (0.4, "guard", "guard")
FAST, BACK = 0.15, 0.22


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
