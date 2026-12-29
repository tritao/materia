package materia.machine.pressbrake.planning;

import materia.cad.PhysicalProperties;
import materia.cad.modeling.Location;
import materia.cad.modeling.Plane;
import materia.cad.modeling.Vector;
import materia.cad.sheetmetal.OutlineBoolean;
import materia.cad.sheetmetal.Sheet;
import materia.cad.sheetmetal.SheetEvaluation;
import materia.cad.sheetmetal.SheetSolid;
import materia.cad.sheetmetal.SheetState;
import materia.cad.sheetmetal.Wall;
import materia.cad.sheetmetal.WallOutline;
import materia.material.sheetmetal.SheetDiagnosis;
import materia.spatial.Vec2;
import std.collections.ReadonlyArray;

private typedef SheetBodyPatchSpec = {
  id:String,
  wall:Int,
  bend:Int,
  outline:WallOutline,
  thickness:Float,
  allowance:Float,
  error:Float,
  curveError:Float,
  maximumAngle:Float,
  ?slice:Int
}

/** Fixed material patches for rigid simulation bodies; geometry and mass come from the developed stock. */
class SheetBodyGeometry {
  public final id:String;
  public final wall:Int;
  public final bend:Int;
  /** Developed strip partition; walls have no bend slice. */
  public final slice:Int;
  public final properties:PhysicalProperties;
  public final error:Float;
  final allowance:Float;
  final maximumAngle:Float;
  final center:Vector;
  final solids:Array<ConvexPrism>;

  function new(spec:SheetBodyPatchSpec) {
    id = spec.id;
    wall = spec.wall;
    bend = spec.bend;
    allowance = spec.allowance;
    maximumAngle = spec.maximumAngle;
    slice = spec.slice ?? -1;
    final shape = SheetSolid.wallSolid(Wall(wall, spec.outline), spec.thickness);
    var measured:PhysicalProperties;
    {
      defer shape.close();
      measured = shape.massProperties();
    }
    properties = measured;
    if (Math.abs(measured.volume - spec.outline.area() * spec.thickness) > Math.max(1e-8,
      measured.volume * 1e-9)) {
      throw SheetDiagnosis("press.body-volume",
        "Exact stock volume disagrees with developed area and thickness",
        [id]);
    }
    center = measured.centerOfMass;
    final profile = SheetPrismProfile.of(id, spec.outline, spec.thickness, spec.curveError);
    error = spec.error + profile.curveError;
    solids = [];
    for (piece in profile.pieces()) solids.push(piece.placed(Location.translation(center.scale(-1))));
  }
  public function pieces():ReadonlyArray<ConvexPrism> return solids;

  /**
   * Neighboring tangent approximations of one continuous bend can overlap at their
   * artificial interfaces. The physical strip mapping is injective over its checked
   * angle/radius range; these interfaces cannot produce an independent impact.
   * Retain checks for walls, other bends and non-neighboring partitions.
   */
  public function sharesBendInterface(other:SheetBodyGeometry):Bool
    return other != null && bend != 0 && bend == other.bend && slice >= 0 && other.slice >= 0
      && Math.abs(slice - other.slice) <= 1;

  /** Body axes follow the patch centroid tangent; local collision geometry and inertia stay fixed. */
  public function frame(evaluation:SheetEvaluation):Location {
    if (bend == 0) return evaluation.wall(wall).compose(Location.translation(center));
    final zone = evaluation.bend(bend);
    final fraction = center.x / allowance;
    if (Math.abs(zone.angle) > maximumAngle) {
      throw SheetDiagnosis("press.body-angle",
        "Actual angle exceeds the rigid patch approximation budget",
        [id]);
    }
    final angle = zone.angle * fraction;
    return Location(Plane(zone.point(fraction, center.y, -center.z),
      zone.frame.direction(Vector(Math.cos(angle), 0, Math.sin(angle))),
      zone.frame.direction(Vector(-Math.sin(angle), 0, Math.cos(angle)))));
  }

  /** Tangent-patch error includes curvature, thickness mapping and authored boundary chords. */
  public static function of(sheet:Sheet,
      maximumAngle:Float = Math.PI, maximumError:Float = 0.05):Array<SheetBodyGeometry> {
    if (!Math.isFinite(maximumAngle) || maximumAngle <= 0
      || maximumAngle > Math.PI || !Math.isFinite(maximumError)
      || maximumError <= 0) {
      throw SheetDiagnosis("press.body-resolution",
        "Rigid patches need an angle in (0, pi] and positive error in mm");
    }
    return build(sheet, maximumError, _ -> maximumAngle);
  }

  /** Exact flat strips stay whole; only the active bend reserves patches for future motion. */
  public static function atState(sheet:Sheet,
      state:SheetState,
      maximumError:Float = 0.05,
      activeBend:Int = 0,
      activeMaximumAngle:Float = Math.PI):Array<SheetBodyGeometry> {
    if (!Math.isFinite(maximumError) || maximumError <= 0) {
      throw SheetDiagnosis("press.body-resolution",
        "Rigid patches need positive error in mm");
    }
    sheet.evaluate(state);
    if (activeBend != 0) sheet.bend(activeBend);
    return build(sheet, maximumError, id -> id == activeBend ? activeMaximumAngle : Math.abs(state.angle(id)));
  }

  static function build(sheet:Sheet, maximumError:Float, angleFor:(Int) -> Float):Array<SheetBodyGeometry> {
    final thickness = sheet.thickness();
    final result:Array<SheetBodyGeometry> = [];
    for (wall in sheet.walls()) {
      result.push(SheetBodyGeometry({
        id: "wall:" + wall.id,
        wall: wall.id,
        bend: 0,
        outline: wall.outline,
        thickness: thickness,
        allowance: 0,
        error: 0,
        curveError: maximumError,
        maximumAngle: Math.PI
      }));
    }
    final developed = sheet.evaluate(sheet.flat());
    for (bend in sheet.bends()) {
      final maximumAngle = angleFor(bend.id);
      if (!Math.isFinite(maximumAngle) || maximumAngle < 0 || maximumAngle > Math.PI) {
        throw SheetDiagnosis("press.body-resolution",
          "A bend patch budget must be in [0, pi]",
          ["bend:" + bend.id]);
      }
      final length = developed.bend(bend.id).allowance;
      var count = 1;
      var error = patchError(length, thickness, maximumAngle, count);
      while (error > maximumError / 2) {
        count *= 2;
        if (count > 1000000) {
          throw SheetDiagnosis("press.body-resolution",
            "Rigid bend exceeds the one-million-patch budget",
            ["bend:" + bend.id]);
        }
        error = patchError(length, thickness, maximumAngle, count);
      }
      final regions = bend.materialRegions(length);
      final width = bend.edgeA.span.length();
      var area = 0.0;
      var expected = 0.0;
      for (region in regions) expected += region.area();
      for (i in 0...count) {
        final left = length * i / count;
        final right = length * (i + 1) / count;
        final clip = WallOutline.polygon([
          Vec2(left, 0),
          Vec2(right, 0),
          Vec2(right, width),
          Vec2(left, width)
        ]);
        for (region in regions) {
          for (patch in OutlineBoolean.intersection(region,
            clip,
            "body-strip:" + bend.id + ":" + i)) {
            area += patch.area();
            result.push(SheetBodyGeometry({
              id: "bend:" + bend.id + ":patch:" + result.length,
              wall: 0,
              bend: bend.id,
              outline: patch,
              thickness: thickness,
              allowance: length,
              error: error,
              curveError: maximumError / 2,
              maximumAngle: maximumAngle,
              slice: i
            }));
          }
        }
      }
      if (Math.abs(area - expected) > Math.max(1e-8, expected * 1e-9)) {
        throw SheetDiagnosis("press.body-area",
          "Rigid patches must conserve all developed bend material",
          ["bend:" + bend.id]);
      }
    }
    return result;
  }
  static function patchError(length:Float, thickness:Float, angle:Float, count:Int):Float return (length
    * angle + thickness * angle * angle) / (4 * count * count) + thickness * angle / (2 * count);
}
