import machinekit.assembly.MachineAssembly;
import machinekit.component.IncludedInPurchase;
import machinekit.component.MachineComponent;

private class BomTestPart extends MachineComponent {
  public function new() {
    super("TEST-PART", "Test part", "steel");
    declareDrawingNumber("TEST-PART");
    addFacet(new machinekit.component.ProcurementIntent(Make("machining")));
    addFacet(new machinekit.component.EngineeringMetadata(new machinekit.component.ComponentValues()
      .setToken("ratingsBasis", "Stated").setToken("errorsBasis", "Assumed").setToken("source", "")));
  }
}

private class BomUndrawnPart extends MachineComponent {
  public function new() {
    super("UNDRAWN", "Undrawn part", "steel", true);
    addFacet(new machinekit.component.ProcurementIntent(Make("machining")));
    addFacet(new machinekit.component.EngineeringMetadata(new machinekit.component.ComponentValues()
      .setToken("ratingsBasis", "Stated").setToken("errorsBasis", "Assumed").setToken("source", "")));
  }
}

private class BomIncludedPart extends MachineComponent {
  public function new(owner:String) {
    super("INCLUDED-PIECE", "Included piece", "steel");
    addFacet(new IncludedInPurchase(owner));
    addFacet(new machinekit.component.ProcurementIntent(Buy(null, null, null)));
    addFacet(new machinekit.component.EngineeringMetadata(new machinekit.component.ComponentValues()
      .setToken("ratingsBasis", "Stated").setToken("errorsBasis", "Assumed").setToken("source", "")));
  }
}

class BomDocumentTests {
  static function expectFields(value:Null<std.json.JsonValue>, expected:Array<String>, label:String):Void {
    var obj = value?.asObject();
    var actual = obj == null ? [] : [for (entry in obj) entry.name];
    std.Comparison.sort(actual);
    std.Comparison.sort(expected);
    if (actual.join(",") != expected.join(",")) throw 'BOM v1 $label fields changed';
  }
  public static function main():Void run();
  public static function run():Void {
    var undrawn = new MachineAssembly(), nestedUndrawn = new MachineAssembly();
    nestedUndrawn.addComponent("bracket", new BomUndrawnPart());
    undrawn.include("axis", nestedUndrawn);
    var drawingError = "";
    try undrawn.bomDocument("test", "abc",
      "2026-01-01T00:00:00Z") catch (error:Exception) drawingError = '$error';
    if (!drawingError.contains("axis/bracket")) throw "Missing drawing must identify its assembly path";
    var child = new MachineAssembly();
    var source = new machinekit.standard.Bushing(8, 12, 10);
    var fingerprint = source.bom.fingerprint;
    if (fingerprint == null) throw "Recipe fingerprint is missing";
    var releases = machinekit.component.BomReleases.parse(materia.project.CanonicalJson.write({
      version: 1,
      releases: [
        {partNumber: source.bom.partNumber, revision: "A", fingerprint: fingerprint, date: "2026-01-02"}
      ]
    }));
    var releasedAssembly = new MachineAssembly();
    releasedAssembly.addComponent("bushing", source);
    var nested = new MachineAssembly();
    nested.addBomItem(source.bom, 2);
    releasedAssembly.include("nested", nested);
    var released = releasedAssembly.bomDocument("released", "abc", "2026-01-03T00:00:00Z", releases);
    if (released.procurement[0].item.fingerprint != fingerprint || released.procurement[0].item.releasedRevision != "A"
      || released.procurement[0].item.releaseCurrent != true || released.assembly.lines[0].item.releaseCurrent != true
      || released.procurement[0].item.quantity.value != 3
      || released.assembly.children[0].lines[0].item.fingerprint != fingerprint) {
      throw "Current release must be visible in engineering and procurement";
    }
    var stale = machinekit.component.BomReleases.parse(materia.project.CanonicalJson.write({
      version: 1,
      releases: [
        {
          partNumber: source.bom.partNumber,
          revision: "A",
          fingerprint: "".padStart(64, "0"),
          date: "2026-01-02"
        }
      ]
    }));
    if (releasedAssembly.bomDocument("released", "abc", "2026-01-03T00:00:00Z",
      stale).procurement[0].item.releaseCurrent != false) {
      throw "A release pinned to another fingerprint must be stale";
    }
    var history = machinekit.component.BomReleases.parse(materia.project.CanonicalJson.write({
      version: 1,
      releases: [
        {
          partNumber: source.bom.partNumber,
          revision: "A",
          fingerprint: "".padStart(64, "0"),
          date: "2026-01-02"
        },
        {partNumber: source.bom.partNumber, revision: "B", fingerprint: fingerprint, date: "2026-01-03"}
      ]
    }));
    var latest = releasedAssembly.bomDocument("released", "abc", "2026-01-03T00:00:00Z", history).procurement[0].item;
    if (latest.releasedRevision != "B" || latest.releaseCurrent != true)
      throw "The latest issued release must determine the exported revision";
    var releaseRejected = false;
    try machinekit.component.BomReleases.parse('{"version":2,"releases":[]}') catch (_:Exception) releaseRejected =
      true;
    if (!releaseRejected) throw "Unknown release schema versions must be rejected";
    child.addComponent("first", new BomTestPart());
    child.addBomItem(new BomTestPart().bom, 2);
    child.addBomItem({
      partNumber: "WIRE",
      description: "Wire",
      quantity: 2,
      material: null,
      procurement: Buy(null, null, null),
      maturity: "Stated"
    }, 3);
    var basePanel = new machinekit.enclosure.EnclosurePanel(100, 200).bom;
    var baseProps = basePanel.properties;
    if (baseProps == null) throw "Panel metadata missing";
    var heat:machinekit.panels.LaminatedPanel.PanelProperty = {value: 80, basis: Assumed, source: "test"};
    var baseC = baseProps.construction;
    var baseQ = baseC.qualifications;
    var sourcePanel:machinekit.component.BomItem.BomProperties = {
      construction: {
        constructionId: baseC.constructionId,
        layers: baseC.layers,
        thicknessMm: baseC.thicknessMm,
        thicknessBasis: baseC.thicknessBasis,
        arealMassKgM2: baseC.arealMassKgM2,
        massBasis: baseC.massBasis,
        fabrication: baseC.fabrication,
        jointMethod: baseC.jointMethod,
        coating: baseC.coating,
        qualifications: {
          coolantRecord: baseQ.coolantRecord,
          heatLimitC: heat,
          fireClass: baseQ.fireClass,
          fireRecord: baseQ.fireRecord,
          impactRecord: baseQ.impactRecord
        },
        stiffnessPa: baseC.stiffnessPa,
        costPerM2: baseC.costPerM2
      },
      widthMm: baseProps.widthMm,
      heightMm: baseProps.heightMm,
      areaM2: baseProps.areaM2,
      massKg: baseProps.massKg
    };
    var originalPanel:machinekit.component.BomItem = {
      partNumber: basePanel.partNumber,
      description: basePanel.description,
      quantity: basePanel.quantity,
      material: basePanel.material,
      familyId: basePanel.familyId,
      manufacturingVariant: basePanel.manufacturingVariant,
      manufacturingProcess: basePanel.manufacturingProcess,
      typeId: basePanel.typeId,
      valuesKey: basePanel.valuesKey,
      fingerprint: basePanel.fingerprint,
      procurement: Buy(null, null, null),
      maturity: "Stated",
      requirements: basePanel.requirements,
      properties: sourcePanel,
      measure: basePanel.measure,
      cuts: basePanel.cuts
    };
    child.addBomItem(originalPanel);
    var root = new MachineAssembly();
    root.addComponent("second", new BomTestPart());
    root.include("child", child);
    var originalThickness = sourcePanel.construction.layers[0].thicknessMm;
    var firstLayer = sourcePanel.construction.layers[0];
    sourcePanel.construction.layers[0] = {materialId: firstLayer.materialId, thicknessMm: 999};
    heat = {value: 200, basis: heat.basis, source: heat.source};
    var doc = root.bomDocument("example", "abc", "2026-01-01T00:00:00Z");
    if (doc.version != 1 || doc.machineId != "example" || doc.assembly.children.length != 1
      || doc.assembly.children[0].path != "child" || doc.procurement.length != 3) {
      throw "BOM document structure";
    }
    var part = doc.procurement[0], wire = doc.procurement[1];
    if (part.item.partNumber != "TEST-PART" || part.item.quantity.value != 4 || part.item.quantity.unit != "piece"
      || part.uses.length != 3
      || part.uses[0].path != "second" || part.uses[1].path != "child/first"
      || part.uses[0].kind != "member" || part.uses[2].kind != "inventory"
      || part.uses[2].path != "child/@inventory/0" || part.uses[2].quantity.value != 2) {
      throw "BOM member uses";
    }
    if (wire.item.partNumber != "WIRE" || wire.item.quantity.value != 6 || wire.uses.length != 1
      || wire.uses[0].path != "child/@inventory/1" || wire.uses[0].quantity.value != 6) {
      throw "BOM inventory uses";
    }
    var firstUse = part.uses[0];
    part.uses[0] = {kind: firstUse.kind, path: firstUse.path, quantity: {value: 99, unit: firstUse.quantity.unit}};
    if (part.uses[0].quantity.value != 99 || doc.assembly.lines[0].uses[0].quantity.value != 1)
      throw "Procurement uses must not alias the engineering tree";
    var panel = doc.procurement[2].item.properties;
    if (doc.procurement[2].item.quantity.value != 0.02
      || doc.procurement[2].item.quantity.unit != "m2") {
      throw "Panel area quantity";
    }
    if (panel == null || panel.widthMm != 100 || panel.heightMm != 200
      || panel.construction.constructionId != "fr-acm-4") {
      throw "Nested inventory must retain panel metadata";
    }
    if (panel.construction.layers[0].thicknessMm != originalThickness) throw "Included panel must be a snapshot";
    var exportedHeat = panel.construction.qualifications.heatLimitC;
    if (exportedHeat == null || exportedHeat.value != 80) throw "Panel qualification must be a snapshot";
    exportedHeat = {value: 300, basis: exportedHeat.basis, source: exportedHeat.source};
    var panelLayer = panel.construction.layers[0];
    panel.construction.layers[0] = {materialId: panelLayer.materialId, thicknessMm: 888};
    if (exportedHeat.value != 300 || panel.construction.layers[0].thicknessMm != 888)
      throw "Local panel test mutation failed";
    var newPanel = root.bomDocument("example", "abc", "2026-01-01T00:00:00Z").procurement[2].item.properties;
    if (newPanel == null || newPanel.construction.layers[0].thicknessMm != originalThickness)
      throw "Exported panel metadata must not mutate the assembly";
    var newHeat = newPanel.construction.qualifications.heatLimitC;
    if (newHeat == null || newHeat.value != 80) throw "Exported qualification must not mutate the assembly";
    var json = materia.project.CanonicalJson.write(doc);
    var parsed = machinekit.component.BomJson.parse(json);
    if (parsed.schema != "machinekit.bom" || parsed.version != 1
      || parsed.procurement[0].item.partNumber != doc.procurement[0].item.partNumber) {
      throw "BOM JSON reader";
    }
    // Inspect the raw export: the typed reader deliberately copies known fields.
    var raw = cadkit.parametric.DocumentCodec.parseJsonValue(json);
    expectFields(raw, ["schema", "version", "machineId", "sourceCommit", "generatedAt", "assembly", "procurement"],
      "document");
    expectFields(raw.field("assembly"), ["path", "lines", "children"], "assembly");
    var parsedLines = raw.field("procurement")?.asList();
    if (parsedLines == null) throw "BOM export missing procurement array";
    var parsedLine = parsedLines[0], parsedItem = parsedLine.field("item");
    expectFields(parsedLine, ["item", "uses"], "line");
    expectFields(parsedItem, [
      "partNumber",
      "description",
      "quantity",
      "material",
      "typeId",
      "valuesKey",
      "familyId",
      "manufacturingVariant",
      "manufacturingProcess",
      "properties",
      "cuts",
      "includedIn",
      "procurement",
      "maturity",
      "requirements",
      "fingerprint",
      "releasedRevision",
      "releaseCurrent"
    ], "item");
    expectFields(parsedItem?.field("quantity"), ["value", "unit"], "quantity");
    expectFields(parsedItem?.field("procurement"), ["kind", "process", "manufacturer", "mpn", "standard"],
      "procurement");
    var parsedUses = parsedLine.field("uses")?.asList();
    if (parsedUses == null) throw "BOM export line missing uses array";
    expectFields(parsedUses[0], ["kind", "path", "quantity"], "use");
    var requirementJson = cadkit.parametric.DocumentCodec.parseJsonValue(materia.project.CanonicalJson
      .write(machinekit.component.Procurement.ProcurementCodec.requirement("length", "mm", null, null, 1)));
    expectFields(requirementJson, ["name", "min", "max", "nominal", "unit"], "requirement");
    for (invalid in [
      '{"schema":"machinekit.bom","version":0,"assembly":{},"procurement":[]}',
      '{"schema":"machinekit.bom","assembly":{},"procurement":[]}',
      '{"schema":"machinekit.bom","version":"1","assembly":{},"procurement":[]}',
      '{"schema":"machinekit.bom","version":2,"assembly":{},"procurement":[]}',
      '{"schema":"other","version":1,"assembly":{},"procurement":[]}',
      '{"schema":"machinekit.bom","version":1,"assembly":{}}'
    ]) {
      var rejectedSchema = false;
      try machinekit.component.BomJson.parse(invalid) catch (_:Exception) rejectedSchema = true;
      if (!rejectedSchema) throw "BOM reader must reject unsupported or incomplete envelopes";
    }
    var line2 = doc.assembly.children[0].lines[2], li = line2.item;
    doc.assembly.children[0].lines[2] = {
      item: {
        partNumber: li.partNumber,
        description: li.description,
        quantity: li.quantity,
        material: li.material,
        typeId: li.typeId,
        valuesKey: li.valuesKey,
        familyId: li.familyId,
        manufacturingVariant: li.manufacturingVariant,
        manufacturingProcess: li.manufacturingProcess,
        properties: li.properties,
        cuts: li.cuts,
        includedIn: li.includedIn,
        procurement: {kind: "NotSupplied", process: null, manufacturer: null, mpn: null, standard: null},
        maturity: li.maturity,
        requirements: li.requirements,
        fingerprint: li.fingerprint,
        releasedRevision: li.releasedRevision,
        releaseCurrent: li.releaseCurrent
      },
      uses: line2.uses
    };
    var procurement = machinekit.assembly.BomDocument.procurementView(doc.assembly);
    if (doc.assembly.children[0].lines.length != 4 || procurement.length != 2)
      throw "Not-supplied occurrences remain in engineering and are excluded from procurement";

    var stock = new MachineAssembly();
    var cable:machinekit.component.BomItem = {
      partNumber: "CABLE",
      description: "Cable",
      quantity: 1,
      material: null,
      procurement: Buy(null, null, null),
      maturity: "Stated",
      measure: {value: 2.5, unit: "m"},
      cuts: [{length: 1.2, count: 2}]
    };
    stock.addBomItem(cable, 2);
    var stockDoc = stock.bomDocument("stock", "abc", "2026-01-01T00:00:00Z");
    var stockLine = stockDoc.procurement[0].item;
    if (stockLine.quantity.unit != "m" || stockLine.quantity.value != 5 || stockLine.cuts.length != 1
      || stockLine.cuts[0].length != 1.2 || stockLine.cuts[0].count != 4) {
      throw "Stock quantities and cuts must retain their units and multiplicity";
    }
    var measure = cable.measure;
    if (measure == null) throw "The cable line lost its measure";
    measure = {value: 9, unit: measure.unit};
    var cuts = cable.cuts;
    if (cuts == null) throw "The cable line lost its cuts";
    cuts[0] = {length: cuts[0].length, count: 9};
    if (measure.value != 9 || stockLine.quantity.value != 5 || stockLine.cuts[0].count != 4)
      throw "Exported stock quantities must be snapshots";
    var invalid = new MachineAssembly();
    invalid.addBomItem({
      partNumber: "BAD",
      description: "Bad cut",
      quantity: 1,
      material: null,
      procurement: Buy(null, null, null),
      maturity: "Stated",
      measure: {value: 1, unit: "m"},
      cuts: [{length: 2, count: 1}]
    });
    var invalidRejected = false;
    try invalid.bomDocument("bad", "abc", "2026-01-01T00:00:00Z") catch (_:Exception) invalidRejected = true;
    if (!invalidRejected) throw "Cuts cannot exceed the ordered stock length";

    var ambiguous = new MachineAssembly();
    ambiguous.addComponentAt(machinekit.assembly.InstancePath.of("@inventory/0"), new BomTestPart());
    ambiguous.addBomItem(new BomTestPart().bom);
    var distinct = ambiguous.bomDocument("ambiguous", "abc", "2026-01-01T00:00:00Z").procurement[0].uses;
    if (distinct.length != 2 || distinct[0].path != distinct[1].path || distinct[0].kind != "member"
      || distinct[1].kind != "inventory") {
      throw "Member and inventory uses must be distinguishable";
    }

    var purchase = new MachineAssembly();
    purchase.addComponent("owner", new BomTestPart());
    purchase.addComponent("piece", new BomIncludedPart("TEST-PART"));
    var purchaseDoc = purchase.bomDocument("purchase", "abc", "2026-01-01T00:00:00Z");
    if (purchaseDoc.assembly.lines.length != 2 || purchaseDoc.assembly.lines[1].item.includedIn != "TEST-PART")
      throw "Engineering tree must retain included purchase pieces";
    if (purchaseDoc.procurement.length != 1 || purchaseDoc.procurement[0].uses.length != 1
      || purchaseDoc.procurement[0].uses[0].path != "owner") {
      throw "Included piece is not a purchase line";
    }
    var orphan = new MachineAssembly();
    orphan.addComponent("piece", new BomIncludedPart("MISSING"));
    var rejected = false;
    try orphan.bomDocument("orphan", "abc", "2026-01-01T00:00:00Z") catch (_:Exception) rejected = true;
    if (!rejected) throw "Missing purchase owner must fail BOM export";
    var split = new MachineAssembly(), withOwner = new MachineAssembly(), withoutOwner = new MachineAssembly();
    withOwner.addComponent("owner", new BomTestPart());
    withoutOwner.addComponent("piece", new BomIncludedPart("TEST-PART"));
    split.include("ownerAssembly", withOwner);
    split.include("orphanAssembly", withoutOwner);
    var crossAssemblyRejected = false;
    try split.bomDocument("split", "abc", "2026-01-01T00:00:00Z") catch (_:Exception) crossAssemblyRejected = true;
    if (!crossAssemblyRejected) throw "A purchase in another assembly cannot satisfy an orphan";
    var cylinder = new machinekit.pneumatic.PneumaticCylinder("ISO6432", 16, 20, 100);
    var cylinderAssembly = new MachineAssembly();
    cylinderAssembly.addComponent("cylinder", cylinder);
    cylinderAssembly.addComponent("rod", cylinder.movingRod());
    var copiedCylinder = new MachineAssembly();
    copiedCylinder.include("cylinderAssembly", cylinderAssembly);
    var cylinderDoc = copiedCylinder.bomDocument("cylinder", "abc", "2026-01-01T00:00:00Z");
    if (cylinderDoc.procurement.length != 1 || cylinderDoc.assembly.children[0].lines.length != 2
      || cylinderDoc.assembly.children[0].lines[1].item.includedIn != cylinder.bom.partNumber) {
      throw "A cylinder rod must remain included after an assembly snapshot";
    }

    var blueprintDoc = machinekit.assembly.BlueprintBom.fromAssemblyFile("xyz-stage",
      "machines/xyz-stage/xyz-stage.assembly.hxon", "abc", "2026-01-01T00:00:00Z");
    var blueprintJson = materia.project.CanonicalJson.write(blueprintDoc);
    var blueprintParsed = machinekit.component.BomJson.parse(blueprintJson);
    if (blueprintParsed.schema != "machinekit.bom" || blueprintParsed.version != 1
      || blueprintDoc.machineId != "xyz-stage" || blueprintDoc.procurement.length != 7) {
      throw "Blueprint XYZ stage BOM must export all 7 schema-v1 procurement lines";
    }
    var blueprintParts = [for (line in blueprintDoc.procurement) line.item.partNumber => line.item];
    var frameItem = blueprintParts.get("MK-FRM-4040-600X500X400-FT-CB");
    var chainItem = blueprintParts.get("MK-CC-10X20");
    if (frameItem == null || frameItem.quantity.unit != Piece || frameItem.quantity.value != 1
      || frameItem.fingerprint == null || frameItem.fingerprint.codePointCount() != 64) {
      throw "Blueprint XYZ stage frame line must carry piece quantity and 64-char blueprint hash";
    }
    if (chainItem == null || chainItem.quantity.unit != Metre || Math.abs(chainItem.quantity.value - 1.2) > 1e-9)
      throw "Blueprint XYZ stage cable chain must preserve metre quantity";

    // Byte-for-byte parity between L6 `BlueprintBom.fromEvaluated` and L1 `BlueprintBomDocument.toJsonDocument`.
    var xyzPath = machinekit.catalog.RepositoryRoot.path("machines/xyz-stage/xyz-stage.assembly.hxon");
    var xyzSource = std.fs.Files.readText(xyzPath).unwrap();
    var xyzReg = new componentkit.ComponentRegistry();
    machinekit.blueprints.MachineKitBlueprints.registerAll(xyzReg).unwrap();
    projectkit.authoring.ComponentProjectDiscovery.registerProjectContext(xyzReg,
      std.fs.Path.of(xyzPath).parent()?.toString() ?? ".", xyzSource, xyzPath).unwrap();
    var xyzEval = projectkit.authoring.ComponentAssembly.open(xyzSource, xyzReg).unwrap();
    var directBuilt = projectkit.authoring.BlueprintBomDocument.toJsonDocument("xyz-stage", xyzEval, "abc",
      "2026-01-01T00:00:00Z").unwrap();
    var directJson = materia.project.CanonicalJson.writeJson(directBuilt.doc);
    if (directJson != blueprintJson) {
      throw 'BlueprintBomDocument JSON drifted from BlueprintBom.fromEvaluated:\n$directJson\n!=\n$blueprintJson';
    }
  }
}
