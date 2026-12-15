"""Training mode. It asks for each punch in turn, records your movements as examples,
then trains a model on them so the tracker recognises YOUR punches.

Run:  python collect.py                 full session: 15 of each punch, then 45 s of not punching
      python collect.py --extra         also the extra punches: lead and rear shovel hook, rear
                                        overhand, rear hammer fist (and 63 s of not punching)
      python collect.py --reps 25       more of each
      python collect.py --only "lead uppercut,rear uppercut"     just the ones it gets wrong

Keys in the camera window:  u  undo the last one   n  skip to the next punch   q  finish early

Examples from every session are added together, so run it again any time to improve the model.
"""

import argparse

import cv2
import mediapipe as mp
import numpy as np
from mediapipe.tasks import python as mp_python
from mediapipe.tasks.python import vision

import training
from detector import PunchClassifier
from hands import HandTracker
from tracker import BONES, COLOURS, Camera, VideoFile, find_model

GREEN, RED, WHITE, GREY = (120, 220, 90), (90, 90, 255), (255, 255, 255), (170, 170, 170)


def centred(frame, text, y, scale, colour, thickness=2):
    width = cv2.getTextSize(text, cv2.FONT_HERSHEY_SIMPLEX, scale, thickness)[0][0]
    x = (frame.shape[1] - width) // 2
    cv2.putText(frame, text, (x, y), cv2.FONT_HERSHEY_SIMPLEX, scale, (0, 0, 0), thickness + 4, cv2.LINE_AA)
    cv2.putText(frame, text, (x, y), cv2.FONT_HERSHEY_SIMPLEX, scale, colour, thickness, cv2.LINE_AA)


def draw(frame, points, session, t):
    """Draws the prompt over the mirrored camera picture."""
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
    shade = frame.copy()
    cv2.rectangle(shade, (0, 0), (w, 104), (0, 0, 0), -1)
    cv2.rectangle(shade, (0, h - 30), (w, h), (0, 0, 0), -1)
    cv2.addWeighted(shade, 0.6, frame, 0.4, 0, frame)
    centred(frame, view["title"], 44, 1.2, WHITE, 3)
    centred(frame, view["line"], 74, 0.6, GREY, 1)
    # Progress bar for this step.
    cv2.rectangle(frame, (20, 88), (w - 20, 96), (70, 70, 70), -1)
    cv2.rectangle(frame, (20, 88), (20 + int((w - 40) * min(max(view["progress"], 0.0), 1.0)), 96), GREEN, -1)
    if view["count"]:
        centred(frame, view["count"], 140, 0.9, WHITE, 2)
    message, shown, good = session.flash
    if message and t - shown < 0.8:
        centred(frame, message, h - 50, 0.9, GREEN if good else RED, 2)
    step_number = min(session.index + 1, len(session.steps))
    hint = f"step {step_number} of {len(session.steps)}     u undo   n next   q finish"
    cv2.putText(frame, hint, (10, h - 10), cv2.FONT_HERSHEY_SIMPLEX, 0.45, GREY, 1, cv2.LINE_AA)


def main():
    parser = argparse.ArgumentParser(description="Record punch examples and train the model")
    parser.add_argument("--reps", type=int, default=15, help="how many of each punch (default 15)")
    parser.add_argument("--free", type=float,
                        help="seconds of not punching (default 45, or 63 with the extra punches)")
    parser.add_argument("--extra", action="store_true",
                        help="after the six punches, also ask for lead and rear shovel hook, "
                             "rear overhand and rear hammer fist")
    parser.add_argument("--only", help='comma separated, for example "jab,lead hook,none". Names: '
                                       + ", ".join(training.punch_names()))
    parser.add_argument("--stance", choices=["orthodox", "southpaw"], default="orthodox")
    parser.add_argument("--model", choices=["lite", "full", "heavy"], default="full")
    parser.add_argument("--camera", type=int, default=0)
    parser.add_argument("--video", help="use a video file instead of the camera (for testing)")
    parser.add_argument("--fps", type=int, default=60)
    parser.add_argument("--no-window", action="store_true", help=argparse.SUPPRESS)
    args = parser.parse_args()
    only = [name.strip().lower() for name in args.only.split(",")] if args.only else None
    unknown = [name for name in only or [] if name not in training.punch_names()]
    if unknown:
        raise SystemExit(f"--only does not know: {', '.join(unknown)}. Names: {', '.join(training.punch_names())}")

    model_path, _ = find_model(args.model)
    landmarker = vision.PoseLandmarker.create_from_options(vision.PoseLandmarkerOptions(
        base_options=mp_python.BaseOptions(model_asset_path=model_path),
        running_mode=vision.RunningMode.VIDEO, num_poses=1))
    # No model and a low threshold here: record every fast movement and let the labels decide.
    detector = PunchClassifier(stance=args.stance, threshold=training.MIN_SPEED)
    hand_tracker = HandTracker()
    source = VideoFile(args.video) if args.video else Camera(args.camera, 640, 480, args.fps)

    session = None
    seen, last_ms = 0, -1
    print(__doc__)
    try:
        while True:
            frame, t, seen = source.read(seen)
            if frame is None:
                if args.video:
                    break
                continue
            if session is None:
                session = training.CollectSession(args.stance, args.reps, args.free, only, start=t, extra=args.extra)
                if session.finished:
                    raise SystemExit("Nothing to record. Check the names given to --only.")
            last_ms = max(last_ms + 1, int(t * 1000))
            rgb = cv2.cvtColor(frame, cv2.COLOR_BGR2RGB)
            picture = mp.Image(image_format=mp.ImageFormat.SRGB, data=rgb)
            result = landmarker.detect_for_video(picture, last_ms)

            points, strokes = None, []
            if result.pose_landmarks:
                image = np.array([[p.x, p.y, p.visibility, p.z] for p in result.pose_landmarks[0]])
                world = np.array([[p.x, p.y, p.z] for p in result.pose_world_landmarks[0]])
                detector.aspect = frame.shape[1] / frame.shape[0]
                hands = hand_tracker.find(picture, last_ms, image, detector.aspect)
                strokes = detector.update(world, image, t, hands)
                points = [[1.0 - p[0], p[1], p[2]] for p in image]
            else:
                detector.reset()
            session.update(strokes, t)
            if session.finished:
                break

            if not args.no_window:
                view = cv2.flip(frame, 1)
                draw(view, points, session, t)
                cv2.imshow("Training mode", view)
                key = cv2.waitKey(1) & 0xFF
                if key == ord("q"):
                    break
                if key == ord("u"):
                    session.undo(t)
                if key == ord("n"):
                    session.skip(t)
    except KeyboardInterrupt:
        pass
    finally:
        source.close()
        cv2.destroyAllWindows()

    if session is None:
        return
    added = session.save()
    print(f"\nSaved {added} new examples to {training.EXAMPLES_PATH}")
    rows = training.load_examples()
    if rows:
        model, report = training.train(rows)
        print(report)
        if model:
            print("\nRun  python tracker.py  to use it. Run collect.py again any time to add more examples.")


if __name__ == "__main__":
    main()
