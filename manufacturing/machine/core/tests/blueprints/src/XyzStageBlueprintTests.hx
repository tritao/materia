import materia.cad.authoring.CadPartFormatProvider;
import materia.component.Blueprint;
import materia.component.ComponentContract.ParameterHints;
import materia.component.ComponentDescriptor;
import materia.component.ComponentDiagnostic;
import materia.component.ComponentRegistry;
import materia.machine.blueprints.ServoBlueprint;
import materia.machine.blueprints.XyzStageBlueprint;
import materia.machine.facets.BoltedFaceFacet;
import materia.machine.facets.PinnedFaceFacet;
import materia.project.authoring.ComponentAssembly;
import std.expression.Value;
import std.test.Expect;
import std.test.TestCase;
import std.test.TestRun;
import std.units.Current;
import std.units.Length;
import std.units.Power;
import std.units.Volume;

function fixturePartDescriptor():ComponentDescriptor {
  return ComponentDescriptor({
    id: "user.work-fixture",
    label: "Workpiece Fixture",
    version: "1.0.0",
    sourceKind: HxonPart
  }, [
    InputSpec("plateWidth", "quantity:length", Number(80.0, "length"), "mm",
      ParameterHints([], 20.0, 300.0)),
    InputSpec("clampCount", "Int", Number(2.0, ""), null, ParameterHints([], 1.0, 8.0))
  ], [], (inputs, _) -> {
    final width = switch inputs.get("plateWidth") {
      case Number(n, _): n;
      default: 80.0;
    };
    Ok(Blueprint("user.work-fixture", "1.0.0",
      Blueprint.hxonBody("fixture-doc", 'part "Workpiece Fixture" {}', inputs), [
        BlueprintPort.datum("mount", "machinekit.tool-mount", BlueprintPose.identity(), [
          "plateWidth" => Number(width, "length")
        ])
      ], [
        BlueprintFacet("materialkit.material", ["id" => Text("aluminum-6061")])
      ], []));
  });
}

function childById(blueprint:Blueprint, id:String):Null<BlueprintChild> {
  return switch blueprint.body {
    case SubAssembly(children):
      for (c in children) {
        if (c.id == id) return c;
      }
      null;
    default:
      null;
  };
}

function datumPose(port:Null<BlueprintPort>):Null<BlueprintPose> {
  if (port == null) return null;
  return switch port.anchor {
    case DatumFrame(pose): pose;
    default: null;
  };
}

function facetNumber(blueprint:Blueprint, facetKind:String, field:String):Null<Float> {
  final f = blueprint.facet(facetKind);
  if (f == null) return null;
  return switch f.fields.get(field) {
    case Number(n, _): n;
    default: null;
  };
}

function facetText(blueprint:Blueprint, facetKind:String, field:String):Null<String> {
  final f = blueprint.facet(facetKind);
  if (f == null) return null;
  return switch f.fields.get(field) {
    case Text(s): s;
    default: null;
  };
}

@:test function singleSourceStructAndDescribeCatalogRules():Void {
  final desc = XyzStageBlueprint.descriptor();
  Expect.equal(desc.id, XyzStageBlueprint.ID);
  Expect.equal(desc.version, XyzStageBlueprint.DEFAULT_VERSION);
  Expect.that(desc.sourceKind.match(Assembly));
  Expect.equal(desc.inputs.length, 5);
  Expect.equal(desc.hostInputs.length, 0);

  final tx = desc.input("travelX");
  Expect.that(tx != null && tx.type == "quantity:length" && tx.unit == "mm");
  Expect.that(tx != null && tx.hints.minimum == 100.0 && tx.hints.maximum == 1000.0);
  Expect.that(tx != null && tx.defaultValue != null && tx.defaultValue.match(Number(200.0, "length")));

  final series = desc.input("servoSeries");
  Expect.that(series != null && series.hints.catalog && series.hints.choices.length == 3);

  // Compact travel (200x150x100): all three servo series allowed
  final compactState = desc.describe(["travelX" => Number(200.0, "length")]);
  final compactCtrl = compactState.controls.get("servoSeries");
  Expect.that(compactCtrl != null && compactCtrl.hints.catalog && compactCtrl.hints.choices.length == 3);
  Expect.that(compactCtrl != null && compactCtrl.hints.choices.contains("40mm"));

  // Medium travel (450x150x100): 40mm disallowed, only 60mm and 80mm allowed
  final mediumState = desc.describe(["travelX" => Number(450.0, "length")]);
  final mediumCtrl = mediumState.controls.get("servoSeries");
  Expect.that(mediumCtrl != null && mediumCtrl.hints.choices.length == 2);
  Expect.that(mediumCtrl != null && !mediumCtrl.hints.choices.contains("40mm")
    && mediumCtrl.hints.choices.contains("60mm") && mediumCtrl.hints.choices.contains("80mm"));
  Expect.that(desc.build(["travelX" => Number(450.0, "length"), "servoSeries" => Text("40mm")]).isErr());
  Expect.that(desc.build(["travelX" => Number(450.0, "length"), "servoSeries" => Text("60mm")]).isOk());

  // Heavy travel (750x150x100): only 80mm allowed; unpinned servoSeries auto-upgrades to 80mm
  final heavyState = desc.describe(["travelX" => Number(750.0, "length")]);
  final heavyCtrl = heavyState.controls.get("servoSeries");
  Expect.that(heavyCtrl != null && heavyCtrl.hints.choices.length == 1 && heavyCtrl.hints.choices[0] == "80mm");
  Expect.that(desc.build(["travelX" => Number(750.0, "length"), "servoSeries" => Text("60mm")]).isErr());
  final autoHeavy = desc.build(["travelX" => Number(750.0, "length")]).unwrap();
  Expect.equal(facetText(autoHeavy, "machinekit.stage-envelope", "servoSeries") ?? "", "80mm");

  // Tall Z travel without holding brake emits a structured Warning; enabling brake clears it
  final tallUnbraked = desc.build(["travelZ" => Number(250.0, "length"), "brake" => Boolean(false)]).unwrap();
  Expect.that(!tallUnbraked.hasErrors());
  Expect.equal(tallUnbraked.findings.length, 1);
  Expect.equal(tallUnbraked.findings[0].code, "xyz-stage.z-brake.recommended");
  Expect.equal(tallUnbraked.findings[0].severity, Warning);

  final tallBraked = desc.build(["travelZ" => Number(250.0, "length"), "brake" => Boolean(true)]).unwrap();
  Expect.equal(tallBraked.findings.length, 0);

  // Derives a clean ComponentContract directly from the single-source struct
  final contract = desc.contract("stageType", "stage").unwrap();
  Expect.equal(contract.parameters.length, 5);
  Expect.equal(contract.unitSuffix("length") ?? "", "mm");
}

@:test function subAssemblyChildrenPortsFacetsAndHashDeterminism():Void {
  final desc = XyzStageBlueprint.descriptor();
  final servoDesc = ServoBlueprint.descriptor();
  final bp = desc.build(Map()).unwrap();

  Expect.equal(bp.componentId, XyzStageBlueprint.ID);
  Expect.equal(bp.version, XyzStageBlueprint.DEFAULT_VERSION);
  Expect.that(!bp.hasErrors());

  // SubAssembly places X, Y, Z ServoBlueprint children with valid poses & valid child inputs
  switch bp.body {
    case SubAssembly(children):
      Expect.equal(children.length, 3);
      for (child in children) {
        Expect.equal(child.componentId, ServoBlueprint.ID);
        Expect.equal(child.version, ServoBlueprint.DEFAULT_VERSION);
        Expect.that(child.pose.isValid());
        Expect.that(servoDesc.build(child.inputs).isOk());
      }
    default:
      Expect.that(false);
  }

  final xDrive = childById(bp, "x_drive");
  final yDrive = childById(bp, "y_drive");
  final zDrive = childById(bp, "z_drive");
  Expect.that(xDrive != null && yDrive != null && zDrive != null);
  if (xDrive != null && yDrive != null && zDrive != null) {
    // Default: travel 200x150x100, 60mm servo -> carriageAllowance = 80, endMargin = 80, footprint = 360x310
    Expect.equal(xDrive.pose.ox, 360.0);
    Expect.equal(yDrive.pose.oy, 310.0);
    Expect.equal(zDrive.pose.ox, 180.0);
    Expect.equal(zDrive.pose.oy, 155.0);
    Expect.that(zDrive.inputs.get("brake")?.match(Boolean(false)) == true);
  }

  // Promoted named ports: base_mount, tool_head, power_in
  final basePose = datumPose(bp.port("base_mount"));
  final headPose = datumPose(bp.port("tool_head"));
  final powerPose = datumPose(bp.port("power_in"));
  Expect.that(basePose != null && basePose.isValid() && basePose.ox == 0.0 && basePose.oy == 0.0 && basePose.oz == 0.0);
  Expect.that(headPose != null && headPose.isValid());
  if (headPose != null) {
    Expect.equal(headPose.ox, 180.0);
    Expect.equal(headPose.oy, 155.0);
    Expect.equal(headPose.oz, 140.0);
  }
  Expect.that(powerPose != null && powerPose.isValid() && powerPose.oy == 310.0);

  // Facets: stage-envelope, bom-summary, plus typed BoltedFaceFacet & PinnedFaceFacet
  Expect.equal(facetNumber(bp, "machinekit.stage-envelope", "footprintX") ?? 0.0, 360.0);
  Expect.equal(facetNumber(bp, "machinekit.stage-envelope", "footprintY") ?? 0.0, 310.0);
  Expect.equal(facetNumber(bp, "machinekit.stage-envelope", "workVolumeLiters") ?? 0.0, 3.0);
  Expect.equal(facetNumber(bp, "machinekit.bom-summary", "driveCount") ?? 0.0, 3.0);
  Expect.equal(facetText(bp, "machinekit.bom-summary", "xyDriveSku") ?? "", "MK-SRV-60-400W-IP65-NB");
  Expect.equal(facetText(bp, "machinekit.bom-summary", "zDriveSku") ?? "", "MK-SRV-60-400W-IP65-NB");

  final boltedFaces = BoltedFaceFacet.allFrom(bp).unwrap();
  Expect.equal(boltedFaces.length, 2);
  Expect.equal(boltedFaces[0].id, "base_mount");
  Expect.equal(boltedFaces[1].id, "tool_head");
  final pinnedFaces = PinnedFaceFacet.allFrom(bp).unwrap();
  Expect.equal(pinnedFaces.length, 1);
  Expect.equal(pinnedFaces[0].id, "tool_head_pins");
  Expect.equal(pinnedFaces[0].holes.length, 2);

  // Typed std.units sizing helpers
  Expect.that(XyzStageBlueprint.workVolume(Length.mm(200.0), Length.mm(150.0), Length.mm(100.0))
    .approxEqual(Volume.litres(3.0), Volume.litres(1e-6)));
  final row60 = ServoBlueprint.frame("60mm");
  Expect.that(row60 != null);
  if (row60 != null) {
    Expect.that(XyzStageBlueprint.totalRatedPower(row60).approxEqual(Power.watts(1200.0), Power.watts(1e-4)));
    Expect.that(XyzStageBlueprint.totalSupplyCurrent(row60).approxEqual(Current.amps(1200.0 / 230.0),
      Current.amps(1e-3)));
  }

  // Enabling brake updates only z_drive, zDriveSku, and Blueprint.hash()
  final braked = desc.build(["brake" => Boolean(true)]).unwrap();
  final brakedZ = childById(braked, "z_drive");
  final brakedX = childById(braked, "x_drive");
  Expect.that(brakedZ?.inputs?.get("brake") == Value.Boolean(true));
  Expect.that(brakedX?.inputs?.get("brake") == Value.Boolean(false));
  Expect.equal(facetText(braked, "machinekit.bom-summary", "zDriveSku") ?? "", "MK-SRV-60-400W-IP65-BRK");
  Expect.that(braked.hash() != bp.hash());

  // Hash determinism and generator drift detection without version bump
  final repeat = XyzStageBlueprint.descriptor().build(Map()).unwrap();
  Expect.equal(bp.hash().byteLength(), 64);
  Expect.equal(bp.hash(), repeat.hash());
  final drifted = XyzStageBlueprint.descriptor("1.0.0", 5.0).build(Map()).unwrap();
  Expect.equal(drifted.version, bp.version);
  Expect.that(drifted.hash() != bp.hash());
}

@:test function placedInFixedGrammarAssemblyWithFixtureMateAndZeroOverlay():Void {
  final registry = ComponentRegistry(CadPartFormatProvider());
  registry.register(ServoBlueprint.descriptor()).unwrap();
  registry.register(XyzStageBlueprint.descriptor()).unwrap();
  registry.register(fixturePartDescriptor()).unwrap();

  var source = '// Benchtop cell — zero overlay reconciliation\nassembly "Benchtop Cell" {\n  length_unit = "mm"\n}\n';

  // Place coded XYZ stage as ONE occurrence inside the fixed-grammar .assembly.hxon
  final stageInsert = ComponentAssembly.insertComponent(source, registry, XyzStageBlueprint.ID, "Primary XYZ Stage",
    InsertComponentOptions("stage", "xyz_stage")).unwrap();
  source = stageInsert.source;

  // Place a user-added fixture part alongside it
  final fixtureInsert = ComponentAssembly.insertComponent(source, registry, "user.work-fixture", "Vacuum Fixture",
    InsertComponentOptions("fixture", "fixture", null, null, null, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0,
    ["plateWidth" => Number(110.0, "length")])).unwrap();
  source = fixtureInsert.source;

  // Author a port-to-port mate connecting fixture.mount to stage.tool_head
  final closing = source.splitOnceLast("}");
  Expect.that(closing != null && closing.before != "");
  if (closing != null) {
    source = closing.before
      + '  mate "FixtureOnHead" #m1 {\n    from = "stage.tool_head"\n    to = "fixture.mount"\n    kind = "fixed"\n  }\n}\n';
  }

  final before = ComponentAssembly.open(source, registry).unwrap();
  Expect.that(!before.hasErrors());
  Expect.equal(before.resolved.length, 2);
  Expect.equal(before.unresolved.length, 0);
  Expect.equal(before.mates.length, 1);
  Expect.equal(before.mates[0].from, "stage.tool_head");
  Expect.equal(before.mates[0].to, "fixture.mount");

  final stageBefore = before.blueprint("stage") ?? throw Exception("Missing stage blueprint");
  final fixtureBefore = before.blueprint("fixture") ?? throw Exception("Missing fixture blueprint");
  final stageHashBefore = stageBefore.hash();
  final fixtureHashBefore = fixtureBefore.hash();
  final headBefore = datumPose(before.blueprint("stage")?.port("tool_head"))
    ?? throw Exception("Missing tool_head datum pose");
  final xDriveBefore = childById(stageBefore, "x_drive") ?? throw Exception("Missing x_drive");
  final zDriveBefore = childById(stageBefore, "z_drive") ?? throw Exception("Missing z_drive");
  final footprintXBefore = facetNumber(stageBefore, "machinekit.stage-envelope", "footprintX") ?? 0.0;

  // Edit travelX via ComponentAssembly.setInput — no overlay reconciliation needed!
  final editedSource = ComponentAssembly.setInput(source, "stage", "travelX", Number(450.0, "length")).unwrap();
  Expect.that(editedSource.contains("// Benchtop cell — zero overlay reconciliation"));

  final after = ComponentAssembly.open(editedSource, registry).unwrap();
  Expect.that(!after.hasErrors());
  Expect.equal(after.resolved.length, 2);
  Expect.equal(after.mates.length, 1);
  Expect.equal(after.mates[0].id ?? "", "m1");
  Expect.equal(after.mates[0].from, "stage.tool_head");
  Expect.equal(after.mates[0].to, "fixture.mount");

  final stageAfter = after.blueprint("stage") ?? throw Exception("Missing stage blueprint");
  final fixtureAfter = after.blueprint("fixture") ?? throw Exception("Missing fixture blueprint");
  final headAfter = datumPose(after.blueprint("stage")?.port("tool_head"))
    ?? throw Exception("Missing tool_head datum pose");
  final xDriveAfter = childById(stageAfter, "x_drive") ?? throw Exception("Missing x_drive");
  final zDriveAfter = childById(stageAfter, "z_drive") ?? throw Exception("Missing z_drive");
  final footprintXAfter = facetNumber(stageAfter, "machinekit.stage-envelope", "footprintX") ?? 0.0;

  // travelX grew by +250 mm: footprintX & x_drive grow by +250 mm; centered tool_head & z_drive move by +125 mm
  Expect.equal(footprintXAfter - footprintXBefore, 250.0);
  Expect.equal(xDriveAfter.pose.ox - xDriveBefore.pose.ox, 250.0);
  Expect.equal(zDriveAfter.pose.ox - zDriveBefore.pose.ox, 125.0);
  Expect.equal(headAfter.ox - headBefore.ox, 125.0);
  Expect.equal(facetNumber(stageAfter, "machinekit.stage-envelope", "travelX") ?? 0.0, 450.0);
  Expect.that(stageAfter.hash() != stageHashBefore);

  // User-added fixture occurrence and its mate are completely untouched
  Expect.equal(fixtureAfter.hash(), fixtureHashBefore);
  final fixtureWidth = ComponentAssembly.inspectParam(after, "fixture", "plateWidth").unwrap();
  Expect.equal(fixtureWidth.value, Value.Number(110.0, "length"));

  // Uniform inspector immediately reflects tightened catalog choices for travelX = 450 mm
  final seriesState = ComponentAssembly.inspectParam(after, "stage", "servoSeries").unwrap();
  Expect.that(seriesState.control.hints.catalog);
  Expect.equal(seriesState.control.hints.choices.length, 2);
  Expect.that(!seriesState.control.hints.choices.contains("40mm"));

  // Selecting an undersized 40mm servo on the 450mm stage produces a clean diagnostic without breaking open()
  final undersizedSource = ComponentAssembly.setInput(editedSource, "stage", "servoSeries", Text("40mm")).unwrap();
  final undersizedEval = ComponentAssembly.open(undersizedSource, registry).unwrap();
  Expect.that(undersizedEval.hasErrors());
  Expect.that(undersizedEval.diagnostics.exists(d -> d.code == "assembly.buildFailed"));
  Expect.equal(undersizedEval.blueprint("fixture")?.hash() ?? "", fixtureHashBefore);
}

class XyzStageBlueprintTests {
  public static function cases():Array<TestCase> {
    return [
      TestCase("singleSourceStructAndDescribeCatalogRules", singleSourceStructAndDescribeCatalogRules),
      TestCase("subAssemblyChildrenPortsFacetsAndHashDeterminism",
        subAssemblyChildrenPortsFacetsAndHashDeterminism),
      TestCase("placedInFixedGrammarAssemblyWithFixtureMateAndZeroOverlay",
        placedInFixedGrammarAssemblyWithFixtureMateAndZeroOverlay)
    ];
  }
}
