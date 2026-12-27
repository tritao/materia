package tests;

import app.Present;
import materia.assembly.AssemblyDefinitionCodec;
import materia.project.CanonicalJson;

/** Run the same transport and engineering invariants on any producer artifact. */
@:access(tests.PresentationRuntimeTests) @:access(app.project.SceneCollision) class PresentationArtifactInvariantTests {
  /** Checks the artifact at `path` on the caller's event runtime. */
  public static function run(path:String, events:haxeon.platform.event.EventPump):Void {
    var session = new app.project.ProjectDocumentSession(false);
    session.openGeneratedProject(new app.project.ProjectArtifactLoader().load(std.fs.Files.read(path).unwrap()), path);
    var definition = session.projectAssemblyDefinition,
      state = session.projectAssemblyState,
      record = session.presentation;
    if (definition == null
      || state == null || record == null) {
      throw "Artifact requires an engineering assembly and presentation";
    }
    var host = haxeon.ui.host.UiHostContext.detached(TestPaths.hostFonts(), events);
    var viewport = new app.ui.EditorPerspectiveViewport("artifact-invariants", session.scene, host);
    viewport.setPresentation(record, definition, session.presentationCenters(), session.assemblyUnitMetres());
    viewport.solvePresentationJoints = session.presentationJointPoses;
    viewport.presentationGeometryFingerprint = session.presentationGeometryFingerprint;
    var controller = viewport.presentation;
    if (controller == null) throw "Missing artifact controller";
    function frame():String {
      viewport.preparePresentationFrame();
      var presented = viewport.presentationFrame();
      if (presented == null) throw "Missing artifact frame";
      return PresentationRuntimeTests.signature(presented);
    }
    function evidence():Null<String> {
      viewport.preparePresentationFrame();
      var result = viewport.presentationFrame();
      if (result == null) throw "Missing evidence frame";
      return result.evidence;
    }
    function engineering():String return AssemblyDefinitionCodec.encode(Present.of(definition))
      + "|" + AssemblyDefinitionCodec.encodeState(Present.of(definition),
      Present.of(state)) + "|" + CanonicalJson.write(session.scene.records()) + "|"
      + CanonicalJson.write(session.assemblyMates.solve(Present.of(definition),
      Present.of(state)).result) + "|" + app.project.SceneCollision.keyOf(session.scene,
      session);
    var before = engineering(), fresh = frame(), checks = 0;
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
        viewport.selectPresentationView(view.id);
        viewport.setPresentationExplode(amount);
        frame();
        check(engineering() == before, "View and explode leave engineering data unchanged");
      }
    }
    for (procedure in record.procedures) {
      for (step in 0...procedure.steps.length + 1) {
        viewport.selectPresentationProcedure(procedure.id);
        for (_ in 0...step) controller.next(false);
        var expected = frame();
        check(engineering() == before, "Procedure leaves engineering data unchanged at step " + step);
        controller.restart();
        for (_ in 0...step) controller.next(false);
        check(frame() == expected, "Restart reproduces step " + step);
        var ahead = Math.min(2, procedure.steps.length - step).toInt();
        var previousStep = controller.cursor.step;
        for (_ in 0...ahead) controller.next(false);
        var advanced = controller.cursor.step - previousStep;
        for (_ in 0...advanced) controller.previous();
        check(frame() == expected, "Previous reproduces step " + step);
      }
    }
    for (procedure in record.procedures) {
      for (index in 0...procedure.steps.length) {
        for (member in materia.presentation.StepMotions.members(procedure.steps[index].action)) {
          if (member.motion.evidence is Checked(_, Failed, _, _)) {
            viewport.selectPresentationProcedure(procedure.id);
            for (_ in 0...index) controller.next(false);
            var blocked = frame(), blockedStep = controller.cursor.step;
            check(evidence() == "Failed", "Negative control displays Failed");
            controller.next();
            controller.advance(1);
            check(controller.cursor.step == blockedStep && frame() == blocked,
              "Failed withdrawal cannot animate or advance");
            var fingerprint = viewport.presentationGeometryFingerprint;
            viewport.presentationGeometryFingerprint = "changed-geometry";
            check(evidence() == "Stale", "Changed geometry displays cached failure as Stale");
            viewport.presentationGeometryFingerprint = fingerprint;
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
