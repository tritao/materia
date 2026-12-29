import materia.cad.sheetmetal.process.AirBending;
import materia.machine.pressbrake.planning.BackgaugeStroke;
import materia.machine.pressbrake.planning.BendCandidates;
import materia.machine.pressbrake.planning.BendOrientation;
import materia.machine.pressbrake.planning.BendSetup;
import materia.machine.pressbrake.planning.BendSetupResult;
import materia.machine.pressbrake.planning.CoalPrismQuery;
import materia.machine.pressbrake.planning.GeometricGripCheck;
import materia.machine.pressbrake.planning.GripperBox;
import materia.machine.pressbrake.planning.PressGeometry;
import materia.machine.pressbrake.planning.SheetGrip;
import materia.machine.robotics.CobotClass;
import materia.material.sheetmetal.SheetDiagnosis;
import materia.spatial.Vec2;

/** A closing-safe grip can still put the tool in the rising punch's path. */
class BendingOpeningChecks {
  public static function main():Void run();

  public static function run():Void {
    check(2, 1, 2, BendOrientation(true, true, -10), SheetGrip(2, Vec2(13.65670731707317, 60), true,
      Math.PI / 2), false);
    check(3, 2, 1, BendOrientation(true, false, -10), SheetGrip(3, Vec2(9, 9), true, Math.PI / 2), true);
    println("Bending opening checks passed: reject the rising-punch trap and retain the P3 release grip");
  }

  static function check(number:Int, priorBend:Int, bend:Int, orientation:BendOrientation, grip:SheetGrip,
      accept:Bool):Void {
    final part = BendingPartPlan(number);
    final cell = BendingCell(part, Reach1300, 450, 550, number == 3);
    final robot = BendingRobotGeometry(cell.arm);
    final press = PressGeometry.of(part.press);
    final sheet = part.sheet;
    final state = sheet.flat();
    state.set(priorBend, sheet.bend(priorBend).angle);
    final tool = cell.arm.tool;
    if (tool == null) throw "Opening check needs the mounted tool";
    final patch = GeometricGripCheck(press,
      GripperBox(BendingVacuumTool.PITCH_X + BendingVacuumTool.CUP_DIAMETER,
      BendingVacuumTool.PITCH_Y + BendingVacuumTool.CUP_DIAMETER,
      BendingVacuumTool.BAR_HEIGHT + BendingVacuumTool.CUP_HEIGHT + BendingVacuumTool.SUPPORT_THICKNESS),
      CoalPrismQuery());
    final ignored = [for (member in part.press.components()) "press/" + member.id];
    final fixtures = BendingHandlingReach.fixtures(cell, cell.baseFromPress.compose(cell.cellFromPress.inverse()),
      ignored);
    final checker = BendingRobotGripCheck(BendingToolGripCheck(press, patch, tool), press, robot.arm,
      cell.arm.ready(), {
        baseFromPress: cell.baseFromPress,
        gripFromTcp: BendingVacuumTool.gripFromTcp(),
        cellFixtures: fixtures
      });
    final station = press.installedTools.stations()[0];
    var matches = 0;
    final reasons:Array<String> = [];
    for (edge in BendCandidates.gauges(sheet)) {
      var setup:Null<BendSetupResult> = null;
      try setup = BendSetup(press).plan({
        sheet: sheet,
        state: state,
        bend: bend,
        station: station,
        orientation: orientation,
        gaugeEdge: edge,
        process: AirBending()
      })
      catch (_:SheetDiagnosis) {
        continue;
      }
      if (setup == null) throw "No opening setup";
      if (number == 2 && (Math.abs(setup.registration.x - 58.54569107384201) > 0.000001
        || Math.abs(setup.registration.r - 3.3731707317073187) > 0.000001)) {
        continue;
      }
      matches++;
      final gauge = BackgaugeStroke(setup.registration, 20);
      final result = checker.checkCandidates(sheet, setup, [grip], gauge);
      if (result.length != 1) throw "Opening check lost its selected grip";
      switch (result[0]) {
        case GripAccepted(_):
          if (accept) {
            final witness = checker.strokeFor(setup, grip, gauge);
            if (witness == null || witness.limitSamples().length != witness.samples().length + 1)
              throw "Accepted opening posture must participate in equivalent-turn limit checks";
            return;
          }
          throw "P2's closing-safe grip must be rejected when the opening punch crosses its tool bar";
        case GripRejected(_, reason):
          final text = '$reason';
          reasons.push(text);
          if (!accept && text.contains("Opening")) return;
      }
    }
    throw 'P$number opening fixture found $matches setups but no expected outcome: ' + reasons.join("; ");
  }
}
