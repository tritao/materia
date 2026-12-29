import materia.assembly.AssemblyFrames;
import materia.cad.parametric.Document;
import materia.cad.parametric.DocumentCodec;
import materia.machine.assembly.MachineAssembly;
import materia.machine.assembly.MotorPlate;
import materia.machine.component.ComponentValues;
import materia.machine.component.MachineKitComponents;
import materia.machine.component.SupplierRecipeLibrary;
import materia.machine.document.MachineKitDocuments;
import materia.machine.document.MachineKitRecipes;
import materia.machine.motion.NemaStepper;
import materia.sourcing.SourcingPlan;
import std.json.JsonObject;

class MotorMountChecks {
  static function check(ok:Bool, message:String):Void {
    if (!ok) throw message;
  }
  static function rejected(fn:() -> Void):Bool {
    try fn() catch (_:Exception) return true;
    return false;
  }
  public static function main():Void {
    final registry = MachineKitComponents.defaultRegistry();
    final type = MotorPlate.recipeType();
    check(registry.has(type.id), "Motor plate registered by default");
    final assembly = MachineAssembly();
    for (frame in [17, 23, 34]) {
      final motor = NemaStepper.frame(frame);
      final plate = MotorPlate(motor, 6);
      final part = plate.geometry();
      final holeRadius = motor.mountScrew(10).clearanceDiameter(Medium) / 2;
      final expected = (plate.size * plate.size - Math.PI * (Math.pow((motor.spec.pilotDiameter + 0.2) / 2,
        2) + 4 * holeRadius * holeRadius)) * 6;
      check(part.valid() && part.solidCount() == 1 && Math.abs(part.volume() - expected) < 0.001,
        "Legacy plate keeps exact pilot/bolt geometry");
      part.close();
      assembly.addComponent("frame-" + frame,
        plate,
        AssemblyFrames.translation(if (frame == 17) 0 else if (frame == 23) 160 else 320, 0, 0));
    }
    final motor = NemaStepper.frame(23);
    for (system in ["TSLOT-30-SLOT8", "TSLOT-40-SLOT8"]) {
      final spacing = system == "TSLOT-30-SLOT8" ? 90.0 : 80.0;
      final plate = MotorPlate(motor,
        8,
        30,
        {systemId: system, railSpacing: spacing, alongPitch: 40, holeDiameter: 6.6});
      final part = plate.geometry();
      final plain = MotorPlate(motor, 8, 30).geometry();
      check(part.valid() && part.solidCount() == 1, "Profile plate is one valid solid");
      check(Math.abs(plain.volume() - part.volume() - 4 * Math.PI * 3.3 * 3.3 * 8) < 0.001,
        "Four profile bores remove the specified volume");
      check(plate.profileHolePositions().length == 4 && plate.connector("profileBolt4").frame.z == 8,
        "Four explicit profile-side connector frames");
      final holePositions = plate.profileHolePositions();
      holePositions[0] = {x: 999, y: holePositions[0].y};
      check(plate.profileHolePositions()[0].x != 999, "Profile hole positions are defensive copies");
      final probe = materia.machine.component.PartRecordings.evaluate(b -> b.cylinderZ(3.2, -0.1, 8.1, -spacing / 2,
        -20));
      final intersection = part.intersect(probe);
      check(intersection.volume() < 0.000001, "Profile bolt axis actually passes through a hole");
      intersection.close();
      probe.close();
      part.close();
      plain.close();
      assembly.addComponent(system, plate, AssemblyFrames.translation(0, system == "TSLOT-30-SLOT8" ? 150 : 300, 0));
    }
    final saved = assembly.encode();
    final loaded = MachineAssembly.decode(saved);
    final originalLines = assembly.billOfMaterials().lines();
    final restoredLines = loaded.billOfMaterials().lines();
    originalLines.sort((a, b) -> std.Comparison.compare(a.partNumber, b.partNumber));
    restoredLines.sort((a, b) -> std.Comparison.compare(a.partNumber, b.partNumber));
    final originalBom = materia.project.CanonicalJson.write(originalLines);
    final restoredBom = materia.project.CanonicalJson.write(restoredLines);
    check(originalBom == restoredBom, "Motor plate BOM survives assembly reload");
    final before = assembly.components();
    final after = loaded.components();
    before.sort((a, b) -> std.Comparison.compare(a.id, b.id));
    after.sort((a, b) -> std.Comparison.compare(a.id, b.id));
    for (i in 0...before.length) {
      final a = before[i].component;
      final b = after[i].component;
      check(a.geometryKey() == b.geometryKey(), "Mount geometry identity survives reload");
      final sa = a.geometry();
      final sb = b.geometry();
      check(sb.valid() && Math.abs(sa.volume() - sb.volume()) < 0.001, "Reload reconstructs matching mount geometry");
      sa.close();
      sb.close();
    }
    check(rejected(() -> MotorPlate(motor,
      8,
      30,
      {systemId: "TSLOT-40-SLOT8", railSpacing: 81, alongPitch: 40, holeDiameter: 6.6})),
      "Off-grid rail spacing rejected");
    check(rejected(() -> MotorPlate(motor,
      8,
      10,
      {systemId: "TSLOT-40-SLOT8", railSpacing: 80, alongPitch: 40, holeDiameter: 6.6})),
      "Insufficient plate edge rejected");
    check(rejected(() -> MotorPlate(motor,
      8,
      30,
      {systemId: "TSLOT-40-SLOT8", railSpacing: 40, alongPitch: 40, holeDiameter: 6.6})),
      "Obstructed pilot passage rejected");
    check(rejected(() -> type.create(ComponentValues().setNumber("railSpacing", 80))),
      "Inactive hole parameters cannot silently change identity");
    check(MotorPlate(NemaStepper.frame(17, 55), 6).componentType() == null,
      "Custom motor interfaces cannot silently rebuild as named motors");
    check(materia.machine.screwdriving.NemaMotorMount().fastenings().require().length == 4,
      "Existing NEMA 17 plate assembly retains four valid screw connections");
    final document = Document();
    final plate = MotorPlate(NemaStepper.frame(17), 6);
    final instance = document.createInstance("Mount", MachineKitDocuments.define(document, type, plate.values()));
    final volume = instance.shape().volume();
    final restored = DocumentCodec.decode(DocumentCodec.encode(document));
    final editable = cast(restored.element(instance.id), materia.cad.parametric.InstanceElement);
    editable.setTypedOverride("thickness", 9);
    check(Math.abs(editable.shape().volume() / volume - 1.5) < 0.000001
      && editable.connector("bolt1").location.plane.origin.z == 9,
      "Reloaded plate thickness and connectors remain editable");
    MachineKitRecipes.forget(document);
    MachineKitRecipes.forget(restored);
    document.close();
    restored.close();
    final root = std.process.Environment.variable("MATERIA_ROOT");
    if (root != null) {
      std.fs.Files.writeText(root + "/build/suppliers/vallder/motor-mounts.assembly.json", saved).unwrap();
      std.fs.Files.writeText(root + "/build/suppliers/vallder/motor-mounts.bom.json",
        std.json.Json.print(DocumentCodec.toJsonValue(assembly.billOfMaterials().lines()), "  ")).unwrap();
      if (std.process.Environment.arguments().contains("--supplier-cad"))
        supplierCad(root + "/build/suppliers/vallder/");
    }
    trace("Motor mount geometry, assembly and editable document checks passed");
  }

  /** Purchased RBK geometry remains a separate engineering requirement from the custom plate. */
  static function supplierCad(dir:String):Void {
    final bindings = SupplierJson.rows(SupplierJson.read(dir + "motor-mounts.json"), "bindings");
    final variants = SupplierJson.rows(SupplierJson.read(dir + "catalog.json"), "variants");
    final assembly = MachineAssembly();
    final plan = SourcingPlan();
    var count = 0;
    materia.machine.catalog.SupplierLibraries.setVallderDirectory(dir);
    final library = SupplierRecipeLibrary(std.fs.Files.readText(dir + "recipes.json").unwrap(),
      MachineKitComponents.defaultRegistry());
    for (binding in bindings) {
      if (binding.string("geometry_kind") == "supplier_cad") {
        final assets = SupplierJson.rows(binding, "cad");
        final sku = SupplierJson.text(binding, "sku");
        check(assets.length == 1, "RBK binding has exactly one validated STEP asset");
        final part = library.create("vallder", sku);
        final shape = part.geometry();
        check(shape.valid() && shape.volume() > 0, "Bound supplier CAD loads correctly");
        shape.close();
        assembly.addComponent("rbk-" + sku, part, AssemblyFrames.translation(count * 180, 0, 0));
        check(part.connector("motor") != null && part.connector("base") != null,
          "Supplier recipe has named mounting frames");
        final productId = SupplierJson.int(binding, "supplier_product_id");
        var variant:Null<JsonObject> = null;
        for (v in variants) {
          if (v.int("supplier_product_id") == productId) variant = v;
        }
        if (variant == null) throw "Bound RBK offer uses an exact catalogue variant";
        plan.add(SupplierJson.offer(variant, "vallder:" + sku, part.bom.partNumber, "vallder", sku,
          SupplierJson.priceMinor(variant)),
          SourcingPlan.find(SourcingDocuments.procurement(assembly), part.bom.partNumber));
        count++;
      }
    }
    check(count == 4, "Four RBK variant bindings checked");
    final lines = plan.lines(SourcingDocuments.procurement(assembly));
    for (line in lines) check(line.selected == null && line.offers.length == 1, "Supplier choice remains optional");
    std.fs.Files.writeText(dir + "supplier-motor-mounts.bom.json",
      std.json.Json.print(DocumentCodec.toJsonValue(lines), "  ")).unwrap();
    std.fs.Files.writeText(dir + "supplier-motor-mounts.assembly.json", assembly.encode()).unwrap();
    trace('Supplier motor CAD and optional sourcing checks passed: $count RBK variants');
  }
}
