import json
from pathlib import Path
import re
import sys
import unittest
sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
import hzmotion


def _canonical_haxe(source):
    # Committed Haxe files are formatted by `haxeon fmt` (import sorting and line wrapping).
    # Compare imports and non-comment tokens while keeping string literals verbatim.
    lines = [line for line in source.splitlines() if not line.lstrip().startswith('//')]
    imports = sorted(line.strip() for line in lines if line.lstrip().startswith('import '))
    body = '\n'.join(line for line in lines if not line.lstrip().startswith('import '))
    tokens = re.findall(r'"(?:\\.|[^"\\])*"|\w+|[^\s\w"]', body)
    return '\n'.join(imports) + '\n' + ' '.join(tokens)


class HzMotionTests(unittest.TestCase):
    def setUp(self):
        self.data = json.loads(hzmotion.REFERENCE.read_text())
    def test_pinned_runtime(self):
        self.assertEqual(_canonical_haxe(hzmotion.render(hzmotion.validate(self.data))),
                         _canonical_haxe(hzmotion.TARGET.read_text()))
    def test_no_fabricated_cad_assets(self):
        for item in self.data['cadDownloads']:
            self.assertEqual(item['status'], 403)
            self.assertNotIn('sha256', item)
    def test_wrong_bearing_interface_is_rejected(self):
        next(p for p in self.data['parts'] if p['model']=='BF12')['shaftBore']=12
        with self.assertRaisesRegex(ValueError,'floating journal'):
            hzmotion.validate(self.data)
    def test_geometry_record_cannot_silently_lose_source(self):
        self.data['parts'][0]['page']=999
        with self.assertRaisesRegex(ValueError,'drawing page'):
            hzmotion.validate(self.data)
    def test_coverage_does_not_claim_small_z_c_mount(self):
        self.assertFalse(any(r['family']=='C' and r['motorInterface']=='80E' and r['support']=='BK12' for r in self.data['coverage']))
        for family in ['A','B','C','H','L','KK']:
            self.assertTrue(any(r['family']==family for r in self.data['coverage']))
    def test_integrated_parts_keep_bearing_and_locking_scope(self):
        for p in self.data['parts']:
            if p['family']=='C':
                self.assertEqual(p['bearingArrangement'],'DF')
                self.assertIn('internal hardware',p['runningMassIncluded'])

if __name__=='__main__':unittest.main()
