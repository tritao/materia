import cadkit.modeling.Part;
import cadkit.parametric.Document;
import cadkit.parametric.DocumentCodec;
import machinekit.assembly.MachineAssembly;
import machinekit.assembly.MotorPlate;
import machinekit.component.ComponentValues;
import machinekit.component.MachineKitComponents;
import machinekit.component.SupplierRecipeLibrary;
import machinekit.document.MachineKitDocuments;
import machinekit.document.MachineKitRecipes;
import machinekit.motion.NemaStepper;
import materia.assembly.AssemblyFrames;
import sourcing.SourcingPlan;

class MotorMountChecks {
  static function check(ok:Bool, message:String):Void {
    if (!ok) throw message;
  }
  static function rejected(fn:Void->Void):Bool {
    try fn() catch (_:Exception) return true;
    return false;
  }
  public static function main():Void {
    var registry = MachineKitComponents.defaultRegistry(), type = MotorPlate.recipeType();
    check(registry.has(type.id), "Motor plate registered by default");
    var assembly = new MachineAssembly();
    for (frame in [17, 23, 34]) {
      var motor = NemaStepper.frame(frame), plate = new MotorPlate(motor, 6);
      var part = plate.geometry(), holeRadius = motor.mountScrew(10).clearanceDiameter(Medium) / 2;
      var expected = (plate.size * plate.size - Math.PI * (Math.pow((motor.spec.pilotDiameter + 0.2) / 2,
        2) + 4 * holeRadius * holeRadius)) * 6;
      check(part.valid() && part.solidCount() == 1 && Math.abs(part.volume() - expected) < 0.001,
        "Legacy plate keeps exact pilot/bolt geometry");
      part.close();
      assembly.addComponent("frame-" + frame,
        plate,
        AssemblyFrames.translation(frame == 17 ? 0 : frame == 23 ? 160 : 320, 0, 0));
    }
    var motor = NemaStepper.frame(23);
    for (system in ["TSLOT-30-SLOT8", "TSLOT-40-SLOT8"]) {
      var spacing = system == "TSLOT-30-SLOT8" ? 90.0 : 80.0;
      var plate = new MotorPlate(motor,
        8,
        30,
        {systemId: system, railSpacing: spacing, alongPitch: 40, holeDiameter: 6.6});
      var part = plate.geometry(), plain = new MotorPlate(motor, 8, 30).geometry();
      check(part.valid() && part.solidCount() == 1, "Profile plate is one valid solid");
      check(Math.abs(plain.volume() - part.volume() - 4 * Math.PI * 3.3 * 3.3 * 8) < 0.001,
        "Four profile bores remove the specified volume");
      check(plate.profileHolePositions().length == 4 && plate.connector("profileBolt4").frame.z == 8,
        "Four explicit profile-side connector frames");
      var holePositions = plate.profileHolePositions();
      holePositions[0] = {x: 999, y: holePositions[0].y};
      check(plate.profileHolePositions()[0].x != 999, "Profile hole positions are defensive copies");
      var probe = Part.cylinderSpan(3.2, -0.1, 8.1, -spacing / 2, -20), intersection = part.intersect(probe);
      check(intersection.volume() < 0.000001, "Profile bolt axis actually passes through a hole");
      intersection.close();
      probe.close();
      part.close();
      plain.close();
      assembly.addComponent(system, plate, AssemblyFrames.translation(0, system == "TSLOT-30-SLOT8" ? 150 : 300, 0));
    }
    var saved = assembly.encode(), loaded = MachineAssembly.decode(saved);
    var originalLines = assembly.billOfMaterials().lines(), restoredLines = loaded.billOfMaterials().lines();
    originalLines.sort((a, b) -> std.Comparison.compare(a.partNumber, b.partNumber));
    restoredLines.sort((a, b) -> std.Comparison.compare(a.partNumber, b.partNumber));
    var originalBom = materia.project.CanonicalJson.write(originalLines),
      restoredBom = materia.project.CanonicalJson.write(restoredLines);
    check(originalBom == restoredBom, "Motor plate BOM survives assembly reload");
    var before = assembly.components(), after = loaded.components();
    before.sort((a, b) -> std.Comparison.compare(a.id, b.id));
    after.sort((a, b) -> std.Comparison.compare(a.id, b.id));
    for (i in 0...before.length) {
      var a = before[i].component, b = after[i].component;
      check(a.geometryKey() == b.geometryKey(), "Mount geometry identity survives reload");
      var sa = a.geometry(), sb = b.geometry();
      check(sb.valid() && Math.abs(sa.volume() - sb.volume()) < 0.001, "Reload reconstructs matching mount geometry");
      sa.close();
      sb.close();
    }
    check(rejected(() -> new MotorPlate(motor,
      8,
      30,
      {systemId: "TSLOT-40-SLOT8", railSpacing: 81, alongPitch: 40, holeDiameter: 6.6})),
      "Off-grid rail spacing rejected");
    check(rejected(() -> new MotorPlate(motor,
      8,
      10,
      {systemId: "TSLOT-40-SLOT8", railSpacing: 80, alongPitch: 40, holeDiameter: 6.6})),
      "Insufficient plate edge rejected");
    check(rejected(() -> new MotorPlate(motor,
      8,
      30,
      {systemId: "TSLOT-40-SLOT8", railSpacing: 40, alongPitch: 40, holeDiameter: 6.6})),
      "Obstructed pilot passage rejected");
    check(rejected(() -> type.create(new ComponentValues().setNumber("railSpacing", 80))),
      "Inactive hole parameters cannot silently change identity");
    check(new MotorPlate(NemaStepper.frame(17, 55), 6).componentType() == null,
      "Custom motor interfaces cannot silently rebuild as named motors");
    check(new machinekit.screwdriving.NemaMotorMount().fastenings().require().length == 4,
      "Existing NEMA 17 plate assembly retains four valid screw connections");
    var document = new Document(), plate = new MotorPlate(NemaStepper.frame(17), 6);
    var instance = document.createInstance("Mount", MachineKitDocuments.define(document, type, plate.values()));
    var volume = instance.shape().volume();
    var restored = DocumentCodec.decode(DocumentCodec.encode(document));
    var editable:cadkit.parametric.InstanceElement = cast restored.element(instance.id);
    editable.setTypedOverride("thickness", 9);
    check(Math.abs(editable.shape().volume() / volume - 1.5) < 0.000001
      && editable.connector("bolt1").location.plane.origin.z == 9,
      "Reloaded plate thickness and connectors remain editable");
    MachineKitRecipes.forget(document);
    MachineKitRecipes.forget(restored);
    document.close();
    restored.close();
    var root = std.process.Environment.variable("MATERIA_ROOT");
    if (root != null) {
      std.fs.Files.writeText(root + "/build/suppliers/vallder/motor-mounts.assembly.json", saved).unwrap();
      std.fs.Files.writeText(root + "/build/suppliers/vallder/motor-mounts.bom.json",
        std.json.Json.print(DocumentCodec.toJsonValue(assembly.billOfMaterials().lines()), "  ")).unwrap();
      if (std.process.Environment.arguments().indexOf("--supplier-cad") >= 0)
        supplierCad(root + "/build/suppliers/vallder/");
    }
    trace("Motor mount geometry, assembly and editable document checks passed");
  }

  /** Purchased RBK geometry remains a separate engineering requirement from the custom plate. */
  static function supplierCad(dir:String):Void {
    var report:Dynamic = DocumentCodec.parseJson(std.fs.Files.readText(dir + "motor-mounts.json").unwrap());
    var catalog:Dynamic = DocumentCodec.parseJson(std.fs.Files.readText(dir + "catalog.json").unwrap());
    var bindings:Array<Dynamic> = SupplierJson.rows(report.bindings, "bindings"),
      variants:Array<Dynamic> = SupplierJson.rows(catalog.variants, "variants");
    var assembly = new MachineAssembly(), plan = new SourcingPlan(), count = 0;
    machinekit.catalog.SupplierLibraries.setVallderDirectory(dir);
    var library = new SupplierRecipeLibrary(std.fs.Files.readText(dir + "recipes.json").unwrap(),
      MachineKitComponents.defaultRegistry());
    for (binding in bindings) if (binding.geometry_kind == "supplier_cad") {
      var assets:Array<Dynamic> = SupplierJson.rows(binding.cad, "cad");
      check(assets.length == 1, "RBK binding has exactly one validated STEP asset");
      var part = library.create("vallder", SupplierJson.text(binding.sku, "sku"));
      var shape = part.geometry();
      check(shape.valid() && shape.volume() > 0, "Bound supplier CAD loads correctly");
      shape.close();
      assembly.addComponent("rbk-" + binding.sku, part, AssemblyFrames.translation(count * 180, 0, 0));
      check(part.connector("motor") != null && part.connector("base") != null,
        "Supplier recipe has named mounting frames");
      var variant:Dynamic = null;
      for (v in variants) if (v.supplier_product_id == binding.supplier_product_id) variant = v;
      check(variant != null, "Bound RBK offer uses an exact catalogue variant");
      var price:Dynamic = variant.price.raw;
      var minor:Null<Int> = price.price == null
        || price.price == "" ? null : (switch Int.parse('${price.price}'.trim()) {
          case Ok(v): v;
          case Err(_): null;
        });
      if (minor != null && '$minor' != price.price) throw "Invalid price minor units";
      plan.add({
        id: "vallder:" + binding.sku,
        partNumber: part.bom.partNumber,
        supplierId: "vallder",
        supplierSku: SupplierJson.text(binding.sku, "sku"),
        productUrl: SupplierJson.text(variant.url, "url"),
        observedAt: SupplierJson.text(variant.source.fetched_at, "fetched_at"),
        currency: SupplierJson.text(price.currency_code, "currency_code"),
        currencyMinorUnit: price.currency_minor_unit,
        unitPriceMinor: minor,
        taxBasis: SupplierJson.text(variant.price.tax_basis, "tax_basis"),
        inStock: variant.availability.is_in_stock == true,
        compatibilityVerified: false
      }, SourcingPlan.find(SourcingDocuments.procurement(assembly), part.bom.partNumber));
      count++;
    }
    check(count == 4, "Four RBK variant bindings checked");
    var lines = plan.lines(SourcingDocuments.procurement(assembly));
    for (line in lines) check(line.selected == null && line.offers.length == 1, "Supplier choice remains optional");
    std.fs.Files.writeText(dir + "supplier-motor-mounts.bom.json",
      std.json.Json.print(DocumentCodec.toJsonValue(lines), "  ")).unwrap();
    std.fs.Files.writeText(dir + "supplier-motor-mounts.assembly.json", assembly.encode()).unwrap();
    trace('Supplier motor CAD and optional sourcing checks passed: $count RBK variants');
  }
}
