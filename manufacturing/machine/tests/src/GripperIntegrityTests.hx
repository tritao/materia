import materia.assembly.AssemblyFrames;
import materia.cad.modeling.Vector;
import materia.machine.assembly.AssemblyIntegrity;
import materia.machine.assembly.MachineAssembly;
import materia.machine.assembly.PosedParts;
import materia.machine.component.ComponentDetail;
import materia.machine.fluid.pneumatic.AirSupply;
import materia.machine.fluid.pneumatic.RoutedHose;
import materia.machine.robotics.ArmGripperTool;
import materia.machine.robotics.ArmTool;
import materia.machine.robotics.DualArmGripperTool;
import materia.machine.robotics.EndEffector;
import materia.machine.robotics.ParallelGripperJaw;
import materia.machine.robotics.ParallelGripperSpec;
import materia.machine.robotics.RobotFlange;

/** Physical support and clearances of the installed pneumatic tools through jaw travel. */
class GripperIntegrityTests {
  public static function main():Void run();
  public static function run():Void {
    for (size in [25, 32, 40]) checkTool(ArmGripperTool(size), 'single-$size');
    checkTool(DualArmGripperTool(), "dual-default");
    checkTool(TendingReach.tendingTool(), "machine-tending");
    checkTool(DualArmGripperTool(32, 50, 60, 16, {
      fingerDepth: 20,
      fingerWidth: 6,
      secondSpec: ParallelGripperSpec(25, 90, 45, 12, {fingerDepth: 15, fingerWidth: 6})
    }),
      "dual-mixed");
    final jaw = ParallelGripperJaw(ParallelGripperSpec(25, 90, 45, 12), -1);
    final recipe = jaw.componentType();
    if (recipe == null) throw "Gripper carriage has no saved recipe";
    final original = jaw.geometry();
    final restored = recipe.create(jaw.values()).geometry();
    final difference = Math.abs(original.volume() - restored.volume());
    original.close();
    restored.close();
    if (difference > 1e-6) throw "Saved wide-opening carriage loses its supporting guide tongue";
    println("Gripper integrity: supported single, dual, tending and mixed-size tools clear sampled jaw travel");
  }

  static function checkTool(tool:ArmTool, label:String):Void {
    final effector = tool.build(RobotFlange(50));
    for (entry in effector.components()) {
      if ((entry.component is ParallelGripperJaw)) {
        for (detail in [ComponentDetail.Envelope, ComponentDetail.Preview]) {
          final part = entry.component.geometry(detail);
          defer part.close();
          if (!part.valid() || part.solidCount() != 1)
            throw '$label: ${entry.id} $detail must be one connected carriage and guide tongue';
        }
      }
    }
    final supplied = MachineAssembly();
    supplied.include("tool", effector);
    // The remote FRL is a separate grounded service, outside the tool's geometry.
    supplied.addComponent("air", AirSupply(), AssemblyFrames.translation(0, 0, -1000));
    supplied.connectPorts("air", "air", "air", "tool", "compressedAir");
    final report = AssemblyIntegrity.check(supplied);
    if (report.errors().length != 0) throw '$label: ${[for (item in report.errors()) item.message].join("; ")}';
    if (report.statesChecked < 6) throw '$label: jaw travel was not swept';
    checkPorts(effector, label);
    if ((tool is DualArmGripperTool)) {
      final dual:DualArmGripperTool = tool;
      var minX = Math.POSITIVE_INFINITY;
      var minY = minX;
      var maxX = Math.NEGATIVE_INFINITY;
      var maxY = maxX;
      final poses = effector.solvedPoses();
      PosedParts.scope(posed -> {
        for (entry in effector.components()) {
          final pose = poses.get(entry.id);
          if (pose == null) throw 'Missing pose for ${entry.id}';
          final box = posed.box(entry.component, pose);
          minX = Math.min(minX, box.minX);
          minY = Math.min(minY, box.minY);
          maxX = Math.max(maxX, box.maxX);
          maxY = Math.max(maxY, box.maxY);
        }
      });
      if (maxX - minX > dual.envelopeWidthMm + 1e-5 || maxY - minY
        > dual.envelopeDepthMm + 1e-5) {
        throw '$label: installed geometry exceeds the advertised tool envelope';
      }
    }
    println('$label: ${report.statesChecked} integrity states passed');
  }

  static function checkPorts(effector:EndEffector, label:String):Void {
    final poses = effector.solvedPoses();
    for (entry in effector.components()) {
      if ((entry.component is RoutedHose)) {
        final hose = cast(entry.component, RoutedHose);
        final dual = entry.id.startsWith("airHosevalve");
        final valve = if (dual)(if (entry.id.contains("valveA")) "valveA" else "valveB") else "valve";
        final gripper = if (dual)(if (valve == "valveA") "gripperA" else "gripperB") else "gripper";
        final outlet = entry.id.slice(entry.id.indexBefore(entry.id.endIndex()));
        for (atEnd in [false, true]) {
          final index = atEnd ? hose.route.length - 1 : 0;
          final point = hose.route[index];
          final neighbour = hose.route[atEnd ? index - 1 : index + 1];
          final hosePose = poses.get(entry.id);
          if (hosePose == null) throw 'Missing pose for ${entry.id}';
          final world = AssemblyFrames.transformPoint(hosePose, point.x, point.y, point.z);
          final member = atEnd ? gripper + "/cylinder" : valve;
          final memberPose = poses.get(member);
          if (memberPose == null) throw 'Missing pose for $member';
          final port = AssemblyFrames.compose(memberPose, effector.memberConnectorFrame(member, "port" + outlet));
          if (Vector(world.x - port.x,
            world.y - port.y, world.z - port.z).length() > 1e-6) {
            throw '$label: ${entry.id} misses its port';
          }
          final tangent = neighbour.subtract(point).normalized();
          final direction = AssemblyFrames.transformVector(hosePose, tangent.x, tangent.y, tangent.z);
          final normal = AssemblyFrames.transformVector(port, 0, 1, 0);
          if (direction.x * normal.x + direction.y * normal.y + direction.z * normal.z
            < 0.999999) {
            throw '$label: ${entry.id} enters its port obliquely';
          }
        }
      }
    }
  }
}
