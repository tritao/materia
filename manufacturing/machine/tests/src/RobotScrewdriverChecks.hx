import materia.assembly.AssemblyFrames;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.machine.assembly.PosedParts;
import materia.machine.testing.FasteningPreviewFixture;
import materia.machine.testing.ScrewdrivingAccessFixture;
import materia.machine.testing.ScrewdrivingAssemblyPreviewFixture;
import materia.machine.testing.ScrewdrivingOnePreviewFixture;
import materia.machine.testing.ScrewdrivingPreviewFixture;
import materia.machine.testing.ThreadDrawingPreviewFixture;
import materia.machine.testing.ThreadPreviewFixture;
import materia.process.screwdriving.ScrewdrivingArtifact;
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
    final decoded = SceneArtifact.decode(ScrewdrivingAssemblyPreviewFixture.assembly());
    if (decoded.missions == null
      || decoded.missions[0].steps.length != 4) {
      throw "Whole screw mission lost its four fastenings";
    }
    final registered = SceneArtifact.decode(ScrewdrivingAssemblyPreviewFixture.registered());
    if (registered.missions == null || registered.missions[0].steps.length != 5 || registered.missions[0].steps[0].kind
      != "findWork" || registered.missions[0].steps[0].contactWork == null || registered.robotSensors == null
      || [for (sensor in registered.robotSensors) if (sensor.kind == "tool_contact") sensor].length
      != 1) {
      throw "Touch-registration project lost its CAD references, typed sensor or four named fastenings";
    }
    final forceSearch = SceneArtifact.decode(ScrewdrivingAssemblyPreviewFixture.forceSearch());
    if (forceSearch.missions == null || ScrewdrivingArtifact.settings(forceSearch.missions[0]).screwEntrySearch == null
      || forceSearch.robotSensors == null || [for (sensor in forceSearch.robotSensors) if (sensor.id
      == "arm/tool/force-torque" && sensor.kind == "force_torque") sensor].length
      != 1) {
      throw "Force-search project lost its commissioned sensor profile or CAD fastenings";
    }
    println("Screwdriving assembly CAD mission passed");
  }

  static function checkAccessDiagnostics():Void {
    final design = ScrewdrivingAssemblyPreviewFixture.design();
    final robotTools = design.scene.robotTools;
    if (robotTools == null) throw "Access test lost its robot tools";
    final tools = [for (tool in robotTools) if (ScrewdrivingArtifact.screwdriver(tool) != null) tool];
    if (tools.length != 1) throw "Access test lost its screwdriver";
    final tool = tools[0];
    final state = design.state;
    final capacity = ScrewdrivingArtifact.screwdriver(tool);
    if (capacity == null) throw "Access test lost its feed capability";
    final feedJoint = capacity.feedJoint;
    final fastening = design.found.require()[0];
    final selected = [for (job in design.jobs) if (job.fastening == fastening.name()) job][0];
    final recovery = selected.recovery;
    if (recovery == null) throw "Access test lost its reserve";
    final recoveryRejectMember = recovery.rejectMember;
    final recoveryReject = recovery.reject;
    final replacement = recovery.replacement;
    final before = [for (i in 1...7) state.joint('arm/j$i')];
    final beforeFeed = state.joint(feedJoint);
    PosedParts.scope(parts -> {
      final access = ScrewdrivingAccessFixture(design.cell,
        state,
        design.jobs,
        design.staging,
        parts,
        design.scene.metresPerUnit,
        tool);
      final x = replacement.pickup.x;
      final origPickup = replacement.pickup;
      final badPickup:AssemblyFrame = AssemblyFrame(x + 10, origPickup.y,
        origPickup.z, origPickup.qx, origPickup.qy, origPickup.qz, origPickup.qw);
      final badJob:materia.process.screwdriving.SceneScrewDefinition.SceneScrew = {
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
      final badJobs = [for (job in design.jobs) job == selected ? badJob : job];
      final badAccess = ScrewdrivingAccessFixture(design.cell,
        state,
        badJobs,
        design.staging,
        parts,
        design.scene.metresPerUnit,
        tool);
      final unreachable = badAccess.problem(fastening);
      if (unreachable == null || !unreachable.contains("replacement pickup") || !unreachable.contains("unreachable"))
        throw 'Unreachable reserve has no named access diagnostic: $unreachable';
      final controller = state.worldPose("controller");
      final presenter = selected.presenter;
      if (presenter == null) throw "Presented access fixture lost its presenter";
      final pickup = selected.pickup;
      if (pickup == null) throw "Presented access fixture lost its pickup";
      final pick = AssemblyFrames.compose(state.worldPose(presenter),
        AssemblyFrame(pickup.x / design.scene.metresPerUnit, pickup.y / design.scene.metresPerUnit,
        pickup.z / design.scene.metresPerUnit, pickup.qx, pickup.qy, pickup.qz, pickup.qw));
      state.setRootPose("controller", AssemblyFrames.translation(pick.x, pick.y, pick.z));
      final blocked = access.problem(fastening);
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
