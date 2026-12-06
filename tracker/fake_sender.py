"""Pretends to be the tracker, so you can work on the game without a camera.

Run:  python fake_sender.py          then type a command and press Enter
      python fake_sender.py --auto   throws random punches by itself

Commands:  j jab   c cross   lh lead hook   rh rear hook   lu lead uppercut   ru rear uppercut
           a  switch automatic punches on or off          q quit
"""

import argparse
import math
import random
import threading
import time

from events import EventServer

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
}
HAND_POINTS = {"left": (15, 13, (17, 19, 21)), "right": (16, 14, (18, 20, 22))}
COMMANDS = {
    "j": ("jab", True), "c": ("cross", False), "lh": ("hook", True), "rh": ("hook", False),
    "lu": ("uppercut", True), "ru": ("uppercut", False),
}
PUNCH_SECONDS = 0.36


def mirror(p):
    return (1.0 - p[0], p[1])


def lerp(a, b, k):
    return (a[0] + (b[0] - a[0]) * k, a[1] + (b[1] - a[1]) * k)


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--auto", action="store_true", help="throw random punches automatically")
    parser.add_argument("--port", type=int, default=8765)
    args = parser.parse_args()

    server = EventServer(port=args.port)
    state = {"auto": args.auto, "running": True, "active": [], "next_id": 0}  # active: (hand, technique, start time)

    def throw(technique, lead):
        hand = "left" if lead else "right"
        state["active"].append((hand, technique, time.monotonic()))
        # Like the real tracker: an early hit just before the arm is fully out (a third of the
        # way through the animation), then the named punch a moment later with the same id.
        state["next_id"] += 1
        number, power = state["next_id"], random.uniform(0.35, 1.0)
        threading.Timer(PUNCH_SECONDS / 3 - 0.07, server.hit, args=(number, hand, lead, power)).start()
        threading.Timer(PUNCH_SECONDS / 3, server.strike, args=(hand, technique, lead, power),
                        kwargs={"hit_id": number, "early": True}).start()
        print("sent", "lead" if lead else "rear", technique)

    def pose_loop():
        next_auto = time.monotonic() + 1.0
        while state["running"]:
            now = time.monotonic()
            points = dict(BASE)
            sway = 0.006 * math.sin(now * 1.7)
            state["active"] = [a for a in state["active"] if now - a[2] < PUNCH_SECONDS]
            for hand, technique, start in state["active"]:
                k = (now - start) / PUNCH_SECONDS
                k = k * 3 if k < 1 / 3 else 1 - (k - 1 / 3) * 1.5  # out fast, back slower
                k = max(0.0, min(1.0, k))
                wrist_i, elbow_i, finger_is = HAND_POINTS[hand]
                wrist_to, elbow_to = TARGETS[technique]
                if hand == "right":
                    wrist_to, elbow_to = mirror(wrist_to), mirror(elbow_to)
                move = lerp((0, 0), (wrist_to[0] - BASE[wrist_i][0], wrist_to[1] - BASE[wrist_i][1]), k)
                points[wrist_i] = lerp(BASE[wrist_i], wrist_to, k)
                points[elbow_i] = lerp(BASE[elbow_i], elbow_to, k)
                for i in finger_is:
                    points[i] = (BASE[i][0] + move[0], BASE[i][1] + move[1])
            server.pose([[round(points[i][0] + sway, 4), round(points[i][1], 4), 1.0] for i in range(33)], aspect=4 / 3)
            if state["auto"] and now >= next_auto:
                throw(*random.choice(list(COMMANDS.values())))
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
            elif command in COMMANDS:
                throw(*COMMANDS[command])
            elif command:
                print("Commands: j c lh rh lu ru a q")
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
