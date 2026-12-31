package tests;

import app.Present;
import materia.assembly.AssemblyDefinitionCodec;
import materia.machine.artifacts.MachineArtifacts;
import materia.project.CanonicalJson;
import materia.project.SceneArtifactExtension.SceneArtifactValidation;
import materia.sim.blueprint.presentation.ui.AssemblyPresentationHost;
import materia.sim.blueprint.presentation.ui.AssemblyPresentationStore;
import materia.sim.ui.EditorSceneSimulationHost;
import materia.sim.ui.SimulationHostService.SimulationHostServices;

/** Run the same transport and engineering invariants on any producer artifact. */
@:access(tests.PresentationRuntimeTests) class PresentationArtifactInvariantTests {
  /** Checks the artifact at `path` on the caller's event runtime. */
  public static function run(path:String, events:haxeon.platform.event.EventPump):Void {
    final session = app.project.ProjectDocumentSession(false);
    session.openGeneratedProject(MachineArtifacts.artifactLoader(SkipExtensions)
      .load(std.fs.Files.read(path).unwrap()), path);
    final definition = session.projectAssemblyDefinition;
    final state = session.projectAssemblyState;
    final record = session.presentation;
    if (definition == null
      || state == null || record == null) {
      throw "Artifact requires an engineering assembly and presentation";
    }
    final host = haxeon.ui.host.UiHostContext.detached(TestPaths.hostFonts(), events);
    final viewport = app.viewport.EditorPerspectiveViewport("artifact-invariants", session.scene, host);
    final vpHost = AssemblyPresentationHost.of(viewport.presentationHost);
    if (vpHost == null) throw "Missing AssemblyPresentationHost";
    vpHost.setPresentation(viewport, {
      record: record,
      definition: definition,
      centers: session.presentationCenters(),
      scale: session.assemblyUnitMetres()
    });
    vpHost.solveJoints = AssemblyPresentationStore.of(session).jointPoses;
    vpHost.setGeometryFingerprint(session.presentationGeometryFingerprint);
    final controller = vpHost.controller;
    if (controller == null) throw "Missing artifact controller";
    function frame():String {
      viewport.preparePresentationFrame();
      final presented = vpHost.frame();
      if (presented == null) throw "Missing artifact frame";
      return PresentationRuntimeTests.signature(presented);
    }
    function evidence():Null<String> {
      viewport.preparePresentationFrame();
      final result = vpHost.frame();
      if (result == null) throw "Missing evidence frame";
      return result.evidence;
    }
    function engineering():String return AssemblyDefinitionCodec.encode(Present.of(definition))
      + "|" + AssemblyDefinitionCodec.encodeState(Present.of(definition),
      Present.of(state)) + "|" + CanonicalJson.write(session.scene.records()) + "|"
      + materia.sim.runtime.SceneCollision.keyOf(EditorSceneSimulationHost.of(session.scene),
      Present.of(session.extensions.get(SimulationHostServices.PROJECT)),
      session.generation);
    final before = engineering();
    final fresh = frame();
    var checks = 0;
    function check(ok:Bool, message:String):Void {
      checks++;
      if (!ok) throw path + ": " + message;
    }
    defer {
      viewport.dispose();
      session.dispose();
    }
    for (view in record.views) {
      for (amount in [0.0, 1.0]) {
        vpHost.selectView(view.id, viewport);
        vpHost.setExplode(amount, viewport);
        frame();
        check(engineering() == before, "View and explode leave engineering data unchanged");
      }
    }
    for (procedure in record.procedures) {
      for (step in 0...procedure.steps.length + 1) {
        vpHost.selectProcedure(procedure.id, viewport);
        for (_ in 0...step) controller.next(false);
        final expected = frame();
        check(engineering() == before, "Procedure leaves engineering data unchanged at step " + step);
        controller.restart();
        for (_ in 0...step) controller.next(false);
        check(frame() == expected, "Restart reproduces step " + step);
        final ahead = Math.min(2, procedure.steps.length - step).toInt();
        final previousStep = controller.cursor.step;
        for (_ in 0...ahead) controller.next(false);
        final advanced = controller.cursor.step - previousStep;
        for (_ in 0...advanced) controller.previous();
        check(frame() == expected, "Previous reproduces step " + step);
      }
    }
    for (procedure in record.procedures) {
      for (index in 0...procedure.steps.length) {
        for (member in materia.presentation.StepMotions.members(procedure.steps[index].action)) {
          if (member.motion.evidence is Checked(_, Failed, _, _)) {
            vpHost.selectProcedure(procedure.id, viewport);
            for (_ in 0...index) controller.next(false);
            final blocked = frame();
            final blockedStep = controller.cursor.step;
            check(evidence() == "Failed", "Negative control displays Failed");
            controller.next();
            controller.advance(1);
            check(controller.cursor.step == blockedStep && frame() == blocked,
              "Failed withdrawal cannot animate or advance");
            final fingerprint = vpHost.geometryFingerprint();
            vpHost.setGeometryFingerprint("changed-geometry");
            check(evidence() == "Stale", "Changed geometry displays cached failure as Stale");
            vpHost.setGeometryFingerprint(fingerprint);
          }
        }
      }
    }
    viewport.resetPresentation();
    check(frame() == fresh, "Reset returns to the fresh-open frame");
    check(session.document.history.undoCount == 0, "Presentation transport creates no document edits");
    println('Artifact presentation: $checks checks passed: $path');
  }
}
