import CadKit;
import MachineKitTestSupport.annulus;
import MachineKitTestSupport.bounds;
import MachineKitTestSupport.check;
import MachineKitTestSupport.checkOverlap;
import MachineKitTestSupport.connectorNames;
import MachineKitTestSupport.near;
import MachineKitTestSupport.placedAt;
import MachineKitTestSupport.solid;
import MachineKitTestSupport.throws;
import materia.cad.modeling.AssemblyModel;
import materia.cad.modeling.Plane;
import materia.cad.modeling.Vector;
import materia.cad.parametric.DefinitionEvaluatorRegistry;
import materia.cad.parametric.DefinitionOutput;
import materia.cad.parametric.Document;
import materia.cad.parametric.DocumentCodec;
import materia.cad.parametric.Placement;
import materia.machine.assembly.AssemblyPreview;
import materia.machine.assembly.InstancePath;
import materia.machine.catalog.Catalog;
import materia.machine.catalog.CatalogMetadata.Conformance;
import materia.machine.catalog.CatalogMetadata.DimensionKind;
import materia.machine.component.Bom;
import materia.machine.component.ComponentParameter;
import materia.machine.component.ComponentParameterType;
import materia.machine.component.ComponentType;
import materia.machine.component.ComponentValue;
import materia.machine.component.ComponentValues;
import materia.machine.component.Dimension;
import materia.machine.component.MachineComponent;
import materia.machine.component.MachineKitComponents;
import materia.machine.document.MachineKitDocumentAssembly;
import materia.machine.document.MachineKitDocuments;
import materia.machine.document.MachineKitRecipes;
import materia.machine.motion.FlangeBearingHousing;
import materia.machine.motion.LinearBearing;
import materia.machine.motion.LinearRail;
import materia.machine.motion.LinearRailBlock;
import materia.machine.motion.LinearRailSystem;
import materia.machine.motion.NemaStepper;
import materia.machine.motion.PillowBlock;
import materia.machine.robotics.RobotFlange;
import materia.machine.standard.BearingFit.BearingHousingFit;
import materia.machine.standard.BearingFit.BearingShaftFit;
import materia.machine.standard.DeepGrooveBearing;
import materia.machine.standard.FlatWasher;
import materia.machine.standard.HexBolt;
import materia.machine.standard.HexNut;
import materia.machine.standard.ParallelKey;
import materia.machine.standard.RetainingRing;
import materia.machine.standard.ShaftCollar;
import materia.machine.standard.SocketHeadCapScrew;
import materia.machine.structural.Angle;
import materia.machine.structural.TSlotExtrusion;
import materia.machine.motion.transmission.Sprocket;
import materia.project.SceneArtifact;
import std.test.Shards;

/** Component recipes, their documents, and the metadata of the catalogues. */
class ComponentCatalogTests {
  public static function componentRecipes():Void {
    materia.machine.control.ControlComponents.registerDefault();
    materia.machine.enclosure.cover.CoverComponents.registerDefault();
    materia.machine.fluid.pneumatic.PneumaticComponents.registerDefault();
    materia.machine.robotics.RoboticsComponents.registerDefault();
    materia.machine.structural.StructuralComponents.registerDefault();
    materia.machine.control.vision.VisionComponents.registerDefault();
    for (recipe in MachineKitComponents.defaultRegistry().all()) {
      // A recipe with a required input and no fixture is only made from given values (its source part's).
      if (!recipe.hasDefaultPart() && !ComponentRecipeFixtures.hasFixture(recipe)) continue;
      final fixture = ComponentRecipeFixtures.hasFixture(recipe) ? ComponentRecipeFixtures.values(recipe) : null;
      final original = try recipe.create(fixture) catch (error:Exception)
        throw '${recipe.id}: creating with its defaults: $error';
      check(original.type == recipe, 'recipe type mismatch ${recipe.id}');
      final values = original.values();
      final restored = try recipe.create(values) catch (error:Exception)
        throw '${recipe.id}: rebuilding from its own values: $error';
      check(recipe.key(values) == recipe.key(restored.values()), 'recipe values mismatch ${recipe.id}');
      check(original.designation == restored.designation, 'recipe designation mismatch ${recipe.id}');
      final a = original.connectors();
      final b = restored.connectors();
      check(a.length == b.length, 'recipe connector count mismatch ${recipe.id}');
      for (i in 0...a.length) {
        check(a[i].name == b[i].name && a[i].role == b[i].role, 'recipe connector mismatch ${recipe.id}');
        check(a[i].frame.x == b[i].frame.x
          && a[i].frame.y == b[i].frame.y && a[i].frame.z == b[i].frame.z && a[i].frame.qx == b[i].frame.qx
          && a[i].frame.qy == b[i].frame.qy && a[i].frame.qz == b[i].frame.qz && a[i].frame.qw == b[i].frame.qw,
          'recipe connector frame mismatch ${recipe.id}');
      }
      final first = original.geometry();
      final second = restored.geometry();
      near(first.massProperties().volume, second.massProperties().volume, 'recipe volume mismatch ${recipe.id}');
      check(first.solidCount() == second.solidCount(), 'recipe solids mismatch ${recipe.id}');
      first.close();
      second.close();
    }
    final bearing = MachineKitComponents.defaultRegistry().byId("machinekit.standard.deep-groove-bearing");
    throws(() -> bearing.create(ComponentValues().setToken("designation", "NO-BEARING")),
      "Unknown catalog designation");
    final pulley = MachineKitComponents.defaultRegistry().byId("machinekit.transmission.timing-pulley");
    throws(() -> pulley.create(ComponentValues().setToken("profile", "UNKNOWN")), "Invalid choice");
    final angleType = ComponentType("test.angle",
      [ComponentParameter("angle", ComponentParameterType.Angle, ComponentValue.Number(3))],
      (_:ComponentValues) -> DeepGrooveBearing.metric("608"));
    // Numbers are keyed by their exact 64-bit pattern, so an angle never overflows or rounds into another one.
    final angleKey = materia.machine.component.ComponentNumberKey.encode(3);
    check(angleType.key(ComponentValues()).contains('angle:${angleKey.byteLength()}:$angleKey'),
      "angle keys are exact 64-bit values: " + angleType.key(ComponentValues()));
    final scalarType = ComponentType("test.scalar",
      [ComponentParameter("scalar", ComponentParameterType.Scalar, ComponentValue.Number(3))],
      (_:ComponentValues) -> DeepGrooveBearing.metric("608"));
    check(scalarType.key(ComponentValues()).contains('scalar:${angleKey.byteLength()}:$angleKey'),
      "scalar keys are exact 64-bit values: " + scalarType.key(ComponentValues()));
    final screwRecipe = MachineKitComponents.defaultRegistry().byId("machinekit.standard.socket-head-cap-screw");
    final steelScrew = screwRecipe.create(ComponentValues().setToken("propertyClass", "8.8"));
    check(steelScrew.bom.material == "steel 8.8", "non-default screw class supplies the BOM material");
    check(steelScrew.designation == "ISO4762-M5x20-8.8"
      && steelScrew.bom.partNumber != screwRecipe.create().bom.partNumber,
      "non-default screw class has its own designation and BOM identity");
    final customBearing = DeepGrooveBearing.custom({designation: "608", bore: 8, outside: 22, width: 7, chamfer: 0.3},
      false);
    check(customBearing.componentType() == null && customBearing.designation.startsWith("CUSTOM-BEARING-608-")
      && customBearing.bom.partNumber == customBearing.designation
      && customBearing.bom.typeId == null,
      "custom catalog dimensions produce a code-only, prefixed component");
    final customBearingVariant = DeepGrooveBearing.custom({
      designation: "608",
      bore: 8.2,
      outside: 22,
      width: 7,
      chamfer: 0.3
    },
      false);
    check(customBearingVariant.bom.partNumber != customBearing.bom.partNumber,
      "custom bearing dimensions retain distinct BOM identities");
    final customMotor = NemaStepper.custom(NemaStepper.catalog().get("17"),
      {
        designation: "17HS19-custom",
        frame: 17,
        bodyFace: 42,
        bodyLength: 52,
        shaftDiameter: 5,
        shaftLength: 25,
        pilotHeight: 2,
        mountScrew: "M3",
        tappedMount: true,
        mountHoleDepth: 4.5
      });
    check(customMotor.componentType() == null && customMotor.designation.startsWith("CUSTOM-STEPPER-"),
      "custom NEMA variants are code-only and prefixed");
    customCodeOnly(HexBolt.custom(HexBolt.catalog().get("M5"), 20), "hex bolt");
    customCodeOnly(HexNut.custom(HexNut.catalog().get("M5"),
      materia.machine.standard.FastenerThreads.coarse(5).mating()),
      "hex nut");
    customCodeOnly(FlatWasher.custom(FlatWasher.catalog().get("M5")), "flat washer");
    customCodeOnly(ParallelKey.custom(ParallelKey.catalog().get("2x2"), 10), "parallel key");
    customCodeOnly(RetainingRing.custom(RetainingRing.catalog().get("8")), "retaining ring");
    customCodeOnly(ShaftCollar.custom(ShaftCollar.catalog().get("8")), "shaft collar");
    customCodeOnly(SocketHeadCapScrew.custom(SocketHeadCapScrew.catalog().get("M5"), 20), "cap screw");
    customCodeOnly(LinearBearing.custom(LinearBearing.catalog().get("LM8UU")), "linear bearing");
    customCodeOnly(PillowBlock.custom(PillowBlock.catalog().get("UCP204")), "pillow block");
    customCodeOnly(LinearRail.custom(LinearRailSystem.catalog().get("MGN12C"), 100), "profile rail");
    customCodeOnly(LinearRailBlock.custom(LinearRailSystem.catalog().get("MGN12C")), "rail block");
    final firstLength = screwRecipe.defaults().setNumber("length", 20.0001);
    final secondLength = screwRecipe.defaults().setNumber("length", 20.0002);
    // Keys are exact: two different lengths, however close, are two different parts.
    check(screwRecipe.key(firstLength) != screwRecipe.key(secondLength), "length keys are exact");
    final conflicted = Bom();
    conflicted.add({
      partNumber: "X",
      description: "same",
      quantity: 1,
      material: "steel",
      typeId: "test",
      valuesKey: "a"
    });
    throws(() -> conflicted.add({
      partNumber: "X",
      description: "same",
      quantity: 1,
      material: "steel",
      typeId: "test",
      valuesKey: "b"
    }),
      "conflicting");
  }

  static function customCodeOnly(component:MachineComponent, label:String):Void {
    check(component.componentType() == null && component.designation.startsWith("CUSTOM-"),
      '$label custom spec is code-only and prefixed');
    check(component.bom.partNumber == component.designation && component.bom.typeId == null,
      '$label custom spec has a code-only BOM line');
  }

  public static function documentRecipes():Void {
    materia.machine.control.ControlComponents.registerDefault();
    materia.machine.enclosure.cover.CoverComponents.registerDefault();
    materia.machine.fluid.pneumatic.PneumaticComponents.registerDefault();
    materia.machine.robotics.RoboticsComponents.registerDefault();
    materia.machine.structural.StructuralComponents.registerDefault();
    materia.machine.control.vision.VisionComponents.registerDefault();
    MachineKitRecipes.register();
    MachineKitRecipes.register();
    final registryDocument = Document();
    for (registered in MachineKitComponents.defaultRegistry().all()) {
      check(DefinitionEvaluatorRegistry.isRegistered(registered.id), "MachineKit evaluator registration");
      // A recipe with a required input and no fixture has no default part to define a document from.
      if (!registered.hasDefaultPart() && !ComponentRecipeFixtures.hasFixture(registered)) continue;
      final fixture = ComponentRecipeFixtures.hasFixture(registered)
        ? ComponentRecipeFixtures.values(registered) : null;
      final recipeDefinition = MachineKitDocuments.define(registryDocument, registered, fixture);
      final defaultComponent = registered.create(fixture);
      var toolInputCount = 0;
      for (tool in defaultComponent.toolSpecs()) toolInputCount += tool.parameters().length;
      check(recipeDefinition.output("body").purpose == DefinitionOutput.Geometry, "MachineKit recipe geometry output");
      check(recipeDefinition.outputs().length == defaultComponent.toolSpecs().length + 1,
        "MachineKit stores geometry and type-level tool outputs");
      check(recipeDefinition.inputs().length == registered.parameters().length + toolInputCount + 1,
        "MachineKit defines typed tool inputs with defaults");
    }
    registryDocument.close();
    final routeDocument = Document();
    final routeType = MachineKitComponents.defaultRegistry().byId("machinekit.pneumatic.routed-hose");
    final routeDefinition = MachineKitDocuments.define(routeDocument,
      routeType,
      routeType.defaults().setToken("route", '[{"x":0,"y":0,"z":0},{"x":0,"y":0,"z":80},{"x":30,"y":0,"z":80}]'));
    final routeInstance = routeDocument.createInstance("Hose", routeDefinition);
    check(MachineKitRecipes.component(routeInstance).connector("end").frame.x == 30,
      "text route input builds the saved connector frame");
    final reloadedRoute = DocumentCodec.decode(DocumentCodec.encode(routeDocument));
    final reloadedInstance = cast(reloadedRoute.element(routeInstance.id), materia.cad.parametric.InstanceElement);
    check(MachineKitRecipes.component(reloadedInstance).connector("end").frame.x == 30,
      "text route input survives document save and reload");
    reloadedRoute.close();
    routeDocument.close();
    final document = Document();
    final type = MachineKitComponents.defaultRegistry().byId("machinekit.standard.deep-groove-bearing");
    final definition = MachineKitDocuments.define(document, type);
    check(definition.property("machinekit.type") != null && definition.properties().length == 1,
      "only recipe identity is stored");
    final first = document.createInstance("Bearing A", definition);
    final second = document.createInstance("Bearing B", definition);
    check(MachineKitDocuments.partNumber(first) == "608-2Z" && MachineKitDocuments.catalogSource(first) != null,
      "recipe metadata is computed from the instance");
    final firstVolume = first.shape().volume();
    final secondVolume = second.shape().volume();
    check(firstVolume == secondVolume, "shared bearing geometry");
    first.setTypedOverride("detail", "envelope");
    check(first.shape().volume() != firstVolume && second.shape().volume() == secondVolume,
      "detail input selects geometry fidelity per instance");
    first.removeOverride("detail");
    final bearingSeat = document.definitionOutput(first, "bearingSeat").volume();
    check(bearingSeat > 0, "bearing seat tool output");
    check(definition.input("tool_bearingSeat_fit").defaultValue == "Slip",
      "bearing seat fit has a typed definition default");
    check(definition.input("tool_bearingSeat_depth").defaultValue == 7,
      "bearing seat depth has a typed definition default");
    first.setTypedOverride("tool_bearingSeat_fit", "Interference");
    check(document.definitionOutput(first, "bearingSeat").volume() != bearingSeat,
      "bearing seat fit override changes tool geometry");
    first.removeOverride("tool_bearingSeat_fit");
    first.setTypedOverride("tool_bearingSeat_depth", 3.0);
    check(document.definitionOutput(first, "bearingSeat").volume() != bearingSeat,
      "bearing seat depth override changes tool geometry");
    first.removeOverride("tool_bearingSeat_depth");
    final firstBack = first.connector("back").location.plane.origin.z;
    document.setElementPlacement(first, Placement(Plane(Vector(10, 20, 30), Vector.X(), Vector.Z())));
    final assembly = AssemblyModel();
    MachineKitDocumentAssembly.add(assembly, "bearingA", first);
    MachineKitDocumentAssembly.add(assembly, "bearingB", second);
    assembly.mate("bearing-seat", "fixed", "bearingA", "back", "bearingB", "front");
    near(assembly.worldPoint("bearingB", "front").x, 10, "document assembly placement x");
    near(assembly.worldPoint("bearingB", "front").y, 20, "document assembly placement y");
    near(assembly.worldPoint("bearingB", "front").z, firstBack + 30, "document connectors mate by name");
    second.setTypedOverride("designation", "6000");
    check(MachineKitDocuments.partNumber(second) == "6000-2Z", "part number follows the instance override");
    check(second.shape().volume() != firstVolume, "bearing override updates one instance");
    near(first.shape().volume(), firstVolume, "other bearing retains its volume");
    check(second.connector("back").location.plane.origin.z != firstBack
      && first.connector("back").location.plane.origin.z == firstBack + 30,
      "bearing override updates one connector set");
    final bom = MachineKitDocuments.bom(document);
    check(bom.quantity("608-2Z") == 1 && bom.quantity("6000-2Z") == 1,
      "document BOM groups recipe instances by values");
    final saved = DocumentCodec.encode(document);
    check(DocumentCodec.VERSION == 19, "document version 19");
    final loaded = DocumentCodec.decode(saved);
    check(MachineKitDocuments.bom(loaded).lines().length == 2, "recipe BOM survives save and reload");
    loaded.close();
    check(document.undo() && second.resolvedToken("designation") == "608", "recipe override undo");
    check(MachineKitDocuments.bom(document).quantity("608-2Z") == 2, "BOM follows undo");
    check(document.redo() && second.resolvedToken("designation") == "6000", "recipe override redo");
    final unique = second.makeUnique();
    check(unique.id.value != definition.id.value && first.definitionId.value == definition.id.value,
      "makeUnique isolates one recipe instance");
    final uniqueSaved = DocumentCodec.decode(DocumentCodec.encode(document));
    check(MachineKitDocuments.bom(uniqueSaved).lines().length == 2, "unique recipe survives reload");
    uniqueSaved.close();
    document.close();

    final tools = Document();
    final screwType = MachineKitComponents.defaultRegistry().byId("machinekit.standard.socket-head-cap-screw");
    final screw = tools.createInstance("Screw", MachineKitDocuments.define(tools, screwType));
    for (name in ["clearanceHole", "tapHole", "counterboreHole"]) {
      check(tools.definitionOutput(screw, name).volume()
        > 0,
        "screw tool output " + name);
    }
    final mediumClearance = tools.definitionOutput(screw, "clearanceHole").volume();
    screw.setTypedOverride("tool_clearanceHole_fit", "Coarse");
    check(tools.definitionOutput(screw, "clearanceHole").volume() != mediumClearance,
      "screw clearance fit override changes tool geometry");
    final screwComponent = SocketHeadCapScrew.metric("M5", 2);
    var counterbore:Null<materia.machine.component.ToolSpec> = null;
    for (tool in screwComponent.toolSpecs()) {
      if (tool.name == "counterboreHole") counterbore = tool;
    }
    check(counterbore != null && counterbore.defaults().number("depth") > screwComponent.spec.counterboreDepth,
      "counterbore default depth covers the screw head");
    final nutType = MachineKitComponents.defaultRegistry().byId("machinekit.standard.hex-nut");
    final nut = tools.createInstance("Nut", MachineKitDocuments.define(tools, nutType));
    check(tools.definitionOutput(nut, "pocket").volume() > 0, "HexNut exposes a valid pocket tool output");
    final slipHousing = FlangeBearingHousing(DeepGrooveBearing.metric("608"), BearingHousingFit.Slip);
    final interferenceHousing = FlangeBearingHousing(DeepGrooveBearing.metric("608"), BearingHousingFit.Interference);
    check(slipHousing.tool("bearingSeat", ComponentValues()).volume() != interferenceHousing.tool("bearingSeat",
      ComponentValues()).volume(),
      "flange bearing housing tool uses its selected fit");
    final motorType = MachineKitComponents.defaultRegistry().byId("machinekit.motion.nema-stepper");
    final motor = tools.createInstance("Motor", MachineKitDocuments.define(tools, motorType));
    check(tools.definitionOutput(motor, "mountingCutout").volume() > 0, "motor cutout output");
    final flangeType = MachineKitComponents.defaultRegistry().byId("machinekit.robotics.robot-flange");
    final flange = tools.createInstance("Flange", MachineKitDocuments.define(tools, flangeType));
    check(flange.connectorNames().contains("bolt4") && !flange.connectorNames().contains("bolt5"),
      "flange starts with four bolt connectors");
    flange.setTypedOverride("boltCount", 6);
    check(flange.connectorNames().contains("bolt5") && flange.connectorNames().contains("bolt6"),
      "flange grows its connector set");
    flange.setTypedOverride("boltCount", 3);
    check(flange.connectorNames().contains("bolt3") && !flange.connectorNames().contains("bolt4"),
      "flange shrinks its connector set");
    final railType = MachineKitComponents.defaultRegistry().byId("machinekit.motion.linear-rail");
    final rail = tools.createInstance("Rail", MachineKitDocuments.define(tools, railType));
    final shortMounts = rail.connectorNames().length;
    rail.setOverride("length", 200);
    check(rail.connectorNames().length > shortMounts, "rail length changes mount connectors");
    final firstPartNumber = MachineKitDocuments.partNumber(flange);
    final flangeDefinition = tools.definition(flange.definitionId);
    flangeDefinition.setDefault("pitchCircleDiameter", 50);
    check(MachineKitDocuments.partNumber(flange) != firstPartNumber, "definition default changes computed part number");
    tools.close();
  }

  public static function documentPreview():Void {
    final editable = MotorShaftBearingsPreview.document();
    final saved = DocumentCodec.encode(editable);
    final baseline = SceneArtifact.decode(MotorShaftBearingsPreview.preview(saved));
    check(baseline.parts.length == 8, "document preview retains shared part geometry");
    var changed:Null<materia.cad.parametric.InstanceElement> = null;
    for (element in editable.allElements()) {
      if (element.name == "bearingB") {
        changed = cast(element,
          materia.cad.parametric.InstanceElement);
      }
    }
    if (changed == null) throw "document preview exposes bearing instance";
    changed.setTypedOverride("designation", "6000");
    final edited = SceneArtifact.decode(MotorShaftBearingsPreview.preview(DocumentCodec.encode(editable)));
    check(edited.parts.length == 9, "saved bearing dimensions rebuild one preview definition");
    editable.close();
  }

  public static function dimensions():Void {
    check(Dimension.format(12.7) == "12.7", "12.7 formats without binary noise");
    check(Dimension.format(0.1 + 0.2) == "0.3", "0.1 + 0.2 formats as 0.3");
    check(Dimension.format(20) == "20", "whole numbers format without a decimal point");
    check(Dimension.format(6.35) == "6.35", "6.35 formats exactly");
    check(Dimension.format(3000000.001) == "3000000.001", "large dimensions format beyond the integer range");
    check(Dimension.format(0.0625) == "0.063", "values round to 0.001");
    check(Dimension.format(-2.5) == "-2.5", "negative values keep their sign");
    check(Dimension.format(-0.0001) == "0", "values rounding to zero lose their sign");
  }

  public static function catalogMetadata():Void {
    check(ParallelKey.catalog().metadata("2x2").standard == "DIN 6885-1", "key standard metadata");
    check(RetainingRing.catalog().metadata("8").dimensionKind == Nominal, "ring dimension metadata");
    check(RobotFlange.catalog().metadata("50").conformance == GenericApproximation,
      "raised-pilot ISO-style flange is a generic approximation");
    check(NemaStepper.catalog().metadata("17").dimensionKind == Mixed,
      "NEMA frame dimensions carry manufacturer drawing provenance");
    metadataComplete(DeepGrooveBearing.catalog());
    metadataComplete(FlatWasher.catalog());
    metadataComplete(HexBolt.catalog());
    metadataComplete(HexNut.catalog());
    metadataComplete(ParallelKey.catalog());
    metadataComplete(RetainingRing.catalog());
    metadataComplete(ShaftCollar.catalog());
    metadataComplete(SocketHeadCapScrew.catalog());
    metadataComplete(LinearBearing.catalog());
    metadataComplete(NemaStepper.catalog());
    metadataComplete(NemaStepper.variantCatalog());
    metadataComplete(RobotFlange.catalog());
    metadataComplete(Sprocket.chainCatalog());
    check(TSlotExtrusion.catalog().metadata("HFS5-2020").conformance == NominalEnvelope,
      "HFS5 profile carries nominal-envelope metadata");
    metadataComplete(TSlotExtrusion.catalog());
    metadataComplete(LinearRailSystem.catalog());
    metadataComplete(PillowBlock.catalog());
  }

  static function metadataComplete<T>(catalog:Catalog<T>):Void {
    for (designation in catalog.designations()) {
      final metadata = catalog.metadata(designation);
      check(metadata.source != null && !metadata.source.isEmpty(), 'catalog metadata source missing for $designation');
      if (metadata.sources != null) {
        for (source in metadata.sources) {
          check(source != null && !source.isEmpty(),
            'catalog metadata supplementary source missing for $designation');
        }
      }
    }
  }

  /** A recorded part names its faces by the steps that made them: a face picked on it follows edits. */
  public static function namedStepperFaces():Void {
    final motor = NemaStepper.frame(17);
    final short = motor.geometry();
    final faces = short.shape.elementNames(CadKit.ShapeKind.Face);
    // The shaft's side is named by the recording's "Shaft" step.
    final document = motor.recording();
    var shaftTag:Null<String> = null;
    if (document == null) throw "stepper has no recording";
    for (id in 0...document.featureCount() + 64) {
      final feature = document.featureById(id);
      if (feature != null && feature.label == "Shaft") shaftTag = Document.tagOf(feature);
    }
    document.close();
    check(shaftTag != null, "the stepper records a Shaft step");
    final shaftFace = '$shaftTag:cyl.side';
    check(faces.contains(shaftFace) && faces.count(name -> name == shaftFace) == 1,
      "stepper faces are named by the steps that made them: " + faces.join(", "));
    final shaft = faces.indexOf(shaftFace);
    final connector = materia.cad.parametric.GeometricConnectors.capture("shaft", short.shape, CadKit.ShapeKind.Face,
      shaft);
    // A thicker shaft: only its name finds it. The NEMA 23 variants are drawn from supplier models whose faces are not
    // named by body, so the larger frame is the NEMA 34, which uses the generic geometry.
    final long = NemaStepper.frame(34).geometry();
    final frame = materia.cad.parametric.GeometricConnectors.frame(long.shape, connector);
    near(frame.x, 0, "a connector on the shaft is found on a NEMA 34");
    near(frame.y, 0, "a connector on the shaft is found on a NEMA 34");
    short.close();
    long.close();
  }
}
