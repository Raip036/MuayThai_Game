"""Checks how the tracker starts, keeps going and stops. Run from the tracker folder: python tests/test_lifecycle.py

Three kinds of check, none of which needs a real camera:
  - small functions on their own: which camera is chosen by name, which frames of a fast
    camera are used, when a silent camera counts as stalled, and so on;
  - the Camera class reading from a pretend camera that can fail to open or stop sending;
  - the whole tracker run as a separate program on a short made-up video: the run log, a
    second tracker on the same port, SIGTERM, and the game going away.

Like the other tests this proves the code does what it says. It says nothing about how a
real camera on a real Mac behaves.
"""

import os
import sys

# The tests live in tracker/tests; the code they test is one folder up.
TRACKER_FOLDER = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, TRACKER_FOLDER)

import io
import re
import shutil
import signal
import socket
import subprocess
import tempfile
import time

import cv2
import numpy as np
from websockets.sync.client import connect

import events
import paths
import tracker

TRACKER = os.path.join(TRACKER_FOLDER, "tracker.py")
SCRATCH = tempfile.mkdtemp(prefix="tracker_lifecycle_")


# ---------------------------------------------------------------- choosing the camera by name

FACETIME = "FaceTime HD Camera"
IPHONE = "Sam's iPhone Camera"
DESK_VIEW = "Sam's iPhone Desk View Camera"
USB = "Logitech C920"


def test_only_the_built_in_camera():
    index, reason = tracker.choose_camera([(0, FACETIME)])
    assert index == 0 and "built-in" in reason, (index, reason)


def test_phone_first_then_built_in():
    # The case that broke real runs: a nearby iPhone is camera 0.
    assert tracker.choose_camera([(0, IPHONE), (1, FACETIME)])[0] == 1


def test_built_in_first_then_phone():
    assert tracker.choose_camera([(0, FACETIME), (1, IPHONE)])[0] == 0


def test_phone_and_desk_view_and_built_in():
    assert tracker.choose_camera([(0, IPHONE), (1, DESK_VIEW), (2, FACETIME)])[0] == 2


def test_only_a_phone_falls_back_to_camera_0():
    index, reason = tracker.choose_camera([(0, IPHONE)])
    assert index == 0 and "phone" in reason, (index, reason)


def test_no_names_falls_back_to_camera_0():
    index, reason = tracker.choose_camera([])
    assert index == 0 and "no camera names" in reason, (index, reason)


def test_usb_webcam_is_chosen_over_a_phone():
    index, reason = tracker.choose_camera([(0, IPHONE), (1, USB)])
    assert index == 1 and USB in reason, (index, reason)


def test_built_in_is_preferred_to_a_usb_webcam():
    assert tracker.choose_camera([(0, USB), (1, FACETIME)])[0] == 1


def test_virtual_cameras_are_skipped():
    cameras = [(0, "OBS Virtual Camera"), (1, "Snap Camera"), (2, "Continuity Camera"), (3, "iPad Camera"), (4, USB)]
    assert tracker.choose_camera(cameras)[0] == 4


def test_camera_names_survives_opencv_failing():
    """If OpenCV cannot list cameras, the answer is an empty list, never an error."""
    # Older OpenCV has no enumerateDevices at all, which camera_names must survive too.
    real = getattr(cv2.videoio_registry, "enumerateDevices", None)

    def broken(_backend):
        raise RuntimeError("made-up failure")

    cv2.videoio_registry.enumerateDevices = broken
    try:
        assert tracker.camera_names() == []
    finally:
        if real is None:
            del cv2.videoio_registry.enumerateDevices
        else:
            cv2.videoio_registry.enumerateDevices = real
    assert isinstance(tracker.camera_names(), list)  # the real call: no camera here, but no error


def test_pick_camera_without_names_is_camera_0():
    assert tracker.pick_camera()[0] == 0  # not macOS here, so no names are asked for


# ---------------------------------------------------------------- the frame rate cap

def kept_times(fps, seconds=4.0, jitter=0.0):
    """Feeds a RateCap the arrival times of a camera at `fps` and returns the times it keeps.
    jitter: each frame arrives up to this many seconds early or late."""
    rng = np.random.default_rng(1)
    cap = tracker.RateCap()
    times = [i / fps + rng.uniform(-jitter, jitter) for i in range(int(seconds * fps))]
    return [t for t in times if cap.keep(t)], cap


def settled_gaps(kept):
    """The gaps between kept frames once the first second (the measuring) is over."""
    late = [t for t in kept if t > 1.5]
    return np.diff(late)


def test_frame_step():
    for fps, step in ((15, 1), (30, 1), (31.9, 1), (40, 1), (50, 2), (60, 2), (90, 3), (100, 3), (120, 4)):
        assert tracker.frame_step(fps) == step, (fps, tracker.frame_step(fps))


def test_30_fps_camera_keeps_every_frame():
    kept, cap = kept_times(30.0)
    assert len(kept) == 120 and cap.step == 1, (len(kept), cap.step)


def test_30_fps_camera_with_uneven_arrival_keeps_every_frame():
    # Frames up to 10 ms early or late: still a 30 a second camera, so nothing is skipped.
    kept, cap = kept_times(30.0, jitter=0.010)
    assert len(kept) == 120 and cap.step == 1, (len(kept), cap.step)


def test_60_fps_camera_is_halved_to_an_even_30():
    kept, cap = kept_times(60.0)
    gaps = settled_gaps(kept)
    assert cap.step == 2 and abs(cap.fps - 60) < 1.5, (cap.step, cap.fps)
    assert np.allclose(gaps, 1 / 30, atol=1e-6), (gaps.min(), gaps.max())


def test_50_fps_camera_is_halved_to_an_even_25():
    kept, cap = kept_times(50.0)
    gaps = settled_gaps(kept)
    assert cap.step == 2 and np.allclose(gaps, 1 / 25, atol=1e-6), (cap.step, gaps.min(), gaps.max())


def test_100_fps_camera_is_cut_to_an_even_33():
    kept, cap = kept_times(100.0)
    gaps = settled_gaps(kept)
    assert cap.step == 3 and np.allclose(gaps, 0.03, atol=1e-6), (cap.step, gaps.min(), gaps.max())


def test_every_frame_is_used_until_the_rate_is_known():
    kept, _ = kept_times(60.0, seconds=0.9)
    assert len(kept) == 54, len(kept)


# ---------------------------------------------------------------- stalls, warnings, status

def test_camera_stalled():
    stalled = tracker.camera_stalled
    assert not stalled(since_frame=0.5, since_open=100.0)  # running normally
    assert stalled(since_frame=2.5, since_open=100.0)  # went silent while running
    assert not stalled(since_frame=4.0, since_open=3.0)  # just opened, no picture yet: wait
    assert stalled(since_frame=9.0, since_open=6.5)  # opened long enough ago, still nothing
    assert stalled(since_frame=2.5, since_open=4.0)  # worked after opening, then went silent


def test_camera_warnings():
    assert tracker.camera_warnings(640, 480, 640, 480, 30.0) == []
    assert tracker.camera_warnings(640, 480, 640, 360, 29.0) == []
    big = tracker.camera_warnings(640, 480, 1920, 1080, 30.0)
    assert len(big) == 1 and "1920 x 1080" in big[0], big
    fast = tracker.camera_warnings(640, 480, 640, 480, 60.0)
    assert len(fast) == 1 and "60 frames a second" in fast[0], fast


def test_status_line():
    line = tracker.status_line(29.6, 30.1, 0.041, 21.4, True, 0.02)
    assert line == ("Status: 29.6 frames a second (camera delivers 30.1), longest gap 41 ms, "
                    "models 21 ms, game connected, last frame 0.0 s ago"), line
    video = tracker.status_line(30.0, None, 0.033, 20.0, False, 3.2)
    assert "camera" not in video and "no game connected" in video and "3.2 s ago" in video, video


# ---------------------------------------------------------------- the Camera class, with a pretend camera

class PretendCapture:
    """Stands in for cv2.VideoCapture. What it does is set on the class before a test."""
    fps = 30.0
    failed_opens = 0  # how many more opens should fail
    frames_before_stall = None  # the first camera opened stops sending after this many frames; None means never
    opens_once = False  # True: after the first camera, no camera opens again
    opened_indexes = []
    released = 0

    @classmethod
    def reset(cls, fps=30.0, failed_opens=0, frames_before_stall=None, opens_once=False):
        cls.fps, cls.failed_opens = fps, failed_opens
        cls.frames_before_stall, cls.opens_once = frames_before_stall, opens_once
        cls.opened_indexes, cls.released = [], 0

    def __init__(self, index, _backend):
        cls = PretendCapture
        first = not cls.opened_indexes
        self.works = cls.failed_opens == 0 and (first or not cls.opens_once)
        cls.failed_opens = max(0, cls.failed_opens - 1)
        self.stalls_after = cls.frames_before_stall if first else None
        if self.works:
            cls.opened_indexes.append(index)
        self.sent = 0

    def isOpened(self):
        return self.works

    def set(self, _prop, _value):
        return False

    def get(self, prop):
        return {cv2.CAP_PROP_FRAME_WIDTH: 64, cv2.CAP_PROP_FRAME_HEIGHT: 48, cv2.CAP_PROP_FPS: PretendCapture.fps}.get(prop, 0)

    def getBackendName(self):
        return "PRETEND"

    def read(self):
        if self.stalls_after is not None and self.sent >= self.stalls_after:
            time.sleep(0.05)
            return False, None
        time.sleep(1.0 / PretendCapture.fps)
        self.sent += 1
        return True, np.zeros((48, 64, 3), np.uint8)

    def release(self):
        PretendCapture.released += 1


def with_pretend_camera(check, **settings):
    """Runs check() with cv2.VideoCapture swapped for the pretend one, then puts it back."""
    real = cv2.VideoCapture
    PretendCapture.reset(**settings)
    cv2.VideoCapture = PretendCapture
    tracker.stop.clear()
    try:
        check()
    finally:
        cv2.VideoCapture = real


def read_frames(camera, wanted, seconds):
    """Reads like the main loop does until `wanted` frames have come or time is up.
    Returns how many frames came and whether the camera gave up."""
    seen, got, began = 0, 0, time.monotonic()
    while got < wanted and time.monotonic() - began < seconds:
        frame, _, seen = camera.read(seen)
        if frame is None:
            if not camera.recover():
                return got, True
        else:
            got += 1
    return got, False


def test_camera_keeps_trying_to_open_at_startup():
    def check():
        began = time.monotonic()
        camera = tracker.Camera(0, 64, 48, 30)
        got, _ = read_frames(camera, 5, 3.0)
        camera.close()
        assert got == 5 and 0.9 < time.monotonic() - began < 4.0, (got, time.monotonic() - began)
        assert PretendCapture.released == 2, PretendCapture.released  # the failed try and the real one

    with_pretend_camera(check, failed_opens=1)


def test_camera_that_never_opens_stops_with_a_message():
    def check():
        real = tracker.OPEN_SECONDS
        tracker.OPEN_SECONDS = 1.5
        try:
            tracker.Camera(3, 64, 48, 30)
            raise AssertionError("opening should have failed")
        except SystemExit as stopped:
            assert "Could not open camera 3" in str(stopped), stopped
        finally:
            tracker.OPEN_SECONDS = real

    with_pretend_camera(check, failed_opens=100)


def test_stalled_camera_is_opened_again():
    def check():
        camera = tracker.Camera(0, 64, 48, 30)
        began = time.monotonic()
        got, gave_up = read_frames(camera, 40, 8.0)  # 10 frames, a stall, then 30 from the new one
        took = time.monotonic() - began
        camera.close()
        assert got == 40 and not gave_up, (got, gave_up)
        assert PretendCapture.opened_indexes == [0, 0], PretendCapture.opened_indexes
        assert 2.0 < took < 6.0, took  # the stall is noticed after 2 seconds, not at once and not much later
        assert PretendCapture.released == 2, PretendCapture.released

    with_pretend_camera(check, frames_before_stall=10)


def test_camera_is_chosen_again_when_it_is_opened_again():
    """The phone was the only camera, so it was used. It stalls (picked up), and by then
    the built-in camera is listed too: opening again must move to the built-in one."""
    lists = [[(0, IPHONE)], [(0, IPHONE), (1, FACETIME)]]

    def check():
        real_names, real_flag = tracker.camera_names, tracker.CHOOSE_BY_NAME
        tracker.camera_names = lambda: lists[min(len(PretendCapture.opened_indexes), 1)]
        tracker.CHOOSE_BY_NAME = True
        try:
            camera = tracker.Camera(None, 64, 48, 30)
            got, _ = read_frames(camera, 20, 8.0)
            camera.close()
        finally:
            tracker.camera_names, tracker.CHOOSE_BY_NAME = real_names, real_flag
        assert got == 20 and PretendCapture.opened_indexes == [0, 1], (got, PretendCapture.opened_indexes)
        assert camera.name == FACETIME, camera.name

    with_pretend_camera(check, frames_before_stall=10)


def test_explicit_camera_number_is_kept_when_opened_again():
    def check():
        real_names, real_flag = tracker.camera_names, tracker.CHOOSE_BY_NAME
        tracker.camera_names = lambda: [(0, FACETIME), (2, IPHONE)]
        tracker.CHOOSE_BY_NAME = True
        try:
            camera = tracker.Camera(2, 64, 48, 30)  # --camera 2 was given: it wins, phone or not
            got, _ = read_frames(camera, 20, 8.0)
            camera.close()
        finally:
            tracker.camera_names, tracker.CHOOSE_BY_NAME = real_names, real_flag
        assert got == 20 and PretendCapture.opened_indexes == [2, 2], (got, PretendCapture.opened_indexes)

    with_pretend_camera(check, frames_before_stall=10)


def test_camera_gives_up_after_long_silence():
    def check():
        real = tracker.GIVE_UP_SECONDS, tracker.FIRST_FRAME_SECONDS
        tracker.GIVE_UP_SECONDS, tracker.FIRST_FRAME_SECONDS = 4.0, 1.0
        try:
            camera = tracker.Camera(0, 64, 48, 30)
            began = time.monotonic()
            got, gave_up = read_frames(camera, 1000, 10.0)
            took = time.monotonic() - began
            camera.close()
        finally:
            tracker.GIVE_UP_SECONDS, tracker.FIRST_FRAME_SECONDS = real
        assert gave_up and got == 5 and 4.0 < took < 7.0, (gave_up, got, took)
        # It tried to open the camera again, more than once, before giving up: each try
        # releases the capture it made.
        assert PretendCapture.released >= 3, PretendCapture.released

    with_pretend_camera(check, frames_before_stall=5, opens_once=True)


def test_fast_camera_is_thinned_by_the_camera_class():
    def check():
        camera = tracker.Camera(0, 64, 48, 60)
        got, _ = read_frames(camera, 10000, 3.0)
        camera.close()
        sent = camera.rate._number
        # Every frame of the first second (until the rate is known), then one in two.
        assert camera.rate.step == 2, (camera.rate.step, camera.rate.fps)
        assert 0.55 * sent < got < 0.8 * sent, (got, sent)

    with_pretend_camera(check, fps=60.0)


# ---------------------------------------------------------------- the port, the game's process, the run log

def free_port():
    """A port number nothing is using right now."""
    with socket.socket() as probe:
        probe.bind(("127.0.0.1", 0))
        return probe.getsockname()[1]


def test_port_is_free():
    port = free_port()
    assert events.port_is_free(port)
    assert events.port_is_free(port)  # asking does not use the port up
    with socket.create_server(("127.0.0.1", port)):
        assert not events.port_is_free(port)
    assert str(port) in events.port_taken_message(port)


def still_running(pid):
    """True if the process is running. A process that has ended but has not been collected
    by its parent yet (ps shows it with a Z) does not count."""
    state = subprocess.run(["ps", "-o", "stat=", "-p", str(pid)], capture_output=True, text=True).stdout.strip()
    return state != "" and not state.startswith("Z")


def test_process_exists_and_parent_gone():
    child = subprocess.Popen([sys.executable, "-c", "import time; time.sleep(60)"])
    assert tracker.process_exists(child.pid)
    assert not tracker.parent_gone(child.pid, was_parent=False)
    child.kill()
    child.wait()
    assert not tracker.process_exists(child.pid)
    assert tracker.parent_gone(child.pid, was_parent=False)
    # This test's own parent is alive and is its parent.
    assert not tracker.parent_gone(os.getppid(), was_parent=True)
    # A process that is alive but is not (any longer) this one's parent counts as gone.
    assert tracker.parent_gone(os.getpid(), was_parent=True)


def test_tee_copies_and_stamps_every_line():
    screen, file = io.StringIO(), io.StringIO()
    tee = paths.Tee(screen, file)
    tee.write("first")
    tee.write("\n")
    tee.write("Traceback:\n  line two\nValueError: bad\n")
    assert screen.getvalue() == "first\nTraceback:\n  line two\nValueError: bad\n"
    lines = file.getvalue().splitlines()
    assert len(lines) == 4 and all(re.match(r"\d\d:\d\d:\d\d ", line) for line in lines), lines
    assert lines[0].endswith(" first") and lines[2].endswith("   line two"), lines


def test_tee_carries_on_when_the_terminal_has_gone():
    class Gone:
        def write(self, _text):
            raise BrokenPipeError("nobody is reading")

        def flush(self):
            pass

    file = io.StringIO()
    tee = paths.Tee(Gone(), file)
    tee.write("still logged\n")
    tee.write("and again\n")
    assert "still logged" in file.getvalue() and "and again" in file.getvalue()
    paths.Tee(None, file).write("no terminal at all\n")
    assert "no terminal at all" in file.getvalue()


def test_session_names_do_not_collide():
    name = paths.new_session_name()
    taken = os.path.join(paths.logs_folder(), name + ".txt")
    os.makedirs(paths.logs_folder(), exist_ok=True)
    open(taken, "w").close()
    try:
        other = paths.new_session_name()
    finally:
        os.remove(taken)
    assert other != name and other.startswith("session_"), (name, other)


# ---------------------------------------------------------------- the whole tracker as a separate program

NO_CLIP = "skipped: could not make a test video on this machine"


def make_clip(name, seconds):
    """Writes a small plain video (nobody in it, so it is quick to process) and returns its
    path, or None if this machine's OpenCV cannot write video."""
    path = os.path.join(SCRATCH, name)
    if os.path.exists(path):
        return path
    for ending, code in ((".mp4", "mp4v"), (".avi", "MJPG")):
        writer = cv2.VideoWriter(path + ending, cv2.VideoWriter_fourcc(*code), 30.0, (320, 240))
        for i in range(int(seconds * 30)):
            frame = np.full((240, 320, 3), 90, np.uint8)
            cv2.circle(frame, (20 + i % 280, 120), 10, (200, 200, 200), -1)
            writer.write(frame)
        writer.release()
        check = cv2.VideoCapture(path + ending)
        readable = check.isOpened() and check.read()[0]
        check.release()
        if readable:
            os.rename(path + ending, path)  # OpenCV reads a video by what is in it, not its name
            return path
    return None


def start_tracker(clip, *extra):
    """Starts the tracker on a video with no window. Returns the process and the path of
    the file that collects everything it prints."""
    out_path = os.path.join(SCRATCH, f"output_{time.monotonic_ns()}.txt")
    command = [sys.executable, TRACKER, "--video", clip, "--no-window", "--no-hands", *extra]
    process = subprocess.Popen(command, stdout=open(out_path, "w"), stderr=subprocess.STDOUT, cwd=SCRATCH)
    return process, out_path


def wait_for_text(path, text, seconds):
    """Waits until `text` appears in the file. Returns the file's content, or fails."""
    began = time.monotonic()
    while time.monotonic() - began < seconds:
        content = open(path).read() if os.path.exists(path) else ""
        if text in content:
            return content
        time.sleep(0.1)
    raise AssertionError(f"'{text}' did not appear within {seconds} seconds. Output so far:\n{content}")


def log_files(output):
    """The run log and CSV paths of the run whose printed output this is."""
    name = re.search(r"session_\d{8}_\d{6}(_\d+)?", output).group(0)
    return os.path.join(paths.logs_folder(), name + ".txt"), os.path.join(paths.logs_folder(), name + ".csv")


def remove_logs(output):
    for path in log_files(output):
        if os.path.exists(path):
            os.remove(path)


def test_run_log_is_written():
    clip = make_clip("short", 1.0)
    if clip is None:
        return NO_CLIP
    process, out_path = start_tracker(clip, "--port", str(free_port()), "--run-log")
    code = process.wait(timeout=60)
    output = open(out_path).read()
    run_log, csv_log = log_files(output)
    try:
        assert code == 0, (code, output)
        text = open(run_log).read()
        for wanted in ("Run log:", "Started 20", "Arguments: --video", "Packaged: no", "OpenCV ", "Model: ",
                       "Waiting for the game", "Finished.", "Average ", "Log saved to"):
            assert wanted in text, (wanted, text)
        assert all(re.match(r"\d\d:\d\d:\d\d ", line) for line in text.splitlines()), text
        # The header is in the CSV although not one arm movement was logged.
        assert open(csv_log).read().startswith("time_s,hand,result"), open(csv_log).read()
    finally:
        remove_logs(output)


def test_no_run_log_unless_asked():
    clip = make_clip("short", 1.0)
    if clip is None:
        return NO_CLIP
    process, out_path = start_tracker(clip, "--port", str(free_port()))
    code = process.wait(timeout=60)
    output = open(out_path).read()
    run_log, csv_log = log_files(output)
    try:
        assert code == 0 and "Run log:" not in output, (code, output)
        assert os.path.exists(csv_log) and not os.path.exists(run_log)
    finally:
        remove_logs(output)


def test_uncaught_error_is_in_the_run_log():
    """A video that does not exist stops the tracker with a message. Printed errors like
    this, and tracebacks, go the same way: through sys.stderr into the run log."""
    process, out_path = start_tracker(os.path.join(SCRATCH, "no_such_video.mp4"), "--port", str(free_port()), "--run-log")
    code = process.wait(timeout=60)
    output = open(out_path).read()
    run_log, _ = log_files(output)
    try:
        assert code != 0 and "Could not open video" in open(run_log).read(), (code, output)
    finally:
        remove_logs(output)


def test_second_tracker_on_the_port_stops_at_once():
    clip = make_clip("short", 1.0)
    if clip is None:
        return NO_CLIP
    port = free_port()
    with socket.create_server(("127.0.0.1", port)):  # stands in for the first tracker
        process, out_path = start_tracker(clip, "--port", str(port), "--run-log")
        code = process.wait(timeout=30)
    output = open(out_path).read()
    run_log, csv_log = log_files(output)
    try:
        assert code != 0, (code, output)
        assert f"Another tracker is already running on port {port}" in output, output
        assert "Another tracker is already running" in open(run_log).read()
        # It stopped before the models, the video or camera, and the CSV.
        assert "Model:" not in output and not os.path.exists(csv_log), output
    finally:
        remove_logs(output)


def test_sigterm_stops_it_tidily():
    """SIGTERM is what the game sends when it quits. A game is connected at the time, as
    it would be."""
    clip = make_clip("long", 40.0)
    if clip is None:
        return NO_CLIP
    port = free_port()
    process, out_path = start_tracker(clip, "--port", str(port), "--run-log")
    try:
        wait_for_text(out_path, "Waiting for the game", 30)
        with connect(f"ws://127.0.0.1:{port}") as game:
            assert '"type":"info"' in game.recv(timeout=5)
            time.sleep(1.0)  # let it process some frames
            process.send_signal(signal.SIGTERM)
            code = process.wait(timeout=8)
    finally:
        process.kill()
    output = open(out_path).read()
    run_log, _ = log_files(output)
    try:
        text = open(run_log).read()
        assert code == 0, (code, output)
        for wanted in ("Stopping: signal SIGTERM received.", "Finished.", "Average ", "Log saved to"):
            assert wanted in text, (wanted, text)
    finally:
        remove_logs(output)


def test_stops_when_the_parent_pid_process_ends():
    clip = make_clip("long", 40.0)
    if clip is None:
        return NO_CLIP
    game = subprocess.Popen([sys.executable, "-c", "import time; time.sleep(120)"])  # stands in for the game
    process, out_path = start_tracker(clip, "--port", str(free_port()), "--run-log", f"--parent-pid={game.pid}")
    try:
        wait_for_text(out_path, "Waiting for the game", 30)
        time.sleep(1.5)
        assert process.poll() is None, "the tracker stopped while the game was still running"
        game.kill()
        game.wait()
        code = process.wait(timeout=8)
    finally:
        game.kill()
        process.kill()
    output = open(out_path).read()
    try:
        assert code == 0, (code, output)
        assert f"Stopping: the game (process {game.pid}) is no longer running." in output, output
        assert "Log saved to" in output, output
    finally:
        remove_logs(output)


def test_a_stop_that_gets_stuck_still_ends_the_program():
    """If the tidy stop has not finished a few seconds after it was asked for (here the
    main thread just sleeps, as if stuck inside the camera driver), the watchdog ends the
    program anyway, so a stuck tracker cannot sit on the camera for ever."""
    stuck = ("import sys, time; sys.path.insert(0, sys.argv[1]); import tracker; tracker.STOP_GRACE_SECONDS = 1.0; "
             "tracker.start_stop_handling(0, False); tracker.request_stop('a test'); time.sleep(60)")
    began = time.monotonic()
    done = subprocess.run([sys.executable, "-c", stuck, TRACKER_FOLDER], capture_output=True, text=True, timeout=30)
    assert done.returncode == 1 and "Leaving now" in done.stdout, (done.returncode, done.stdout, done.stderr[-300:])
    assert time.monotonic() - began < 15


# A stand-in game that starts the tracker as its own child, as the real game does, says
# which process the tracker is, and then just waits.
PRETEND_GAME = """
import os, subprocess, sys, time
tracker = subprocess.Popen([sys.executable, *sys.argv[2:], "--parent-pid=%d" % os.getpid()],
                           stdout=open(sys.argv[1], "w"), stderr=subprocess.STDOUT)
print(tracker.pid, flush=True)
time.sleep(120)
"""


def test_stops_when_the_game_that_started_it_is_killed():
    """The real case: the game is killed outright (SIGKILL, as a crash or Force Quit would)
    and the tracker, left without a parent, must notice and stop by itself."""
    clip = make_clip("long", 40.0)
    if clip is None:
        return NO_CLIP
    out_path = os.path.join(SCRATCH, "orphan_output.txt")
    game = subprocess.Popen([sys.executable, "-c", PRETEND_GAME, out_path, TRACKER, "--video", clip, "--no-window",
                             "--no-hands", "--run-log", "--port", str(free_port())], stdout=subprocess.PIPE, text=True)
    tracker_pid = int(game.stdout.readline())
    output = ""
    try:
        wait_for_text(out_path, "Waiting for the game", 30)
        time.sleep(1.5)
        game.kill()
        # The dead game is deliberately not collected (wait) yet: until then its process id
        # still exists, so only the "my parent has changed" check can notice.
        output = wait_for_text(out_path, "Log saved to", 8)
        assert f"Stopping: the game (process {game.pid}) is no longer running." in output, output
        # That was its last line. The program itself ends a moment later.
        began = time.monotonic()
        while still_running(tracker_pid) and time.monotonic() - began < 6:
            time.sleep(0.1)
        assert not still_running(tracker_pid), "the tracker printed its last line but is still running"
    finally:
        game.kill()
        game.wait()
        if still_running(tracker_pid):
            os.kill(tracker_pid, signal.SIGKILL)
        remove_logs(output or open(out_path).read())


if __name__ == "__main__":
    tests = [(name, fn) for name, fn in sorted(globals().items()) if name.startswith("test_")]
    failed = 0
    for name, fn in tests:
        try:
            note = fn()
            print("skip " if note else "ok   ", name, f"({note})" if note else "")
        except AssertionError as error:
            failed += 1
            print("FAIL ", name, "->", error)
    shutil.rmtree(SCRATCH, ignore_errors=True)  # the made-up videos and the trackers' printed output
    print(f"{len(tests) - failed} of {len(tests)} tests passed" if failed else f"All {len(tests)} tests passed")
    raise SystemExit(1 if failed else 0)
