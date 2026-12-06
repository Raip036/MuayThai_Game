"""A small classifier that learns your punches from examples.

It takes the measurements of one finished hand movement (direction, distance, elbow angles,
speed) and says which of four things it was: straight, hook, uppercut, or none (not a punch).

The method is softmax regression (also called multinomial logistic regression). It is the
simplest model that gives a probability for each class, it trains in under a second, and
it works with a few dozen examples per class. It needs only numpy.
"""

import json
import math
import os

import numpy as np

HERE = os.path.dirname(os.path.abspath(__file__))
# "v4": models and training mode examples saved before the latest measurements were added
# cannot be mixed in. Recordings are not affected: they hold the raw points, so their
# examples are worked out again every time.
MODEL_PATH = os.path.join(HERE, "training", "punch_model_v4.json")
CLASSES = ["straight", "hook", "uppercut", "none"]
# The raw measurements saved for every movement (see _finish in detector.py).
RAW = ["inward", "up", "forward", "travel", "elbow_start", "elbow_end",
       "end_inward", "end_up", "end_forward", "peak_speed", "duration",
       "flat_inward", "flat_up", "fore_in_start", "fore_up_start", "fore_in_end", "fore_up_end",
       "upper_in_start", "upper_up_start", "upper_in_end", "upper_up_end",
       "reach_start", "reach_end", "turn",
       "hand_start", "hand_end", "depth_start", "depth_end", "fist_start", "fist_max", "fist_seen"]


def features(stroke):
    """Turns one movement's measurements into the numbers the model looks at."""
    s = {k: float(stroke[k]) for k in RAW}
    travel = max(s["travel"], 1e-6)
    return [
        s["inward"], s["up"], s["forward"], s["travel"],
        # Direction on its own, without distance: what fraction went inward, up, forward.
        s["inward"] / travel, s["up"] / travel, s["forward"] / travel,
        s["elbow_start"] / 100.0, s["elbow_end"] / 100.0, (s["elbow_end"] - s["elbow_start"]) / 100.0,
        s["end_inward"], s["end_up"], s["end_forward"],
        s["peak_speed"] / 10.0, s["duration"] * 5.0,
        # From the flat camera picture, so they work even when depth is measured badly.
        # How the wrist moved across the picture:
        s["flat_inward"], s["flat_up"],
        # The forearm at the end, as an arrow from elbow to wrist. Pointing up: uppercut.
        # Pointing across: hook. Short, because it points at the camera: straight.
        s["fore_in_end"], s["fore_up_end"],
        math.hypot(s["fore_in_end"], s["fore_up_end"]),
        # How much the forearm shortened in the picture during the punch.
        math.hypot(s["fore_in_end"], s["fore_up_end"]) - math.hypot(s["fore_in_start"], s["fore_up_start"]),
        # The next six were chosen from a real recording, where they separated straight
        # punches from other movements better than anything based on depth.
        # A straight starts from the guard, with the wrist close to its shoulder:
        s["reach_start"], s["reach_end"] - s["reach_start"],
        # The elbow lifts in the picture as the arm goes out towards the camera, and the
        # upper arm looks shorter because it now points at the lens:
        s["upper_up_end"] - s["upper_up_start"],
        math.hypot(s["upper_in_end"], s["upper_up_end"]) - math.hypot(s["upper_in_start"], s["upper_up_start"]),
        # The punching shoulder turns towards the camera:
        s["turn"],
        # How fast the elbow straightened, in hundreds of degrees a second:
        (s["elbow_end"] - s["elbow_start"]) / max(s["duration"], 0.03) / 100.0,
        # Looming. Something coming at the lens looks bigger. These need no depth estimate.
        # How much the hand grew in the picture, from the body model's rough hand points:
        math.log(max(s["hand_end"], 1e-3) / max(s["hand_start"], 1e-3)),
        # The body model's picture-based depth of the wrist: its change, and where it ended.
        s["depth_end"] - s["depth_start"], s["depth_end"],
        # How much the fist grew, from the hand model. When the hand model did not see the
        # fist, the growth is 0 and fist_seen tells the model not to read anything into it.
        s["fist_seen"],
        math.log(max(s["fist_max"], 1e-3) / max(s["fist_start"], 1e-3)) if s["fist_seen"] else 0.0,
    ]


def _softmax(z):
    z = z - z.max(axis=1, keepdims=True)
    e = np.exp(z)
    return e / e.sum(axis=1, keepdims=True)


def fit(X, y, n_classes, l2=0.02, steps=3000, rate=0.5):
    """Trains the weights. X: examples x features (already scaled). y: class numbers."""
    n, d = X.shape
    W, b = np.zeros((d, n_classes)), np.zeros(n_classes)
    onehot = np.eye(n_classes)[y]
    # Weight each class equally, however many examples it has.
    counts = np.maximum(onehot.sum(axis=0), 1.0)
    weight = (n / (n_classes * counts))[y][:, None]
    for _ in range(steps):
        error = (_softmax(X @ W + b) - onehot) * weight
        W -= rate * (X.T @ error / n + l2 * W)
        b -= rate * error.mean(axis=0)
    return W, b


def scale(X):
    mean, std = X.mean(axis=0), X.std(axis=0)
    std[std < 1e-6] = 1.0
    return mean, std


def cross_validate(X, y, n_classes, folds=5, seed=0):
    """Trains on part of the data and tests on the rest, in turn. Returns the true and
    predicted class for every example, each predicted by a model that never saw it."""
    order = np.random.default_rng(seed).permutation(len(y))
    # Deal each class out across the folds so every fold has some of everything.
    fold = np.zeros(len(y), dtype=int)
    for c in range(n_classes):
        members = [i for i in order if y[i] == c]
        for j, i in enumerate(members):
            fold[i] = j % folds
    predicted = np.zeros(len(y), dtype=int)
    for f in range(folds):
        test = fold == f
        if not test.any() or test.all():
            continue
        mean, std = scale(X[~test])
        W, b = fit((X[~test] - mean) / std, y[~test], n_classes)
        predicted[test] = np.argmax(((X[test] - mean) / std) @ W + b, axis=1)
    return y, predicted


class PunchModel:
    def __init__(self, data):
        self.classes = data["classes"]
        self.mean = np.array(data["mean"])
        self.std = np.array(data["std"])
        self.W = np.array(data["W"])
        self.b = np.array(data["b"])
        self.speed_ref = float(data["speed_ref"])  # your hard-punch speed, used for intensity
        self.threshold = float(data["threshold"])  # suggested minimum speed for a punch
        self.info = data.get("info", {})

    @classmethod
    def load(cls, path=MODEL_PATH):
        if not os.path.exists(path):
            return None
        with open(path) as f:
            return cls(json.load(f))

    def probabilities(self, stroke):
        x = (np.array(features(stroke)) - self.mean) / self.std
        p = _softmax((x @ self.W + self.b)[None, :])[0]
        return dict(zip(self.classes, p))

    def predict(self, stroke):
        """Returns (kind, confidence). kind is "straight", "hook", "uppercut", "punch" when it
        is a punch but the type is unsure, or None when it is not a punch."""
        p = self.probabilities(stroke)
        best = max(p, key=p.get)
        if best == "none" or p.get("none", 0.0) >= 0.3:
            return None, float(p.get("none", 0.0))
        if p[best] < 0.55:
            return "punch", float(p[best])
        return best, float(p[best])
