package materia.machine.pressbrake.planning;

import materia.cad.modeling.Vector;
import materia.cad.sheetmetal.BendSeam;
import materia.cad.sheetmetal.FlangeDepth;
import materia.cad.sheetmetal.Sheet;
import materia.cad.sheetmetal.SheetBounds;
import materia.cad.sheetmetal.SheetState;
import materia.cad.sheetmetal.process.BendProcess;
import materia.machine.pressbrake.ToolRow;
import materia.machine.pressbrake.ToolStation;
import materia.material.sheetmetal.SheetDiagnosis;

/** Single-bend setup specification against one installed press station. */
typedef BendSetupRequest = {
  sheet:Sheet,
  state:SheetState,
  bend:Int,
  station:ToolStation,
  orientation:BendOrientation,
  gaugeEdge:GaugeEdge,
  process:BendProcess,
  ?lot:String,
  ?samples:Int
}

/** Single-bend manufacturing checks share the evaluated geometry used by sequence search. */
class BendSetup {
  public function new(public final press:PressGeometry) {}

  /** Plan against one installed station. The sequence collision query consumes the resulting stroke poses. */
  public function plan(request:BendSetupRequest):BendSetupResult {
    final sheet = request.sheet;
    final state = request.state;
    final bend = request.bend;
    final station = request.station;
    final orientation = request.orientation;
    final gaugeEdge = request.gaugeEdge;
    final process = request.process;
    final lot = request.lot;
    final samples = request.samples ?? 36;
    if (samples < 1 || samples > 3600) {
      throw SheetDiagnosis("press.stroke-samples",
        "Stroke sampling needs between 1 and 3600 intervals");
    }
    if (station != press.installedStation(station.id)) {
      throw SheetDiagnosis("press.station-not-installed",
        "Setup requires the installed tool station, not a different specification with its identity",
        [station.id]);
    }
    sheet.evaluate(state);
    final record = sheet.bend(bend);
    if (state.angle(bend) != 0) {
      throw SheetDiagnosis("press.bend-state",
        "The active bend must be flat before its stroke",
        ["bend:" + bend]);
    }
    final contact = press.station(station.id);
    final tooling = station.processTooling();
    final prediction = process.predict(sheet.material, tooling, record.angle, record.edgeA.span.length(), lot);
    if (!Math.isFinite(prediction.force) || prediction.force <= 0 || !Math.isFinite(prediction.minimumFlange)
      || prediction.minimumFlange <= 0
      || !Math.isFinite(prediction.depth)) {
      throw SheetDiagnosis("press.process-range",
        "Process force, depth and flange minimum must be finite physical values",
        ["bend:" + bend]);
    }
    if (prediction.force * 1000 > press.capacityN) {
      throw SheetDiagnosis("press.tonnage",
        "Bend " + bend + " needs " + prediction.force + " kN, above frame capacity " + press.capacityN / 1000 + " kN",
        ["bend:" + bend, station.id]);
    }
    for (side in 0...2) {
      final wall = sheet.wall(side == 0 ? record.wallA : record.wallB);
      final attachment = side == 0 ? record.edgeA : record.edgeB;
      final leg = FlangeDepth.minimum(wall.outline, attachment);
      if (leg < prediction.minimumFlange - 1e-8) {
        throw SheetDiagnosis("press.short-flange",
          "Wall " + wall.id + " at bend "
          + bend + " has " + leg + " mm straight flange, below " + prediction.minimumFlange + " mm at " + station.id,
          ["wall:" + wall.id, "bend:" + bend, station.id]);
      }
    }
    final initial = PressSheetPose.at(sheet, state, bend, prediction, tooling, contact, orientation);
    final zone = initial.evaluation.bend(bend);
    for (interval in BendSeam.intervals(sheet.wall(record.wallA).outline, record.edgeA.span, true)) {
      final first = initial.placement.plane.toWorld(zone.point(0.5, interval.first * zone.width));
      final last = initial.placement.plane.toWorld(zone.point(0.5, interval.last * zone.width));
      final low = Math.min(first.x, last.x);
      final high = Math.max(first.x, last.x);
      if (low < -press.bedLength / 2 - 1e-8 || high > press.bedLength / 2 + 1e-8 || !covered(station.punches,
        station.offset - press.bedLength / 2,
        low,
        high) || !covered(station.dies,
        station.offset - press.bedLength / 2,
        low,
        high)) {
        throw SheetDiagnosis("press.tool-support",
          "Installed punch and die do not support the material-bearing bend interval",
          ["bend:" + bend, station.id]);
      }
    }
    final registration = BendRegistration.plan(sheet, initial, gaugeEdge, press);
    final stroke:Array<PressSheetPose> = [];
    final bounds = SheetBounds();
    final finalTravel = contact.ramTravel(prediction.depth);
    for (i in 0...(samples + 1)) {
      final sampleState = SheetState();
      for (id in state.ids()) {
        sampleState.set(id, id == bend ? prediction.loadedAngle * (i / samples) : state.angle(id));
      }
      final pose = PressSheetPose.at(sheet, sampleState, bend, prediction, tooling, contact, orientation);
      final travel = contact.ramTravel(pose.depth);
      if (travel < press.ramTravel.lower - 1e-8
        || travel > press.ramTravel.upper + 1e-8) {
        throw SheetDiagnosis("press.ram-travel",
          "Stroke sample needs ram travel " + travel + " mm outside nominal travel",
          ["bend:" + bend, station.id]);
      }
      stroke.push(pose);
      final source = pose.evaluation.bounds();
      for (x in [source.minX, source.maxX]) {
        for (y in [source.minY,
          source.maxY]) {
          for (z in [source.minZ, source.maxZ]) {
            bounds.include(pose.placement.plane.toWorld(Vector(x,
              y,
              z)));
          }
        }
      }
    }
    return BendSetupResult({
      bend: bend,
      station: station.id,
      orientation: orientation,
      gaugeEdge: gaugeEdge,
      registration: registration,
      process: prediction,
      ramTravel: finalTravel,
      sampledSwing: PressEnvelope(bounds.minX, bounds.minY, bounds.minZ, bounds.maxX, bounds.maxY, bounds.maxZ),
      stroke: stroke
    });
  }
  static function covered(row:ToolRow, offset:Float, low:Float, high:Float):Bool {
    var cursor = low;
    for (piece in row.placements(offset)) {
      if (piece.end < cursor - 1e-8) continue;
      if (piece.start > cursor + 1e-8) return false;
      cursor = Math.max(cursor, piece.end);
      if (cursor >= high - 1e-8) return true;
    }
    return false;
  }
}
