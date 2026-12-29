import materia.cad.modeling.AssemblyState;
import materia.machine.assembly.AssemblyPreview;
import materia.machine.assembly.MachineAssembly;
import materia.machine.assembly.PosedParts;
import materia.machine.assembly.ScrewAxisComponents;
import materia.machine.assembly.ScrewAxisLayout;
import materia.machine.assembly.ScrewAxisPart;
import materia.machine.assembly.TwinRailScrewAxis;
import materia.machine.component.MachineKitComponents;
import materia.machine.motion.BallNut;
import materia.machine.motion.BallScrew;
import materia.machine.motion.LinearRail;
import materia.machine.motion.LinearRailBlock;
import materia.machine.motion.MotorMount;
import materia.machine.motion.NemaStepper;
import materia.machine.motion.ScrewSupportUnit;
import materia.machine.motion.SfuDrawingScrew;
import materia.project.SceneArtifact;
import materia.sourcing.SourcingPlan;

/** Regression, rejection and second-supplier exercise for the reusable axis template. */
class ConfigurableAxisChecks {
  static var checks = 0;
  static function check(ok:Bool, label:String):Void {
    checks++;
    if (!ok) throw label;
  }
  static function rejects(action:() -> Void, label:String):Void {
    var failed = false;
    try action() catch (_:Exception) failed = true;
    check(failed, label);
  }
  static function bom(axis:MachineAssembly):String {
    final lines = axis.billOfMaterials().lines();
    lines.sort((a, b) -> std.Comparison.compare(a.partNumber, b.partNumber));
    return materia.project.CanonicalJson.write(lines);
  }
  public static function main():Void {
    final root = std.process.Environment.variable("MATERIA_ROOT");
    if (root == null) throw "Set MATERIA_ROOT";
    final directory = root + "/build/suppliers/vallder/";
    materia.machine.catalog.SupplierLibraries.setVallderDirectory(directory);
    final original =
      MachineAssembly.decode(std.fs.Files.readText(directory + "rbk-sfu1605-axis.assembly.json").unwrap(),
      RbkSfuAxis.registry());
    final baseline = RbkSfuAxis();
    baseline.validate();
    println("Baseline assembled and validated");
    check(bom(original) == bom(baseline), "Extraction preserves the original engineering BOM");
    final oldState = AssemblyState(original.definition());
    final newState = AssemblyState(baseline.definition());
    for (travel in [0.0, 100, 200]) {
      oldState.setJoint("travel", travel);
      newState.setJoint("travel", travel);
      final before = original.solvedPoses(oldState);
      final after = baseline.solvedPoses(newState);
      for (entry in original.components()) {
        final a = before.get(entry.id);
        final b = after.get(entry.id);
        check(a != null && b != null && Math.abs(a.x - b.x) + Math.abs(a.y - b.y) + Math.abs(a.z
          - b.z) + Math.abs(a.qx - b.qx) + Math.abs(a.qy - b.qy) + Math.abs(a.qz - b.qz) + Math.abs(a.qw - b.qw) < 1e-8,
          "Extraction preserves pose " + entry.id);
      }
    }
    println("Baseline BOM and poses match saved artifact");
    for (kind in ScrewAxisPart.kinds()) {
      final old = RbkAxisPart(kind).geometry();
      final fresh = ScrewAxisPart(kind).geometry();
      check(fresh.valid() && Math.abs(old.volume() - fresh.volume()) < 1e-5,
        "Shared fabrication preserves baseline " + kind);
      old.close();
      fresh.close();
    }
    println("Fabrication volumes match baseline");
    final defaults = ScrewAxisLayout();
    rejects(() -> ScrewAxisLayout(400), "Reject travel beyond guides");
    rejects(() -> ScrewAxisLayout(200, 300, 300), "Reject unsupported rail/support overlap");
    rejects(() -> ScrewAxisLayout(200, 400, 300, 100), "Reject insufficient rail spacing");
    rejects(() -> ScrewAxisLayout(Math.NaN), "Reject nonfinite layout");
    rejects(() -> RbkSfuAxis.componentsFor(defaults, "34HS31-5504S").check(defaults),
      "Reject incompatible motor interface");
    final wrongNut = ScrewAxisComponents({
      mount: MotorMount.of("RBK12-57", null, "vallder"),
      motor: NemaStepper.model("OPENBUILDS-NEMA23-56"),
      screw: SfuDrawingScrew("SFU1605", 400, BallScrew.RACE_ROOT_DIAMETER),
      nut: BallNut(),
      support: ScrewSupportUnit.model("BF12", "vallder"),
      rail: LinearRail.metric("HGH15CA", 300),
      block: LinearRailBlock.metric("HGH15CA", LinearRailBlock.SUPPLIER)
    });
    rejects(() -> wrongNut.check(defaults), "Reject nominal SFU nut with a different flange/length");
    final layout = ScrewAxisLayout(300, 500, 400, 160);
    final selected = RbkSfuAxis.componentsFor(layout);
    final axis = TwinRailScrewAxis(layout, selected);
    check(SourcingDocuments.procurement(axis).length > 0, "Axis exports a version-one procurement view");
    axis.validate();
    println("Second configuration assembled and validated");
    final saved = axis.encode();
    final loaded = MachineAssembly.decode(saved, MachineKitComponents.standard());
    check(bom(axis) == bom(loaded), "Second supplier configuration preserves saved BOM");
    check(bom(axis) != bom(baseline), "Second motor and lengths produce distinct engineering requirements");
    // The independent supplier CAD audit proves that bare M4 heads clear this motor;
    // ISO7089 M4 washers do not fit its R4 corner relief.
    final candidate = TwinRailScrewAxis(layout, RbkSfuAxis.componentsFor(layout, "23HS22-2804S", false));
    candidate.validate();
    final secondSaved = candidate.encode();
    final secondLoaded = MachineAssembly.decode(secondSaved,
      MachineKitComponents.standard());
    check(bom(candidate) == bom(secondLoaded), "Second supplier motor and bare-head installation survive reload");
    final supplierClearances = candidate.installationClearances();
    check(supplierClearances.length == 168, "Second motor retains 56 required-clearance pairs at three states");
    for (row in supplierClearances) check(row.intersectionMm3 < 0.001, "Second supplier clash " + row.a + "/" + row.b);
    final secondState = AssemblyState(secondLoaded.definition());
    for (travel in [0.0, 150, 300]) {
      candidate.setTravel(secondState, travel);
      final poses = secondLoaded.solvedPoses(secondState);
      final bracket = poses.get("bracket");
      check(bracket != null && Math.abs(bracket.z - 140 - travel) < 1e-6, "Second supplier carriage follows travel");
      check(Math.abs(secondState.joint("screwTurn") + travel * 2 * Math.PI / 5) < 1e-6,
        "Second supplier retains screw lead");
    }
    for (h in candidate.hardware) {
      if (h.interfacePair == "motor/rbk") {
        check(h.grip == 5 && h.engagement == 7
          && h.engagement <= h.availableDepth,
          "Bare M4x12 has 7 mm receiving-thread engagement");
      }
    }
    println("Second supplier axis passed all travel states");
    final state = AssemblyState(loaded.definition());
    for (h in axis.hardware) {
      final clamp = h.interfacePair.startsWith("coupling/");
      check(clamp ? h.engagement > 0
        && h.engagement < 1 : h.engagement >= h.minimumEngagement && h.engagement <= h.availableDepth,
        "Second configuration screw engagement " + h.id);
    }
    final clearances = axis.installationClearances();
    check(clearances.length == 180, "Three states retain all 60 installation clearance pairs");
    for (row in clearances) check(row.intersectionMm3 < 0.001, "Configured installation clash " + row.a + "/" + row.b);
    for (travel in [0.0, 150, 300]) {
      axis.setTravel(state, travel);
      final poses = loaded.solvedPoses(state);
      final bracket = poses.get("bracket");
      if (bracket == null) throw "Missing bracket pose";
      check(Math.abs(bracket.z - 140 - travel) < 1e-6, "Configured carriage travel");
      check(Math.abs(state.joint("screwTurn") + travel * 2 * Math.PI / 5) < 1e-6, "Configured screw lead");
      println("Configured axis checked at " + travel + " mm");
    }
    rejects(() -> axis.setTravel(state, 301), "Configured travel bounds enforced");
    // Supplier offers are optional and cannot change the engineering BOM.
    final sourcing = SourcingPlan();
    final before = bom(axis);
    final lines = sourcing.lines(SourcingDocuments.procurement(axis));
    check(lines.length > 0 && lines[0].status == "unselected" && before == bom(axis),
      "Sourcing remains optional and separate");
    final output = root + "/build/suppliers/configurable-axis/";
    if (!std.fs.Files.metadata(output).isOk()) std.fs.Files.createDirectory(output).unwrap();
    std.fs.Files.writeText(output + "extended-300.assembly.json", saved).unwrap();
    std.fs.Files.writeText(output + "extended-300.sourcing.json",
      std.json.Json.print(materia.cad.parametric.DocumentCodec.toJsonValue(lines), "  ")).unwrap();
    std.fs.Files.writeText(output + "extended-300.bom.json",
      std.json.Json.print(materia.cad.parametric.DocumentCodec.toJsonValue(axis.billOfMaterials().lines()),
      "  ")).unwrap();
    var scene = AssemblyPreview.scene(loaded, "extended-300-axis");
    final definition = scene.assemblyDefinition;
    if (definition == null) throw "Missing assembly definition";
    for (j in 0...definition.joints.length) {
      final joint = definition.joints[j];
      if (joint.id == "travel") {
        definition.joints[j] = {
          id: joint.id,
          type: joint.type,
          role: joint.role,
          parent: joint.parent,
          parentConnector: joint.parentConnector,
          child: joint.child,
          childConnector: joint.childConnector,
          axis: joint.axis,
          limits: joint.limits,
          defaultValue: joint.defaultValue,
          closureTolerance: joint.closureTolerance,
          driven: true,
          includePath: joint.includePath,
          passive: joint.passive,
          stop: joint.stop,
          biasForce: joint.biasForce
        };
      }
    }
    scene = {
      extensions: scene.extensions,
      lengthUnit: scene.lengthUnit,
      metresPerUnit: scene.metresPerUnit,
      parts: scene.parts,
      assemblyDefinition: scene.assemblyDefinition,
      assemblyState: scene.assemblyState,
      presentation: materia.project.presentation.Presentations.assembled(definition,
        Math.PI - 0.9652516631899266,
        0.5639426413606289,
        "supplier-fasteners"),
      recipeDocument: scene.recipeDocument,
      recipeDiagnostics: scene.recipeDiagnostics,
      machining: scene.machining,
      mobileBase: scene.mobileBase,
      missions: scene.missions,
      robotTools: scene.robotTools,
      robotSensors: scene.robotSensors,
      machineMotion: scene.machineMotion,
      controllers: scene.controllers,
      signals: scene.signals,
      project: scene.project,
      printing: scene.printing,
      wireCutting: scene.wireCutting
    };
    std.fs.Files.write(output + "extended-300.mtrg", SceneArtifact.encode(scene)).unwrap();
    std.fs.Files.writeText(output + "stepperonline-300.assembly.json", secondSaved).unwrap();
    std.fs.Files.writeText(output + "stepperonline-300.bom.json",
      std.json.Json.print(materia.cad.parametric.DocumentCodec.toJsonValue(candidate.billOfMaterials().lines()),
      "  ")).unwrap();
    std.fs.Files.writeText(output + "stepperonline-300.sourcing.json",
      std.json.Json.print(materia.cad.parametric.DocumentCodec
      .toJsonValue(SourcingPlan().lines(SourcingDocuments.procurement(candidate))), "  ")).unwrap();
    var secondScene = AssemblyPreview.scene(secondLoaded,
      "stepperonline-300-axis");
    final secondDefinition = secondScene.assemblyDefinition;
    if (secondDefinition == null) throw "Missing second assembly definition";
    for (j in 0...secondDefinition.joints.length) {
      final joint = secondDefinition.joints[j];
      if (joint.id == "travel") {
        secondDefinition.joints[j] = {
          id: joint.id,
          type: joint.type,
          role: joint.role,
          parent: joint.parent,
          parentConnector: joint.parentConnector,
          child: joint.child,
          childConnector: joint.childConnector,
          axis: joint.axis,
          limits: joint.limits,
          defaultValue: joint.defaultValue,
          closureTolerance: joint.closureTolerance,
          driven: true,
          includePath: joint.includePath,
          passive: joint.passive,
          stop: joint.stop,
          biasForce: joint.biasForce
        };
      }
    }
    secondScene = {
      extensions: secondScene.extensions,
      lengthUnit: secondScene.lengthUnit,
      metresPerUnit: secondScene.metresPerUnit,
      parts: secondScene.parts,
      assemblyDefinition: secondScene.assemblyDefinition,
      assemblyState: secondScene.assemblyState,
      presentation: materia.project.presentation.Presentations.assembled(secondDefinition,
        Math.PI - 0.9652516631899266,
        0.5639426413606289,
        "supplier-fasteners"),
      recipeDocument: secondScene.recipeDocument,
      recipeDiagnostics: secondScene.recipeDiagnostics,
      machining: secondScene.machining,
      mobileBase: secondScene.mobileBase,
      missions: secondScene.missions,
      robotTools: secondScene.robotTools,
      robotSensors: secondScene.robotSensors,
      machineMotion: secondScene.machineMotion,
      controllers: secondScene.controllers,
      signals: secondScene.signals,
      project: secondScene.project,
      printing: secondScene.printing,
      wireCutting: secondScene.wireCutting
    };
    std.fs.Files.write(output + "stepperonline-300.mtrg", SceneArtifact.encode(secondScene)).unwrap();
    final exportState = AssemblyState(secondLoaded.definition());
    final exportPoses = secondLoaded.solvedPoses(exportState);
    final cache = PosedParts();
    final placed:Array<materia.cad.modeling.Part> = [];
    final shapes:Array<materia.cad.Shape> = [];
    for (entry in secondLoaded.components()) {
      final pose = exportPoses.get(entry.id);
      if (pose == null) throw "Missing export pose " + entry.id;
      final part = cache.posed(entry.component, pose);
      placed.push(part);
      shapes.push(part.shape);
    }
    final compound = materia.cad.Shape.compound(shapes);
    compound.exportStep(output + "stepperonline-300.step");
    compound.close();
    for (part in placed) part.close();
    cache.close();
    std.fs.Files.writeText(output + "checks.json",
      std.json.Json.print(materia.cad.parametric.DocumentCodec.toJsonValue({
        checks: checks,
        clearances: clearances,
        supplierTrial: {
          motor: "23HS22-2804S",
          status: "nominal_cad_checks_pass",
          clearances: supplierClearances,
          installation: "M4x12 socket heads directly on the 5 mm flange; 7 mm receiving-thread engagement; no ISO7089 M4 washers",
          geometryBasis: "Pinned 2018 distributor STEP and StepperOnline dimension drawing; native analytic profile"
        },
        motor: selected.motor.designation,
        travelMm: layout.travel,
        screwLengthMm: layout.screwLength,
        railLengthMm: layout.railLength,
        railSpacingMm: layout.railSpacing,
        basis: "Nominal interface and CAD checks; mixed-supplier configuration, not load qualification"
      }),
      "  ")).unwrap();
    println("Configurable axis checks passed: " + checks);
  }
}
