import cadkit.sheetmetal.process.AirBending;
import machinekit.pressbrake.planning.BackgaugeStroke;
import machinekit.pressbrake.planning.BendCandidates;
import machinekit.pressbrake.planning.BendOrientation;
import machinekit.pressbrake.planning.BendSetup;
import machinekit.pressbrake.planning.BendSetupResult;
import machinekit.pressbrake.planning.CoalPrismQuery;
import machinekit.pressbrake.planning.GeometricGripCheck;
import machinekit.pressbrake.planning.GripperBox;
import machinekit.pressbrake.planning.PressGeometry;
import machinekit.pressbrake.planning.SheetGrip;
import machinekit.robotics.CobotClass;
import materialkit.sheetmetal.SheetDiagnosis;
import spatialkit.Vec2;

/** A closing-safe grip can still put the tool in the rising punch's path. */
class BendingOpeningChecks {
  public static function main():Void run();

  public static function run():Void {
    check(2, 1, 2, new BendOrientation(true, true, -10), new SheetGrip(2, new Vec2(13.65670731707317, 60), true,
      Math.PI / 2), false);
    check(3, 2, 1, new BendOrientation(true, false, -10), new SheetGrip(3, new Vec2(9, 9), true, Math.PI / 2), true);
    println("Bending opening checks passed: reject the rising-punch trap and retain the P3 release grip");
  }

  static function check(number:Int, priorBend:Int, bend:Int, orientation:BendOrientation, grip:SheetGrip,
      accept:Bool):Void {
    var part = new BendingPartPlan(number), cell = new BendingCell(part, Reach1300, 450, 550, number == 3);
    var robot = new BendingRobotGeometry(cell.arm), press = PressGeometry.of(part.press), sheet = part.sheet;
    var state = sheet.flat();
    state.set(priorBend, sheet.bend(priorBend).angle);
    var tool = cell.arm.tool;
    if (tool == null) throw "Opening check needs the mounted tool";
    var patch = new GeometricGripCheck(press,
      new GripperBox(BendingVacuumTool.PITCH_X + BendingVacuumTool.CUP_DIAMETER,
      BendingVacuumTool.PITCH_Y + BendingVacuumTool.CUP_DIAMETER,
      BendingVacuumTool.BAR_HEIGHT + BendingVacuumTool.CUP_HEIGHT + BendingVacuumTool.SUPPORT_THICKNESS),
      new CoalPrismQuery());
    var ignored = [for (member in part.press.components()) "press/" + member.id];
    var fixtures = BendingHandlingReach.fixtures(cell, cell.baseFromPress.compose(cell.cellFromPress.inverse()),
      ignored);
    var checker = new BendingRobotGripCheck(new BendingToolGripCheck(press, patch, tool), press, robot.arm,
      cell.arm.ready(), cell.baseFromPress, BendingVacuumTool.gripFromTcp(), fixtures);
    var station = press.installedTools.stations()[0], matches = 0, reasons:Array<String> = [];
    for (edge in BendCandidates.gauges(sheet)) {
      var setup:Null<BendSetupResult> = null;
      try setup = new BendSetup(press).plan(sheet, state, bend, station, orientation, edge, new AirBending())
      catch (_:SheetDiagnosis) {
        continue;
      }
      if (setup == null) throw "No opening setup";
      if (number == 2 && (Math.abs(setup.registration.x - 58.54569107384201) > 0.000001
        || Math.abs(setup.registration.r - 3.3731707317073187) > 0.000001)) {
        continue;
      }
      matches++;
      var gauge = new BackgaugeStroke(setup.registration, 20);
      var result = checker.checkCandidates(sheet, setup, [grip], gauge);
      if (result.length != 1) throw "Opening check lost its selected grip";
      switch (result[0]) {
        case GripAccepted(_):
          if (accept) {
            var witness = checker.strokeFor(setup, grip, gauge);
            if (witness == null || witness.limitSamples().length != witness.samples().length + 1)
              throw "Accepted opening posture must participate in equivalent-turn limit checks";
            return;
          }
          throw "P2's closing-safe grip must be rejected when the opening punch crosses its tool bar";
        case GripRejected(_, reason):
          var text = '$reason';
          reasons.push(text);
          if (!accept && text.contains("Opening")) return;
      }
    }
    throw 'P$number opening fixture found $matches setups but no expected outcome: ' + reasons.join("; ");
  }
}
