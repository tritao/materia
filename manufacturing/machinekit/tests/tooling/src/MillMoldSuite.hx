import machinekit.tooling.CastingMoldCad;
import materia.tooling.casting.CastingMoldPlanner;

/** Phase 4 acceptance is a test suite, independent of full artifact export. */
class MillMoldSuite {
  public static function main():Void {
    var small = std.process.Environment.arguments().contains("--small");
    var frame = MillProject.smallFrame();
    if (std.process.Environment.arguments().contains("--column-plan")) {
      MillMoldChecks.columnPlan(frame);
      return;
    }
    var p = small ? CastingMoldPlanner.planSinglePocket(SinglePocketSetup.document())
      : CastingMoldCad.plan(MillMoldSetup.document(frame),
      MillMoldSetup.options(frame));
    var review = CastingMoldCad.review(p);
    if (!small && !std.process.Environment.arguments().contains("--assembly-only")) {
      MillMoldChecks.run(frame, p,
        review);
    }
    var baseScene = machinekit.assembly.AssemblyPreview.scene(CastingMoldCad.assembly(p), "casting-presentation");
    var presentation = machinekit.tooling.ToolingPresentation.casting(p, baseScene, review);
    var scene:materia.project.SceneArtifact.SceneArtifactData = {
      sheets: baseScene.sheets,
      lengthUnit: baseScene.lengthUnit,
      metresPerUnit: baseScene.metresPerUnit,
      parts: baseScene.parts,
      assemblyDefinition: baseScene.assemblyDefinition,
      assemblyState: baseScene.assemblyState,
      presentation: presentation,
      recipeDocument: baseScene.recipeDocument,
      recipeDiagnostics: baseScene.recipeDiagnostics,
      machining: baseScene.machining,
      mobileBase: baseScene.mobileBase,
      missions: baseScene.missions,
      robotTools: baseScene.robotTools,
      robotSensors: baseScene.robotSensors,
      machineMotion: baseScene.machineMotion,
      controllers: baseScene.controllers,
      signals: baseScene.signals,
      project: baseScene.project,
      printing: baseScene.printing,
      wireCutting: baseScene.wireCutting
    };
    var steps = presentation.procedures[0].steps;
    if (steps.length != review.demoldingSteps.length) throw "Casting presentation omitted planned steps";
    for (index in 0...steps.length) {
      if (steps[index].id
        != review.demoldingSteps[index].id) {
        throw "Casting presentation reordered planned steps";
      }
    }
    var assembly = presentation.procedures[1];
    var planned = review.assemblyPlan.steps, byStep = new Map<String, Int>();
    if (assembly.steps.length != planned.length) throw "Presentation changed the assembly operation count";
    for (index in 0...planned.length) {
      var step = planned[index];
      if (assembly.steps[index].id != step.id) throw "Presentation reordered the manufacturing plan";
      for (dependency in step.dependsOn) {
        if (!byStep.exists(dependency)) throw "Unmet planned assembly dependency";
      }
      byStep.set(step.id, index);
      if (step.evidence.kind == materia.tooling.casting.MoldAssemblyPlanner.MoldAssemblyEvidenceKind.ManualOperation) {
        if (step.clearance.x != 0
          || step.clearance.y != 0 || step.clearance.z != 0) {
          throw "Manual operation invented a motion path";
        }
        for (member in materia.presentation.StepMotions.members(assembly.steps[index].action)) {
          if (member.motion.evidence != materia.presentation.AssemblyPresentation.MotionEvidence.Illustrative) {
            throw "Manual operation claims checked motion evidence";
          }
        }
      }
    }
    if (assembly.kind
      != materia.presentation.AssemblyPresentation.ProcedureKind.Assembly) {
      throw "Missing assembly procedure";
    }
    function steelId(id:String):String return switch p.construction {
      case SinglePocket:
        id;
      case SharedBridges:
        materia.tooling.ToolingIds.derive("insert-", id);
    };
    var installed = new Map<String, Int>();
    for (index in 0
      ...assembly.steps.length) {
      for (member in materia.presentation.StepMotions.members(assembly.steps[index].action)) {
        if (installed.exists(member.select.occurrence)) throw "Duplicate installation: " + member.select.occurrence;
        installed.set(member.select.occurrence, index);
      }
    }
    function indexOf(id:String):Int {
      var index = installed.get(id);
      if (index == null) throw "Missing installation: " + id;
      return index;
    }
    var base = p.panels.members[0].panel.id;
    if (indexOf(base) != 0) throw "Assembly must begin with the base";
    for (fixture in p.fixtures) {
      var insert = steelId(fixture.insertId);
      var support = switch fixture.support {
        case OnPanel(id):
          id;
        case OnDatum(volume, _, _):
          volume.id;
      };
      if (!installed.exists(insert) || !installed.exists(support)
        || indexOf(support) >= indexOf(insert)) {
        throw "Steel insert must follow its locating support: " + insert;
      }
      for (fixing in fixture.fixings) {
        if (indexOf(fixing.hardwareId)
          <= indexOf(insert)) {
          throw "Fixings must follow steel placement";
        }
      }
    }
    var definition = scene.assemblyDefinition;
    if (definition == null) throw "Missing mold assembly definition";
    var flat = materia.assembly.AssemblyDefinitionFlattener.flattenView(definition);
    var poses = new Map<String, materia.assembly.AssemblyRecord.AssemblyFrame>();
    for (part in flat.occurrences) {
      if (!installed.exists(part.id)) throw "Assembly omitted occurrence: " + part.id;
      poses.set(part.id, part.initialPose);
    }
    var scenePresentation = scene.presentation;
    if (scenePresentation == null) throw "Missing mold presentation";
    var cursor = projectkit.presentation.PresentationEvaluator.reset(scenePresentation);
    cursor = new projectkit.presentation.PresentationEvaluator.PresentationCursor(cursor.view, cursor.explode,
      assembly.id,
      cursor.step, cursor.progress);
    var initial = projectkit.presentation.PresentationEvaluator.evaluate(definition,
      poses,
      scenePresentation,
      cursor,
      review.fingerprint);
    for (insert in p.document.input.inserts) {
      if (initial.visibility.get(steelId(insert.id))
        != materia.presentation.AssemblyPresentation.VisibilityMode.Hidden) {
        throw "Unplaced steel must be hidden";
      }
    }
    cursor = new projectkit.presentation.PresentationEvaluator.PresentationCursor(cursor.view, cursor.explode,
      cursor.procedure, assembly.steps.length, cursor.progress);
    var complete = projectkit.presentation.PresentationEvaluator.evaluate(definition,
      poses,
      scenePresentation,
      cursor,
      review.fingerprint);
    for (part in flat.occurrences) {
      if (complete.visibility.get(part.id) != materia.presentation.AssemblyPresentation.VisibilityMode.Shown) {
        throw "Completed assembly must show every part";
      }
    }
    materia.project.SceneArtifact.encode(scene);
    var playback = machinekit.tooling.MoldPlayback.frames(p, review, [for (part in flat.occurrences) part.id]);
    var assemblyFrames = playback.filter(entry -> entry.phase
      == machinekit.tooling.MoldPlayback.MoldPlaybackPhase.Assembly);
    if (assemblyFrames.length != planned.length) throw "Playback changed the manufacturing operation count";
    for (index in 0...planned.length) {
      if (assemblyFrames[index].stepId
        != planned[index].id) {
        throw "Playback reordered the manufacturing assembly plan";
      }
    }
    var orphan:materia.tooling.casting.CoreSupport.SupportHardware = {
      id: "orphan-fastener",
      kind: LocatingPin,
      pose: materia.assembly.AssemblyFrames.identity(),
      diameter: 3,
      length: 10
    };
    p.hardware.push(orphan);
    var rejected = false;
    try materia.tooling.casting.MoldAssemblyPlanner.build(p,
      review.assembly,
      review.assemblyMotions,
      review.assemblyGroups.concat(review.permanentGroups)) catch (error:Exception) rejected =
      '$error'.contains("Missing hardware attachment relationship");
    p.hardware.pop();
    if (!rejected) throw "Unclassified hardware received a fallback assembly step";
    println("Casting presentation: planner step order and artifact validation passed");
  }
}
