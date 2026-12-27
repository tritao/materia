import cadkit.modeling.AssemblyState;
import machinekit.assembly.AssemblyPreview;
import machinekit.assembly.MachineAssembly;
import machinekit.assembly.PosedParts;
import machinekit.assembly.ScrewAxisComponents;
import machinekit.assembly.ScrewAxisLayout;
import machinekit.assembly.ScrewAxisPart;
import machinekit.assembly.TwinRailScrewAxis;
import machinekit.component.MachineKitComponents;
import machinekit.motion.BallNut;
import machinekit.motion.BallScrew;
import machinekit.motion.LinearRail;
import machinekit.motion.LinearRailBlock;
import machinekit.motion.MotorMount;
import machinekit.motion.NemaStepper;
import machinekit.motion.ScrewSupportUnit;
import machinekit.motion.SfuDrawingScrew;
import materia.project.SceneArtifact;
import sourcing.SourcingPlan;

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
    var lines = axis.billOfMaterials().lines();
    lines.sort((a, b) -> std.Comparison.compare(a.partNumber, b.partNumber));
    return materia.project.CanonicalJson.write(lines);
  }
  public static function main():Void {
    var root = std.process.Environment.variable("MATERIA_ROOT");
    if (root == null) throw "Set MATERIA_ROOT";
    var directory = root + "/build/suppliers/vallder/";
    machinekit.catalog.SupplierLibraries.setVallderDirectory(directory);
    var original = MachineAssembly.decode(std.fs.Files.readText(directory + "rbk-sfu1605-axis.assembly.json").unwrap(),
      RbkSfuAxis.registry());
    var baseline = new RbkSfuAxis();
    baseline.validate();
    println("Baseline assembled and validated");
    check(bom(original) == bom(baseline), "Extraction preserves the original engineering BOM");
    var oldState = new AssemblyState(original.definition()), newState = new AssemblyState(baseline.definition());
    for (travel in [0.0, 100, 200]) {
      oldState.setJoint("travel", travel);
      newState.setJoint("travel", travel);
      var before = original.solvedPoses(oldState), after = baseline.solvedPoses(newState);
      for (entry in original.components()) {
        var a = before.get(entry.id), b = after.get(entry.id);
        check(a != null && b != null && Math.abs(a.x - b.x) + Math.abs(a.y - b.y) + Math.abs(a.z
          - b.z) + Math.abs(a.qx - b.qx) + Math.abs(a.qy - b.qy) + Math.abs(a.qz - b.qz) + Math.abs(a.qw - b.qw) < 1e-8,
          "Extraction preserves pose " + entry.id);
      }
    }
    println("Baseline BOM and poses match saved artifact");
    for (kind in ScrewAxisPart.kinds()) {
      var old = new RbkAxisPart(kind).geometry(), fresh = new ScrewAxisPart(kind).geometry();
      check(fresh.valid() && Math.abs(old.volume() - fresh.volume()) < 1e-5,
        "Shared fabrication preserves baseline " + kind);
      old.close();
      fresh.close();
    }
    println("Fabrication volumes match baseline");
    var defaults = new ScrewAxisLayout();
    rejects(() -> new ScrewAxisLayout(400), "Reject travel beyond guides");
    rejects(() -> new ScrewAxisLayout(200, 300, 300), "Reject unsupported rail/support overlap");
    rejects(() -> new ScrewAxisLayout(200, 400, 300, 100), "Reject insufficient rail spacing");
    rejects(() -> new ScrewAxisLayout(Math.NaN), "Reject nonfinite layout");
    rejects(() -> RbkSfuAxis.componentsFor(defaults, "34HS31-5504S").check(defaults),
      "Reject incompatible motor interface");
    var wrongNut = new ScrewAxisComponents(MotorMount.of("RBK12-57", null, "vallder"),
      NemaStepper.model("OPENBUILDS-NEMA23-56"),
      new SfuDrawingScrew("SFU1605", 400, BallScrew.RACE_ROOT_DIAMETER),
      new BallNut(),
      ScrewSupportUnit.model("BF12", "vallder"),
      LinearRail.metric("HGH15CA", 300),
      LinearRailBlock.metric("HGH15CA", LinearRailBlock.SUPPLIER));
    rejects(() -> wrongNut.check(defaults), "Reject nominal SFU nut with a different flange/length");
    var layout = new ScrewAxisLayout(300, 500, 400, 160);
    var selected = RbkSfuAxis.componentsFor(layout);
    var axis = new TwinRailScrewAxis(layout, selected);
    check(SourcingDocuments.procurement(axis).length > 0, "Axis exports a version-one procurement view");
    axis.validate();
    println("Second configuration assembled and validated");
    var saved = axis.encode(), loaded = MachineAssembly.decode(saved, MachineKitComponents.standard());
    check(bom(axis) == bom(loaded), "Second supplier configuration preserves saved BOM");
    check(bom(axis) != bom(baseline), "Second motor and lengths produce distinct engineering requirements");
    // The independent supplier CAD audit proves that bare M4 heads clear this motor;
    // ISO7089 M4 washers do not fit its R4 corner relief.
    var candidate = new TwinRailScrewAxis(layout, RbkSfuAxis.componentsFor(layout, "23HS22-2804S", false));
    candidate.validate();
    var secondSaved = candidate.encode(),
      secondLoaded = MachineAssembly.decode(secondSaved,
        MachineKitComponents.standard());
    check(bom(candidate) == bom(secondLoaded), "Second supplier motor and bare-head installation survive reload");
    var supplierClearances = candidate.installationClearances();
    check(supplierClearances.length == 168, "Second motor retains 56 required-clearance pairs at three states");
    for (row in supplierClearances) check(row.intersectionMm3 < 0.001, "Second supplier clash " + row.a + "/" + row.b);
    var secondState = new AssemblyState(secondLoaded.definition());
    for (travel in [0.0, 150, 300]) {
      candidate.setTravel(secondState, travel);
      var poses = secondLoaded.solvedPoses(secondState), bracket = poses.get("bracket");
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
    var state = new AssemblyState(loaded.definition());
    for (h in axis.hardware) {
      var clamp = h.interfacePair.startsWith("coupling/");
      check(clamp ? h.engagement > 0
        && h.engagement < 1 : h.engagement >= h.minimumEngagement && h.engagement <= h.availableDepth,
        "Second configuration screw engagement " + h.id);
    }
    var clearances = axis.installationClearances();
    check(clearances.length == 180, "Three states retain all 60 installation clearance pairs");
    for (row in clearances) check(row.intersectionMm3 < 0.001, "Configured installation clash " + row.a + "/" + row.b);
    for (travel in [0.0, 150, 300]) {
      axis.setTravel(state, travel);
      var poses = loaded.solvedPoses(state), bracket = poses.get("bracket");
      if (bracket == null) throw "Missing bracket pose";
      check(Math.abs(bracket.z - 140 - travel) < 1e-6, "Configured carriage travel");
      check(Math.abs(state.joint("screwTurn") + travel * 2 * Math.PI / 5) < 1e-6, "Configured screw lead");
      println("Configured axis checked at " + travel + " mm");
    }
    rejects(() -> axis.setTravel(state, 301), "Configured travel bounds enforced");
    // Supplier offers are optional and cannot change the engineering BOM.
    var sourcing = new SourcingPlan(), before = bom(axis), lines = sourcing.lines(SourcingDocuments.procurement(axis));
    check(lines.length > 0 && lines[0].status == "unselected" && before == bom(axis),
      "Sourcing remains optional and separate");
    var output = root + "/build/suppliers/configurable-axis/";
    if (!std.fs.Files.metadata(output).isOk()) std.fs.Files.createDirectory(output).unwrap();
    std.fs.Files.writeText(output + "extended-300.assembly.json", saved).unwrap();
    std.fs.Files.writeText(output + "extended-300.sourcing.json",
      std.json.Json.print(cadkit.parametric.DocumentCodec.toJsonValue(lines), "  ")).unwrap();
    std.fs.Files.writeText(output + "extended-300.bom.json",
      std.json.Json.print(cadkit.parametric.DocumentCodec.toJsonValue(axis.billOfMaterials().lines()), "  ")).unwrap();
    var scene = AssemblyPreview.scene(loaded, "extended-300-axis"), definition = scene.assemblyDefinition;
    if (definition == null) throw "Missing assembly definition";
    for (j in 0...definition.joints.length) {
      var joint = definition.joints[j];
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
      sheets: scene.sheets,
      lengthUnit: scene.lengthUnit,
      metresPerUnit: scene.metresPerUnit,
      parts: scene.parts,
      assemblyDefinition: scene.assemblyDefinition,
      assemblyState: scene.assemblyState,
      presentation: projectkit.presentation.Presentations.assembled(definition,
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
      std.json.Json.print(cadkit.parametric.DocumentCodec.toJsonValue(candidate.billOfMaterials().lines()),
      "  ")).unwrap();
    std.fs.Files.writeText(output + "stepperonline-300.sourcing.json",
      std.json.Json.print(cadkit.parametric.DocumentCodec
      .toJsonValue(new SourcingPlan().lines(SourcingDocuments.procurement(candidate))), "  ")).unwrap();
    var secondScene = AssemblyPreview.scene(secondLoaded,
      "stepperonline-300-axis"),
      secondDefinition = secondScene.assemblyDefinition;
    if (secondDefinition == null) throw "Missing second assembly definition";
    for (j in 0...secondDefinition.joints.length) {
      var joint = secondDefinition.joints[j];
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
      sheets: secondScene.sheets,
      lengthUnit: secondScene.lengthUnit,
      metresPerUnit: secondScene.metresPerUnit,
      parts: secondScene.parts,
      assemblyDefinition: secondScene.assemblyDefinition,
      assemblyState: secondScene.assemblyState,
      presentation: projectkit.presentation.Presentations.assembled(secondDefinition,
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
    var exportState = new AssemblyState(secondLoaded.definition()),
      exportPoses = secondLoaded.solvedPoses(exportState),
      cache = new PosedParts();
    var placed:Array<cadkit.modeling.Part> = [], shapes:Array<cadkit.Shape> = [];
    for (entry in secondLoaded.components()) {
      var pose = exportPoses.get(entry.id);
      if (pose == null) throw "Missing export pose " + entry.id;
      var part = cache.posed(entry.component, pose);
      placed.push(part);
      shapes.push(part.shape);
    }
    var compound = cadkit.Shape.compound(shapes);
    compound.exportStep(output + "stepperonline-300.step");
    compound.close();
    for (part in placed) part.close();
    cache.close();
    std.fs.Files.writeText(output + "checks.json",
      std.json.Json.print(cadkit.parametric.DocumentCodec.toJsonValue({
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
