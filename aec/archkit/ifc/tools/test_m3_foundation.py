import unittest

from m3_foundation import north_crossing, opening


class RaftReviewTest(unittest.TestCase):
    def test_outlet_crown_uses_slope_and_inside_face(self):
        inside, outside, gap = north_crossing((5140,7810,-640), (5140,8900,-665), 110, 8000, 8600, -480)
        self.assertAlmostEqual(inside, -644.358, places=3)
        self.assertAlmostEqual(outside, -658.119, places=3)
        self.assertAlmostEqual(gap, 109.343, places=3)
        with self.assertRaises(ValueError):
            north_crossing((5140,7810,-640), (5140,8500,-665), 110, 8000, 8600, -480)

    def test_study_radius_and_nearest_anchor(self):
        args = ("P09", (5140,7810), 110, 25, (400,400,10400,8000))
        result = opening(*args, {"J2": (5500,7000), "J1": (5140,8400)})
        self.assertEqual(result["study_diameter_mm"], 160)
        self.assertEqual(result["edge_gap_mm"], 110)
        self.assertEqual(result["nearest_anchor"], "J1")
        with self.assertRaises(ValueError):
            opening(*args, {"J3": (5224,7810)})
        with self.assertRaises(ValueError):
            opening("P09", (5140,7920), 110, 25, args[-1], {"J1": (5140,8400)})
        with self.assertRaises(ValueError):
            opening("P09", (5140,7810), 110, -1, args[-1], {"J1": (5140,8400)})
