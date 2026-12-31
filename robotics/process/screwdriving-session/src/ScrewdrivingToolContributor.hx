package materia.process.screwdriving.session;

import materia.process.screwdriving.simulation.VirtualNutrunnerSupply;
import materia.process.session.SimulatedToolDevice.SimulatedToolContributor;
import materia.process.session.SimulatedToolDevice.SimulatedToolMount;
import materia.project.SceneArtifact.SceneArtifactRobotTool;

/** Mounts `screwdriver` robot tools as simulated screwdrivers. */
class ScrewdrivingToolContributor implements SimulatedToolContributor {
  public function new() {}

  public function handles(tool:SceneArtifactRobotTool):Bool return tool.kind == "screwdriver";

  public function mount(mount:SimulatedToolMount):Void {
    final robots = mount.robots;
    final tool = mount.tool;
    final devices = ScrewdrivingTools.of(mount.tools);
    final driver = devices.driverFor(robots.simulation, mount.robot, mount.robotIndex, tool, mount.project);
    if (robots.virtualNutrunner) {
      final sensor = tool.sensor;
      if (sensor == null) throw 'Screwdriver tool "${tool.channel}" has no sensor';
      driver.supply = VirtualNutrunnerSupply(robots.simulation,
        mount.robot.runtime,
        {
          robotIndex: mount.robotIndex,
          sensorId: sensor,
          blueprint: mount.robot.blueprint,
          channels: driver.channels,
          feedJoint: driver.feedJoint,
          spindleJoint: driver.spindleJoint
        });
    }
    devices.drivers.push(driver);
    robots.simulation.addStepObserver(driver);
  }
}
