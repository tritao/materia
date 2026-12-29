import materia.cad.modeling.Location;
import materia.cad.modeling.Plane;
import materia.cad.modeling.Vector;
import materia.machine.assembly.MachineAssembly;
import materia.machine.component.MachineKitComponents;
import materia.machine.component.SupplierRecipeLibrary;
import materia.machine.structural.DrawingExtrusionProfile;
import materia.machine.structural.SlideInSlotNut;
import materia.machine.structural.TSlotExtrusion;
import materia.sourcing.SourcingPlan;
import std.json.JsonObject;

private typedef SlotFitResult = {
  family_id:Null<String>,
  section_sha256:Null<String>,
  nut_sku:String,
  nut_dimensions:JsonObject,
  face:Int,
  offset_mm:Float,
  ridge_top_depth_mm:Float,
  intersection_mm3:Float,
  status:String,
  compatibility_verified:Bool
};

/** Exact section/envelope intersections. A collision is inconclusive where chamfers
 * are unspecified; a clear position does not qualify bearing contact or tolerances. */
class SlotHardwareChecks {
  static function check(ok:Bool, message:String):Void {
    if (!ok) throw message;
  }
  public static function main():Void {
    var root = std.process.Environment.variable("MATERIA_ROOT");
    if (root == null) root = std.fs.Files.workingDirectory().toString();
    final dir = root + "/build/suppliers/vallder/";
    final registry = MachineKitComponents.standard();
    final hardware = SupplierJson.read(dir + "hardware.json");
    final library = SupplierRecipeLibrary(materia.project.CanonicalJson.write(hardware), registry);
    final recipes = SupplierJson.rows(hardware, "recipes");
    final assembly = MachineAssembly();
    final plan = SourcingPlan();
    final variants = SupplierJson.rows(SupplierJson.read(dir + "catalog.json"), "variants");
    for (r in recipes) {
      final sku = SupplierJson.text(r, "sku");
      final nut = library.create("vallder", sku);
      final shape = nut.geometry();
      check(shape.valid() && shape.solidCount() == 1, "Valid threaded nut solid");
      final rebuilt = registry.byId("machinekit.structural.slide-in-slot-nut").create(nut.values());
      check(nut.bom.partNumber == rebuilt.bom.partNumber, "Nut recipe/BOM identity round trip");
      assembly.addComponent("nut-" + sku, nut);
      final productId = SupplierJson.int(r, "supplier_product_id");
      var variant:Null<JsonObject> = null;
      for (v in variants) {
        if (v.int("supplier_product_id") == productId) variant = v;
      }
      if (variant == null) throw "Exact sourcing variant exists";
      plan.add(SupplierJson.offer(variant, "vallder:" + sku, nut.bom.partNumber, "vallder", sku,
        SupplierJson.priceMinor(variant)),
        SourcingPlan.find(SourcingDocuments.procurement(assembly), nut.bom.partNumber));
      shape.close();
    }
    final saved = assembly.encode();
    final reloaded = MachineAssembly.decode(saved);
    check(materia.project.CanonicalJson.write(assembly.billOfMaterials().lines())
      == materia.project.CanonicalJson.write(reloaded.billOfMaterials().lines()),
      "Saved nut assembly preserves BOM identities");
    check(!saved.contains("vallder"), "Nut assembly geometry has no supplier dependency");
    std.fs.Files.writeText(dir + "slot-nuts.assembly.json", saved).unwrap();
    final procurement = SourcingDocuments.procurement(assembly);
    for (line in procurement) {
      final intent = line.item.procurement;
      check(intent != null && intent.kind == "Buy" && line.item.maturity == "Assumed"
        && line.item.requirements.length == 6, "Slot nut exports purchase intent and dimensional requirements");
    }
    std.fs.Files.writeText(dir + "slot-nuts.bom.json",
      std.json.Json.print(materia.cad.parametric.DocumentCodec.toJsonValue(plan.lines(procurement)), "  ")).unwrap();
    if (std.process.Environment.arguments().contains("--recipes-only")) {
      trace('Slot nut geometry and assembly checks passed: ${recipes.length} recipes');
      return;
    }
    final profiles = SupplierJson.rows(SupplierJson.read(dir + "profiles.json"), "profiles");
    final results:Array<SlotFitResult> = [];
    for (section in profiles) {
      final systemId = section.string("system_id");
      if (systemId == null) continue;
      final dims = SupplierJson.numbers(section, "dimensions_mm");
      final familyId = section.string("family_id");
      final sectionProfile = DrawingExtrusionProfile(section);
      final layout = TSlotExtrusion.forSystem(systemId, dims[0], dims[1],
        sectionProfile);
      final stock = sectionProfile.geometry(40);
      var r:Null<JsonObject> = null;
      for (entry in recipes) {
        if (entry.string("candidate_system_id") == systemId
          && SupplierJson.object(entry, "values").string("size") == "M6") {
          r = entry;
        }
      }
      if (r == null) throw "M6 dimension binding exists";
      final nutSku = SupplierJson.text(r, "sku");
      final nut = cast(library.create("vallder", nutSku), SlideInSlotNut);
      final envelope = nut.fitEnvelope();
      for (face in 0...4) {
        for (offset in layout.slotPositions(face)) {
          var best = Math.POSITIVE_INFINITY;
          var bestDepth = 0.0;
          // Coarse search is only for a static clearance candidate, never a seating proof.
          for (i in 0...21) {
            final depth = i * 0.25;
            final normal = if (face == 0) Vector.X() else if (face == 1) Vector.Y() else if (face == 2) Vector(-1, 0,
              0) else Vector(0,
              -1,
              0);
            final tangent = (face == 0 || face == 2) ? Vector.Y() : Vector.X();
            final origin = if (face == 0) Vector(dims[0] / 2 - depth, offset, 20) else if (face == 1) Vector(offset,
              dims[1] / 2 - depth,
              20) else if (face == 2) Vector(
              -dims[0] / 2 + depth,
              offset,
              20) else Vector(offset,
              -dims[1] / 2 + depth,
              20);
            final placed = envelope.placed(Location(Plane(origin, tangent, normal)));
            final common = stock.intersect(placed);
            final volume = common.volume();
            common.close();
            placed.close();
            if (volume < best) {
              best = volume;
              bestDepth = depth;
            }
            if (volume < 0.000001) break;
          }
          results.push({
            family_id: familyId,
            section_sha256: section.string("source_sha256"),
            nut_sku: nutSku,
            nut_dimensions: SupplierJson.object(r, "values"),
            face: face,
            offset_mm: offset,
            ridge_top_depth_mm: bestDepth,
            intersection_mm3: best,
            status: best < 0.000001 ? "static_clearance_candidate" : "envelope_interference",
            compatibility_verified: false
          });
        }
      }
      envelope.close();
      stock.close();
      trace('Checked measured slots: $familyId');
    }
    final report = {
      schema_version: 1,
      method: "Exact BRep intersection of unperforated sharp nut envelope and drawing extrusion",
      scope: "Static position only; 0.25 mm depth search from 0 to 5 mm. No seating, insertion motion, tolerances, engagement or strength qualification.",
      results: results
    };
    std.fs.Files.writeText(dir + "hardware-fit.json",
      std.json.Json.print(materia.cad.parametric.DocumentCodec.toJsonValue(report), "  ")).unwrap();
    trace('Slot hardware checks passed: ${recipes.length} recipes, ${results.length} measured slots');
  }
}
