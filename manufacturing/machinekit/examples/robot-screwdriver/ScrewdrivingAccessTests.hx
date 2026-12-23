import machinekit.assembly.PosedParts;
import materia.assembly.AssemblyFrames;
import materia.assembly.AssemblyRecord.AssemblyFrame;

/** Access must reject missing reach and actual cell obstruction, while restoring design coordinates. */
class ScrewdrivingAccessTests {
  public static function run():Void {
    var design = ScrewdrivingAssemblyPreview.design();
    var robotTools = design.scene.robotTools;
    if (robotTools == null) throw "Access test lost its robot tools";
    var tools = [for (tool in robotTools) if (tool.screwdriver != null) tool];
    if (tools.length != 1) throw "Access test lost its screwdriver";
    var tool = tools[0], state = design.state, capacity = tool.screwdriver;
    if (capacity == null) throw "Access test lost its feed capability";
    var feedJoint = capacity.feedJoint;
    var fastening = design.found.require()[0],
      selected = [for (job in design.jobs) if (job.fastening == fastening.name()) job][0];
    var recovery = selected.recovery;
    if (recovery == null) throw "Access test lost its reserve";
    var recoveryRejectMember = recovery.rejectMember;
    var recoveryReject = recovery.reject;
    var replacement = recovery.replacement;
    var before = [for (i in 1...7) state.joint('arm/j$i')], beforeFeed = state.joint(feedJoint);
    PosedParts.scope(parts -> {
      var access = new ScrewdrivingAccess(design.cell,
        state,
        design.jobs,
        design.staging,
        parts,
        design.scene.metresPerUnit,
        tool);
      var x = replacement.pickup.x;
      var origPickup = replacement.pickup;
      var badPickup:materia.assembly.AssemblyRecord.AssemblyFrame = new AssemblyFrame(x + 10, origPickup.y,
        origPickup.z, origPickup.qx, origPickup.qy, origPickup.qz, origPickup.qw);
      var badJob:materia.project.SceneScrewDefinition.SceneScrew = {
        fastening: selected.fastening,
        screw: selected.screw,
        frame: selected.frame,
        threadFace: selected.threadFace,
        presenter: selected.presenter,
        presentSensor: selected.presentSensor,
        socket: selected.socket,
        pickup: selected.pickup,
        entry: selected.entry,
        seat: selected.seat,
        hole: selected.hole,
        leadMm: selected.leadMm,
        hand: selected.hand,
        slot: selected.slot,
        program: selected.program,
        simulation: selected.simulation,
        approach: selected.approach,
        recovery: {
          replacement: {
            screw: replacement.screw,
            presenter: replacement.presenter,
            presentSensor: replacement.presentSensor,
            pickup: badPickup
          },
          rejectMember: recoveryRejectMember,
          reject: recoveryReject
        },
        delivery: selected.delivery,
        clamped: selected.clamped
      };
      var badJobs = [for (job in design.jobs) job == selected ? badJob : job];
      var badAccess = new ScrewdrivingAccess(design.cell,
        state,
        badJobs,
        design.staging,
        parts,
        design.scene.metresPerUnit,
        tool);
      var unreachable = badAccess.problem(fastening);
      if (unreachable == null || unreachable.indexOf("replacement pickup") < 0 || unreachable.indexOf("unreachable")
        < 0) throw 'Unreachable reserve has no named access diagnostic: $unreachable';
      var controller = state.worldPose("controller");
      var presenter = selected.presenter;
      if (presenter == null) throw "Presented access fixture lost its presenter";
      var pickup = selected.pickup;
      if (pickup == null) throw "Presented access fixture lost its pickup";
      var pick = AssemblyFrames.compose(state.worldPose(presenter),
        new AssemblyFrame(pickup.x / design.scene.metresPerUnit, pickup.y / design.scene.metresPerUnit,
        pickup.z / design.scene.metresPerUnit, pickup.qx, pickup.qy, pickup.qz, pickup.qw));
      state.setRootPose("controller", AssemblyFrames.translation(pick.x, pick.y, pick.z));
      var blocked = access.problem(fastening);
      state.setRootPose("controller", controller);
      if (blocked == null || blocked.indexOf("controller") < 0
        || blocked.indexOf("hits") < 0) throw 'Cell obstruction has no named access diagnostic: $blocked';
      for (i in 1...7) if (state.joint('arm/j$i') != before[i - 1]) throw "Access changed its saved arm pose";
      if (state.joint(feedJoint) != beforeFeed) throw "Access changed its saved feed coordinate";
    });
    trace("Screwdriving access: unreachable reserve, actual cell obstruction and coordinate restoration passed");
  }
}
