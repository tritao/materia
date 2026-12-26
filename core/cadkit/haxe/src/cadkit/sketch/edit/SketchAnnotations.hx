package cadkit.sketch.edit;

import cadkit.sketch.ConstrainedSketch;
import cadkit.sketch.SketchConstraint;
import cadkit.sketch.SketchEntity;
import cadkit.sketch.SolvedSketch;

/**
	Lays out the constraints of a solved sketch for display: a glyph beside each geometric constraint and measure
	lines with a value for each dimension. `pixel` is sketch units per screen pixel, so offsets keep their size on screen.
*/
class SketchAnnotations {
  /** How far a dimension line stands off the geometry, in pixels. */
  static inline var STAND_OFF = 26.0;

  /**
		`moved` holds the user's drags of dimension labels: a constraint id to how far its label was moved, in sketch units (x, y).
	*/
  public static function compute(sketch:ConstrainedSketch, solved:SolvedSketch, pixel:Float,
      ?moved:Map<String, Array<Float>>):Array<SketchAnnotation> {
    var entities = new Map<String, SketchEntity>();
    for (entity in sketch.viewEntities()) entities.set(entity.id, entity);
    var result:Array<SketchAnnotation> = [];
    var centre = centreOf(sketch, solved);
    var used = new Map<String, Int>();
    for (constraint in sketch.viewConstraints()) {
      var made = annotate(constraint, entities, solved, pixel, centre, moved == null ? null : moved.get(constraint.id));
      if (made == null) continue;
      var key = '${Math.round(made.x / pixel / 4)}' + "," + '${Math.round(made.y / pixel / 4)}';
      var slot = used.exists(key) ? used.get(key) : 0;
      used.set(key, slot + 1);
      result.push(finish(constraint, made, slot));
    }
    return result;
  }

  /** The layout of one constraint, or null when it has nothing to show. */
  static function annotate(constraint:SketchConstraint, entities:Map<String, SketchEntity>, solved:SolvedSketch,
      pixel:Float,
      centre:Array<Float>, ?moved:Array<Float>):Null<AnnotationLayout> {
    var mx = moved == null ? 0.0 : moved[0], my = moved == null ? 0.0 : moved[1];
    var first = constraint.first, second = constraint.second;
    var offset = STAND_OFF * pixel;
    switch constraint.kind {
      case "distance", "horizontalDistance", "verticalDistance":
        var p = point(solved, first), q = second == null ? null : point(solved, second);
        if (p == null || q == null) return null;
        return dimensionBetween(constraint, p, q, offset, solved, centre, mx, my);
      case "lineDistance":
        var p = point(solved, first), line = second == null ? null : entities.get(second);
        final lineSecond = line == null ? null : line.second;
        if (p == null || line == null || lineSecond == null) return null;
        var a = point(solved, line.first), b = point(solved, lineSecond);
        if (a == null || b == null) return null;
        var dx = b[0] - a[0], dy = b[1] - a[1], length = Math.sqrt(dx * dx + dy * dy);
        if (length < 1e-12) return null;
        var t = ((p[0] - a[0]) * dx + (p[1] - a[1]) * dy) / (length * length);
        var foot = [a[0] + dx * t, a[1] + dy * t];
        return new AnnotationLayout((p[0] + foot[0]) / 2 + mx, (p[1] + foot[1]) / 2 + my, valueText(constraint, solved),
          [
            p[0],
            p[1],
            foot[0],
            foot[1]
          ], []);
      case "radius", "diameter":
        var circle = entities.get(first);
        if (circle == null) return null;
        var circleCentre = point(solved, circle.first);
        if (circleCentre == null) return null;
        var r = solved.radius(first), c = Math.cos(Math.PI / 4), s = Math.sin(Math.PI / 4);
        var rim = [circleCentre[0] + r * c, circleCentre[1] + r * s];
        var from = constraint.kind == "diameter" ? [circleCentre[0] - r * c, circleCentre[1] - r * s] : circleCentre;
        var out = [rim[0] + offset * 0.6 * c + mx, rim[1] + offset * 0.6 * s + my];
        return new AnnotationLayout(out[0], out[1], valueText(constraint, solved), [
          from[0],
          from[1],
          rim[0],
          rim[1],
          rim[0],
          rim[1],
          out[0],
          out[1]
        ], []);
      case "angle":
        return angleDimension(constraint, entities, solved, offset, mx, my);
      case "arcLength":
        var arc = entities.get(first);
        final arcSecond = arc == null ? null : arc.second;
        final arcThird = arc == null ? null : arc.third;
        if (arc == null || arcSecond == null || arcThird == null) return null;
        var arcCentre = point(solved, arc.first),
          start = point(solved, arcSecond),
          end = point(solved, arcThird);
        if (arcCentre == null || start == null || end == null) return null;
        var r = solved.radius(first);
        var mid = Math.atan2(start[1] - arcCentre[1], start[0] - arcCentre[0]);
        var turn =
          Math.atan2((start[0] - arcCentre[0]) * (end[1] - arcCentre[1]) - (start[1] - arcCentre[1])
          * (end[0] - arcCentre[0]),
          (start[0] - arcCentre[0]) * (end[0] - arcCentre[0]) + (start[1] - arcCentre[1]) * (end[1] - arcCentre[1]));
        var sweep = (arc.clockwise ? -1.0 : 1.0) * turn;
        while (sweep <= 1e-12) sweep += 2 * Math.PI;
        mid += (arc.clockwise ? -1.0 : 1.0) * sweep / 2;
        var at = r + offset * 0.5;
        return new AnnotationLayout(arcCentre[0] + at * Math.cos(mid) + mx, arcCentre[1] + at * Math.sin(mid) + my,
          valueText(constraint, solved), [], []);
      default:
    }
    // Geometric constraints: a glyph at the first thing they name.
    var glyph = glyphFor(constraint.kind);
    if (glyph == null) return null;
    var anchor = anchorOf(first, entities, solved, constraint.kind);
    if (anchor == null) return null;
    return new AnnotationLayout(anchor[0], anchor[1], glyph, [], []);
  }

  static function finish(constraint:SketchConstraint, made:AnnotationLayout, slot:Int):SketchAnnotation {
    var dimension = SketchConstraint.isDimension(constraint.kind);
    return new SketchAnnotation(constraint.id, constraint.kind, dimension ? "" : made.text, dimension ? made.text : "",
      dimension, constraint.reference,
      constraint.inactive, made.x, made.y, made.lines, made.curve, slot);
  }

  static function glyphFor(kind:String):Null<String>
    return switch kind {
      case "horizontal": "H";
      case "vertical": "V";
      case "equal": "=";
      case "parallel": "//";
      case "perpendicular": "L";
      case "tangent": "T";
      case "fixed": "F";
      case "midpoint": "M";
      case "collinear": "C";
      case "concentric": "O";
      case "symmetric", "pointSymmetric": "S";
      case "pointOn": "+";
      case "coincident": "o";
      case "g1": "G1";
      case "g2": "G2";
      default: null;
    };

  /** The middle of the sketch's points: dimensions are placed on the side away from it. */
  static function centreOf(sketch:ConstrainedSketch, solved:SolvedSketch):Array<Float> {
    var minX = 1e30, minY = 1e30, maxX = -1e30, maxY = -1e30;
    for (item in sketch.viewPoints()) {
      var at = point(solved, item.id);
      if (at == null) continue;
      minX = Math.min(minX, at[0]);
      maxX = Math.max(maxX, at[0]);
      minY = Math.min(minY, at[1]);
      maxY = Math.max(maxY, at[1]);
    }
    return minX > maxX ? [0.0, 0.0] : [(minX + maxX) / 2, (minY + maxY) / 2];
  }

  /** A point of the sketch, or null when it is not solved. */
  static function point(solved:SolvedSketch, id:String):Null<Array<Float>> {
    try {
      return solved.viewPoint(id);
    } catch (_:Exception) {
      return null;
    }
  }

  /** Where a glyph for the thing named `id` goes: a point's own place, a line's middle, a circle or arc's rim. */
  static function anchorOf(id:String, entities:Map<String, SketchEntity>, solved:SolvedSketch,
      kind:String):Null<Array<Float>> {
    var direct = point(solved, id);
    if (direct != null) return direct;
    var entity = entities.get(id);
    if (entity == null) return null;
    var a = point(solved, entity.first);
    if (a == null) return null;
    if (entity.kind == "line") {
      final second = entity.second;
      var b = second == null ? null : point(solved, second);
      return b == null ? a : [(a[0] + b[0]) / 2, (a[1] + b[1]) / 2];
    }
    var r = entity.kind == "circle" || entity.kind == "arc" ? solved.radius(id) : 0.0;
    return [a[0] + r * Math.cos(Math.PI / 4), a[1] + r * Math.sin(Math.PI / 4)];
  }

  static function dimensionBetween(constraint:SketchConstraint, p:Array<Float>, q:Array<Float>, offset:Float,
      solved:SolvedSketch,
      centre:Array<Float>, mx:Float, my:Float):AnnotationLayout {
    var text = valueText(constraint, solved);
    if (constraint.kind == "horizontalDistance") {
      // Dimensions stand outside the drawing: above the points when they are in its upper half, else below.
      var up = (p[1] + q[1]) / 2 >= centre[1];
      var y = (up ? Math.max(p[1], q[1]) + offset : Math.min(p[1], q[1]) - offset) + my;
      return new AnnotationLayout((p[0] + q[0]) / 2, y, text, [
        p[0],
        p[1],
        p[0],
        y,
        q[0],
        q[1],
        q[0],
        y,
        p[0],
        y,
        q[0],
        y
      ], []);
    }
    if (constraint.kind == "verticalDistance") {
      var right = (p[0] + q[0]) / 2 >= centre[0];
      var x = (right ? Math.max(p[0], q[0]) + offset : Math.min(p[0], q[0]) - offset) + mx;
      return new AnnotationLayout(x, (p[1] + q[1]) / 2, text, [
        p[0],
        p[1],
        x,
        p[1],
        q[0],
        q[1],
        x,
        q[1],
        x,
        p[1],
        x,
        q[1]
      ], []);
    }
    var dx = q[0] - p[0], dy = q[1] - p[1], length = Math.sqrt(dx * dx + dy * dy);
    var nx = length < 1e-12 ? 0.0 : -dy / length, ny = length < 1e-12 ? 1.0 : dx / length;
    if ((((p[0] + q[0]) / 2 - centre[0]) * nx + ((p[1] + q[1]) / 2 - centre[1]) * ny) < 0) {
      nx = -nx;
      ny = -ny;
    }
    // Dragging moves the measure line along its normal.
    var lift = offset + mx * nx + my * ny;
    var ax = p[0] + nx * lift, ay = p[1] + ny * lift, bx = q[0] + nx * lift, by = q[1] + ny * lift;
    return new AnnotationLayout((ax + bx) / 2, (ay + by) / 2, text, [
      p[0],
      p[1],
      ax,
      ay,
      q[0],
      q[1],
      bx,
      by,
      ax,
      ay,
      bx,
      by
    ], []);
  }

  static function angleDimension(constraint:SketchConstraint, entities:Map<String, SketchEntity>, solved:SolvedSketch,
      offset:Float, mx:Float, my:Float):Null<AnnotationLayout> {
    var second = constraint.second;
    var one = entities.get(constraint.first), two = second == null ? null : entities.get(second);
    final oneSecond = one == null ? null : one.second;
    final twoSecond = two == null ? null : two.second;
    if (one == null || two == null || oneSecond == null || twoSecond == null) return null;
    var a0 = point(solved, one.first),
      a1 = point(solved, oneSecond),
      b0 = point(solved, two.first),
      b1 = point(solved, twoSecond);
    if (a0 == null || a1 == null || b0 == null || b1 == null) return null;
    var d1x = a1[0] - a0[0], d1y = a1[1] - a0[1], d2x = b1[0] - b0[0], d2y = b1[1] - b0[1];
    // The corner: where the two infinite lines cross, or the lines' midpoints' mean when they are parallel.
    var cross = d1x * d2y - d1y * d2x;
    var corner:Array<Float>;
    if (Math.abs(cross) < 1e-12) corner = [(a0[0] + b0[0]) / 2, (a0[1] + b0[1]) / 2];
    else {
      var t = ((b0[0] - a0[0]) * d2y - (b0[1] - a0[1]) * d2x) / cross;
      corner = [a0[0] + d1x * t, a0[1] + d1y * t];
    }
    var start = Math.atan2(d1y, d1x);
    var sweep = Math.atan2(d1x * d2y - d1y * d2x, d1x * d2x + d1y * d2y);
    var radius = offset * 1.4;
    var curve:Array<Float> = [];
    var steps = 16;
    for (i in 0...steps + 1) {
      var angle = start + sweep * i / steps;
      curve.push(corner[0] + radius * Math.cos(angle));
      curve.push(corner[1] + radius * Math.sin(angle));
    }
    var mid = start + sweep / 2;
    return new AnnotationLayout(corner[0] + (radius + offset * 0.5) * Math.cos(mid) + mx,
      corner[1] + (radius + offset * 0.5) * Math.sin(mid) + my, valueText(constraint, solved), [], curve);
  }

  /** The value a dimension shows: the measure for a reference dimension, else the driving value. */
  public static function valueText(constraint:SketchConstraint, solved:SolvedSketch):String {
    var value = constraint.value;
    if (constraint.reference) {
      try {
        value = solved.measured(constraint.id);
      } catch (_:Exception) {
        // Fall back to the stored constraint value when the solved measurement is unavailable.
      }
    }
    var shown = constraint.kind == "angle" ? value * 180.0 / Math.PI : value;
    var scaled = Math.fround(shown * 1000.0) / 1000.0;
    var text = '$scaled';
    if (constraint.kind == "angle") text += "°";
    return constraint.reference ? "(" + text + ")" : text;
  }
}

/** The geometry of one annotation before its slot is known. */
private class AnnotationLayout {
  public final x:Float;
  public final y:Float;
  /** The glyph (geometric constraint) or the value text (dimension). */
  public final text:String;
  public final lines:Array<Float>;
  public final curve:Array<Float>;

  public function new(x:Float, y:Float, text:String, lines:Array<Float>, curve:Array<Float>) {
    this.x = x;
    this.y = y;
    this.text = text;
    this.lines = lines;
    this.curve = curve;
  }
}
