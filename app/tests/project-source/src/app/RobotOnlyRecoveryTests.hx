package app;

import app.Present;
import app.project.ProjectDocumentSession;
import materia.cnc.controller.RobotCellAlarm;
import materia.machine.robotics.CobotClass;
import materia.machine.sim.ui.ApplicationSimulation;
import materia.machine.sim.ui.SensorConfiguration;
import materia.robot.world.RobotWorld;
import materia.sim.ui.SimulationHostService.SimulationHostServices;

/** Local safety recovery must not invent a CNC reset wire in a robot-only project. */
class RobotOnlyRecoveryTests {
  public static function run(root:String):Void {
    _ = root;
    for (backend in [ApplicationSimulation.MUJOCO, ApplicationSimulation.DETERMINISTIC]) {
      final generated = CobotArmFixture.load(CobotClass.Reach850);
      // Keep this control regression independent of the demonstration arm's motion route.
      // An unconnected external start remains unknown and cannot complete this wait.
      Present.of(generated.missions)[0].loop = false;
      Present.of(generated.missions)[0].steps = [{
        kind: "waitFor",
        waitFor: {name: "operator-start", value: true, timeout: 30}
      }];
      final session = ProjectDocumentSession(false);
      final simulation = ApplicationSimulation(RobotWorld(), plugins: app.desktop.BuiltinWorkbenches.defaultBundle());
      simulation.setBackend(backend);
      defer {
        simulation.dispose();
        session.dispose();
      }
      session.openGeneratedProject(generated, null);
      if (!simulation.rebuild(SensorConfiguration.of(session),
        session.scene, Present.of(session.extensions.get(SimulationHostServices.PROJECT)))) {
        throw 'Robot recovery rebuild: ${simulation.error}';
      }
      final mission = materia.process.session.MissionSessionProvider.player(simulation);
      if (mission == null) throw "Robot recovery needs its controller program";
      simulation.step();
      if (!simulation.emergencyStopRobot(mission.robotId())) throw "Robot-only controller rejected targeted stop";
      for (_ in 0...10) {
        simulation.step();
        if (mission.failure != null) break;
      }
      if (mission.failure == null || mission.alarmCode != RobotCellAlarm.EmergencyStop)
        throw 'Robot-only stop must fail with the emergency alarm: ${mission.failure}, alarm ${mission.alarmCode}';
      final completed = mission.completed;
      final step = mission.stepIndex;
      if (!simulation.retryFailedStep()) throw "Robot-only mission must accept local retry";
      for (_ in 0...20) {
        simulation.step();
        if (mission.failure == null) break;
      }
      if (mission.failure != null || mission.completed != completed || mission.stepIndex
        != step) {
        throw 'Robot-only retry must preserve progress without a machine reset: ${mission.failure}';
      }
      for (_ in 0...10) simulation.step();
      if (mission.failure != null) throw 'Robot-only retry must remain ready: ${mission.failure}';
      println('Robot-only local recovery passed backend $backend');
    }
  }
}
