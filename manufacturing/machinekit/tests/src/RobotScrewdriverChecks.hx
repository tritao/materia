import machinekit.assembly.PosedParts;
import machinekit.testing.FasteningPreviewFixture;
import machinekit.testing.ScrewdrivingAccessFixture;
import machinekit.testing.ScrewdrivingAssemblyPreviewFixture;
import machinekit.testing.ScrewdrivingOnePreviewFixture;
import machinekit.testing.ScrewdrivingPreviewFixture;
import machinekit.testing.ThreadDrawingPreviewFixture;
import machinekit.testing.ThreadPreviewFixture;
import materia.assembly.AssemblyFrames;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.project.SceneArtifact;

/** CAD, access, thread, and drawing checks migrated from the retired robot-screwdriver example. */
class RobotScrewdriverChecks {
  public static function run():Void {
    ScrewdrivingPreviewFixture.check();
    FasteningPreviewFixture.check();
    ThreadPreviewFixture.check();
    ThreadDrawingPreviewFixture.check();
    ScrewdrivingOnePreviewFixture.check();
    checkAssemblyPreviews();
    checkAccessDiagnostics();
  }

  static function checkAssemblyPreviews():Void {
    var decoded = SceneArtifact.decode(ScrewdrivingAssemblyPreviewFixture.assembly());
    if (decoded.missions == null
      || decoded.missions[0].steps.length != 4) {
      throw "Whole screw mission lost its four fastenings";
    }
    var registered = SceneArtifact.decode(ScrewdrivingAssemblyPreviewFixture.registered());
    if (registered.missions == null || registered.missions[0].steps.length != 5 || registered.missions[0].steps[0].kind
      != "findWork" || registered.missions[0].steps[0].contactWork == null || registered.robotSensors == null
      || [for (sensor in registered.robotSensors) if (sensor.kind == "tool_contact") sensor].length
      != 1) {
      throw "Touch-registration project lost its CAD references, typed sensor or four named fastenings";
    }
    var forceSearch = SceneArtifact.decode(ScrewdrivingAssemblyPreviewFixture.forceSearch());
    if (forceSearch.missions == null || forceSearch.missions[0].screwEntrySearch == null
      || forceSearch.robotSensors == null || [for (sensor in forceSearch.robotSensors) if (sensor.id
      == "arm/tool/force-torque" && sensor.kind == "force_torque") sensor].length
      != 1) {
      throw "Force-search project lost its commissioned sensor profile or CAD fastenings";
    }
    println("Screwdriving assembly CAD mission passed");
  }

  static function checkAccessDiagnostics():Void {
    var design = ScrewdrivingAssemblyPreviewFixture.design();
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
      var access = new ScrewdrivingAccessFixture(design.cell,
        state,
        design.jobs,
        design.staging,
        parts,
        design.scene.metresPerUnit,
        tool);
      var x = replacement.pickup.x;
      var origPickup = replacement.pickup;
      var badPickup:AssemblyFrame = new AssemblyFrame(x + 10, origPickup.y,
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
      var badAccess = new ScrewdrivingAccessFixture(design.cell,
        state,
        badJobs,
        design.staging,
        parts,
        design.scene.metresPerUnit,
        tool);
      var unreachable = badAccess.problem(fastening);
      if (unreachable == null || !unreachable.contains("replacement pickup") || !unreachable.contains("unreachable"))
        throw 'Unreachable reserve has no named access diagnostic: $unreachable';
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
      if (blocked == null || !blocked.contains("controller")
        || !blocked.contains("hits")) {
        throw 'Cell obstruction has no named access diagnostic: $blocked';
      }
      for (i in 1...7) {
        if (state.joint('arm/j$i') != before[i - 1]) throw "Access changed its saved arm pose";
      }
      if (state.joint(feedJoint) != beforeFeed) throw "Access changed its saved feed coordinate";
    });
    println("Screwdriving access: unreachable reserve, actual cell obstruction and coordinate restoration passed");
  }
}
