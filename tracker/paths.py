"""Where the tracker finds its files and writes its logs.

Run from source (python tracker.py), everything sits next to the code, as it always has:
models/, training/ and logs/ in this folder.

Packaged as a program with PyInstaller ("frozen"), the code is no longer in a normal
folder. PyInstaller copies the files listed in tracker.spec into a bundle folder (for the
one-folder build that tracker.spec makes, dist/tracker/_internal) and gives the program
its path in sys._MEIPASS, so models/ and training/ are looked for there. The bundle may be
read-only and is replaced by every update, so logs go to the user's home folder:
~/MuayThaiSim/logs.
"""

import os
import sys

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
