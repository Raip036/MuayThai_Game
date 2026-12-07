"""Scores the punch detector on saved recordings, so changes can be compared with numbers.

python benchmark.py                 score every recording with what the tracker would use
                                    (your trained model if there is one, otherwise the rules)
python benchmark.py --rules         score the written rules
python benchmark.py --fair          score a trained model fairly: train on half of each
                                    recording, test on the other half, and swap
python benchmark.py FILE.npz        score one recording

Make a recording first with:  python record.py

How to read the table. Each row is one punch type. "asked" is how many you threw.
"early hit" is how many got the instant hit the game reacts to. "named" is how many were
reported as a punch, "right" how many of those got the right name, "wrong" the wrong name.
"missed" got neither a hit nor a name. "extra" is punches reported that you did not throw.
"""

import argparse

import learner
import recordings
import training
from detector import PunchClassifier


def main():
    parser = argparse.ArgumentParser(description="Score the punch detector on recordings")
    parser.add_argument("files", nargs="*", help="recordings to score (default: all)")
    parser.add_argument("--rules", action="store_true", help="use the written rules, not the trained model")
    parser.add_argument("--fair", action="store_true", help="train on half of each recording, test on the other half")
    parser.add_argument("--threshold", type=float, help="override the punch speed threshold")
    args = parser.parse_args()

    paths = args.files or recordings.all_paths()
    if not paths:
        raise SystemExit("No recordings yet. Run: python record.py")
    model = None if args.rules or args.fair else learner.PunchModel.load()
    if model is None and not args.rules and not args.fair and learner.why_no_model():
        print(learner.why_no_model())

    for path in paths:
        rec = recordings.Recording.load(path)
        asked = sum(w["kind"] == "punch" for w in rec.windows)
        print(f"\n=== {rec.name}: {asked} punches, {rec.fps:.0f} frames a second, stance {rec.stance} ===")
        if args.fair:
            # Examples from everywhere except this recording are used in both halves.
            others = training.load_examples()
            for other in recordings.all_paths():
                if other != path:
                    others += recordings.examples(recordings.Recording.load(other))
            result = recordings.fair_score(rec, others)
            if result is None:
                print("Not enough examples in this recording to train on half of it.")
                continue
            print("Method: trained model, tested only on punches it had not seen\n")
        else:
            if model is not None:
                threshold = args.threshold or model.threshold
                classifier = PunchClassifier(stance=rec.stance, model=model, threshold=threshold)
                print(f"Method: your trained model ({model.info.get('trained', '')})")
                if rec.name in model.info.get("recordings", []):
                    print("This model learned from this recording, so these numbers are flattering.")
                    print("For an honest figure use --fair, or score a recording made afterwards.")
            else:
                classifier = PunchClassifier(stance=rec.stance, threshold=args.threshold)
                print("Method: written rules")
            print()
            result = recordings.evaluate(rec, classifier)
        print(recordings.report(result))


if __name__ == "__main__":
    main()
