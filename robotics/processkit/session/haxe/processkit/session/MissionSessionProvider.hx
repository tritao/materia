package processkit.session;

import materia.project.SceneArtifact.SceneArtifactMobileBase;
import materia.project.SceneArtifact.SceneArtifactMobileEnergy;
import processkit.session.MissionCellServices.MissionPower;
import processkit.session.SessionClaim.SessionClaimKind;
import processkit.session.SessionClaim.SessionClaims;
import processkit.simulation.SimulatedWelder;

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

  public static function wrap(escaping value:MissionPowerFactory):Any return new MissionPowerFactorySlot(value);
}

private final class PartCarriersSlot {
  public final value:Map<String, SimulationAssemblyParts.SimulationPartCarrier>;

  public function new(value:Map<String, SimulationAssemblyParts.SimulationPartCarrier>) this.value = value;
}

/**
 * Runs one program per robot controller, with the screw feeders, blow feeds and battery it needs, and lays the weld
 * metal of the one program that welds.
 */
class MissionSessionProvider implements SessionProvider {
  public static inline final ID = "missions";
  public static inline final BEADS_ID = "weld-beads";
  public static inline final POWER_ID = "mobile-power";
  /** The cell services the application supplies to its missions. */
  public static final SERVICES = new SessionKey<MissionCellServices>("missions.services",
    raw -> (raw as? MissionCellServicesSlot)?.value, value -> new MissionCellServicesSlot(value));
  /** How the application models a mobile robot's battery. */
  public static final POWER = new SessionKey<MissionPowerFactory>("missions.power",
    raw -> (raw as? MissionPowerFactorySlot)?.value, MissionPowerFactorySlot.wrap);
  /** Rendered laser profiler host, when a CAD laser profiler is mounted on the cell. */
  public static final LASER_HOST = new SessionKey<MissionLaserHost>("missions.laserHost",
    raw -> raw as? MissionLaserHost);
  /** Press-brake bending and sheet regrip adapter, when physical sheet stocks are present. */
  public static final BENDING = new SessionKey<MissionBending.MissionBendingAdapter>("missions.bending",
    raw -> raw as? MissionBending.MissionBendingAdapter);
  /** Custom part carriers by scene id (e.g. physical sheet stocks), overriding rigid objects. */
  public static final PART_CARRIERS =
    new SessionKey<Map<String, SimulationAssemblyParts.SimulationPartCarrier>>("missions.partCarriers",
    raw -> (raw as? PartCarriersSlot)?.value, value -> new PartCarriersSlot(value));

  public function new() {}

  public function id():String return ID;

  /** The cell's one program, or null when its project ships none; a cell with several programs names one. */
  public static function player(members:SessionMembers, ?controllerId:String):Null<MissionPlayer> {
    var missions = [for (member in members.membersOf(ID)) member as? MissionPlayer
      ?? throw new Exception("Expected MissionPlayer session member")];
    if (controllerId != null) {
      for (program in missions) {
        if (program.mission.controllerId == controllerId) return program;
      }
      return null;
    }
    if (missions.length > 1) throw "The cell runs several programs; name the controller whose program is wanted";
    return missions.length == 0 ? null : missions[0];
  }

  /** The battery model of the cell's mobile robot, or null when it has none. */
  public static function power(members:SessionMembers):Null<MissionPowerMember> {
    for (member in members.membersOf(POWER_ID)) {
      return member as? MissionPowerMember
        ?? throw new Exception("Expected MissionPowerMember session member");
    }
    return null;
  }

  /** The weld metal the mission has laid, or null when it does not weld. */
  public static function beads(members:SessionMembers):Null<WeldBeads> {
    for (member in members.membersOf(BEADS_ID)) {
      return member as? WeldBeads
        ?? throw new Exception("Expected WeldBeads session member");
    }
    return null;
  }

  public function channels(build:SessionBuild, controller:SessionController):Void {
    var context = build.context;
    var missions = context?.missions();
    if (missions != null && controller.control != null) {
      if (missions[0].controllerId == controller.id()) build.preferAssembly(controller);
      for (program in missions) {
        var declared = MissionBending.processChannels(program, controller.control);
        if (declared != null) build.declareChannels(controller, declared);
      }
    }
  }

  public function controllerBuilt(build:SessionBuild, controller:SessionController, robot:AssemblyRobot):Void {}

  public function environmentBuilt(build:SessionBuild):Void {}

  public function sessionBuilt(build:SessionBuild):Void {
    var context = build.context, tools = build.tools;
    if (tools == null) throw "Missions need the built environment";
    var driverByChannel = build.get(SimulatedToolsSessionProvider.DRIVERS),
      welderByChannel = build.get(SimulatedToolsSessionProvider.WELDERS);
    if (driverByChannel == null || welderByChannel == null) throw "Missions need the mounted tools";
    var services = build.get(SERVICES);
    var authored = context?.missions();
    var programs:Array<materia.project.SceneArtifact.SceneArtifactMission> = authored ?? [];
    if (programs.length > 0 && services == null) throw "Missions need the cell services";
    var power:Null<MissionPowerMember> = null;
    var cellTools = context == null ? [] : context.robotTools();
    for (work in programs) {
      // Each program runs on its own controller's robot with that controller's tools, feeders and cell I/O.
      var programRobot = work.controllerId == null ? build.assembly : build.robotOf(work.controllerId);
      var programIndex = work.controllerId == null ? build.assemblyIndex : build.indexOf(work.controllerId);
      if (programRobot == null
        || programIndex == null) {
        throw 'A mission needs the robot of controller "${work.controllerId}"';
      }
      var robotIndex:Int = programIndex;
      var ownTools = [for (tool in cellTools) if (tool.controller == work.controllerId) tool];
      var drivers:Array<processkit.screwdriving.simulation.SimulatedScrewdriver> = [];
      var welders:Array<SimulatedWelder> = [];
      for (tool in ownTools) {
        var driver = driverByChannel.get(tool.channel), welder = welderByChannel.get(tool.channel);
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
      var feeders:Array<SimulatedScrewFeeder> = [], deliveries:Array<SimulatedBlowFeed> = [];
      var screwFeeders = work.screwFeeders;
      if (screwFeeders != null) {
        if (drivers.length != 1) throw "Screw feeding needs the program's one mounted screwdriver";
        var feederParts = new SimulationAssemblyParts(build.simulation,
          build.assemblyRobots(),
          tools.objectsByScene(),
          context);
        for (definition in screwFeeders) {
          var feeder = new SimulatedScrewFeeder(definition, build.simulation, programRobot.runtime, feederParts,
            drivers[0]);
          tools.screwFeeders.push(feeder);
          feeders.push(feeder);
          build.simulation.addStepObserver(feeder);
        }
      }
      var blowFeeds = work.blowFeeds;
      if (blowFeeds != null) {
        if (drivers.length != 1) throw "Blow feed needs the program's one mounted screwdriver";
        var parts = new SimulationAssemblyParts(build.simulation, build.assemblyRobots(), tools.objectsByScene(),
          context);
        for (definition in blowFeeds) {
          var delivery = new SimulatedBlowFeed(definition, programRobot.runtime, parts, drivers[0]);
          tools.blowFeeds.push(delivery);
          deliveries.push(delivery);
          build.simulation.addStepObserver(delivery);
        }
      }
      var pairedScrews:Map<String, Bool> = [];
      for (step in work.steps) {
        if (step.kind == "screw") {
          var job = materia.project.SceneScrewInvocation.job(step.screw, work.steps);
          if (job == null
            || drivers.length != 1) {
            throw "A screw mission needs its named screw and one declared screwdriver";
          }
          var identities = [job.screw];
          var recovery = job.recovery;
          if (recovery != null) identities.push(recovery.replacement.screw);
          var holder = drivers[0].holding;
          // Only declared bit/screw couplings exclude mutual contact; fixture contacts remain physical.
          for (identity in identities) {
            if (pairedScrews.exists(identity)) continue;
            var screws = [for (object in tools.objectsByScene()) if (object.id
              == "project:" + identity) object.object];
            if (screws.length
              != 1) {
              throw 'Fastening "${job.fastening}" has no unique independent screw body "$identity"';
            }
            build.simulation.excludeContactPair(holder.robotIndex, holder.linkIndex, screws[0]);
            pairedScrews.set(identity, true);
          }
        }
      }
      var welds = [for (step in work.steps) if (step.kind == "weld") step].length > 0;
      var mobileProfile = context.mobileBase();
      var mobileEnergy = mobileProfile?.energy;
      if (welds && mobileProfile != null && mobileEnergy != null) {
        if (welders.length != 1) throw "A powered mobile welding mission needs one simulated welder";
        var factory = build.get(POWER);
        if (factory == null) throw "A powered mobile welding mission needs the cell's power model";
        power = factory(mobileEnergy, mobileProfile, programRobot, robotIndex, welders[0]);
      }
      var player = new MissionPlayer(work,
        programRobot,
        build.simulation,
        robotIndex,
        build.timestep,
        build.floorObstacles,
        tools.objectsByScene(),
        context,
        build.assemblyRobots(),
        services,
        build.signals == null || work.controllerId == null ? null : build.signals.inputFor(work.controllerId),
        build.signals == null || work.controllerId == null ? null : build.signals.outputFor(work.controllerId),
        null,
        build.virtualWelder || build.virtualNutrunner ? MissionPlayer.ARM_ACCELERATION
        * robotkit.simulation.VirtualServoOptions.ACCELERATION_SCALE : MissionPlayer.ARM_ACCELERATION,
        power?.power(),
        drivers,
        feeders,
        deliveries,
        build.get(PART_CARRIERS),
        build.signals == null || work.controllerId == null ? null : build.signals.valueOutputFor(work.controllerId),
        build.get(BENDING));
      var laserHost = build.get(LASER_HOST);
      if (laserHost != null) player.setLaserHost(laserHost);
      build.claim(programRobot.robot.id(), SessionClaimKind.Mission);
      build.add(ID, player, SessionOrder.MISSIONS);
      // A program that welds lays the weld metal as its welder deposits it.
      if (welds) {
        var torch = [for (tool in ownTools) if (tool.kind == "torch") tool][0].torch;
        if (welders.length != 1 || torch == null) throw "A mission that welds needs the robot's one simulated welder";
        build.claim(SessionClaims.CELL, SessionClaimKind.Weld);
        build.add(BEADS_ID, new WeldBeads(player,
          welders[0],
          build.simulation,
          build.geometry,
          build.timestep,
          torch.wireDiameterMm,
          torch.depositionEfficiency), SessionOrder.BEADS);
      }
    }

    if (power != null) build.add(POWER_ID, power, SessionOrder.POWER);
  }
}
