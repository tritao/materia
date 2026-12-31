package materia.process.screwdriving.session;

import materia.process.screwdriving.SceneScrewInvocation;
import materia.process.screwdriving.ScrewdrivingArtifact;
import materia.process.session.MissionProcessSkill;
import materia.process.session.MissionProcessSkill.MissionProcessHost;
import materia.process.session.MissionProcessSkill.MissionProcessSkillContributor;
import materia.process.session.MissionProcessSkill.MissionProcessSkillFactory;
import materia.process.session.MissionProcessSkill.MissionProgram;
import materia.process.session.RobotSessionBuild;
import materia.process.session.SimulationAssemblyParts;
import materia.project.SceneArtifact.SceneArtifactMissionStep;
import materia.sim.runtime.SessionBuild;

private final class FasteningFactory implements MissionProcessSkillFactory {
  public function new(final devices:MissionFastening.MissionFasteningDevices) {}

  public function create(host:MissionProcessHost):MissionProcessSkill return MissionFastening(devices, host);
}

/** Gives each mission program its fastening skill, with the screw feeders and blow feeds its mission names. */
class ScrewdrivingMissionSkills implements MissionProcessSkillContributor {
  public function new() {}

  public function label(step:SceneArtifactMissionStep):Null<String> {
    if (step.kind != "screw") return null;
    final invocation = ScrewdrivingArtifact.invocation(step);
    if (invocation == null) return null;
    return switch invocation {
      case Snug(_, _):
        "Snug screw";
      case Final(_):
        "Final tightening";
      case Single(_), Required(_):
        null;
    };
  }

  public function prepare(build:SessionBuild, program:MissionProgram):MissionProcessSkillFactory {
    final robots = RobotSessionBuild.of(build);
    final context = build.context;
    if (context == null) throw "Fastening requires project context";
    final work = program.work;
    final programRobot = program.robot;
    final tools = program.simulatedTools;
    final devices = ScrewdrivingTools.of(tools);
    final drivers = [];
    for (tool in program.tools) {
      if (tool.kind != "screwdriver") continue;
      final driver = devices.drivers.find(candidate -> candidate.channels.start == tool.channel);
      if (driver == null) throw 'Screwdriver "${tool.channel}" has no simulated driver';
      drivers.push(driver);
    }
    final feeders:Array<SimulatedScrewFeeder> = [];
    final deliveries:Array<SimulatedBlowFeed> = [];
    final screwdriving = ScrewdrivingArtifact.settings(work);
    final screwFeeders = screwdriving.screwFeeders;
    if (screwFeeders != null) {
      if (drivers.length != 1) throw "Screw feeding needs the program's one mounted screwdriver";
      final feederParts = SimulationAssemblyParts(robots.simulation,
        robots.assemblyRobots(),
        tools.objectsByScene(),
        context);
      for (definition in screwFeeders) {
        final feeder = SimulatedScrewFeeder(definition, robots.simulation, programRobot.runtime, feederParts,
          drivers[0]);
        devices.screwFeeders.push(feeder);
        feeders.push(feeder);
        robots.simulation.addStepObserver(feeder);
      }
    }
    final blowFeeds = screwdriving.blowFeeds;
    if (blowFeeds != null) {
      if (drivers.length != 1) throw "Blow feed needs the program's one mounted screwdriver";
      final parts = SimulationAssemblyParts(robots.simulation, robots.assemblyRobots(), tools.objectsByScene(),
        context);
      for (definition in blowFeeds) {
        final delivery = SimulatedBlowFeed(definition, programRobot.runtime, parts, drivers[0]);
        devices.blowFeeds.push(delivery);
        deliveries.push(delivery);
        robots.simulation.addStepObserver(delivery);
      }
    }
    final pairedScrews:Map<String, Bool> = [];
    for (step in work.steps) {
      if (step.kind == "screw") {
        final job = SceneScrewInvocation.job(ScrewdrivingArtifact.invocation(step),
          work.steps);
        if (job == null
          || drivers.length != 1) {
          throw "A screw mission needs its named screw and one declared screwdriver";
        }
        final identities = [job.screw];
        final recovery = job.recovery;
        if (recovery != null) identities.push(recovery.replacement.screw);
        final holder = drivers[0].holding;
        // Only declared bit/screw couplings exclude mutual contact; fixture contacts remain physical.
        for (identity in identities) {
          if (pairedScrews.exists(identity)) continue;
          final screws = [for (object in tools.objectsByScene()) if (object.id
            == "project:" + identity) object.object];
          if (screws.length
            != 1) {
            throw 'Fastening "${job.fastening}" has no unique independent screw body "$identity"';
          }
          robots.simulation.excludeContactPair(holder.robotIndex, holder.linkIndex, screws[0]);
          pairedScrews.set(identity, true);
        }
      }
    }
    return FasteningFactory({screwdrivers: drivers, screwFeeders: feeders, blowFeeds: deliveries});
  }
}
