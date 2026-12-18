"""Webcam tracker: finds your body, detects and names punches, sends them to the game.

Run:  python tracker.py
Keys in the camera window:  + and -  change the punch threshold,  s  swaps stance,  q  quits.

When a game connects it is first told which punches this tracker can name (see events.py).
Packaged as a program with PyInstaller, the models are read from the bundle and the logs
are written to ~/MuayThaiSim/logs (see paths.py). Run from source nothing changes.

How it starts and stops when the game runs it:
  - Only one tracker can use a port. A second one says so and stops before it touches the
    camera.
  - The camera is chosen by name on macOS (the built-in one, never a nearby iPhone) unless
    --camera says which. If the picture stops for 2 seconds the camera is closed and opened
    again. After 30 seconds without a picture the tracker gives up.
  - A camera faster than about 32 frames a second is thinned to about 30, the rate the
    punch model was trained at.
  - It stops tidily (camera released, log closed) when it is sent SIGTERM, when Ctrl+C is
    pressed, or when the game that started it (--parent-pid) is no longer running.
  - Packaged, everything it prints is also written to a run log next to the CSV, with one
    status line every 5 seconds. From source, --run-log does the same.
"""

import sys

import paths

# The run log is started here, before the big imports below, so that if OpenCV or MediaPipe
# fail to load, the error is in the file. Both log files of a run share SESSION as their name.
SESSION = paths.new_session_name()
RUN_LOG = __name__ == "__main__" and (paths.FROZEN or "--run-log" in sys.argv)
if RUN_LOG:
    paths.start_run_log(SESSION)

import argparse
import csv
import os
import signal
import threading
import time

import cv2
import mediapipe as mp
import numpy as np
from mediapipe.tasks import python as mp_python
from mediapipe.tasks.python import vision

from detector import PunchClassifier
from events import RULE_TECHNIQUES, EventServer, port_is_free, port_taken_message
from filters import OneEuro
from hands import HandTracker

MODELS = paths.MODELS  # MediaPipe .task files
# What the camera window and the console call the punches whose event name is one word.
LONG_NAMES = {"shovel": "SHOVEL HOOK", "hammer": "HAMMER FIST"}

BONES = [
    (11, 12), (11, 13), (13, 15), (12, 14), (14, 16), (11, 23), (12, 24), (23, 24),
    (23, 25), (25, 27), (24, 26), (26, 28), (27, 31), (28, 32), (15, 19), (16, 20),
]
COLOURS = {"left": (80, 200, 255), "right": (255, 160, 80)}  # BGR

# Frame rate. The punch model was trained on about 30 frames a second and the detector
# counts frames, so a faster camera is thinned down to about this rate.
TARGET_FPS = 30.0
MAX_FPS = 32.0  # a camera measured at up to this rate is left alone
WARN_FPS = 40.0  # a camera measured above this rate gets a WARNING in the log

# Camera trouble, all in seconds.
OPEN_SECONDS = 8.0  # at startup, keep trying to open the camera for this long
STALL_SECONDS = 2.0  # no new picture for this long means the camera has stalled
FIRST_FRAME_SECONDS = 6.0  # a camera that was just opened gets this long to give its first picture
GIVE_UP_SECONDS = 30.0  # no picture for this long, whatever was tried: stop the tracker
READ_WAIT_SECONDS = 0.5  # how long Camera.read waits for a picture before saying there is none

STATUS_SECONDS = 5.0  # how often the status line is printed
STOP_GRACE_SECONDS = 5.0  # how long a tidy stop may take before the tracker just leaves

# On macOS the camera is chosen by name (see choose_camera). Elsewhere it is camera 0.
CHOOSE_BY_NAME = sys.platform == "darwin"
# A camera whose name has one of these in it is a phone or a program, not a webcam. A nearby
# iPhone is offered by macOS as a camera ("Continuity Camera"), can be camera 0, and stops
# sending pictures when the phone is picked up.
SKIP_NAMES = ("iphone", "ipad", "continuity", "desk view", "obs", "virtual", "snap camera")
BUILT_IN_NAMES = ("facetime", "built-in")

# Set when the tracker should finish: by a signal, or by the watchdog when the game has gone.
# The main loop looks at it once a frame. stop_reasons says why, for the log.
stop = threading.Event()
stop_reasons = []


def request_stop(reason):
    """Asks the main loop to finish. Safe to call from a signal handler or another thread:
    it only sets a flag, and the main loop does the tidying up and the printing."""
    stop_reasons.append(reason)
    stop.set()


def on_signal(number, _frame):
    request_stop(f"signal {signal.Signals(number).name} received")


def process_exists(pid):
    """True if a process with this id is running."""
    if sys.platform == "win32":
        # os.kill must not be used for this on Windows: there it would send Ctrl+C to the
        # process, or end it. Ask Windows for the process instead.
        import ctypes
        kernel = ctypes.windll.kernel32
        handle = kernel.OpenProcess(0x00100000, False, pid)  # SYNCHRONIZE: may wait on it, nothing more
        if not handle:
            return False
        still_running = kernel.WaitForSingleObject(handle, 0) == 0x102  # WAIT_TIMEOUT: it has not ended
        kernel.CloseHandle(handle)
        return still_running
    try:
        os.kill(pid, 0)  # signal 0 sends nothing: it only checks that the process is there
    except ProcessLookupError:
        return False
    except PermissionError:
        return True  # it is there, it just belongs to someone else
    return True


def parent_gone(pid, was_parent):
    """True when the game that started the tracker (process `pid`) is no longer running.

    was_parent: `pid` was this process's parent when the tracker started. If so, and the
    parent is now a different process, the game has died and the system has adopted the
    tracker. That check also works if the game's old id has been given to a new program."""
    if was_parent and os.getppid() != pid:
        return True
    return not process_exists(pid)


def watchdog(parent_pid, was_parent):
    """Runs on its own thread. Once a second it checks that the game is still there (if the
    tracker was told who the game is), and asks for a stop if it is not, so the tracker
    never outlives the game and never keeps the camera from the next run.

    After any stop is asked for, the main loop should tidy up and the program should end.
    If it is still running a few seconds later it is stuck (inside the camera driver, for
    example), so it leaves the hard way. The system then frees the camera itself."""
    while not stop.wait(1.0):
        if parent_pid and parent_gone(parent_pid, was_parent):
            request_stop(f"the game (process {parent_pid}) is no longer running")
    time.sleep(STOP_GRACE_SECONDS)
    print(f"Still not finished {STOP_GRACE_SECONDS:.0f} seconds after being asked to stop. Leaving now.")
    os._exit(1)


def start_stop_handling(parent_pid, was_parent):
    """From here on SIGTERM, Ctrl+C (SIGINT) and SIGHUP end the main loop tidily, where
    before they ended the program on the spot. Windows has no SIGHUP, hence the check."""
    for name in ("SIGTERM", "SIGINT", "SIGHUP"):
        if hasattr(signal, name):
            signal.signal(getattr(signal, name), on_signal)
    threading.Thread(target=watchdog, args=(parent_pid, was_parent), daemon=True).start()


def frame_step(camera_fps):
    """How many of the camera's frames to take one from, so the models see about TARGET_FPS.
    1 means every frame is used, which is the answer for any normal 30 a second camera.
    60 a second gives 2 (30 used), 100 gives 3 (33 used), 50 gives 2 (25 used).

    Taking every 2nd or 3rd frame keeps the frames evenly spaced in time, which matters
    more to the detector's speed measurements than landing on exactly 30. A rate between
    32 and 45 would be nearer to 30 left alone than halved, so it is left alone."""
    if camera_fps <= MAX_FPS:
        return 1
    return max(1, round(camera_fps / TARGET_FPS))


class RateCap:
    """Measures how fast the camera really is, and says which of its frames to use.

    The rate is measured by counting frames over each second. That is the camera's true
    rate even when frames arrive in uneven bursts."""

    def __init__(self):
        self.fps = 0.0  # the camera's measured rate, 0 until the first second has been counted
        self.step = 1  # one frame in every `step` is used
        self._second_began = None  # when the second being counted began
        self._count = 0  # frames counted in it so far
        self._number = 0  # frames seen in total

    def keep(self, t):
        """Call once for each frame the camera delivers, with its arrival time in seconds.
        Returns True if the frame should be used, False if it should be skipped."""
        if self._second_began is None:
            self._second_began = t
        elif t - self._second_began >= 1.0:
            self.fps = self._count / (t - self._second_began)
            self.step = frame_step(self.fps)
            self._second_began, self._count = t, 0
        self._count += 1
        self._number += 1
        return self._number % self.step == 0


def camera_stalled(since_frame, since_open):
    """True when the camera should be closed and opened again.

    since_frame: seconds since the last picture arrived.
    since_open: seconds since the camera was last opened (or last failed to open).
    A camera that was only just opened is given time to produce its first picture, and that
    wait is also what spaces out the attempts when opening it again does not help."""
    if since_frame > since_open:
        return since_open > FIRST_FRAME_SECONDS  # no picture yet since it was opened
    return since_frame > STALL_SECONDS


def choose_camera(cameras):
    """Picks the camera to use from their names. cameras: a list of (index, name) pairs.
    Returns (index, reason), the reason being a few words for the log.

    The built-in camera is wanted. Phones and virtual cameras are never picked while there
    is anything else. With no names to go on, or nothing but phones, it is camera 0, which
    is what the tracker always used before."""
    if not cameras:
        return 0, "no camera names to choose from, so the first camera"
    webcams = [(index, name) for index, name in cameras
               if not any(word in name.lower() for word in SKIP_NAMES)]
    if not webcams:
        return 0, "every camera looks like a phone or a virtual camera, so the first camera"
    for index, name in webcams:
        if any(word in name.lower() for word in BUILT_IN_NAMES):
            return index, f"'{name}' is the built-in camera"
    index, name = webcams[0]
    return index, f"'{name}' is the first camera that is not a phone or a virtual camera"


def camera_names():
    """The cameras as OpenCV lists them: [(index, name), ...], with the same numbers that
    opening a camera uses. An empty list if this OpenCV cannot list cameras, or it fails."""
    backend = {"darwin": cv2.CAP_AVFOUNDATION, "win32": cv2.CAP_DSHOW}.get(sys.platform, cv2.CAP_V4L2)
    try:
        return [(int(device.cam_idx), str(device.cam_name))
                for device in cv2.videoio_registry.enumerateDevices(backend)]
    except Exception as error:  # the function is missing from some OpenCV builds, or the system refused
        print(f"Could not list the cameras by name ({type(error).__name__}: {error}).")
        return []


def pick_camera():
    """Chooses a camera when --camera was not given. Prints every camera found, the one
    chosen and why. Returns (index, name)."""
    cameras = camera_names() if CHOOSE_BY_NAME else []
    for index, name in cameras:
        print(f"Camera {index} is '{name}'")
    index, reason = choose_camera(cameras)
    print(f"Chose camera {index}: {reason}.")
    return index, dict(cameras).get(index, "")


def camera_warnings(asked_width, asked_height, width, height, fps):
    """What is worth a WARNING about the pictures a camera really delivers: a list of
    sentences, empty when all is well."""
    warnings = []
    asked, got = asked_width * asked_height, width * height
    if got > 2 * asked or 2 * got < asked:
        warnings.append(f"the pictures are {width} x {height}, very different from the {asked_width} x {asked_height} "
                        "asked for. Bigger pictures make every frame slower.")
    if fps > WARN_FPS:
        warnings.append(f"the camera delivers {fps:.0f} frames a second. The punch model was trained at "
                        f"{TARGET_FPS:.0f}, so frames will be skipped. Is this the camera you meant to use?")
    return warnings


def status_line(used_fps, camera_fps, longest_gap, model_ms, connected, since_frame):
    """The line printed every few seconds. Reading down these in the run log shows the
    moment a run went wrong and what changed: the frame rate, the models, or the camera.
    camera_fps is None when playing a video file."""
    camera = "" if camera_fps is None else f" (camera delivers {camera_fps:.1f})"
    game = "game connected" if connected else "no game connected"
    return (f"Status: {used_fps:.1f} frames a second{camera}, longest gap {1000 * longest_gap:.0f} ms, "
            f"models {model_ms:.0f} ms, {game}, last frame {since_frame:.1f} s ago")


class Camera:
    """Reads the webcam on its own thread and keeps only the newest frame.

    Without this, frames queue up while the body model is busy and the skeleton falls
    behind your real movement."""

    def __init__(self, index, width, height, fps):
        """index: the camera number, or None to choose the built-in camera by name."""
        self.wanted = index
        self.index, self.name = index, ""  # the camera in use; set by _open
        self.width, self.height, self.fps = width, height, fps
        self.cap = None  # the open camera, None while there is none
        self.thread = None  # the thread reading from it
        self.rate = RateCap()
        self.frame = None
        self.stamp = 0.0
        self.number = 0
        self.fresh = threading.Condition()
        self.opened = 0.0  # when the camera was last opened, or last failed to open
        self.last_frame = time.monotonic()  # when the camera last delivered a picture
        # macOS can take a moment to free a camera from a tracker that was just killed, so
        # one failure to open is not the end.
        began = time.monotonic()
        while not self._open():
            if stop.is_set() or time.monotonic() - began > OPEN_SECONDS:
                raise SystemExit(f"Could not open camera {self.index}. Try --camera 1, or close other apps using the camera.")
            print(f"Camera {self.index} did not open. Trying again.")
            time.sleep(1.0)

    def _open(self):
        """One try at opening the camera and starting to read it. Returns True if it opened."""
        if self.wanted is None:
            # Chosen afresh every time, so if the camera in use has gone away (a phone that
            # was picked up, say), opening again finds a different one.
            self.index, self.name = pick_camera()
        self.opened = time.monotonic()
        backend = cv2.CAP_DSHOW if sys.platform == "win32" else cv2.CAP_ANY
        cap = cv2.VideoCapture(self.index, backend)
        if not cap.isOpened():
            cap.release()
            return False
        # A camera may ignore any of these (macOS ignores the first and the last), which is
        # why what it reports back is printed next, and what it really delivers a second later.
        cap.set(cv2.CAP_PROP_FOURCC, cv2.VideoWriter_fourcc(*"MJPG"))
        cap.set(cv2.CAP_PROP_FRAME_WIDTH, self.width)
        cap.set(cv2.CAP_PROP_FRAME_HEIGHT, self.height)
        cap.set(cv2.CAP_PROP_FPS, self.fps)
        cap.set(cv2.CAP_PROP_BUFFERSIZE, 1)
        name = f" '{self.name}'" if self.name else ""
        print(f"Camera {self.index}{name} opened with {cap.getBackendName()}. It reports "
              f"{cap.get(cv2.CAP_PROP_FRAME_WIDTH):.0f} x {cap.get(cv2.CAP_PROP_FRAME_HEIGHT):.0f} at "
              f"{cap.get(cv2.CAP_PROP_FPS):.0f} frames a second (asked for {self.width} x {self.height} at {self.fps}).")
        self.cap = cap
        self.rate = RateCap()
        self.thread = threading.Thread(target=self._loop, args=(cap,), daemon=True)
        self.thread.start()
        return True

    def _loop(self, cap):
        """Runs on the reading thread for as long as `cap` is the camera in use."""
        measured = False  # becomes True once the real frame rate has been printed
        step = 1  # the step the log was last told about
        while self.cap is cap:
            ok, frame = cap.read()
            if self.cap is not cap:
                break  # closed or replaced while this read was waiting
            if not ok:
                time.sleep(0.01)
                continue
            now = time.monotonic()
            self.last_frame = now
            use = self.rate.keep(now)
            if self.rate.fps and not measured:
                measured = True
                self._print_measured(frame)
            if self.rate.step != step:
                step = self.rate.step
                print(f"Camera {self.index} delivers {self.rate.fps:.1f} frames a second. Using 1 frame in every {step}, "
                      f"so the models see about {self.rate.fps / step:.0f} a second.")
            if not use:
                continue  # a fast camera: this frame is skipped (see RateCap)
            with self.fresh:
                self.frame, self.stamp = frame, now
                self.number += 1
                self.fresh.notify_all()

    def _print_measured(self, frame):
        """Printed once, a second after the camera starts: what it really delivers."""
        height, width = frame.shape[:2]
        print(f"Camera {self.index} delivers {width} x {height} pictures at {self.rate.fps:.1f} frames a second (measured).")
        for warning in camera_warnings(self.width, self.height, width, height, self.rate.fps):
            print(f"WARNING: camera {self.index}: {warning}")

    def read(self, seen):
        """Wait for a frame newer than number `seen`. Returns (frame, time, number), or
        (None, 0.0, seen) if none came in READ_WAIT_SECONDS."""
        with self.fresh:
            if not self.fresh.wait_for(lambda: self.number > seen, timeout=READ_WAIT_SECONDS):
                return None, 0.0, seen
            return self.frame, self.stamp, self.number

    def recover(self):
        """Call when read() gave no frame. If the camera has stalled, it is closed and
        opened again. Returns False once there has been no picture for so long that the
        tracker should give up."""
        now = time.monotonic()
        silent = now - self.last_frame
        if silent > GIVE_UP_SECONDS:
            print(f"No picture from the camera for {silent:.0f} seconds. Giving up.")
            return False
        if camera_stalled(silent, now - self.opened):
            print(f"No picture from camera {self.index} for {silent:.1f} seconds. Closing it and opening it again.")
            self.close()
            if not self._open():
                print(f"Camera {self.index} did not open. Trying again in {FIRST_FRAME_SECONDS:.0f} seconds.")
        return True

    def close(self):
        """Stops the reading thread, then releases the camera."""
        cap, self.cap = self.cap, None  # the reading thread sees this and finishes
        if cap is None:
            return
        self.thread.join(timeout=2.0)
        if self.thread.is_alive():
            # The thread is still waiting inside cap.read(). Releasing the camera under it
            # could crash, so it is left. It is freed when that read returns or the program ends.
            print(f"Camera {self.index} is not answering, so it could not be closed properly.")
        else:
            cap.release()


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
    path = os.path.join(MODELS, f"pose_landmarker_{name}.task")
    if os.path.exists(path):
        return path, name
    for other in ("full", "lite", "heavy"):
        fallback = os.path.join(MODELS, f"pose_landmarker_{other}.task")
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


def draw_hands(frame, hands):
    """Marks the hand model's points on the mirrored picture, so you can see when it has
    your fists and when it has lost them."""
    if hands is None:
        return
    h, w = frame.shape[:2]
    for side, colour in ((0, COLOURS["left"]), (1, COLOURS["right"])):
        if np.isnan(hands[side][0][0]):
            continue
        for x, y in hands[side]:
            cv2.circle(frame, (int((1.0 - x) * w), int(y * h)), 2, colour, -1, cv2.LINE_AA)


def list_cameras(width, height, fps):
    """Tries camera numbers 0 to 5 and prints the picture size and real frame rate of each.
    The frame rate is measured, because cameras often ignore the rate they are asked for."""
    backend = cv2.CAP_DSHOW if sys.platform == "win32" else cv2.CAP_ANY
    names = dict(camera_names())  # empty if OpenCV cannot name the cameras here
    for index in range(6):
        cap = cv2.VideoCapture(index, backend)
        if not cap.isOpened():
            continue
        label = f"camera {index} '{names[index]}'" if index in names else f"camera {index}"
        cap.set(cv2.CAP_PROP_FOURCC, cv2.VideoWriter_fourcc(*"MJPG"))
        cap.set(cv2.CAP_PROP_FRAME_WIDTH, width)
        cap.set(cv2.CAP_PROP_FRAME_HEIGHT, height)
        cap.set(cv2.CAP_PROP_FPS, fps)
        for _ in range(10):  # let it settle
            cap.read()
        began, count, size = time.monotonic(), 0, None
        while time.monotonic() - began < 2.0:
            ok, frame = cap.read()
            if ok:
                count += 1
                size = frame.shape
        cap.release()
        if size is None:
            print(f"{label}: opened but gave no picture")
        else:
            print(f"{label}: {size[1]} x {size[0]}, about {count / 2.0:.0f} frames a second"
                  f"   (use it with --camera {index})")
    print("A punch lasts about five frames at 30 a second, so a camera that reaches 60 is worth using.")


def punch_name(stroke):
    technique = stroke["technique"]
    if technique in ("jab", "cross"):
        return technique.upper()
    if technique == "punch":
        return f"{stroke['hand'].upper()} PUNCH"
    return ("LEAD " if stroke["lead"] else "REAR ") + LONG_NAMES.get(technique, technique.upper())


def main():
    parser = argparse.ArgumentParser(description="Muay Thai prototype tracker")
    parser.add_argument("--camera", type=int, default=None,
                        help="camera number (default: on macOS the built-in camera, found by name, "
                             "and camera 0 everywhere else)")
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
    parser.add_argument("--no-hands", action="store_true",
                        help="do not run the hand model (faster, but no fist size for straight punches)")
    parser.add_argument("--list-cameras", action="store_true",
                        help="show which cameras work and how fast each one is, then stop")
    parser.add_argument("--no-window", action="store_true", help="do not show the camera window")
    parser.add_argument("--window", action="store_true",
                        help="show the camera window even when the packaged tracker is started by the game")
    parser.add_argument("--port", type=int, default=8765)
    parser.add_argument("--parent-pid", type=int, default=0,
                        help="process id of the game that started the tracker: the tracker stops when that process ends")
    parser.add_argument("--run-log", action="store_true",
                        help="also write everything printed to a text file next to the CSV log "
                             "(always on when packaged). Write it in full: --run-log")
    args = parser.parse_args()
    # Asked now, at the very start, while the game that started the tracker is surely still there.
    was_parent = args.parent_pid == os.getppid()
    if RUN_LOG:
        print(f"OpenCV {cv2.__version__}, MediaPipe {mp.__version__}.")

    if args.list_cameras:
        list_cameras(args.width, args.height, args.fps)
        return 0
    # Refuse to be a second tracker, and do it before the slow part (loading the models) and
    # before the camera is touched.
    if not port_is_free(args.port):
        raise SystemExit(port_taken_message(args.port))
    # The game is full screen, so a camera window would sit unseen behind it, cost time on
    # every frame, and give macOS a reason to slow a program whose window is hidden.
    show_window = not args.no_window
    if paths.FROZEN and args.parent_pid and not args.window and show_window:
        show_window = False
        print("Started by the game, so the camera window is off. --window turns it on.")
    model_path, model_name = find_model(args.model)
    hand_tracker = HandTracker(enabled=not args.no_hands)
    if not hand_tracker.available and not args.no_hands:
        print("Hand model not found, so fist size is off. Run: python download_model.py hands")
    landmarker = vision.PoseLandmarker.create_from_options(vision.PoseLandmarkerOptions(
        base_options=mp_python.BaseOptions(model_asset_path=model_path),
        running_mode=vision.RunningMode.VIDEO,
        num_poses=1,
    ))
    # Use your trained model if there is one (made by collect.py), otherwise the written rules.
    from learner import MODEL_PATH, PunchModel
    trained = None if args.rules else PunchModel.load()
    # The game is told which punches to expect: the model's own, or the four the rules know.
    server = EventServer(port=args.port, techniques=trained.techniques if trained else RULE_TECHNIQUES)
    if trained:
        threshold = args.threshold or trained.threshold
        classifier = PunchClassifier(stance=args.stance, model=trained, threshold=threshold)
        info = trained.info
        print(f"Using your trained model ({info.get('trained', '')}, tested accuracy {info.get('accuracy', 0) * 100:.0f}%).")
        print(f"Model file: {os.path.basename(MODEL_PATH)}. It can name: {', '.join(trained.techniques)}.")
    else:
        classifier = PunchClassifier(stance=args.stance, threshold=args.threshold, angle=args.angle)
        import learner
        why = "" if args.rules else learner.why_no_model()
        if why:
            print(why)
            print("Using the written rules until then.")
        else:
            print("Using the written rules. Run  python record.py  to train it on your own punches.")
    smoother = OneEuro()
    # Before the camera is opened: from here on there is something to tidy up when stopping.
    start_stop_handling(args.parent_pid, was_parent)
    source = VideoFile(args.video) if args.video else Camera(args.camera, args.width, args.height, args.fps)

    os.makedirs(paths.logs_folder(), exist_ok=True)
    log_path = os.path.join(paths.logs_folder(), SESSION + ".csv")
    log_file = open(log_path, "w", newline="")
    log = csv.writer(log_file)
    log.writerow(["time_s", "hand", "result", "technique", "reason", "intensity", "peak_speed",
                  "travel", "inward", "up", "forward", "elbow_start", "elbow_end", "threshold",
                  "early_hit", "fps", "model_ms"])
    log_file.flush()  # on the disk now, so an empty file can never mean "ran but saw nothing"

    print(f"Model: {model_name}. Stance: {args.stance}. Waiting for the game on ws://127.0.0.1:{args.port}")
    seen, last_ms, fps, last_time = 0, -1, 0.0, None
    model_ms, frames, fps_sum = 0.0, 0, 0.0
    last_punch = None
    counts = {}
    exit_code = 0
    # For the status line: when it was last printed, the frame count then, the longest wait
    # between two frames since, and when the newest frame came.
    status_at, status_frames, longest_gap, frame_at = time.monotonic(), 0, 0.0, time.monotonic()
    try:
        while not stop.is_set():
            now = time.monotonic()
            if now - status_at >= STATUS_SECONDS:
                print(status_line((frames - status_frames) / (now - status_at),
                                  None if args.video else source.rate.fps,
                                  longest_gap, model_ms, server.connected, now - frame_at))
                status_at, status_frames, longest_gap = now, frames, 0.0

            frame, t, seen = source.read(seen)
            if frame is None:
                if args.video:
                    break
                if not source.recover():
                    exit_code = 1
                    break
                continue
            frame_at = time.monotonic()
            if last_time is not None and t > last_time:
                fps += 0.1 * (1.0 / (t - last_time) - fps)
                longest_gap = max(longest_gap, t - last_time)
            last_time = t

            rgb = cv2.cvtColor(frame, cv2.COLOR_BGR2RGB)
            last_ms = max(last_ms + 1, int(t * 1000))  # the model needs times that always go up
            began = time.perf_counter()
            picture = mp.Image(image_format=mp.ImageFormat.SRGB, data=rgb)
            result = landmarker.detect_for_video(picture, last_ms)

            shown = None
            hands = None
            h, w = frame.shape[:2]
            if result.pose_landmarks:
                lm = result.pose_landmarks[0]
                # x, y, visibility, and the picture-based depth of each point.
                image = np.array([[p.x, p.y, p.visibility, p.z] for p in lm])
                world = np.array([[p.x, p.y, p.z] for p in result.pose_world_landmarks[0]])
                hands = hand_tracker.find(picture, last_ms, image, w / h)
            # How long the body and hand models take per frame, averaged. With the frame
            # rate, this shows whether slowness comes from the camera or from the processing.
            model_ms += 0.1 * (1000.0 * (time.perf_counter() - began) - model_ms)
            frames += 1
            fps_sum += fps
            if result.pose_landmarks:
                xy = smoother(image[:, :2], t)
                # Mirror x so the game shows you like a mirror.
                shown = [[round(1.0 - float(x), 4), round(float(y), 4), round(float(v), 2)]
                         for (x, y), v in zip(xy, image[:, 2])]
                server.pose(shown, aspect=w / h)

                classifier.aspect = w / h
                strokes = classifier.update(world, image, t, hands)
                # Early hits first: the game reacts to these at once, before the punch is named.
                for hit in classifier.hits:
                    server.hit(hit["id"], hit["hand"], hit["lead"], hit["intensity"])
                for stroke in strokes:
                    accepted = stroke["accepted"]
                    log.writerow([f"{t:.3f}", stroke["hand"], "punch" if accepted else "rejected",
                                  stroke["technique"], stroke["reason"], f"{stroke['intensity']:.2f}",
                                  f"{stroke['peak_speed']:.2f}", f"{stroke['travel']:.2f}",
                                  f"{stroke['inward']:.2f}", f"{stroke['up']:.2f}", f"{stroke['forward']:.2f}",
                                  f"{stroke['elbow_start']:.0f}", f"{stroke['elbow_end']:.0f}",
                                  f"{classifier.threshold:.1f}", int(stroke["hit"]),
                                  f"{fps:.0f}", f"{model_ms:.0f}"])
                    log_file.flush()
                    if accepted:
                        name = punch_name(stroke)
                        counts[name] = counts.get(name, 0) + 1
                        last_punch = (name, time.monotonic(), stroke["hand"])
                        server.strike(stroke["hand"], stroke["technique"], stroke["lead"],
                                      stroke["intensity"], stroke["confidence"],
                                      hit_id=stroke["id"], early=stroke["hit"])
                        print(f"{t:7.2f}s  {name:<14} intensity {stroke['intensity']:.2f}  speed {stroke['peak_speed']:.1f}")
            else:
                smoother.reset()
                classifier.reset()

            if show_window:
                view = cv2.flip(frame, 1)
                draw_overlay(view, shown, classifier, last_punch, fps, server.connected, model_name)
                draw_hands(view, hands)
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
        if stop_reasons:
            print(f"Stopping: {stop_reasons[0]}.")
        source.close()  # the camera first: the next tracker needs it
        log_file.close()
        cv2.destroyAllWindows()
        total = sum(counts.values())
        print(f"Finished. {total} punches: " + ", ".join(f"{k} {v}" for k, v in sorted(counts.items())))
        if frames:
            print(f"Average {fps_sum / frames:.0f} frames a second. The body and hand models took about {model_ms:.0f} ms a frame.")
        print("Log saved to", log_path)
        server.close()
    return exit_code


if __name__ == "__main__":
    raise SystemExit(main())
