package materia.machine.pressbrake.planning;

import materia.cad.modeling.Location;
import materia.cad.modeling.Plane;
import materia.cad.modeling.Vector;
import materia.cad.sheetmetal.Sheet;
import materia.cad.sheetmetal.SheetEvaluation;
import materia.cad.sheetmetal.SheetState;
import materia.cad.sheetmetal.process.BendProcessResult;
import materia.cad.sheetmetal.process.ProcessTooling;
import materia.material.sheetmetal.SheetDiagnosis;

private typedef PressBendContext = {
  final tooling:ProcessTooling;
  final station:PressStationGeometry;
  final orientation:BendOrientation;
}

/** Native-free sheet placement at one air-bending stroke sample. */
class PressSheetPose {
  function new(public final evaluation:SheetEvaluation, public final placement:Location, public final depth:Float) {}
  public function wall(id:Int):Location return placement.compose(evaluation.wall(id));

  /** Unloading changes the material state while the existing root stays where the press held it. */
  public function withStateAtRoot(sheet:Sheet, state:SheetState):PressSheetPose {
    final released = sheet.evaluate(state);
    final root = sheet.walls()[0].id;
    return PressSheetPose(released, wall(root).compose(released.wall(root).inverse()), depth);
  }

  final bendSections:Map<Int, Null<Array<materia.cad.sheetmetal.WallOutline>>> = [];

  /**
   * Exact sections of uncut bend `record` with its axis on canonical X (`canonical` maps the press frame there),
   * through the bend's full width; computed once per pose and bend. Null when the axis does not align.
   */
  public function canonicalBendSections(record:materia.cad.sheetmetal.Bend,
      canonical:Location):Null<Array<materia.cad.sheetmetal.WallOutline>> {
    if (bendSections.exists(record.id)) return bendSections.get(record.id);
    final zone = evaluation.bend(record.id);
    final sections = PressBendSection.of(record, zone, canonical, 0, zone.width);
    bendSections.set(record.id, sections);
    return sections;
  }

  /** Conserve the developed strip while keeping its concave midpoint under the punch. */
  public static function at(sheet:Sheet,
      state:SheetState,
      bend:Int,
      process:BendProcessResult,
      tooling:ProcessTooling,
      station:PressStationGeometry,
      orientation:BendOrientation):PressSheetPose {
    final target = sheet.bend(bend).angle;
    if (!Math.isFinite(process.loadedAngle)
      || Math.abs(process.loadedAngle) >= Math.PI) {
      throw SheetDiagnosis("press.stroke-angle",
        "Air-bending placement needs a loaded angle below 180 degrees",
        ["bend:" + bend]);
    }
    if ((target > 0) != orientation.faceAUp) {
      throw SheetDiagnosis("press.bend-face",
        "The bend's concave face must face the punch",
        ["bend:" + bend]);
    }
    sheet.checkStroke(bend, process);
    final angle = state.angle(bend);
    if (angle * process.loadedAngle < 0 || Math.abs(angle) > Math.abs(process.loadedAngle)) {
      throw SheetDiagnosis("press.stroke-state",
        "The active bend must lie between flat and its loaded angle",
        ["bend:" + bend]);
    }
    return fromEvaluation(sheet,
      sheet.evaluate(state),
      bend,
      {tooling: tooling, station: station, orientation: orientation},
      process.depthOffset,
      process.loadedAngle);
  }

  /** Actual stock contact geometry is independent of a planner's learned depth correction. */
  public static function manufactured(sheet:Sheet,
      state:SheetState,
      bend:Int,
      tooling:ProcessTooling,
      station:PressStationGeometry,
      orientation:BendOrientation):PressSheetPose {
    if ((sheet.bend(bend).angle > 0) != orientation.faceAUp) {
      throw SheetDiagnosis("press.bend-face",
        "The bend's concave face must face the punch",
        ["bend:" + bend]);
    }
    return fromEvaluation(sheet, sheet.evaluate(state), bend,
      {tooling: tooling, station: station, orientation: orientation}, 0, 1);
  }

  static function fromEvaluation(sheet:Sheet,
      evaluation:SheetEvaluation,
      bend:Int,
      context:PressBendContext,
      depthOffset:Float,
      loadedAngle:Float):PressSheetPose {
    final tooling = context.tooling;
    final station = context.station;
    final orientation = context.orientation;
    final zone = evaluation.bend(bend);
    final halfAngle = zone.angle / 2;
    if (Math.abs(zone.angle) >= Math.PI) {
      throw SheetDiagnosis("press.stroke-angle",
        "Air-bending placement needs an angle below 180 degrees",
        ["bend:" + bend]);
    }
    final upperDepth = orientation.faceAUp ? 0.0 : sheet.thickness();
    final source = Location(Plane(zone.point(0.5, zone.width / 2, upperDepth),
      zone.frame.direction(Vector(Math.cos(halfAngle), 0, Math.sin(halfAngle))),
      zone.frame.direction(Vector(-Math.sin(halfAngle), 0, Math.cos(halfAngle)))));
    var depth = -sheet.thickness();
    if (zone.angle != 0) {
      final beta = Math.abs(zone.angle) / 2;
      final radius = zone.curvedInnerRadius();
      if ((tooling.vWidth / 2 - (radius + sheet.thickness() + tooling.shoulderRadius) * Math.sin(beta)) / Math.cos(beta)
        <= 0) {
        throw SheetDiagnosis("press.tool-contact",
          "The curved strip consumes the straight die-contact legs",
          ["bend:" + bend]);
      }
      final loss = 2 * Math.sin(beta / 2) * Math.sin(beta / 2);
      // Stable three-circle contact construction, including the large-radius near-flat limit.
      depth = (-sheet.thickness()
        + tooling.vWidth / 2 * Math.sin(beta) - (radius + tooling.shoulderRadius) * loss) / Math.cos(beta);
      // Measured depth correction is interpolated from first contact to the loaded endpoint.
      depth += depthOffset * Math.abs(zone.angle / loadedAngle);
    }
    if (!Math.isFinite(depth)) {
      throw SheetDiagnosis("press.stroke-depth",
        "Stroke contact depth exceeds the finite range",
        ["bend:" + bend]);
    }
    final destination =
      Location(Plane(Vector(orientation.bedCenter, station.punchLineY, station.dieTopHeight - depth),
      Vector(0, orientation.reverse ? -1 : 1, 0),
      Vector(0, 0, orientation.faceAUp ? 1 : -1)));
    return PressSheetPose(evaluation, destination.compose(source.inverse()), depth);
  }
}
