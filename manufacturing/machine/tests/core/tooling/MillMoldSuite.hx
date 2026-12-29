import materia.machine.tooling.CastingMoldCad;
import materia.tooling.casting.CastingMoldPlanner;

/** Phase 4 acceptance is a test suite, independent of full artifact export. */
class MillMoldSuite {
  public static function main():Void {
    final small = std.process.Environment.arguments().contains("--small");
    final frame = MillProject.smallFrame();
    if (std.process.Environment.arguments().contains("--column-plan")) {
      MillMoldChecks.columnPlan(frame);
      return;
    }
    final p = small ? CastingMoldPlanner.planSinglePocket(SinglePocketSetup.document())
      : CastingMoldCad.plan(MillMoldSetup.document(frame),
      MillMoldSetup.options(frame));
    final review = CastingMoldCad.review(p);
    if (!small && !std.process.Environment.arguments().contains("--assembly-only")) {
      MillMoldChecks.run(frame, p,
        review);
    }
    final baseScene = materia.machine.assembly.AssemblyPreview.scene(CastingMoldCad.assembly(p),
      "casting-presentation");
    final presentation = materia.machine.tooling.ToolingPresentation.casting(p, baseScene, review);
    final scene:materia.project.SceneArtifact.SceneArtifactData = {
      extensions: baseScene.extensions,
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
    final steps = presentation.procedures[0].steps;
    if (steps.length != review.demoldingSteps.length) throw "Casting presentation omitted planned steps";
    for (index in 0...steps.length) {
      if (steps[index].id
        != review.demoldingSteps[index].id) {
        throw "Casting presentation reordered planned steps";
      }
    }
    final assembly = presentation.procedures[1];
    final planned = review.assemblyPlan.steps;
    final byStep = Map<String, Int>();
    if (assembly.steps.length != planned.length) throw "Presentation changed the assembly operation count";
    for (index in 0...planned.length) {
      final step = planned[index];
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
    final installed = Map<String, Int>();
    for (index in 0
      ...assembly.steps.length) {
      for (member in materia.presentation.StepMotions.members(assembly.steps[index].action)) {
        if (installed.exists(member.select.occurrence)) throw "Duplicate installation: " + member.select.occurrence;
        installed.set(member.select.occurrence, index);
      }
    }
    function indexOf(id:String):Int {
      final index = installed.get(id);
      if (index == null) throw "Missing installation: " + id;
      return index;
    }
    final base = p.panels.members[0].panel.id;
    if (indexOf(base) != 0) throw "Assembly must begin with the base";
    for (fixture in p.fixtures) {
      final insert = steelId(fixture.insertId);
      final support = switch fixture.support {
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
    final definition = scene.assemblyDefinition;
    if (definition == null) throw "Missing mold assembly definition";
    final flat = materia.assembly.AssemblyDefinitionFlattener.flattenView(definition);
    final poses = Map<String, materia.assembly.AssemblyRecord.AssemblyFrame>();
    for (part in flat.occurrences) {
      if (!installed.exists(part.id)) throw "Assembly omitted occurrence: " + part.id;
      poses.set(part.id, part.initialPose);
    }
    final scenePresentation = scene.presentation;
    if (scenePresentation == null) throw "Missing mold presentation";
    var cursor = materia.project.presentation.PresentationEvaluator.reset(scenePresentation);
    cursor = materia.project.presentation.PresentationEvaluator.PresentationCursor(cursor.view, cursor.explode,
      assembly.id,
      cursor.step, cursor.progress);
    final initial = materia.project.presentation.PresentationEvaluator.evaluate(definition,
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
    cursor = materia.project.presentation.PresentationEvaluator.PresentationCursor(cursor.view, cursor.explode,
      cursor.procedure, assembly.steps.length, cursor.progress);
    final complete = materia.project.presentation.PresentationEvaluator.evaluate(definition,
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
    final playback = materia.machine.tooling.MoldPlayback.frames(p, review, [for (part in flat.occurrences) part.id]);
    final assemblyFrames = playback.filter(entry -> entry.phase
      == materia.machine.tooling.MoldPlayback.MoldPlaybackPhase.Assembly);
    if (assemblyFrames.length != planned.length) throw "Playback changed the manufacturing operation count";
    for (index in 0...planned.length) {
      if (assemblyFrames[index].stepId
        != planned[index].id) {
        throw "Playback reordered the manufacturing assembly plan";
      }
    }
    final orphan:materia.tooling.casting.CoreSupport.SupportHardware = {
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
