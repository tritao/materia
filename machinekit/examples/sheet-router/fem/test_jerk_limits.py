"""Independent integral and oscillator checks for the engineering jerk bounds."""
import math
import random
import unittest

from jerk_limits import modal_gains, motor_limit


class JerkBoundsTests(unittest.TestCase):
    def test_absolute_kernel_integral(self):
        for damping in [.005, .01, .03]:
            w = 2 * math.pi * 27
            alpha = damping * w
            wd = w * math.sqrt(1 - damping * damping)
            end = 24 / alpha
            count = math.ceil(end * wd * 32)
            dt = end / count
            numerical = sum(abs(math.exp(-alpha * (i + .5) * dt) *
                                (math.cos(wd * (i + .5) * dt) +
                                 alpha / wd * math.sin(wd * (i + .5) * dt)))
                            for i in range(count)) * dt
            basis = [dict(frequencyHz=27, accelerationResidueXY=[[1., 0.], [0., 0.]])]
            _, persistent = modal_gains(basis, 1., damping)
            self.assertAlmostEqual(persistent[0] * w * w / 1000 / numerical, 1., delta=2e-4)

    def test_finite_jerk_variation_bounds_exact_oscillator(self):
        rng = random.Random(724)
        for _ in range(100):
            w = 2 * math.pi * rng.uniform(24 * .85, 27 * 1.15)
            damping = rng.uniform(.005, .03)
            alpha = damping * w
            wd = w * math.sqrt(1 - damping * damping)
            ramp, plateau, cruise = [rng.uniform(.001, .3) for _ in range(3)]
            jerk = rng.uniform(.1, 100.)
            x = velocity = acceleration = 0.
            phases = zip([ramp, plateau, ramp, cruise, ramp, plateau, ramp],
                         [jerk, 0., -jerk, 0., -jerk, 0., jerk])
            for duration, control in phases:
                # Exact particular solution for linearly varying acceleration.
                particular = -acceleration / (w * w) + 2 * damping * control / w**3
                particular_v = -control / (w * w)
                homogeneous_x, homogeneous_v = x - particular, velocity - particular_v
                decay = math.exp(-alpha * duration)
                sn, cs = math.sin(wd * duration), math.cos(wd * duration)
                next_x = decay * ((cs + alpha * sn / wd) * homogeneous_x + sn / wd * homogeneous_v)
                next_v = decay * (-w * w * sn / wd * homogeneous_x + (cs - alpha * sn / wd) * homogeneous_v)
                acceleration += control * duration
                x = next_x - acceleration / (w * w) + 2 * damping * control / w**3
                velocity = next_v + particular_v
            amplitude = math.hypot(x, (velocity + alpha * x) / wd)
            self.assertLessEqual(amplitude, 8 * jerk / (w * w * wd) * (1 + 1e-12))
            self.assertAlmostEqual(acceleration, 0., delta=1e-12)

    def test_rotor_and_reflected_mass_reduce_motor_jerk(self):
        axis = dict(input=dict(metresPerRadian=.1 / (2 * math.pi * 5), efficiency=.9025,
                    massKg=196.65, motors=2, rotaryInertiaKgM2=2.1e-5,
                    cuttingForceN=300., dragForceN=30., gravityForceN=0., rotaryDragNm=0., acceleration=3.))
        low = motor_limit(axis, 1e-4, 1000., .1)
        high_inertia = motor_limit(axis, 1.5e-4, 1000., .1)
        fast = motor_limit(axis, 1e-4, 3000., .1)
        self.assertLess(high_inertia['jerkMPerS3'], low['jerkMPerS3'])
        self.assertAlmostEqual(fast['jerkMPerS3'] / low['jerkMPerS3'], 3.)


if __name__ == '__main__':
    unittest.main()
