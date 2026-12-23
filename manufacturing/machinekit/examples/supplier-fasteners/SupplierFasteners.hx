import cadkit.Shape;
import cadkit.modeling.Part;
import machinekit.assembly.MachineAssembly;
import machinekit.component.ComponentValues;
import machinekit.component.SupplierCadComponent;
import machinekit.component.SupplierRecipeLibrary;
import machinekit.standard.SocketHeadCapScrew;
import machinekit.structural.DrawingExtrusionProfile;
import machinekit.structural.FrameAssembly.StructuralProfile;
import machinekit.structural.ProfileMember;
import machinekit.structural.TSlotExtrusion;
import materia.assembly.AssemblyFrames;
import sourcing.SourcingPlan;
import std.text.StringBuilder;

/** Generates generic ISO 4762 geometry from supplier-derived size/class/length mappings.
 * Supplier dimensions remain evidence: discrepancies do not rewrite generic geometry.
 */
class SupplierFasteners {
  public static function main() {
    SourcingChecks.run();
    TSlotFamilyChecks.run();
    ProfileRecipeChecks.run();
    var root = std.process.Environment.variable("MATERIA_ROOT");
    if (root == null) root = std.fs.Files.workingDirectory().toString();
    var output = root + "/build/suppliers/vallder";
    var input:Dynamic =
      cadkit.parametric.DocumentCodec.parseJson(std.fs.Files.readText(output + "/fasteners.json").unwrap());
    var mappings:Array<Dynamic> = SupplierJson.rows(input.mappings, "mappings");
    var registry = machinekit.component.MachineKitComponents.standard();
    var library = new SupplierRecipeLibrary(std.fs.Files.readText(output + "/recipes.json").unwrap(), registry);
    var assembly = new MachineAssembly(), plan = new SourcingPlan();
    assembly.group("Hardware samples");
    var geometry:Array<Dynamic> = [];
    var exportStep = std.process.Environment.arguments().indexOf("--export-step") >= 0;
    var directory = output + "/step";
    if (exportStep && !std.fs.Files.metadata(directory).isOk()) std.fs.Files.createDirectory(directory).unwrap();
    for (i in 0...mappings.length) {
      var mapping = mappings[i], values = mapping.values;
      if (mapping.type_id != "machinekit.standard.socket-head-cap-screw"
        || (values.propertyClass != "A2-70" && values.propertyClass != "8.8")) throw "Unsupported fastener mapping";
      var screw:SocketHeadCapScrew = cast library.create(SupplierJson.text(mapping.supplier_id, "supplier_id"),
        SupplierJson.text(mapping.sku, "sku"));
      var part = screw.geometry();
      var filename = screw.designation + ".step";
      var digest:Null<String> = null;
      {
        defer part.close();
        if (!part.valid() || part.volume() <= 0) throw "Invalid generated fastener";
        if (exportStep) {
          part.exportStep(directory + "/" + filename);
          var roundtrip = new Part(Shape.importStep(directory + "/" + filename));
          {
            defer roundtrip.close();
            if (!roundtrip.valid()
              || Math.abs(roundtrip.volume() - part.volume()) > 0.0001) throw "STEP roundtrip changed fastener volume";
          }
          var bytes = std.crypto.Sha256.digest(std.fs.Files.read(directory + "/" + filename).unwrap());
          var hex = new StringBuilder();
          for (j in 0...bytes.length) hex.append(std.text.Format.hex(bytes.get(j), 2));
          digest = hex.toString();
        }
      }
      // Two occurrences demonstrate supplier-independent BOM aggregation.
      assembly.addComponent('screw-$i-a', screw, AssemblyFrames.translation(i * 25, 0, 0));
      assembly.addComponent('screw-$i-b', screw, AssemblyFrames.translation(i * 25, 25, 0));
      var price:Dynamic = mapping.price.raw;
      var minor:Null<Int> = price.price == null
        || price.price == "" ? null : (switch Int.parse('${price.price}'.trim()) {
          case Ok(v): v;
          case Err(_): null;
        });
      if (minor != null && '$minor' != price.price) throw "Invalid price minor units";
      var offerId = mapping.supplier_id + ":" + mapping.supplier_product_id;
      plan.add({
        id: offerId,
        partNumber: screw.bom.partNumber,
        supplierId: SupplierJson.text(mapping.supplier_id, "supplier_id"),
        supplierSku: SupplierJson.text(mapping.sku, "sku"),
        productUrl: SupplierJson.text(mapping.url, "url"),
        observedAt: SupplierJson.text(mapping.source.fetched_at, "fetched_at"),
        currency: SupplierJson.text(price.currency_code, "currency_code"),
        currencyMinorUnit: price.currency_minor_unit,
        unitPriceMinor: minor,
        taxBasis: SupplierJson.text(mapping.price.tax_basis, "tax_basis"),
        inStock: mapping.availability.is_in_stock == true,
        compatibilityVerified: false
      }, SourcingPlan.find(SourcingDocuments.procurement(assembly), screw.bom.partNumber));
      plan.select(SourcingPlan.find(SourcingDocuments.procurement(assembly), screw.bom.partNumber), offerId);
      geometry.push({
        partNumber: screw.bom.partNumber,
        typeId: mapping.type_id,
        values: values,
        geometrySource: "generator",
        step: exportStep ? "step/" + filename : null,
        sha256: digest,
        geometryStatus: "generic_nominal",
        sourceUrl: mapping.source_url,
        supplierEvidence: mapping.evidence,
        dimensionalComparison: {
          headDiameter: {model: screw.spec.headDiameter, supplier: mapping.evidence.head_diameter_mm},
          headHeight: {model: screw.spec.headHeight, supplier: mapping.evidence.head_height_mm}
        },
        compatibilityVerified: false
      });
    }
    var bom = assembly.billOfMaterials();
    for (line in bom.lines()) if (line.quantity != 2) throw "Expected two occurrences per engineering part";
    var sourced = plan.lines(SourcingDocuments.procurement(assembly));
    for (line in sourced) if (line.status != "review_required") throw "Unreviewed offer qualified unexpectedly";
    save(output + "/geometry.json", geometry);
    save(output + "/engineering-bom.json", bom.lines());
    save(output + "/sourcing-bom.json", sourced);
    std.fs.Files.writeText(output + "/fasteners.assembly.json", assembly.encode()).unwrap();
    // Cut stock is configured at runtime: a supplier SKU does not invent a cut length.
    var missingLengthRejected = false;
    try library.create("vallder", "1058001") catch (_:Exception) missingLengthRejected = true;
    if (!missingLengthRejected) throw "Rail binding silently chose a cut length";
    var overrideRejected = false;
    try library.create("vallder",
      SupplierJson.text(mappings[0].sku, "sku"),
      new ComponentValues().setToken("size", "M20")) catch (_:Exception) overrideRejected = true;
    if (!overrideRejected) throw "Supplier-bound screw size was overridden";
    var rail = library.create("vallder", "1058001", new ComponentValues().setNumber("length", 300));
    var railShape = rail.geometry();
    if (!railShape.valid()) throw "Invalid generator rail";
    railShape.close();
    save(output + "/rail-recipe-example.json",
      {
        bom: rail.bom,
        geometrySource: "generator",
        lengthMm: 300,
        sourcingStatus: "quote_required",
        note: "Price per metre and cutting charges require separate treatment"
      });
    var profileInput:Dynamic =
      cadkit.parametric.DocumentCodec.parseJson(std.fs.Files.readText(output + "/profiles.json").unwrap());
    var profiles:Array<Dynamic> = SupplierJson.rows(profileInput.profiles, "profiles"),
      profileResults:Array<Dynamic> = [];
    var profileOffersInput:Dynamic =
      cadkit.parametric.DocumentCodec.parseJson(std.fs.Files.readText(output + "/profile-families.json").unwrap());
    var profileOffers:Array<Dynamic> = SupplierJson.rows(profileOffersInput.supplier_offers, "supplier_offers");
    var profileAssembly = new MachineAssembly(), profilePlan = new SourcingPlan();
    profileAssembly.group("Hardware samples");
    for (section in profiles) {
      var dimensions:Array<Float> = SupplierJson.numbers(section.dimensions_mm, "dimensions_mm");
      var drawing = new DrawingExtrusionProfile(section);
      var changedSource:Dynamic =
        cadkit.parametric.DocumentCodec.parseJson(materia.project.CanonicalJson.write(section));
      changedSource.supplier_id = "another-supplier";
      changedSource.sku = "different-sku";
      changedSource.source_url = "https://example.test/another-source";
      var other = new DrawingExtrusionProfile(changedSource);
      if (drawing.profileDesignation()
        != other.profileDesignation()) throw "Supplier changed section geometry identity";
      if (section.system_id != null) {
        var mismatchedBoundsRejected = false;
        try TSlotExtrusion.forSystem("TSLOT-40-SLOT8",
          120, 120, drawing) catch (_:Exception) mismatchedBoundsRejected = true;
        if (!mismatchedBoundsRejected) throw "Section variant attached to a different sized family";
      }
      var profile:StructuralProfile = section.system_id == null
        ? drawing : TSlotExtrusion.forSystem(SupplierJson.text(section.system_id, "system_id"),
        dimensions[0],
        dimensions[1],
        drawing);
      var member = new ProfileMember(profile, 100, "unspecified"), shape = member.geometry();
      profileAssembly.addComponent("profile-" + section.sku, member);
      for (offer in profileOffers) if (offer.sku == section.sku
        && offer.source_section_sha256 == section.source_sha256) {
        var raw:Dynamic = offer.price.raw;
        profilePlan.add({
          id: offer.supplier_id + ":" + offer.sku,
          partNumber: member.bom.partNumber,
          supplierId: SupplierJson.text(offer.supplier_id, "supplier_id"),
          supplierSku: SupplierJson.text(offer.sku, "sku"),
          productUrl: SupplierJson.text(offer.url, "url"),
          observedAt: SupplierJson.text(offer.source.fetched_at, "fetched_at"),
          currency: SupplierJson.text(raw.currency_code, "currency_code"),
          currencyMinorUnit: raw.currency_minor_unit,
          unitPriceMinor: null,
          taxBasis: SupplierJson.text(offer.price.tax_basis, "tax_basis"),
          inStock: offer.availability.is_in_stock == true,
          compatibilityVerified: false
        }, SourcingPlan.find(SourcingDocuments.procurement(profileAssembly), member.bom.partNumber));
      }
      var bounds = shape.shape.bounds(), low = bounds.get_min(), high = bounds.get_max();
      if (Math.abs(high.get_x() - low.get_x() - dimensions[0]) > 0.02 || Math.abs(high.get_y()
        - low.get_y() - dimensions[1]) > 0.02) throw "Drawing section native bounds differ from supplier dimensions";
      var volume = shape.volume();
      shape.close();
      var longer = profile.geometry(250);
      if (Math.abs(longer.volume() / volume - 2.5) > 0.00001) throw "Profile length parameter changed section";
      longer.close();
      profileResults.push({
        productId: section.product_id,
        sku: section.sku,
        bom: member.bom,
        familyId: section.family_id,
        systemId: section.system_id,
        sectionVariantId: drawing.profileDesignation(),
        geometrySource: section.system_id == null ? "drawing_extrusion" : "tslot_section_variant",
        status: "valid_parametric_geometry",
        sourceSha256: section.source_sha256,
        testedLengthsMm: [100, 250],
        areaMm2: volume / 100,
        compatibilityVerified: false
      });
    }
    save(output + "/profile-validation.json", profileResults);
    var savedProfiles = profileAssembly.encode(), reloadedProfiles = MachineAssembly.decode(savedProfiles);
    if (materia.project.CanonicalJson.write(profileAssembly.billOfMaterials().lines()) != materia.project.CanonicalJson
      .write(reloadedProfiles.billOfMaterials().lines())) throw "Measured profile BOM changed on reload";
    var originalProfiles = profileAssembly.components(), restoredProfiles = reloadedProfiles.components();
    for (i in 0...originalProfiles.length) {
      var original = originalProfiles[i].component, restored = restoredProfiles[i].component;
      if (original.geometryKey()
        != restored.geometryKey()) throw "Measured section geometry identity changed on reload";
      var a = original.geometry(), b = restored.geometry();
      if (!b.valid() || Math.abs(a.volume() - b.volume()) > 0.001) throw "Measured section geometry changed on reload";
      a.close();
      b.close();
    }
    std.fs.Files.writeText(output + "/profiles.assembly.json", savedProfiles).unwrap();
    var profileLines = profilePlan.lines(SourcingDocuments.procurement(profileAssembly));
    for (line in profileLines) if (line.selected != null || line.offers.length != 1 || line.estimatedLinePriceMinor
      != null) throw "Profile sourcing must remain optional and require a cut-length quote";
    save(output + "/profile-sourcing-bom.json", profileLines);
    var importedLibrary:Dynamic =
      cadkit.parametric.DocumentCodec.parseJson(std.fs.Files.readText(output + "/cad/library.json").unwrap());
    var assets:Array<Dynamic> = SupplierJson.rows(importedLibrary.assets, "assets");
    for (asset in assets) if (asset.usable_geometry == true && asset.identity_status == "table_linked") {
      var wrongHashRejected = false;
      try new SupplierCadComponent(output + "/" + asset.file,
        "invalid", "test", "Test") catch (_:Exception) wrongHashRejected = true;
      if (!wrongHashRejected) throw "Supplier CAD hash mismatch accepted";
      var reference = new SupplierCadComponent(output + "/" + asset.file,
        SupplierJson.text(asset.sha256, "sha256"),
        "CAD-" + asset.sha256.substr(0, 16).toUpperCase(),
        "Supplier reference; mounting interfaces unqualified");
      var shape = reference.geometry();
      reference.close();
      if (!shape.valid()
        || reference.connectors().length != 0) throw "Invalid CAD reference ownership or inferred mounts";
      shape.close();
      var useAfterCloseRejected = false;
      try reference.geometry() catch (_:Exception) useAfterCloseRejected = true;
      if (!useAfterCloseRejected) throw "Supplier import did not close";
      save(output + "/imported-reference-example.json",
        {bom: reference.bom, assetId: asset.asset_id, geometrySource: "supplier_cad",
        mountingFrameStatus: "unverified"});
      break;
    }
    println('Built ${geometry.length} generator configurations, ${mappings.length*2} occurrences and optional sourcing BOM; STEP export: $exportStep');
  }

  static function save(path:String, value:Dynamic):Void std.fs.Files.writeText(path,
    std.json.Json.print(cadkit.parametric.DocumentCodec.toJsonValue(value), "  ") + "\n").unwrap();
}
