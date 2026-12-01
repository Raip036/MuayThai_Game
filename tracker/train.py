"""Retrains the punch model from every example saved so far, and prints how accurate it is.

python train.py           train from training/examples_v2.csv
python train.py --reset   delete all examples and the model, to start again
"""

import os
import sys

import learner
import training

if "--reset" in sys.argv:
    for path in (training.EXAMPLES_PATH, learner.MODEL_PATH):
        if os.path.exists(path):
            os.remove(path)
            print("Deleted", path)
    raise SystemExit

rows = training.load_examples()
if not rows:
    raise SystemExit("No examples yet. Run: python collect.py")
model, report = training.train(rows)
print(report)
if model:
    print("\nRun  python tracker.py  to use it.")
