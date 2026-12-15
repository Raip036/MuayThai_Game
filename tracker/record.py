"""Records a labelled session of your punches to a file, for testing and for training.

Run:  python record.py                 15 of each punch, then 45 s of not punching (about 5 minutes)
      python record.py --extra         the same six punches, then the extra ones: lead and rear
                                       shovel hook, rear overhand, rear hammer fist, then 63 s of
                                       not punching with two more prompts (about 8 minutes)
      python record.py --reps 20
      python record.py --only "jab,cross,none"
      python record.py --only "rear overhand,rear hammer fist,none"

For the extra punches the window shows one line on how to throw each. Stand so that there
is space above your head in the picture: the overhand and the hammer fist start up there,
and a hand that leaves the picture is not tracked.

How it works. The window shows the punch and counts you in. Stand in guard. When it says
GO, throw that punch once and come back to guard. One punch per GO, nothing in between.
If you miss a GO, do nothing and wait for the next one.

Keys in the camera window:  r  redo this punch type from the start   q  finish early

When it ends it saves the recording, retrains the model on everything you have, and prints
a fair score for this recording. Score it again any time with  python benchmark.py
"""

import argparse
import time

import cv2
import mediapipe as mp
import numpy as np
from mediapipe.tasks import python as mp_python
from mediapipe.tasks.python import vision

import recordings
import train
import training
from collect import centred
from hands import HandTracker
from tracker import BONES, COLOURS, Camera, VideoFile, draw_hands, find_model

GREEN, RED, WHITE, GREY = (120, 220, 90), (90, 90, 255), (255, 255, 255), (170, 170, 170)


def draw(frame, points, session, t):
    """Draws the prompt over the mirrored camera picture. The whole frame gets a green
    border during GO so it can be seen without reading."""
    h, w = frame.shape[:2]
    if points is not None:
        px = [(int(p[0] * w), int(p[1] * h)) for p in points]
        for a, b in BONES:
            if points[a][2] > 0.3 and points[b][2] > 0.3:
                cv2.line(frame, px[a], px[b], WHITE, 2, cv2.LINE_AA)
        cv2.circle(frame, px[15], 9, COLOURS["left"], -1, cv2.LINE_AA)
        cv2.circle(frame, px[16], 9, COLOURS["right"], -1, cv2.LINE_AA)
    else:
        centred(frame, "Step back: head and hips in the picture", h // 2, 0.7, RED)

    view = session.view(t)
    cv2.rectangle(frame, (0, 0), (w, 104), (0, 0, 0), -1)
    cv2.rectangle(frame, (0, h - 30), (w, h), (0, 0, 0), -1)
    centred(frame, view["title"], 46, 1.3, GREEN if view["go"] else WHITE, 3)
    centred(frame, view["line"], 76, 0.6, GREY, 1)
    cv2.rectangle(frame, (20, 90), (w - 20, 98), (70, 70, 70), -1)
    cv2.rectangle(frame, (20, 90), (20 + int((w - 40) * min(max(view["progress"], 0.0), 1.0)), 98),
                  GREEN if view["go"] else GREY, -1)
    if view["count"]:
        centred(frame, view["count"], 140, 0.9, WHITE, 2)
    if view["cue"]:
        # How to throw an extra punch, under the count. The six basic punches have none.
        centred(frame, view["cue"], 176, 0.7, WHITE, 2)
    if view["go"]:
        cv2.rectangle(frame, (0, 0), (w - 1, h - 1), GREEN, 10)
    step_number = min(session.index + 1, len(session.steps))
    hint = f"step {step_number} of {len(session.steps)}     r redo this punch   q finish"
    cv2.putText(frame, hint, (10, h - 10), cv2.FONT_HERSHEY_SIMPLEX, 0.45, GREY, 1, cv2.LINE_AA)


def session_seconds(session):
    """How long a session takes from start to finish, in seconds."""
    total = 0.0
    for step in session.steps:
        total += recordings.COUNTDOWN
        total += step["seconds"] if step["kind"] == "none" else step["reps"] * recordings.REP
    return total


def main():
    parser = argparse.ArgumentParser(description="Record a labelled session of punches")
    parser.add_argument("--reps", type=int, default=15, help="how many of each punch (default 15)")
    parser.add_argument("--free", type=float,
                        help="seconds of not punching (default 45, or 63 with the extra punches)")
    parser.add_argument("--extra", action="store_true",
                        help="after the six punches, also record lead and rear shovel hook, "
                             "rear overhand and rear hammer fist")
    parser.add_argument("--only", help='comma separated, for example "jab,lead hook,none". Names: '
                                       + ", ".join(training.punch_names()))
    parser.add_argument("--stance", choices=["orthodox", "southpaw"], default="orthodox")
    parser.add_argument("--model", choices=["lite", "full", "heavy"], default="full")
    parser.add_argument("--camera", type=int, default=0)
    parser.add_argument("--video", help="use a video file instead of the camera (for testing)")
    parser.add_argument("--fps", type=int, default=60)
    parser.add_argument("--no-hands", action="store_true", help="do not run the hand model")
    parser.add_argument("--no-window", action="store_true", help=argparse.SUPPRESS)
    args = parser.parse_args()
    only = [name.strip().lower() for name in args.only.split(",")] if args.only else None
    unknown = [name for name in only or [] if name not in training.punch_names()]
    if unknown:
        raise SystemExit(f"--only does not know: {', '.join(unknown)}. Names: {', '.join(training.punch_names())}")

    model_path, model_name = find_model(args.model)
    landmarker = vision.PoseLandmarker.create_from_options(vision.PoseLandmarkerOptions(
        base_options=mp_python.BaseOptions(model_asset_path=model_path),
        running_mode=vision.RunningMode.VIDEO, num_poses=1))
    hand_tracker = HandTracker(enabled=not args.no_hands)
    if not hand_tracker.available and not args.no_hands:
        print("Hand model not found, so fist size will not be recorded. Run: python download_model.py hands")
    source = VideoFile(args.video) if args.video else Camera(args.camera, 640, 480, args.fps)

    session = None
    times, worlds, images, hand_points = [], [], [], []
    missing = np.full((33, 3), np.nan)
    missing_image = np.full((33, 4), np.nan)
    no_hands = np.full((2, 21, 2), np.nan)
    seen, last_ms, aspect, model_seconds = 0, -1, 4.0 / 3.0, []
    print(__doc__)
    try:
        while True:
            frame, t, seen = source.read(seen)
            if frame is None:
                if args.video:
                    break
                continue
            if session is None:
                session = recordings.RecordSession(args.stance, args.reps, args.free, only, start=t, extra=args.extra)
                if session.finished:
                    raise SystemExit("Nothing to record. Check the names given to --only.")
                if args.extra or training.wants_extra(only):
                    asked = ", ".join(step["name"].lower() for step in session.steps if step["kind"] == "punch")
                    print(f"This session: {asked}. About {max(1, round(session_seconds(session) / 60))} minutes.")
            aspect = frame.shape[1] / frame.shape[0]
            last_ms = max(last_ms + 1, int(t * 1000))
            rgb = cv2.cvtColor(frame, cv2.COLOR_BGR2RGB)
            began = time.perf_counter()
            picture = mp.Image(image_format=mp.ImageFormat.SRGB, data=rgb)
            result = landmarker.detect_for_video(picture, last_ms)

            points, hands = None, no_hands
            times.append(t)
            if result.pose_landmarks:
                # x, y, visibility, and the picture-based depth of each point.
                image = np.array([[p.x, p.y, p.visibility, p.z] for p in result.pose_landmarks[0]])
                hands = hand_tracker.find(picture, last_ms, image, aspect)
                worlds.append(np.array([[p.x, p.y, p.z] for p in result.pose_world_landmarks[0]]))
                images.append(image)
                points = [[1.0 - p[0], p[1], p[2]] for p in image]
            else:
                worlds.append(missing)
                images.append(missing_image)
            hand_points.append(hands)
            model_seconds.append(time.perf_counter() - began)
            session.update(t)
            if session.finished:
                break

            if not args.no_window:
                view = cv2.flip(frame, 1)
                draw(view, points, session, t)
                draw_hands(view, hands)
                cv2.imshow("Recording", view)
                key = cv2.waitKey(1) & 0xFF
                if key == ord("q"):
                    break
                if key == ord("r"):
                    session.redo(t)
    except KeyboardInterrupt:
        pass
    finally:
        source.close()
        cv2.destroyAllWindows()

    if session is None or not session.windows:
        print("Nothing was recorded.")
        return
    # A window still open when you quit is dropped: it may not hold a whole punch.
    windows = [w for w in session.windows if w["end"] <= times[-1]]
    meta = {"name": recordings.new_name(), "stance": args.stance, "aspect": aspect, "windows": windows,
            "body_model": model_name, "hand_model": hand_tracker.available, "model_ms": round(1000 * float(np.mean(model_seconds)), 1)}
    rec = recordings.Recording(times, worlds, images, meta, hand_points)
    path = rec.save()
    punches = sum(w["kind"] == "punch" for w in windows)
    print(f"\nSaved {path}")
    print(f"{punches} punch windows, {rec.fps:.0f} frames a second, the models took {meta['model_ms']} ms a frame.")
    if hand_tracker.available:
        seen_hands = 100.0 * float(np.mean(~np.isnan(rec.hands[:, :, 0, 0])))
        print(f"The hand model found a hand in {seen_hands:.0f}% of the readings it could have.")
    if rec.fps < 25:
        print("That frame rate is low. A punch only lasts four or five frames at 30. Try --model lite.")

    model, text = train.train_all()
    print("\n--- Training on everything you have ---")
    print(text)
    result = recordings.fair_score(rec, [])
    if result is not None:
        print("\n--- Fair score for this recording (model tested on punches it had not seen) ---")
        print(recordings.report(result))
    if model:
        print("\nRun  python tracker.py  to play with the new model.")


if __name__ == "__main__":
    main()
