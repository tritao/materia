#!/usr/bin/env python3
"""Pinned HG reference family: exact rail sections and detailed carriage CAD.

Prepare local CAD with --prepare. --emit updates the generated, offline Haxe data.
Supplier bindings require exact table evidence and actual SKU variants.
"""
import argparse
import hashlib
import json
from pathlib import Path
import urllib.request

ROOT = Path(__file__).resolve().parents[2]
MANIFEST = Path(__file__).with_name('hg-reference.json')
TARGET = ROOT / 'manufacturing/machine/drive/src/HgReferenceData.hx'
DATA = ROOT / 'manufacturing/machine/drive/src/hg-reference-data.json'


def models():
    return json.loads(MANIFEST.read_text())['models']


def build(catalog):
    recipes = []
    for model in models():
        parent = next(p for p in catalog['products'] if p['supplier_product_id'] == model['parent_id'])
        rows = [r for t in parent['specification_tables'] for r in t if len(r) == len(model['table_row']) and r[0] == model['table_row'][0]]
        if rows != [model['table_row']]:
            raise ValueError('HG table changed; review ' + model['model'])
        # Table-only sizes are supported by the generic reference, never invented supplier offers.
        matching = [v for v in catalog['variants'] if v['parent_id'] == model['parent_id'] and
                    (v['sku'] == model['table_row'][-1] if model['parent_id'] == 39276 else any(
                        a['value'].replace('_', '').upper() == model['model'] for a in v['option_attributes']))]
        if len(matching) > 1:
            raise ValueError('Ambiguous HG variant: ' + model['model'])
        for variant in matching:
            rail = model['parent_id'] == 39276
            recipes.append(dict(supplier_id='vallder', sku=variant['sku'], supplier_product_id=variant['supplier_product_id'],
                parent_id=model['parent_id'], type_id='machinekit.motion.linear-rail' if rail else 'machinekit.motion.linear-rail-block',
                values={'profile':model['model'].replace('R','H',1)[:-1]+'CA','geometry':'measured'} if rail else {'profile':model['model'],'geometry':'supplier'}, required_inputs=['length'] if rail else [],
                geometry_source='generator' if rail else 'reference_cad', compatibility='supplier_assumed',
                source_url=parent['url'], reference_sha256=model['sha256'],
                limits=['Load/preload and material are not qualified', 'Default rail cutting uses the table end margin; cut length requires supplier sourcing'] if rail else
                       ['Pinned HIWIN reference exterior; supplier equivalence remains an assembly check',
                        'HGW thread depth is not specified by the Vallder table'] if model['model'].startswith('HGW') else
                       ['Pinned HIWIN reference exterior; supplier equivalence remains an assembly check']))
    return {'schema_version':1, 'recipes':recipes}


def carriage_spec(m, all_models):
    n = m['model']
    r = m['table_row']; i = 1 if n.startswith('HGW') else 0
    rail = 'HGR' + n[3:5] + 'R'; t = next(x['table_row'] for x in all_models if x['model'] == rail)
    thread = r[12].split('x')
    # HGW rows carry an extra T1 column after T, shifting every later column by one.
    vals = dict(designation=n, rail=rail, family='HIWIN', railWidth=float(t[4]), railHeight=float(t[5]),
                blockWidth=float(r[4]), blockHeight=float(r[1]), blockLength=float(r[9]),
                blockHoleSpacingAlong=float(r[7]), blockHoleSpacingAcross=float(r[5]), blockMountThread=thread[0])
    if len(thread) == 2: vals['blockMountThreadDepth'] = float(thread[1])
    screw_size, screw_length = t[11].split('x')
    screw_length_num = int(screw_length) if float(screw_length).is_integer() else float(screw_length)
    vals.update(railHolePitch=float(t[9]), railEndMargin=float(t[10]),
                railMountScrew=dict(size=screw_size, length=screw_length_num),
                railBore=dict(through=float(t[8]), counterbore=float(t[6]), depth=float(t[7])),
                blockMassKg=float(r[29+i]), railMassKgPerMetre=float(t[12]),
                ratings=[dict(source='Vallder', reference=m['source_url'], dynamicLoad=round(float(r[24+i])*1000, 6),
                    staticLoad=round(float(r[25+i])*1000, 6), lifeBasisKm=50.0, rollMoment=round(float(r[26+i])*1000, 6),
                    pitchMoment=round(float(r[27+i])*1000, 6), yawMoment=round(float(r[28+i])*1000, 6), original=False)])
    return vals


def generated_data():
    all_models = models()
    entries = {}
    for m in all_models:
        entry = {'hash': m['sha256'], 'low': m['min'], 'high': m['max']}
        if 'section' in m: entry['section'] = m['section']
        if not m['model'].startswith('HGR'): entry['carriage'] = carriage_spec(m, all_models)
        entries[m['model']] = entry
    payload = {
        'models': [m['model'] for m in all_models],
        'rails': [m['model'] for m in all_models if m['model'].startswith('HGR')],
        'blocks': [m['model'] for m in all_models if not m['model'].startswith('HGR')],
        'entries': entries,
    }
    return json.dumps(payload, separators=(',', ':')) + '\n'


def generated():
    return '''package materia.machine.motion;

// Generated by tools/suppliers/hg.py --emit from pinned table/CAD evidence.
import materia.machine.motion.LinearRailProfile.LinearRailBore;
import materia.machine.motion.LinearRailProfile.LinearRailMountScrew;
import materia.machine.motion.LinearRailProfile.LinearRailProfileSpec;
import materia.machine.motion.LinearRailProfile.LinearRailRating;
import materia.project.JsonText;
import std.collections.ReadonlyArray;
import std.collections.ReadonlyMap;
import std.json.Json;
import std.json.JsonObject;
import std.json.JsonValue;
import std.thread.Once;

private typedef HgReferenceEntry = {
  final hash:String;
  final low:ReadonlyArray<Float>;
  final high:ReadonlyArray<Float>;
  final section:Null<ReadonlyArray<ReadonlyArray<Float>>>;
  final carriage:Null<LinearRailProfileSpec>;
}

private typedef HgReferenceTables = {
  final models:ReadonlyArray<String>;
  final rails:ReadonlyArray<String>;
  final blocks:ReadonlyArray<String>;
  final entries:ReadonlyMap<String, HgReferenceEntry>;
}

class HgReferenceData {
  static final CACHE = Once<HgReferenceTables>();

  static function tables():HgReferenceTables return CACHE.get(() -> {
    final root = requireObject(JsonText.parse(Embed.text("hg-reference-data.json"), "hg-reference-data.json"),
      "hg-reference-data.json");
    final entriesObj = requireObject(root.field("entries"), "entries");
    final entries = Map<String, HgReferenceEntry>();
    for (field in entriesObj) {
      final item = requireObject(field.value, field.name);
      final sectionField = item.field("section");
      final section:Null<ReadonlyArray<ReadonlyArray<Float>>> = sectionField == null
        ? null
        : [for (row in requireArray(sectionField, "section")) floatArray(row, "section row")];
      final carriageField = item.field("carriage");
      final carriage:Null<LinearRailProfileSpec> = carriageField == null
        ? null
        : decodeCarriage(requireObject(carriageField, "carriage"));
      entries.set(field.name, {
        hash: requireString(item.field("hash"), "hash"),
        low: floatArray(item.field("low"), "low"),
        high: floatArray(item.field("high"), "high"),
        section: section,
        carriage: carriage
      });
    }
    return {
      models: stringArray(root.field("models"), "models"),
      rails: stringArray(root.field("rails"), "rails"),
      blocks: stringArray(root.field("blocks"), "blocks"),
      entries: entries
    };
  });

  static function entry(model:String):HgReferenceEntry {
    final found = tables().entries.get(model);
    if (found == null) throw "Unknown HG reference: " + model;
    return found;
  }

  public static function models():Array<String> return tables().models.copy();
  public static function rails():Array<String> return tables().rails.copy();
  public static function blocks():Array<String> return tables().blocks.copy();
  public static function hash(model:String):String return entry(model).hash;
  public static function low(model:String):Array<Float> return entry(model).low.copy();
  public static function high(model:String):Array<Float> return entry(model).high.copy();

  public static function section(model:String):Array<Array<Float>> {
    final rows = entry(model).section;
    if (rows == null) throw "Unknown HG reference: " + model;
    return [for (row in rows) row.copy()];
  }

  public static function carriage(model:String):LinearRailProfileSpec {
    final spec = entry(model).carriage;
    if (spec == null) throw "Unknown HG reference: " + model;
    return copyCarriage(spec);
  }

  static function copyCarriage(s:LinearRailProfileSpec):LinearRailProfileSpec {
    final ratings:Array<LinearRailRating> = [for (r in s.ratings) {
      source: r.source,
      reference: r.reference,
      dynamicLoad: r.dynamicLoad,
      staticLoad: r.staticLoad,
      lifeBasisKm: r.lifeBasisKm,
      rollMoment: r.rollMoment,
      pitchMoment: r.pitchMoment,
      yawMoment: r.yawMoment,
      original: r.original
    }];
    final screw:LinearRailMountScrew = {size: s.railMountScrew.size, length: s.railMountScrew.length};
    final bore:LinearRailBore = {through: s.railBore.through, counterbore: s.railBore.counterbore, depth: s.railBore.depth};
    return s.blockMountThreadDepth == null ? {
      designation: s.designation,
      rail: s.rail,
      family: s.family,
      railWidth: s.railWidth,
      railHeight: s.railHeight,
      blockWidth: s.blockWidth,
      blockHeight: s.blockHeight,
      blockLength: s.blockLength,
      blockHoleSpacingAlong: s.blockHoleSpacingAlong,
      blockHoleSpacingAcross: s.blockHoleSpacingAcross,
      blockMountThread: s.blockMountThread,
      railHolePitch: s.railHolePitch,
      railEndMargin: s.railEndMargin,
      railMountScrew: screw,
      railBore: bore,
      blockMassKg: s.blockMassKg,
      railMassKgPerMetre: s.railMassKgPerMetre,
      ratings: ratings
    } : {
      designation: s.designation,
      rail: s.rail,
      family: s.family,
      railWidth: s.railWidth,
      railHeight: s.railHeight,
      blockWidth: s.blockWidth,
      blockHeight: s.blockHeight,
      blockLength: s.blockLength,
      blockHoleSpacingAlong: s.blockHoleSpacingAlong,
      blockHoleSpacingAcross: s.blockHoleSpacingAcross,
      blockMountThread: s.blockMountThread,
      blockMountThreadDepth: s.blockMountThreadDepth,
      railHolePitch: s.railHolePitch,
      railEndMargin: s.railEndMargin,
      railMountScrew: screw,
      railBore: bore,
      blockMassKg: s.blockMassKg,
      railMassKgPerMetre: s.railMassKgPerMetre,
      ratings: ratings
    };
  }

  static function decodeCarriage(obj:JsonObject):LinearRailProfileSpec {
    final screwObj = requireObject(obj.field("railMountScrew"), "railMountScrew");
    final boreObj = requireObject(obj.field("railBore"), "railBore");
    final ratings:Array<LinearRailRating> = [for (raw in requireArray(obj.field("ratings"), "ratings")) {
      final r = requireObject(raw, "rating");
      {
        source:requireString(r.field("source"), "source"),
          reference:requireString(r.field("reference"), "reference"),
          dynamicLoad:requireNumber(r.field("dynamicLoad"), "dynamicLoad"),
          staticLoad:requireNumber(r.field("staticLoad"), "staticLoad"),
          lifeBasisKm:requireNumber(r.field("lifeBasisKm"), "lifeBasisKm"),
          rollMoment:requireNumber(r.field("rollMoment"), "rollMoment"),
          pitchMoment:requireNumber(r.field("pitchMoment"), "pitchMoment"),
          yawMoment:requireNumber(r.field("yawMoment"), "yawMoment"),
          original:requireBool(r.field("original"), "original")
      };
    }];
    final screw:LinearRailMountScrew = {
      size: requireString(screwObj.field("size"), "size"),
      length: requireNumber(screwObj.field("length"), "length")
    };
    final bore:LinearRailBore = {
      through: requireNumber(boreObj.field("through"), "through"),
      counterbore: requireNumber(boreObj.field("counterbore"), "counterbore"),
      depth: requireNumber(boreObj.field("depth"), "depth")
    };
    final depth = obj.field("blockMountThreadDepth");
    return depth == null ? {
      designation: requireString(obj.field("designation"), "designation"),
      rail: requireString(obj.field("rail"), "rail"),
      family: requireString(obj.field("family"), "family"),
      railWidth: requireNumber(obj.field("railWidth"), "railWidth"),
      railHeight: requireNumber(obj.field("railHeight"), "railHeight"),
      blockWidth: requireNumber(obj.field("blockWidth"), "blockWidth"),
      blockHeight: requireNumber(obj.field("blockHeight"), "blockHeight"),
      blockLength: requireNumber(obj.field("blockLength"), "blockLength"),
      blockHoleSpacingAlong: requireNumber(obj.field("blockHoleSpacingAlong"), "blockHoleSpacingAlong"),
      blockHoleSpacingAcross: requireNumber(obj.field("blockHoleSpacingAcross"), "blockHoleSpacingAcross"),
      blockMountThread: requireString(obj.field("blockMountThread"), "blockMountThread"),
      railHolePitch: requireNumber(obj.field("railHolePitch"), "railHolePitch"),
      railEndMargin: requireNumber(obj.field("railEndMargin"), "railEndMargin"),
      railMountScrew: screw,
      railBore: bore,
      blockMassKg: requireNumber(obj.field("blockMassKg"), "blockMassKg"),
      railMassKgPerMetre: requireNumber(obj.field("railMassKgPerMetre"), "railMassKgPerMetre"),
      ratings: ratings
    } : {
      designation: requireString(obj.field("designation"), "designation"),
      rail: requireString(obj.field("rail"), "rail"),
      family: requireString(obj.field("family"), "family"),
      railWidth: requireNumber(obj.field("railWidth"), "railWidth"),
      railHeight: requireNumber(obj.field("railHeight"), "railHeight"),
      blockWidth: requireNumber(obj.field("blockWidth"), "blockWidth"),
      blockHeight: requireNumber(obj.field("blockHeight"), "blockHeight"),
      blockLength: requireNumber(obj.field("blockLength"), "blockLength"),
      blockHoleSpacingAlong: requireNumber(obj.field("blockHoleSpacingAlong"), "blockHoleSpacingAlong"),
      blockHoleSpacingAcross: requireNumber(obj.field("blockHoleSpacingAcross"), "blockHoleSpacingAcross"),
      blockMountThread: requireString(obj.field("blockMountThread"), "blockMountThread"),
      blockMountThreadDepth: requireNumber(depth, "blockMountThreadDepth"),
      railHolePitch: requireNumber(obj.field("railHolePitch"), "railHolePitch"),
      railEndMargin: requireNumber(obj.field("railEndMargin"), "railEndMargin"),
      railMountScrew: screw,
      railBore: bore,
      blockMassKg: requireNumber(obj.field("blockMassKg"), "blockMassKg"),
      railMassKgPerMetre: requireNumber(obj.field("railMassKgPerMetre"), "railMassKgPerMetre"),
      ratings: ratings
    };
  }

  static function requireObject(value:Null<JsonValue>, label:String):JsonObject {
    final obj = value?.asObject();
    if (obj == null) throw "Invalid HG reference data: expected object for " + label;
    return obj;
  }

  static function requireArray(value:Null<JsonValue>, label:String):Array<JsonValue> {
    final items = value?.asList();
    if (items == null) throw "Invalid HG reference data: expected array for " + label;
    return items;
  }

  static function requireString(value:Null<JsonValue>, label:String):String {
    final text = value?.asText();
    if (text == null) throw "Invalid HG reference data: expected string for " + label;
    return text;
  }

  static function requireNumber(value:Null<JsonValue>, label:String):Float {
    final number = value?.asNumber();
    if (number == null) throw "Invalid HG reference data: expected number for " + label;
    return number;
  }

  static function requireBool(value:Null<JsonValue>, label:String):Bool {
    final flag = value?.asBool();
    if (flag == null) throw "Invalid HG reference data: expected bool for " + label;
    return flag;
  }

  static function stringArray(value:Null<JsonValue>, label:String):Array<String>
    return [for (item in requireArray(value, label)) requireString(item, label)];

  static function floatArray(value:Null<JsonValue>, label:String):Array<Float>
    return [for (item in requireArray(value, label)) requireNumber(item, label)];
}
'''


def prepare(output):
    """Fill the library: each reviewed model under cad/assets/<sha256>.step, as recorded documents name it."""
    assets=output/'cad'/'assets'
    assets.mkdir(parents=True,exist_ok=True)
    for m in models():
        path=assets/(m['sha256']+'.step')
        data=path.read_bytes() if path.exists() else urllib.request.urlopen(m['cad_url'],timeout=60).read()
        if hashlib.sha256(data).hexdigest()!=m['sha256'] or not data.startswith(b'ISO-10303-21;'):
            raise ValueError('Unreviewed HG reference: '+m['model'])
        if not path.exists():path.write_bytes(data)


if __name__=='__main__':
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--emit',action='store_true');parser.add_argument('--check',action='store_true')
    parser.add_argument('--prepare',type=Path)
    args=parser.parse_args()
    if args.prepare:prepare(args.prepare)
    if args.emit:
        DATA.write_text(generated_data())
        TARGET.write_text(generated())
    if args.check and (DATA.read_text()!=generated_data() or TARGET.read_text()!=generated()):
        raise SystemExit('HG generated data is stale')
