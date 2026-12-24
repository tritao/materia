import unittest

import numpy as np

from m3_envelope import opening, section


class EnvelopeTests(unittest.TestCase):
    def test_hollow_section(self):
        outer = np.array([[x,y,z] for z in (0,10) for x,y in ((0,0),(10,0),(10,10),(0,10))])
        inner = outer * .6 + 2
        faces = []
        for offset in (0,8):
            for i in range(4):
                a, b = offset+i, offset+(i+1)%4
                faces.extend([[a,b,a+4],[b,b+4,a+4]])
        points = np.vstack([outer,inner])
        self.assertAlmostEqual(section(points,np.array(faces),2,3.5).area,64)
        self.assertIsNone(section(points,np.array(faces),2,11))

    def test_signed_gaps(self):
        row = dict(face="west", wall="b3", id="w", tag="W02", location="Kitchen",
                   height_mm=1200, frame_width_mm=55, sill_mm=20, threshold_mm=0, exterior_reveal_mm=91.75)
        mesh = [("IfcWindow","","Kitchen","",np.array([[0,y,100],[80,y+55,1300]]),None)
                for y in (0,1145)]
        for side,y,z in [("start",-7,0),("end",1199,0),("head",0,1312),("sill",0,80)]:
            mesh.append(("","b3/sheathing/w/"+side,"","",np.array([[0,y,z]]),None))
        result = opening(row,mesh)
        self.assertEqual([result[k+"_gap_mm"] for k in ("start","end","head","base")],[7,-1,12,0])
        with self.assertRaisesRegex(ValueError,"W02"):
            opening(row,mesh[:-1])

    def test_corner_review_distinguishes_duplicate_and_missing_eps(self):
        from m3_envelope import corner_checks
        def piece(x0,y0,x1,y1):
            points = np.array([[x,y,z] for z in (0,3000)
                               for x,y in ((x0,y0),(x1,y0),(x1,y1),(x0,y1))])
            faces = []
            for i in range(4):
                j = (i+1)%4
                faces.extend([[i,j,i+4],[j,j+4,i+4]])
            return ("","b1/sheathing/cb3/1","","",points,np.array(faces))
        south = piece(-168.5,-168.5,500,-88.5)
        west = piece(-168.5,-88.5,-88.5,500)
        def result(mesh):
            return next(row for row in corner_checks(mesh) if row[:2] == ("SW","cb3"))
        self.assertEqual(result([south,west])[-1], "CLEAR")
        self.assertEqual(result([south])[3], 388.5*80)
        self.assertEqual(result([south,west,west])[5], 388.5*80)
