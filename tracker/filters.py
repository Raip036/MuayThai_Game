"""One Euro filter: smooths jitter when a point is still, and follows quickly when it moves.

A plain average has to choose between a shaky skeleton and a laggy one. This filter smooths
hard when a point is slow (where shake is visible) and barely at all when it is fast (where
lag is visible). Casiez, Roussel and Vogel, 2012.
"""

import math

import numpy as np


def _alpha(cutoff, dt):
    tau = 1.0 / (2.0 * math.pi * cutoff)
    return 1.0 / (1.0 + tau / dt)


class OneEuro:
    """Filters a whole array of coordinates at once (for example 33 points x 2)."""

    def __init__(self, min_cutoff=1.5, beta=8.0, d_cutoff=1.0):
        self.min_cutoff = min_cutoff  # lower = smoother when still
        self.beta = beta  # higher = less lag when moving
        self.d_cutoff = d_cutoff
        self.reset()

    def reset(self):
        self.x = None
        self.dx = None
        self.t = None

    def __call__(self, x, t):
        x = np.asarray(x, dtype=float)
        if self.x is None or t <= self.t or t - self.t > 0.5:
            self.x, self.dx, self.t = x, np.zeros_like(x), t
            return x
        dt = t - self.t
        dx = (x - self.x) / dt
        self.dx = self.dx + _alpha(self.d_cutoff, dt) * (dx - self.dx)
        cutoff = self.min_cutoff + self.beta * np.abs(self.dx)
        tau = 1.0 / (2.0 * math.pi * cutoff)
        alpha = 1.0 / (1.0 + tau / dt)
        self.x = self.x + alpha * (x - self.x)
        self.t = t
        return self.x
