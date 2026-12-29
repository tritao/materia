import materia.cad.sheetmetal.Sheet;
import materia.cad.sheetmetal.SheetBuilder;
import materia.cad.sheetmetal.SheetDemoParts;
import materia.cad.sheetmetal.SheetMaterial;
import materia.cad.sheetmetal.WallEdge;
import materia.cad.sheetmetal.WallOutline;
import materia.cad.sheetmetal.process.ProcessBendRule;
import materia.drawing.dxf.Segment;
import materia.machine.pressbrake.planning.BendOrientation;
import materia.machine.pressbrake.planning.BendRegistration;
import materia.machine.pressbrake.planning.GaugeEdge;
import materia.machine.pressbrake.planning.PressGeometry;
import materia.machine.pressbrake.planning.PressSheetPose;
import materia.machine.process.pressbrake.PressGaugeRoute;
import materia.material.sheetmetal.SheetDiagnosis;
import materia.spatial.Vec2;

/** Gauge settings come from evaluated contacts; mould-line formulas are independent test oracles. */
class BendRegistrationChecks {
  public static function main():Void run();

  static function near(actual:Float, expected:Float, label:String):Void {
    if (!Math.isFinite(actual) || Math.abs(actual - expected) > 1e-8) throw label + ": " + actual + " != " + expected;
  }

  static function diagnosis(code:String, action:() -> Void):Void {
    try {
      action();
    } catch (failure:SheetDiagnosis) {
      if (failure.code == code) return;
      throw failure;
    }
    throw "Expected " + code;
  }

  static function shaped(stock:SheetMaterial, outline:WallOutline):Sheet {
    final part = SheetBuilder(stock);
    final sheet = part.sheet;
    final base = part.wall(WallOutline.rectangle(60, 120));
    final child = part.wall(outline);
    part.bend(base.id, WallEdge(1), child.id, WallEdge(3), Math.PI / 2,
      stock.defaultRadius(Math.PI / 2));
    return sheet;
  }

  public static function run():Void {
    final press = PressBrake(true, null, null, 30);
    final geometry = PressGeometry.of(press);
    final station = press.toolLayout.stations()[0];
    final tooling = station.processTooling();
    final rule = ProcessBendRule(tooling);
    final stock = SheetMaterial("registration-steel", 1.5, {
      kFactors: SheetDemoParts.kFactorsA(),
      process: rule,
      mechanical: {
        uts: 400,
        yield: 250,
        youngs: 205000
      }
    });
    final sheet = SheetDemoParts.p2(stock);
    final bends = sheet.bends();
    final first = bends[0];
    final second = bends[1];
    final forward = BendOrientation(true, false, 0);
    final firstProcess = rule.predict(stock, first.angle, first.edgeA.span.length());
    final initial = PressSheetPose.at(sheet, sheet.flat(), first.id, firstProcess, tooling,
      geometry.station(station.id),
      forward);
    final edge = GaugeEdge(first.wallB, WallEdge(1));
    final registered = BendRegistration.plan(sheet, initial, edge, geometry);
    final expected = 40 - first.radius - stock.thickness + sheet.bendAllowance(first) / 2;
    near(registered.x, expected, "First bend equals mould-line flange distance");
    near(registered.r, 0, "Flat stock rests at the finger datum");
    final contacts = registered.contacts();
    if (contacts.length != 2) throw "Both physical fingers must register";
    near(contacts[0].x, -30, "Left contact comes from actual finger setup");
    near(contacts[1].x, 30, "Right contact comes from actual finger setup");
    final reverse = BendOrientation(true, true, 0);
    final secondProcess = rule.predict(stock, second.angle, second.edgeA.span.length());
    final laterState = sheet.flat().set(first.id, first.angle);
    final laterPose = PressSheetPose.at(sheet, laterState, second.id, secondProcess, tooling,
      geometry.station(station.id), reverse);
    final later = BendRegistration.plan(sheet, laterPose, edge, geometry);
    near(later.x, expected + 20, "Later bend equals first setting plus outside flange difference");
    near(later.r, 40, "Lift follows the folded flange's outside height");
    diagnosis("press.gauge-edge-miss", () -> {
      BendRegistration.plan(sheet, initial, edge, PressGeometry.of(PressBrake()));
    });
    diagnosis("press.gauge-edge-miss", () -> {
      BendRegistration.plan(sheet, initial, GaugeEdge(first.wallA, WallEdge(0)), geometry);
    });
    final wrongEnd = PressSheetPose.at(sheet, sheet.flat(), first.id, firstProcess, tooling,
      geometry.station(station.id),
      reverse);
    diagnosis("press.gauge-travel", () -> {
      BendRegistration.plan(sheet, wrongEnd, edge, geometry);
    });
    final tapered = shaped(stock,
      WallOutline.polygon([Vec2(0, 0), Vec2(40, 0), Vec2(60, 120), Vec2(0, 120)]));
    final taperedBend = tapered.bends()[0];
    final taperedProcess = rule.predict(stock, taperedBend.angle, 120);
    final taperedPose = PressSheetPose.at(tapered, tapered.flat(), taperedBend.id, taperedProcess, tooling,
      geometry.station(station.id), forward);
    diagnosis("press.gauge-incompatible", () -> {
      BendRegistration.plan(tapered, taperedPose, GaugeEdge(taperedBend.wallB, WallEdge(1)),
        geometry);
    });
    final rounded = shaped(stock, WallOutline([
      Segment.line(Vec2(0, 0), Vec2(40, 0)),
      Segment.arc(Vec2(40, 60), 60, -Math.PI / 2, Math.PI),
      Segment.line(Vec2(40, 120), Vec2(0, 120)),
      Segment.line(Vec2(0, 120), Vec2(0, 0))
    ]));
    final roundedBend = rounded.bends()[0];
    final roundedProcess = rule.predict(stock, roundedBend.angle, 120);
    final roundedPose = PressSheetPose.at(rounded, rounded.flat(), roundedBend.id, roundedProcess, tooling,
      geometry.station(station.id), forward);
    final arc = BendRegistration.plan(rounded, roundedPose, GaugeEdge(roundedBend.wallB, WallEdge(1)), geometry);
    near(arc.x, rounded.bendAllowance(roundedBend) / 2 + 40 + Math.sqrt(60 * 60 - 30 * 30),
      "Arc contacts use exact circle intersections");
    near(arc.r, 0, "Arc boundary remains in the stock plane");
    // A downturned hat lip presents face A toward the rear gauge even though the active root faces up.
    final hat = BendingPartPlan(4);
    final formed = hat.sheet.flat();
    for (id in [2, 4]) {
      formed.set(id, hat.sheet.bend(id).angle);
    }
    final installed = PressGeometry.of(hat.press);
    final hatStation = installed.installedTools.stations()[0];
    final setup = materia.machine.pressbrake.planning.BendSetup(installed).plan({
      sheet: hat.sheet,
      state: formed,
      bend: 1,
      station: hatStation,
      orientation: BendOrientation(true, false, -25),
      gaugeEdge: GaugeEdge(3, WallEdge(1)),
      process: materia.cad.sheetmetal.process.AirBending()
    });
    final wall = hat.sheet.wall(3);
    final plane = setup.stroke()[0].wall(3).plane;
    var rear = Math.NEGATIVE_INFINITY;
    for (loop in wall.outline.loops()) {
      for (curve in loop) {
        for (point in curve.extrema()) {
          for (z in [0.0, -hat.sheet.thickness()])
            rear = Math.max(rear, plane.toWorld(materia.cad.modeling.Vector(point.x, point.y, z)).y);
        }
      }
    }
    for (point in setup.registration.contacts()) near(point.y, rear, "Formed lip registers its rear exposed face");
    final query = materia.machine.pressbrake.planning.PressStrokeCollision(installed,
      materia.machine.pressbrake.planning.CoalPrismQuery());
    switch query.query(hat.sheet, setup, materia.machine.pressbrake.planning.BackgaugeStroke(setup.registration, 20)) {
      case Clear:
      case failure: throw 'Formed-lip registration must clear the full finger withdrawal and stroke: $failure';
    }
    final step:materia.project.SceneArtifact.SceneArtifactPressBrakeStep = {
      station: setup.station,
      gaugeXmm: setup.registration.x,
      gaugeRmm: setup.registration.r,
      clampTravelMm: installed.station(setup.station).ramTravel(-hat.sheet.thickness()),
      depthTravelMm: setup.ramTravel,
      withdrawalMm: 20
    };
    final record = materia.machine.pressbrake.PressBrakeControlRecord.of(hat.press, "", "press", [step],
      PressBrakeControlSettings.reference());
    if (record.gaugeClearanceRmm == null) throw "Lowered gauge registration needs its assembly clearance datum";
    final route = PressGaugeRoute.registration(0, 0, step, record.gaugeClearanceRmm);
    var x = 0.0;
    var r = 0.0;
    final samples:Array<Map<String, Float>> = [];
    for (point in route) {
      for (fraction in [0.0, 0.25, 0.5, 0.75, 1.0]) {
        samples.push([
          "X" => x + (point.x - x) * fraction,
          "R" => r + (point.r - r) * fraction,
          "depth" => setup.ramTravel
        ]);
      }
      x = point.x;
      r = point.r;
    }
    materia.machine.assembly.AssemblyIntegrity.check(hat.press, {floorZ: 0, sweepStates: samples}).require();
    trace("Press backgauge registration checks passed");
  }
}
