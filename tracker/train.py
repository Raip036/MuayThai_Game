"""Retrains the punch model from everything saved so far, and prints how accurate it is.

It learns from two places: examples saved by training mode (training/examples_v5.csv) and
recordings made by record.py (training/recordings/).

python train.py           train
python train.py --reset   delete the training mode examples and the model, to start again
                          (recordings are kept)
"""

import os
import sys

import learner
import recordings
import training


def train_all():
    """Trains from every example and recording. Returns (model data or None, report)."""
    rows = training.load_examples()
    recorded, names = recordings.all_examples()
    lines = [f"From training mode: {len(rows)} examples. From {len(names)} recordings: {len(recorded)} examples."]
    model, report = training.train(rows + recorded, info={"recordings": names})
    return model, "\n".join(lines) + "\n" + report


if __name__ == "__main__":
    if "--help" in sys.argv or "-h" in sys.argv:
        print(__doc__)
        raise SystemExit
    if "--reset" in sys.argv:
        for path in (training.EXAMPLES_PATH, learner.MODEL_PATH):
            if os.path.exists(path):
                os.remove(path)
                print("Deleted", path)
        raise SystemExit

    old = learner.old_files()
    if old:
        print(f"Not used, saved by an earlier version: {', '.join(old)}. Recordings are all used.")
    if not training.load_examples() and not recordings.all_paths():
        raise SystemExit("Nothing to learn from yet. Run: python record.py")
    model, report = train_all()
    print(report)
    if model:
        print("\nRun  python tracker.py  to use it, or  python benchmark.py  to score it.")
