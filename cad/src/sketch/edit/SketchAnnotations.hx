package materia.cad.sketch.edit;

import materia.cad.sketch.ConstrainedSketch;
import materia.cad.sketch.SketchConstraint;
import materia.cad.sketch.SketchEntity;
import materia.cad.sketch.SolvedSketch;

/**
  Lays out the constraints of a solved sketch for display: a glyph beside each geometric constraint and measure
  lines with a value for each dimension. `pixel` is sketch units per screen pixel, so offsets keep their size on screen.
 */
class SketchAnnotations {
  /** How far a dimension line stands off the geometry, in pixels. */
  static inline final STAND_OFF = 26.0;

  /**
    `moved` holds the user's drags of dimension labels: a constraint id to how far its label was moved, in sketch units (x, y).
   */
  public static function compute(sketch:ConstrainedSketch, solved:SolvedSketch, pixel:Float,
      ?moved:Map<String, Array<Float>>):Array<SketchAnnotation> {
    final entities = Map<String, SketchEntity>();
    for (entity in sketch.viewEntities()) entities.set(entity.id, entity);
    final result:Array<SketchAnnotation> = [];
    final centre = centreOf(sketch, solved);
    final used = Map<String, Int>();
    for (constraint in sketch.viewConstraints()) {
      final made = annotate(constraint, entities, solved, pixel, centre, moved?.get(constraint.id));
      if (made == null) continue;
      final key = '${Math.round(made.x / pixel / 4)}' + "," + '${Math.round(made.y / pixel / 4)}';
      final slot = used.exists(key) ? used.get(key) : 0;
      used.set(key, slot + 1);
      result.push(finish(constraint, made, slot));
    }
    return result;
  }

  /** The layout of one constraint, or null when it has nothing to show. */
  static function annotate(constraint:SketchConstraint, entities:Map<String, SketchEntity>, solved:SolvedSketch,
      pixel:Float,
      centre:Array<Float>, ?moved:Array<Float>):Null<AnnotationLayout> {
    final mx = moved == null ? 0.0 : moved[0];
    final my = moved == null ? 0.0 : moved[1];
    final first = constraint.first;
    final second = constraint.second;
    final offset = STAND_OFF * pixel;
    switch constraint.kind {
      case "distance", "horizontalDistance", "verticalDistance":
        final p = point(solved, first);
        final q = second == null ? null : point(solved, second);
        if (p == null || q == null) return null;
        return dimensionBetween(constraint, p, q, solved, {offset: offset, centre: centre, mx: mx, my: my});
      case "lineDistance":
        final p = point(solved, first);
        final line = second == null ? null : entities.get(second);
        final lineSecond = line?.second;
        if (p == null || line == null || lineSecond == null) return null;
        final a = point(solved, line.first);
        final b = point(solved, lineSecond);
        if (a == null || b == null) return null;
        final dx = b[0] - a[0];
        final dy = b[1] - a[1];
        final length = Math.sqrt(dx * dx + dy * dy);
        if (length < 1e-12) return null;
        final t = ((p[0] - a[0]) * dx + (p[1] - a[1]) * dy) / (length * length);
        final foot = [a[0] + dx * t, a[1] + dy * t];
        return AnnotationLayout((p[0] + foot[0]) / 2 + mx, (p[1] + foot[1]) / 2 + my, valueText(constraint, solved),
          [
            p[0],
            p[1],
            foot[0],
            foot[1]
          ], []);
      case "radius", "diameter":
        final circle = entities.get(first);
        if (circle == null) return null;
        final circleCentre = point(solved, circle.first);
        if (circleCentre == null) return null;
        final r = solved.radius(first);
        final c = Math.cos(Math.PI / 4);
        final s = Math.sin(Math.PI / 4);
        final rim = [circleCentre[0] + r * c, circleCentre[1] + r * s];
        final from = constraint.kind == "diameter" ? [circleCentre[0] - r * c, circleCentre[1] - r * s] : circleCentre;
        final out = [rim[0] + offset * 0.6 * c + mx, rim[1] + offset * 0.6 * s + my];
        return AnnotationLayout(out[0], out[1], valueText(constraint, solved), [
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
        final arc = entities.get(first);
        final arcSecond = arc?.second;
        final arcThird = arc?.third;
        if (arc == null || arcSecond == null || arcThird == null) return null;
        final arcCentre = point(solved, arc.first);
        final start = point(solved, arcSecond);
        final end = point(solved, arcThird);
        if (arcCentre == null || start == null || end == null) return null;
        final r = solved.radius(first);
        var mid = Math.atan2(start[1] - arcCentre[1], start[0] - arcCentre[0]);
        final turn =
          Math.atan2((start[0] - arcCentre[0]) * (end[1] - arcCentre[1]) - (start[1] - arcCentre[1])
          * (end[0] - arcCentre[0]),
          (start[0] - arcCentre[0]) * (end[0] - arcCentre[0]) + (start[1] - arcCentre[1]) * (end[1] - arcCentre[1]));
        var sweep = (arc.clockwise ? -1.0 : 1.0) * turn;
        while (sweep <= 1e-12) sweep += 2 * Math.PI;
        mid += (arc.clockwise ? -1.0 : 1.0) * sweep / 2;
        final at = r + offset * 0.5;
        return AnnotationLayout(arcCentre[0] + at * Math.cos(mid) + mx, arcCentre[1] + at * Math.sin(mid) + my,
          valueText(constraint, solved), [], []);
      default:
    }
    // Geometric constraints: a glyph at the first thing they name.
    final glyph = glyphFor(constraint.kind);
    if (glyph == null) return null;
    final anchor = anchorOf(first, entities, solved, constraint.kind);
    if (anchor == null) return null;
    return AnnotationLayout(anchor[0], anchor[1], glyph, [], []);
  }

  static function finish(constraint:SketchConstraint, made:AnnotationLayout, slot:Int):SketchAnnotation {
    final dimension = SketchConstraint.isDimension(constraint.kind);
    return SketchAnnotation({
      constraintId: constraint.id,
      kind: constraint.kind,
      glyph: dimension ? "" : made.text,
      label: dimension ? made.text : "",
      dimension: dimension,
      reference: constraint.reference,
      inactive: constraint.inactive,
      x: made.x,
      y: made.y,
      lines: made.lines,
      curve: made.curve,
      slot: slot
    });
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
    var minX = Math.POSITIVE_INFINITY;
    var minY = Math.POSITIVE_INFINITY;
    var maxX = Math.NEGATIVE_INFINITY;
    var maxY = Math.NEGATIVE_INFINITY;
    for (item in sketch.viewPoints()) {
      final at = point(solved, item.id);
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
      _kind:String):Null<Array<Float>> {
    final direct = point(solved, id);
    if (direct != null) return direct;
    final entity = entities.get(id);
    if (entity == null) return null;
    final a = point(solved, entity.first);
    if (a == null) return null;
    if (entity.kind == "line") {
      final second = entity.second;
      final b = second == null ? null : point(solved, second);
      return b == null ? a : [(a[0] + b[0]) / 2, (a[1] + b[1]) / 2];
    }
    final r = entity.kind == "circle" || entity.kind == "arc" ? solved.radius(id) : 0.0;
    return [a[0] + r * Math.cos(Math.PI / 4), a[1] + r * Math.sin(Math.PI / 4)];
  }

  static function dimensionBetween(constraint:SketchConstraint, p:Array<Float>, q:Array<Float>,
      solved:SolvedSketch, placement:DimensionPlacement):AnnotationLayout {
    final offset = placement.offset;
    final centre = placement.centre;
    final mx = placement.mx;
    final my = placement.my;
    final text = valueText(constraint, solved);
    if (constraint.kind == "horizontalDistance") {
      // Dimensions stand outside the drawing: above the points when they are in its upper half, else below.
      final up = (p[1] + q[1]) / 2 >= centre[1];
      final y = (up ? Math.max(p[1], q[1]) + offset : Math.min(p[1], q[1]) - offset) + my;
      return AnnotationLayout((p[0] + q[0]) / 2, y, text, [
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
      final right = (p[0] + q[0]) / 2 >= centre[0];
      final x = (right ? Math.max(p[0], q[0]) + offset : Math.min(p[0], q[0]) - offset) + mx;
      return AnnotationLayout(x, (p[1] + q[1]) / 2, text, [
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
    final dx = q[0] - p[0];
    final dy = q[1] - p[1];
    final length = Math.sqrt(dx * dx + dy * dy);
    var nx = length < 1e-12 ? 0.0 : -dy / length;
    var ny = length < 1e-12 ? 1.0 : dx / length;
    if ((((p[0] + q[0]) / 2 - centre[0]) * nx + ((p[1] + q[1]) / 2 - centre[1]) * ny) < 0) {
      nx = -nx;
      ny = -ny;
    }
    // Dragging moves the measure line along its normal.
    final lift = offset + mx * nx + my * ny;
    final ax = p[0] + nx * lift;
    final ay = p[1] + ny * lift;
    final bx = q[0] + nx * lift;
    final by = q[1] + ny * lift;
    return AnnotationLayout((ax + bx) / 2, (ay + by) / 2, text, [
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
    final second = constraint.second;
    final one = entities.get(constraint.first);
    final two = second == null ? null : entities.get(second);
    final oneSecond = one?.second;
    final twoSecond = two?.second;
    if (one == null || two == null || oneSecond == null || twoSecond == null) return null;
    final a0 = point(solved, one.first);
    final a1 = point(solved, oneSecond);
    final b0 = point(solved, two.first);
    final b1 = point(solved, twoSecond);
    if (a0 == null || a1 == null || b0 == null || b1 == null) return null;
    final d1x = a1[0] - a0[0];
    final d1y = a1[1] - a0[1];
    final d2x = b1[0] - b0[0];
    final d2y = b1[1] - b0[1];
    // The corner: where the two infinite lines cross, or the lines' midpoints' mean when they are parallel.
    final cross = d1x * d2y - d1y * d2x;
    var corner:Array<Float>;
    if (Math.abs(cross) < 1e-12) {
      corner = [(a0[0] + b0[0]) / 2, (a0[1] + b0[1]) / 2];
    }
    else {
      final t = ((b0[0] - a0[0]) * d2y - (b0[1] - a0[1]) * d2x) / cross;
      corner = [a0[0] + d1x * t, a0[1] + d1y * t];
    }
    final start = Math.atan2(d1y, d1x);
    final sweep = Math.atan2(d1x * d2y - d1y * d2x, d1x * d2x + d1y * d2y);
    final radius = offset * 1.4;
    final curve:Array<Float> = [];
    final steps = 16;
    for (i in 0...steps + 1) {
      final angle = start + sweep * i / steps;
      curve.push(corner[0] + radius * Math.cos(angle));
      curve.push(corner[1] + radius * Math.sin(angle));
    }
    final mid = start + sweep / 2;
    return AnnotationLayout(corner[0] + (radius + offset * 0.5) * Math.cos(mid) + mx,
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
    final shown = constraint.kind == "angle" ? value * 180.0 / Math.PI : value;
    final scaled = shown.roundTo(3);
    var text = '$scaled';
    if (constraint.kind == "angle") text += "°";
    return constraint.reference ? "(" + text + ")" : text;
  }
}

private typedef DimensionPlacement = {
  offset:Float,
  centre:Array<Float>,
  mx:Float,
  my:Float
}

/** The geometry of one annotation before its slot is known. */
private class AnnotationLayout {
  /** The glyph (geometric constraint) or the value text (dimension). */
  public final text:String;

  public function new(public final x:Float, public final y:Float, text:String, public final lines:Array<Float>,
      public final curve:Array<Float>) {
    this.text = text;
  }
}
