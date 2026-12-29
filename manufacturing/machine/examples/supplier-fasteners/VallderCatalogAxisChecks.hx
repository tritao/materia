import materia.cad.modeling.AssemblyState;
import materia.machine.assembly.AssemblyPreview;
import materia.machine.assembly.MachineAssembly;
import materia.machine.assembly.ScrewAxisComponents;
import materia.machine.assembly.ScrewAxisLayout;
import materia.machine.assembly.TwinRailScrewAxis;
import materia.machine.component.ComponentValues;
import materia.machine.component.MachineComponent;
import materia.machine.component.MachineKitComponents;
import materia.machine.component.SupplierRecipeLibrary;
import materia.machine.motion.BallScrew;
import materia.machine.motion.LinearRail;
import materia.machine.motion.LinearRailBlock;
import materia.machine.motion.MotorMount;
import materia.machine.motion.NemaStepper;
import materia.machine.motion.ScrewSupportUnit;
import materia.machine.motion.SfuDrawingScrew;
import materia.machine.motion.SfuNut;
import materia.project.SceneArtifact;
import materia.sourcing.SourcingPlan;
import materia.sourcing.SupplierOffer;
import std.json.JsonObject;

/** Integration of shared recipes with optional Vallder offers and a complete installed axis. */
class VallderCatalogAxisChecks {
  static var checks = 0;
  static function check(ok:Bool, label:String):Void {
    checks++;
    if (!ok) throw label;
  }
  static function bom(axis:MachineAssembly):String {
    final lines = axis.billOfMaterials().lines();
    lines.sort((a, b) -> std.Comparison.compare(a.partNumber, b.partNumber));
    return materia.project.CanonicalJson.write(lines);
  }
  public static function main():Void {
    final root = std.process.Environment.variable("MATERIA_ROOT");
    final directory = root + "/build/suppliers/vallder/";
    final registry = MachineKitComponents.standard();
    final text = std.fs.Files.readText(directory + "recipes.json").unwrap();
    final bindings = SupplierRecipeLibrary(text,
      registry);
    final rows = SupplierJson.rows(materia.cad.parametric.DocumentCodec.parseJsonObject(text), "recipes");
    var bound = 0;
    for (row in rows) {
      if ((switch SupplierJson.text(row, "type_id") {
        case "machinekit.motion.linear-rail" | "machinekit.motion.linear-rail-block"
          | "machinekit.motion.screw-support-unit" | "machinekit.motion.sfu-nut" | "machinekit.motion.dsg-nut-housing"
          | "machinekit.motion.sfu-drawing-screw": true;
        default: false;
      })) {
        final requested = ComponentValues();
        final required = SupplierJson.texts(row, "required_inputs");
        final sku = SupplierJson.text(row, "sku");
        for (name in required)
          requested.setNumber(name, if (name == "length") 400 else if (name == "raceRootDiameter") 13 else 10);
        final component = bindings.create("vallder", sku, requested);
        final type = component.componentType();
        check(type != null && type.id == row.string("type_id"), "Registered supplier binding " + sku);
        bound++;
      }
    }
    // All 20 support sizes bind to the one screw-support recipe; SFU1605 lengths and nut to the SFU family recipes.
    check(bound == 65, "Expected 65 supplier bindings");
    final layout = ScrewAxisLayout(250, 500, 400, 160);
    final selected = ScrewAxisComponents({
      mount: MotorMount.of("RBK12-57", null, "vallder"),
      motor: NemaStepper.model("23HS22-2804S"),
      screw: SfuDrawingScrew("SFU1605", 500, BallScrew.RACE_ROOT_DIAMETER),
      nut: SfuNut("SFU1605", 13),
      support: ScrewSupportUnit.model("BF12", "vallder"),
      rail: LinearRail.metric("HGH15CA", 400, LinearRail.MEASURED),
      block: LinearRailBlock.metric("HGH15CA", LinearRailBlock.SUPPLIER),
      motorWasher: false
    });
    final axis = TwinRailScrewAxis(layout, selected);
    check(SourcingDocuments.procurement(axis).length > 0, "Axis exports a version-one procurement view");
    axis.validate();
    final saved = axis.encode();
    final loaded = MachineAssembly.decode(saved, registry);
    final before = bom(axis);
    check(before == bom(loaded), "Catalog axis BOM survives persistence");
    final state = AssemblyState(loaded.definition());
    for (travel in [0.0, 125, 250]) {
      axis.setTravel(state, travel);
      final poses = loaded.solvedPoses(state);
      final plate = poses.get("bracket");
      if (plate == null) throw "Missing travel bracket";
      check(Math.abs(plate.z - 140 - travel) < 1e-6, "Catalog axis travel");
      check(Math.abs(state.joint("screwTurn") + travel * 2 * Math.PI / 5) < 1e-6, "Catalog axis screw lead");
    }
    final clearances = axis.installationClearances();
    check(clearances.length == 168, "Complete required-clearance sweep");
    for (row in clearances) check(row.intersectionMm3 < 0.001, "Catalog axis clash " + row.a + "/" + row.b);
    final plan = SourcingPlan();
    for (component in ([selected.rail, selected.block]:Array<MachineComponent>)) {
      final sku = component == selected.rail ? "1058001" : "1055001";
      var source:Null<JsonObject> = null;
      for (row in rows) {
        if (row.string("sku") == sku) source = row;
      }
      if (source == null) throw "Missing supplier binding";
      final offer:SupplierOffer = {
        id: "vallder:" + sku,
        partNumber: component.bom.partNumber,
        supplierId: "vallder",
        supplierSku: sku,
        productUrl: SupplierJson.text(source, "source_url"),
        observedAt: "2026-10-19T00:00:00Z",
        currency: "EUR",
        currencyMinorUnit: 2,
        unitPriceMinor: null,
        taxBasis: "unspecified",
        inStock: false,
        compatibilityVerified: false
      };
      plan.add(offer, SourcingPlan.find(SourcingDocuments.procurement(axis), offer.partNumber));
      plan.select(SourcingPlan.find(SourcingDocuments.procurement(axis), offer.partNumber), offer.id);
    }
    final sourcing = plan.lines(SourcingDocuments.procurement(axis));
    check(before == bom(axis), "Optional supplier selection preserves engineering BOM");
    var count = 0;
    for (line in sourcing) {
      if (line.selected != null) {
        count++;
        check(line.status == "review_required", "No invented stock/price/compatibility");
      }
    }
    check(count == 2, "Vallder offers selected for shared rail/block recipes");
    final output = root + "/build/suppliers/configurable-axis/";
    std.fs.Files.writeText(output + "vallder-catalog.assembly.json", saved).unwrap();
    std.fs.Files.writeText(output + "vallder-catalog.bom.json",
      std.json.Json.print(materia.cad.parametric.DocumentCodec.toJsonValue(axis.billOfMaterials().lines()),
      "  ")).unwrap();
    std.fs.Files.writeText(output + "vallder-catalog.sourcing.json",
      std.json.Json.print(materia.cad.parametric.DocumentCodec.toJsonValue(sourcing), "  ")).unwrap();
    std.fs.Files.writeText(output + "vallder-catalog.checks.json",
      std.json.Json.print(materia.cad.parametric.DocumentCodec.toJsonValue({
        checks: checks,
        boundRecipes: bound,
        clearances: clearances
      }), "  ")).unwrap();
    var scene = AssemblyPreview.scene(loaded, "vallder-catalog-axis");
    final definition = scene.assemblyDefinition;
    if (definition == null) throw "Missing axis definition";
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
    std.fs.Files.write(output + "vallder-catalog.mtrg", SceneArtifact.encode(scene)).unwrap();
    trace(checks + " catalog recipe, saved axis, sourcing and installation checks passed");
  }
}
