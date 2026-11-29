"""Downloads MediaPipe pose models next to this file.

python download_model.py            downloads full and lite (if missing)
python download_model.py heavy      downloads the heavy model
"""

import os
import sys
import urllib.request

HERE = os.path.dirname(os.path.abspath(__file__))
URL = "https://storage.googleapis.com/mediapipe-models/pose_landmarker/pose_landmarker_{0}/float16/latest/pose_landmarker_{0}.task"

names = sys.argv[1:] or ["full", "lite"]
for name in names:
    if name not in ("lite", "full", "heavy"):
        raise SystemExit(f"Unknown model '{name}'. Choose lite, full or heavy.")
    path = os.path.join(HERE, f"pose_landmarker_{name}.task")
    if os.path.exists(path):
        print(name, "already here")
        continue
    print("Downloading", name, "...")
    urllib.request.urlretrieve(URL.format(name), path)
    print("Saved", path)
