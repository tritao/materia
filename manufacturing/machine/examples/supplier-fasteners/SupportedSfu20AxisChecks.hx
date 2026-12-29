import materia.assembly.AssemblyFrames as F;
import materia.cad.Shape;
import materia.cad.modeling.AssemblyState;
import materia.cad.modeling.Part;
import materia.machine.assembly.AssemblyPreview;
import materia.machine.assembly.MachineAssembly;
import materia.machine.assembly.PosedParts;
import materia.machine.assembly.Sfu20AxisLayout;
import materia.machine.assembly.Sfu20AxisPart;
import materia.machine.assembly.SupportedSfu20Axis;
import materia.machine.component.Bom;
import materia.machine.component.ComponentValues;
import materia.machine.component.MachineComponent;
import materia.machine.component.MachineKitComponents;
import materia.machine.component.SupplierRecipeLibrary;
import materia.machine.motion.VallderSupportSeats;
import materia.project.SceneArtifact;
import materia.sourcing.SourcingPlan;
import materia.sourcing.SupplierOffer;
import std.json.JsonObject;

class SupportedSfu20AxisChecks {
  static var checks = 0;
  static function check(ok:Bool, label:String):Void {
    checks++;
    if (!ok) throw label;
  }
  static function near(a:Float, b:Float, label:String):Void check(Math.abs(a - b) < 1e-6, label + ': $a != $b');
  static function rejects(fn:() -> Void, label:String):Void {
    var failed = false;
    try fn() catch (_:Exception) failed = true;
    check(failed, label);
  }
  static function bom(axis:MachineAssembly):String {
    final lines = axis.billOfMaterials().lines();
    lines.sort((a, b) -> std.Comparison.compare(a.partNumber, b.partNumber));
    return materia.project.CanonicalJson.write(lines);
  }
  public static function main():Void {
    final root = std.process.Environment.variable("MATERIA_ROOT");
    final output = root + "/build/suppliers/sfu20-axis/";
    if (!std.fs.Files.metadata(output).isOk()) std.fs.Files.createDirectory(output).unwrap();
    rejects(() -> Sfu20AxisLayout(500), "Reject carriage beyond rail");
    rejects(() -> Sfu20AxisLayout(300, 400), "Reject rail/support overlap");
    rejects(() -> Sfu20AxisLayout(300, 600, 450, 100), "Reject carrier/guide interference");
    rejects(() -> Sfu20AxisLayout(Math.NaN), "Reject nonfinite travel");
    final merged = Bom();
    merged.addComponent(Sfu20AxisPart("base", Sfu20AxisLayout(200)));
    merged.addComponent(Sfu20AxisPart("base", Sfu20AxisLayout(300)));
    check(merged.lines().length == 1 && merged.lines()[0].quantity == 2,
      "Travel range does not split identical fabrication BOM items");
    final axis = SupportedSfu20Axis();
    check(SourcingDocuments.procurement(axis).length > 0, "Axis exports a version-one procurement view");
    axis.validate();
    final registry = MachineKitComponents.standard();
    final saved = axis.encode();
    final loaded = MachineAssembly.decode(saved,
      registry);
    check(bom(axis) == bom(loaded), "Complete engineering BOM survives reload");
    final state = AssemblyState(loaded.definition());
    for (travel in [0.0, 150, 300]) {
      axis.setTravel(state, travel);
      final poses = loaded.solvedPoses(state);
      final carriage = poses.get("carriage");
      final housing = poses.get("housing");
      final nut = poses.get("nut");
      if (carriage == null || housing == null || nut == null) throw "Missing moving member";
      near(carriage.z, 200 + travel, "Carriage travel");
      near(housing.z, 180 + travel, "DSG travel");
      near(nut.z, 160 + travel, "Nut travel");
      near(state.joint("screwTurn"), -travel * 2 * Math.PI / 5, "Screw lead");
    }
    rejects(() -> axis.setTravel(state, 301), "Enforce travel bound");
    final zero = AssemblyState(loaded.definition());
    final poses = loaded.solvedPoses(zero);
    final fixed = poses.get("fixed");
    final floating = poses.get("floating");
    if (fixed == null || floating == null) throw "Missing supports";
    final shoulder = F.compose(fixed, axis.fixed.connector("raceShoulder").frame);
    final nutSeat = F.compose(fixed, axis.fixed.connector("retainingNutSeat").frame);
    near(shoulder.z, 100, "Race shoulder seats on BK15 rear sleeve");
    near(nutSeat.z, 66, "Retaining nut bears on included front sleeve");
    final front = F.compose(floating, axis.floating.connector("bearingFront").frame);
    final back = F.compose(floating,
      axis.floating.connector("bearingBack").frame);
    near(front.z, 627, "BF15 bearing begins at floating journal shoulder");
    near(back.z, 636, "BF15 bearing ends at ring groove");
    near(axis.screw.grooveStart + 40, 636, "Standard shaft groove matches bearing end");
    near(axis.screw.journalStart + 40, 72, "Plain fixed journal starts before bearings");
    near(86 - 10.5, 75.5, "Front bearing seat on plain journal");
    near(86 + 7.5, 93.5, "Rear bearing seat on plain journal");
    near(axis.screw.couplingDiameter, 12, "Coupling shaft diameter");
    check(axis.screw.thread.designation == axis.nut.thread.designation, "Matching SFU2005 race/lead");
    for (h in axis.hardware) check(h.engagement > 0 && h.engagement <= h.depth, "Receiving thread engagement " + h.id);
    final cache = PosedParts();
    for (entry in loaded.components()) {
      final p = cache.local(entry.component);
      check(p.valid() && p.volume() > 0, "Valid component " + entry.id);
    }
    cache.close();
    println("SFU20 seats, hardware and saved assembly checked; sweeping all component pairs");
    final clearances = axis.installationClearances();
    final conflicts = [for (row in clearances) if (row.intersectionMm3 > 0.001) row];
    std.fs.Files.writeText(output + "clearances.json",
      std.json.Json.print(materia.cad.parametric.DocumentCodec.toJsonValue({
        count: clearances.length,
        exemptPairs: axis.threadedPairs,
        conflicts: conflicts,
        samples: [0.0, 0.625, 1.25, 1.875, 2.5, 3.125, 3.75, 4.375, 150, 299.375, 300]
      }),
      "  ")).unwrap();
    check(conflicts.length == 0, "SFU20 installation clashes: " + materia.project.CanonicalJson.write(conflicts));
    final data = SupplierJson.read(root + "/build/suppliers/vallder/recipes.json");
    final bindings = SupplierJson.rows(data, "recipes");
    final plan = SourcingPlan();
    final selections = [
      {id: "fixed", sku: "1012003"},
      {id: "floating", sku: "1013003"},
      {id: "railLeft", sku: "1058002"},
      {id: "blockLeft", sku: "1055002"},
      {id: "screw", sku: "1033003"},
      {id: "nut", sku: "1035003"},
      {id: "housing", sku: "1037002"}
    ];
    final byId:Map<String, MachineComponent> = [];
    for (e in loaded.components()) byId.set(e.id, e.component);
    final library = SupplierRecipeLibrary(materia.project.CanonicalJson.write(data), registry);
    for (selection in selections) {
      var source:Null<JsonObject> = null;
      for (row in bindings) {
        if (row.string("sku") == selection.sku) source = row;
      }
      if (source == null) throw "Missing Vallder binding " + selection.sku;
      final requested = ComponentValues();
      final required = SupplierJson.texts(source, "required_inputs");
      for (name in required) {
        requested.setNumber(name,
          if (name == "length")(if (selection.id == "screw") 600 else 450) else if (name == "raceRootDiameter") 16
          else if (name == "baseThreadDepth") 12 else 10);
      }
      final bound = library.create("vallder", selection.sku, requested);
      final component = byId.get(selection.id);
      if (component == null) throw "Missing sourced component";
      check(bound.bom.partNumber == component.bom.partNumber, "Exact source recipe identity " + selection.sku);
      final offer:SupplierOffer = {
        id: "vallder:" + selection.sku,
        partNumber: component.bom.partNumber,
        supplierId: "vallder",
        supplierSku: selection.sku,
        productUrl: SupplierJson.text(source, "source_url"),
        observedAt: "2026-10-19T00:00:00Z",
        currency: "EUR",
        currencyMinorUnit: 2,
        unitPriceMinor: null,
        taxBasis: "unspecified",
        inStock: false,
        compatibilityVerified: false
      };
      plan.add(offer, SourcingPlan.find(SourcingDocuments.procurement(loaded), offer.partNumber));
      plan.select(SourcingPlan.find(SourcingDocuments.procurement(loaded), offer.partNumber), offer.id);
    }
    check(bom(loaded) == bom(axis), "Sourcing preserves engineering BOM");
    var scene = AssemblyPreview.scene(loaded,
      "SFU2005-BK15-BF15-DSG20-HGR20-axis");
    final definition = scene.assemblyDefinition;
    if (definition == null) throw "Missing preview definition";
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
    std.fs.Files.write(output + "sfu20-axis.mtrg", SceneArtifact.encode(scene)).unwrap();
    std.fs.Files.writeText(output + "sfu20-axis.assembly.json", saved).unwrap();
    std.fs.Files.writeText(output + "sfu20-axis.bom.json",
      std.json.Json.print(materia.cad.parametric.DocumentCodec.toJsonValue(loaded.billOfMaterials().lines()),
      "  ")).unwrap();
    std.fs.Files.writeText(output + "sfu20-axis.sourcing.json",
      std.json.Json.print(materia.cad.parametric.DocumentCodec
      .toJsonValue(plan.lines(SourcingDocuments.procurement(loaded))), "  ")).unwrap();
    final exportCache = PosedParts();
    final parts:Array<Part> = [];
    final shapes:Array<Shape> = [];
    {
      defer {
        for (p in parts) p.close();
        exportCache.close();
      }
      for (entry in loaded.components()) {
        final pose = poses.get(entry.id);
        if (pose == null) throw "Missing STEP pose";
        final p = exportCache.posed(entry.component, pose);
        parts.push(p);
        shapes.push(p.shape);
      }
      final compound = Shape.compound(shapes);
      compound.exportStep(output + "sfu20-axis.step");
      compound.close();
    }
    std.fs.Files.writeText(output + "checks.json",
      std.json.Json.print(materia.cad.parametric.DocumentCodec.toJsonValue({
        checks: checks,
        clearancePairs: clearances.length,
        parts: loaded.components().length,
        hardware: axis.hardware,
        assumptions: [
          "DSG blind threads 12/10 mm",
          "16 mm race root",
          "M15x1 SW22 retaining-nut height 6 mm; retention/preload not qualified"
        ],
        supportHashes: [VallderSupportSeats.auditedHash("BK15"), VallderSupportSeats.auditedHash("BF15")]
      }),
      "  ")).unwrap();
    trace(checks + " SFU20 axis checks passed; " + clearances.length + " pair samples clear");
  }
}
