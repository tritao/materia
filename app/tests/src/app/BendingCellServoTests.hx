package app;

import BendingRobotGeometry;
import BendingVacuumTool;
import cadkit.modeling.AssemblyState;
import kinematicskit.SolverWorkspace;
import machinekit.robotics.CobotArm;
import machinekit.robotics.CobotClass;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import processkit.session.AssemblyRobot;
import processkit.session.MissionSessionProvider;
import robotkit.manipulation.Manipulator;
import robotkit.world.RobotWorld;
import spatialkit.Quat;
import spatialkit.Transform3;
import spatialkit.Vec3;
import std.fs.Files;

/** Installed primary TCP and retained planning branch share the same FK and velocity Jacobian. */
class BendingCellServoTests {
  public static function main():Void run(Files.workingDirectory().toString());

  public static function run(root:String):Void {
    var manifest = root + "/manufacturing/machinekit/examples/press-brake/materia.cell.project.hxd";
    var generated = MateriaProjectRunner.loadProject(manifest),
      work = generated.missions == null ? null : generated.missions[0];
    if (work == null || work.steps.length != 5) throw "Servo replay needs the current cell mission";
    var at = work.steps[2].at;
    if (at == null) throw "Servo replay lost the mounted material datum";
    var project = new ProjectDocumentSession(null, false), simulation = new ApplicationSimulation(new RobotWorld());
    try {
      project.openGeneratedProject(generated, manifest);
      simulation.setBackend(ApplicationSimulation.MUJOCO);
      if (!simulation.rebuild(project.sensors, project.scene, project))
        throw 'Servo replay builds: ${simulation.error}';
      var mission = MissionSessionProvider.player(simulation);
      if (mission == null) throw "Servo replay lost its robot";
      var robot = mission.assemblyRobot(), frame = robot.missionFrames.get(AssemblyRobot.missionFrameName(at));
      if (frame == null) throw "Servo replay lost its installed frame";
      var arm = new Manipulator(robot.model, robot.model.links[0].id, frame.id);
      var definition = generated.assemblyDefinition, poses = work.steps[1].poses;
      var active = simulation.activeSession();
      if (definition == null || poses == null || poses.length != 2 || active == null || project.robotTools.length != 1)
        throw "Servo parity needs the assembly, retained entry joints and installed tool";
      var targets = poses[1].joints;
      if (targets == null) throw "Servo parity lost its retained joint branch";
      var byJoint = new Map<String, Float>();
      for (target in targets) byJoint.set(target.joint, target.position);
      var entry:Array<Float> = [];
      for (index in arm.jointIndices()) {
        var value = byJoint.get(robot.model.joints[index].id);
        if (value == null) throw "Servo parity lost a retained arm joint";
        entry.push(value);
      }
      var original = new CobotArm(Reach1300, new BendingVacuumTool());
      var study = new BendingRobotGeometry(original), originalBase = original.solvedPoses().get("baseFlange");
      if (originalBase == null) throw "Servo parity lost the reach model's base";
      var state = new AssemblyState(definition, generated.assemblyState);
      var worldFromStudy = fromFrame(state.worldPose("arm/baseFlange")).compose(fromFrame(originalBase).inverse());
      // AssemblySimulationBridge fixes a non-mobile assembly's root at cell identity.
      if (robot.mobile != null) throw "Servo parity requires the fixed-root cell";
      var baseFromWorld = Transform3.identity();
      var primary = robot.toolFrames.get(project.robotTools[0].contact.occurrence);
      if (primary == null) throw "Servo parity lost the installed primary contact frame";
      var primaryArm = new Manipulator(robot.model, robot.model.links[0].id, primary.id);
      var expectedEntry = baseFromWorld.compose(worldFromStudy).compose(study.arm.tcpPose(entry));
      var relativeEntry = [for (index in 0...entry.length)
        entry[index] - state.joint(robot.model.joints[arm.jointIndices()[index]].id)];
      var actualEntry = primaryArm.tcpPose(relativeEntry);
      var distance = expectedEntry.translation().sub(actualEntry.translation()).norm();
      var angle = expectedEntry.rotation().angularDistance(actualEntry.rotation());
      if (distance > 1e-6 || angle > 1e-5)
        throw "The installed arm disagrees with the reach model at its retained branch";

      var q = relativeEntry;
      var task = primaryArm.toolVelocityTask(), problem = primaryArm.problem().add(task);
      task.setTwist([0.0, 0.0, 0.0, 0.0, 0.0, 0.0], 0.01);
      var workspace = new SolverWorkspace();
      workspace.prepare(problem);
      problem.evaluate(primaryArm.stateOf(q), Present.of(workspace.snapshot), workspace.residual, workspace.jacobian);
      var worst = 0.0;
      var basePose = primaryArm.tcpPose(q), delta = 0.000001;
      for (column in 0...q.length) {
        var changed = q.copy();
        changed[column] += delta;
        var actual = primaryArm.tcpPose(changed).translation().sub(basePose.translation()).scale(1 / delta);
        var expected = [
          workspace.jacobian[column],
          workspace.jacobian[q.length + column],
          workspace.jacobian[2 * q.length + column]
        ];
        var error = new Vec3(expected[0], expected[1], expected[2]).sub(actual).norm();
        worst = Math.max(worst, error);
      }
      if (worst > 0.000001) throw "Installed TCP velocity Jacobian disagrees with forward kinematics";
      println('Installed cell TCP parity passed: FK=$distance m/$angle rad, Jacobian=$worst m/rad');
    } catch (failure:Exception) {
      simulation.dispose();
      project.dispose();
      throw failure;
    }
    simulation.dispose();
    project.dispose();
  }

  static function fromFrame(frame:AssemblyFrame):Transform3 return Transform3.from(new Vec3(frame.x * 0.001,
    frame.y * 0.001, frame.z * 0.001), new Quat(frame.qx, frame.qy, frame.qz, frame.qw));
}
