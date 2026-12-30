import materia.assembly.AssemblyFrames;
import materia.cad.Shape;
import materia.cad.modeling.Part;
import materia.machine.assembly.MachineAssembly;
import materia.machine.component.ComponentValues;
import materia.machine.component.SupplierCadComponent;
import materia.machine.component.SupplierRecipeLibrary;
import materia.machine.standard.SocketHeadCapScrew;
import materia.machine.structural.DrawingExtrusionProfile;
import materia.machine.structural.FrameAssembly.StructuralProfile;
import materia.machine.structural.ProfileMember;
import materia.machine.structural.TSlotExtrusion;
import materia.project.CanonicalJson;
import materia.sourcing.SourcingPlan;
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
    final output = root + "/build/suppliers/vallder";
    final mappings = SupplierJson.rows(SupplierJson.read(output + "/fasteners.json"), "mappings");
    final registry = materia.machine.component.MachineKitComponents.standard();
    final library = SupplierRecipeLibrary(std.fs.Files.readText(output + "/recipes.json").unwrap(), registry);
    final assembly = MachineAssembly();
    final plan = SourcingPlan();
    assembly.group("Hardware samples");
    final geometry:Array<JsonValue> = [];
    final exportStep = std.process.Environment.arguments().contains("--export-step");
    final directory = output + "/step";
    if (exportStep && !std.fs.Files.metadata(directory).isOk()) std.fs.Files.createDirectory(directory).unwrap();
    for (i in 0...mappings.length) {
      final mapping = mappings[i];
      final values = SupplierJson.object(mapping, "values");
      final typeId = mapping.string("type_id");
      final propertyClass = values.string("propertyClass");
      final supplierId = SupplierJson.text(mapping, "supplier_id");
      final sku = SupplierJson.text(mapping, "sku");
      if (typeId != "machinekit.standard.socket-head-cap-screw"
        || (propertyClass != "A2-70" && propertyClass != "8.8")) {
        throw "Unsupported fastener mapping";
      }
      final screw = cast(library.create(supplierId, sku), SocketHeadCapScrew);
      final part = screw.geometry();
      final filename = screw.designation + ".step";
      var digest:Null<String> = null;
      {
        defer part.close();
        if (!part.valid() || part.volume() <= 0) throw "Invalid generated fastener";
        if (exportStep) {
          part.exportStep(directory + "/" + filename);
          final roundtrip = Part(Shape.importStep(directory + "/" + filename));
          {
            defer roundtrip.close();
            if (!roundtrip.valid()
              || Math.abs(roundtrip.volume() - part.volume()) > 0.0001) {
              throw "STEP roundtrip changed fastener volume";
            }
          }
          final bytes = std.crypto.Sha256.digest(std.fs.Files.read(directory + "/" + filename).unwrap());
          final hex = StringBuilder();
          for (j in 0...bytes.length) hex.append(std.text.Format.hex(bytes.get(j), 2));
          digest = hex.toString();
        }
      }
      // Two occurrences demonstrate supplier-independent BOM aggregation.
      assembly.addComponent('screw-$i-a', screw, AssemblyFrames.translation(i * 25, 0, 0));
      assembly.addComponent('screw-$i-b', screw, AssemblyFrames.translation(i * 25, 25, 0));
      final offerId = supplierId + ":" + SupplierJson.int(mapping, "supplier_product_id");
      plan.add(SupplierJson.offer(mapping, offerId, screw.bom.partNumber, supplierId, sku,
        SupplierJson.priceMinor(mapping)),
        SourcingPlan.find(SourcingDocuments.procurement(assembly), screw.bom.partNumber));
      plan.select(SourcingPlan.find(SourcingDocuments.procurement(assembly), screw.bom.partNumber), offerId);
      final evidence = SupplierJson.object(mapping, "evidence");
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
    final bom = assembly.billOfMaterials();
    for (line in bom.lines()) {
      if (line.quantity != 2) throw "Expected two occurrences per engineering part";
    }
    final sourced = plan.lines(SourcingDocuments.procurement(assembly));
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
      ComponentValues().setToken("size", "M20")) catch (_:Exception) overrideRejected = true;
    if (!overrideRejected) throw "Supplier-bound screw size was overridden";
    final rail = library.create("vallder", "1058001", ComponentValues().setNumber("length", 300));
    final railShape = rail.geometry();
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
    final profiles = SupplierJson.rows(SupplierJson.read(output + "/profiles.json"), "profiles");
    final profileResults:Array<JsonValue> = [];
    final profileOffers = SupplierJson.rows(SupplierJson.read(output + "/profile-families.json"), "supplier_offers");
    final profileAssembly = MachineAssembly();
    final profilePlan = SourcingPlan();
    profileAssembly.group("Hardware samples");
    for (section in profiles) {
      final dimensions = SupplierJson.numbers(section, "dimensions_mm");
      final sku = SupplierJson.text(section, "sku");
      final systemId = section.string("system_id");
      final drawing = DrawingExtrusionProfile(section);
      final changedSource = SupplierJson.changed(section, [
        JsonField("supplier_id", JsonValue.Text("another-supplier")),
        JsonField("sku", JsonValue.Text("different-sku")),
        JsonField("source_url", JsonValue.Text("https://example.test/another-source"))
      ]);
      final other = DrawingExtrusionProfile(changedSource);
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
      final profile:StructuralProfile = systemId == null
        ? drawing : TSlotExtrusion.forSystem(systemId,
        dimensions[0],
        dimensions[1],
        drawing);
      final member = ProfileMember(profile, 100, "unspecified");
      final shape = member.geometry();
      profileAssembly.addComponent("profile-" + sku, member);
      for (offer in profileOffers) {
        if (offer.string("sku") == sku
          && offer.string("source_section_sha256") == section.string("source_sha256")) {
          final offerSupplier = SupplierJson.text(offer, "supplier_id");
          // The published price is per metre, so it is no unit price of a cut length.
          profilePlan.add(SupplierJson.offer(offer, offerSupplier + ":" + sku, member.bom.partNumber, offerSupplier,
            sku,
            null),
            SourcingPlan.find(SourcingDocuments.procurement(profileAssembly), member.bom.partNumber));
        }
      }
      final bounds = shape.shape.bounds();
      final low = bounds.get_min();
      final high = bounds.get_max();
      if (Math.abs(high.get_x() - low.get_x() - dimensions[0]) > 0.02 || Math.abs(high.get_y()
        - low.get_y() - dimensions[1]) > 0.02) {
        throw "Drawing section native bounds differ from supplier dimensions";
      }
      final volume = shape.volume();
      shape.close();
      final longer = profile.geometry(250);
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
    final savedProfiles = profileAssembly.encode();
    final reloadedProfiles = MachineAssembly.decode(savedProfiles);
    if (CanonicalJson.write(profileAssembly.billOfMaterials().lines())
      != CanonicalJson.write(reloadedProfiles.billOfMaterials().lines())) {
      throw "Measured profile BOM changed on reload";
    }
    final originalProfiles = profileAssembly.components();
    final restoredProfiles = reloadedProfiles.components();
    for (i in 0...originalProfiles.length) {
      final original = originalProfiles[i].component;
      final restored = restoredProfiles[i].component;
      if (original.geometryKey()
        != restored.geometryKey()) {
        throw "Measured section geometry identity changed on reload";
      }
      final a = original.geometry();
      final b = restored.geometry();
      if (!b.valid() || Math.abs(a.volume() - b.volume()) > 0.001) throw "Measured section geometry changed on reload";
      a.close();
      b.close();
    }
    std.fs.Files.writeText(output + "/profiles.assembly.json", savedProfiles).unwrap();
    final profileLines = profilePlan.lines(SourcingDocuments.procurement(profileAssembly));
    for (line in profileLines) {
      if (line.selected != null || line.offers.length != 1 || line.estimatedLinePriceMinor
        != null) {
        throw "Profile sourcing must remain optional and require a cut-length quote";
      }
    }
    save(output + "/profile-sourcing-bom.json", profileLines);
    final assets = SupplierJson.rows(SupplierJson.read(output + "/cad/library.json"), "assets");
    for (asset in assets) {
      if (asset.bool("usable_geometry") == true
        && asset.string("identity_status") == "table_linked") {
        final file = SupplierJson.text(asset, "file");
        final sha256 = SupplierJson.text(asset, "sha256");
        var wrongHashRejected = false;
        try SupplierCadComponent(output + "/" + file,
          "invalid", "test", "Test") catch (_:Exception) wrongHashRejected = true;
        if (!wrongHashRejected) throw "Supplier CAD hash mismatch accepted";
        var prefixStop = sha256.startIndex();
        final shaEnd = sha256.endIndex();
        var prefixCount = 0;
        while (prefixCount < 16 && prefixStop.isBefore(shaEnd)) {
          prefixStop = sha256.indexAfter(prefixStop);
          prefixCount++;
        }
        final reference = SupplierCadComponent(output + "/" + file,
          sha256,
          "CAD-" + sha256.slice(sha256.startIndex(), prefixStop).toUpperCase(),
          "Supplier reference; mounting interfaces unqualified");
        final shape = reference.geometry();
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
    std.json.Json.print(materia.cad.parametric.DocumentCodec.toJsonValue(value), "  ") + "\n").unwrap();
}
