package cadkit.sketch;

/** Generic stable constraint record. Factory methods document the supported reference combinations. */
class SketchConstraint {
  public final id:String;
  public final kind:String;
  public final first:String;
  public final second:Null<String>;
  public final third:Null<String>;
  public final value:Float;
  /**
    A reference (measured) dimension: a distance, radius or angle that is not solved for, only measured after
    the solve (`SolvedSketch.measured`); `value` is then ignored. It never over-constrains a sketch.
   */
  public final reference:Bool;
  /**
    Switched off: kept, shown and renamed like any constraint, but left out of the solve, the diagnosis and
    the profile until it is switched on again. A dimension keeps its parameter while inactive.
   */
  public final inactive:Bool;

  private function new(id:String, kind:String, first:String, second:Null<String>, third:Null<String>, value:Float,
      reference:Bool = false, inactive:Bool = false) {
    this.id = id;
    this.kind = kind;
    this.first = first;
    this.second = second;
    this.third = third;
    this.value = value;
    this.reference = reference;
    this.inactive = inactive;
  }

  /** This constraint with another value (a dimension edit); everything else, its flags included, stays. */
  public function withValue(value:Float):SketchConstraint
    return new SketchConstraint(id, kind, first, second, third, value, reference, inactive);

  /** This constraint as a reference (measured) dimension, or back as a driving one. */
  public function asReference(reference:Bool = true):SketchConstraint
    return new SketchConstraint(id, kind, first, second, third, value, reference, inactive);

  /** This constraint switched off, or back on. */
  public function asInactive(inactive:Bool = true):SketchConstraint
    return new SketchConstraint(id, kind, first, second, third, value, reference, inactive);

  /** The kinds that have a value to drive or to measure. */
  public static function isDimension(kind:String):Bool
    return switch kind {
      case "distance", "radius", "angle", "horizontalDistance", "verticalDistance", "lineDistance", "diameter",
        "arcLength": true;
      default: false;
    };

  /** Dimensions measured in the sketch's length unit (all but the angle). */
  public static function isLengthDimension(kind:String):Bool
    return isDimension(kind) && kind != "angle";

  /** Dimensions that must be positive. Horizontal, vertical and point-to-line distances are signed: the sign is the side. */
  public static function mustBePositive(kind:String):Bool
    return kind == "distance" || kind == "radius" || kind == "diameter" || kind == "arcLength";

  /** What the constraint's first, second and third references name: a point, or an entity (a line, circle or arc). */
  public static function referencesPoint(kind:String, slot:Int):Bool
    return switch kind {
      case "fixed": slot == 0;
      case "coincident", "distance", "horizontalDistance", "verticalDistance": slot < 2;
      case "pointOn", "midpoint", "lineDistance": slot == 0;
      case "symmetric": slot < 2;
      case "pointSymmetric", "rotated": true;
      case "translated": slot < 2;
      case "g1", "g2": slot == 2;
      default: false;
    };
  public static function raw(id:String, kind:String, first:String, second:Null<String>, third:Null<String>,
      value:Float):SketchConstraint
    return new SketchConstraint(id, kind, first, second, third, value);

  public static function fixed(id:String, point:String):SketchConstraint return new SketchConstraint(id, "fixed", point,
    null, null, 0);
  public static function coincident(id:String, first:String,
      second:String):SketchConstraint return new SketchConstraint(id, "coincident", first, second, null, 0);
  public static function horizontal(id:String, line:String):SketchConstraint return new SketchConstraint(id,
    "horizontal", line, null, null, 0);
  public static function vertical(id:String, line:String):SketchConstraint return new SketchConstraint(id, "vertical",
    line, null, null, 0);
  public static function distance(id:String, first:String, second:String,
      value:Float):SketchConstraint return new SketchConstraint(id, "distance", first, second, null, value);
  public static function radius(id:String, entity:String, value:Float):SketchConstraint return new SketchConstraint(id,
    "radius", entity, null, null, value);
  public static function equal(id:String, first:String, second:String):SketchConstraint return new SketchConstraint(id,
    "equal", first, second, null, 0);
  public static function parallel(id:String, first:String,
      second:String):SketchConstraint return new SketchConstraint(id, "parallel", first, second, null, 0);
  public static function perpendicular(id:String, first:String,
      second:String):SketchConstraint return new SketchConstraint(id, "perpendicular", first, second, null, 0);
  public static function angle(id:String, first:String, second:String,
      radians:Float):SketchConstraint return new SketchConstraint(id, "angle", first, second, null, radians);
  public static function concentric(id:String, first:String,
      second:String):SketchConstraint return new SketchConstraint(id, "concentric", first, second, null, 0);
  public static function pointOn(id:String, point:String,
      entity:String):SketchConstraint return new SketchConstraint(id, "pointOn", point, entity, null, 0);
  /** Tangency supports line-circle, line-arc, circle-circle, circle-arc, and arc-arc. */
  public static function tangent(id:String, first:String,
      second:String):SketchConstraint return new SketchConstraint(id, "tangent", first, second, null, 0);
  /** `second` is the horizontal offset from point `first` to point `second` (signed: negative when it lies to the left). */
  public static function horizontalDistance(id:String, first:String, second:String,
      value:Float):SketchConstraint return new SketchConstraint(id, "horizontalDistance", first, second, null, value);
  /** `second` is the vertical offset from point `first` to point `second` (signed: negative when it lies below). */
  public static function verticalDistance(id:String, first:String, second:String,
      value:Float):SketchConstraint return new SketchConstraint(id, "verticalDistance", first, second, null, value);
  /** The signed perpendicular distance from `point` to `line` (positive on the right of the line's direction, as (p − a) × d). */
  public static function lineDistance(id:String, point:String, line:String,
      value:Float):SketchConstraint return new SketchConstraint(id, "lineDistance", point, line, null, value);
  public static function diameter(id:String, entity:String,
      value:Float):SketchConstraint return new SketchConstraint(id, "diameter", entity, null, null, value);
  /** An arc's length along its sweep. */
  public static function arcLength(id:String, arc:String, value:Float):SketchConstraint return new SketchConstraint(id,
    "arcLength", arc, null, null, value);
  /** `point` is the midpoint of `line`. */
  public static function midpoint(id:String, point:String, line:String):SketchConstraint return new SketchConstraint(id,
    "midpoint", point, line, null, 0);
  /** Two lines lie on one line. */
  public static function collinear(id:String, first:String,
      second:String):SketchConstraint return new SketchConstraint(id, "collinear", first, second, null, 0);
  /** Points `first` and `second` are mirror images through the point `center`. */
  public static function pointSymmetric(id:String, first:String, second:String,
      center:String):SketchConstraint return new SketchConstraint(id, "pointSymmetric", first, second, center, 0);
  /** Reflect first point to second point across the referenced line. */
  public static function symmetric(id:String, first:String, second:String,
      axis:String):SketchConstraint return new SketchConstraint(id, "symmetric", first, second, axis, 0);
  /** `first` is `second` moved by the vector of the line `vector` (its start to its end): a copy in a linear array. */
  public static function translated(id:String, first:String, second:String,
      vector:String):SketchConstraint return new SketchConstraint(id, "translated", first, second, vector, 0);
  /** `first` is `second` turned counterclockwise by `radians` about the point `center`: a copy in a polar array. A fixed shape rule, not a dimension. */
  public static function rotated(id:String, first:String, second:String, center:String,
      radians:Float):SketchConstraint return new SketchConstraint(id, "rotated", first, second, center, radians);
  /** The curves `first` and `second` meet at the point `joint` (an end of `first`, and of `second` or a point made coincident with one) with the same tangent direction. */
  public static function g1(id:String, first:String, second:String,
      joint:String):SketchConstraint return new SketchConstraint(id, "g1", first, second, joint, 0);
  /** As `g1`, and with the same curvature there (G2). */
  public static function g2(id:String, first:String, second:String,
      joint:String):SketchConstraint return new SketchConstraint(id, "g2", first, second, joint, 0);
}
