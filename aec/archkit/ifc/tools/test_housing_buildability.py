import unittest

import numpy as np

from housing_buildability import bar_loss, footprint_inset, gaps, nearby, reconcile


def run(a, b, x, y):
    return dict(start=x, end=y), np.array(a, float), np.array(b, float), 2


class BuildabilityTest(unittest.TestCase):
    def test_shower_supply_is_inside_planning_footprint(self):
        shower = dict(x_mm=3659, y_mm=7411, width_mm=1000, depth_mm=900)
        self.assertEqual(footprint_inset([4230, 7900], shower), 411)
        self.assertEqual(footprint_inset([4230, 7960], shower), 351)
        self.assertLess(footprint_inset([4230, 8400], shower), 0)

    def test_distance_excludes_intentional_junctions(self):
        a = run([0, 0, 0], [10, 0, 0], "a", "b")
        b = run([10, 0, 0], [10, 10, 0], "b", "c")
        c = run([0, 9, 0], [4, 9, 0], "d", "e")
        self.assertEqual(list(gaps([a, b])), [])
        self.assertAlmostEqual(next(gaps([a, c]))[0], 5)

    def test_expansion_excludes_hosts_and_current_hits(self):
        a = run([0, 0, 0], [10, 0, 0], "a", "b")
        boxes = [(name, review, [1, y, -1], [3, y+1, 1]) for name, review, y in
                 [("wall", True, 4), ("hit", False, 1), ("near", False, 8), ("far", False, 13)]]
        self.assertEqual(list(nearby([a], boxes, 10)), [(a[0], "near")])

    def test_count_shared_bar_once_exclude_sheet(self):
        bar = dict(bar="B1", route="BAR", length_mm=400, stock_mm=1000, kg=2, profile="C")
        self.assertAlmostEqual(bar_loss([bar, bar, dict(route="SHEET_REVIEW")]), 1)
        with self.assertRaises(ValueError):
            bar_loss([bar, bar, bar])

    def test_four_part_joint_preserves_every_mate(self):
        kits = [dict(storey="10", host="roof", member=str(i), tag="K1-"+str(i), family="F1",
                     profile="C", length_mm="10", dispatch="D1", revision="R") for i in range(4)]
        cuts = [dict(storey="10", wall="roof", member=k["member"], fastener="seam") for k in kits]
        joint = dict(revision="R", fastener="seam", kit_tags=" ".join(k["tag"] for k in kits))
        reconcile(kits, kits, cuts, [joint])
        with self.assertRaises(ValueError):
            reconcile(kits, kits, cuts[:-1], [joint])
        with self.assertRaises(ValueError):
            reconcile(kits, kits, cuts, [joint, joint])


if __name__ == "__main__":
    unittest.main()
