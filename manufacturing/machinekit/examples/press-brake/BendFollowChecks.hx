import cadkit.sheetmetal.SheetDemoParts;
import cadkit.sheetmetal.SheetMaterial;
import cadkit.sheetmetal.WallEdge;
import cadkit.sheetmetal.process.AirBending;
import cadkit.sheetmetal.process.ProcessBendRule;
import machinekit.pressbrake.planning.BendOrientation;
import machinekit.pressbrake.planning.BendSetup;
import machinekit.pressbrake.planning.GaugeEdge;
import machinekit.pressbrake.planning.PressGeometry;
import machinekit.pressbrake.planning.SheetGrip;
import machinekit.process.pressbrake.PressBendFollowTarget;
import materialkit.sheetmetal.SheetDiagnosis;
import processkit.pressbrake.BendFollowTarget;
import spatialkit.Quat;
import spatialkit.Transform3;
import spatialkit.Vec2;
import spatialkit.Vec3;

/** Measured ram inputs preserve the checked grip through signed strokes and moved reference frames. */
class BendFollowChecks {
  public static function main():Void run();

  public static function run():Void {
    var punch = machinekit.pressbrake.ToolingCatalogue.straight();
    var die = machinekit.pressbrake.ToolingCatalogue.raisedV12();
    var punches = new machinekit.pressbrake.ToolRow([
      new machinekit.pressbrake.ToolSegment(Punch(punch), 100),
      new machinekit.pressbrake.ToolSegment(Punch(punch), 50)
    ], [0]);
    var dies = new machinekit.pressbrake.ToolRow([new machinekit.pressbrake.ToolSegment(SingleV(die), 200)], []);
    var layout = new machinekit.pressbrake.ToolLayout(1600,
      [new machinekit.pressbrake.ToolStation("follow-V12", punches, dies, 700)]);
    var press = new PressBrake(true, layout, null, 30), geometry = PressGeometry.of(press);
    var installed = press.toolLayout.stations()[0], station = geometry.station(installed.id);
    var tooling = installed.processTooling();
    var reference = SheetDemoParts.materialA();
    var stock = new SheetMaterial(reference.id, reference.thickness, SheetDemoParts.kFactorsA(),
      new ProcessBendRule(tooling), reference.mechanical);
    var planner = new BendSetup(geometry), count = 0, rotatedCount = 0, priorCount = 0;
    var baseFromPress = Transform3.from(new Vec3(0.3, -0.5, 0.2), Quat.fromAxisAngle(new Vec3(0, 0, 1), 0.7));
    var gripFromTcp = Transform3.from(new Vec3(0.01, -0.02, 0.04), Quat.fromAxisAngle(new Vec3(1, 0, 0), Math.PI));
    var sheet = SheetDemoParts.p3(stock);
    for (bend in sheet.bends()) {
      for (reverse in [false, true]) {
        for (faceA in [false, true]) {
          var initial = sheet.flat();
          var orientation = new BendOrientation(bend.angle > 0, reverse, -10);
          var setup:Null<machinekit.pressbrake.planning.BendSetupResult> = null;
          for (wall in sheet.walls()) {
            for (edge in 0...wall.outline.loops()[0].length) {
              if (setup == null) {
                try {
                  setup = planner.plan(sheet, initial, bend.id, installed, orientation,
                    new GaugeEdge(wall.id, new WallEdge(edge)), new AirBending());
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
            var grip = new SheetGrip(bend.wallB, new Vec2(10, 60), faceA, rotation);
            var target:BendFollowTarget = new PressBendFollowTarget(sheet, initial, setup, grip, geometry,
              baseFromPress,
              gripFromTcp);
            for (pose in setup.stroke()) {
              var ram = station.ramTravel(pose.depth);
              var actual = target.atRamPosition(ram);
              var local = baseFromPress.inverse().compose(actual).compose(gripFromTcp.inverse());
              var frame = grip.frame(sheet, pose).plane;
              if (local.translation().sub(new Vec3(frame.origin.x * 0.001, frame.origin.y * 0.001,
                frame.origin.z * 0.001))
                .norm() > 1e-9) {
                throw "Follow target lost its wall-local grip or explicit metre conversion";
              }
              for (axis in [new Vec3(1, 0, 0), new Vec3(0, 1, 0), new Vec3(0, 0, 1)]) {
                var expected = grip.frame(sheet, pose).direction(new cadkit.modeling.Vector(axis.x, axis.y, axis.z));
                if (local.rotation().rotate(axis).sub(new Vec3(expected.x, expected.y, expected.z)).norm() > 1e-8)
                  throw "Follow target changed the selected face or tool alignment";
              }
              var repeated = target.atRamPosition(ram);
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
          var contactRam = station.ramTravel(setup.stroke()[0].depth);
          for (other in sheet.bends()) {
            if (other.id != bend.id) {
              var shared = other.wallA == bend.wallA || other.wallA == bend.wallB ? other.wallA
                : other.wallB == bend.wallA || other.wallB == bend.wallB ? other.wallB : 0;
              if (shared == 0) continue;
              var grip = new SheetGrip(shared == other.wallA ? other.wallB : other.wallA, new Vec2(10, 60), faceA);
              var measured = sheet.flat().set(other.id, other.angle * 0.97);
              var flatTarget = new PressBendFollowTarget(sheet, initial, setup, grip, geometry, baseFromPress,
                gripFromTcp);
              var measuredTarget = new PressBendFollowTarget(sheet, measured, setup, grip, geometry, baseFromPress,
                gripFromTcp);
              var turn = flatTarget.atRamPosition(contactRam).rotation()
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
