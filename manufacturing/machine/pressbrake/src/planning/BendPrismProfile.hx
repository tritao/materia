package materia.machine.pressbrake.planning;

import materia.cad.modeling.Vector;
import materia.cad.sheetmetal.Bend;
import materia.cad.sheetmetal.BendZone;
import materia.cad.sheetmetal.OutlineBoolean;
import materia.cad.sheetmetal.WallOutline;
import materia.material.sheetmetal.SheetDiagnosis;
import materia.spatial.Vec2;
import std.collections.ReadonlyArray;

/** Evaluated bend material as convex pieces, with explicit curvature and cut-mapping error in mm. */
class BendPrismProfile {
  final solids:Array<ConvexPrism>;
  function new(public final error:Float, solids:Array<ConvexPrism>) {
    this.solids = solids.copy();
  }
  public function pieces():ReadonlyArray<ConvexPrism> return solids;

  /** Canonical developed cut regions remain the material owner through flat and curved states. */
  public static function of(record:Bend, zone:BendZone, maximumError:Float = 0.01):BendPrismProfile {
    if (record.id != zone.id
      || Math.abs(record.edgeA.span.length() - zone.width) > 1e-8) {
      throw SheetDiagnosis("press.bend-profile",
        "Bend material and evaluated zone identities or widths disagree",
        ["bend:" + record.id]);
    }
    if (!Math.isFinite(maximumError) || maximumError <= 0) {
      throw SheetDiagnosis("press.bend-profile",
        "Bend approximation error must be finite positive mm",
        ["bend:" + record.id]);
    }
    final id = "bend:" + record.id;
    final result:Array<ConvexPrism> = [];
    var error = 0.0;
    final regions = record.materialRegions(zone.allowance);
    if (zone.angle == 0) {
      for (i in 0...regions.length) {
        final profile = SheetPrismProfile.of(id + ":region:" + i, regions[i], zone.thickness, maximumError);
        error = Math.max(error, profile.curveError);
        for (piece in profile.pieces()) result.push(piece.placed(zone.frame));
      }
      return BendPrismProfile(error, result);
    }
    final radius = zone.curvedInnerRadius() + zone.thickness;
    var step = Math.min(Math.PI / 2, Math.sqrt(8 * maximumError / radius));
    if (record.hasCuts()) step = Math.min(step / Math.sqrt(3), 2 * maximumError / (3 * zone.thickness));
    final estimate = Math.abs(zone.angle) / step;
    if (!Math.isFinite(estimate) || estimate > 1000000) {
      throw SheetDiagnosis("press.bend-profile-resolution",
        "Requested error exceeds the one-million-sector bend budget",
        [id]);
    }
    var count = Math.ceil(estimate);
    if (count < 1) count = 1;
    final sign = zone.angle > 0 ? 1.0 : -1.0;
    final innerDepth = sign > 0 ? 0.0 : zone.thickness;
    final outerDepth = sign > 0 ? zone.thickness : 0.0;
    for (i in 0...count) {
      final first = i / count;
      final last = (i + 1) / count;
      final delta = Math.abs(zone.angle) / count;
      if (!record.hasCuts()) {
        final polygon = clean([
          zone.point(first, 0, innerDepth),
          zone.point(last, 0, innerDepth),
          zone.point(last, 0, outerDepth),
          zone.point(first, 0, outerDepth)
        ]);
        result.push(ConvexPrism(id + ":sector:" + i, polygon, zone.frame.direction(Vector(0, zone.width, 0))));
        error = Math.max(error, radius * delta * delta / 8);
      } else {
        final left = first * zone.allowance;
        final right = last * zone.allowance;
        final clip = WallOutline.polygon([
          Vec2(left, 0),
          Vec2(right, 0),
          Vec2(right, zone.width),
          Vec2(left, zone.width)
        ]);
        final scale = Math.max(1, radius * Math.abs(zone.angle) / zone.allowance);
        for (region in regions) {
          for (part in clipped(region, clip, id, i, left, right)) {
            final profile = SheetPrismProfile.of(id + ":cut:" + i, part, 1, maximumError / (3 * scale));
            for (piece in profile.pieces()) {
              final vertices = piece.vertices();
              final size = (vertices.length / 2).toInt();
              for (j in 1...(size - 1)) {
                final source = [vertices[0], vertices[j], vertices[j + 1]];
                var low = source[0].x;
                var high = source[0].x;
                for (point in source) {
                  low = Math.min(low, point.x);
                  high = Math.max(high, point.x);
                }
                final midpoint = (low + high) / (2 * zone.allowance);
                final angle = zone.angle * midpoint;
                final thickness = zone.frame.direction(Vector(-Math.sin(angle),
                  0, Math.cos(angle))).scale(sign * zone.thickness);
                final triangle = [for (point in source) zone.point(point.x / zone.allowance, point.y, outerDepth)];
                result.push(ConvexPrism(id + ":cut-piece:" + result.length, triangle, thickness));
                final span = Math.abs(zone.angle) * (high - low) / zone.allowance;
                error = Math.max(error,
                  profile.curveError * scale + radius * span * span / 8 + zone.thickness * span / 2);
              }
            }
          }
        }
      }
    }
    return BendPrismProfile(error, result);
  }
  static function clipped(region:WallOutline,
      clip:WallOutline, id:String, sector:Int, left:Float, right:Float):Array<WallOutline> {
    try {
      return OutlineBoolean.intersection(region, clip, id + ":sector:" + sector);
    } catch (failure:SheetDiagnosis) {
      throw SheetDiagnosis(failure.code,
        "Developed bend strip " + sector + " [" + left + ", " + right + "]: " + failure.message,
        [id, "sector:" + sector]);
    }
  }
  static function clean(points:Array<Vector>):Array<Vector> {
    final result:Array<Vector> = [];
    for (point in points) {
      if (result.length == 0
        || result[result.length - 1].subtract(point).length() > 1e-10) {
        result.push(point);
      }
    }
    if (result.length > 1 && result[0].subtract(result[result.length - 1]).length() <= 1e-10) {
      result.pop();
    }
    return result;
  }
}
