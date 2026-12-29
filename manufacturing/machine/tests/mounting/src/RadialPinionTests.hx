import materia.assembly.AssemblyFrames as F;
import materia.cad.modeling.AssemblyState;
import materia.machine.assembly.PosedParts;
import materia.machine.motion.transmission.RackGeometry;
import materia.machine.motion.transmission.RadialPinionCarrier;
import materia.machine.structural.RadialPinionAssembly;

/** Verify physical ownership and the radial displacement of the carried drive,
 * rather than merely checking the drawn lever's orientation. */
class RadialPinionTests {
  static var assertions = 0;
  static function check(ok:Bool, label:String):Void {
    assertions++;
    if (!ok) throw label;
  }
  public static function main():Void {
    for (bed in [2600.0, 3150.0]) {
      final machine = SheetRouter(SheetRouterSpec(bed));
      machine.check().throwIfErrors();
      final definition = machine.definition();
      final state = AssemblyState(definition);
      for (suffix in ["YLeft", "YRight", "X"]) {
        final id = "pinion" + suffix;
        final carrierId = id + "Preload";
        final anchorId = id + "Anchor";
        final motorId = "motor" + suffix;
        final carrier = cast(machine.component(carrierId), RadialPinionCarrier);
        check((carrier is RadialPinionCarrier), "physical lever owns the preload allowance");
        check(carrier.motor == machine.component(motorId), "lever carries the actual selected motor");
        final motorJoint = [for (j in definition.joints) if (j.child == motorId) j];
        final pivotJoint = [for (j in definition.joints) if (j.id == id + "-preload-pivot") j];
        check(pivotJoint.length == 1 && pivotJoint[0].passive == true, "preload pivot is passive, not position-held");
        check(motorJoint.length == 1 && motorJoint[0].parent == carrierId, "motor has one support path through lever");
        check(RackMountInterfaces.boundedMotionFit(machine, id + "Reducer", id + "OutputShaft") != null,
          "flush reducer output journal has a checked coaxial seating fit");
        final datum = F.compose(machine.zeroPose(carrierId), carrier.connector("pinion").frame);
        final actual = F.compose(machine.zeroPose(id),
          F.translation(0, 0, RackGeometry.pinion(machine.component(id)).width / 2));
        check(Math.abs(datum.x - actual.x) + Math.abs(datum.y - actual.y) + Math.abs(datum.z - actual.z) < 1e-6,
          "pinion datum is at axial centre");
        final rackPose = machine.zeroPose("rack" + suffix);
        final teethUp = F.transformVector(rackPose, 0, 1, 0);
        check(Math.abs(teethUp.x) + Math.abs(teethUp.y) + Math.abs(teethUp.z - 1) < 1e-6,
          "rack teeth face up on both mirrored drives");
        check(Math.abs(actual.z - rackPose.z - RackGeometry.pinion(machine.component(id)).diameter / 2) < 1e-6,
          "rack pitch line stays below the pinion");
        final maximum = RadialPinionAssembly.upperAngle();
        final guideOffset = 56 * (1 - Math.cos(maximum)) + 13 * Math.sin(maximum) + 3 * Math.tan(maximum);
        check(guideOffset < 0.25 - 0.05, "whole-stroke cup guide bound retains 0.05 mm fit allowance");
        PosedParts.scope(cache -> {
          for (member in machine.components()) {
            if (member.id.startsWith(id)) {
              var solid:materia.cad.modeling.Part;
              try solid = cache.local(member.component) catch (e:Exception) {
                throw "Pivot part " + member.id + ": " + '$e';
              }
              check(solid.valid(), "valid physical part " + member.id);
              if (member.id == carrierId || member.id == anchorId) {
                check(solid.solidCount() == 1,
                  "connected support " + member.id);
              }
            }
          }
          for (angle in [RadialPinionAssembly.lowerAngle(), 0.0, RadialPinionAssembly.upperAngle()]) {
            state.setJoint(id + "-preload-pivot", angle);
            state.forwardKinematics();
            final dz = state.worldPose(id).z - machine.zeroPose(id).z;
            check(Math.abs(dz - 80 * Math.sin(angle)) < 1e-6, "pivot moves pinion radially " + suffix);
            final motorDz = state.worldPose(motorId).z - machine.zeroPose(motorId).z;
            check(Math.abs(motorDz - dz) < 1e-6, "motor follows pinion on the same lever");
            check(cache.volume(machine, state, "pivot", carrierId, anchorId) < 0.001,
              "lever clears fixed anchor through stroke");
            for (stop in ["UpperStop", "LowerStop"]) {
              check(cache.volume(machine, state, "pivot", carrierId, id + stop)
                < 0.001,
                "stroke stop does not penetrate lever");
            }
            for (thrust in ["PivotThrustFront", "PivotThrustRear"]) {
              check(cache.volume(machine, state, "pivot",
                carrierId, id + thrust) < 0.001,
                "lever clears its thrust shims");
            }
            for (thrust in ["PivotThrustFront", "PivotThrustRear"]) {
              check(cache.volume(machine, state, "pivot", id + "PivotBush", id + thrust) < 0.001,
                "pivot bush clears its thrust shim throughout stroke");
              check(RackMountInterfaces.boundedMotionFit(machine, id + "PivotBush", id + thrust) != null,
                "pivot bush/thrust clearance has a checked coaxial qualification");
            }
            check(cache.volume(machine, state, "pivot", id + "SpringCup", id + "SpringAdjuster") < 0.001,
              "adjuster guide clears the tilted spring cup");
            check(cache.volume(machine, state, "pivot", id + "PivotBush", id + "PivotPin") < 0.001,
              "journal does not penetrate its retained pin");
            final delta = -56 * Math.sin(angle) + 13 * (1 - Math.cos(angle));
            final edge = 12 * Math.abs(Math.sin(angle));
            check(12 + delta - edge >= 11.5 && 12 + delta + edge <= 12.1375,
              "disc pack remains preloaded inside its assumed range including cup tilt");
          }
        });
        state.setJoint(id + "-preload-pivot", 0);
        state.forwardKinematics();
      }
      println('RadialPinionTests bed ' + bed + ': ownership, centre datum, solids and stroke pass');
      _ = std.io.Stdio.stdout().flush();
    }
    println('RadialPinionTests: ' + assertions + ' assertions pass');
  }
}
