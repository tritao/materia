package materia.cad.sketch;

import std.collections.ReadonlyArray;

/** Optional orientation and construction flags for `SketchEntity.ellipseArc`. */
typedef SketchEntityFlags = {
  ?clockwise:Bool,
  ?construction:Bool
}

private typedef SketchEntityData = {
  id:String,
  kind:String,
  first:String,
  ?second:String,
  ?third:String,
  ?radius:Float,
  ?clockwise:Bool,
  ?construction:Bool,
  ?fourth:String,
  ?controls:Array<String>,
  ?degree:Int
}

/**
  Stable authored entity. Lines reference their two end points; circles a centre point and a radius;
  arcs a centre, a start and an end point (every curve end is a point, ). An arc runs from its
  start point to its end point, counterclockwise unless `clockwise`, on the circle through the start
  point about the centre; the solver keeps the end point on that circle.
 */
class SketchEntity {
  public final id:String;
  public final kind:String;
  public final first:String;
  public final second:Null<String>;
  /** Arcs: the end point. */
  public final third:Null<String>;
  /** Elliptic arcs: the end point (`third` is the start). */
  public final fourth:Null<String>;
  /** Splines: the control points in order (`first` is the first and `second` the last); empty for other entities. */
  public final controls:Array<String>;
  /** Splines: the degree of the B-spline (cubic by default). */
  public final degree:Int;
  /** Circles: the authored radius. An arc's radius is its start point's distance from the centre. */
  public final radius:Float;
  public final clockwise:Bool;
  public final construction:Bool;

  private function new(data:SketchEntityData) {
    this.id = data.id;
    this.kind = data.kind;
    this.first = data.first;
    this.second = data.second;
    this.third = data.third;
    this.fourth = data.fourth;
    this.controls = data.controls ?? [];
    this.degree = data.degree ?? 0;
    this.radius = data.radius ?? 0.0;
    this.clockwise = data.clockwise ?? false;
    this.construction = data.construction ?? false;
  }

  public static function line(id:String, start:String, end:String, construction:Bool = false):SketchEntity
    return SketchEntity({id: id, kind: "line", first: start, second: end, construction: construction});

  public static function circle(id:String, center:String, radius:Float, construction:Bool = false):SketchEntity
    return SketchEntity({id: id, kind: "circle", first: center, radius: radius, construction: construction});

  public static function arc(id:String, center:String, start:String, end:String, clockwise:Bool = false,
      construction:Bool = false):SketchEntity
    return SketchEntity({
      id: id,
      kind: "arc",
      first: center,
      second: start,
      third: end,
      clockwise: clockwise,
      construction: construction
    });

  /**
    An ellipse: centre, the end of its major semi-axis (a point, so the axis can be placed and constrained like any other), and the minor
    semi-axis `minorRadius`, a variable like a circle's radius. The minor axis is the major one turned a quarter turn counterclockwise.
    (It may be longer than the "major" one: the two are then just the semi-axes along and across the first.)
   */
  public static function ellipse(id:String, center:String, majorEnd:String, minorRadius:Float,
      construction:Bool = false):SketchEntity
    return SketchEntity({
      id: id,
      kind: "ellipse",
      first: center,
      second: majorEnd,
      radius: minorRadius,
      construction: construction
    });

  /** An elliptic arc of that ellipse from `start` to `end` (points held on the ellipse by internal rows), counterclockwise unless `flags.clockwise`. */
  public static function ellipseArc(id:String, center:String, majorEnd:String, minorRadius:Float, start:String,
      end:String, ?flags:SketchEntityFlags):SketchEntity
    return SketchEntity({
      id: id,
      kind: "ellipseArc",
      first: center,
      second: majorEnd,
      third: start,
      radius: minorRadius,
      clockwise: flags?.clockwise ?? false,
      construction: flags?.construction ?? false,
      fourth: end
    });

  /** The same entity under another id. */
  public function withId(next:String):SketchEntity
    return SketchEntity({
      id: next,
      kind: kind,
      first: first,
      second: second,
      third: third,
      radius: radius,
      clockwise: clockwise,
      construction: construction,
      fourth: fourth,
      controls: controls,
      degree: degree
    });

  /** The same circle, ellipse or elliptic arc with another (minor) radius; other entities are returned as they are. */
  public function withRadius(value:Float):SketchEntity
    return kind == "circle" || kind == "ellipse" || kind == "ellipseArc" || kind == "conic"
      ? SketchEntity({
        id: id,
        kind: kind,
        first: first,
        second: second,
        third: third,
        radius: value,
        clockwise: clockwise,
        construction: construction,
        fourth: fourth,
        controls: controls,
        degree: degree
      }) : this;

  /**
    A clamped B-spline of the given degree (cubic by default) whose control points are the sketch points `controls`, uniform knots, unit weights:
    it starts at the first control point and ends at the last (so, like any curve, its ends are points), and the points between steer it without lying on it.
    It needs at least degree + 1 control points.
   */
  public static function spline(id:String, controls:Array<String>, degree:Int = 3,
      construction:Bool = false):SketchEntity {
    if (controls.length < degree + 1 || degree < 1)
      throw "a spline of degree " + degree + " needs at least " + (degree + 1) + " control points";
    return SketchEntity({
      id: id,
      kind: "spline",
      first: controls[0],
      second: controls[controls.length - 1],
      construction: construction,
      controls: controls.copy(),
      degree: degree
    });
  }

  /**
    A conic arc by rho (see `SketchConic`): from `start` to `end`, its tangents there meeting at `apex`, bent by `rho` between 0 and 1 (a half is a parabola).
    Rho is a variable of the solver like a circle's radius, held where it is unless a point is put on the curve or a continuity constraint fixes it.
   */
  public static function conic(id:String, start:String, apex:String, end:String, rho:Float,
      construction:Bool = false):SketchEntity
    return SketchEntity({
      id: id,
      kind: "conic",
      first: start,
      second: apex,
      third: end,
      radius: rho,
      construction: construction
    });

  /** Whether the kind has a radius variable: circles and arcs (the radius), ellipses and elliptic arcs (the minor radius), conics (rho). */
  public static function hasRadius(kind:String):Bool
    return kind == "circle" || kind == "arc" || kind == "ellipse" || kind == "ellipseArc" || kind == "conic";

  /** Whether the entity's radius variable is a length that scales with the sketch (not a conic's rho, which is a ratio). */
  public static function radiusIsLength(kind:String):Bool
    return kind != "conic" && hasRadius(kind);

  /** This entity as construction geometry (drawn dashed, left out of profiles), or back as ordinary geometry. */
  public function asConstruction(construction:Bool = true):SketchEntity
    return SketchEntity({
      id: id,
      kind: kind,
      first: first,
      second: second,
      third: third,
      radius: radius,
      clockwise: clockwise,
      construction: construction,
      fourth: fourth,
      controls: controls,
      degree: degree
    });

  /** Number of point ids referenced by this entity, without allocating. */
  public function pointCount():Int {
    if (kind == "spline") return controls.length;
    var count = 1;
    if (second != null) count++;
    if (third != null) count++;
    if (fourth != null) count++;
    return count;
  }

  /** The entity's `index`-th point id, in the order of `pointIds()`, without allocating. */
  public function pointAt(index:Int):String {
    if (kind == "spline") return controls[index];
    if (index == 0) return first;
    var cur = 1;
    final s = second;
    if (s != null) {
      if (cur == index) return s;
      cur++;
    }
    final t = third;
    if (t != null) {
      if (cur == index) return t;
      cur++;
    }
    final f = fourth;
    if (f != null && cur == index) return f;
    throw "entity point index out of range: " + index;
  }

  /** Whether this entity references `pointId`, without allocating. */
  public function hasPoint(pointId:String):Bool {
    if (kind == "spline") return controls.contains(pointId);
    return first == pointId || second == pointId || third == pointId || fourth == pointId;
  }

  /** The entity's point ids, in the order of `first`, `second`, `third`. */
  public function pointIds():ReadonlyArray<String> {
    if (kind == "spline")
      return controls;
    final result = [first];
    if (second != null) result.push(second);
    if (third != null) result.push(third);
    if (fourth != null) result.push(fourth);
    return result;
  }
}
