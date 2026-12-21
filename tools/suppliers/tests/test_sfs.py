import sys
import unittest
from pathlib import Path
sys.path.insert(0,str(Path(__file__).resolve().parents[1]))
import sfs

class SfsTests(unittest.TestCase):
    def test_rows_are_consistent(self):
        rows=sfs.rows()
        self.assertEqual(len({r['model'] for r in rows}),len(rows))
        for r in rows:self.assertLess(r['W']+r['X'],r['A']+1)

    def test_generated_data_is_current(self):
        self.assertEqual(sfs.TARGET.read_text(),sfs.generated())

    def test_loads_convert_from_kgf(self):
        self.assertIn('dynamicLoad: '+repr(round(843*9.80665,3)),sfs.generated())

if __name__=='__main__':unittest.main()
