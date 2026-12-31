package app;

import BendingRobotGeometry;
import BendingVacuumTool;
import app.Present;
import app.project.ProjectDocumentSession;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.cad.modeling.AssemblyState;
import materia.kinematics.SolverWorkspace;
import materia.machine.robotics.CobotArm;
import materia.machine.robotics.CobotClass;
import materia.machine.sim.ui.ApplicationSimulation;
import materia.machine.sim.ui.SensorConfiguration;
import materia.process.session.AssemblyRobot;
import materia.process.session.MissionSessionProvider;
import materia.robot.manipulation.Manipulator;
import materia.robot.world.RobotWorld;
import materia.sim.ui.SimulationHostService.SimulationHostServices;
import materia.spatial.Quat;
import materia.spatial.Transform3;
import materia.spatial.Vec3;
import std.fs.Files;

/** Installed primary TCP and retained planning branch share the same FK and velocity Jacobian. */
class BendingCellServoTests {
  public static function main():Void {
    app.desktop.BuiltinWorkbenches.install();
    run(Files.workingDirectory().toString());
  }

  public static function run(_root:String):Void {
    final generated = PressBrakeSceneFixture.loadCell();
    final work = generated.missions == null ? null : generated.missions[0];
    if (work == null || work.steps.length != 5) throw "Servo replay needs the current cell mission";
    final at = work.steps[2].at;
    if (at == null) throw "Servo replay lost the mounted material datum";
    final project = ProjectDocumentSession(false);
    final simulation = ApplicationSimulation(RobotWorld(), plugins: app.desktop.BuiltinWorkbenches.defaultBundle());
    defer {
      simulation.dispose();
      project.dispose();
    }
    project.openGeneratedProject(generated, null);
    simulation.setBackend(ApplicationSimulation.MUJOCO);
    if (!simulation.rebuild(SensorConfiguration.of(project), project.scene,
      Present.of(project.extensions.get(SimulationHostServices.PROJECT)))) {
      throw 'Servo replay builds: ${simulation.error}';
    }
    final mission = MissionSessionProvider.player(simulation);
    if (mission == null) throw "Servo replay lost its robot";
    final robot = mission.assemblyRobot();
    final frame = robot.missionFrames.get(AssemblyRobot.missionFrameName(at));
    if (frame == null) throw "Servo replay lost its installed frame";
    final arm = Manipulator(robot.model, robot.model.links[0].id, frame.id);
    final definition = generated.assemblyDefinition;
    final poses = work.steps[1].poses;
    final active = simulation.activeSession();
    if (definition == null || poses == null || poses.length != 2 || active == null || project.robotTools.length != 1)
      throw "Servo parity needs the assembly, retained entry joints and installed tool";
    final targets = poses[1].joints;
    if (targets == null) throw "Servo parity lost its retained joint branch";
    final byJoint = Map<String, Float>();
    for (target in targets) byJoint.set(target.joint, target.position);
    final entry:Array<Float> = [];
    for (index in arm.jointIndices()) {
      final value = byJoint.get(robot.model.joints[index].id);
      if (value == null) throw "Servo parity lost a retained arm joint";
      entry.push(value);
    }
    final original = CobotArm(Reach1300, BendingVacuumTool());
    final study = BendingRobotGeometry(original);
    final originalBase = original.solvedPoses().get("baseFlange");
    if (originalBase == null) throw "Servo parity lost the reach model's base";
    final state = AssemblyState(definition, generated.assemblyState);
    final worldFromStudy = fromFrame(state.worldPose("arm/baseFlange")).compose(fromFrame(originalBase).inverse());
    // AssemblySimulationBridge fixes a non-mobile assembly's root at cell identity.
    if (robot.mobile != null) throw "Servo parity requires the fixed-root cell";
    final baseFromWorld = Transform3.identity();
    final primary = robot.toolFrames.get(project.robotTools[0].contact.occurrence);
    if (primary == null) throw "Servo parity lost the installed primary contact frame";
    final primaryArm = Manipulator(robot.model, robot.model.links[0].id, primary.id);
    final expectedEntry = baseFromWorld.compose(worldFromStudy).compose(study.arm.tcpPose(entry));
    final relativeEntry = [for (index in 0...entry.length)
      entry[index] - state.joint(robot.model.joints[arm.jointIndices()[index]].id)];
    final actualEntry = primaryArm.tcpPose(relativeEntry);
    final distance = expectedEntry.translation().sub(actualEntry.translation()).norm();
    final angle = expectedEntry.rotation().angularDistance(actualEntry.rotation());
    if (distance > 1e-6 || angle > 1e-5)
      throw "The installed arm disagrees with the reach model at its retained branch";

    final q = relativeEntry;
    final task = primaryArm.toolVelocityTask();
    final problem = primaryArm.problem().add(task);
    task.setTwist([0.0, 0.0, 0.0, 0.0, 0.0, 0.0], 0.01);
    final workspace = SolverWorkspace();
    workspace.prepare(problem);
    problem.evaluate(primaryArm.stateOf(q), Present.of(workspace.snapshot), workspace.residual, workspace.jacobian);
    var worst = 0.0;
    final basePose = primaryArm.tcpPose(q);
    final delta = 0.000001;
    for (column in 0...q.length) {
      final changed = q.copy();
      changed[column] += delta;
      final actual = primaryArm.tcpPose(changed).translation().sub(basePose.translation()).scale(1 / delta);
      final expected = [
        workspace.jacobian[column],
        workspace.jacobian[q.length + column],
        workspace.jacobian[2 * q.length + column]
      ];
      final error = Vec3(expected[0], expected[1], expected[2]).sub(actual).norm();
      worst = Math.max(worst, error);
    }
    if (worst > 0.000001) throw "Installed TCP velocity Jacobian disagrees with forward kinematics";
    println('Installed cell TCP parity passed: FK=$distance m/$angle rad, Jacobian=$worst m/rad');
  }

  static function fromFrame(frame:AssemblyFrame):Transform3 return Transform3.from(Vec3(frame.x * 0.001,
    frame.y * 0.001, frame.z * 0.001), Quat(frame.qx, frame.qy, frame.qz, frame.qw));
}
