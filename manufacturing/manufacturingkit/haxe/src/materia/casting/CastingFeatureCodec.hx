package materia.casting;

import materia.assembly.AssemblyCodec;
import materia.casting.CastingFeature;
import materia.casting.CastingFeature.CastingDimension;
import materia.casting.CastingFeature.CastingDimensions;
import materia.casting.CastingFeature.CastingFeatureKinds;
import materia.casting.CastingFeature.CastingOpening;
import materia.project.CanonicalJson;
import materia.project.Patterns;
import std.json.JsonValue;

/** Strict source schema; no old box-list encoding is accepted. */
class CastingFeatureCodec {
  public static inline var VERSION = 5;

  public static function records(features:Array<CastingFeature>):Array<JsonValue>
    return [for (feature in features) CanonicalJson.toJsonValue({
      id: feature.id,
      kind: feature.kind,
      geometry: {
        solid: CastingFeature.CastingGeometrySolids.record(feature.geometry.solid),
        pose: materia.assembly.AssemblyFrames.record(feature.geometry.pose)
      },
      openings: feature.openings,
      draft: feature.draft,
      cornerRadius: feature.cornerRadius,
      owner: feature.owner,
      adjustable: feature.adjustable
    })];

  public static function copy(features:Array<CastingFeature>):Array<CastingFeature>
    return snapshot(JsonValue.List(records(features)));

  public static function encode(features:Array<CastingFeature>):String return CanonicalJson.write({
    version: VERSION,
    features: records(copy(features))
  });

  public static function decode(text:String):Array<CastingFeature> {
    var raw = CastingRecordCodec.requireObject(CastingRecordCodec.parseJsonValue(text), "casting feature document");
    CastingRecordCodec.jsonFields(raw, ["version", "features"]);
    if (CastingRecordCodec.jsonNumber(raw, "version") != VERSION) throw "Unsupported casting feature schema";
    var features = CastingRecordCodec.jsonField(raw, "features");
    return snapshot(features == null ? JsonValue.Null : features);
  }

  public static function snapshot(raw:JsonValue):Array<CastingFeature> {
    var rows = raw.asList();
    if (rows == null || rows.length > 512) throw "Invalid casting feature list";
    var copy:Array<CastingFeature> = [];
    for (rowValue in rows) {
      var row = CastingRecordCodec.requireObject(rowValue, "casting feature");
      CastingRecordCodec.jsonFields(row,
        ["id", "kind", "geometry", "openings", "draft", "cornerRadius", "owner", "adjustable"]);
      var g = CastingRecordCodec.requireFieldObject(row, "geometry", "casting feature geometry"),
        d = CastingRecordCodec.requireFieldObject(row, "draft", "casting feature draft"),
        axis = CastingRecordCodec.requireFieldObject(d, "axis", "casting feature draft axis");
      CastingRecordCodec.jsonFields(g, ["solid", "pose"]);
      CastingRecordCodec.jsonFields(d, ["degrees", "axis"]);
      CastingRecordCodec.jsonFields(axis, ["x", "y", "z"]);
      var openings:Array<CastingOpening> = [];
      for (oValue in CastingRecordCodec.jsonArray(row, "openings")) {
        var o = CastingRecordCodec.requireObject(oValue, "casting feature opening");
        CastingRecordCodec.jsonFields(o, ["kind", "target"]);
        openings.push({
          kind: (cast CastingRecordCodec.jsonString(o, "kind"): CastingOpeningKind),
          target: CastingRecordCodec.jsonString(o, "target")
        });
      }
      var adjustable:Array<CastingDimension> = [];
      for (value in CastingRecordCodec.jsonArray(row, "adjustable")) {
        var text = value.asText();
        if (text == null) throw "Invalid adjustable dimension";
        adjustable.push((cast text:CastingDimension));
      }
      var solid = CastingRecordCodec.jsonField(g, "solid");
      copy.push({
        id: CastingRecordCodec.jsonString(row, "id"),
        kind: (cast CastingRecordCodec.jsonString(row, "kind"): CastingFeatureKind),
        geometry: {
          solid: CastingFeature.CastingGeometrySolids.snapshot(solid == null ? JsonValue.Null : solid),
          pose: CastingRecordCodec.jsonFrame(CastingRecordCodec.jsonField(g, "pose"))
        },
        openings: openings,
        draft: {
          degrees: CastingRecordCodec.jsonNumber(d, "degrees"),
          axis: {
            x: CastingRecordCodec.jsonNumber(axis, "x"),
            y: CastingRecordCodec.jsonNumber(axis, "y"),
            z: CastingRecordCodec.jsonNumber(axis, "z")
          }
        },
        cornerRadius: CastingRecordCodec.jsonNumber(row, "cornerRadius"),
        owner: CastingRecordCodec.jsonOptionalString(row, "owner"),
        adjustable: adjustable
      });
    }
    var ids = new Map<String, Bool>();
    for (f in copy) {
      identifier(f.id);
      if (ids.exists(f.id)) throw "Duplicate casting feature: " + f.id;
      ids.set(f.id, true);
      if (CastingFeatureKinds.values().indexOf(f.kind) < 0) throw "Unknown casting feature kind: " + f.id;
      var g = f.geometry;
      switch g.solid {
        case Cut(solid):
          if (f.kind == InsertRecess) throw "Insert recess requires source insert geometry: " + f.id;
          CastingSolid.CastingSolidCodec.validate(solid);
        case Prism(profile, height):
          if (f.kind == InsertRecess) throw "Insert recess requires source insert geometry: " + f.id;
          CastingProfileGeometry.validate(profile);
          if (!Math.isFinite(height) || height <= 0) throw "Invalid casting prism height: " + f.id;
        case Insert(body):
          if (f.kind != InsertRecess) throw "Design cut cannot use insert retention geometry: " + f.id;
          InsertSpec.InsertBodyCodec.validate(body);
      }
      var radiusLimit = switch g.solid {
        case Prism(_, _):
          Math.POSITIVE_INFINITY;
        default:
          switch CastingFeature.CastingGeometrySolids.mouth(g.solid) {
            case Box(width, depth, _):
              Math.min(width, depth) / 2;
            case Cylinder(diameter, _):
              diameter / 2;
          };
      };
      AssemblyCodec.validateFrame(g.pose);
      var a = f.draft.axis;
      if (!Math.isFinite(f.draft.degrees) || f.draft.degrees < 0 || f.draft.degrees >= 45
        || Math.abs(a.x * a.x + a.y * a.y + a.z * a.z - 1) > 1e-8) throw "Invalid casting feature draft: " + f.id;
      if (!Math.isFinite(f.cornerRadius)
        || f.cornerRadius < 0 || f.cornerRadius > radiusLimit) throw "Invalid casting feature corner radius: " + f.id;
      if (f.owner != null) identifier(f.owner);
      if (f.openings == null || f.adjustable == null) throw "Missing casting feature declarations: " + f.id;
      var openings = new Map<String, Bool>();
      for (o in f.openings) {
        if (o.kind != BodyFace && o.kind != Feature) throw "Unknown casting opening kind: " + f.id;
        identifier(o.target);
        var key = o.kind + ":" + o.target;
        if (openings.exists(key)) throw "Duplicate casting opening: " + f.id;
        openings.set(key, true);
      }
      var dimensions = new Map<String, Bool>();
      for (d in f.adjustable) {
        if (CastingDimensions.tokens().indexOf(d) < 0
          || dimensions.exists(d)) throw "Invalid adjustable dimension: " + f.id;
        dimensions.set(d, true);
      }
    }
    for (f in copy) for (o in f.openings) if (o.kind == Feature && (openingTargets(copy,
      o.target).length == 0 || o.target == f.id)) throw "Unknown feature opening: " + f.id;
    copy.sort((a, b) -> std.Comparison.compare(a.id, b.id));
    return copy;
  }

  /** Openings name an exact source feature ID. */
  public static function openingTargets(features:Array<CastingFeature>,
      id:String):Array<CastingFeature> return features.filter(feature -> feature.id == id);

  public static function fields(raw:Null<Any>, names:Array<String>):Void {
    var obj = CastingRecordCodec.asObject(raw);
    if (obj == null) throw "Invalid casting record";
    if (obj.length != names.length) throw "Unexpected casting record fields";
    for (name in names) if (!obj.has(name)) throw "Missing casting field: " + name;
  }

  public static function identifier(id:String):Void {
    if (id == null
      || !Patterns.compile("^[A-Za-z0-9][A-Za-z0-9_.-]*$").isMatch(id)
      || AssemblyCodec.containsNul(id)) throw "Invalid casting ID";
  }
}
