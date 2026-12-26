package app;

import processkit.session.AssemblyRobot;
import processkit.session.SessionBuild;
import processkit.session.SessionClaim.SessionClaimKind;
import processkit.session.SessionClaim.SessionClaims;
import processkit.session.SessionController;
import processkit.session.SessionKey;
import processkit.session.SessionMembers;
import processkit.session.SessionOrder;
import processkit.session.SessionProvider;
import processkit.session.SimulationAssemblyParts;
import toolpathkit.motion.CncProgramPlayer;
import toolpathkit.motion.MachiningStock;
import toolpathkit.motion.ToolpathPlayer;

private class PendingCnc {
  public final robotId:String;
  public final interfaceManaged:Bool;
  public var robot:Null<AssemblyRobot> = null;
  public var input:Null<String->Null<motionkit.event.EventValue>> = null;

  public function new(robotId:String, interfaceManaged:Bool) {
    this.robotId = robotId;
    this.interfaceManaged = interfaceManaged;
  }
}

/** Runs the project's generated CNC job on the controller that owns it, once the stock it cuts exists. */
class CncSessionProvider implements SessionProvider {
  public static inline final ID = "cnc";
  static final PENDING = new SessionKey<PendingCnc>("cnc.pending", raw -> raw as? PendingCnc);

  public function new() {}

  public function id():String return ID;

  /** The project's CNC program player, or null when the project has no CNC job. */
  public static function player(members:SessionMembers):Null<CncProgramPlayer> {
    for (member in members.membersOf(ID)) return member as? CncProgramPlayer
      ?? throw new Exception("Expected CncProgramPlayer session member");
    return null;
  }

  /** Why the project's CNC program stopped, or null while it runs or when there is none. */
  public static function failure(members:SessionMembers):Null<String> {
    var cnc = player(members);
    return cnc == null ? null : cnc.failure;
  }

  /** The stock the project's CNC program is cutting, or null when it cuts none. */
  public static function stock(members:SessionMembers):Null<MachiningStock> {
    var cnc = player(members);
    return cnc == null ? null : cnc.stock;
  }

  /** The player of the project's G-code job, whatever the machine: CNC, print or hot-wire. */
  public static function toolpath(members:SessionMembers):Null<ToolpathPlayer> {
    var cnc = player(members);
    if (cnc != null) return cnc;
    var print = PrintSessionProvider.player(members);
    return print != null ? print : WireCutSessionProvider.player(members);
  }

  public function channels(build:SessionBuild, controller:SessionController):Void {
    var document = build.get(AppSessionProviders.DOCUMENT);
    var job = document == null ? null : document.cncJob;
    if (job == null || !controller.owns(job.controllerId)) return;
    var control = controller.control;
    var interfaceManaged = control != null && control.kind == "cnc" && controller.controllerCount > 1;
    build.claim(controller.robotId, SessionClaimKind.Cnc);
    build.claim(SessionClaims.CELL, SessionClaimKind.Cnc);
    build.declareChannels(controller, CncProgramPlayer.processChannels(job, interfaceManaged));
    build.put(PENDING, new PendingCnc(controller.robotId, interfaceManaged));
  }

  public function controllerBuilt(build:SessionBuild, controller:SessionController, robot:AssemblyRobot):Void {
    var pending = build.get(PENDING);
    if (pending == null || pending.robotId != controller.robotId) return;
    var id = controller.id();
    pending.robot = robot;
    pending.input = build.signals == null || id == null ? null : build.signals.inputFor(id);
  }

  public function environmentBuilt(build:SessionBuild):Void {
    var pending = build.get(PENDING), document = build.get(AppSessionProviders.DOCUMENT), tools = build.tools;
    if (pending == null) return;
    var robot = pending.robot, job = document == null ? null : document.cncJob, context = build.context;
    if (robot == null || job == null || tools == null || context == null || document == null)
      throw "CNC job lost its controller";
    var parts = new SimulationAssemblyParts(build.simulation, [robot], tools.objectsByScene(), context,
      build.get(processkit.session.MissionSessionProvider.PART_CARRIERS));
    var player = new CncProgramPlayer(job,
      robot,
      build.simulation,
      context,
      build.session,
      parts,
      pending.input,
      null,
      pending.interfaceManaged);
    if (pending.interfaceManaged) {
      var cutterOccurrence = job.toolPart == null ? job.spindle : job.toolPart;
      var cutter = robot.part(document.assemblySceneId(cutterOccurrence));
      for (stock in job.stocks)
        parts.get(document.assemblySceneId(stock)).excludeContactWith(cutter.robotIndex, cutter.linkIndex);
    }
    build.add(ID, player, SessionOrder.CNC);
  }

  public function sessionBuilt(build:SessionBuild):Void {}
}
