import materia.cad.authoring.CadPartFormatProvider;
import materia.component.Blueprint;
import materia.component.ComponentContract;
import materia.component.ComponentDescriptor;
import materia.component.ComponentDiagnostic;
import materia.component.ComponentRegistry;
import materia.machine.blueprints.ServoBlueprint;
import materia.machine.facets.BoltedFaceFacet;
import std.document.Document;
import std.expression.Context;
import std.expression.Value;
import std.test.Expect;
import std.test.TestCase;
import std.test.TestRun;
import std.units.AngularVelocity;
import std.units.Current;
import std.units.Length;
import std.units.Mass;
import std.units.Power;
import std.units.Torque;
import std.units.Voltage;

function servoUnits():Context {
  final ctx = Context();
  ctx.units.set("W", {factor: 1.0, dimension: "power"});
  ctx.units.set("mm", {factor: 1.0, dimension: "length"});
  return ctx;
}

@:test function singleSourceStructDerivesContractAndTypeFamilyRoundTrip():Void {
  final desc = ServoBlueprint.descriptor();
  Expect.equal(desc.id, ServoBlueprint.ID);
  Expect.equal(desc.version, ServoBlueprint.DEFAULT_VERSION);
  Expect.that(desc.sourceKind.match(Code));
  Expect.equal(desc.inputs.length, 5);
  Expect.equal(desc.hostInputs.length, 0);

  // Verify derived InputSpecs match ServoBlueprintParams annotations
  final series = desc.input("series");
  Expect.that(series != null && series.hints.catalog && series.hints.choices.length == 3);
  Expect.that(series != null && series.defaultValue != null && series.defaultValue.match(Text("60mm")));

  final power = desc.input("power");
  Expect.that(power != null && power.type == "quantity:power" && power.unit == "W");
  Expect.that(power != null && power.hints.minimum == 50.0 && power.hints.maximum == 2000.0);

  final shaft = desc.input("shaft");
  Expect.that(shaft != null && shaft.type == "quantity:length" && shaft.unit == "mm");
  Expect.that(shaft != null && shaft.hints.minimum == 6.0 && shaft.hints.maximum == 22.0);

  final sealing = desc.input("sealing");
  Expect.that(sealing != null && sealing.hints.choices.length == 3 && sealing.hints.choices[1] == "IP65");

  final brake = desc.input("brake");
  Expect.that(brake != null && brake.type == "Bool");

  // Derive ComponentContract and verify TypeFamily inheritance, override, reset, and makeUnique
  final contract = desc.contract("servoType", "servo").unwrap();
  Expect.equal(contract.parameters.length, 5);
  Expect.equal(contract.unitSuffix("power") ?? "", "W");
  Expect.equal(contract.unitSuffix("length") ?? "", "mm");

  final initial =
    Document.parse('component {
    servoType "AxisDrive" #a1 { power = 400W shaft = 14mm sealing = "IP65" brake = false series = "60mm" }
    servo "XDrive" #b1 { type = "a1" }
  }')
    .unwrap();
  final ctx = servoUnits();

  function inspectKey(doc:Document, id:String, key:String):ParameterState {
    final model = contract.schema.validate(doc, ctx, ComponentContract.path).unwrap();
    return contract.inspect(doc, model, id, key).unwrap();
  }

  // Inherited values flow from type #a1 to instance #b1
  final inheritedPower = inspectKey(initial, "b1", "power");
  Expect.that(inheritedPower.source.match(Inherited("a1")));
  Expect.that(inheritedPower.value.match(Number(400.0, "power")));
  Expect.that(!inheritedPower.canReset);

  // Override power and brake on instance #b1
  final overridden = contract.edit(initial, "b1", ["power" => Number(600.0, "power"), "brake" => Boolean(true)])
    .unwrap();
  final localPower = inspectKey(overridden, "b1", "power");
  Expect.that(localPower.source.match(Authored));
  Expect.that(localPower.value.match(Number(600.0, "power")));
  Expect.that(localPower.canReset);

  // Reset power back to inherited value from #a1
  final afterReset = contract.reset(overridden, "b1", "power").unwrap();
  final resetPower = inspectKey(afterReset, "b1", "power");
  Expect.that(resetPower.source.match(Inherited("a1")));
  Expect.that(resetPower.value.match(Number(400.0, "power")));
  // Brake override stays intact after resetting power
  Expect.that(inspectKey(afterReset, "b1", "brake").source.match(Authored));

  // Make unique forks #a1 into #c2 while keeping instance #b1 stable and preserving its brake override
  final unique = contract.makeUnique(afterReset, "b1", "c2", "AxisDrive Custom").unwrap();
  Expect.that(unique.byId("c2") != null);
  Expect.that(unique.byId("b1")?.field("type")?.expression.match(Text("c2")) == true);
  Expect.that(inspectKey(unique, "b1", "power").source.match(Inherited("c2")));
  Expect.that(inspectKey(unique, "b1", "brake").source.match(Authored));
  // Editing the forked type updates #b1 without touching #a1
  final editedFork = contract.edit(unique, "c2", ["power" => Number(500.0, "power")]).unwrap();
  Expect.that(inspectKey(editedFork, "b1", "power").value.match(Number(500.0, "power")));
  Expect.that(inspectKey(editedFork, "a1", "power").value.match(Number(400.0, "power")));
}

@:test function describeUpdatesCatalogBoundsAndBuildEnforcesThem():Void {
  final desc = ServoBlueprint.descriptor();

  // 40mm series: power 50..200W, shaft 6..11mm, sealing IP54/IP65
  final s40 = desc.describe(["series" => Text("40mm")]);
  final p40 = s40.controls.get("power");
  final sh40 = s40.controls.get("shaft");
  final seal40 = s40.controls.get("sealing");
  Expect.that(p40 != null && p40.hints.minimum == 50.0 && p40.hints.maximum == 200.0);
  Expect.that(sh40 != null && sh40.hints.minimum == 6.0 && sh40.hints.maximum == 11.0);
  Expect.that(seal40 != null && seal40.hints.choices.length == 2 && !seal40.hints.choices.contains("IP67"));

  // 60mm series: power 200..750W, shaft 10..16mm
  final s60 = desc.describe(["series" => Text("60mm")]);
  final p60 = s60.controls.get("power");
  final sh60 = s60.controls.get("shaft");
  Expect.that(p60 != null && p60.hints.minimum == 200.0 && p60.hints.maximum == 750.0);
  Expect.that(sh60 != null && sh60.hints.minimum == 10.0 && sh60.hints.maximum == 16.0);

  // 80mm series: power 750..2000W, shaft 14..22mm
  final s80 = desc.describe(["series" => Text("80mm")]);
  final p80 = s80.controls.get("power");
  final sh80 = s80.controls.get("shaft");
  Expect.that(p80 != null && p80.hints.minimum == 750.0 && p80.hints.maximum == 2000.0);
  Expect.that(sh80 != null && sh80.hints.minimum == 14.0 && sh80.hints.maximum == 22.0);

  // build() enforces dynamic bounds for each series
  Expect.that(desc.build(["series" => Text("40mm"), "power" => Number(400.0, "power"),
    "shaft" => Number(8.0, "length")])
    .isErr());
  Expect.that(desc.build([
    "series" => Text("40mm"),
    "power" => Number(100.0, "power"),
    "shaft" => Number(14.0, "length")
  ])
    .isErr());
  Expect.that(desc.build([
    "series" => Text("40mm"),
    "power" => Number(100.0, "power"),
    "shaft" => Number(8.0, "length"),
    "sealing" => Text("IP67")
  ]).isErr());
  Expect.that(desc.build(["series" => Text("40mm"), "power" => Number(100.0, "power"),
    "shaft" => Number(8.0, "length")])
    .isOk());

  Expect.that(desc.build([
    "series" => Text("80mm"),
    "power" => Number(400.0, "power"),
    "shaft" => Number(19.0, "length")
  ])
    .isErr());
  Expect.that(desc.build([
    "series" => Text("80mm"),
    "power" => Number(1500.0, "power"),
    "shaft" => Number(19.0, "length"),
    "sealing" => Text("IP67")
  ]).isOk());
}

@:test function buildEmitsFeatureGraphPortsFacetsAndFindingsWithoutCadKernel():Void {
  final desc = ServoBlueprint.descriptor();

  // Default 60mm, 400W, 14mm shaft, IP65, no brake
  final nominal = desc.build(Map()).unwrap();
  Expect.equal(nominal.componentId, ServoBlueprint.ID);
  Expect.equal(nominal.version, ServoBlueprint.DEFAULT_VERSION);
  Expect.that(!nominal.hasErrors());
  Expect.equal(nominal.findings.length, 0);

  // FeatureGraph: flange + body + shaft (no brake when brake == false)
  switch nominal.body {
    case Part(Features(features)):
      final ids = [for (f in features) f.id];
      Expect.equal(features.length, 3);
      Expect.that(ids.contains("flange") && ids.contains("body") && ids.contains("shaft") && !ids.contains("brake"));
    default:
      Expect.that(false);
  }

  // Ports: flange TopologyAnchor + shaft DatumFrame
  final flange = nominal.port("flange");
  Expect.that(flange != null);
  if (flange != null) {
    Expect.equal(flange.kind, "machinekit.flange");
    Expect.that(flange.metadata.get("pcd")?.match(Number(70.0, "length")) == true);
    switch flange.anchor {
      case TopologyAnchor(target):
        Expect.equal(target.feature, "flange");
        Expect.that(target.kind.match(Face));
        Expect.equal(target.selector, "front");
      default:
        Expect.that(false);
    }
  }

  final shaft = nominal.port("shaft");
  Expect.that(shaft != null);
  if (shaft != null) {
    Expect.equal(shaft.kind, "machinekit.shaft");
    switch shaft.anchor {
      case DatumFrame(pose):
        Expect.that(pose.isValid());
        Expect.equal(pose.oz, 30.0);
      default:
        Expect.that(false);
    }
  }

  // Facets: typed MotorDriveFacet, BoltedFaceFacet, purchasing, material
  final rating = nominal.facet("machinekit.motor-rating");
  Expect.that(rating != null);
  if (rating != null) {
    Expect.that(rating.fields.get("power") == Value.Number(400.0, "power"));
    Expect.that(rating.fields.get("maxRpm") == Value.Number(5000.0, "angular-velocity"));
    Expect.that(rating.fields.get("brake") == Value.Boolean(false));
    switch rating.fields.get("ratedTorque") {
      case Number(t, dim):
        Expect.equal(dim, "torque");
        Expect.that(Math.abs(t - 1.273) < 0.01);
      default:
        Expect.that(false);
    }
  }

  final motorDrive = ServoBlueprint.motorDrive(nominal).unwrap();
  Expect.that(motorDrive != null);
  if (motorDrive != null) {
    Expect.equal(motorDrive.series, "60mm");
    Expect.that(motorDrive.power.approxEqual(Power.watts(400.0), Power.watts(0.01)));
    Expect.that(motorDrive.ratedTorque.approxEqual(ServoBlueprint.ratedTorque(Power.watts(400.0),
      AngularVelocity.rpm(3000.0)), Torque.nm(0.01)));
    Expect.that(motorDrive.peakTorque.approxEqual(ServoBlueprint.peakTorque(Power.watts(400.0),
      AngularVelocity.rpm(3000.0)), Torque.nm(0.01)));
    Expect.that(motorDrive.busVoltage != null
      && motorDrive.busVoltage.approxEqual(Voltage.volts(230.0), Voltage.volts(0.01)));
    Expect.that(motorDrive.ratedCurrent != null
      && motorDrive.ratedCurrent.approxEqual(ServoBlueprint.ratedCurrent(Power.watts(400.0), Voltage.volts(230.0)),
      Current.amps(0.01)));
  }

  final boltedFaces = BoltedFaceFacet.allFrom(nominal).unwrap();
  Expect.equal(boltedFaces.length, 1);
  Expect.equal(boltedFaces[0].id, "flange");
  Expect.equal(boltedFaces[0].holes?.length ?? 0, 4);
  Expect.equal(boltedFaces[0].portName ?? "", "flange");

  // Typed std.units sizing helpers
  final row60 = ServoBlueprint.frame("60mm");
  Expect.that(row60 != null);
  if (row60 != null) {
    Expect.that(ServoBlueprint.bodyLength(row60, Power.watts(400.0)).approxEqual(Length.mm(88.0), Length.mm(1e-3)));
    Expect.that(ServoBlueprint.estimatedMass(row60, false).approxEqual(Mass.kg(1.45), Mass.kg(1e-4)));
    Expect.that(ServoBlueprint.estimatedMass(row60, true).approxEqual(Mass.kg(1.90), Mass.kg(1e-4)));
  }

  final purchasing = nominal.facet("machinekit.purchasing");
  Expect.that(purchasing != null);
  if (purchasing != null) {
    Expect.that(purchasing.fields.get("sku")?.match(Text("MK-SRV-60-400W-IP65-NB")) == true);
  }

  final material = nominal.facet("materialkit.material");
  Expect.that(material != null && material.fields.get("id")?.match(Text("aluminum-6061")) == true);

  // Brake adds a brake feature and updates SKU + hash
  final braked = desc.build(["brake" => Boolean(true)]).unwrap();
  switch braked.body {
    case Part(Features(features)):
      Expect.equal(features.length, 4);
      Expect.that([for (f in features) f.id].contains("brake"));
    default:
      Expect.that(false);
  }
  final brakedPurchasing = braked.facet("machinekit.purchasing");
  Expect.that(brakedPurchasing != null
    && brakedPurchasing.fields.get("sku")?.match(Text("MK-SRV-60-400W-IP65-BRK")) == true);
  Expect.that(braked.hash() != nominal.hash());

  // 40mm and 80mm catalog builds emit frame-specific ports and SKUs
  final compact = desc.build([
    "series" => Text("40mm"),
    "power" => Number(100.0, "power"),
    "shaft" => Number(8.0, "length"),
    "sealing" => Text("IP54")
  ]).unwrap();
  final compactFlange = compact.port("flange");
  Expect.that(compactFlange != null && compactFlange.metadata.get("pcd")?.match(Number(46.0, "length")) == true);
  final compactShaft = compact.port("shaft");
  Expect.that(compactShaft != null);
  if (compactShaft != null) {
    switch compactShaft.anchor {
      case DatumFrame(pose): Expect.equal(pose.oz, 25.0);
      default: Expect.that(false);
    }
  }
  final compactPurchasing = compact.facet("machinekit.purchasing");
  Expect.that(compactPurchasing != null
    && compactPurchasing.fields.get("sku")?.match(Text("MK-SRV-40-100W-IP54-NB")) == true);

  final large = desc.build([
    "series" => Text("80mm"),
    "power" => Number(1500.0, "power"),
    "shaft" => Number(19.0, "length"),
    "sealing" => Text("IP67"),
    "brake" => Boolean(true)
  ]).unwrap();
  final largeFlange = large.port("flange");
  Expect.that(largeFlange != null && largeFlange.metadata.get("pcd")?.match(Number(90.0, "length")) == true);
  final largePurchasing = large.facet("machinekit.purchasing");
  Expect.that(largePurchasing != null
    && largePurchasing.fields.get("sku")?.match(Text("MK-SRV-80-1500W-IP67-BRK")) == true);

  // Pre-build describe() and build() both emit structured warning when shaft exceeds nominal limit (<= hard max)
  final preBuildWarn = desc.describe(["series" => Text("40mm"), "shaft" => Number(10.0, "length")]);
  Expect.equal(preBuildWarn.findings.length, 1);
  Expect.equal(preBuildWarn.findings[0].code, "servo.shaft.exceeds-nominal");
  Expect.equal(preBuildWarn.findings[0].severity, Warning);

  final oversizeShaft = desc.build(["shaft" => Number(15.5, "length")]).unwrap();
  Expect.that(!oversizeShaft.hasErrors());
  Expect.equal(oversizeShaft.findings.length, 1);
  Expect.equal(oversizeShaft.findings[0].code, "servo.shaft.exceeds-nominal");
  Expect.equal(oversizeShaft.findings[0].id, "shaft");
  Expect.equal(oversizeShaft.findings[0].severity, Warning);
}

@:test function generatorGeometryChangeUpdatesBlueprintHashWithoutVersionBump():Void {
  final v1Original = ServoBlueprint.descriptor("1.0.0", 0.0);
  final v1Drifted = ServoBlueprint.descriptor("1.0.0", 4.5);

  final bpOriginal = v1Original.build(Map()).unwrap();
  final bpDrifted = v1Drifted.build(Map()).unwrap();

  Expect.equal(bpOriginal.version, bpDrifted.version);
  Expect.equal(bpOriginal.hash().byteLength(), 64);
  Expect.that(bpOriginal.hash() != bpDrifted.hash());

  // Identical generator & inputs produce identical hash deterministically
  final bpRepeat = ServoBlueprint.descriptor("1.0.0", 0.0).build(Map()).unwrap();
  Expect.equal(bpOriginal.hash(), bpRepeat.hash());

  // Works cleanly inside a scoped ComponentRegistry
  final registry = ComponentRegistry(CadPartFormatProvider());
  Expect.that(registry.register(v1Original).isOk());
  final resolved = registry.resolve(ServoBlueprint.ID, "1.0.0").unwrap();
  Expect.equal(resolved.build(Map()).unwrap().hash(), bpOriginal.hash());
}

function main():Int {
  final all = [
    TestCase("singleSourceStructDerivesContractAndTypeFamilyRoundTrip",
      singleSourceStructDerivesContractAndTypeFamilyRoundTrip),
    TestCase("describeUpdatesCatalogBoundsAndBuildEnforcesThem", describeUpdatesCatalogBoundsAndBuildEnforcesThem),
    TestCase("buildEmitsFeatureGraphPortsFacetsAndFindingsWithoutCadKernel",
      buildEmitsFeatureGraphPortsFacetsAndFindingsWithoutCadKernel),
    TestCase("generatorGeometryChangeUpdatesBlueprintHashWithoutVersionBump",
      generatorGeometryChangeUpdatesBlueprintHashWithoutVersionBump)
  ].concat(XyzStageBlueprintTests.cases()).concat(MachineKitFacetsTests.cases()).concat(Tier1BlueprintsTests.cases());
  return TestRun.run(all);
}
