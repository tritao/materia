import cadkit.modeling.Location;
import cadkit.modeling.Plane;
import cadkit.modeling.Vector;
import machinekit.assembly.MachineAssembly;
import machinekit.component.MachineKitComponents;
import machinekit.component.SupplierRecipeLibrary;
import machinekit.structural.DrawingExtrusionProfile;
import machinekit.structural.SlideInSlotNut;
import machinekit.structural.TSlotExtrusion;
import sourcing.SourcingPlan;

/** Exact section/envelope intersections. A collision is inconclusive where chamfers
 * are unspecified; a clear position does not qualify bearing contact or tolerances. */
class SlotHardwareChecks {
  static function check(ok:Bool, message:String):Void {
    if (!ok) throw message;
  }
  public static function main():Void {
    var root = std.process.Environment.variable("MATERIA_ROOT");
    if (root == null) root = std.fs.Files.workingDirectory().toString();
    var dir = root + "/build/suppliers/vallder/";
    var registry = MachineKitComponents.standard();
    var hardware:Dynamic =
      cadkit.parametric.DocumentCodec.parseJson(std.fs.Files.readText(dir + "hardware.json").unwrap());
    var library = new SupplierRecipeLibrary(materia.project.CanonicalJson.write(hardware), registry);
    var recipes:Array<Dynamic> = SupplierJson.rows(hardware.recipes, "recipes");
    var assembly = new MachineAssembly();
    var plan = new SourcingPlan();
    var catalog:Dynamic =
      cadkit.parametric.DocumentCodec.parseJson(std.fs.Files.readText(dir + "catalog.json").unwrap());
    var variants:Array<Dynamic> = SupplierJson.rows(catalog.variants, "variants");
    for (r in recipes) {
      var nut = library.create("vallder", SupplierJson.text(r.sku, "sku")), shape = nut.geometry();
      check(shape.valid() && shape.solidCount() == 1, "Valid threaded nut solid");
      var rebuilt = registry.byId("machinekit.structural.slide-in-slot-nut").create(nut.values());
      check(nut.bom.partNumber == rebuilt.bom.partNumber, "Nut recipe/BOM identity round trip");
      assembly.addComponent("nut-" + r.sku, nut);
      var variant:Dynamic = null;
      for (v in variants) if (v.supplier_product_id == r.supplier_product_id) variant = v;
      check(variant != null, "Exact sourcing variant exists");
      var price:Dynamic = variant.price.raw;
      var minor:Null<Int> = price.price == null
        || price.price == "" ? null : (switch Int.parse('${price.price}'.trim()) {
          case Ok(v): v;
          case Err(_): null;
        });
      if (minor != null && '$minor' != price.price) throw "Invalid price minor units";
      plan.add({
        id: "vallder:" + r.sku,
        partNumber: nut.bom.partNumber,
        supplierId: "vallder",
        supplierSku: SupplierJson.text(r.sku, "sku"),
        productUrl: SupplierJson.text(variant.url, "url"),
        observedAt: SupplierJson.text(variant.source.fetched_at, "fetched_at"),
        currency: SupplierJson.text(price.currency_code, "currency_code"),
        currencyMinorUnit: price.currency_minor_unit,
        unitPriceMinor: minor,
        taxBasis: SupplierJson.text(variant.price.tax_basis, "tax_basis"),
        inStock: variant.availability.is_in_stock == true,
        compatibilityVerified: false
      }, SourcingPlan.find(SourcingDocuments.procurement(assembly), nut.bom.partNumber));
      shape.close();
    }
    var saved = assembly.encode(), reloaded = MachineAssembly.decode(saved);
    check(materia.project.CanonicalJson.write(assembly.billOfMaterials().lines())
      == materia.project.CanonicalJson.write(reloaded.billOfMaterials().lines()),
      "Saved nut assembly preserves BOM identities");
    check(saved.indexOf("vallder") < 0, "Nut assembly geometry has no supplier dependency");
    std.fs.Files.writeText(dir + "slot-nuts.assembly.json", saved).unwrap();
    var procurement = SourcingDocuments.procurement(assembly);
    for (line in procurement) {
      var intent = line.item.procurement;
      check(intent != null && intent.kind == "Buy" && line.item.maturity == "Assumed"
        && line.item.requirements.length == 6, "Slot nut exports purchase intent and dimensional requirements");
    }
    std.fs.Files.writeText(dir + "slot-nuts.bom.json",
      std.json.Json.print(cadkit.parametric.DocumentCodec.toJsonValue(plan.lines(procurement)), "  ")).unwrap();
    if (std.process.Environment.arguments().indexOf("--recipes-only") >= 0) {
      trace('Slot nut geometry and assembly checks passed: ${recipes.length} recipes');
      return;
    }
    var sections:Dynamic =
      cadkit.parametric.DocumentCodec.parseJson(std.fs.Files.readText(dir + "profiles.json").unwrap());
    var profiles:Array<Dynamic> = SupplierJson.rows(sections.profiles, "profiles");
    var results:Array<Dynamic> = [];
    for (section in profiles) {
      if (section.system_id == null) continue;
      var dims:Array<Float> = SupplierJson.numbers(section.dimensions_mm, "dimensions_mm");
      var sectionProfile = new DrawingExtrusionProfile(section);
      var layout = TSlotExtrusion.forSystem(SupplierJson.text(section.system_id, "system_id"), dims[0], dims[1],
        sectionProfile);
      var stock = sectionProfile.geometry(40);
      var r:Dynamic = null;
      for (entry in recipes) if (entry.candidate_system_id == section.system_id && entry.values.size == "M6") r = entry;
      check(r != null, "M6 dimension binding exists");
      var nut:SlideInSlotNut = cast library.create("vallder", SupplierJson.text(r.sku, "sku"));
      var envelope = nut.fitEnvelope();
      for (face in 0...4) for (offset in layout.slotPositions(face)) {
        var best = 1e30, bestDepth = 0.0;
        // Coarse search is only for a static clearance candidate, never a seating proof.
        for (i in 0...21) {
          var depth = i * 0.25;
          var normal = face == 0 ? Vector.X() : face == 1 ? Vector.Y() : face == 2 ? new Vector(-1, 0,
            0) : new Vector(0,
            -1,
            0);
          var tangent = (face == 0 || face == 2) ? Vector.Y() : Vector.X();
          var origin = face == 0 ? new Vector(dims[0] / 2 - depth, offset, 20) : face == 1 ? new Vector(offset,
            dims[1] / 2 - depth,
            20) : face == 2 ? new Vector(
            -dims[0] / 2 + depth,
            offset,
            20) : new Vector(offset,
            -dims[1] / 2 + depth,
            20);
          var placed = envelope.placed(new Location(new Plane(origin, tangent, normal)));
          var common = stock.intersect(placed), volume = common.volume();
          common.close();
          placed.close();
          if (volume < best) {
            best = volume;
            bestDepth = depth;
          }
          if (volume < 0.000001) break;
        }
        results.push({
          family_id: section.family_id,
          section_sha256: section.source_sha256,
          nut_sku: r.sku,
          nut_dimensions: r.values,
          face: face,
          offset_mm: offset,
          ridge_top_depth_mm: bestDepth,
          intersection_mm3: best,
          status: best < 0.000001 ? "static_clearance_candidate" : "envelope_interference",
          compatibility_verified: false
        });
      }
      envelope.close();
      stock.close();
      trace('Checked measured slots: ${section.family_id}');
    }
    var report = {
      schema_version: 1,
      method: "Exact BRep intersection of unperforated sharp nut envelope and drawing extrusion",
      scope: "Static position only; 0.25 mm depth search from 0 to 5 mm. No seating, insertion motion, tolerances, engagement or strength qualification.",
      results: results
    };
    std.fs.Files.writeText(dir + "hardware-fit.json",
      std.json.Json.print(cadkit.parametric.DocumentCodec.toJsonValue(report), "  ")).unwrap();
    trace('Slot hardware checks passed: ${recipes.length} recipes, ${results.length} measured slots');
  }
}
