"""Exact step responses exercise modal dynamics independently of the recurrence."""
import math
import unittest
import numpy as np
from dynamic_error import shaper
from modal_response import response


class ModalResponseTests(unittest.TestCase):
    def test_exact_damped_and_shaped_step_responses(self):
        frequency, dt, duration, acceleration = 5., .0005, .35, 3.
        residue = .7
        w = 2 * math.pi * frequency
        basis = [dict(frequencyHz=frequency, accelerationResidueXY=[[0., 0.], [0., residue]])]
        equilibrium = [[0., 0.], [0., -1000 * residue / (w * w)]]
        profile = dict(duration=duration, distance=.5 * acceleration * duration**2,
                       v0=0., v1=acceleration * duration,
                       rows=[[0., 0., 0., acceleration, 0.],
                             [duration, .5 * acceleration * duration**2,
                              acceleration * duration, acceleration, 0.]])
        for kind, damping in [('none', .01), ('ZV', 0.), ('ZVD', 0.)]:
            with self.subTest(kind=kind):
                pulses = shaper(kind, frequency, damping)
                end = duration + pulses[-1][0]
                now = np.arange(1, math.ceil((end + .5) / dt) + 1) * dt
                root = math.sqrt(1 - damping**2)
                def step(t):
                    t = np.maximum(t, 0)
                    return -1000 * residue * acceleration / w**2 * (
                        1 - np.exp(-damping * w * t) * (
                            np.cos(root * w * t) + damping / root * np.sin(root * w * t)))
                exact = sum(weight * (step(now - delay) - step(now - delay - duration))
                            for delay, weight in pulses)
                result = response(basis, equilibrium, [profile], kind, 1., damping, dt,
                                  frequency, tuning_damping=damping)
                self.assertAlmostEqual(result['peakElasticFollowingMm'], float(np.abs(exact).max()), delta=1e-9)
                self.assertAlmostEqual(result['residualPeakAfterTransitionMm'],
                                       float(np.abs(exact[now >= end]).max()), delta=1e-9)
                self.assertAlmostEqual(result['contourDurationS'], end, delta=1e-14)


if __name__ == '__main__':
    unittest.main()
