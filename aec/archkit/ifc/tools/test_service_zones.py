import tempfile
import unittest
from pathlib import Path

import ifcopenshell as ifc
import ifcopenshell.util.placement
import numpy as np

from service_zones import add_zones, read_zones


class ServiceZoneTest(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.csv = Path(temp.name) / "zones.csv"
        self.header = "tag,name,x_min_mm,y_min_mm,z_min_mm,x_max_mm,y_max_mm,z_max_mm,runs\n"
        self.row = "D1,Extract,100,200,300,1100,440,540,ae19\n"
        self.csv.write_text(self.header+self.row)
        self.runs = [({"run": "ae19"}, np.array([200., 320., 420.]), np.array([1500., 320., 420.]), 50)]

    def test_face_contact_and_ifc_roundtrip(self):
        boxes = [("ceiling", True, [0, 0, 540], [1200, 800, 640])]
        zones = read_zones(self.csv, self.runs, boxes)
        model = ifc.file(schema="IFC4")
        model.create_entity("IfcBuildingStorey", GlobalId=ifc.guid.new())
        model.create_entity("IfcGeometricRepresentationContext")
        model.create_entity("IfcOwnerHistory")
        add_zones(model, zones)
        item, = ifc.file.from_string(model.to_string()).by_type("IfcBuildingElementProxy")
        self.assertEqual(item.PredefinedType, "PROVISIONFORSPACE")
        self.assertEqual(item.Tag, "D1")
        self.assertEqual(len(item.ContainedInStructure), 1)
        solid = item.Representation.Representations[0].Items[0]
        np.testing.assert_allclose([solid.SweptArea.XDim, solid.SweptArea.YDim, solid.Depth], [1., .24, .24])
        np.testing.assert_allclose(ifc.util.placement.get_local_placement(item.ObjectPlacement)[:3, 3],
                                   [.6, .32, .3])

    def test_reject_stale_run_conflicting_box_and_duplicates(self):
        with self.assertRaises(ValueError):
            read_zones(self.csv, [], [])
        with self.assertRaises(ValueError):
            read_zones(self.csv, self.runs, [("beam", False, [0, 0, 539], [1200, 800, 640])])
        for extra in [self.row, self.row.replace("D1", "D2"), self.row.replace("1100", "nan")]:
            self.csv.write_text(self.header+self.row+extra)
            with self.assertRaises(ValueError):
                read_zones(self.csv, self.runs, [])


if __name__ == "__main__":
    unittest.main()
