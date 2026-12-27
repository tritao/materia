package materia.casting;

enum abstract FoundationJointRoute(String) to String {
  var Grouted = "grouted";
  var Replicated = "replicated";
}

/** Assembly-scoped source interface or hole, never a display label. The field
 * using the reference determines whether it must resolve to a plane or a bore.
 */
typedef FoundationJointReference = materia.assembly.AssemblyFeatureReference;

@:wire typedef FoundationJointSeat = {
  @:id(1) var id:String;
  @:id(2) var lower:FoundationJointReference;
  @:id(3) var upper:FoundationJointReference;
}

@:wire typedef FoundationJointJack = {
  @:id(1) var id:String;
  @:id(2) var screw:String;
  @:id(3) var bearing:FoundationJointReference;
  @:id(4) var receiver:FoundationJointReference;
}

@:wire typedef FoundationJointAnchor = {
  @:id(1) var id:String;
  @:id(2) var screw:String;
  /** A real source tapped HoleInterface. */
  @:id(3) var target:FoundationJointReference;
  /** The real source clearance holes crossed by this screw. */
  @:id(4) var through:Array<FoundationJointReference>;
}

/** Finished assembly design, not a mold process option. Missing declarations
 * remain missing; gaps and tolerances are always resolved design numbers.
 * Physical cure evidence and joint strength belong to process qualification.
 */
@:wire typedef FoundationJoint = {
  @:id(1) var id:String;
  @:id(2) var lowerBody:String;
  @:id(3) var upperBody:String;
  @:id(4) var route:FoundationJointRoute;
  @:id(5) var gapMm:Float;
  @:id(6) var gapToleranceMm:Float;
  @:id(7) var seats:Array<FoundationJointSeat>;
  @:id(8) var jacks:Array<FoundationJointJack>;
  @:id(9) var anchors:Array<FoundationJointAnchor>;
  @:id(10) var cureBeforeTorque:Bool;
}

class FoundationJoints {
  public static function snapshot(raw:std.json.JsonValue):FoundationJoint {
    final obj = CastingRecordCodec.requireObject(raw, "foundation joint");
    CastingRecordCodec.jsonFields(obj,
      [
        "id",
        "lowerBody",
        "upperBody",
        "route",
        "gapMm",
        "gapToleranceMm",
        "seats",
        "jacks",
        "anchors",
        "cureBeforeTorque"
      ]);
    final route:FoundationJointRoute = switch CastingRecordCodec.jsonString(obj, "route") {
      case "grouted":
        FoundationJointRoute.Grouted;
      case "replicated":
        FoundationJointRoute.Replicated;
      default:
        throw "Unknown foundation joint route";
    };
    final result:FoundationJoint = {
      id: id(obj, "id"),
      lowerBody: path(obj, "lowerBody"),
      upperBody: path(obj, "upperBody"),
      route: route,
      gapMm: CastingRecordCodec.jsonNumber(obj, "gapMm"),
      gapToleranceMm: CastingRecordCodec.jsonNumber(obj, "gapToleranceMm"),
      seats: [],
      jacks: [],
      anchors: [],
      cureBeforeTorque: true
    };
    if (result.lowerBody == result.upperBody) throw "Foundation joint needs two distinct casting bodies";
    if (result.gapMm <= 0 || result.gapToleranceMm < 0 || result.gapToleranceMm
      >= result.gapMm) {
      throw "Foundation joint requires a positive gap throughout its declared tolerance";
    }
    if (CastingRecordCodec.jsonOptionalBool(obj, "cureBeforeTorque") != true)
      throw "Foundation joint requires cure before final torque";
    var ids:Map<String, Bool> = [];
    final pairs:Map<String, Bool> = [];
    for (rowValue in bounded(obj, "seats")) {
      final row = CastingRecordCodec.requireObject(rowValue, "foundation joint seat");
      CastingRecordCodec.jsonFields(row, ["id", "lower", "upper"]);
      final lowerRaw = CastingRecordCodec.jsonField(row, "lower");
      final upperRaw = CastingRecordCodec.jsonField(row, "upper");
      final seat:FoundationJointSeat = {
        id: id(row, "id"),
        lower: reference(lowerRaw ?? std.json.JsonValue.Null),
        upper: reference(upperRaw ?? std.json.JsonValue.Null)
      };
      unique(ids, seat.id, "seat");
      final lower = key(seat.lower);
      final upper = key(seat.upper);
      final pair = lower + "|" + upper;
      if (lower == upper || pairs.exists(pair)) throw "Duplicate or self-referenced foundation joint seat";
      pairs.set(pair, true);
      result.seats.push(seat);
    }
    ids = [];
    var screws:Map<String, Bool> = [];
    for (rowValue in bounded(obj, "jacks")) {
      final row = CastingRecordCodec.requireObject(rowValue, "foundation joint jack");
      CastingRecordCodec.jsonFields(row, ["id", "screw", "bearing", "receiver"]);
      final bearingRaw = CastingRecordCodec.jsonField(row, "bearing");
      final receiverRaw = CastingRecordCodec.jsonField(row, "receiver");
      final jack:FoundationJointJack = {
        id: id(row, "id"),
        screw: path(row, "screw"),
        bearing: reference(bearingRaw ?? std.json.JsonValue.Null),
        receiver: reference(receiverRaw ?? std.json.JsonValue.Null)
      };
      unique(ids, jack.id, "jack");
      unique(screws, jack.screw, "jack screw");
      result.jacks.push(jack);
    }
    ids = [];
    screws = [];
    for (rowValue in bounded(obj, "anchors")) {
      final row = CastingRecordCodec.requireObject(rowValue, "foundation joint anchor");
      CastingRecordCodec.jsonFields(row, ["id", "screw", "target", "through"]);
      final targetRaw = CastingRecordCodec.jsonField(row, "target");
      final anchor:FoundationJointAnchor = {
        id: id(row, "id"),
        screw: path(row, "screw"),
        target: reference(targetRaw ?? std.json.JsonValue.Null),
        through: []
      };
      unique(ids, anchor.id, "anchor");
      unique(screws, anchor.screw, "anchor screw");
      final holes:Map<String, Bool> = [key(anchor.target) => true];
      for (value in bounded(row, "through")) {
        final hole = reference(value);
        unique(holes, key(hole), "anchor hole");
        anchor.through.push(hole);
      }
      if (anchor.through.length == 0) throw "Foundation joint anchor requires source clearance holes";
      anchor.through.sort((a, b) -> std.Comparison.compare(key(a), key(b)));
      result.anchors.push(anchor);
    }
    if (result.seats.length == 0 || result.jacks.length == 0
      || result.anchors.length == 0) {
      throw "Foundation joint requires seats, jacking screws and anchors";
    }
    result.seats.sort((a, b) -> std.Comparison.compare(a.id, b.id));
    result.jacks.sort((a, b) -> std.Comparison.compare(a.id, b.id));
    result.anchors.sort((a, b) -> std.Comparison.compare(a.id, b.id));
    return result;
  }

  /** Definition IDs remain local. Every assembly-member reference is remapped. */
  public static function remap(authored:FoundationJoint, map:(String) -> String):FoundationJoint {
    final joint = snapshot(materia.project.CanonicalJson.toJsonValue(authored));
    final remapRef = (ref:FoundationJointReference) -> ({
      member: map(ref.member),
      feature: ref.feature
    }:FoundationJointReference);
    final remapped:FoundationJoint = {
      id: joint.id,
      lowerBody: map(joint.lowerBody),
      upperBody: map(joint.upperBody),
      route: joint.route,
      gapMm: joint.gapMm,
      gapToleranceMm: joint.gapToleranceMm,
      seats: [for (seat in joint.seats) {
        id: seat.id,
        lower: remapRef(seat.lower),
        upper: remapRef(seat.upper)
      }],
      jacks: [for (jack in joint.jacks) {
        id: jack.id,
        screw: map(jack.screw),
        bearing: remapRef(jack.bearing),
        receiver: remapRef(jack.receiver)
      }],
      anchors: [for (anchor in joint.anchors) {
        id: anchor.id,
        screw: map(anchor.screw),
        target: remapRef(anchor.target),
        through: [for (hole in anchor.through) remapRef(hole)]
      }],
      cureBeforeTorque: joint.cureBeforeTorque
    };
    return snapshot(materia.project.CanonicalJson.toJsonValue(remapped));
  }

  static function key(r:FoundationJointReference):String return r.member + "/" + r.feature;
  static function reference(raw:std.json.JsonValue):FoundationJointReference {
    final obj = CastingRecordCodec.requireObject(raw, "foundation joint reference");
    CastingRecordCodec.jsonFields(obj, ["member", "feature"]);
    return {member: path(obj, "member"), feature: id(obj, "feature")};
  }
  static function unique(ids:Map<String, Bool>, id:String, kind:String):Void {
    if (ids.exists(id)) throw "Duplicate foundation joint " + kind + ": " + id;
    ids.set(id, true);
  }
  static function id(obj:std.json.JsonObject, name:String):String {
    final value = CastingRecordCodec.jsonString(obj, name);
    CastingFeatureCodec.identifier(value);
    return value;
  }
  static function path(obj:std.json.JsonObject, name:String):String {
    final value = CastingRecordCodec.jsonString(obj, name);
    CastingRecordCodec.referencePath(value);
    return value;
  }
  static function bounded(obj:std.json.JsonObject, name:String):Array<std.json.JsonValue> {
    final rows = CastingRecordCodec.jsonArray(obj, name);
    if (rows.length > 256) throw "Too many foundation joint records: " + name;
    return rows;
  }
}
