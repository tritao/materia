package materia.machine.screwdriving.ui;

import materia.machine.sim.runtime.SimulationProcessContributor;
import materia.machine.sim.runtime.SimulationProcessContributor.ProcessDevice;
import materia.process.screwdriving.ScrewdrivingArtifact;
import materia.process.screwdriving.session.ScrewdrivingMissionSkills;
import materia.process.screwdriving.session.ScrewdrivingToolContributor;
import materia.process.session.MissionProcessSkill.MissionProcessSkills;
import materia.process.session.SimulatedToolDevice.SimulatedToolContributors;
import materia.project.SceneArtifact.SceneArtifactRobotTool;
import materia.robot.model.RobotModel;
import materia.robot.runtime.RobotRuntimeBlueprint;
import materia.sim.runtime.SessionBuild;
import materia.sim.runtime.SimulationHostSurface.SimulationProjectHost;
import materia.sim.runtime.SimulationHostSurface.SimulationSceneHost;

class ScrewdrivingContributor implements SimulationProcessContributor {
  public function new() {}

  public function prepare(build:SessionBuild, scene:SimulationSceneHost, document:Null<SimulationProjectHost>):Void {
    SimulatedToolContributors.register(build, ScrewdrivingToolContributor());
    MissionProcessSkills.register(build, ScrewdrivingMissionSkills());
  }

  public function sensorKind(tool:SceneArtifactRobotTool):Null<String>
    return tool.kind == "screwdriver" ? materia.robot.tool.ScrewdriverContract.SENSOR_KIND : null;

  public function bindTool(tool:SceneArtifactRobotTool, robotModel:RobotModel, blueprint:RobotRuntimeBlueprint):Bool {
    final driver = ScrewdrivingArtifact.screwdriver(tool);
    if (driver != null) {
      for (name in [driver.feedJoint, driver.spindleJoint]) {
        var index = -1;
        for (i in 0...robotModel.joints.length) {
          if (robotModel.joints[i].id == name) index = i;
        }
        if (index < 0) throw 'Screwdriver process joint "$name" is absent';
        blueprint.processModelJoints.push(index);
      }
      blueprint.addTool(materia.robot.tool.ScrewdriverChannels(tool.channel,
        driver.directionChannel,
        driver.programChannel,
        driver.vacuumChannel));
      return true;
    }

    return false;
  }

  public function configureDevice(binding:ProcessDevice):Void {
    final device = binding.device;
    final blueprint = binding.blueprint;
    if (!binding.virtualNutrunner) return;
    final drivers = [for (tool in binding.tools) if (ScrewdrivingArtifact.screwdriver(tool) != null) tool];
    if (binding.localOnly && drivers.length == 0) return;
    if (binding.virtualWelder) throw "One virtual controller cannot have welding and nutrunner profiles together";
    if (drivers.length != 1 || device == null) throw "A virtual nutrunner needs exactly one screwdriver";
    final tool = drivers[0];
    final driver = ScrewdrivingArtifact.screwdriver(tool);
    if (driver == null) throw "Virtual nutrunner capability is missing";
    // Process-owned axes are measured in the physical load, not emulated arm servo commands.
    device.actuators = [for (actuator in device.actuators)
      if (!blueprint.processModelJoints.contains(actuator.jointIndex)) actuator];
    materia.process.screwdriving.simulation.VirtualNutrunnerSupply.configure(device,
      blueprint,
      {
        start: tool.channel,
        direction: driver.directionChannel,
        program: driver.programChannel,
        vacuum: driver.vacuumChannel
      },
      materia.process.screwdriving.ScrewdriverFrames.MAXIMUM_SILENCE);
  }
}
