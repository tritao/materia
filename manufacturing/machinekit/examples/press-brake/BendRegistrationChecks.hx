import cadkit.sheetmetal.Segment;
import cadkit.sheetmetal.Sheet;
import cadkit.sheetmetal.SheetBuilder;
import cadkit.sheetmetal.SheetDemoParts;
import cadkit.sheetmetal.SheetMaterial;
import cadkit.sheetmetal.WallEdge;
import cadkit.sheetmetal.WallOutline;
import cadkit.sheetmetal.process.ProcessBendRule;
import machinekit.pressbrake.planning.BendOrientation;
import machinekit.pressbrake.planning.BendRegistration;
import machinekit.pressbrake.planning.GaugeEdge;
import machinekit.pressbrake.planning.PressGeometry;
import machinekit.pressbrake.planning.PressSheetPose;
import machinekit.process.pressbrake.PressGaugeRoute;
import materialkit.sheetmetal.SheetDiagnosis;
import spatialkit.Vec2;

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
    var part = new SheetBuilder(stock), sheet = part.sheet;
    var base = part.wall(WallOutline.rectangle(60, 120));
    var child = part.wall(outline);
    part.bend(base.id, new WallEdge(1), child.id, new WallEdge(3), Math.PI / 2,
      stock.defaultRadius(Math.PI / 2));
    return sheet;
  }

  public static function run():Void {
    var press = new PressBrake(true, null, null, 30);
    var geometry = PressGeometry.of(press), station = press.toolLayout.stations()[0];
    var tooling = station.processTooling(), rule = new ProcessBendRule(tooling);
    var stock = new SheetMaterial("registration-steel", 1.5, SheetDemoParts.kFactorsA(), rule, {
      uts: 400,
      yield: 250,
      youngs: 205000
    });
    var sheet = SheetDemoParts.p2(stock), bends = sheet.bends();
    var first = bends[0], second = bends[1];
    var forward = new BendOrientation(true, false, 0);
    var firstProcess = rule.predict(stock, first.angle, first.edgeA.span.length());
    var initial = PressSheetPose.at(sheet, sheet.flat(), first.id, firstProcess, tooling, geometry.station(station.id),
      forward);
    var edge = new GaugeEdge(first.wallB, new WallEdge(1));
    var registered = BendRegistration.plan(sheet, initial, edge, geometry);
    var expected = 40 - first.radius - stock.thickness + sheet.bendAllowance(first) / 2;
    near(registered.x, expected, "First bend equals mould-line flange distance");
    near(registered.r, 0, "Flat stock rests at the finger datum");
    var contacts = registered.contacts();
    if (contacts.length != 2) throw "Both physical fingers must register";
    near(contacts[0].x, -30, "Left contact comes from actual finger setup");
    near(contacts[1].x, 30, "Right contact comes from actual finger setup");
    var reverse = new BendOrientation(true, true, 0);
    var secondProcess = rule.predict(stock, second.angle, second.edgeA.span.length());
    var laterState = sheet.flat().set(first.id, first.angle);
    var laterPose = PressSheetPose.at(sheet, laterState, second.id, secondProcess, tooling,
      geometry.station(station.id), reverse);
    var later = BendRegistration.plan(sheet, laterPose, edge, geometry);
    near(later.x, expected + 20, "Later bend equals first setting plus outside flange difference");
    near(later.r, 40, "Lift follows the folded flange's outside height");
    diagnosis("press.gauge-edge-miss", () -> {
      BendRegistration.plan(sheet, initial, edge, PressGeometry.of(new PressBrake()));
    });
    diagnosis("press.gauge-edge-miss", () -> {
      BendRegistration.plan(sheet, initial, new GaugeEdge(first.wallA, new WallEdge(0)), geometry);
    });
    var wrongEnd = PressSheetPose.at(sheet, sheet.flat(), first.id, firstProcess, tooling, geometry.station(station.id),
      reverse);
    diagnosis("press.gauge-travel", () -> {
      BendRegistration.plan(sheet, wrongEnd, edge, geometry);
    });
    var tapered = shaped(stock,
      WallOutline.polygon([new Vec2(0, 0), new Vec2(40, 0), new Vec2(60, 120), new Vec2(0, 120)]));
    var taperedBend = tapered.bends()[0];
    var taperedProcess = rule.predict(stock, taperedBend.angle, 120);
    var taperedPose = PressSheetPose.at(tapered, tapered.flat(), taperedBend.id, taperedProcess, tooling,
      geometry.station(station.id), forward);
    diagnosis("press.gauge-incompatible", () -> {
      BendRegistration.plan(tapered, taperedPose, new GaugeEdge(taperedBend.wallB, new WallEdge(1)),
        geometry);
    });
    var rounded = shaped(stock, new WallOutline([
      Segment.line(new Vec2(0, 0), new Vec2(40, 0)),
      Segment.arc(new Vec2(40, 60), 60, -Math.PI / 2, Math.PI),
      Segment.line(new Vec2(40, 120), new Vec2(0, 120)),
      Segment.line(new Vec2(0, 120), new Vec2(0, 0))
    ]));
    var roundedBend = rounded.bends()[0], roundedProcess = rule.predict(stock, roundedBend.angle, 120);
    var roundedPose = PressSheetPose.at(rounded, rounded.flat(), roundedBend.id, roundedProcess, tooling,
      geometry.station(station.id), forward);
    var arc = BendRegistration.plan(rounded, roundedPose, new GaugeEdge(roundedBend.wallB, new WallEdge(1)), geometry);
    near(arc.x, rounded.bendAllowance(roundedBend) / 2 + 40 + Math.sqrt(60 * 60 - 30 * 30),
      "Arc contacts use exact circle intersections");
    near(arc.r, 0, "Arc boundary remains in the stock plane");
    // A downturned hat lip presents face A toward the rear gauge even though the active root faces up.
    var hat = new BendingPartPlan(4), formed = hat.sheet.flat();
    for (id in [2, 4]) {
      formed.set(id, hat.sheet.bend(id).angle);
    }
    var installed = PressGeometry.of(hat.press), hatStation = installed.installedTools.stations()[0];
    var setup = new machinekit.pressbrake.planning.BendSetup(installed).plan(hat.sheet, formed, 1, hatStation,
      new BendOrientation(true, false, -25), new GaugeEdge(3, new WallEdge(1)),
      new cadkit.sheetmetal.process.AirBending());
    var wall = hat.sheet.wall(3), plane = setup.stroke()[0].wall(3).plane;
    var rear = Math.NEGATIVE_INFINITY;
    for (loop in wall.outline.loops()) {
      for (curve in loop) {
        for (point in curve.extrema()) {
          for (z in [0.0, -hat.sheet.thickness()])
            rear = Math.max(rear, plane.toWorld(new cadkit.modeling.Vector(point.x, point.y, z)).y);
        }
      }
    }
    for (point in setup.registration.contacts()) near(point.y, rear, "Formed lip registers its rear exposed face");
    var query = new machinekit.pressbrake.planning.PressStrokeCollision(installed,
      new machinekit.pressbrake.planning.CoalPrismQuery());
    switch query.query(hat.sheet, setup, new machinekit.pressbrake.planning.BackgaugeStroke(setup.registration, 20)) {
      case Clear:
      case failure: throw 'Formed-lip registration must clear the full finger withdrawal and stroke: $failure';
    }
    var step:materia.project.SceneArtifact.SceneArtifactPressBrakeStep = {
      station: setup.station,
      gaugeXmm: setup.registration.x,
      gaugeRmm: setup.registration.r,
      clampTravelMm: installed.station(setup.station).ramTravel(-hat.sheet.thickness()),
      depthTravelMm: setup.ramTravel,
      withdrawalMm: 20
    };
    var record = machinekit.pressbrake.PressBrakeControlRecord.of(hat.press, "", "press", [step],
      PressBrakeControlSettings.reference());
    if (record.gaugeClearanceRmm == null) throw "Lowered gauge registration needs its assembly clearance datum";
    var route = PressGaugeRoute.registration(0, 0, step, record.gaugeClearanceRmm);
    var x = 0.0, r = 0.0, samples:Array<Map<String, Float>> = [];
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
    machinekit.assembly.AssemblyIntegrity.check(hat.press, {floorZ: 0, sweepStates: samples}).require();
    trace("Press backgauge registration checks passed");
  }
}
