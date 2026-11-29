"""Punch detection and classification.

How it works, in short:

1. Each wrist is tracked in 3D relative to the middle of the shoulders, measured in
   shoulder widths. So it does not matter how far you stand from the camera, and moving
   or jumping with your whole body does not count as a punch.
2. A "stroke" is one fast movement of a hand: it starts when the wrist speeds up and
   ends when it slows down or turns back.
3. When a stroke ends we look at where the hand went and what the elbow did:

   straight (jab or cross)  the hand went towards the camera and the arm straightened
   hook                     the hand went across the body with the elbow still bent
   uppercut                 the hand went up and forward with the elbow still bent

   Dropping the hand, pulling it back, or moving it out to the side is rejected.
4. A straight from the lead hand is a jab, from the rear hand a cross.

Axes used here: x = image right, up = towards the ceiling, fwd = towards the camera.
All numbers that decide things are in RULES below so they are easy to tune.
"""

import math
from collections import deque

import numpy as np

L_SHOULDER, R_SHOULDER = 11, 12
L_ELBOW, R_ELBOW = 13, 14
L_WRIST, R_WRIST = 15, 16
HANDS = {
    "left": (L_SHOULDER, L_ELBOW, L_WRIST),
    "right": (R_SHOULDER, R_ELBOW, R_WRIST),
}

RULES = {
    # A stroke must reach this wrist speed (shoulder widths per second) to count.
    "threshold": 4.5,
    # A stroke starts when the speed passes this fraction of the threshold.
    "start_fraction": 0.5,
    # A stroke is judged as soon as the speed falls to this fraction of its peak. A fist slows
    # sharply when the arm reaches full length, so this is about the moment of impact.
    # Lower waits longer (more certain, more lag). Higher fires sooner.
    "end_fraction": 0.7,
    # The hand must travel at least this far (shoulder widths).
    "min_travel": 0.45,
    # Minimum time between two punches from the same hand (seconds).
    "cooldown": 0.18,
    # Longest a single stroke can last (seconds).
    "max_duration": 0.6,
    # Wrist, elbow and shoulder must be at least this visible.
    "min_visibility": 0.3,
    # A hand hidden for longer than this is forgotten and starts again.
    "max_gap": 0.12,
    # Position smoothing, 0 to 1. Higher follows the camera more closely.
    "smoothing": 0.6,
    # Elbow angle (degrees). 180 is a straight arm.
    "straight_elbow": 140.0,
    "bent_elbow": 135.0,
    "min_extension": 25.0,
    # A movement that finishes this close to where the hand normally rests (your guard)
    # is the hand coming home, not a punch. In shoulder widths.
    "guard_radius": 0.35,
    # An uppercut must finish at least this far in front of the shoulders.
    "uppercut_reach": 0.7,
    # A hook must bring the wrist to about the centre line of the body (0 = centre line,
    # negative = still on its own side).
    "hook_cross": -0.1,
}

IDLE, ACTIVE, RECOVER = 0, 1, 2


def elbow_angle(shoulder, elbow, wrist):
    """Angle at the elbow in degrees. 180 means the arm is straight."""
    a = shoulder - elbow
    b = wrist - elbow
    na, nb = np.linalg.norm(a), np.linalg.norm(b)
    if na < 1e-6 or nb < 1e-6:
        return 180.0
    cos = float(np.clip(np.dot(a, b) / (na * nb), -1.0, 1.0))
    return math.degrees(math.acos(cos))


def classify(d, elbow_start, elbow_end, end, rest=None, rules=RULES):
    """Decide what a finished stroke was.

    d            movement of the wrist as (inward, up, forward), in shoulder widths
    elbow_start  elbow angle when the stroke began
    elbow_end    elbow angle at the furthest point of the stroke
    end          where the wrist finished, relative to the middle of the shoulders
    rest         where this hand normally rests (the guard), if known

    Returns (kind, reason). kind is "straight", "hook", "uppercut", "punch" or None.
    """
    inw, up, fwd = float(d[0]), float(d[1]), float(d[2])
    travel = math.sqrt(inw * inw + up * up + fwd * fwd)
    if travel < rules["min_travel"]:
        return None, "short"
    if up < -0.5 * travel:
        return None, "downward"  # the hand was dropped
    if fwd < -0.5 * travel:
        return None, "retract"  # the hand was pulled back
    if inw < -0.5 * travel:
        return None, "outward"  # the hand moved out to the side

    extension = elbow_end - elbow_start
    bent = elbow_end < rules["bent_elbow"]

    if up >= 0.55 * travel and bent and end[2] >= rules["uppercut_reach"]:
        return "uppercut", ""
    # Checked after the uppercut on purpose: an uppercut finishes just in front of the guard,
    # and is told apart from "hands back up" by how far forward it reaches.
    if rest is not None and float(np.linalg.norm(np.asarray(end) - rest)) < rules["guard_radius"]:
        return None, "return"  # the hand came back to the guard
    if elbow_end >= rules["straight_elbow"] and extension >= rules["min_extension"] and fwd >= 0.25 * travel:
        return "straight", ""
    if fwd >= 0.6 * travel and elbow_end >= 120.0:
        return "straight", ""
    if inw >= 0.45 * travel and elbow_end < rules["straight_elbow"] and end[0] >= rules["hook_cross"]:
        return "hook", ""
    if up >= 0.7 * travel:
        return None, "raise"  # arm lifted, not a punch
    if fwd >= 0.35 * travel or (inw >= 0.35 * travel and end[0] >= rules["hook_cross"]):
        return "punch", ""  # a punch, but not clearly one type
    return None, "unclear"


class _Hand:
    def __init__(self):
        self.last_accept = -1e9
        self.rest = None  # where this hand sits when it is not moving
        self.reset()

    def reset(self):
        self.state = IDLE
        self.pos = None
        self.speed = 0.0
        self.vel = np.zeros(3)
        self.last_t = None
        self.history = deque()
        self.elbow = 180.0
        self.flat = np.zeros(4)


class PunchClassifier:
    """Feed it one frame at a time with update(); it returns finished strokes."""

    def __init__(self, stance="orthodox", model=None, angle=0.0, **overrides):
        """model: a trained PunchModel (see learner.py). Without one, the written rules are used.
        angle: degrees the camera is off to your left (negative = to your right). 0 = facing it."""
        self.rules = dict(RULES)
        self.rules.update({k: v for k, v in overrides.items() if v is not None})
        self.stance = stance
        self.model = model
        self.angle = math.radians(angle)
        self.aspect = 4.0 / 3.0  # width / height of the camera picture; the tracker sets it
        self.scale2 = None  # shoulder width as seen in the flat picture
        self.hands = {"left": _Hand(), "right": _Hand()}
        self.shoulder_width = None

    # The lead hand is the one in front: left for orthodox, right for southpaw.
    @property
    def lead_hand(self):
        return "left" if self.stance == "orthodox" else "right"

    @property
    def threshold(self):
        return self.rules["threshold"]

    @threshold.setter
    def threshold(self, value):
        self.rules["threshold"] = max(1.0, value)

    def speed(self, hand):
        return self.hands[hand].speed

    def reset(self):
        for h in self.hands.values():
            h.reset()

    def update(self, world, image, t):
        """world: 33 x 3 array of MediaPipe world landmarks (metres).
        image: 33 x 3 array of (x, y, visibility) in the camera picture, x and y from 0 to 1.
        t: time in seconds.
        Returns a list of stroke dictionaries. Accepted punches have "accepted": True."""
        world = np.asarray(world, dtype=float)
        image = np.asarray(image, dtype=float)
        if self.angle:
            # Turn the 3D points so "forward" means the way you face, not towards the lens.
            c, s = math.cos(self.angle), math.sin(self.angle)
            x, z = world[:, 0].copy(), world[:, 2].copy()
            world = world.copy()
            world[:, 0] = x * c - z * s
            world[:, 2] = x * s + z * c
        width = float(np.linalg.norm(world[L_SHOULDER] - world[R_SHOULDER]))
        if width < 0.05:
            return []
        if self.shoulder_width is None:
            self.shoulder_width = width
        else:
            self.shoulder_width += 0.1 * (width - self.shoulder_width)
        mid = (world[L_SHOULDER] + world[R_SHOULDER]) / 2.0
        # The same points in the flat camera picture, with x scaled so both axes match.
        flat = image[:, :2] * np.array([self.aspect, 1.0])
        width2 = float(np.linalg.norm(flat[L_SHOULDER] - flat[R_SHOULDER]))
        # Turning side on makes the shoulders look narrow, so keep the widest seen lately.
        self.scale2 = width2 if self.scale2 is None else max(width2, self.scale2 * 0.998)
        self.flat, self.flat_mid = flat, (flat[L_SHOULDER] + flat[R_SHOULDER]) / 2.0

        strokes = []
        for name, (i_sh, i_el, i_wr) in HANDS.items():
            stroke = self._update_hand(name, world, image, mid, i_sh, i_el, i_wr, t)
            if stroke is not None:
                strokes.append(stroke)
        return strokes

    def _visible(self, image, i_sh, i_el, i_wr):
        need = self.rules["min_visibility"]
        if min(image[i_sh][2], image[i_el][2], image[i_wr][2]) < need:
            return False
        x, y = image[i_wr][0], image[i_wr][1]
        # A wrist outside the picture is a guess by the model, so do not trust it.
        return -0.05 <= x <= 1.05 and -0.05 <= y <= 1.05

    def _update_hand(self, name, world, image, mid, i_sh, i_el, i_wr, t):
        r = self.rules
        h = self.hands[name]
        if not self._visible(image, i_sh, i_el, i_wr):
            if h.last_t is not None and t - h.last_t > r["max_gap"]:
                h.reset()
            return None

        rel = (world[i_wr] - mid) / self.shoulder_width
        # Which way is "inward" for this hand: from its shoulder towards the body centre line.
        side = 1.0 if mid[0] >= world[i_sh][0] else -1.0
        raw = np.array([rel[0] * side, -rel[1], -rel[2]])  # (inward, up, forward)
        angle = elbow_angle(world[i_sh], world[i_el], world[i_wr])
        # Flat-picture measurements (inward, up), in picture shoulder widths. These do not
        # depend on the camera's guess at depth, which is its weakest measurement.
        side2 = 1.0 if self.flat_mid[0] >= self.flat[i_sh][0] else -1.0
        flip = np.array([side2, -1.0]) / max(self.scale2, 1e-6)
        wrist2 = (self.flat[i_wr] - self.flat_mid) * flip
        fore2 = (self.flat[i_wr] - self.flat[i_el]) * flip  # the forearm as an arrow
        flat_now = np.concatenate([wrist2, fore2])

        if h.pos is None or t - h.last_t > r["max_gap"]:
            h.reset()
            h.pos, h.last_t, h.elbow, h.flat = raw, t, angle, flat_now
            h.history.append((t, raw, angle, flat_now))
            return None
        dt = t - h.last_t
        if dt <= 0:
            return None

        new_pos = h.pos + r["smoothing"] * (raw - h.pos)
        # Speed is smoothed a little too, so one shaky frame cannot start or end a stroke.
        h.vel = h.vel + 0.7 * ((new_pos - h.pos) / dt - h.vel)
        h.speed = float(np.linalg.norm(h.vel))
        h.pos, h.last_t = new_pos, t
        h.elbow += r["smoothing"] * (angle - h.elbow)
        h.flat = h.flat + r["smoothing"] * (flat_now - h.flat)

        start_speed = r["start_fraction"] * r["threshold"]
        stroke = None

        if h.state == IDLE:
            if h.speed > start_speed and h.history:
                # Start the stroke from where the hand was just before it sped up.
                h.onset_t, h.onset_pos, h.onset_elbow, h.onset_flat = h.history[0]
                h.peak = h.speed
                h.far = 0.0
                h.far_pos, h.far_elbow, h.far_flat = h.pos, h.elbow, h.flat
                h.state = ACTIVE
                self._track_far(h)
            else:
                if h.speed < 1.0:
                    # The hand is still: remember this as its resting place.
                    k = 1.0 - math.exp(-dt / 1.0)
                    h.rest = h.pos if h.rest is None else h.rest + k * (h.pos - h.rest)
                h.history.append((t, h.pos, h.elbow, h.flat))
                while h.history and t - h.history[0][0] > 0.1:
                    h.history.popleft()

        elif h.state == ACTIVE:
            h.peak = max(h.peak, h.speed)
            self._track_far(h)
            dist = float(np.linalg.norm(h.pos - h.onset_pos))
            # The stroke is judged the moment the hand starts to slow (see end_fraction),
            # has started coming back, or has gone on too long. It must have reached punch
            # speed first, so a slow start is not cut off early.
            slowed = h.speed < r["end_fraction"] * h.peak and h.peak >= 0.7 * r["threshold"]
            ended = slowed or dist < h.far - 0.15 or t - h.onset_t > r["max_duration"]
            if ended:
                stroke = self._finish(name, h, t)
                h.direction = h.far_pos - h.onset_pos
                h.recover_t = t
                h.state = RECOVER
                if float(np.dot(h.vel, h.direction)) <= 0.0:
                    self._to_idle(h, t)  # already on its way back

        elif h.state == RECOVER:
            # Wait for the hand to stop or turn back before looking for the next stroke.
            self._track_far(h)
            turned = float(np.dot(h.vel, h.direction)) <= 0.0
            if h.speed < start_speed or turned or t - h.recover_t > 0.5:
                self._to_idle(h, t)

        return stroke

    @staticmethod
    def _to_idle(h, t):
        # The next stroke starts from the furthest point of this one. That is where the hand
        # turns round, so a punch thrown straight after another movement keeps its full length.
        h.state = IDLE
        h.history.clear()
        h.history.append((t, h.far_pos, h.far_elbow, h.far_flat))

    @staticmethod
    def _track_far(h):
        dist = float(np.linalg.norm(h.pos - h.onset_pos))
        if dist >= h.far:
            h.far = dist
            h.far_pos, h.far_elbow, h.far_flat = h.pos, h.elbow, h.flat

    def _finish(self, name, h, t):
        r = self.rules
        if h.peak < 0.7 * r["threshold"]:
            return None  # too slow to be worth reporting at all
        d = h.far_pos - h.onset_pos
        stroke = {
            "hand": name,
            "lead": name == self.lead_hand,
            "accepted": False,
            "technique": "",
            "reason": "",
            "time": t,
            "peak_speed": h.peak,
            "travel": float(np.linalg.norm(d)),
            "inward": float(d[0]),
            "up": float(d[1]),
            "forward": float(d[2]),
            "elbow_start": h.onset_elbow,
            "elbow_end": h.far_elbow,
            "end_inward": float(h.far_pos[0]),
            "end_up": float(h.far_pos[1]),
            "end_forward": float(h.far_pos[2]),
            "duration": t - h.onset_t,
            # Flat-picture measurements: how the wrist moved, and the forearm at the start and end.
            "flat_inward": float(h.far_flat[0] - h.onset_flat[0]),
            "flat_up": float(h.far_flat[1] - h.onset_flat[1]),
            "fore_in_start": float(h.onset_flat[2]),
            "fore_up_start": float(h.onset_flat[3]),
            "fore_in_end": float(h.far_flat[2]),
            "fore_up_end": float(h.far_flat[3]),
            "intensity": min(h.peak / (2.5 * r["threshold"]), 1.0),
            "confidence": 0.0,
        }
        if h.peak < r["threshold"]:
            stroke["reason"] = "slow"
            return stroke
        if self.model is not None:
            # Trained on your own punches: it decides the type, or that this is not a punch.
            kind, confidence = self.model.predict(stroke)
            reason = "not a punch" if kind is None else ""
            stroke["intensity"] = min(h.peak / self.model.speed_ref, 1.0)
        else:
            kind, reason = classify(d, h.onset_elbow, h.far_elbow, h.far_pos, h.rest, r)
            confidence = 0.5 if kind == "punch" else 1.0
        if kind is None:
            stroke["reason"] = reason
            return stroke
        if t - h.last_accept < r["cooldown"]:
            stroke["reason"] = "cooldown"
            return stroke
        h.last_accept = t
        if kind == "straight":
            kind = "jab" if stroke["lead"] else "cross"
        stroke["technique"] = kind
        stroke["accepted"] = True
        stroke["confidence"] = confidence
        return stroke
