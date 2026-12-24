"""Run with python aec/archkit/ifc/tools/test_coordinate_services.py."""
import unittest

import numpy as np

from coordinate_services import screen, strips


def run(label, start, end, a, b):
    row = dict(name=label, segment="1", run=label, start=start, end=end, system="cold")
    return row, np.array(a, dtype=float), np.array(b, dtype=float), 1.0


class ServiceScreenTest(unittest.TestCase):
    def test_radius_and_parallel_axes(self):
        boxes = [("stud", False, [4,1,-1], [6,2,1]),
                 ("clear", False, [4,-3,-1], [6,-1.1,1]),
                 ("wall", True, [3,-2,-2], [4,2,2]),
                 ("wall", True, [6,-2,-2], [7,2,2])]
        reviews, clashes = screen([run("feed", "a","b", [0,0,0], [10,0,0])], boxes)
        self.assertEqual(clashes, [("feed/1","stud")])
        self.assertEqual(len(reviews), 1)
        self.assertEqual(reviews[0][5:8], [5,0,0])

    def test_crossing_tee_and_backtrack(self):
        boxes = [("away", False, [99,99,99], [100,100,100])]
        feed = run("feed", "a","b", [0,0,0], [10,0,0])
        for branch, count in [
            (run("cross", "c","d", [5,-5,1], [5,5,1]), 1),
            (run("above", "c","d", [5,-5,3], [5,5,3]), 0),
            (run("tee", "b","c", [10,0,0], [10,5,0]), 0),
            (run("double", "b","c", [10,0,0], [5,0,0]), 1),
        ]:
            self.assertEqual(len(screen([feed,branch], boxes)[1]), count)

    def test_sloping_solid_leaves_the_space_below_clear(self):
        # A 0.1 m panel rising 1 m over 5 m, as two long triangles on each face.
        xyz = np.array([[x, y, y/5+z] for z in (0, .1) for y in (0, 5) for x in (0, 10)])
        faces = np.array([[0,1,3], [0,3,2], [4,5,7], [4,7,6]])
        boxes = [("panel", False, low*1000, high*1000) for low, high in strips(xyz, faces)]
        self.assertEqual(len(boxes), 50)
        self.assertEqual(min(low[2] for *_, low, _ in boxes), 0)
        self.assertAlmostEqual(max(high[2] for *_, high in boxes), 1100)
        below = run("below", "a", "b", [5000,2500,450], [5000,2600,450])
        inside = run("inside", "a", "b", [5000,2500,550], [5000,2600,550])
        self.assertEqual(screen([below], boxes)[1], [])
        self.assertEqual(screen([inside], boxes)[1], [("inside/1", "panel")])


if __name__ == "__main__":
    unittest.main()
