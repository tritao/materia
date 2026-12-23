import unittest

import numpy as np

from m3_installation import conflicts, volume


def prism(role, outline, start=0, end=1):
    tag = "b1/installation/d3/"+role+"/base"
    points = np.array([[x,y,z] for x in (start,end) for y,z in outline], dtype=float)
    faces = []
    n = len(outline)
    for i in range(n):
        j = (i+1) % n
        faces.extend([[i,j,i+n], [j,j+n,i+n]])
    for i in range(1,n-1):
        faces.extend([[0,i+1,i], [n,n+i,n+i+1]])
    return "IfcBuildingElementPart", tag, role, role, points, np.array(faces)


class InstallationTests(unittest.TestCase):
    def test_swept_volume_in_world_coordinates(self):
        part = prism("threshold-support", [(98,124),(251,124),(251,134),(98,134)], 7800, 9600)
        self.assertAlmostEqual(volume(*part[-2:]), 1800*153*10)

    def test_face_contact_and_intrusion(self):
        block = [(98,124),(251,124),(251,134),(98,134)]
        mesh = [prism("threshold-support", block, 10, 20), prism("side", block, 20, 30)]
        self.assertFalse(list(conflicts(mesh, {0}, {})))
        mesh[1] = prism("side", block, 19.9, 30)
        self.assertEqual(len(list(conflicts(mesh, {0}, {}))), 1)

    def test_resolves_sloping_end_dam_against_tray(self):
        tray = prism("drain-tray", [(98,0),(-40,-5),(-40,-18),(-39,-18),(-39,-6),(98,-1)], 0, 1200)
        for bottom in (-5, -6):
            dam = prism("end-dam", [(98,0),(-40,bottom),(-40,0)])
            self.assertEqual(len(list(conflicts([tray,dam], {0,1}, {"d3":0}))), int(bottom == -6))

    def test_outside_lip_clears_board_but_not_a_raised_edge(self):
        tray = prism("drain-tray", [(98,0),(-40,-5),(-40,-18),(-39,-18),(-39,-6),(98,-1)], 0, 1200)
        for top in (-10, -1):
            panel = prism("exterior", [(6,-80),(86,-80),(86,top),(6,top)], 0, 600)
            panel = (panel[0], "b1/sheathing/cb3/0", *panel[2:])
            hits = list(conflicts([tray,panel], {0}, {"d3":0}))
            self.assertEqual(len(hits), int(top == -1))
