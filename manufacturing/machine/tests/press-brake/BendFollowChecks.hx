import materia.cad.sheetmetal.SheetDemoParts;
import materia.cad.sheetmetal.SheetMaterial;
import materia.cad.sheetmetal.WallEdge;
import materia.cad.sheetmetal.process.AirBending;
import materia.cad.sheetmetal.process.ProcessBendRule;
import materia.machine.pressbrake.planning.BendOrientation;
import materia.machine.pressbrake.planning.BendSetup;
import materia.machine.pressbrake.planning.GaugeEdge;
import materia.machine.pressbrake.planning.PressGeometry;
import materia.machine.pressbrake.planning.SheetGrip;
import materia.machine.process.pressbrake.PressBendFollowTarget;
import materia.material.sheetmetal.SheetDiagnosis;
import materia.process.pressbrake.BendFollowTarget;
import materia.spatial.Quat;
import materia.spatial.Transform3;
import materia.spatial.Vec2;
import materia.spatial.Vec3;

/** Measured ram inputs preserve the checked grip through signed strokes and moved reference frames. */
class BendFollowChecks {
  public static function main():Void run();

  public static function run():Void {
    final punch = materia.machine.pressbrake.ToolingCatalogue.straight();
    final die = materia.machine.pressbrake.ToolingCatalogue.raisedV12();
    final punches = materia.machine.pressbrake.ToolRow([
      materia.machine.pressbrake.ToolSegment(Punch(punch), 100),
      materia.machine.pressbrake.ToolSegment(Punch(punch), 50)
    ], [0]);
    final dies = materia.machine.pressbrake.ToolRow([materia.machine.pressbrake.ToolSegment(SingleV(die), 200)], []);
    final layout = materia.machine.pressbrake.ToolLayout(1600,
      [materia.machine.pressbrake.ToolStation("follow-V12", punches, dies, 700)]);
    final press = PressBrake(true, layout, null, 30);
    final geometry = PressGeometry.of(press);
    final installed = press.toolLayout.stations()[0];
    final station = geometry.station(installed.id);
    final tooling = installed.processTooling();
    final reference = SheetDemoParts.materialA();
    final stock = SheetMaterial(reference.id, reference.thickness, {
      kFactors: SheetDemoParts.kFactorsA(),
      process: ProcessBendRule(tooling),
      mechanical: reference.mechanical
    });
    final planner = BendSetup(geometry);
    var count = 0;
    var rotatedCount = 0;
    var priorCount = 0;
    final baseFromPress = Transform3.from(Vec3(0.3, -0.5, 0.2), Quat.fromAxisAngle(Vec3(0, 0, 1), 0.7));
    final gripFromTcp = Transform3.from(Vec3(0.01, -0.02, 0.04), Quat.fromAxisAngle(Vec3(1, 0, 0), Math.PI));
    final sheet = SheetDemoParts.p3(stock);
    for (bend in sheet.bends()) {
      for (reverse in [false, true]) {
        for (faceA in [false, true]) {
          final initial = sheet.flat();
          final orientation = BendOrientation(bend.angle > 0, reverse, -10);
          var setup:Null<materia.machine.pressbrake.planning.BendSetupResult> = null;
          for (wall in sheet.walls()) {
            for (edge in 0...wall.outline.loops()[0].length) {
              if (setup == null) {
                try {
                  setup = planner.plan({
                    sheet: sheet,
                    state: initial,
                    bend: bend.id,
                    station: installed,
                    orientation: orientation,
                    gaugeEdge: GaugeEdge(wall.id, WallEdge(edge)),
                    process: AirBending()
                  });
                } catch (failure:SheetDiagnosis) {
                  if (failure.code != "press.gauge-travel" && failure.code != "press.gauge-edge-direction"
                    && failure.code != "press.gauge-edge-miss" && failure.code != "press.gauge-incompatible") {
                    throw failure;
                  }
                }
              }
            }
          }
          if (setup == null) throw "Follow fixture has no physically registered gauge edge";
          for (rotation in [0.0, Math.PI / 2, Math.PI, 3 * Math.PI / 2]) {
            final grip = SheetGrip(bend.wallB, Vec2(10, 60), faceA, rotation);
            final target:BendFollowTarget = PressBendFollowTarget(sheet, initial, setup, grip, geometry,
              baseFromPress,
              gripFromTcp);
            for (pose in setup.stroke()) {
              final ram = station.ramTravel(pose.depth);
              final actual = target.atRamPosition(ram);
              final local = baseFromPress.inverse().compose(actual).compose(gripFromTcp.inverse());
              final frame = grip.frame(sheet, pose).plane;
              if (local.translation().sub(Vec3(frame.origin.x * 0.001, frame.origin.y * 0.001,
                frame.origin.z * 0.001))
                .norm() > 1e-9) {
                throw "Follow target lost its wall-local grip or explicit metre conversion";
              }
              for (axis in [Vec3(1, 0, 0), Vec3(0, 1, 0), Vec3(0, 0, 1)]) {
                final expected = grip.frame(sheet, pose).direction(materia.cad.modeling.Vector(axis.x, axis.y, axis.z));
                if (local.rotation().rotate(axis).sub(Vec3(expected.x, expected.y, expected.z)).norm() > 1e-8)
                  throw "Follow target changed the selected face or tool alignment";
              }
              final repeated = target.atRamPosition(ram);
              if (repeated.translation().sub(actual.translation()).norm() > 1e-12
                || repeated.rotation().angularDistance(actual.rotation()) > 1e-7) {
                throw "The same measured ram input must not advance a time-driven trajectory";
              }
              if (rotation == 0) count++;
              else rotatedCount++;
            }
            for (ram in [0.0, setup.ramTravel + 1, Math.NaN]) {
              var refused = false;
              try {
                target.atRamPosition(ram);
              } catch (failure:SheetDiagnosis) {
                if (failure.code != "press.measured-depth") throw failure;
                refused = true;
              }
              if (!refused) throw "Following outside tool contact must name the invalid measured depth";
            }
          }
          if (initial.angle(bend.id) != 0) throw "Following changed the caller's sheet state";
          // A measured earlier bend turns the walls beyond it by its measured angle, not its design angle.
          final contactRam = station.ramTravel(setup.stroke()[0].depth);
          for (other in sheet.bends()) {
            if (other.id != bend.id) {
              final shared = if (other.wallA == bend.wallA || other.wallA == bend.wallB) other.wallA
                else if (other.wallB == bend.wallA || other.wallB == bend.wallB) other.wallB else 0;
              if (shared == 0) continue;
              final grip = SheetGrip(shared == other.wallA ? other.wallB : other.wallA, Vec2(10, 60), faceA);
              final measured = sheet.flat().set(other.id, other.angle * 0.97);
              final flatTarget = PressBendFollowTarget(sheet, initial, setup, grip, geometry, baseFromPress,
                gripFromTcp);
              final measuredTarget = PressBendFollowTarget(sheet, measured, setup, grip, geometry, baseFromPress,
                gripFromTcp);
              final turn = flatTarget.atRamPosition(contactRam).rotation()
                .angularDistance(measuredTarget.atRamPosition(contactRam).rotation());
              if (Math.abs(turn - Math.abs(other.angle * 0.97)) > 1e-7)
                throw "Follow target ignored the measured angle of an earlier bend: " + turn;
              priorCount++;
            }
          }
        }
      }
    }
    if (priorCount == 0) throw "Follow fixture has no measured earlier bend";
    trace("Measured bend follow target checks passed (" + count + " poses, " + rotatedCount + " rotated poses, "
      + priorCount + " measured prior bends)");
  }
}
