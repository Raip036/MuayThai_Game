"""Webcam tracker: finds your body, detects and names punches, sends them to the game.

Run:  python tracker.py
Keys in the camera window:  + and -  change the punch threshold,  s  swaps stance,  q  quits.
"""

import argparse
import csv
import os
import sys
import threading
import time

import cv2
import mediapipe as mp
import numpy as np
from mediapipe.tasks import python as mp_python
from mediapipe.tasks.python import vision

from detector import PunchClassifier
from events import EventServer
from filters import OneEuro

HERE = os.path.dirname(os.path.abspath(__file__))

BONES = [
    (11, 12), (11, 13), (13, 15), (12, 14), (14, 16), (11, 23), (12, 24), (23, 24),
    (23, 25), (25, 27), (24, 26), (26, 28), (27, 31), (28, 32), (15, 19), (16, 20),
]
COLOURS = {"left": (80, 200, 255), "right": (255, 160, 80)}  # BGR


class Camera:
    """Reads the webcam on its own thread and keeps only the newest frame.

    Without this, frames queue up while the body model is busy and the skeleton falls
    behind your real movement."""

    def __init__(self, index, width, height, fps):
        backend = cv2.CAP_DSHOW if sys.platform == "win32" else cv2.CAP_ANY
        self.cap = cv2.VideoCapture(index, backend)
        if not self.cap.isOpened():
            raise SystemExit(f"Could not open camera {index}. Try --camera 1, or close other apps using the camera.")
        self.cap.set(cv2.CAP_PROP_FOURCC, cv2.VideoWriter_fourcc(*"MJPG"))
        self.cap.set(cv2.CAP_PROP_FRAME_WIDTH, width)
        self.cap.set(cv2.CAP_PROP_FRAME_HEIGHT, height)
        self.cap.set(cv2.CAP_PROP_FPS, fps)
        self.cap.set(cv2.CAP_PROP_BUFFERSIZE, 1)
        self.frame = None
        self.stamp = 0.0
        self.number = 0
        self.running = True
        self.fresh = threading.Condition()
        threading.Thread(target=self._loop, daemon=True).start()

    def _loop(self):
        while self.running:
            ok, frame = self.cap.read()
            if not ok:
                time.sleep(0.01)
                continue
            with self.fresh:
                self.frame, self.stamp = frame, time.monotonic()
                self.number += 1
                self.fresh.notify_all()

    def read(self, seen):
        """Wait for a frame newer than number `seen`. Returns (frame, time, number)."""
        with self.fresh:
            if not self.fresh.wait_for(lambda: self.number > seen, timeout=2.0):
                return None, 0.0, seen
            return self.frame, self.stamp, self.number

    def close(self):
        self.running = False
        time.sleep(0.05)
        self.cap.release()


class VideoFile:
    """Plays a recorded video at its own speed, for testing without a camera."""

    def __init__(self, path):
        self.cap = cv2.VideoCapture(path)
        if not self.cap.isOpened():
            raise SystemExit(f"Could not open video {path}")
        self.fps = self.cap.get(cv2.CAP_PROP_FPS) or 30.0
        self.started = time.monotonic()

    def read(self, seen):
        ok, frame = self.cap.read()
        if not ok:
            return None, 0.0, seen
        t = seen / self.fps
        wait = self.started + t - time.monotonic()
        if wait > 0:
            time.sleep(wait)
        return frame, t, seen + 1

    def close(self):
        self.cap.release()


def find_model(name):
    path = os.path.join(HERE, f"pose_landmarker_{name}.task")
    if os.path.exists(path):
        return path, name
    for other in ("full", "lite", "heavy"):
        fallback = os.path.join(HERE, f"pose_landmarker_{other}.task")
        if os.path.exists(fallback):
            print(f"Model '{name}' not found, using '{other}'. Run: python download_model.py {name}")
            return fallback, other
    raise SystemExit("No pose model found. Run: python download_model.py")


def draw_overlay(frame, points, classifier, last_punch, fps, connected, model_name):
    h, w = frame.shape[:2]
    if points is not None:
        px = [(int(p[0] * w), int(p[1] * h)) for p in points]
        for a, b in BONES:
            if points[a][2] > 0.3 and points[b][2] > 0.3:
                cv2.line(frame, px[a], px[b], (255, 255, 255), 2, cv2.LINE_AA)
        for i, p in enumerate(px):
            if points[i][2] > 0.3:
                cv2.circle(frame, p, 3, (0, 255, 0), -1, cv2.LINE_AA)
        cv2.circle(frame, px[15], 9, COLOURS["left"], -1, cv2.LINE_AA)
        cv2.circle(frame, px[16], 9, COLOURS["right"], -1, cv2.LINE_AA)

    # Wrist speed bars with the threshold line. In the mirrored picture your left is on the left.
    top, bar_h, scale = h - 150, 120, 2.5 * classifier.threshold
    for x, hand in ((20, "left"), (w - 44, "right")):
        level = min(classifier.speed(hand) / scale, 1.0)
        cv2.rectangle(frame, (x, top), (x + 24, top + bar_h), (60, 60, 60), -1)
        cv2.rectangle(frame, (x, top + int(bar_h * (1 - level))), (x + 24, top + bar_h), COLOURS[hand], -1)
        line_y = top + int(bar_h * (1 - classifier.threshold / scale))
        cv2.line(frame, (x - 4, line_y), (x + 28, line_y), (255, 255, 255), 2)

    status = "game connected" if connected else "waiting for game"
    brain = "trained" if classifier.model else "rules"
    info = f"{fps:4.1f} fps  {model_name}  {brain}  {classifier.stance}  threshold {classifier.threshold:.1f}  {status}"
    cv2.rectangle(frame, (0, 0), (w, 28), (0, 0, 0), -1)
    cv2.putText(frame, info, (8, 20), cv2.FONT_HERSHEY_SIMPLEX, 0.5, (255, 255, 255), 1, cv2.LINE_AA)
    if last_punch and time.monotonic() - last_punch[1] < 1.0:
        text, _, hand = last_punch
        size = cv2.getTextSize(text, cv2.FONT_HERSHEY_SIMPLEX, 1.4, 3)[0]
        cv2.putText(frame, text, ((w - size[0]) // 2, 80), cv2.FONT_HERSHEY_SIMPLEX, 1.4, (0, 0, 0), 7, cv2.LINE_AA)
        cv2.putText(frame, text, ((w - size[0]) // 2, 80), cv2.FONT_HERSHEY_SIMPLEX, 1.4, COLOURS[hand], 3, cv2.LINE_AA)


def punch_name(stroke):
    technique = stroke["technique"]
    if technique in ("jab", "cross"):
        return technique.upper()
    if technique == "punch":
        return f"{stroke['hand'].upper()} PUNCH"
    return ("LEAD " if stroke["lead"] else "REAR ") + technique.upper()


def main():
    parser = argparse.ArgumentParser(description="Muay Thai prototype tracker")
    parser.add_argument("--camera", type=int, default=0, help="camera number (default 0)")
    parser.add_argument("--video", help="run on a video file instead of the camera")
    parser.add_argument("--model", choices=["lite", "full", "heavy"], default="full",
                        help="body model: lite is fastest, full is more accurate (default), heavy needs a strong PC")
    parser.add_argument("--stance", choices=["orthodox", "southpaw"], default="orthodox",
                        help="orthodox = left hand in front (default), southpaw = right hand in front")
    parser.add_argument("--threshold", type=float, help="wrist speed needed for a punch (default 4.5)")
    parser.add_argument("--rules", action="store_true",
                        help="use the written rules even if a trained model exists")
    parser.add_argument("--angle", type=float, default=0.0,
                        help="rules only: degrees the camera is off to your left (negative = right)")
    parser.add_argument("--width", type=int, default=640)
    parser.add_argument("--height", type=int, default=480)
    parser.add_argument("--fps", type=int, default=60, help="frame rate to ask the camera for (default 60)")
    parser.add_argument("--no-window", action="store_true", help="do not show the camera window")
    parser.add_argument("--port", type=int, default=8765)
    args = parser.parse_args()

    model_path, model_name = find_model(args.model)
    landmarker = vision.PoseLandmarker.create_from_options(vision.PoseLandmarkerOptions(
        base_options=mp_python.BaseOptions(model_asset_path=model_path),
        running_mode=vision.RunningMode.VIDEO,
        num_poses=1,
    ))
    server = EventServer(port=args.port)
    # Use your trained model if there is one (made by collect.py), otherwise the written rules.
    from learner import PunchModel
    trained = None if args.rules else PunchModel.load()
    if trained:
        threshold = args.threshold or trained.threshold
        classifier = PunchClassifier(stance=args.stance, model=trained, threshold=threshold)
        info = trained.info
        print(f"Using your trained model ({info.get('trained', '')}, tested accuracy {info.get('accuracy', 0) * 100:.0f}%).")
    else:
        classifier = PunchClassifier(stance=args.stance, threshold=args.threshold, angle=args.angle)
        print("Using the written rules. Run  python collect.py  to train it on your own punches.")
    smoother = OneEuro()
    source = VideoFile(args.video) if args.video else Camera(args.camera, args.width, args.height, args.fps)

    os.makedirs(os.path.join(HERE, "logs"), exist_ok=True)
    log_path = os.path.join(HERE, "logs", time.strftime("session_%Y%m%d_%H%M%S.csv"))
    log_file = open(log_path, "w", newline="")
    log = csv.writer(log_file)
    log.writerow(["time_s", "hand", "result", "technique", "reason", "intensity", "peak_speed",
                  "travel", "inward", "up", "forward", "elbow_start", "elbow_end", "threshold"])

    print(f"Model: {model_name}. Stance: {args.stance}. Waiting for the game on ws://127.0.0.1:{args.port}")
    seen, last_ms, fps, last_time = 0, -1, 0.0, None
    last_punch = None
    counts = {}
    try:
        while True:
            frame, t, seen = source.read(seen)
            if frame is None:
                if args.video:
                    break
                print("No frames from the camera")
                continue
            if last_time is not None and t > last_time:
                fps += 0.1 * (1.0 / (t - last_time) - fps)
            last_time = t

            rgb = cv2.cvtColor(frame, cv2.COLOR_BGR2RGB)
            last_ms = max(last_ms + 1, int(t * 1000))  # the model needs times that always go up
            result = landmarker.detect_for_video(mp.Image(image_format=mp.ImageFormat.SRGB, data=rgb), last_ms)

            shown = None
            h, w = frame.shape[:2]
            if result.pose_landmarks:
                lm = result.pose_landmarks[0]
                image = np.array([[p.x, p.y, p.visibility] for p in lm])
                world = np.array([[p.x, p.y, p.z] for p in result.pose_world_landmarks[0]])
                xy = smoother(image[:, :2], t)
                # Mirror x so the game shows you like a mirror.
                shown = [[round(1.0 - float(x), 4), round(float(y), 4), round(float(v), 2)]
                         for (x, y), v in zip(xy, image[:, 2])]
                server.pose(shown, aspect=w / h)

                classifier.aspect = w / h
                for stroke in classifier.update(world, image, t):
                    accepted = stroke["accepted"]
                    log.writerow([f"{t:.3f}", stroke["hand"], "punch" if accepted else "rejected",
                                  stroke["technique"], stroke["reason"], f"{stroke['intensity']:.2f}",
                                  f"{stroke['peak_speed']:.2f}", f"{stroke['travel']:.2f}",
                                  f"{stroke['inward']:.2f}", f"{stroke['up']:.2f}", f"{stroke['forward']:.2f}",
                                  f"{stroke['elbow_start']:.0f}", f"{stroke['elbow_end']:.0f}",
                                  f"{classifier.threshold:.1f}"])
                    log_file.flush()
                    if accepted:
                        name = punch_name(stroke)
                        counts[name] = counts.get(name, 0) + 1
                        last_punch = (name, time.monotonic(), stroke["hand"])
                        server.strike(stroke["hand"], stroke["technique"], stroke["lead"],
                                      stroke["intensity"], stroke["confidence"])
                        print(f"{t:7.2f}s  {name:<14} intensity {stroke['intensity']:.2f}  speed {stroke['peak_speed']:.1f}")
            else:
                smoother.reset()
                classifier.reset()

            if not args.no_window:
                view = cv2.flip(frame, 1)
                draw_overlay(view, shown, classifier, last_punch, fps, server.connected, model_name)
                cv2.imshow("Muay Thai tracker", view)
                key = cv2.waitKey(1) & 0xFF
                if key == ord("q"):
                    break
                if key in (ord("+"), ord("=")):
                    classifier.threshold += 0.25
                if key in (ord("-"), ord("_")):
                    classifier.threshold -= 0.25
                if key == ord("s"):
                    classifier.stance = "southpaw" if classifier.stance == "orthodox" else "orthodox"
                    print("Stance:", classifier.stance)
    except KeyboardInterrupt:
        pass
    finally:
        source.close()
        log_file.close()
        cv2.destroyAllWindows()
        total = sum(counts.values())
        print(f"Finished. {total} punches: " + ", ".join(f"{k} {v}" for k, v in sorted(counts.items())))
        print("Log saved to", log_path)


if __name__ == "__main__":
    main()
