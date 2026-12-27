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
import materia.project.CanonicalJson;
import sourcing.SourcingPlan;
import std.json.JsonField;
import std.json.JsonValue;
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
    var mappings = SupplierJson.rows(SupplierJson.read(output + "/fasteners.json"), "mappings");
    var registry = machinekit.component.MachineKitComponents.standard();
    var library = new SupplierRecipeLibrary(std.fs.Files.readText(output + "/recipes.json").unwrap(), registry);
    var assembly = new MachineAssembly(), plan = new SourcingPlan();
    assembly.group("Hardware samples");
    var geometry:Array<JsonValue> = [];
    var exportStep = std.process.Environment.arguments().contains("--export-step");
    var directory = output + "/step";
    if (exportStep && !std.fs.Files.metadata(directory).isOk()) std.fs.Files.createDirectory(directory).unwrap();
    for (i in 0...mappings.length) {
      var mapping = mappings[i], values = SupplierJson.object(mapping, "values");
      var typeId = mapping.string("type_id"), propertyClass = values.string("propertyClass");
      var supplierId = SupplierJson.text(mapping, "supplier_id"), sku = SupplierJson.text(mapping, "sku");
      if (typeId != "machinekit.standard.socket-head-cap-screw"
        || (propertyClass != "A2-70" && propertyClass != "8.8")) {
        throw "Unsupported fastener mapping";
      }
      var screw = cast(library.create(supplierId, sku), SocketHeadCapScrew);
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
              || Math.abs(roundtrip.volume() - part.volume()) > 0.0001) {
              throw "STEP roundtrip changed fastener volume";
            }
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
      var offerId = supplierId + ":" + SupplierJson.int(mapping, "supplier_product_id");
      plan.add(SupplierJson.offer(mapping, offerId, screw.bom.partNumber, supplierId, sku,
        SupplierJson.priceMinor(mapping)),
        SourcingPlan.find(SourcingDocuments.procurement(assembly), screw.bom.partNumber));
      plan.select(SourcingPlan.find(SourcingDocuments.procurement(assembly), screw.bom.partNumber), offerId);
      var evidence = SupplierJson.object(mapping, "evidence");
      geometry.push(CanonicalJson.toJsonValue({
        partNumber: screw.bom.partNumber,
        typeId: typeId,
        values: values,
        geometrySource: "generator",
        step: exportStep ? "step/" + filename : null,
        sha256: digest,
        geometryStatus: "generic_nominal",
        sourceUrl: mapping.field("source_url"),
        supplierEvidence: evidence,
        dimensionalComparison: {
          headDiameter: {model: screw.spec.headDiameter, supplier: evidence.field("head_diameter_mm")},
          headHeight: {model: screw.spec.headHeight, supplier: evidence.field("head_height_mm")}
        },
        compatibilityVerified: false
      }));
    }
    var bom = assembly.billOfMaterials();
    for (line in bom.lines()) {
      if (line.quantity != 2) throw "Expected two occurrences per engineering part";
    }
    var sourced = plan.lines(SourcingDocuments.procurement(assembly));
    for (line in sourced) {
      if (line.status != "review_required") throw "Unreviewed offer qualified unexpectedly";
    }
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
      SupplierJson.text(mappings[0], "sku"),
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
    var profiles = SupplierJson.rows(SupplierJson.read(output + "/profiles.json"), "profiles"),
      profileResults:Array<JsonValue> = [];
    var profileOffers = SupplierJson.rows(SupplierJson.read(output + "/profile-families.json"), "supplier_offers");
    var profileAssembly = new MachineAssembly(), profilePlan = new SourcingPlan();
    profileAssembly.group("Hardware samples");
    for (section in profiles) {
      var dimensions = SupplierJson.numbers(section, "dimensions_mm");
      var sku = SupplierJson.text(section, "sku"), systemId = section.string("system_id");
      var drawing = new DrawingExtrusionProfile(section);
      var changedSource = SupplierJson.changed(section, [
        new JsonField("supplier_id", JsonValue.Text("another-supplier")),
        new JsonField("sku", JsonValue.Text("different-sku")),
        new JsonField("source_url", JsonValue.Text("https://example.test/another-source"))
      ]);
      var other = new DrawingExtrusionProfile(changedSource);
      if (drawing.profileDesignation()
        != other.profileDesignation()) {
        throw "Supplier changed section geometry identity";
      }
      if (systemId != null) {
        var mismatchedBoundsRejected = false;
        try TSlotExtrusion.forSystem("TSLOT-40-SLOT8",
          120, 120, drawing) catch (_:Exception) mismatchedBoundsRejected = true;
        if (!mismatchedBoundsRejected) throw "Section variant attached to a different sized family";
      }
      var profile:StructuralProfile = systemId == null
        ? drawing : TSlotExtrusion.forSystem(systemId,
        dimensions[0],
        dimensions[1],
        drawing);
      var member = new ProfileMember(profile, 100, "unspecified"), shape = member.geometry();
      profileAssembly.addComponent("profile-" + sku, member);
      for (offer in profileOffers) {
        if (offer.string("sku") == sku
          && offer.string("source_section_sha256") == section.string("source_sha256")) {
          var offerSupplier = SupplierJson.text(offer, "supplier_id");
          // The published price is per metre, so it is no unit price of a cut length.
          profilePlan.add(SupplierJson.offer(offer, offerSupplier + ":" + sku, member.bom.partNumber, offerSupplier,
            sku,
            null),
            SourcingPlan.find(SourcingDocuments.procurement(profileAssembly), member.bom.partNumber));
        }
      }
      var bounds = shape.shape.bounds(), low = bounds.get_min(), high = bounds.get_max();
      if (Math.abs(high.get_x() - low.get_x() - dimensions[0]) > 0.02 || Math.abs(high.get_y()
        - low.get_y() - dimensions[1]) > 0.02) {
        throw "Drawing section native bounds differ from supplier dimensions";
      }
      var volume = shape.volume();
      shape.close();
      var longer = profile.geometry(250);
      if (Math.abs(longer.volume() / volume - 2.5) > 0.00001) throw "Profile length parameter changed section";
      longer.close();
      profileResults.push(CanonicalJson.toJsonValue({
        productId: section.field("product_id"),
        sku: sku,
        bom: member.bom,
        familyId: section.field("family_id"),
        systemId: systemId,
        sectionVariantId: drawing.profileDesignation(),
        geometrySource: systemId == null ? "drawing_extrusion" : "tslot_section_variant",
        status: "valid_parametric_geometry",
        sourceSha256: section.field("source_sha256"),
        testedLengthsMm: [100, 250],
        areaMm2: volume / 100,
        compatibilityVerified: false
      }));
    }
    save(output + "/profile-validation.json", profileResults);
    var savedProfiles = profileAssembly.encode(), reloadedProfiles = MachineAssembly.decode(savedProfiles);
    if (CanonicalJson.write(profileAssembly.billOfMaterials().lines())
      != CanonicalJson.write(reloadedProfiles.billOfMaterials().lines())) {
      throw "Measured profile BOM changed on reload";
    }
    var originalProfiles = profileAssembly.components(), restoredProfiles = reloadedProfiles.components();
    for (i in 0...originalProfiles.length) {
      var original = originalProfiles[i].component, restored = restoredProfiles[i].component;
      if (original.geometryKey()
        != restored.geometryKey()) {
        throw "Measured section geometry identity changed on reload";
      }
      var a = original.geometry(), b = restored.geometry();
      if (!b.valid() || Math.abs(a.volume() - b.volume()) > 0.001) throw "Measured section geometry changed on reload";
      a.close();
      b.close();
    }
    std.fs.Files.writeText(output + "/profiles.assembly.json", savedProfiles).unwrap();
    var profileLines = profilePlan.lines(SourcingDocuments.procurement(profileAssembly));
    for (line in profileLines) {
      if (line.selected != null || line.offers.length != 1 || line.estimatedLinePriceMinor
        != null) {
        throw "Profile sourcing must remain optional and require a cut-length quote";
      }
    }
    save(output + "/profile-sourcing-bom.json", profileLines);
    var assets = SupplierJson.rows(SupplierJson.read(output + "/cad/library.json"), "assets");
    for (asset in assets) {
      if (asset.bool("usable_geometry") == true
        && asset.string("identity_status") == "table_linked") {
        var file = SupplierJson.text(asset, "file"), sha256 = SupplierJson.text(asset, "sha256");
        var wrongHashRejected = false;
        try new SupplierCadComponent(output + "/" + file,
          "invalid", "test", "Test") catch (_:Exception) wrongHashRejected = true;
        if (!wrongHashRejected) throw "Supplier CAD hash mismatch accepted";
        var reference = new SupplierCadComponent(output + "/" + file,
          sha256,
          "CAD-" + sha256.substr(0, 16).toUpperCase(),
          "Supplier reference; mounting interfaces unqualified");
        var shape = reference.geometry();
        reference.close();
        if (!shape.valid()
          || reference.connectors().length != 0) {
          throw "Invalid CAD reference ownership or inferred mounts";
        }
        shape.close();
        var useAfterCloseRejected = false;
        try reference.geometry() catch (_:Exception) useAfterCloseRejected = true;
        if (!useAfterCloseRejected) throw "Supplier import did not close";
        save(output + "/imported-reference-example.json",
          {
            bom: reference.bom,
            assetId: asset.field("asset_id"),
            geometrySource: "supplier_cad",
            mountingFrameStatus: "unverified"
          });
        break;
      }
    }
    println('Built ${geometry.length} generator configurations, ${mappings.length*2} occurrences and optional sourcing BOM; STEP export: $exportStep');
  }

  static function save(path:String, value:Any):Void std.fs.Files.writeText(path,
    std.json.Json.print(cadkit.parametric.DocumentCodec.toJsonValue(value), "  ") + "\n").unwrap();
}
