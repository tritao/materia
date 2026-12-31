import materia.cad.authoring.CadPartFormatProvider;
import materia.component.Blueprint;
import materia.component.ComponentDiagnostic;
import materia.component.ComponentRegistry;
import materia.machine.blueprints.BeltDriveBlueprint;
import materia.machine.blueprints.ExtrusionFrameBlueprint;
import materia.machine.blueprints.GantryWelderBlueprint;
import materia.machine.blueprints.LinearStageBlueprint;
import materia.machine.blueprints.MachineKitBlueprints;
import materia.machine.blueprints.ServoBlueprint;
import materia.machine.blueprints.SpindleBlueprint;
import materia.machine.blueprints.VacuumHeadBlueprint;
import materia.machine.blueprints.XyzStageBlueprint;
import materia.machine.facets.BoltedFaceFacet;
import materia.machine.facets.MotorDriveFacet;
import materia.machine.facets.PneumaticFacet;
import materia.project.authoring.ComponentAssembly;
import std.expression.Value;
import std.test.Expect;
import std.test.TestCase;
import std.units.AngularVelocity;
import std.units.Area;
import std.units.Current;
import std.units.Force;
import std.units.Length;
import std.units.Mass;
import std.units.Power;
import std.units.Pressure;
import std.units.Torque;
import std.units.Voltage;

struct Tier1BoxBounds {
  public final id:String;
  public final minX:Float;
  public final maxX:Float;
  public final minY:Float;
  public final maxY:Float;
  public final minZ:Float;
  public final maxZ:Float;
}

function tier1DatumPose(port:Null<BlueprintPort>):Null<BlueprintPose> {
  if (port == null) return null;
  return switch port.anchor {
    case DatumFrame(pose): pose;
    default: null;
  };
}

function tier1FacetNumber(bp:Blueprint, kind:String, field:String):Null<Float> {
  final f = bp.facet(kind);
  if (f == null) return null;
  return switch f.fields.get(field) {
    case Number(n, _): n;
    default: null;
  };
}

function tier1FeatureFloat(f:BlueprintFeature, key:String, fallback:Float = 0.0):Float {
  return switch f.fields.get(key) {
    case Number(n, _): n;
    default: fallback;
  };
}

function tier1FeatureBounds(f:BlueprintFeature):Tier1BoxBounds {
  if (f.kind == "box") {
    final sx = tier1FeatureFloat(f, "x");
    final sy = tier1FeatureFloat(f, "y");
    final sz = tier1FeatureFloat(f, "z");
    final ox = tier1FeatureFloat(f, "ox");
    final oy = tier1FeatureFloat(f, "oy");
    final oz = tier1FeatureFloat(f, "oz");
    return Tier1BoxBounds(f.id, ox - sx * 0.5, ox + sx * 0.5, oy - sy * 0.5, oy + sy * 0.5, oz, oz + sz);
  }
  // Cylinder along Z or X
  final r = tier1FeatureFloat(f, "diameter") * 0.5;
  final ox = tier1FeatureFloat(f, "ox");
  final oy = tier1FeatureFloat(f, "oy");
  final oz = tier1FeatureFloat(f, "oz");
  final fromVal = tier1FeatureFloat(f, "from");
  final toVal = tier1FeatureFloat(f, "to");
  final isAxisX = switch f.fields.get("axis") {
    case List(items) if (items.length == 3):
      switch items[0] {
        case Number(ax, _): Math.abs(ax) > 0.5;
        default: false;
      }
    default: false;
  };
  if (isAxisX) {
    return Tier1BoxBounds(f.id, ox + fromVal, ox + toVal, oy - r, oy + r, oz - r, oz + r);
  }
  return Tier1BoxBounds(f.id, ox - r, ox + r, oy - r, oy + r, oz + fromVal, oz + toVal);
}

function assertNoFeatureOverlap(bp:Blueprint):Void {
  final features = switch bp.body {
    case Part(Features(fs)): fs;
    default: throw Exception('Expected FeatureGraph body on ${bp.componentId}');
  };
  Expect.that(features.length > 0);
  final boxes = [for (f in features) tier1FeatureBounds(f)];
  final eps = 1e-3;
  for (i in 0...boxes.length) {
    final a = boxes[i];
    Expect.that(a.maxX > a.minX && a.maxY > a.minY && a.maxZ > a.minZ);
    for (j in (i + 1)...boxes.length) {
      final b = boxes[j];
      final overlapX = Math.min(a.maxX, b.maxX) - Math.max(a.minX, b.minX);
      final overlapY = Math.min(a.maxY, b.maxY) - Math.max(a.minY, b.minY);
      final overlapZ = Math.min(a.maxZ, b.maxZ) - Math.max(a.minZ, b.minZ);
      final hasVolumeOverlap = overlapX > eps && overlapY > eps && overlapZ > eps;
      Expect.that(!hasVolumeOverlap);
    }
  }
}

@:test function extrusionFrameGeometryPortsDescribeFacetsAndUnits():Void {
  final desc = ExtrusionFrameBlueprint.descriptor();
  Expect.equal(desc.id, "machinekit:extrusion-frame");
  Expect.equal(desc.version, "1");
  Expect.equal(desc.inputs.length, 6);

  // Default 800x1000x750, 4040, feet=true, crossBrace=false
  final bp = desc.build(Map()).unwrap();
  Expect.that(!bp.hasErrors());
  Expect.equal(bp.findings.length, 0);
  assertNoFeatureOverlap(bp);
  switch bp.body {
    case Part(Features(features)):
      Expect.equal(features.length, 16); // 4 feet + 4 posts + 4 bottom rails + 4 top rails
    default:
      Expect.that(false);
  }

  // Exact outer-surface ports (all 8)
  final expectedPorts = [
    "top_rail_left",
    "top_rail_right",
    "top_center",
    "front_rail",
    "rear_rail",
    "base_center",
    "cabinet_in",
    "chiller_out"
  ];
  for (name in expectedPorts) {
    final pose = tier1DatumPose(bp.port(name));
    Expect.that(pose != null && pose.isValid());
  }
  final topLeft = tier1DatumPose(bp.port("top_rail_left"));
  final topRight = tier1DatumPose(bp.port("top_rail_right"));
  final topCenter = tier1DatumPose(bp.port("top_center"));
  final front = tier1DatumPose(bp.port("front_rail"));
  final rear = tier1DatumPose(bp.port("rear_rail"));
  final base = tier1DatumPose(bp.port("base_center"));
  final chiller = tier1DatumPose(bp.port("chiller_out"));
  Expect.that(topLeft != null && topLeft.ox == -380.0 && topLeft.oz == 750.0);
  Expect.that(topRight != null && topRight.ox == 380.0 && topRight.oz == 750.0);
  Expect.that(topCenter != null && topCenter.ox == 0.0 && topCenter.oy == 0.0 && topCenter.oz == 750.0);
  Expect.that(front != null && front.oy == -500.0 && front.oz == 730.0);
  Expect.that(rear != null && rear.oy == 500.0 && rear.oz == 730.0);
  Expect.that(base != null && base.oz == 0.0);
  Expect.that(chiller != null && chiller.ox == 400.0);

  // BoltedFaceFacet round-trip on top_rail_left and top_rail_right
  final bolted = BoltedFaceFacet.allFrom(bp).unwrap();
  Expect.equal(bolted.length, 2);
  Expect.equal(bolted[0].portName ?? "", "top_rail_left");
  Expect.equal(bolted[1].portName ?? "", "top_rail_right");

  // std.units cut length and mass calculations
  final row40 = ExtrusionFrameBlueprint.seriesRow("4040");
  Expect.that(row40 != null);
  if (row40 != null) {
    // 4 posts * (750 - 35) + 4 x-rails * (800 - 80) + 4 y-rails * (1000 - 80) = 2860 + 2880 + 3680 = 9420 mm
    final cutLen = ExtrusionFrameBlueprint.totalExtrusionLength(Length.mm(800.0), Length.mm(1000.0),
      Length.mm(750.0), row40, true, false);
    Expect.that(cutLen.approxEqual(Length.mm(9420.0), Length.mm(1e-3)));
    Expect.equal(tier1FacetNumber(bp, "machinekit.frame-spec", "totalExtrusionLength") ?? 0.0, 9420.0);
    Expect.equal(tier1FacetNumber(bp, "machinekit.frame-spec", "profileCrossSection") ?? 0.0, 610.0);

    final mass = ExtrusionFrameBlueprint.estimatedMass(Length.mm(800.0), Length.mm(1000.0), Length.mm(750.0), row40,
      true, false);
    // 9.42 m * 1.65 kg/m + 4 * 0.15 kg = 15.543 + 0.6 = 16.143 kg
    Expect.that(mass.approxEqual(Mass.kg(16.143), Mass.kg(1e-3)));
    Expect.equal(tier1FacetNumber(bp, "machinekit.frame-spec", "estimatedMass") ?? 0.0, 16.143);
  }

  // Dynamic describe(): recommends cross-brace when width > 1000 or depth > 1200
  final wideState = desc.describe(["width" => Number(1200.0, "length"), "hasCrossBrace" => Boolean(false)]);
  Expect.that(wideState.controls.get("hasCrossBrace")?.defaultValue == Value.Boolean(true));
  Expect.equal(wideState.findings.length, 1);
  Expect.equal(wideState.findings[0].code, "extrusion-frame.cross-brace.recommended");
  Expect.equal(wideState.findings[0].severity, Warning);

  // Unpinned hasCrossBrace on wide frame automatically enables cross-brace and clears warning
  final wideAuto = desc.build(["width" => Number(1200.0, "length")]).unwrap();
  Expect.equal(wideAuto.findings.length, 0);
  assertNoFeatureOverlap(wideAuto);
  switch wideAuto.body {
    case Part(Features(features)):
      Expect.equal(features.length, 17);
      Expect.that([for (f in features) f.id].contains("cross_brace"));
    default:
      Expect.that(false);
  }

  // Without leveling feet: 12 features, deterministic hash
  final noFeet = desc.build(["hasLevelingFeet" => Boolean(false), "series" => Text("3030")]).unwrap();
  assertNoFeatureOverlap(noFeet);
  switch noFeet.body {
    case Part(Features(features)): Expect.equal(features.length, 12);
    default: Expect.that(false);
  }
  Expect.that(noFeet.hash() != bp.hash());
  Expect.equal(bp.hash(), ExtrusionFrameBlueprint.descriptor().build(Map()).unwrap().hash());
}

@:test function linearStageDynamicPositionPortsFacetsAndNonOverlap():Void {
  final desc = LinearStageBlueprint.descriptor();
  Expect.equal(desc.id, "machinekit:linear-stage");
  Expect.equal(desc.version, "1");

  // Dynamic describe clamps position to [0, travel]
  final st = desc.describe(["travel" => Number(300.0, "length")]);
  final posCtrl = st.controls.get("position");
  Expect.that(posCtrl != null && posCtrl.hints.minimum == 0.0 && posCtrl.hints.maximum == 300.0);
  Expect.that(desc.build(["travel" => Number(300.0, "length"), "position" => Number(350.0, "length")]).isErr());

  // Build at position = 0, mid, and end; check moving carriage port + moving BoltedFaceFacet + zero overlap
  final atStart = desc.build(["travel" => Number(500.0, "length"), "position" => Number(0.0, "length")]).unwrap();
  final atMid = desc.build(["travel" => Number(500.0, "length"), "position" => Number(250.0, "length")]).unwrap();
  final atEnd = desc.build(["travel" => Number(500.0, "length"), "position" => Number(500.0, "length")]).unwrap();
  assertNoFeatureOverlap(atStart);
  assertNoFeatureOverlap(atMid);
  assertNoFeatureOverlap(atEnd);

  for (name in ["base_mount", "carriage", "left_end", "right_end", "motor_power"]) {
    final p = tier1DatumPose(atMid.port(name));
    Expect.that(p != null && p.isValid());
  }

  final cStart = tier1DatumPose(atStart.port("carriage"));
  final cMid = tier1DatumPose(atMid.port("carriage"));
  final cEnd = tier1DatumPose(atEnd.port("carriage"));
  Expect.that(cStart != null && cStart.ox == -250.0 && cStart.oz == 58.0);
  Expect.that(cMid != null && cMid.ox == 0.0 && cMid.oz == 58.0);
  Expect.that(cEnd != null && cEnd.ox == 250.0 && cEnd.oz == 58.0);
  Expect.that(atStart.hash() != atMid.hash() && atMid.hash() != atEnd.hash());

  // MotorDriveFacet + BoltedFaceFacet round-trips
  final motor = MotorDriveFacet.fromBlueprint(atMid).unwrap();
  Expect.that(motor != null);
  if (motor != null) {
    Expect.equal(motor.series, "nema23");
    Expect.that(motor.power.approxEqual(Power.watts(180.0), Power.watts(0.01)));
    final expectedTorque = Power.watts(180.0) / AngularVelocity.rpm(1500.0);
    Expect.that(motor.ratedTorque.approxEqual(expectedTorque, Torque.nm(0.01)));
    Expect.that(motor.ratedCurrent != null
      && motor.ratedCurrent.approxEqual(Power.watts(180.0) / Voltage.volts(48.0), Current.amps(0.01)));
  }

  final bolted = BoltedFaceFacet.allFrom(atEnd).unwrap();
  Expect.equal(bolted.length, 2);
  Expect.equal(bolted[0].portName ?? "", "base_mount");
  Expect.equal(bolted[1].portName ?? "", "carriage");
  Expect.equal(bolted[1].pose.ox, 250.0);

  // Belt drive + payload warning on nema17
  final beltMid = desc.build([
    "travel" => Number(600.0, "length"),
    "drive" => Text("belt"),
    "series" => Text("nema17"),
    "payloadKg" => Number(12.0, "mass"),
    "position" => Number(300.0, "length")
  ]).unwrap();
  assertNoFeatureOverlap(beltMid);
  Expect.equal(beltMid.findings.length, 1);
  Expect.equal(beltMid.findings[0].code, "linear-stage.payload.exceeds-series");

  // Deterministic hash
  Expect.equal(atStart.hash(), desc.build(["travel" => Number(500.0, "length")]).unwrap().hash());
}

@:test function vacuumHeadPneumaticFacetsHoldingForceAndGeometry():Void {
  final desc = VacuumHeadBlueprint.descriptor();
  Expect.equal(desc.id, "machinekit:vacuum-head");
  Expect.equal(desc.version, "1");

  final nominal = desc.build(Map()).unwrap();
  Expect.that(!nominal.hasErrors());
  Expect.equal(nominal.findings.length, 0);
  assertNoFeatureOverlap(nominal);

  // Ports: mount, vacuum_in, pick_tcp
  for (name in ["mount", "vacuum_in", "pick_tcp"]) {
    final p = tier1DatumPose(nominal.port(name));
    Expect.that(p != null && p.isValid());
  }
  final tcpNoYaw = tier1DatumPose(nominal.port("pick_tcp"));
  final withYaw = desc.build(["hasYawAxis" => Boolean(true), "cupCount" => Number(6.0, "")]).unwrap();
  assertNoFeatureOverlap(withYaw);
  final tcpWithYaw = tier1DatumPose(withYaw.port("pick_tcp"));
  Expect.that(tcpNoYaw != null && tcpWithYaw != null);
  if (tcpNoYaw != null && tcpWithYaw != null) {
    // Yaw collar adds 32 mm downward height
    Expect.that(Math.abs((tcpNoYaw.oz - tcpWithYaw.oz) - 32.0) < 1e-3);
  }

  // MK1 PneumaticFacet round-trip (4 Suction cups + 1 VacuumValve) & holdingForceAt(Pressure.kpa(65.0))
  final pneumatics = PneumaticFacet.allFrom(nominal).unwrap();
  Expect.equal(pneumatics.length, 5);
  var decodedForce = Force.zero();
  var suctionCount = 0;
  var valveCount = 0;
  for (pf in pneumatics) {
    switch pf.role {
      case Suction(_, _, vacPort, contact):
        Expect.equal(vacPort, "vacuum_in");
        Expect.equal(contact, "pick_tcp");
        suctionCount += 1;
        decodedForce = decodedForce + (pf.holdingForceAt(Pressure.kpa(65.0)) ?? Force.zero());
      case VacuumValve(ctrl):
        Expect.equal(ctrl, "vacuum_in");
        valveCount += 1;
      default:
        Expect.that(false);
    }
  }
  Expect.equal(suctionCount, 4);
  Expect.equal(valveCount, 1);
  final expectedArea = VacuumHeadBlueprint.effectiveSuctionArea(4, Length.mm(30.0));
  // 4 * pi * 15^2 mm2 = 2827.433 mm2; 65 kPa * 2827.433e-6 m2 = 183.783 N
  Expect.that(expectedArea.approxEqual(Area.mm2(2827.433), Area.mm2(0.05)));
  Expect.that(decodedForce.approxEqual(Force.n(183.783), Force.n(0.05)));
  final specForce = tier1FacetNumber(nominal, "machinekit.vacuum-spec", "holdingForceN") ?? 0.0;
  Expect.that(Math.abs(specForce - decodedForce.toN()) < 0.05);

  // BoltedFaceFacet on mount
  final bolted = BoltedFaceFacet.allFrom(nominal).unwrap();
  Expect.equal(bolted.length, 1);
  Expect.equal(bolted[0].portName ?? "", "mount");

  // Low vacuum warning & odd cup counts (1, 3, 5, 7, 8) all non-overlapping
  final lowVac = desc.build(["vacuumKpa" => Number(20.0, "pressure"), "cupCount" => Number(3.0, "")]).unwrap();
  assertNoFeatureOverlap(lowVac);
  Expect.equal(lowVac.findings.length, 1);
  Expect.equal(lowVac.findings[0].code, "vacuum-head.vacuum.low");

  for (n in [1, 2, 5, 7, 8]) {
    final bp = desc.build(["cupCount" => Number(n, ""), "cupDiameterMm" => Number(40.0, "length")]).unwrap();
    assertNoFeatureOverlap(bp);
  }

  Expect.equal(nominal.hash(), VacuumHeadBlueprint.descriptor().build(Map()).unwrap().hash());
  Expect.that(nominal.hash() != withYaw.hash());
}

@:test function beltDriveMotionDualMotorsBeltMathAndNonOverlap():Void {
  final desc = BeltDriveBlueprint.descriptor();
  Expect.equal(desc.id, "machinekit:belt-drive");
  Expect.equal(desc.version, "1");

  // Dynamic describe clamps headX/headY to [0, spanX] / [0, spanY]
  final st = desc.describe(["spanX" => Number(400.0, "length"), "spanY" => Number(250.0, "length")]);
  Expect.that(st.controls.get("headX")?.hints?.maximum == 400.0);
  Expect.that(st.controls.get("headY")?.hints?.maximum == 250.0);
  Expect.that(desc.build(["spanX" => Number(400.0, "length"), "headX" => Number(420.0, "length")]).isErr());
  Expect.that(desc.build(["spanY" => Number(250.0, "length"), "headY" => Number(260.0, "length")]).isErr());

  final origin = desc.build(Map()).unwrap();
  final moved = desc.build([
    "headX" => Number(175.0, "length"),
    "headY" => Number(250.0, "length")
  ]).unwrap();
  final farCorner = desc.build([
    "headX" => Number(350.0, "length"),
    "headY" => Number(350.0, "length")
  ]).unwrap();
  assertNoFeatureOverlap(origin);
  assertNoFeatureOverlap(moved);
  assertNoFeatureOverlap(farCorner);

  for (name in ["base_mount", "head_carriage", "motor_a_power", "motor_b_power"]) {
    final p = tier1DatumPose(moved.port(name));
    Expect.that(p != null && p.isValid());
  }

  // head_carriage moves dynamically with (headX, headY)
  final hc0 = tier1DatumPose(origin.port("head_carriage"));
  final hcM = tier1DatumPose(moved.port("head_carriage"));
  final hcF = tier1DatumPose(farCorner.port("head_carriage"));
  Expect.that(hc0 != null && hc0.ox == -175.0 && hc0.oy == -175.0 && hc0.oz == 76.0);
  Expect.that(hcM != null && hcM.ox == 0.0 && hcM.oy == 75.0 && hcM.oz == 76.0);
  Expect.that(hcF != null && hcF.ox == 175.0 && hcF.oy == 175.0 && hcF.oz == 76.0);
  Expect.that(origin.hash() != moved.hash());

  // Dual MotorDriveFacets + BoltedFaceFacets round-trip
  final motorFacets = moved.facetsOf(MotorDriveFacet.KIND);
  Expect.equal(motorFacets.length, 2);
  final motorA = MotorDriveFacet.fromFacet(motorFacets[0]).unwrap();
  final motorB = MotorDriveFacet.fromFacet(motorFacets[1]).unwrap();
  Expect.equal(motorA.flangePort ?? "", "motor_a_power");
  Expect.equal(motorB.flangePort ?? "", "motor_b_power");

  final bolted = BoltedFaceFacet.allFrom(moved).unwrap();
  Expect.equal(bolted.length, 2);
  Expect.equal(bolted[0].portName ?? "", "base_mount");
  Expect.equal(bolted[1].portName ?? "", "head_carriage");
  Expect.equal(bolted[1].pose.ox, 0.0);
  Expect.equal(bolted[1].pose.oy, 75.0);

  // std.units.Length pulley pitch diameter and total belt length
  final gt2 = BeltDriveBlueprint.beltSpec("GT2-6");
  Expect.that(gt2 != null);
  if (gt2 != null) {
    final pd = BeltDriveBlueprint.pulleyPitchDiameter(gt2, 20);
    // 20 * 2 / pi = 12.7324 mm
    Expect.that(pd.approxEqual(Length.mm(40.0 / Math.PI), Length.mm(1e-3)));
    final totalBelt = BeltDriveBlueprint.totalBeltLength(Length.mm(350.0), Length.mm(350.0), gt2, 20);
    final specTotal = tier1FacetNumber(origin, "machinekit.belt-drive-spec", "totalBeltLength") ?? 0.0;
    Expect.that(Math.abs(specTotal - totalBelt.toMm()) < 0.01);
  }

  // Undersized belt warning on wide GT2-6 span; HTD3M clears it
  final wideGt2 = desc.build(["spanX" => Number(800.0, "length"), "beltType" => Text("GT2-6")]).unwrap();
  Expect.equal(wideGt2.findings.length, 1);
  Expect.equal(wideGt2.findings[0].code, "belt-drive.belt.undersized");

  final wideHtd = desc.build(["spanX" => Number(800.0, "length"), "beltType" => Text("HTD3M")]).unwrap();
  assertNoFeatureOverlap(wideHtd);
  Expect.equal(wideHtd.findings.length, 0);

  Expect.equal(origin.hash(), BeltDriveBlueprint.descriptor().build(Map()).unwrap().hash());
}

@:test function spindleDescribePowerTiersTorqueAndGeometry():Void {
  final desc = SpindleBlueprint.descriptor();
  Expect.equal(desc.id, "machinekit:spindle");
  Expect.equal(desc.version, "1");

  // Default 2200W, ER20, water, 24000 rpm
  final bp = desc.build(Map()).unwrap();
  Expect.that(!bp.hasErrors());
  Expect.equal(bp.findings.length, 0);
  assertNoFeatureOverlap(bp);

  for (name in ["mount", "tool_tip", "power_in", "coolant"]) {
    final p = tier1DatumPose(bp.port(name));
    Expect.that(p != null && p.isValid());
  }
  final tip = tier1DatumPose(bp.port("tool_tip"));
  final mount = tier1DatumPose(bp.port("mount"));
  Expect.that(tip != null && tip.oz == 0.0 && tip.zz == -1.0);
  Expect.that(mount != null && mount.oy == -58.0 && mount.zy == -1.0);

  // MotorDriveFacet rated torque derived from Power.watts(2200) / AngularVelocity.rpm(24000)
  final motor = MotorDriveFacet.fromBlueprint(bp).unwrap();
  Expect.that(motor != null);
  if (motor != null) {
    final expectedTorque = Power.watts(2200.0) / AngularVelocity.rpm(24000.0);
    Expect.that(motor.ratedTorque.approxEqual(expectedTorque, Torque.nm(0.005)));
    Expect.that(motor.power.approxEqual(Power.watts(2200.0), Power.watts(0.01)));
    Expect.that(motor.maxSpeed.approxEqual(AngularVelocity.rpm(24000.0), AngularVelocity.rpm(0.1)));
    Expect.equal(motor.shaftPort ?? "", "tool_tip");
    Expect.equal(motor.flangePort ?? "", "mount");
  }

  // BoltedFaceFacet on mount
  final bolted = BoltedFaceFacet.allFrom(bp).unwrap();
  Expect.equal(bolted.length, 1);
  Expect.equal(bolted[0].portName ?? "", "mount");

  // Dynamic describe(): constrains collet by power tier & recommends water cooling >= 1500 W
  final lightState = desc.describe(["powerW" => Number(800.0, "power")]);
  final lightCollets = lightState.controls.get("collet")?.hints?.choices ?? [];
  Expect.equal(lightCollets.length, 2);
  Expect.that(lightCollets.contains("ER11") && lightCollets.contains("ER16") && !lightCollets.contains("ER20"));
  Expect.that(lightState.controls.get("cooling")?.defaultValue == Value.Text("air"));

  final heavyState = desc.describe(["powerW" => Number(2200.0, "power"), "cooling" => Text("air")]);
  final heavyCollets = heavyState.controls.get("collet")?.hints?.choices ?? [];
  Expect.equal(heavyCollets.length, 1);
  Expect.equal(heavyCollets[0], "ER20");
  Expect.that(heavyState.controls.get("cooling")?.defaultValue == Value.Text("water"));
  Expect.equal(heavyState.findings.length, 1);
  Expect.equal(heavyState.findings[0].code, "spindle.cooling.water-recommended");

  // Rejects ER11 on 2200W spindle and ER20 on 800W spindle
  Expect.that(desc.build(["powerW" => Number(2200.0, "power"), "collet" => Text("ER11")]).isErr());
  Expect.that(desc.build(["powerW" => Number(800.0, "power"), "collet" => Text("ER20")]).isErr());

  // 800W ER11 air-cooled builds cleanly with zero warnings
  final lightBp = desc.build([
    "powerW" => Number(800.0, "power"),
    "collet" => Text("ER11"),
    "cooling" => Text("air")
  ]).unwrap();
  assertNoFeatureOverlap(lightBp);
  Expect.equal(lightBp.findings.length, 0);
  Expect.that(lightBp.hash() != bp.hash());
  Expect.equal(bp.hash(), SpindleBlueprint.descriptor().build(Map()).unwrap().hash());
}

@:test function machineKitBlueprintsRegistersAllAndWorksInAssembly():Void {
  final registry = ComponentRegistry(CadPartFormatProvider());
  Expect.that(MachineKitBlueprints.registerAll(registry).isOk());

  final expectedIds = [
    ServoBlueprint.ID,
    XyzStageBlueprint.ID,
    GantryWelderBlueprint.ID,
    ExtrusionFrameBlueprint.ID,
    LinearStageBlueprint.ID,
    VacuumHeadBlueprint.ID,
    BeltDriveBlueprint.ID,
    SpindleBlueprint.ID,
    "machinekit.gantry.frame",
    "machinekit.gantry.ball-screw-axis",
    "machinekit.welding.ca-torch-head",
    "machinekit.welding.wire-feeder",
    "machinekit:robot-arm",
    "machinekit:mobile-chassis",
    "machinekit:enclosure",
    "machinekit:worktable",
    "machinekit:gripper",
    "machinekit:screwdriver-head",
    "machinekit:hotwire-bow",
    "machinekit:mill-head",
    "machinekit:press-ram"
  ];
  Expect.equal(registry.list().length, expectedIds.length);
  for (id in expectedIds) {
    final d = registry.resolve(id).unwrap();
    final bp1 = d.build(Map()).unwrap();
    final bp2 = d.build(Map()).unwrap();
    Expect.that(!bp1.hasErrors());
    Expect.equal(bp1.hash().byteLength(), 64);
    Expect.equal(bp1.hash(), bp2.hash());
  }

  // Re-registering into the same registry fails cleanly without panicking
  Expect.that(MachineKitBlueprints.registerAll(registry).isErr());

  // Compose Frame + LinearStage + Spindle inside a fixed-grammar .assembly.hxon with mates
  var source = 'assembly "Tier1 Router Cell" {\n  length_unit = "mm"\n}\n';
  source = ComponentAssembly.insertComponent(source, registry, ExtrusionFrameBlueprint.ID, "Machine Frame",
    InsertComponentOptions("frame", "frame")).unwrap().source;
  source = ComponentAssembly.insertComponent(source, registry, LinearStageBlueprint.ID, "X Axis Stage",
    InsertComponentOptions("x_stage", "linear_stage")).unwrap().source;
  source = ComponentAssembly.insertComponent(source, registry, SpindleBlueprint.ID, "Main Spindle",
    InsertComponentOptions("spindle", "spindle")).unwrap().source;

  final closing = source.splitOnceLast("}");
  Expect.that(closing != null);
  if (closing != null) {
    source = closing.before
      + '  mate "StageOnFrame" #m1 {\n    from = "frame.top_center"\n    to = "x_stage.base_mount"\n    kind = "fixed"\n  }\n'
      + '  mate "SpindleOnCarriage" #m2 {\n    from = "x_stage.carriage"\n    to = "spindle.mount"\n    kind = "fixed"\n  }\n}\n';
  }

  final evaluated = ComponentAssembly.open(source, registry).unwrap();
  Expect.that(!evaluated.hasErrors());
  Expect.equal(evaluated.resolved.length, 3);
  Expect.equal(evaluated.unresolved.length, 0);
  Expect.equal(evaluated.mates.length, 2);

  // Moving x_stage.position updates x_stage hash without touching frame or spindle
  final frameHashBefore = evaluated.blueprint("frame")?.hash() ?? "";
  final spindleHashBefore = evaluated.blueprint("spindle")?.hash() ?? "";
  final stageHashBefore = evaluated.blueprint("x_stage")?.hash() ?? "";

  final movedSource = ComponentAssembly.setInput(source, "x_stage", "position", Number(180.0, "length")).unwrap();
  final movedEval = ComponentAssembly.open(movedSource, registry).unwrap();
  Expect.that(!movedEval.hasErrors());
  Expect.equal(movedEval.blueprint("frame")?.hash() ?? "", frameHashBefore);
  Expect.equal(movedEval.blueprint("spindle")?.hash() ?? "", spindleHashBefore);
  Expect.that((movedEval.blueprint("x_stage")?.hash() ?? "") != stageHashBefore);
  final movedCarriage = tier1DatumPose(movedEval.blueprint("x_stage")?.port("carriage"));
  Expect.that(movedCarriage != null && movedCarriage.ox == -70.0);
}

class Tier1BlueprintsTests {
  public static function cases():Array<TestCase> {
    return [
      TestCase("extrusionFrameGeometryPortsDescribeFacetsAndUnits",
        extrusionFrameGeometryPortsDescribeFacetsAndUnits),
      TestCase("linearStageDynamicPositionPortsFacetsAndNonOverlap",
        linearStageDynamicPositionPortsFacetsAndNonOverlap),
      TestCase("vacuumHeadPneumaticFacetsHoldingForceAndGeometry",
        vacuumHeadPneumaticFacetsHoldingForceAndGeometry),
      TestCase("beltDriveMotionDualMotorsBeltMathAndNonOverlap",
        beltDriveMotionDualMotorsBeltMathAndNonOverlap),
      TestCase("spindleDescribePowerTiersTorqueAndGeometry", spindleDescribePowerTiersTorqueAndGeometry),
      TestCase("machineKitBlueprintsRegistersAllAndWorksInAssembly",
        machineKitBlueprintsRegistersAllAndWorksInAssembly)
    ];
  }
}
