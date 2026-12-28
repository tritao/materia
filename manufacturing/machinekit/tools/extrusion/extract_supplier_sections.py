#!/usr/bin/env python3
"""Extract analytic XY end-face curves from the pinned Motedis STEP files.

No CAD dependency. Only planar constant-Z faces with LINE/CIRCLE boundaries are
accepted. Every arc is retained as an exact three-point arc, never tessellated.
Inputs stay in the ignored build directory. Run from the repository root.
"""
import argparse
import hashlib
import json
import math
import pathlib
import re
import urllib.request
import zipfile

ROOT = pathlib.Path(__file__).resolve().parents[4]
MANIFEST = ROOT / 'manufacturing/machinekit/tools/extrusion/supplier-sections.json'
OUTPUT = ROOT / 'manufacturing/machinekit/extrusion/src/SupplierSectionData.hx'
DATA = ROOT / 'manufacturing/machinekit/extrusion/src/supplier-section-data.json'


def split(text):
    result, start, depth, quoted = [], 0, 0, False
    for i, c in enumerate(text):
        if c == "'": quoted = not quoted
        if quoted: continue
        if c == '(': depth += 1
        if c == ')': depth -= 1
        if c == ',' and depth == 0:
            result.append(text[start:i].strip()); start = i + 1
    result.append(text[start:].strip())
    return result


def extract(text):
    entities = {}
    for key, value in re.findall(r'#(\d+)\s*=\s*(.*?);', text, re.S):
        match = re.fullmatch(r'(\w+)\((.*)\)', value.strip(), re.S)
        if match: entities['#' + key] = (match[1], split(match[2]))
    def args(ref, kind=None):
        name, values = entities[ref]
        if kind and name != kind: raise ValueError((ref, name, kind))
        return values
    def refs(value): return re.findall(r'#\d+', value)
    def vector(ref): return [float(v) for v in split(args(ref)[1][1:-1])]
    def vertex(ref): return vector(args(ref, 'VERTEX_POINT')[1])
    candidates = []
    for ref, (name, values) in entities.items():
        if name != 'ADVANCED_FACE' or entities[values[2]][0] != 'PLANE': continue
        axis = args(args(values[2], 'PLANE')[1], 'AXIS2_PLACEMENT_3D')
        origin, normal = vector(axis[1]), vector(axis[2])
        if abs(origin[2]) > 1e-7 or abs(abs(normal[2]) - 1) > 1e-7: continue
        loops = []
        for bound in refs(values[1]):
            boundary = args(bound); loop = args(boundary[1], 'EDGE_LOOP')
            curves = []
            for oriented in refs(loop[1]):
                oriented_args = args(oriented, 'ORIENTED_EDGE')
                edge = args(oriented_args[3], 'EDGE_CURVE')
                forward = oriented_args[4] == '.T.'
                p, q = vertex(edge[1]), vertex(edge[2])
                if not forward: p, q = q, p
                if abs(p[2]) > 1e-7 or abs(q[2]) > 1e-7: raise ValueError('Non-planar boundary')
                kind, curve = entities[edge[3]]
                if kind == 'LINE': curves.append([p[0], p[1], q[0], q[1]])
                elif kind == 'CIRCLE':
                    placement = args(curve[1], 'AXIS2_PLACEMENT_3D')
                    c, n, x = vector(placement[1]), vector(placement[2]), vector(placement[3])
                    y = [n[1]*x[2]-n[2]*x[1], n[2]*x[0]-n[0]*x[2], n[0]*x[1]-n[1]*x[0]]
                    def angle(v):
                        d = [v[i]-c[i] for i in range(3)]
                        return math.atan2(sum(d[i]*y[i] for i in range(3)), sum(d[i]*x[i] for i in range(3)))
                    a, b = angle(p), angle(q)
                    sense = (edge[4] == '.T.') == forward
                    sweep = (b-a) % (2*math.pi) if sense else -((a-b) % (2*math.pi))
                    if math.dist(p, q) < 1e-7: sweep = 2*math.pi if sense else -2*math.pi
                    radius = float(curve[2])
                    def point(theta): return [c[i]+radius*(math.cos(theta)*x[i]+math.sin(theta)*y[i]) for i in range(2)]
                    pieces = 2 if abs(sweep) > math.pi * 1.99 else 1
                    for j in range(pieces):
                        a0, a1 = a+sweep*j/pieces, a+sweep*(j+1)/pieces
                        curves.append(point(a0)+point((a0+a1)/2)+point(a1))
                else: raise ValueError('Unsupported boundary curve: ' + kind)
            # STEP end-face boundaries must be in traversal order and closed.
            for i, curve in enumerate(curves):
                if math.dist(curve[-2:], curves[(i+1) % len(curves)][:2]) > 1e-5: raise ValueError('Disconnected boundary')
            loops.append((entities[bound][0] == 'FACE_OUTER_BOUND', curves))
        loops.sort(key=lambda loop: not loop[0])
        if sum(outer for outer, _ in loops) != 1: raise ValueError('Expected one outside wire')
        candidates.append([curves for _, curves in loops])
    if len(candidates) != 1: raise ValueError(f'Expected one start face, got {len(candidates)}')
    loops = candidates[0]
    points = [c[i:i+2] for c in loops[0] for i in range(0, len(c), 2)]
    bounds = [min(p[i] for p in points) for i in range(2)] + [max(p[i] for p in points) for i in range(2)]
    center = [(bounds[i] + bounds[i+2])/2 for i in range(2)]
    return [[[round(v-center[i % 2], 7) for i, v in enumerate(c)] for c in loop] for loop in loops]


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--download', action='store_true')
    parser.add_argument('--check', action='store_true')
    options = parser.parse_args()
    manifest = json.loads(MANIFEST.read_text())
    cache = ROOT / 'build/extrusion-supplier-research'; cache.mkdir(parents=True, exist_ok=True)
    entries = {}
    for row in manifest['profiles']:
        path = cache / (row['id'] + '.zip')
        if options.download and not path.exists(): path.write_bytes(urllib.request.urlopen(row['cadUrl'], timeout=30).read())
        raw = path.read_bytes()
        if hashlib.sha256(raw).hexdigest() != row['zipSha256']: raise ValueError('Source ZIP checksum mismatch: ' + row['id'])
        with zipfile.ZipFile(path) as archive: step = archive.read(row['stepFile'])
        if hashlib.sha256(step).hexdigest() != row['stepSha256']: raise ValueError('Source STEP checksum mismatch: ' + row['id'])
        (cache / (row['id'] + '.stp')).write_bytes(step)
        loops = extract(step.decode('latin1'))
        if row.get("rotate90"):
            loops = [[[v for i in range(0, len(curve), 2) for v in [-curve[i+1], curve[i]]] for curve in loop] for loop in loops]
        entries[row['id']] = {
            'info': {
                'cadUrl': row['cadUrl'],
                'productUrl': row['productUrl'],
                'sha256': row['stepSha256'],
                'checkedDate': row['checkedDate'],
                'columns': row['columns'],
                'rows': row['rows'],
                'area': row['sectionAreaMm2'],
            },
            'loops': loops,
        }
        print(row['id'], 'wires:', len(loops), 'curves:', sum(map(len, loops)))
    data = json.dumps({'ids': [row['id'] for row in manifest['profiles']], 'entries': entries}, separators=(',', ':')) + '\n'
    generated = '''package machinekit.extrusion;

import materia.project.JsonText;
import std.collections.ReadonlyArray;
import std.collections.ReadonlyMap;
import std.json.Json;
import std.json.JsonObject;
import std.json.JsonValue;
import std.thread.Once;

typedef SupplierSectionInfo = {
  final cadUrl:String;
  final productUrl:String;
  final sha256:String;
  final checkedDate:String;
  final columns:Int;
  final rows:Int;
  final area:Float;
}

private typedef SupplierSectionEntry = {
  final info:SupplierSectionInfo;
  final loops:ReadonlyArray<ReadonlyArray<ReadonlyArray<Float>>>;
}

private typedef SupplierSectionTables = {
  final ids:ReadonlyArray<String>;
  final entries:ReadonlyMap<String, SupplierSectionEntry>;
}

/** Analytic end-face dimensions extracted from pinned supplier CAD.
 * Generated by machinekit/tools/extrusion/extract_supplier_sections.py.
 * Source URLs, hashes and verification scope: supplier-sections.json in that directory.
 * Each segment is [startXY,endXY] or [startXY,midXY,endXY] for a circular arc.
 */
class SupplierSectionData {
  static final CACHE = Once<SupplierSectionTables>();

  static function tables():SupplierSectionTables return CACHE.get(() -> {
    final root = requireObject(JsonText.parse(Embed.text("supplier-section-data.json"), "supplier-section-data.json"),
      "supplier-section-data.json");
    final entriesObj = requireObject(root.field("entries"), "entries");
    final entries = Map<String, SupplierSectionEntry>();
    for (field in entriesObj) {
      final item = requireObject(field.value, field.name);
      final infoObj = requireObject(item.field("info"), "info");
      final loops:ReadonlyArray<ReadonlyArray<ReadonlyArray<Float>>> =
        [for (loopVal in requireArray(item.field("loops"), "loops"))
        [for (curveVal in requireArray(loopVal, "loop"))
        [for (coordVal in requireArray(curveVal, "curve")) requireNumber(coordVal, "coord")]]];
      entries.set(field.name, {
        info: {
          cadUrl: requireString(infoObj.field("cadUrl"), "cadUrl"),
          productUrl: requireString(infoObj.field("productUrl"), "productUrl"),
          sha256: requireString(infoObj.field("sha256"), "sha256"),
          checkedDate: requireString(infoObj.field("checkedDate"), "checkedDate"),
          columns: requireInt(infoObj.field("columns"), "columns"),
          rows: requireInt(infoObj.field("rows"), "rows"),
          area: requireNumber(infoObj.field("area"), "area")
        },
        loops: loops
      });
    }
    return {
      ids: [for (item in requireArray(root.field("ids"), "ids")) requireString(item, "id")],
      entries: entries
    };
  });

  static function entry(id:String):SupplierSectionEntry {
    final found = tables().entries.get(id);
    if (found == null) throw "Unknown supplier section: " + id;
    return found;
  }

  public static function loops(id:String):Array<Array<Array<Float>>>
    return [for (loop in entry(id).loops) [for (curve in loop) curve.copy()]];

  public static function ids():Array<String> return tables().ids.copy();

  public static function info(id:String):SupplierSectionInfo {
    final s = entry(id).info;
    return {
      cadUrl: s.cadUrl,
      productUrl: s.productUrl,
      sha256: s.sha256,
      checkedDate: s.checkedDate,
      columns: s.columns,
      rows: s.rows,
      area: s.area
    };
  }

  static function requireObject(value:Null<JsonValue>, label:String):JsonObject {
    final obj = value?.asObject();
    if (obj == null) throw "Invalid supplier section data: expected object for " + label;
    return obj;
  }

  static function requireArray(value:Null<JsonValue>, label:String):Array<JsonValue> {
    final items = value?.asList();
    if (items == null) throw "Invalid supplier section data: expected array for " + label;
    return items;
  }

  static function requireString(value:Null<JsonValue>, label:String):String {
    final text = value?.asText();
    if (text == null) throw "Invalid supplier section data: expected string for " + label;
    return text;
  }

  static function requireNumber(value:Null<JsonValue>, label:String):Float {
    final number = value?.asNumber();
    if (number == null) throw "Invalid supplier section data: expected number for " + label;
    return number;
  }

  static function requireInt(value:Null<JsonValue>, label:String):Int {
    final number = value?.asNumber();
    if (number == null) throw "Invalid supplier section data: expected int for " + label;
    return number.truncate().toInt();
  }
}
'''
    if options.check:
        if DATA.read_text() != data: raise ValueError('Generated section JSON differs')
        if OUTPUT.read_text() != generated: raise ValueError('Generated section data differs')
    else:
        DATA.write_text(data)
        OUTPUT.write_text(generated)


if __name__ == '__main__': main()
