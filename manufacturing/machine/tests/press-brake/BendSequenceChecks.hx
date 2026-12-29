import materia.cad.sheetmetal.Sheet;
import materia.cad.sheetmetal.SheetDemoParts;
import materia.cad.sheetmetal.SheetMaterial;
import materia.cad.sheetmetal.process.AirBending;
import materia.cad.sheetmetal.process.ProcessBendRule;
import materia.machine.fluid.CylinderPhaseSpeeds;
import materia.machine.pressbrake.PunchKind;
import materia.machine.pressbrake.ToolLayout;
import materia.machine.pressbrake.ToolRow;
import materia.machine.pressbrake.ToolSegment;
import materia.machine.pressbrake.ToolStation;
import materia.machine.pressbrake.ToolingCatalogue;
import materia.machine.pressbrake.planning.BendPreparation;
import materia.machine.pressbrake.planning.BendProgram;
import materia.machine.pressbrake.planning.BendProgramStep;
import materia.machine.pressbrake.planning.BendSequencer;
import materia.machine.pressbrake.planning.BendTimeModel;
import materia.machine.pressbrake.planning.CoalPrismQuery;
import materia.machine.pressbrake.planning.GeometricGripCheck;
import materia.machine.pressbrake.planning.GripperBox;
import materia.machine.pressbrake.planning.PressGeometry;
import materia.machine.pressbrake.planning.SheetGrip;
import materia.material.sheetmetal.SheetDiagnosis;

/** Check sequence programs against process-compatible acceptance parts. */
class BendSequenceChecks {
  /** Acceptance parts P1-P5; each plans independently, so a test suite can run them as separate groups. */
  public static inline final PARTS:Int = 5;

  public static function main():Void run();

  public static function run():Void {
    checkTimeBounds();
    for (part in 0...PARTS) runPart(part);
  }

  public static function runPart(part:Int):Void {
    final press = PressBrake(true, null, null, 30);
    final geometry = PressGeometry.of(press);
    final prisms = CoalPrismQuery();
    final tooling = press.toolLayout.stations()[0].processTooling();
    final stock = SheetMaterial("sequence-steel", 1.5, {
      kFactors: SheetDemoParts.kFactorsA(),
      process: ProcessBendRule(tooling),
      mechanical: {
        uts: 400,
        yield: 250,
        youngs: 205000
      }
    });
    var grips = GeometricGripCheck(geometry, GripperBox(10, 10, 15), prisms);
    var timing = BendTimeModel(press.phaseSpeeds, {
      handlingSec: 1,
      flipSec: 3,
      turnSec: 1,
      regripSec: 4,
      stationSec: 2,
      transferSpeed: 200,
      gaugeSpeed: 100,
      dwellSec: 0.3
    });
    var planner = BendSequencer(geometry, AirBending(), timing, grips, prisms);
    final sheet = switch part {
      case 0: SheetDemoParts.p1(stock);
      case 1: SheetDemoParts.p2(stock);
      case 2: SheetDemoParts.p3(stock);
      case 3: SheetDemoParts.p4(stock);
      case _: SheetDemoParts.p5(stock);
    };
    final label = "P" + (part + 1);
    var activePress = press;
    if (part >= 2) {
      final raised = ToolingCatalogue.raisedV12();
      final punch = part == 3 ? ToolingCatalogue.gooseneck() : ToolingCatalogue.straight();
      final punchRow = part == 4 ? ToolRow([
        ToolSegment(Punch(punch), 20),
        ToolSegment(Punch(punch), 50),
        ToolSegment(Punch(punch), 40),
        ToolSegment(Punch(punch), 50),
        ToolSegment(Punch(punch), 20)
      ], [
        20,
        0,
        0,
        20
      ])
        : ToolRow([ToolSegment(Punch(punch), 100), ToolSegment(Punch(punch), 50)], [0]);
      final dieRow = part == 4 ? ToolRow([
        ToolSegment(SingleV(raised), 20),
        ToolSegment(SingleV(raised), 100),
        ToolSegment(SingleV(raised), 40),
        ToolSegment(SingleV(raised), 20)
      ], [
        20,
        0,
        20
      ]) : ToolRow([ToolSegment(SingleV(raised), 200)], []);
      final layout = ToolLayout(1600, [
        ToolStation(if (part == 3) "gooseneck-V12" else if (part == 4) "gapped-V12" else "raised-V12", punchRow, dieRow,
          part == 4 ? 690 : 700)
      ]);
      final elevated = PressBrake(true, layout, null, 30);
      final derived = PressGeometry.of(elevated);
      activePress = elevated;
      grips = GeometricGripCheck(derived, GripperBox(10, 10, 15), prisms);
      timing = BendTimeModel(elevated.phaseSpeeds, {
        handlingSec: 1,
        flipSec: 3,
        turnSec: 1,
        regripSec: 4,
        stationSec: 2,
        transferSpeed: 200,
        gaugeSpeed: 100,
        dwellSec: 0.3
      });
      planner = BendSequencer(derived, AirBending(), timing, grips, prisms);
    }
    trace("Planning " + label + " with " + grips.candidates(sheet).length + " grip candidates");
    switch planner.plan(sheet, grips.candidates(sheet), 20, null, 100000) {
      case Planned(program):
        checkProgram(sheet, program);
        checkPreparation(program.steps()[0], timing);
        checkTooling(activePress, program, part);
        if (part < 2) checkLimitsAndRepeat(sheet, planner, grips, program, part == 0);
        if (part == 1) {
          final admission = CheckedTransition(grips, program.steps()[0].grip);
          final transferPlanner = BendSequencer(geometry, AirBending(), timing, admission, prisms, admission);
          switch transferPlanner.plan(sheet, grips.candidates(sheet), 20, null, 100000) {
            case Planned(alternative):
              checkProgram(sheet, alternative);
              if (admission.rejected == 0 || BendTimeModel.sameGrip(alternative.steps()[0].grip,
                program.steps()[0].grip)) {
                throw "A refused cheap transfer must leave alternative preceding grips available";
              }
            case _: throw "Transition refusal pruned every alternative sequence";
          }
        }
        if (part == 2) {
          var flipped = false;
          for (step in program.steps()) {
            if (step.flip) flipped = true;
          }
          if (!flipped) throw "P3 must retain its required stock-face flip";
        }
        trace(label + " planned: " + program.expectedTime + " seconds");
        for (step in program.steps()) {
          trace("bend " + step.setup.bend + " station " + step.setup.station + " center "
            + step.setup.orientation.bedCenter + " reverse " + step.setup.orientation.reverse + " grip "
            + step.grip.wall
            + " at " + step.grip.center.x + "," + step.grip.center.y + " face " + step.grip.faceA);
        }
      case NoSequence(failures):
        if (failures.length > 0) trace("Deepest failed state: " + failures[0].completed().join(","));
        for (failure in failures) trace(failure.diagnosis.toString());
        throw label + " sequence missing";
      case SearchLimit(failures, reason):
        trace(reason.toString());
        if (failures.length > 0) trace("Deepest failed state: " + failures[0].completed().join(","));
        for (failure in failures) trace(failure.diagnosis.toString());
        throw label + " search exhausted its budget";
    }
  }

  static function checkProgram(sheet:Sheet, program:BendProgram):Void {
    final steps = program.steps();
    final ids:Array<Int> = [];
    var seconds = 0.0;
    if (steps.length != sheet.bends().length) throw "Every authored bend must be planned";
    for (step in steps) {
      if (ids.contains(step.setup.bend)) throw "A program must bend each seam exactly once";
      ids.push(step.setup.bend);
      seconds += step.time.total;
      step.gauge.validate(step.setup.registration);
      near(step.gauge.strokeX - step.gauge.registeredX, 20, "Program retains the checked withdrawal");
      if (step.time.total <= 0) throw "Every physical bend takes positive nominal time";
      if (step.flip && step.time.flip != 3) throw "Flip marker and time disagree";
      if (step.regrip && step.time.regrip != 4) throw "Regrip marker and time disagree";
    }
    near(program.expectedTime, seconds, "Program time sums its checked actions");
    final state = program.finalState();
    for (bend in sheet.bends()) {
      near(state.angle(bend.id), bend.angle,
        "Final program reaches the authored released angle");
    }
    _ = sheet.evaluate(state);
    if (sheet.bends().length > 0) {
      final first = sheet.bends()[0];
      _ = state.set(first.id, 0);
      near(program.finalState().angle(first.id), first.angle, "Final state must be derived afresh");
    }
  }

  static function checkPreparation(previous:BendProgramStep, timing:BendTimeModel):Void {
    final initialFace = previous.setup.orientation.faceAUp;
    final matching = BendPreparation(null, previous.setup, previous.gauge, timing, initialFace);
    final opposite = BendPreparation(null, previous.setup, previous.gauge, timing, !initialFace);
    if (matching.flip || !opposite.flip) throw "Initial stock face determines the first preparation flip";
    near(opposite.time(previous.grip).total - matching.time(previous.grip).total, 3,
      "Turning the source stock adds the authored flip time");
    final preparation = BendPreparation(previous, previous.setup, previous.gauge, timing);
    final held = BendProgramStep(preparation, previous.grip);
    final other = SheetGrip(previous.grip.wall, previous.grip.center, !previous.grip.faceA);
    final changed = BendProgramStep(preparation, other);
    if (held.regrip || !changed.regrip || held.flip || changed.flip)
      throw "Holding the same grip or changing its stock face must retain the correct preparation markers";
    near(changed.time.total - held.time.total, 4, "Changing the grip adds only the authored regrip time");
    near(changed.time.handling, held.time.handling, "Grip choice retains handling time");
    near(changed.time.station, held.time.station, "Grip choice retains station time");
    near(changed.time.backgauge, held.time.backgauge, "Grip choice retains backgauge time");
    near(changed.time.bend, held.time.bend, "Grip choice retains hydraulic cycle time");
  }

  static function checkTooling(press:PressBrake, program:BendProgram, part:Int):Void {
    final steps = program.steps();
    if (part == 3) {
      final last = steps[steps.length - 1];
      final station = installed(press, last.setup.station);
      switch station.punches.profile {
        case Punch(profile): if (profile.kind != Gooseneck)
          throw "P4's last bend must use the actual gooseneck section";
        case _: throw "P4's last bend must retain an installed punch";
      }
    }
    if (part == 4) {
      for (step in steps) {
        final station = installed(press, step.setup.station);
        if (station.punches.span <= station.punches.length || station.dies.span <= station.dies.length)
          throw "P5's selected station must retain physical gaps in both installed rows";
        for (segment in station.punches.segments()) {
          if (segment.horn != null)
            throw "P5's supported gapped-row sequence must not depend on an end-relief horn";
        }
      }
    }
  }

  static function installed(press:PressBrake, id:String):ToolStation {
    for (station in press.toolLayout.stations()) {
      if (station.id == id) return station;
    }
    throw "Program station must belong to its authored machine";
  }

  static function checkLimitsAndRepeat(sheet:Sheet, planner:BendSequencer, grips:GeometricGripCheck,
      program:BendProgram, single:Bool):Void {
    switch planner.plan(sheet, grips.candidates(sheet), 20, null, 10000, 1) {
      case SearchLimit(_, reason):
        if (reason.code != "press.sequence-setup-budget") throw "Setup budget must retain its own diagnosis";
      case _: throw "Setup budget exhaustion must not claim physical infeasibility";
    }
    switch planner.plan(sheet, grips.candidates(sheet), 20, null, 1) {
      case Planned(repeated):
        if (!single) throw "Two bends require more than one expanded state";
        checkRepeat(program, repeated);
      case SearchLimit(_, reason):
        if (single || reason.code != "press.sequence-node-budget")
          throw "Node budget diagnosis does not match the search";
      case _: throw "Node budget exhaustion must not claim physical infeasibility";
    }
    if (!single) {
      switch planner.plan(sheet, grips.candidates(sheet), 20) {
        case Planned(repeated): checkRepeat(program, repeated);
        case _: throw "Repeating a feasible search must find the same program";
      }
    }
  }

  static function checkRepeat(first:BendProgram, second:BendProgram):Void {
    near(second.expectedTime, first.expectedTime, "Repeat search retains nominal time");
    final a = first.steps();
    final b = second.steps();
    if (a.length != b.length) throw "Repeat search retains bend count";
    for (i in 0...a.length) {
      final left = a[i];
      final right = b[i];
      if (left.setup.bend != right.setup.bend || left.setup.station != right.setup.station
        || left.setup.orientation.faceAUp != right.setup.orientation.faceAUp
        || left.setup.orientation.reverse != right.setup.orientation.reverse
        || left.setup.orientation.bedCenter != right.setup.orientation.bedCenter
        || left.setup.gaugeEdge.wall != right.setup.gaugeEdge.wall
        || left.setup.gaugeEdge.edge.loop != right.setup.gaugeEdge.edge.loop
        || left.setup.gaugeEdge.edge.segment != right.setup.gaugeEdge.edge.segment
        || !BendTimeModel.sameGrip(left.grip, right.grip) || left.flip != right.flip || left.regrip != right.regrip
        || left.gauge.registeredX != right.gauge.registeredX || left.gauge.r != right.gauge.r
        || left.gauge.strokeX != right.gauge.strokeX) {
        throw "Repeat search must retain the same typed actions";
      }
    }
  }

  public static function checkTimeBounds():Void {
    final timing = BendTimeModel(CylinderPhaseSpeeds(100, 20, 5, 10, 40), {
      handlingSec: 1,
      flipSec: 3,
      turnSec: 1,
      regripSec: 4,
      stationSec: 2,
      transferSpeed: 200,
      gaugeSpeed: 100,
      dwellSec: 0.3
    });
    near(timing.cycleTime(60), 12.3, "Hydraulic timing integrates approach, working, return and dwell");
    near(timing.cycleTime(20), 3.3, "Short stroke never enters the working phase");
    near(timing.minimumActionTime(60, 20), 13.5, "Action bound includes handling and checked withdrawal");
    near(timing.minimumFlipTime(true, true, true), 3, "Mixed remaining faces require a flip");
    near(timing.minimumFlipTime(true, false, true), 3, "Opposite remaining face requires a flip");
    near(timing.minimumFlipTime(false, true, false), 3, "Opposite underside requires a flip");
    near(timing.minimumFlipTime(false, false, true), 0, "Matching remaining face requires no flip");
    near(timing.minimumFlipTime(true, false, false), 0, "Completed program requires no flip");
    var rejected = false;
    try {
      _ = timing.cycleTime(101);
    } catch (failure:SheetDiagnosis) {
      rejected = failure.code == "press.time-model-travel";
    }
    if (!rejected) throw "Timing must refuse travel outside the hydraulic profile";
  }

  static function near(actual:Float, expected:Float, message:String):Void {
    if (!Math.isFinite(actual) || Math.abs(actual - expected) > 1e-8)
      throw message + ": " + actual + " instead of " + expected;
  }
}

/** A transfer requires the receiving grip's certificate and refuses one otherwise cheapest history. */
private class CheckedTransition implements materia.machine.pressbrake.planning.GripCheck implements materia.machine
  .pressbrake
  .planning.BendTransitionCheck {
  final checked:Array<{
    setup:materia.machine.pressbrake.planning.BendSetupResult,
    grip:SheetGrip,
    gauge:materia.machine.pressbrake.planning.BackgaugeStroke
  }> = [];
  public private(set) var rejected:Int = 0;

  public function new(final delegate:GeometricGripCheck, final forbidden:SheetGrip) {}

  public function checkCandidates(sheet:Sheet, setup:materia.machine.pressbrake.planning.BendSetupResult,
      grips:Array<SheetGrip>,
      gauge:materia.machine.pressbrake
    .planning.BackgaugeStroke):Array<materia.machine.pressbrake.planning.GripCandidateResult> {
    final results = delegate.checkCandidates(sheet, setup, grips, gauge);
    for (result in results) {
      switch result {
        case GripAccepted(grip): checked.push({setup: setup, grip: grip, gauge: gauge});
        case _: {}
      }
    }
    return results;
  }

  public function rejection(sheet:Sheet, previous:Null<BendProgramStep>, next:BendProgramStep):Null<SheetDiagnosis> {
    if ([for (sample in checked)
      if (sample.setup == next.setup && sample.grip == next.grip && sample.gauge == next.gauge) sample].length == 0) {
      throw "Transfer was checked before the receiving grip was admitted";
    }
    if (previous != null && BendTimeModel.sameGrip(previous.grip, forbidden)) {
      rejected++;
      return SheetDiagnosis("test.transfer-refused", "The preceding grip cannot make this transfer");
    }
    return null;
  }
}
