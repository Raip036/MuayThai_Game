"""Pretends to be the tracker, so you can work on the game without a camera.

Run:  python fake_sender.py                  then type a command and press Enter
      python fake_sender.py --auto           throws random punches by itself (the six basic ones)
      python fake_sender.py --auto --extra   the same, with the extra punches mixed in

Commands:  j jab   c cross   lh lead hook   rh rear hook   lu lead uppercut   ru rear uppercut
           ls lead shovel hook   rs rear shovel hook   ro rear overhand   rhf rear hammer fist
           a  switch automatic punches on or off          q quit

Like the tracker, it first tells a game that connects which punches it can send. It
always lists all seven names. The typed commands for the extra punches work with or
without --extra, which only decides what --auto throws.
"""

import argparse
import math
import random
import threading
import time

from events import ALL_TECHNIQUES, EventServer

# A standing figure in guard, as [x, y] in the mirrored picture (your left is on the left).
BASE = {
    0: (0.50, 0.20), 1: (0.485, 0.185), 2: (0.48, 0.185), 3: (0.475, 0.185),
    4: (0.515, 0.185), 5: (0.52, 0.185), 6: (0.525, 0.185), 7: (0.46, 0.195), 8: (0.54, 0.195),
    9: (0.49, 0.225), 10: (0.51, 0.225),
    11: (0.41, 0.33), 12: (0.59, 0.33), 13: (0.37, 0.47), 14: (0.63, 0.47),
    15: (0.43, 0.30), 16: (0.57, 0.30),
    17: (0.435, 0.275), 18: (0.565, 0.275), 19: (0.44, 0.27), 20: (0.56, 0.27),
    21: (0.445, 0.285), 22: (0.555, 0.285),
    23: (0.44, 0.62), 24: (0.56, 0.62), 25: (0.43, 0.80), 26: (0.57, 0.80),
    27: (0.42, 0.96), 28: (0.58, 0.96), 29: (0.425, 0.985), 30: (0.575, 0.985),
    31: (0.395, 0.99), 32: (0.605, 0.99),
}
# Where the left wrist and elbow go at the end of each punch (right hand is mirrored).
TARGETS = {
    "jab": ((0.47, 0.31), (0.44, 0.34)),
    "cross": ((0.47, 0.31), (0.44, 0.34)),
    "hook": ((0.53, 0.31), (0.40, 0.31)),
    "uppercut": ((0.48, 0.24), (0.42, 0.40)),
    "shovel": ((0.49, 0.41), (0.42, 0.50)),  # up and in, to the body
    "overhand": ((0.50, 0.21), (0.44, 0.25)),  # head height, on the centre line
    "hammer": ((0.47, 0.24), (0.43, 0.37)),  # chin height
}
# Where the left wrist and elbow go first, for the punches that come down from above.
WIND_UPS = {
    "overhand": ((0.41, 0.13), (0.35, 0.30)),
    "hammer": ((0.45, 0.07), (0.40, 0.23)),
}
HAND_POINTS = {"left": (15, 13, (17, 19, 21)), "right": (16, 14, (18, 20, 22))}
COMMANDS = {
    "j": ("jab", True), "c": ("cross", False), "lh": ("hook", True), "rh": ("hook", False),
    "lu": ("uppercut", True), "ru": ("uppercut", False),
}
EXTRA_COMMANDS = {
    "ls": ("shovel", True), "rs": ("shovel", False), "ro": ("overhand", False), "rhf": ("hammer", False),
}
# The real tracker gives no early hit for a movement that goes mainly downward, so these
# two arrive as an event with "early" false. The game has to react to the event.
NO_EARLY_HIT = ("overhand", "hammer")
# Raising the hand to throw one of them is a fast upward movement, and that usually does
# set off an early hit of its own, with a different id and no named punch after it. With a
# made-up person in the tests this happened on 155 of 160 repetitions. So that is sent too,
# this often. The game must not take that hit for the punch.
STRAY_HIT_CHANCE = 0.9
PUNCH_SECONDS = 0.36


def mirror(p):
    return (1.0 - p[0], p[1])


def lerp(a, b, k):
    return (a[0] + (b[0] - a[0]) * k, a[1] + (b[1] - a[1]) * k)


def arm_at(technique, hand, raw):
    """Where the wrist and elbow of a punching arm are, and how far the wrist has moved from
    the guard. raw runs from 0 to 1 over the whole punch: out in the first third, back in
    the rest. An overhand or a hammer fist goes up to its wind-up first, then down."""
    wrist_i, elbow_i, _ = HAND_POINTS[hand]
    side = mirror if hand == "right" else (lambda p: p)
    guard = (BASE[wrist_i], BASE[elbow_i])
    target = tuple(side(p) for p in TARGETS[technique])
    going_out = raw < 1 / 3
    k = raw * 3 if going_out else 1 - (raw - 1 / 3) * 1.5  # out fast, back slower
    k = max(0.0, min(1.0, k))
    start = guard
    if going_out and technique in WIND_UPS:
        wind_up = tuple(side(p) for p in WIND_UPS[technique])
        start, target, k = (guard, wind_up, k * 2) if k < 0.5 else (wind_up, target, k * 2 - 1)
    wrist, elbow = lerp(start[0], target[0], k), lerp(start[1], target[1], k)
    return wrist, elbow, (wrist[0] - guard[0][0], wrist[1] - guard[0][1])


def main():
    # The help text is the note at the top of this file, which lists the typed commands.
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--auto", action="store_true", help="throw random punches automatically")
    parser.add_argument("--extra", action="store_true",
                        help="with --auto: also throw shovel hooks, overhands and hammer fists")
    parser.add_argument("--port", type=int, default=8765)
    args = parser.parse_args()

    server = EventServer(port=args.port, techniques=ALL_TECHNIQUES)
    commands = dict(COMMANDS, **EXTRA_COMMANDS)
    auto_choices = list((commands if args.extra else COMMANDS).values())
    state = {"auto": args.auto, "running": True, "active": [], "next_id": 0}  # active: (hand, technique, start time)

    def throw(technique, lead):
        hand = "left" if lead else "right"
        state["active"].append((hand, technique, time.monotonic()))
        # Like the real tracker: an early hit just before the arm is fully out (a third of the
        # way through the animation), then the named punch a moment later with the same id.
        state["next_id"] += 1
        number, power = state["next_id"], random.uniform(0.35, 1.0)
        early = technique not in NO_EARLY_HIT
        if early:
            threading.Timer(PUNCH_SECONDS / 3 - 0.07, server.hit, args=(number, hand, lead, power)).start()
        elif random.random() < STRAY_HIT_CHANCE:
            # The hand going up. Its own id comes first, and the punch takes the next one.
            server.hit(number, hand, lead, random.uniform(0.3, 0.6))
            state["next_id"] += 1
            number = state["next_id"]
        threading.Timer(PUNCH_SECONDS / 3, server.strike, args=(hand, technique, lead, power),
                        kwargs={"hit_id": number, "early": early}).start()
        print("sent", "lead" if lead else "rear", technique)

    def pose_loop():
        next_auto = time.monotonic() + 1.0
        while state["running"]:
            now = time.monotonic()
            points = dict(BASE)
            sway = 0.006 * math.sin(now * 1.7)
            state["active"] = [a for a in state["active"] if now - a[2] < PUNCH_SECONDS]
            for hand, technique, start in state["active"]:
                wrist_i, elbow_i, finger_is = HAND_POINTS[hand]
                points[wrist_i], points[elbow_i], move = arm_at(technique, hand, (now - start) / PUNCH_SECONDS)
                for i in finger_is:
                    points[i] = (BASE[i][0] + move[0], BASE[i][1] + move[1])
            server.pose([[round(points[i][0] + sway, 4), round(points[i][1], 4), 1.0] for i in range(33)], aspect=4 / 3)
            if state["auto"] and now >= next_auto:
                throw(*random.choice(auto_choices))
                next_auto = now + random.uniform(0.5, 1.1)
            time.sleep(1 / 30)

    threading.Thread(target=pose_loop, daemon=True).start()
    print(__doc__)
    try:
        while True:
            command = input("> ").strip().lower()
            if command == "q":
                break
            if command == "a":
                state["auto"] = not state["auto"]
                print("automatic punches", "on" if state["auto"] else "off")
            elif command in commands:
                throw(*commands[command])
            elif command:
                print("Commands: j c lh rh lu ru ls rs ro rhf a q")
    except (EOFError, KeyboardInterrupt):
        # No keyboard (for example when run from a script): keep sending until stopped.
        try:
            while True:
                time.sleep(1)
        except KeyboardInterrupt:
            pass
    state["running"] = False


if __name__ == "__main__":
    main()
