package materia.process.session;

import materia.process.WeldingArtifact;
import materia.process.screwdriving.ScrewdrivingArtifact;
import materia.process.session.DeclarativeMissionPlayer.DeclarativeMissionJob;
import materia.process.session.MissionCellServices.MissionPower;
import materia.process.simulation.SimulatedWelder;
import materia.project.SceneArtifact.SceneArtifactMobileBase;
import materia.project.SceneArtifact.SceneArtifactMobileEnergy;
import materia.sim.runtime.SessionBuild;
import materia.sim.runtime.SessionClaim.SessionClaimKind;
import materia.sim.runtime.SessionClaim.SessionClaims;
import materia.sim.runtime.SessionController;
import materia.sim.runtime.SessionKey;
import materia.sim.runtime.SessionMember;
import materia.sim.runtime.SessionMembers;
import materia.sim.runtime.SessionOrder;

/** A mobile robot's battery as a member of the session, and the power its mission reads. */
interface MissionPowerMember extends SessionMember {
  function power():MissionPower;
}

/** Builds the battery model of a mobile welding robot. */
typedef MissionPowerFactory = (energy:SceneArtifactMobileEnergy, mobileBase:SceneArtifactMobileBase,
  robot:AssemblyRobot,
  robotIndex:Int, welder:SimulatedWelder) -> MissionPowerMember;

private final class MissionCellServicesSlot {
  public final value:MissionCellServices;

  public function new(value:MissionCellServices) this.value = value;
}

private final class MissionPowerFactorySlot {
  public final value:MissionPowerFactory;

  public function new(escaping value:MissionPowerFactory) this.value = value;

  public static function wrap(escaping value:MissionPowerFactory):Any return MissionPowerFactorySlot(value);
}

private final class PartCarriersSlot {
  public final value:Map<String, SimulationAssemblyParts.SimulationPartCarrier>;

  public function new(value:Map<String, SimulationAssemblyParts.SimulationPartCarrier>) this.value = value;
}

private final class DeclarativeMissionJobSlot {
  public final value:DeclarativeMissionJob;

  public function new(value:DeclarativeMissionJob) this.value = value;

  public static function wrap(value:DeclarativeMissionJob):Any return DeclarativeMissionJobSlot(value);
}

/**
 * Runs one program per robot controller, with the screw feeders, blow feeds and battery it needs, and lays the weld
 * metal of the one program that welds.
 */
class MissionSessionProvider implements RobotSessionProvider {
  public static inline final ID = "missions";
  public static inline final DECLARATIVE_ID = "missions-declarative";
  public static inline final BEADS_ID = "weld-beads";
  public static inline final POWER_ID = "mobile-power";
  /** Declarative `robotMission` overlay supplied by an attached `.job.hxon` document. */
  public static final DECLARATIVE_JOB = SessionKey<DeclarativeMissionJob>("missions.declarativeJob",
    raw -> (raw as? DeclarativeMissionJobSlot)?.value, DeclarativeMissionJobSlot.wrap);
  /** The cell services the application supplies to its missions. */
  public static final SERVICES = SessionKey<MissionCellServices>("missions.services",
    raw -> (raw as? MissionCellServicesSlot)?.value, value -> MissionCellServicesSlot(value));
  /** How the application models a mobile robot's battery. */
  public static final POWER = SessionKey<MissionPowerFactory>("missions.power",
    raw -> (raw as? MissionPowerFactorySlot)?.value, MissionPowerFactorySlot.wrap);
  /** Rendered laser profiler host, when a CAD laser profiler is mounted on the cell. */
  public static final LASER_HOST = SessionKey<MissionLaserHost>("missions.laserHost",
    raw -> raw as? MissionLaserHost);
  /** Press-brake bending and sheet regrip adapter, when physical sheet stocks are present. */
  public static final BENDING = SessionKey<MissionBending.MissionBendingAdapter>("missions.bending",
    raw -> raw as? MissionBending.MissionBendingAdapter);
  /** Custom part carriers by scene id (e.g. physical sheet stocks), overriding rigid objects. */
  public static final PART_CARRIERS =
    SessionKey<Map<String, SimulationAssemblyParts.SimulationPartCarrier>>("missions.partCarriers",
    raw -> (raw as? PartCarriersSlot)?.value, value -> PartCarriersSlot(value));

  public function new() {}

  public function id():String return ID;

  /** The cell's one program, or null when its project ships none; a cell with several programs names one. */
  public static function player(members:SessionMembers, ?controllerId:String):Null<MissionPlayer> {
    final missions = [for (member in members.membersOf(ID)) member as? MissionPlayer
      ?? throw Exception("Expected MissionPlayer session member")];
    if (controllerId != null) {
      for (program in missions) {
        if (program.mission.controllerId == controllerId) return program;
      }
      return null;
    }
    if (missions.length > 1) throw "The cell runs several programs; name the controller whose program is wanted";
    return missions.length == 0 ? null : missions[0];
  }

  /** The project's declarative robotic mission player, or null when none is active. */
  public static function declarativePlayer(members:SessionMembers):Null<DeclarativeMissionPlayer> {
    for (member in members.membersOf(DECLARATIVE_ID)) {
      return member as? DeclarativeMissionPlayer
        ?? throw Exception("Expected DeclarativeMissionPlayer session member");
    }
    return null;
  }

  /** Why the project's declarative mission stopped, or null while it runs or when there is none. */
  public static function declarativeFailure(members:SessionMembers):Null<String>
    return declarativePlayer(members)?.failure;

  /** The battery model of the cell's mobile robot, or null when it has none. */
  public static function power(members:SessionMembers):Null<MissionPowerMember> {
    for (member in members.membersOf(POWER_ID)) {
      return member as? MissionPowerMember
        ?? throw Exception("Expected MissionPowerMember session member");
    }
    return null;
  }

  /** The weld metal the mission has laid, or null when it does not weld. */
  public static function beads(members:SessionMembers):Null<WeldBeads> {
    for (member in members.membersOf(BEADS_ID)) {
      return member as? WeldBeads
        ?? throw Exception("Expected WeldBeads session member");
    }
    return null;
  }

  public function channels(build:SessionBuild, controller:SessionController):Void {
    final robots = RobotSessionBuild.of(build);
    final context = build.context;
    final missions = context?.missions();
    if (missions != null && controller.control != null) {
      if (missions[0].controllerId == controller.id()) robots.preferAssembly(controller);
      for (program in missions) {
        final declared = MissionBending.processChannels(program, controller.control);
        if (declared != null) robots.declareChannels(controller, declared);
      }
    }
  }

  public function controllerBuilt(build:SessionBuild, controller:SessionController, robot:AssemblyRobot):Void {}

  public function environmentBuilt(build:SessionBuild):Void {}

  public function sessionBuilt(build:SessionBuild):Void {
    final robots = RobotSessionBuild.of(build);
    final context = build.context;
    final tools = robots.tools;
    if (tools == null) throw "Missions need the built environment";
    final driverByChannel = build.get(SimulatedToolsSessionProvider.DRIVERS);
    final welderByChannel = build.get(SimulatedToolsSessionProvider.WELDERS);
    if (driverByChannel == null || welderByChannel == null) throw "Missions need the mounted tools";
    final services = build.get(SERVICES);
    final authored = context?.missions();
    final programs:Array<materia.project.SceneArtifact.SceneArtifactMission> = authored ?? [];
    if (programs.length > 0 && services == null) throw "Missions need the cell services";
    var power:Null<MissionPowerMember> = null;
    final cellTools = context == null ? [] : context.robotTools();
    for (work in programs) {
      // Each program runs on its own controller's robot with that controller's tools, feeders and cell I/O.
      final programRobot = work.controllerId == null ? robots.assembly : robots.robotOf(work.controllerId);
      final programIndex = work.controllerId == null ? robots.assemblyIndex : robots.indexOf(work.controllerId);
      if (programRobot == null
        || programIndex == null) {
        throw 'A mission needs the robot of controller "${work.controllerId}"';
      }
      final robotIndex:Int = programIndex;
      final ownTools = [for (tool in cellTools) if (tool.controller == work.controllerId) tool];
      final drivers:Array<materia.process.screwdriving.simulation.SimulatedScrewdriver> = [];
      final welders:Array<SimulatedWelder> = [];
      for (tool in ownTools) {
        final driver = driverByChannel.get(tool.channel);
        final welder = welderByChannel.get(tool.channel);
        if (tool.kind == "screwdriver") {
          if (driver == null) throw 'Screwdriver "${tool.channel}" has no simulated driver';
          drivers.push(driver);
        }
        if (tool.kind == "torch") {
          if (welder == null) throw 'Torch "${tool.channel}" has no simulated welder';
          welders.push(welder);
        }
      }
      if (context == null || services == null) throw "Mission session requires project context and services";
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
          tools.screwFeeders.push(feeder);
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
          tools.blowFeeds.push(delivery);
          deliveries.push(delivery);
          robots.simulation.addStepObserver(delivery);
        }
      }
      final pairedScrews:Map<String, Bool> = [];
      for (step in work.steps) {
        if (step.kind == "screw") {
          final job = materia.process.screwdriving.SceneScrewInvocation.job(ScrewdrivingArtifact.invocation(step),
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
      final welds = [for (step in work.steps) if (step.kind == "weld") step].length > 0;
      final mobileProfile = context.mobileBase();
      final mobileEnergy = mobileProfile?.energy;
      if (welds && mobileProfile != null && mobileEnergy != null) {
        if (welders.length != 1) throw "A powered mobile welding mission needs one simulated welder";
        final factory = build.get(POWER);
        if (factory == null) throw "A powered mobile welding mission needs the cell's power model";
        power = factory(mobileEnergy, mobileProfile, programRobot, robotIndex, welders[0]);
      }
      final player = MissionPlayer(work,
        programRobot,
        {
          simulation: robots.simulation,
          robotIndex: robotIndex,
          timestep: build.timestep,
          obstacles: robots.floorObstacles,
          objects: tools.objectsByScene(),
          project: context,
          cellRobots: robots.assemblyRobots(),
          services: services
        },
        {
          cellInput: robots.signals == null || work.controllerId == null
            ? null : robots.signals.inputFor(work.controllerId),
          cellOutput: robots.signals == null || work.controllerId == null ? null
            : robots.signals.outputFor(work.controllerId),
          cellValueOutput: robots.signals == null || work.controllerId == null ? null
            : robots.signals.valueOutputFor(work.controllerId),
          jointMotionPolicy: null,
          weldAcceleration: robots.virtualWelder || robots.virtualNutrunner ? MissionPlayer.ARM_ACCELERATION
            * materia.robot.simulation.VirtualServoOptions.ACCELERATION_SCALE : MissionPlayer.ARM_ACCELERATION,
          energyPower: power?.power(),
          screwdrivers: drivers,
          screwFeeders: feeders,
          blowFeeds: deliveries,
          partCarriers: build.get(PART_CARRIERS),
          bendingAdapter: build.get(BENDING)
        });
      final laserHost = build.get(LASER_HOST);
      if (laserHost != null) player.setLaserHost(laserHost);
      build.claim(programRobot.robot.id(), SessionClaimKind.Mission);
      build.add(ID, player, SessionOrder.MISSIONS);
      // A program that welds lays the weld metal as its welder deposits it.
      if (welds) {
        final torch = WeldingArtifact.torch([for (tool in ownTools) if (tool.kind == "torch") tool][0]);
        if (welders.length != 1 || torch == null) throw "A mission that welds needs the robot's one simulated welder";
        build.claim(SessionClaims.CELL, SessionClaimKind.Weld);
        build.add(BEADS_ID, WeldBeads(player,
          welders[0],
          robots.simulation,
          build.geometry,
          build.timestep,
          torch.wireDiameterMm,
          torch.depositionEfficiency), SessionOrder.BEADS);
      }
    }

    if (power != null) build.add(POWER_ID, power, SessionOrder.POWER);

    if (programs.length == 0) {
      final declarative = build.get(DECLARATIVE_JOB);
      final assemblyRobot = robots.assembly;
      if (declarative != null && assemblyRobot != null && build.membersOf(DECLARATIVE_ID).length == 0) {
        build.claim(assemblyRobot.robot.id(), SessionClaimKind.Mission);
        build.add(DECLARATIVE_ID, DeclarativeMissionPlayer(declarative, assemblyRobot, build.session),
          SessionOrder.MISSIONS);
      }
    }
  }
}
