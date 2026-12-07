"""Scores how well the punch model carries from one session to another.

python cross_session.py            for every recording: train on all the OTHER recordings,
                                   test on this one (it never sees the session it is tested on)
python cross_session.py --pairs    train on one recording only, test on one other, for
                                   every pair

Why this exists. `benchmark.py --fair` trains on half of a recording and tests on the other
half. Both halves come from the same session: same distance from the camera, same light,
same clothes. A new session differs in all of those, so the fair score is flattering. The
number that matters for "I recorded yesterday, does it work today?" is the one printed
here. The table has the same columns as benchmark.py.
"""

import argparse

import learner
import recordings
import training
from detector import PunchClassifier


def score(train_recs, test_rec):
    """Trains on some recordings and scores the result on another one.
    Returns (result for recordings.report, model data), or (None, None) if there were too
    few examples to train."""
    rows = []
    for rec in train_recs:
        rows += recordings.examples(rec)
    data, _ = training.train(rows, save_to=None)
    if data is None:
        return None, None
    model = learner.PunchModel(data)
    classifier = PunchClassifier(stance=test_rec.stance, model=model, threshold=model.threshold)
    return recordings.evaluate(test_rec, classifier), data


def totals(result):
    """Adds up the rows of a result: right, wrong, missed, extra."""
    out = {"asked": 0, "correct": 0, "wrong": 0, "missed": 0, "extra": 0}
    for row in result["per_name"].values():
        for key in out:
            out[key] += row[key]
    return out


def main():
    parser = argparse.ArgumentParser(description="Score the punch model across sessions")
    parser.add_argument("--pairs", action="store_true", help="train on one recording, test on one other")
    args = parser.parse_args()

    recs = [recordings.Recording.load(path) for path in recordings.all_paths()]
    if len(recs) < 2:
        raise SystemExit("This needs at least two recordings. Run: python record.py")

    if args.pairs:
        jobs = [([a], b) for a in recs for b in recs if a is not b]
    else:
        jobs = [([a for a in recs if a is not b], b) for b in recs]

    summary = []
    for train_recs, test_rec in jobs:
        learned = ", ".join(rec.name for rec in train_recs)
        print(f"\n=== trained on {learned}\n=== tested on  {test_rec.name} ===")
        result, data = score(train_recs, test_rec)
        if result is None:
            print("Not enough examples to train.")
            continue
        print(f"Punch speed threshold {data['threshold']:.1f}, full power at {data['speed_ref']:.1f}\n")
        print(recordings.report(result))
        total = totals(result)
        summary.append((test_rec.name, total, result["false_punches"]))

    print("\n=== Summary: tested on a session the model had never seen ===")
    for name, total, false_punches in summary:
        print(f"{name}: {total['correct']} right of {total['asked']}, {total['wrong']} wrong, "
              f"{total['missed']} missed, {total['extra']} extra, {false_punches} false punches while not punching")


if __name__ == "__main__":
    main()
