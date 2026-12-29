package materia.cad.ir;

import materia.component.Blueprint.BlueprintFeature;
import std.collections.ReadonlyArray;
import std.expression.Value;

/** The faces a face edit works on. */
enum FaceChoice {
  /** Faces by persistent name, or by index as a decimal number. */
  Picked(faces:Array<String>);
  /** Every face the feature with this tag made. */
  MadeBy(tag:String);
  /** What one of `SolidEdits.FACE_SELECTORS` finds, of `radius` where that is given. */
  Selected(selector:String, radius:Null<Float>);
}

/** The radius of a variable fillet at `u` of its length, from 0 to 1. */
typedef RadiusStop = {
  final u:Float;
  final radius:Float;
}

/** A change to an existing solid that a part document and its FeatureGraph lowering describe alike. */
enum SolidEdit {
  DeleteFaces(faces:FaceChoice);
  /** Outward for a positive distance. */
  OffsetFaces(faces:FaceChoice, distance:Float);
  /** Over the edges picked beside it. */
  VariableFillet(law:Array<RadiusStop>);
  /** The face to round, and the two beside it unless they are to be found. */
  FullRound(center:String, sides:Array<String>);
}

/** The fields of a face edit as a document gives them. */
typedef FaceChoiceInput = {
  final faces:Null<Array<String>>;
  final indices:Null<Array<Int>>;
  final madeBy:Null<String>;
  final selector:Null<String>;
  final radius:Null<Float>;
}

/** Validation of solid edits, and the FeatureGraph feature of each. */
class SolidEdits {
  /** Selectors by direction, then by shape. */
  public static final FACE_SELECTORS:ReadonlyArray<String> =
    ["top", "bottom", "front", "back", "left", "right", "hole", "boss", "fillet"];

  static final ROUND_SELECTORS:ReadonlyArray<String> = ["hole", "boss", "fillet"];

  public static function resolveFaces(input:FaceChoiceInput):Result<FaceChoice, String> {
    final picked = (input.faces ?? []).copy();
    for (index in input.indices ?? []) {
      if (index < 0) return Err("face_indices must not be negative");
      picked.push('$index');
    }
    final madeBy = input.madeBy;
    final selector = input.selector;
    final ways = (picked.length > 0 ? 1 : 0) + (madeBy != null ? 1 : 0) + (selector != null ? 1 : 0);
    if (ways != 1) return Err("choose faces by faces and face_indices, by feature, or by select");
    final radius = input.radius;
    if (radius != null && (selector == null || !ROUND_SELECTORS.contains(selector)))
      return Err('radius goes with select = "hole", "boss" or "fillet"');
    if (radius != null && !(Math.isFinite(radius) && radius > 0.0)) return Err("radius must be positive");
    if (madeBy != null) return Ok(MadeBy(madeBy));
    if (picked.exists(name -> !isFaceName(name))) return Err("a face name must not be empty");
    if (selector == null) return Ok(Picked(picked));
    if (!FACE_SELECTORS.contains(selector)) return Err('unknown face selector "$selector"');
    return Ok(Selected(selector, radius));
  }

  public static function resolveOffset(faces:FaceChoice, distance:Null<Float>):Result<SolidEdit, String> {
    if (distance == null || !Math.isFinite(distance) || Math.abs(distance) <= 1e-9)
      return Err("distance must be finite and nonzero");
    return Ok(OffsetFaces(faces, distance));
  }

  /** `stops` are those between the two ends. */
  public static function resolveRadiusLaw(start:Null<Float>, end:Null<Float>,
      stops:ReadonlyArray<RadiusStop>):Result<SolidEdit, String> {
    if (start == null || end == null) return Err("a variable fillet needs radius_start and radius_end");
    final law:Array<RadiusStop> = [{u: 0.0, radius: start}];
    for (stop in stops) law.push(stop);
    law.push({u: 1.0, radius: end});
    for (k in 0...law.length) {
      if (!Math.isFinite(law[k].radius) || !(law[k].radius > 0.0)) return Err("fillet radii must be positive");
      if (k > 0 && !(law[k].u - law[k - 1].u > 1e-6)) return Err("the stops of a fillet must rise between 0 and 1");
    }
    return Ok(VariableFillet(law));
  }

  public static function resolveFullRound(center:Null<String>,
      sides:Null<Array<String>>):Result<SolidEdit, String> {
    if (center == null || !isFaceName(center)) return Err("a full-round fillet needs center_face");
    final given = sides ?? [];
    if (given.length != 0 && given.length != 2) return Err("side_faces names the two faces beside center_face");
    if (given.exists(name -> !isFaceName(name))) return Err("a face name must not be empty");
    return Ok(FullRound(center, given));
  }

  // Names travel to the kernel in a tab- and newline-separated table, where a trailing `:` means a feature.
  static function isFaceName(name:String):Bool
    return name != "" && !name.contains("\t") && !name.contains("\n") && !name.endsWith(":");

  /** The feature that applies `edit` to `source`; `picks` are the edges of a variable fillet by index, none for all. */
  public static function blueprint(id:String, source:String, edit:SolidEdit,
      ?picks:Array<Int>):BlueprintFeature {
    final fields:Map<String, Value> = ["source" => Text(source)];
    if (picks != null) fields.set("picks", List([for (index in picks) Text('$index')]));
    final kind = switch edit {
      case DeleteFaces(faces):
        setFaces(fields, faces);
        "delete_face";
      case OffsetFaces(faces, distance):
        setFaces(fields, faces);
        fields.set("distance", Number(distance, "length"));
        "offset_face";
      case VariableFillet(law):
        fields.set("law",
          List([for (stop in law) List([Number(stop.u, ""), Number(stop.radius, "length")])]));
        "fillet";
      case FullRound(center, sides):
        fields.set("mode", Text("full_round"));
        fields.set("faces", List([for (name in [center].concat(sides)) Text(name)]));
        "fillet";
    };
    return BlueprintFeature(id, kind, fields);
  }

  static function setFaces(fields:Map<String, Value>, faces:FaceChoice):Void {
    switch faces {
      case Picked(names): fields.set("faces", List([for (name in names) Text(name)]));
      case MadeBy(tag): fields.set("made_by", Text(tag));
      case Selected(selector, radius):
        fields.set("select", Text(selector));
        if (radius != null) fields.set("radius", Number(radius, "length"));
    }
  }
}
