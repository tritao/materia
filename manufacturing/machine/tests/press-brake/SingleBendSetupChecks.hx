import materia.cad.sheetmetal.Sheet;
import materia.cad.sheetmetal.SheetBuilder;
import materia.cad.sheetmetal.SheetDemoParts;
import materia.cad.sheetmetal.SheetMaterial;
import materia.cad.sheetmetal.WallEdge;
import materia.cad.sheetmetal.WallOutline;
import materia.cad.sheetmetal.process.AirBending;
import materia.cad.sheetmetal.process.CalibrationEntry;
import materia.cad.sheetmetal.process.CalibrationTable;
import materia.cad.sheetmetal.process.ProcessBendRule;
import materia.machine.pressbrake.planning.BackgaugeStroke;
import materia.machine.pressbrake.planning.BendOrientation;
import materia.machine.pressbrake.planning.BendSetup;
import materia.machine.pressbrake.planning.CoalPrismQuery;
import materia.machine.pressbrake.planning.GaugeEdge;
import materia.machine.pressbrake.planning.PressGeometry;
import materia.machine.pressbrake.planning.PressStrokeCollision;
import materia.material.sheetmetal.SheetDiagnosis;

/** Whole single-bend setup acceptance and named manufacturing refusals. */
class SingleBendSetupChecks {
  public static function main():Void run();
  static function near(actual:Float, expected:Float, label:String):Void {
    if (!Math.isFinite(actual) || Math.abs(actual - expected) > 1e-8) throw label + ": " + actual + " != " + expected;
  }
  static function diagnosis(code:String, action:() -> Void):SheetDiagnosis {
    try {
      action();
    } catch (failure:SheetDiagnosis) {
      if (failure.code == code) return failure;
      throw failure;
    }
    throw "Expected " + code;
  }
  static function fixture(stock:SheetMaterial, leg:Float, width:Float):Sheet {
    final part = SheetBuilder(stock);
    final sheet = part.sheet;
    final root = part.wall(WallOutline.rectangle(60, width));
    part.flange(root, 1, leg, Math.PI / 2, stock.defaultRadius(Math.PI / 2));
    return sheet;
  }
  public static function run():Void {
    final press = PressBrake(true, null, null, 30);
    final geometry = PressGeometry.of(press);
    final station = press.toolLayout.stations()[0];
    final tooling = station.processTooling();
    final stock = SheetMaterial("setup-steel",
      1.5,
      {
        kFactors: SheetDemoParts.kFactorsA(),
        process: ProcessBendRule(tooling),
        mechanical: {uts: 400, yield: 250, youngs: 205000}
      });
    final planner = BendSetup(geometry);
    final process = AirBending();
    final sheet = SheetDemoParts.p2(stock);
    final bend = sheet.bends()[0];
    final state = sheet.flat();
    final orientation = BendOrientation(true, false, -10);
    final edge = GaugeEdge(bend.wallB, WallEdge(1));
    final result = planner.plan({
      sheet: sheet,
      state: state,
      bend: bend.id,
      station: station,
      orientation: orientation,
      gaugeEdge: edge,
      process: process
    });
    final collision = PressStrokeCollision(geometry, CoalPrismQuery());
    final unretracted = diagnosis("press.collision", () -> {
      collision.check(sheet, result);
    });
    if (!unretracted.elements.contains("machine:fingerLeft"))
      throw "Unretracted backgauge collision must name the physical finger";
    final withdrawal = BackgaugeStroke(result.registration, 20);
    collision.check(sheet, result, withdrawal);
    near(withdrawal.strokeX, result.registration.x + 20, "Withdrawal is an explicit X motion");
    final withdrawalSamples = withdrawal.withdrawal();
    near(withdrawalSamples[0], result.registration.x, "Withdrawal starts at registered stock");
    near(withdrawalSamples[20], withdrawal.strokeX, "Withdrawal reaches its held stroke coordinate");
    diagnosis("press.collision-travel", () -> {
      collision.check(sheet, result, BackgaugeStroke(result.registration, 500));
    });
    diagnosis("press.gauge-retract", () -> {
      BackgaugeStroke(result.registration, -1);
    });
    final expected = process.predict(stock, tooling, bend.angle, 120);
    near(result.registration.x,
      40 - bend.radius - stock.thickness + sheet.bendAllowance(bend) / 2,
      "Complete setup mould-line distance");
    near(result.registration.r, 0, "Complete setup flat R datum");
    near(result.process.depth, expected.depth, "Setup uses process depth");
    near(result.process.force, expected.force, "Setup uses process force in kN");
    near(result.ramTravel, 80 + expected.depth, "Ram travel includes physical open gap");
    if (result.stroke().length != 37) throw "Setup must sample both stroke endpoints";
    near(state.angle(bend.id), 0, "Planning does not mutate caller state");
    near(result.stroke()[36].evaluation.bend(bend.id).angle,
      expected.loadedAngle,
      "Last sample reaches exact loaded angle");
    final second = sheet.bends()[1];
    final later = planner.plan({
      sheet: sheet,
      state: sheet.flat().set(bend.id, bend.angle),
      bend: second.id,
      station: station,
      orientation: BendOrientation(true, true, -10),
      gaugeEdge: edge,
      process: process
    });
    near(later.registration.x, result.registration.x + 20, "Complete later setup follows flange difference");
    near(later.registration.r, 40, "Complete later setup lifts to the folded edge");
    for (pose in result.stroke()) {
      final zone = pose.evaluation.bend(bend.id);
      for (fraction in [0.0, 0.5, 1.0]) {
        for (along in [0.0, zone.width]) {
          for (depth in [0.0, stock.thickness]) {
            final point = pose.placement.plane.toWorld(zone.point(fraction, along, depth));
            final envelope = result.sampledSwing;
            if (point.x < envelope.minX - 1e-8 || point.x > envelope.maxX + 1e-8
              || point.y < envelope.minY - 1e-8 || point.y > envelope.maxY + 1e-8 || point.z < envelope.minZ - 1e-8
              || point.z > envelope.maxZ + 1e-8) {
              throw "Sampled swing loses a physical bend point";
            }
          }
        }
      }
    }
    final long = fixture(stock, 40, 5000);
    final longBend = long.bends()[0];
    diagnosis("press.tonnage", () -> {
      planner.plan({
        sheet: long,
        state: long.flat(),
        bend: longBend.id,
        station: station,
        orientation: orientation,
        gaugeEdge: GaugeEdge(longBend.wallB, WallEdge(1)),
        process: process
      });
    });
    final short = fixture(stock, 4, 100);
    final shortBend = short.bends()[0];
    final refusal = diagnosis("press.short-flange", () -> {
      planner.plan({
        sheet: short,
        state: short.flat(),
        bend: shortBend.id,
        station: station,
        orientation: orientation,
        gaugeEdge: GaugeEdge(shortBend.wallB, WallEdge(1)),
        process: process
      });
    });
    if (!refusal.elements.contains("wall:" + shortBend.wallB))
      throw "Short flange diagnosis must name the failing wall";
    final wide = fixture(stock, 40, 200);
    final wideBend = wide.bends()[0];
    diagnosis("press.tool-support", () -> {
      planner.plan({
        sheet: wide,
        state: wide.flat(),
        bend: wideBend.id,
        station: station,
        orientation: orientation,
        gaugeEdge: GaugeEdge(wideBend.wallB, WallEdge(1)),
        process: process
      });
    });
    final calibration = CalibrationTable([CalibrationEntry({
      lot: "depth-lot",
      thickness: 1.5,
      punchId: tooling.punchId,
      dieId: tooling.dieId,
      firstAngle: 1,
      lastAngle: 2,
      depthOffset: 25,
      innerRadius: 2
    })]);
    final deepStock = SheetMaterial("depth-stock",
      1.5,
      {
        kFactors: SheetDemoParts.kFactorsA(),
        process: ProcessBendRule(tooling, calibration, "depth-lot"),
        mechanical: stock.mechanical
      });
    final deep = fixture(deepStock, 40, 100);
    final deepBend = deep.bends()[0];
    diagnosis("press.ram-travel", () -> {
      planner.plan({
        sheet: deep,
        state: deep.flat(),
        bend: deepBend.id,
        station: station,
        orientation: orientation,
        gaugeEdge: GaugeEdge(deepBend.wallB, WallEdge(1)),
        process: AirBending(calibration),
        lot: "depth-lot"
      });
    });
    diagnosis("press.bend-state", () -> {
      planner.plan({
        sheet: sheet,
        state: state.set(bend.id, bend.angle),
        bend: bend.id,
        station: station,
        orientation: orientation,
        gaugeEdge: edge,
        process: process
      });
    });
    trace("Single bend setup checks passed");
  }
}
