package materia.casting;

import materia.assembly.AssemblyRecord.AssemblyFrame;

enum abstract HoleExtent(String) to String {
  var Through = "through";
  var Blind = "blind";
}

class HoleExtents {
  public static function read(token:String):HoleExtent return switch token {
    case "through": Through;
    case "blind": Blind;
    default: throw "Invalid insert hole extent: " + token;
  };
}

/** Drilling frame +Z points into the insert from its entry face. */
enum abstract InsertThreadHand(String) to String {
  var Right = "right";
  var Left = "left";
}

enum abstract InsertThreadProfile(String) to String {
  var Metric = "metric";
  var Trapezoidal = "trapezoidal";
  var Acme = "acme";
  var Ball = "ball";
}

typedef InsertThread = {
  var designation:String;
  var majorDiameter:Float;
  var pitch:Float;
  var starts:Int;
  var hand:InsertThreadHand;
  var internal:Bool;
  var toleranceClass:String;
  var profile:InsertThreadProfile;
}
typedef InsertCounterbore = {
  var diameter:Float;
  var depth:Float;
}
/** Enlarged blind bore beyond a short entry thread, continuing to hole depth. */
typedef InsertBoreRelief = {
  var diameter:Float;
  var start:Float;
}
typedef InsertHoleLimits = {
  var policyId:String;
  var threaded:Null<{minEngagement:Float, minTipGap:Float}>;
  var minBack:Float;
  var minWall:Float;
  var minClearance:Float;
  var overrides:Array<{name:String, value:Float}>;
}

/** Source entry frame and depths refer to finished steel. Raw manufacturing
 * states derive extensions through finishing stock without moving service holes.
 */
typedef InsertHole = {
  var id:String;
  var frame:AssemblyFrame;
  var diameter:Float;
  var depth:Float;
  var extent:HoleExtent;
  var thread:Null<InsertThread>;
  var tapDrill:Null<Float>;
  /** Full-thread endpoint measured from the entry face, excluding blind-tap
   * runout. A counterbore removes the beginning of that threaded interval. */
  var threadDepth:Null<Float>;
  /** ISO 273 medium bolt-clearance diameter, resolved by the source design. */
  var clearanceDiameter:Float;
  var counterbore:Null<InsertCounterbore>;
  var relief:Null<InsertBoreRelief>;
  var limits:InsertHoleLimits;
}

class InsertHoleCodec {
  /** Usable full-thread depth from the hole's entry face; only a threaded hole has one. */
  public static function threadDepth(hole:InsertHole):Float
    return hole.threadDepth ?? throw "Threaded hole requires its usable thread depth: " + hole.id;

  /** Thread-only design rules are absent on plain bores, never unknown on taps. */
  public static function threadLimits(hole:InsertHole):{minEngagement:Float, minTipGap:Float} {
    final threaded = hole.limits.threaded;
    if (hole.thread == null
      || threaded == null) {
      throw "Threaded hole requires resolved engagement and tip gap: " + hole.id;
    }
    return threaded;
  }

  public static function snapshot(raw:std.json.JsonValue):Array<InsertHole> {
    final rows = raw.asList();
    if (rows == null) throw "Invalid insert hole list";
    if (rows.length > 256) throw "Too many insert holes";
    final result:Array<InsertHole> = [];
    final ids = Map<String, Bool>();
    for (rowValue in rows) {
      final row = CastingRecordCodec.requireObject(rowValue, "insert hole");
      CastingRecordCodec.jsonFields(row,
        [
          "id",
          "frame",
          "diameter",
          "depth",
          "extent",
          "thread",
          "tapDrill",
          "clearanceDiameter",
          "threadDepth",
          "counterbore",
          "relief",
          "limits"
        ]);
      final t = CastingRecordCodec.jsonField(row, "thread");
      final cb = CastingRecordCodec.jsonField(row, "counterbore");
      final thread:Null<InsertThread> = t == null ? null : InsertThreadCodec.snapshot(t);
      var counterbore:Null<InsertCounterbore> = null;
      if (cb != null) {
        final cbObj = CastingRecordCodec.requireObject(cb, "insert counterbore");
        CastingRecordCodec.jsonFields(cbObj, ["diameter", "depth"]);
        counterbore = {
          diameter: CastingRecordCodec.jsonNumber(cbObj, "diameter"),
          depth: CastingRecordCodec.jsonNumber(cbObj, "depth")
        };
      }
      result.push({
        id: CastingRecordCodec.jsonString(row, "id"),
        frame: CastingRecordCodec.jsonFrame(CastingRecordCodec.jsonField(row, "frame")),
        diameter: CastingRecordCodec.jsonNumber(row, "diameter"),
        depth: CastingRecordCodec.jsonNumber(row, "depth"),
        extent: HoleExtents.read(CastingRecordCodec.jsonString(row, "extent")),
        thread: thread,
        tapDrill: CastingRecordCodec.jsonOptionalNumber(row, "tapDrill"),
        clearanceDiameter: CastingRecordCodec.jsonNumber(row, "clearanceDiameter"),
        threadDepth: CastingRecordCodec.jsonOptionalNumber(row, "threadDepth"),
        counterbore: counterbore,
        relief: relief(CastingRecordCodec.jsonField(row, "relief")),
        limits: limits(CastingRecordCodec.jsonField(row, "limits"), thread != null)
      });
    }
    for (h in result) {
      CastingFeatureCodec.identifier(h.id);
      if (ids.exists(h.id)) throw "Duplicate insert hole";
      ids.set(h.id, true);
      materia.assembly.AssemblyCodec.validateFrame(h.frame);
      if (!Math.isFinite(h.diameter + h.depth)
        || h.diameter <= 0 || h.depth <= 0) {
        throw "Invalid insert hole dimensions";
      }
      if (h.extent != Through && h.extent != Blind) throw "Invalid insert hole extent";
      if (!Math.isFinite(h.clearanceDiameter) || h.clearanceDiameter < (h.thread?.majorDiameter ?? h.diameter))
        throw "Invalid insert bolt clearance diameter: " + h.id;
      final thread = h.thread;
      if (thread != null) {
        if (thread.designation == "" || thread.toleranceClass == ""
          || thread.majorDiameter <= 0 || thread.pitch <= 0 || thread.starts < 1) {
          throw "Invalid insert thread";
        }
        if (h.threadDepth == null
          || h.threadDepth <= 0 || h.threadDepth > h.depth) {
          throw "Invalid usable insert thread depth: " + h.id;
        }
        final counterbore = h.counterbore;
        final threadStart = counterbore?.depth ?? 0.0;
        if (threadLimits(h).minEngagement
          > threadDepth(h) - threadStart + 1e-8) {
          throw "Insert thread cannot meet engagement rule: " + h.id;
        }
        if (!thread.internal || h.tapDrill == null || h.tapDrill <= 0 || h.tapDrill >= thread.majorDiameter
          || Math.abs(h.tapDrill - h.diameter) > 1e-8) {
          throw "Invalid insert tapping geometry";
        }
      } else if (h.tapDrill != null || h.threadDepth != null) throw "Tap drill requires a thread specification";
      final r = h.relief;
      if (r != null) {
        if (thread == null || h.extent != Blind || h.counterbore != null
          || r.start <= 0 || r.start >= h.depth || Math.abs(r.start - threadDepth(h)) > 1e-8
          || r.diameter <= thread.majorDiameter) {
          throw "Invalid insert thread relief: " + h.id;
        }
      }
      final cb = h.counterbore;
      if (cb != null) {
        if (!Math.isFinite(cb.diameter + cb.depth)
          || cb.diameter <= h.diameter || cb.depth <= 0 || cb.depth >= h.depth) {
          throw "Invalid insert counterbore";
        }
      }
    }
    result.sort((a, b) -> std.Comparison.compare(a.id, b.id));
    return result;
  }

  static function relief(raw:Null<std.json.JsonValue>):Null<InsertBoreRelief> {
    if (raw == null) return null;
    final obj = CastingRecordCodec.requireObject(raw, "insert thread relief");
    CastingRecordCodec.jsonFields(obj, ["diameter", "start"]);
    return {
      diameter: CastingRecordCodec.jsonNumber(obj, "diameter"),
      start: CastingRecordCodec.jsonNumber(obj, "start")
    };
  }

  static function limits(raw:Null<std.json.JsonValue>, threaded:Bool):InsertHoleLimits {
    if (raw == null) throw "Invalid insert hole limits";
    final obj = CastingRecordCodec.requireObject(raw, "insert hole limits");
    final names = ["policyId", "threaded", "minBack", "minWall", "minClearance", "overrides"];
    CastingRecordCodec.jsonFields(obj, names);
    var threadedLimits:Null<{minEngagement:Float, minTipGap:Float}> = null;
    if (threaded) {
      final rules = CastingRecordCodec.requireFieldObject(obj, "threaded", "threaded insert limits");
      CastingRecordCodec.jsonFields(rules, ["minEngagement", "minTipGap"]);
      final engagement = CastingRecordCodec.jsonNumber(rules, "minEngagement");
      final tip = CastingRecordCodec.jsonNumber(rules, "minTipGap");
      if (engagement <= 0 || tip <= 0) throw "Invalid threaded insert limits";
      threadedLimits = {minEngagement: engagement, minTipGap: tip};
    } else if (CastingRecordCodec.jsonField(obj, "threaded") != null)
      throw "Plain insert bore cannot carry thread limits";
    final result:InsertHoleLimits = {
      policyId: CastingRecordCodec.jsonString(obj, "policyId"),
      threaded: threadedLimits,
      minBack: CastingRecordCodec.jsonNumber(obj, "minBack"),
      minWall: CastingRecordCodec.jsonNumber(obj, "minWall"),
      minClearance: CastingRecordCodec.jsonNumber(obj, "minClearance"),
      overrides: []
    };
    CastingFeatureCodec.identifier(result.policyId);
    for (pair in [
      {name: "minBack", value: result.minBack},
      {name: "minWall", value: result.minWall},
      {name: "minClearance", value: result.minClearance}
    ]) {
      if (!Math.isFinite(pair.value) || pair.value <= 0) throw "Invalid insert hole limit: " + pair.name;
    }
    final overridesRaw = CastingRecordCodec.jsonField(obj, "overrides");
    final rows = overridesRaw?.asList();
    if (rows == null) throw "Invalid insert hole limit overrides";
    final seen = Map<String, Bool>();
    for (rowValue in rows) {
      final row = CastingRecordCodec.requireObject(rowValue, "insert hole limit override");
      CastingRecordCodec.jsonFields(row, ["name", "value"]);
      final name = CastingRecordCodec.jsonString(row, "name");
      final value = CastingRecordCodec.jsonNumber(row, "value");
      final expected:Null<Float> = switch name {
        case "minEngagement": result.threaded?.minEngagement;
        case "minTipGap": result.threaded?.minTipGap;
        case "minBack": result.minBack;
        case "minWall": result.minWall;
        case "minClearance": result.minClearance;
        default: null;
      };
      if (!(threaded ? ["minEngagement", "minTipGap", "minBack", "minWall", "minClearance"] : [
        "minBack",
        "minWall",
        "minClearance"
      ]).contains(name) || seen.exists(name)
        || expected == null || value != expected) {
        throw "Inconsistent insert hole limit override: " + name;
      }
      seen.set(name, true);
      result.overrides.push({name: name, value: value});
    }
    result.overrides.sort((a, b) -> std.Comparison.compare(a.name, b.name));
    return result;
  }
}
