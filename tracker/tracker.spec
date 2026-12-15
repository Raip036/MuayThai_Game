# PyInstaller spec for the Muay Thai tracker. Run it from this folder (tracker/):
#     pyinstaller --noconfirm tracker.spec
# Result: dist/tracker/  (tracker.exe or tracker, plus _internal/). Same file on Windows, macOS, Linux.
#
# The files in "datas" are copied into the bundle folder (dist/tracker/_internal) under the
# folder named on the right, so the program finds them as <bundle>/models/... and
# <bundle>/training/...
# paths.py works out where the bundle is (sys._MEIPASS) and builds the same two paths.
# The packaged program writes its logs to ~/MuayThaiSim/logs, not into the bundle.
# Run  python train.py  first so that training/punch_model_v6.json exists.
from PyInstaller.utils.hooks import collect_all

mp_datas, mp_binaries, mp_hidden = collect_all("mediapipe")

datas = mp_datas + [
    ("models/pose_landmarker_full.task", "models"),
    ("models/pose_landmarker_lite.task", "models"),
    ("models/hand_landmarker.task", "models"),
    ("training/punch_model_v6.json", "training"),
]

a = Analysis(
    ["tracker.py"],
    pathex=["."],
    binaries=mp_binaries,
    datas=datas,
    hiddenimports=mp_hidden,
    excludes=["tkinter", "pandas", "scipy", "IPython", "jax", "torch", "tensorflow"],
    noarchive=False,
)
pyz = PYZ(a.pure)
exe = EXE(
    pyz, a.scripts, [],
    exclude_binaries=True,
    name="tracker",
    console=True,   # keep the console: testers see errors and "Game connected"
    upx=False,
)
coll = COLLECT(exe, a.binaries, a.datas, name="tracker", upx=False)
