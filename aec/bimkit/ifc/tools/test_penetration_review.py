"""Synthetic geometry exercises blocked routes without modifying a fabrication IFC."""
import csv
from pathlib import Path
from tempfile import TemporaryDirectory
import unittest

from coordinate_services import screen
from penetration_review import Review
from test_coordinate_services import run


class ReviewTests(unittest.TestCase):
    def setUp(self):
        directory = TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        self.folder = Path(directory.name)
        self.pipe = run("feed","a","b",[0,0,0],[500,0,0])
        self.stud = ("w/stud",False,[240,-20,-20],[260,20,20])
        self.member = ("IfcMember","guid","w/stud")

    def generate(self, runs, boxes, parts, rules=None):
        report = Review(runs, boxes, parts, "revision1", rules)
        _, clashes = screen(runs,boxes,report)
        report.write(self.folder,clashes)
        return report.rows, clashes

    def test_aligned_layers_share_a_mark_and_one_sleeve(self):
        pipe = run("<drop>","a","b",[0,0,100],[0,0,-200])
        boxes = [("a:derived:"+role,True,[-50,-50,z],[50,50,z+20])
                 for role,z in [("finish",0),("finish",20),("raft",-20)]]
        parts = [("IfcBuildingElementPart",str(i),b[0]) for i,b in enumerate(boxes)]
        rows, clashes = self.generate([pipe],boxes,parts)
        self.assertFalse(clashes)
        self.assertEqual([r["mark"] for r in rows],["P01","P01"])
        self.assertEqual(rows[1]["z_mm"],0)
        with (self.folder/"housing-allowances.csv").open() as f:
            self.assertEqual([r["locations"] for r in csv.DictReader(f)],["1","1"])
        html = (self.folder/"housing-review.html").read_text()
        self.assertEqual(html.count('id="P01"'),1)
        self.assertIn("&lt;drop&gt;",html)

    def test_member_remains_blocked_and_jog_avoids_adjacent_pipe(self):
        adjacent = run("adjacent","c","d",[150,-100,0],[350,-100,0])
        rows, clashes = self.generate([self.pipe,adjacent],[self.stud],[self.member])
        self.assertEqual(clashes,[("feed/1","w/stud")])
        self.assertEqual(rows[0]["via_xyz_mm"],"0 100 0 via 500 100 0")
        self.assertEqual(rows[0]["status"],"HOLD")
        self.assertFalse(rows[0]["hole_mm"])

    def test_no_jog_for_waste_or_trapped_endpoint(self):
        for system in ("waste","cold"):
            self.pipe[0]["system"] = system
            box = self.stud if system == "waste" else ("w/stud",False,[-10,-10,-10],[10,10,10])
            rows, _ = self.generate([self.pipe],[box],[self.member])
            self.assertFalse(rows[0]["via_xyz_mm"])

    def test_supplier_candidate_is_location_specific_and_still_a_clash(self):
        file = self.folder/"rules.csv"
        header = "revision,run,segment,member_guid,x_mm,y_mm,z_mm,hole_mm,reference\n"
        valid = "revision1,feed,1,guid,250,0,0,5,example\n"
        file.write_text(header+valid)
        rows, clashes = self.generate([self.pipe],[self.stud],[self.member],file)
        self.assertTrue(clashes)
        self.assertEqual(rows[0]["hole_mm"],5)
        self.assertEqual(rows[0]["status"],"HOLD")
        for value in (valid*2,valid.replace("revision1","old"),valid.replace("250","260"),
                      valid.replace(",5,",",1,"),valid.replace("guid","other"),valid.replace("example","")):
            file.write_text(header+value)
            with self.assertRaises(ValueError):
                self.generate([self.pipe],[self.stud],[self.member],file)

    def test_fastener_is_not_a_steel_hole(self):
        part = ("IfcMechanicalFastener","pin","rivet")
        rows, clashes = self.generate([self.pipe],[self.stud],[part])
        self.assertTrue(clashes)
        self.assertEqual(rows[0]["category"],"obstruction")
        self.assertFalse(rows[0]["member_guid"])

    def test_empty_register_has_header(self):
        rows, _ = self.generate([self.pipe],[("away",False,[5000,0,0],[5010,50,50])],[self.member])
        self.assertEqual(rows,[])
        self.assertTrue((self.folder/"housing-review.csv").read_text().startswith("mark,run,"))


if __name__ == "__main__":
    unittest.main()
