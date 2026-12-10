"""Hand tracking, used to measure how big each fist looks in the picture.

Why. One webcam is bad at depth, and a straight punch at the camera is almost all depth.
But a fist coming towards the lens gets bigger in the picture, and that can be measured
without any depth estimate. The body model only gives three rough points on each hand, so
a second MediaPipe model, the Hand Landmarker, is run to get 21 points on each hand.

The hand model is optional. If models/hand_landmarker.task is missing, or --no-hands is given,
everything still works and the fist measurements are simply marked as not seen.
"""

import os

import numpy as np

HERE = os.path.dirname(os.path.abspath(__file__))
MODEL = os.path.join(HERE, "models", "hand_landmarker.task")
# The wrist and the four knuckles at the base of the fingers. Their spread is used as the
# size of the fist. The fingertips are left out because opening the hand would change it.
PALM = [0, 5, 9, 13, 17]


def fist_size(points, aspect):
    """Size of one hand in the picture: how spread out the palm points are, in units of
    picture height. points is 21 x 2 (x, y from 0 to 1). Returns None if there is no hand."""
    if points is None or np.isnan(points[0][0]):
        return None
    palm = np.asarray(points)[PALM] * np.array([aspect, 1.0])
    return float(2.0 * np.mean(np.linalg.norm(palm - palm.mean(axis=0), axis=1)))


class HandTracker:
    def __init__(self, enabled=True):
        self.model = None
        if not enabled or not os.path.exists(MODEL):
            return
        from mediapipe.tasks import python as mp_python
        from mediapipe.tasks.python import vision
        # Low confidence settings on purpose: a fast fist is blurred, and a shaky reading is
        # more use here than none.
        self.model = vision.HandLandmarker.create_from_options(vision.HandLandmarkerOptions(
            base_options=mp_python.BaseOptions(model_asset_path=MODEL),
            running_mode=vision.RunningMode.VIDEO, num_hands=2,
            min_hand_detection_confidence=0.3, min_hand_presence_confidence=0.3,
            min_tracking_confidence=0.3))

    @property
    def available(self):
        return self.model is not None

    def find(self, mp_image, timestamp_ms, pose_image, aspect):
        """Returns a 2 x 21 x 2 array: the left hand's points, then the right hand's.
        A hand that was not found is all NaN. pose_image is the body model's 33 points for
        the same frame. Each hand found is given to whichever of the body's wrists it is
        nearest, because the hand model's own "left" and "right" labels are unreliable."""
        out = np.full((2, 21, 2), np.nan)
        if self.model is None:
            return out
        result = self.model.detect_for_video(mp_image, timestamp_ms)
        scale = np.array([aspect, 1.0])
        wrists = [np.asarray(pose_image[15][:2]) * scale, np.asarray(pose_image[16][:2]) * scale]
        shoulders = np.linalg.norm((np.asarray(pose_image[11][:2]) - np.asarray(pose_image[12][:2])) * scale)
        best = [np.inf, np.inf]
        for hand in result.hand_landmarks:
            points = np.array([[p.x, p.y] for p in hand])
            gaps = [np.linalg.norm(points[0] * scale - w) for w in wrists]
            side = int(np.argmin(gaps))
            # It must be close to that wrist (within a shoulder width) and closer than any
            # other hand already given to it.
            if gaps[side] < max(shoulders, 0.05) and gaps[side] < best[side]:
                best[side] = gaps[side]
                out[side] = points
        return out
