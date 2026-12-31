package app;

import materia.process.screwdriving.session.MissionFastening;
import materia.process.screwdriving.session.ScrewdrivingTools;
import app.Present;
import materia.sim.ui.SimulationHostService.SimulationHostServices;
import materia.machine.sim.ui.SensorConfiguration;
import app.project.ProjectDocumentSession;
import materia.machine.sim.ui.ApplicationSimulation;
import materia.cnc.controller.RobotCellAlarm;
import materia.process.screwdriving.SceneScrewInvocation;
import materia.process.screwdriving.SceneScrewInvocation.ScrewInvocation;
import materia.process.screwdriving.ScrewdrivingArtifact;
import materia.robot.tool.ScrewdriverContract;
import materia.robot.world.RobotWorld;

/** Exhaust an actual fastening's named supplies and verify that required success blocks downstream work. */
class RequiredFasteningTests {
  public static function run(_root:String):Void {
    for (backend in [ApplicationSimulation.MUJOCO, ApplicationSimulation.DETERMINISTIC]) {
      final generated = ScrewdrivingSceneFixture.loadAssembly();
      final definition = Present.of(generated.missions)[0];
      final first = SceneScrewInvocation.job(ScrewdrivingArtifact.invocation(definition.steps[0]), definition.steps);
      final recovery = first?.recovery;
      if (first == null || recovery == null) throw "Required-fastening check needs two distinct qualified supplies";
      definition.steps = [
        {kind: "screw", extensions: [ScrewdrivingArtifact.screwExtension(Required(first))]},
        definition.steps[1]
      ];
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
        throw 'Required fastening rebuild: ${simulation.error}';
      }
      final mission = materia.process.session.MissionSessionProvider.player(simulation);
      final clock = simulation.activeSession();
      if (mission == null || clock == null) throw "Required fastening lost its program";
      final original = simulation.environmentObject("project:" + first.screw);
      final spare = simulation.environmentObject("project:" + recovery.replacement.screw);
      if (original == null
        || spare == null || original == spare) {
        throw "Required fastening needs both distinct physical screw bodies";
      }
      final injected:Array<String> = [];
      while (!mission.finished && mission.failure == null && clock.simulationTime() < 400) {
        simulation.step();
        final tools = materia.process.session.SimulatedToolsSessionProvider.tools(simulation);
        if (tools == null || ScrewdrivingTools.of(tools).drivers.length != 1)
          throw "Required fastening lost its process observer";
        final setup = @:privateAccess ScrewdrivingTools.of(tools).drivers[0].setups.get(first.slot);
        if (setup != null) {
          final identity = if (setup.screw
            == original) first.screw else if (setup.screw == spare) recovery.replacement.screw else null;
          if (identity != null && !injected.contains(identity)) {
            final before = setup.work;
            setup.work = () -> before() with {damagedLeadIn: true};
            injected.push(identity);
          }
        }
      }
      if (injected.length != 2 || mission.failure == null || mission.alarmCode != RobotCellAlarm.FasteningFailure
        || mission.finished || mission.completed != 0 || mission.stepIndex != 0
        || MissionFastening.require(mission).runs.length
        != 1) {
        throw 'Required fastening must stop before downstream work: backend $backend, failure ${mission.failure}, completed ${mission.completed}, step ${mission.stepIndex}, reports ${MissionFastening.require(mission).runs.length}, injected ${injected.length}';
      }
      final report = MissionFastening.require(mission).runs[0];
      if (!report.finished
        || !report.failed || report.fault != null || report.installed() != null || report.attempts.length
        != 2) {
        throw "Required fastening must preserve its exhausted NOK report and both actual attempts";
      }
      for (attempt in report.attempts) {
        if (attempt.result.outcome != ScrewdriverContract.CROSS_THREAD
          || attempt.result.angle
          <= 0) {
          throw "Each required-fastening NOK must come from a measured cross-thread cycle";
        }
      }
      if (materia.process.session.SimulatedToolsSessionProvider.heldIds(simulation).length
        != 0) {
        throw "Required fastening must finish its qualified rejection before stopping";
      }
      println('Required fastening passed backend $backend at ${clock.simulationTime()}');
    }
  }
}
