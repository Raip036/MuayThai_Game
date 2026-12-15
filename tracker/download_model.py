"""Downloads MediaPipe models into the models folder.

python download_model.py            downloads the full and lite body models and the hand model (if missing)
python download_model.py heavy      downloads the heavy body model
python download_model.py hands      downloads the hand model
"""

import os
import sys
import urllib.request

HERE = os.path.join(os.path.dirname(os.path.abspath(__file__)), "models")
BASE = "https://storage.googleapis.com/mediapipe-models/"
BODY = BASE + "pose_landmarker/pose_landmarker_{0}/float16/latest/pose_landmarker_{0}.task"
FILES = {
    "lite": ("pose_landmarker_lite.task", BODY.format("lite")),
    "full": ("pose_landmarker_full.task", BODY.format("full")),
    "heavy": ("pose_landmarker_heavy.task", BODY.format("heavy")),
    "hands": ("hand_landmarker.task", BASE + "hand_landmarker/hand_landmarker/float16/latest/hand_landmarker.task"),
}

if "--help" in sys.argv or "-h" in sys.argv:
    print(__doc__)
    raise SystemExit
names = sys.argv[1:] or ["full", "lite", "hands"]
os.makedirs(HERE, exist_ok=True)
for name in names:
    if name not in FILES:
        raise SystemExit(f"Unknown model '{name}'. Choose from: {', '.join(FILES)}.")
    file_name, url = FILES[name]
    path = os.path.join(HERE, file_name)
    if os.path.exists(path):
        print(name, "already here")
        continue
    print("Downloading", name, "...")
    urllib.request.urlretrieve(url, path)
    print("Saved", path)
