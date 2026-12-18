"""Where the tracker finds its files and writes its logs.

Run from source (python tracker.py), everything sits next to the code, as it always has:
models/, training/ and logs/ in this folder.

Packaged as a program with PyInstaller ("frozen"), the code is no longer in a normal
folder. PyInstaller copies the files listed in tracker.spec into a bundle folder (for the
one-folder build that tracker.spec makes, dist/tracker/_internal) and gives the program
its path in sys._MEIPASS, so models/ and training/ are looked for there. The bundle may be
read-only and is replaced by every update, so logs go to the user's home folder:
~/MuayThaiSim/logs.

Each run writes up to two files there with the same name: session_<date>_<time>.csv (one
row per arm movement) and, when the run log is on, session_<date>_<time>.txt (a copy of
everything the tracker printed). The run log exists because the game starts the packaged
tracker with no terminal, so without it nobody can see why a run went wrong.
"""

import os
import platform
import sys
import time

HERE = os.path.dirname(os.path.abspath(__file__))
FROZEN = bool(getattr(sys, "frozen", False))


def bundle_folder():
    """The folder that holds models/ and training/."""
    if FROZEN:
        # If _MEIPASS is missing, fall back to the folder the program itself is in.
        return getattr(sys, "_MEIPASS", os.path.dirname(os.path.abspath(sys.executable)))
    return HERE


def logs_folder():
    """The folder session logs are written to."""
    if FROZEN:
        return os.path.join(os.path.expanduser("~"), "MuayThaiSim", "logs")
    return os.path.join(HERE, "logs")


BUNDLE = bundle_folder()
MODELS = os.path.join(BUNDLE, "models")  # MediaPipe .task files
TRAINING = os.path.join(BUNDLE, "training")  # the trained punch model and the recordings


def new_session_name():
    """The name this run's log files share, made from the date and time, for example
    session_20261218_111516. If two runs start in the same second the later one gets _2
    (then _3 ...) on the end, so one run never writes into another run's files."""
    base = time.strftime("session_%Y%m%d_%H%M%S")
    name, number = base, 1
    while any(os.path.exists(os.path.join(logs_folder(), name + ending)) for ending in (".csv", ".txt")):
        number += 1
        name = f"{base}_{number}"
    return name


class Tee:
    """Stands in for sys.stdout or sys.stderr. Everything printed still goes to the real
    one, and a copy goes to the run log with the time of day in front of each line.

    The copy is pushed to the disk after every write, so the file is complete up to the
    last line even if the tracker is killed a moment later."""

    def __init__(self, stream, log_file):
        self.stream = stream  # the real stdout or stderr, or None if there is nowhere to print
        self.log_file = log_file
        self.line_start = True  # True when the next text written begins a new line

    def write(self, text):
        if self.stream is not None:
            try:
                self.stream.write(text)
                self.stream.flush()
            except (OSError, ValueError):
                # The terminal or pipe has gone away. That must not stop the tracker, so
                # from now on only the file is written.
                self.stream = None
        # One write can hold several lines (a traceback does), so stamp each of them.
        for piece in text.splitlines(keepends=True):
            if self.line_start:
                self.log_file.write(time.strftime("%H:%M:%S "))
            self.log_file.write(piece)
            self.line_start = piece.endswith("\n")
        self.log_file.flush()
        return len(text)

    def flush(self):
        pass  # write() has already flushed both

    def isatty(self):
        return False


def has_terminal():
    """True if the error output is a terminal window that somebody could be reading."""
    try:
        return os.isatty(2)
    except OSError:
        return False


def start_run_log(name):
    """Starts copying everything the tracker prints into <logs folder>/<name>.txt and
    returns that path. Call it as early as possible: only what is printed afterwards is
    kept, and that should include an import that fails."""
    os.makedirs(logs_folder(), exist_ok=True)
    path = os.path.join(logs_folder(), name + ".txt")
    log_file = open(path, "a", encoding="utf-8", errors="replace")

    # Python's own errors (a traceback, for example) are printed to sys.stderr, so the Tee
    # catches them. OpenCV and MediaPipe are not Python inside: they write their warnings
    # straight to the process's error output, past sys.stderr. When the packaged tracker is
    # started by the game there is no terminal to show those, so the error output itself is
    # pointed at the run log. They are often the lines that say what is wrong with a camera.
    error_stream = sys.stderr
    if FROZEN and not has_terminal():
        try:
            os.dup2(log_file.fileno(), 2)  # 2 is the number every program's error output has
            error_stream = None  # it now leads to the file, so the Tee must not write it twice
        except OSError:
            pass  # not possible here: carry on with Python's own output only
    sys.stdout = Tee(sys.stdout, log_file)
    sys.stderr = Tee(error_stream, log_file)

    print("Run log:", path)
    print(f"Started {time.strftime('%Y-%m-%d %H:%M:%S')} as process {os.getpid()} (started by process {os.getppid()}).")
    print("Arguments:", " ".join(sys.argv[1:]) or "none")
    print(f"Python {platform.python_version()} on {platform.platform()}. Packaged: {'yes' if FROZEN else 'no'}.")
    return path
