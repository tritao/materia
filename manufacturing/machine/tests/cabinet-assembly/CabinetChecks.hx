import materia.cad.modeling.AssemblyState;
import materia.machine.component.ComponentDetail;
import materia.machine.process.assembly.AssemblyRecipe;
import materia.machine.process.assembly.AssemblyRecipe.AssemblyRun;
import materia.project.SceneArtifact;

class CabinetChecks {
  static function require(ok:Bool, message:String):Void {
    if (!ok) throw message;
  }
  static function rejects(action:() -> Void, message:String):Void {
    var rejected = false;
    try action() catch (_:Exception) rejected = true;
    require(rejected, message);
  }
  static function near(actual:Float, expected:Float, message:String):Void
    require(Math.abs(actual - expected) < 1e-6, '$message: $actual != $expected');

  public static function run():Void {
    final product = CabinetProduct();
    final recipe = product.recipe();
    require(recipe.data.operations.length == 36, "Expected the complete 36-operation cabinet recipe");
    require(product.connections.length == 8, "Expected eight identified harness connections");
    require(product.members.length == 57, "Expected all product occurrences, including fasteners and supports");
    final roundtrip = AssemblyRecipe.decode(recipe.encode());
    require(roundtrip.ordered().length == recipe.ordered().length, "Recipe JSON lost operations");
    final cyclic = AssemblyRecipe.decode(recipe.encode());
    cyclic.operation("fixture-backplate").requires.push("accept-product");
    rejects(() -> cyclic.validate(), "Recipe must reject a dependency cycle");
    final badPart = AssemblyRecipe.decode(recipe.encode());
    badPart.operation("place-controller").parts.push("missing-module");
    rejects(() -> badPart.validate(), "Recipe must reject unknown part references");
    final badTool = AssemblyRecipe.decode(recipe.encode());
    badTool.operation("place-controller").tools.push("missing-tool");
    rejects(() -> badTool.validate(), "Recipe must reject unknown tooling");
    // Authoring and UI snapshots must not change a live run's prerequisites,
    // tolerances or final acceptance after that execution has been bound.
    var editable = AssemblyRecipe.decode(recipe.encode());
    final bound = AssemblyRun(editable, "simulation");
    final identity = bound.recipeSha256;
    editable.operation("place-controller").requires.truncate(0);
    final editableCheck = editable.operation("place-controller").checks[0];
    editable.operation("place-controller").checks[0] = {
      id: editableCheck.id,
      kind: editableCheck.kind,
      subject: editableCheck.subject,
      positionToleranceMm: 100,
      angleToleranceRad: editableCheck.angleToleranceRad,
      fasteningPolicy: editableCheck.fasteningPolicy,
      fasteningTorqueSource: editableCheck.fasteningTorqueSource,
      fasteningScope: editableCheck.fasteningScope,
      fasteningRetention: editableCheck.fasteningRetention,
      fasteningLeadInM: editableCheck.fasteningLeadInM,
      planningFastening: editableCheck.planningFastening
    };
    bound.recipe.operation("place-controller").requires.truncate(0);
    final initialReady = bound.ready();
    initialReady[0].requires.push("accept-product");
    require(bound.ready().length == 1 && bound.ready()[0].id == "fixture-backplate",
      "Editing a returned operation must not change readiness");
    final boundPlace = recipe.operation("place-controller");
    rejects(() -> bound.complete(boundPlace.id, "simulation", CabinetAssembly.demonstrationEvidence(boundPlace)),
      "Edits to authoring or recipe views must not bypass execution prerequisites");
    for (id in ["fixture-backplate", "supports-controller"])
      bound.complete(id, "simulation", CabinetAssembly.demonstrationEvidence(recipe.operation(id)));
    for (operation in bound.ready()) {
      if (operation.id == boundPlace.id) {
        final readyCheck = operation.checks[0];
        operation.checks[0] = {
          id: readyCheck.id,
          kind: readyCheck.kind,
          subject: readyCheck.subject,
          positionToleranceMm: 100,
          angleToleranceRad: readyCheck.angleToleranceRad,
          fasteningPolicy: readyCheck.fasteningPolicy,
          fasteningTorqueSource: readyCheck.fasteningTorqueSource,
          fasteningScope: readyCheck.fasteningScope,
          fasteningRetention: readyCheck.fasteningRetention,
          fasteningLeadInM: readyCheck.fasteningLeadInM,
          planningFastening: readyCheck.planningFastening
        };
      }
    }
    final boundCheck = bound.recipe.operation(boundPlace.id).checks[0];
    bound.recipe.operation(boundPlace.id).checks[0] = {
      id: boundCheck.id,
      kind: boundCheck.kind,
      subject: boundCheck.subject,
      positionToleranceMm: 100,
      angleToleranceRad: boundCheck.angleToleranceRad,
      fasteningPolicy: boundCheck.fasteningPolicy,
      fasteningTorqueSource: boundCheck.fasteningTorqueSource,
      fasteningScope: boundCheck.fasteningScope,
      fasteningRetention: boundCheck.fasteningRetention,
      fasteningLeadInM: boundCheck.fasteningLeadInM,
      planningFastening: boundCheck.planningFastening
    };
    final unacceptable = CabinetAssembly.demonstrationEvidence(boundPlace);
    final unacceptableFirst = unacceptable[0];
    unacceptable[0] = {
      checkId: unacceptableFirst.checkId,
      passed: unacceptableFirst.passed,
      positionErrorMm: 0.51,
      angleErrorRad: unacceptableFirst.angleErrorRad,
      fasteningAcquisitions: unacceptableFirst.fasteningAcquisitions,
      fasteningRetentionAcquisitions: unacceptableFirst.fasteningRetentionAcquisitions,
      fasteningStart: unacceptableFirst.fasteningStart,
      planningFastening: unacceptableFirst.planningFastening
    };
    rejects(() -> bound.complete(boundPlace.id, "simulation", unacceptable),
      "Edits to authoring and returned checks must not relax a live tolerance");
    bound.complete(boundPlace.id, "simulation", CabinetAssembly.demonstrationEvidence(boundPlace));
    editable.data.operations.truncate(0);
    editable = AssemblyRecipe({
      version: editable.data.version,
      product: "changed-product",
      lengthUnit: editable.data.lengthUnit,
      parts: editable.data.parts,
      tools: editable.data.tools,
      connections: editable.data.connections,
      operations: []
    });
    final boundReport = switch std.json.Json.parse(bound.report()).unwrap() {
      case Object(obj): obj;
      case _: throw "Bound report needs a JSON object";
    };
    final reportProduct = switch boundReport.field("product") {
      case Text(s): s;
      case _: "";
    };
    final reportSha = switch boundReport.field("recipeSha256") {
      case Text(s): s;
      case _: "";
    };
    final expectedSha = std.crypto.Sha256.digest(std.bytes.Bytes.ofString(bound.recipe.encode())).toHex();
    require(!bound.finished() && reportProduct == recipe.data.product && reportSha == identity
      && identity == expectedSha,
      "Execution reports must retain the bound recipe and completion rules after authoring edits");
    final run = AssemblyRun(recipe, "simulation");
    require(run.ready().length == 1 && run.ready()[0].id == "fixture-backplate",
      "Only fixture setup should initially be ready");
    final place = recipe.operation("place-controller");
    rejects(() -> run.complete(place.id, "simulation", CabinetAssembly.demonstrationEvidence(place)),
      "Cannot place before supports");
    for (id in ["fixture-backplate", "supports-controller"]) {
      run.complete(id, "simulation",
        CabinetAssembly.demonstrationEvidence(recipe.operation(id)));
    }
    final badPose = CabinetAssembly.demonstrationEvidence(place);
    final badPoseFirst = badPose[0];
    badPose[0] = {
      checkId: badPoseFirst.checkId,
      passed: badPoseFirst.passed,
      positionErrorMm: 0.51,
      angleErrorRad: badPoseFirst.angleErrorRad,
      fasteningAcquisitions: badPoseFirst.fasteningAcquisitions,
      fasteningRetentionAcquisitions: badPoseFirst.fasteningRetentionAcquisitions,
      fasteningStart: badPoseFirst.fasteningStart,
      planningFastening: badPoseFirst.planningFastening
    };
    rejects(() -> run.complete(place.id, "simulation", badPose), "Misaligned placement must fail acceptance");
    badPose[0] = {
      checkId: badPoseFirst.checkId,
      passed: badPoseFirst.passed,
      positionErrorMm: Math.NaN,
      angleErrorRad: badPoseFirst.angleErrorRad,
      fasteningAcquisitions: badPoseFirst.fasteningAcquisitions,
      fasteningRetentionAcquisitions: badPoseFirst.fasteningRetentionAcquisitions,
      fasteningStart: badPoseFirst.fasteningStart,
      planningFastening: badPoseFirst.planningFastening
    };
    rejects(() -> run.complete(place.id, "simulation", badPose), "Non-finite measurements must fail acceptance");
    rejects(() -> run.complete(place.id, "walkthrough", CabinetAssembly.demonstrationEvidence(place)),
      "Synthetic evidence must not enter a simulation run");
    run.complete(place.id, "simulation", CabinetAssembly.demonstrationEvidence(place));
    final fasten = recipe.operation("fasten-controller");
    final evidence = CabinetAssembly.demonstrationEvidence(fasten);
    rejects(() -> run.complete(fasten.id, "simulation", evidence),
      "Boolean fastener evidence must not bypass unknown joint limits or measured screwdriving");
    final evidenceSecond = evidence[1];
    evidence[1] = {
      checkId: evidenceSecond.checkId,
      passed: false,
      positionErrorMm: evidenceSecond.positionErrorMm,
      angleErrorRad: evidenceSecond.angleErrorRad,
      fasteningAcquisitions: evidenceSecond.fasteningAcquisitions,
      fasteningRetentionAcquisitions: evidenceSecond.fasteningRetentionAcquisitions,
      fasteningStart: evidenceSecond.fasteningStart,
      planningFastening: evidenceSecond.planningFastening
    };
    rejects(() -> run.complete(fasten.id, "simulation", evidence),
      "A failed screw must keep the whole operation pending");
    require(!run.completed().contains(fasten.id), "Failed evidence must not partially complete an operation");
    final demonstration = AssemblyRun(recipe, "walkthrough");
    for (op in recipe.ordered()) {
      demonstration.complete(op.id, "walkthrough",
        CabinetAssembly.demonstrationEvidence(op));
    }
    require(demonstration.finished(), "Complete walkthrough must reach final acceptance");
    rejects(() -> demonstration.complete(place.id, "walkthrough", CabinetAssembly.demonstrationEvidence(place)),
      "Cannot complete an operation twice");
    final removed = demonstration.invalidate("fasten-controller");
    require(removed.contains("test-backplate") && removed.contains("accept-product")
      && !demonstration.finished(),
      "Rework must invalidate dependent inspections, tests and final acceptance");
    require(demonstration.completed().contains("fasten-drive-x"), "Rework should preserve independent assemblies");
    final actions:Array<{kind:String, id:String}> = [];
    for (_ in 0...recipe.data.operations.length) actions.push({kind: "action", id: "next"});
    var ui = CabinetUiExtension.render(materia.project.CanonicalJson.toJsonValue({
      protocol: "materia.project-ui.v1",
      actions: actions
    }));
    require(!ui.panel.actions[0].enabled, "Inspector must stop at the end of the recipe");
    actions.push({kind: "action", id: "reset"});
    ui = CabinetUiExtension.render(materia.project.CanonicalJson.toJsonValue({
      protocol: "materia.project-ui.v1",
      actions: actions
    }));
    require(ui.panel.rows[1].text == "0/36 operations reviewed", "Inspector reset must replay deterministically");

    // Mechanical poses are calculated from real mating frames, rather than copied target coordinates.
    final assembly = product.assembly();
    final state = AssemblyState(assembly.definition());
    state.forwardKinematics();
    for (entry in product.members) {
      final actual = state.worldPose(entry.id);
      near(actual.x, entry.target.x, entry.id + " x");
      near(actual.y, entry.target.y, entry.id + " y");
      near(actual.z, entry.target.z, entry.id + " z");
    }
    for (connection in product.connections) {
      var harness = state.worldConnector(connection.harness, "from");
      var endpoint = state.worldConnector(connection.from.part, connection.from.connector);
      near(harness.x, endpoint.x, connection.id + " from x");
      near(harness.y, endpoint.y, connection.id + " from y");
      near(harness.z, endpoint.z, connection.id + " from z");
      harness = state.worldConnector(connection.harness, "to");
      endpoint = state.worldConnector(connection.to.part, connection.to.connector);
      near(harness.x, endpoint.x, connection.id + " to x");
      near(harness.y, endpoint.y, connection.id + " to y");
      near(harness.z, endpoint.z, connection.id + " to z");
    }
    final preview = product.plate.geometry();
    final envelope = product.plate.geometry(ComponentDetail.Envelope);
    {
      defer {
        preview.close();
        envelope.close();
      }
      require(preview.volume() < envelope.volume(), "Backplate clearance holes must remove physical material");
      near(preview.volume(), 340 * 300 * 3 - (4 * Math.PI * 1.7 * 1.7 + 12 * Math.PI * 1.25 * 1.25) * 3,
        "Backplate hole volume");
    }
    // Use the shared CAD discovery path, including its named thread and solid
    // clearance checks; nominal hole diameter alone cannot create a fastening.
    final fasteningMap = materia.machine.screwdriving.Fastenings.find(product.controllerMountingAssembly()).require();
    require(fasteningMap.length == 2, "Controller mounting needs two discovered CAD connections");
    final found = Map<String, Bool>();
    for (connection in fasteningMap) {
      final id = connection.screw.member;
      require(id == "controller-screw1" || id == "controller-screw2", "Discovered the wrong controller screw");
      require(!found.exists(id), "A controller screw has ambiguous fastening identities");
      found.set(id, true);
      final index = id == "controller-screw1" ? 1 : 2;
      require(connection.clamped.member == "controller" && connection.threaded.member == 'controller-support$index',
        "A controller screw must clamp its module to its own threaded support");
      require(connection.screw.faceName != "" && connection.clamped.faceName != ""
        && connection.threaded.faceName != "",
        "Each fastening must retain occurrence-qualified named faces");
      require(connection.thread.majorDiameter == 3 && connection.thread.pitch == 0.5 && connection.thread.starts == 1,
        "Controller fastening must preserve the actual M3 thread lead");
      near(connection.engagementLength, 9, "Controller thread engagement");
      near(connection.minimumEngagement, 4.5, "Aluminium support engagement minimum");
      near(connection.frame.origin.x, index == 1 ? -130 : -50, "Controller thread entry x");
      near(connection.frame.origin.y, 65, "Controller thread entry y");
      near(connection.frame.origin.z, 25, "Controller thread entry z");
      near(connection.frame.normal.z, -1, "Controller tightening axis");
      near(connection.tip.z, 16, "Controller screw tip");
      require(connection.angleWindow == null, "CAD discovery must not invent qualified tightening angles");
      final support = cast(product.member(connection.threaded.member).component, CabinetTappedSupport);
      require(support.thread.internal && support.thread.matches(connection.thread),
        "Support thread must mate with the discovered screw");
      final supportPart = support.geometry();
      defer supportPart.close();
      near(supportPart.volume(), Math.PI * (4 * 4 - 1.25 * 1.25) * 10,
        "Named support thread preserves the physical bore");
    }
    println("Controller mounting CAD: two named M3 connections, 9 mm engagement and derived entry frames passed.");
    var total = 0;
    for (line in assembly.billOfMaterials().lines()) total += line.quantity;
    require(total == product.members.length, "Every product occurrence must be in the BOM");
    final finished = SceneArtifact.decode(CabinetAssembly.assembled());
    final kit = SceneArtifact.decode(CabinetAssembly.kitted());
    final finishedDefinition = finished.assemblyDefinition;
    final kitDefinition = kit.assemblyDefinition;
    if (finishedDefinition == null || kitDefinition == null) throw "Scenes need assembly definitions";
    require(finishedDefinition.occurrences.length == product.members.length,
      "Finished scene must include the complete product");
    require(kitDefinition.joints.length == 0, "Kit must not constrain loose parts to final mates");
    require(kitDefinition.occurrences.length == product.members.length + 1, "Kit must include the fixture");
    for (part in finished.parts) {
      require(part.volume != null && part.volume > 0 && part.inertia != null,
        'Missing physical properties for ${part.id}');
    }
    final backplate = SceneArtifact.decode(CabinetAssembly.backplate());
    final backplateDefinition = backplate.assemblyDefinition;
    if (backplateDefinition == null) throw "Backplate scene needs an assembly definition";
    require(backplateDefinition.joints.length == 0, "Staged walkthrough must not pretend to execute contact assembly");
    require(backplateDefinition.occurrences.length == 40,
      "Backplate view should isolate the populated backplate and fixture");
    println('Cabinet assembly: ${product.members.length} parts, ${product.connections.length} harnesses, ${recipe.data.operations.length} operations; graph, evidence, CAD, BOM and scenes passed.');
  }
}
