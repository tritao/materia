import materia.assembly.AssemblyFrames;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.cadbridge.AssemblyPhysicalPartView;
import materia.cadbridge.AssemblySimulationBridge;
import materia.machine.assembly.AssemblyPreview;
import materia.machine.assembly.MachineAssembly;
import materia.machine.fluid.pneumatic.AirSupply;
import materia.machine.robotics.CobotArm;
import materia.project.SceneArtifact;
import materia.robot.manipulation.Manipulator;
import materia.robot.model.Frame;
import materia.spatial.Transform3;

/** Robot geometry for the installed tool, shared by press reach and table handling. */
class BendingRobotGeometry {
  public final arm:Manipulator;

  /** Enumerate equivalent rotary turns through the shared physical joint-limit implementation. */
  public static function lifts(arm:Manipulator):materia.motion.robot.JointLifts
    return materia.motion.robot.JointLifts(arm, [for (index in arm.jointIndices())
      arm.robot.joints[index].type == materia.robot.model.JointType.Revolute
      || arm.robot.joints[index].type == materia.robot.model.JointType.Continuous]);

  public static function leastWound(arm:Manipulator, lifts:materia.motion.robot.JointLifts,
      q:Array<Float>):Null<Array<Float>> {
    var chosen:Null<Array<Float>> = null;
    var winding = Math.POSITIVE_INFINITY;
    for (lift in lifts.enumerate(q)) {
      if (BendingRobotGripCheck.marginFailure(arm, lift.q) != null) continue;
      var score = 0.0;
      for (value in lift.q) score += value * value;
      if (score < winding) {
        winding = score;
        chosen = lift.q;
      }
    }
    return chosen;
  }

  /** Keep the nearest legal winding of every distinct model-derived geometric inverse branch. */
  public static function inverseSeeds(arm:Manipulator, inverse:materia.motion.robot.AnalyticIk, target:Transform3,
      reference:Array<Float>):Array<Array<Float>> {
    final branches = inverse.branches(target, reference, materia.motion.path.OrientationPolicy.Fixed);
    final indices = arm.jointIndices();
    final periodic = [for (index in indices)
      arm.robot.joints[index].type == materia.robot.model.JointType.Revolute
      || arm.robot.joints[index].type == materia.robot.model.JointType.Continuous];
    final groups:Array<{branch:Int, serial:Int, q:Array<Float>, distance:Float}> = [];
    for (candidate in branches) {
      if (BendingRobotGripCheck.marginFailure(arm, candidate.q) != null) continue;
      var distance = 0.0;
      for (i in 0...reference.length) distance += (candidate.q[i] - reference[i]) * (candidate.q[i] - reference[i]);
      var found = false;
      for (gIndex in 0...groups.length) {
        final entry = groups[gIndex];
        var same = true;
        for (i in 0...reference.length) {
          var delta = candidate.q[i] - entry.q[i];
          if (periodic[i]) delta = Math.atan2(Math.sin(delta), Math.cos(delta));
          if (Math.abs(delta) > 1e-4) same = false;
        }
        if (!same) continue;
        found = true;
        if (distance < entry.distance) {
          groups[gIndex] = {
            branch: entry.branch,
            serial: entry.serial,
            q: candidate.q.copy(),
            distance: distance
          };
        }
        break;
      }
      if (!found) {
        groups.push({
          branch: candidate.branch,
          serial: groups.length,
          q: candidate.q.copy(),
          distance: distance
        });
      }
    }
    groups.sort((a, b) -> a.branch == b.branch ? a.serial - b.serial : a.branch - b.branch);
    return [for (entry in groups) entry.q];
  }

  public function new(source:CobotArm) {
    if (source == null) throw "Bending robot geometry needs its installed cobot";
    final assembly = MachineAssembly();
    assembly.include("arm", source);
    assembly.addComponent("air", AirSupply(), AssemblyFrames.translation(2000, 0, 0));
    assembly.connectPorts("arm-air", "air", "air", "arm", "compressedAir");
    assembly.exposePort("vacuumControl", "arm/tool/valve", "control");
    final scene = SceneArtifact.decode(SceneArtifact.encode(AssemblyPreview.scene(assembly, "bending-reach")));
    final definition = scene.assemblyDefinition;
    if (definition == null) throw "Bending reach has no assembly definition";
    BendingCellMotion.configure(definition, "arm/");
    final converted = AssemblySimulationBridge.toRobotModel(definition,
      AssemblyPhysicalPartView.fromSceneArtifact(scene));
    final tool = source.tool;
    if (tool == null || tool.primaryFrame == null) throw "Bending reach needs the mounted primary contact frame";
    final contact = tool.workingFrameReference(tool.primaryFrame);
    final carrier = converted.partLinks.get("arm/tool/" + contact.instanceId);
    final base = converted.partLinks.get("arm/baseFlange");
    if (carrier == null || base == null) throw "Bending reach lost the arm base or tool carrier";
    final local = tool.memberConnectorFrame(contact.instanceId, contact.connectorName);
    final tcp = AssemblyFrames.compose(carrier.offset,
      AssemblyFrame(local.x * 0.001, local.y * 0.001, local.z * 0.001, local.qx, local.qy, local.qz, local.qw));
    final frame = converted.model.addFrame(Frame("bending-contact", converted.model.links[carrier.link]));
    frame.position = [tcp.x, tcp.y, tcp.z];
    frame.rotation = [tcp.qx, tcp.qy, tcp.qz, tcp.qw];
    arm = Manipulator(converted.model, converted.model.links[base.link].id, frame.id, null, null, null,
      converted.profile);
  }
}
