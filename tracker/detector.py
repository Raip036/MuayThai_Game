"""Punch detection and classification.

How it works, in short:

1. Each wrist is tracked in 3D relative to the middle of the shoulders, measured in
   shoulder widths. So it does not matter how far you stand from the camera, and moving
   or jumping with your whole body does not count as a punch.
2. A "stroke" is one fast movement of a hand: it starts when the wrist speeds up and
   ends when it slows down or turns back.
3. While a stroke is still moving, an "early hit" is reported as soon as it is clearly
   a punch, so the game can react before the stroke ends (see _early_hit).
4. When a stroke ends it is named. With a trained model (learner.py, used once you have
   recordings) the model decides. Without one, the written rules in classify() look at
   where the hand went and what the elbow did:

   straight (jab or cross)  the hand went towards the camera and the arm straightened
   hook                     the hand went across the body with the elbow still bent
   uppercut                 the hand went up and forward with the elbow still bent

   Dropping the hand, pulling it back, or moving it out to the side is rejected.
   The written rules only know these three. A trained model can also name a shovel hook
   ("shovel"), an overhand and a hammer fist ("hammer") if it was trained on examples of
   them. To tell the last two from a hand that simply drops, every stroke also records
   how high the wrist started in the picture and how high it got (flat_up_start and
   flat_peak_up in _finish).
5. A straight from the lead hand is a jab, from the rear hand a cross. Every other punch
   keeps its name and is told apart by the "lead" flag (lead hook, rear overhand).
6. A few checks then stop one movement counting twice (cooldown, and the other hand
   being thrown about by the punch, see _blocked).

Axes used here: x = image right, up = towards the ceiling, fwd = towards the camera.
All numbers that decide things are in RULES below so they are easy to tune.
"""

import math
from collections import deque

import numpy as np

from hands import fist_size

L_SHOULDER, R_SHOULDER = 11, 12
L_ELBOW, R_ELBOW = 13, 14
L_WRIST, R_WRIST = 15, 16
HANDS = {
    "left": (L_SHOULDER, L_ELBOW, L_WRIST),
    "right": (R_SHOULDER, R_ELBOW, R_WRIST),
}
# The body model's rough hand points: (pinky, index) for each hand.
FINGERS = {"left": (17, 19), "right": (18, 20)}

RULES = {
    # A stroke must reach this wrist speed (shoulder widths per second) to count.
    "threshold": 4.5,
    # A stroke starts when the speed passes this fraction of the threshold.
    "start_fraction": 0.5,
    # A stroke is judged as soon as the speed falls to this fraction of its peak. A fist slows
    # sharply when the arm reaches full length, so this is about the moment of impact.
    # Lower waits longer (more certain, more lag). Higher fires sooner.
    "end_fraction": 0.7,
    # How many frames in a row the speed must stay under that before the stroke is judged.
    # 1 is fastest. 2 stops one shaky frame from cutting a punch into pieces, which on a
    # real recording happened often enough to lose a third of the straight punches.
    "end_frames": 2,
    # The hand must travel at least this far (shoulder widths).
    "min_travel": 0.45,
    # Minimum time between two punches from the same hand (seconds).
    "cooldown": 0.18,
    # The next five numbers stop one punch being counted twice. They are applied after the
    # naming step, in _blocked. Every one of them works by refusing a punch that follows
    # another one closely, which is also what the second punch of a combination does. The
    # recordings hold single punches only, so the risk was checked two ways: made-up
    # combinations (tests/test_detector.py), and recorded single punches moved closer together
    # in time. Only rule 1 is switched on.
    #
    # Rule 1, "other hand". Two hands cannot both land inside this time (seconds). When one
    # hand punches, the shoulders turn and the other hand is thrown about at the same
    # moment. In pad work a punch from the wrong hand fails the combination, so these
    # matter. In the recordings such an extra came 0 to 0.10 s after the real punch.
    # Risk: the second punch of a fast one-two. A real one lands 0.2 to 0.3 s after the
    # first, but the two are not judged with the same delay, so the gap between the two
    # reports can be about 0.07 s shorter. At 0.15 this rule refused some recorded crosses
    # placed 0.2 and 0.25 s after a jab, and one real rear uppercut that came just after a
    # false jab. At 0.08 it refused none of those and still removed 5 of the 6 extras that
    # 0.15 removed. Do not raise it past 0.1. 0 switches it off.
    "other_hand_gap": 0.08,
    # Rule 2, "dragged". SWITCHED OFF (drag_window 0). For drag_window seconds after one
    # hand lands, the other hand only counts if its wrist moved at least drag_move across
    # the camera picture (picture shoulder widths). A cross thrown at the lens hardly moves
    # in the picture, and with 0.5 s this rule refused about 1 in 10 recorded crosses
    # placed 0.2 to 0.25 s after a jab. With the present model it removed 1 extra punch in
    # 180. To try it again set drag_window to 0.5.
    "drag_window": 0.0,
    "drag_move": 0.2,
    # Rule 3, "same trip". SWITCHED OFF (trip_window 0). One punch per trip from the guard:
    # for trip_window seconds after a hand lands, its next punch must start at least
    # trip_return of the way back to where the last one started (0.25 = a quarter of the
    # way back). It catches one punch cut into two movements.
    # Why it is off: "back" is measured as distance from where the last punch started, and
    # a hook is loaded from a different place than a jab. At 0.6 s this rule refused about
    # 1 in 6 recorded lead hooks placed 0.5 s after a jab. At 0.3 s it no longer did that,
    # but it still refused a real hook whenever the model had just counted the hook's
    # wind-up as a punch. Against that it removed 1 extra punch in 180, and the cooldown
    # above already covers the first 0.18 s. A made-up double jab passes with it on. To
    # try it again set trip_window to 0.3, not more.
    "trip_window": 0.0,
    "trip_return": 0.25,
    # An early "hit" is reported while the hand is still moving, as soon as it has reached
    # punch speed and gone this far (shoulder widths) towards the target. The game reacts
    # to the hit straight away. The punch is named a few frames later, when it is judged.
    "hit_travel": 0.3,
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


def going_away(inward, up, forward):
    """True when a movement is mainly down, backwards or out to the side: the wind-up before
    a punch, or the hand coming back after one. Only the biggest of the three directions
    decides. A hook travels inward and a little backward, and a cross goes forward and a
    little outward. Those are punches, because their main direction is towards the target."""
    biggest = max((inward, up, forward), key=abs)
    return biggest < 0.0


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
    if going_away(inw, up, fwd):
        if -up >= max(-fwd, -inw):
            return None, "downward"  # the hand was dropped
        if -fwd >= -inw:
            return None, "retract"  # the hand was pulled back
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
        self.last_hit = -1e9
        self.last_onset = None  # where this hand's last accepted punch started
        self.last_travel = 0.0  # and how far it went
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
        self.flat = np.zeros(10)
        self.fist = None  # size of the fist in the picture, from the hand model
        self.fist_t = -1e9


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
        self.hits = []  # early hits found by the latest update(), see _early_hit
        self.next_id = 1  # every stroke gets a number, so a hit can be matched to its name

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

    def update(self, world, image, t, hands=None):
        """world: 33 x 3 array of MediaPipe world landmarks (metres).
        image: 33 x 3 array of (x, y, visibility) in the camera picture, x and y from 0 to 1.
               A fourth column, if present, is the picture-based depth of each point.
        t: time in seconds.
        hands: optional 2 x 21 x 2 array from HandTracker.find (left hand, right hand).
        Returns a list of stroke dictionaries. Accepted punches have "accepted": True.
        After each call, self.hits holds any early hits from this frame."""
        self.hits = []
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
        self.hands_now = hands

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
        upper2 = (self.flat[i_el] - self.flat[i_sh]) * flip  # the upper arm as an arrow
        # How far the wrist is from its own shoulder in the picture. In guard it is close.
        reach2 = float(np.linalg.norm(self.flat[i_wr] - self.flat[i_sh])) / max(self.scale2, 1e-6)
        # How far this shoulder is turned towards the camera, compared with the other one.
        # Throwing a straight punch turns the punching shoulder forward.
        other = R_SHOULDER if i_sh == L_SHOULDER else L_SHOULDER
        turn = float(world[other][2] - world[i_sh][2]) / self.shoulder_width
        # Size of the hand in the picture from the body model's three hand points. Rough,
        # but always there. A hand coming at the lens looks bigger.
        i_pinky, i_index = FINGERS[name]
        hand2 = float(np.linalg.norm(self.flat[i_index] - self.flat[i_pinky])
                      + np.linalg.norm(self.flat[i_index] - self.flat[i_wr])
                      + np.linalg.norm(self.flat[i_pinky] - self.flat[i_wr])) / max(self.scale2, 1e-6)
        # The body model's second depth estimate, which comes with the picture points and
        # is worked out differently from the 3D one. Wrist against shoulders, positive
        # towards the camera, in picture shoulder widths. Zero if it was not supplied.
        depth2 = 0.0
        if image.shape[1] > 3:
            shoulders_z = (image[L_SHOULDER][3] + image[R_SHOULDER][3]) / 2.0
            depth2 = -float(image[i_wr][3] - shoulders_z) * self.aspect / max(self.scale2, 1e-6)
        flat_now = np.concatenate([wrist2, fore2, upper2, [reach2, turn, hand2, depth2]])
        # Size of the fist from the hand model, when it found this hand in this frame.
        fist_now = None
        if self.hands_now is not None:
            fist_now = fist_size(self.hands_now[0 if name == "left" else 1], self.aspect)
            if fist_now is not None:
                fist_now /= max(self.scale2, 1e-6)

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
        if fist_now is not None:
            fresh = h.fist is not None and t - h.fist_t < 0.3
            h.fist = h.fist + r["smoothing"] * (fist_now - h.fist) if fresh else fist_now
            h.fist_t = t
        fist_seen = h.fist is not None and t - h.fist_t < 0.25

        start_speed = r["start_fraction"] * r["threshold"]
        stroke = None

        if h.state == IDLE:
            if h.speed > start_speed and h.history:
                # Start the stroke from where the hand was just before it sped up.
                h.onset_t, h.onset_pos, h.onset_elbow, h.onset_flat = h.history[0]
                h.peak = h.speed
                h.far = 0.0
                h.far_pos, h.far_elbow, h.far_flat = h.pos, h.elbow, h.flat
                # The highest the wrist gets in the picture during the stroke.
                h.top_flat = max(float(h.onset_flat[1]), float(h.flat[1]))
                h.id, self.next_id = self.next_id, self.next_id + 1
                h.hit_sent = False
                h.slow_frames = 0
                # The fist's size as the stroke starts, and the biggest it gets during it.
                h.fist_start = h.fist if fist_seen else None
                h.fist_max = h.fist_start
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
            h.top_flat = max(h.top_flat, float(h.flat[1]))
            self._track_far(h)
            if fist_now is not None:
                h.fist_max = h.fist if h.fist_max is None else max(h.fist_max, h.fist)
            dist = float(np.linalg.norm(h.pos - h.onset_pos))
            if not h.hit_sent and self._early_hit(h, t):
                h.hit_sent = True
                h.last_hit = t
                self.hits.append({"id": h.id, "hand": name, "lead": name == self.lead_hand,
                                  "time": t, "intensity": self._intensity(h.peak)})
            # The stroke is judged the moment the hand starts to slow (see end_fraction),
            # has started coming back, or has gone on too long. It must have reached punch
            # speed first, so a slow start is not cut off early.
            slow_now = h.speed < r["end_fraction"] * h.peak and h.peak >= 0.7 * r["threshold"]
            h.slow_frames = h.slow_frames + 1 if slow_now else 0
            slowed = h.slow_frames >= r["end_frames"]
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

    def _intensity(self, peak):
        # With a trained model, full power is your own hard-punch speed.
        full = self.model.speed_ref if self.model is not None else 2.5 * self.rules["threshold"]
        return min(peak / full, 1.0)

    def _other(self, name):
        return self.hands["right" if name == "left" else "left"]

    def _blocked(self, name, h, t):
        """Says why a stroke cannot be a new punch whatever it looks like, or "" if it can.
        The model judges each stroke on its own. These rules look at what happened just
        before, and at what a body can do. The numbers, why each rule exists and what each
        one risks are in RULES at the top of this file.

        "other hand"  the other hand landed a moment ago. Nobody lands both hands at once.
        "dragged"     the other hand landed recently and this wrist has hardly moved in the
                      camera picture. Switched off by default.
        "same trip"   this hand landed a moment ago and has not come a quarter of the way
                      back since. Switched off by default."""
        r = self.rules
        since_other = t - self._other(name).last_accept
        if since_other < r["other_hand_gap"]:
            return "other hand"
        if since_other < r["drag_window"]:
            moved = float(np.linalg.norm(h.far_flat[:2] - h.onset_flat[:2]))
            if moved < r["drag_move"]:
                return "dragged"
        if t - h.last_accept < r["trip_window"] and h.last_onset is not None:
            still_out = float(np.linalg.norm(h.onset_pos - h.last_onset))
            if still_out > (1.0 - r["trip_return"]) * h.last_travel:
                return "same trip"
        return ""

    def _early_hit(self, h, t):
        """True when a stroke in progress already looks like a punch landing: fast enough,
        far enough, and not going down, backwards, out to the side or home to the guard.
        It is a quick guess made before the hand has slowed, so it can be wrong. The full
        judgement still happens in _finish. The rules in _blocked are not applied here on
        purpose: holding the hit back for them made it later and removed almost none of
        the hits that are followed by a rejected stroke."""
        r = self.rules
        if h.peak < r["threshold"] or t - h.last_hit < r["cooldown"]:
            return False
        d = h.pos - h.onset_pos
        travel = float(np.linalg.norm(d))
        if travel < r["hit_travel"]:
            return False
        if going_away(d[0], d[1], d[2]):
            return False  # mainly outward, downward or backward
        if h.rest is not None:
            # A hand that started away from its guard and is closing on it is coming home.
            # (This also holds back the early hit for an uppercut thrown from low. It is
            # still named at the end as usual, a few frames later.)
            start_gap = float(np.linalg.norm(h.onset_pos - h.rest))
            if start_gap > r["guard_radius"] and float(np.linalg.norm(h.pos - h.rest)) < start_gap:
                return False
        return True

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
            "id": h.id,
            "hit": h.hit_sent,  # True if an early hit was already reported for this stroke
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
            # The upper arm at the start and end, the wrist's distance from its shoulder,
            # and how much the punching shoulder turned towards the camera.
            "upper_in_start": float(h.onset_flat[4]),
            "upper_up_start": float(h.onset_flat[5]),
            "upper_in_end": float(h.far_flat[4]),
            "upper_up_end": float(h.far_flat[5]),
            "reach_start": float(h.onset_flat[6]),
            "reach_end": float(h.far_flat[6]),
            "turn": float(h.far_flat[7] - h.onset_flat[7]),
            # Looming: how big the hand looked at the start and end (rough, from the body
            # model), the second depth estimate at the start and end, and the fist's size
            # from the hand model at the start and at its biggest. fist_seen is 1 only when
            # the hand model saw the fist at both moments.
            "hand_start": float(h.onset_flat[8]),
            "hand_end": float(h.far_flat[8]),
            "depth_start": float(h.onset_flat[9]),
            "depth_end": float(h.far_flat[9]),
            "fist_start": float(h.fist_start or 0.0),
            "fist_max": float(h.fist_max or 0.0),
            "fist_seen": int(h.fist_start is not None and h.fist_max is not None),
            # Height in the flat picture, in picture shoulder widths. Where the wrist was
            # when the stroke started, measured up from the line through the shoulders
            # (above 0 = above the shoulders), and how far above that start it got at its
            # highest (0 if it never rose). An overhand rises before it drops, and a hammer
            # fist starts above the head, so these tell them from a hand that just drops.
            "flat_up_start": float(h.onset_flat[1]),
            "flat_peak_up": float(h.top_flat - h.onset_flat[1]),
            "intensity": self._intensity(h.peak),
            "confidence": 0.0,
        }
        if h.peak < r["threshold"]:
            stroke["reason"] = "slow"
            return stroke
        if self.model is not None:
            # Trained on your own punches: it decides the type, or that this is not a punch.
            kind, confidence = self.model.predict(stroke)
            reason = "not a punch" if kind is None else ""
        else:
            kind, reason = classify(d, h.onset_elbow, h.far_elbow, h.far_pos, h.rest, r)
            confidence = 0.5 if kind == "punch" else 1.0
        if kind is None:
            stroke["reason"] = reason
            return stroke
        if t - h.last_accept < r["cooldown"]:
            stroke["reason"] = "cooldown"
            return stroke
        blocked = self._blocked(name, h, t)
        if blocked:
            stroke["reason"] = blocked
            return stroke
        h.last_accept = t
        h.last_onset, h.last_travel = h.onset_pos, stroke["travel"]
        # A straight is sent as a jab or a cross. Every other kind keeps its own name
        # (hook, uppercut, shovel, overhand, hammer, punch) and the "lead" flag says which hand.
        if kind == "straight":
            kind = "jab" if stroke["lead"] else "cross"
        stroke["technique"] = kind
        stroke["accepted"] = True
        stroke["confidence"] = confidence
        return stroke
