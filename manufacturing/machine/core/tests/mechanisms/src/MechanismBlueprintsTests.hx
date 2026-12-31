import materia.cad.authoring.CadPartFormatProvider;
import materia.component.Blueprint;
import materia.component.ComponentDiagnostic;
import materia.component.ComponentRegistry;
import materia.machine.facets.BoltedFaceFacet;
import materia.machine.facets.MotorDriveFacet;
import materia.machine.facets.PneumaticFacet;
import materia.machine.facets.WeldingFacet;
import materia.machine.mechanisms.EnclosureBlueprint;
import materia.machine.mechanisms.GripperBlueprint;
import materia.machine.mechanisms.HotwireBowBlueprint;
import materia.machine.mechanisms.MechanismBlueprints;
import materia.machine.mechanisms.MillHeadBlueprint;
import materia.machine.mechanisms.MobileChassisBlueprint;
import materia.machine.mechanisms.PressRamBlueprint;
import materia.machine.mechanisms.RobotArmBlueprint;
import materia.machine.mechanisms.ScrewdriverHeadBlueprint;
import materia.machine.mechanisms.WorktableBlueprint;
import std.expression.Value;
import std.test.Expect;
import std.test.TestCase;
import std.test.TestRun;
import std.units.AngularVelocity;
import std.units.Area;
import std.units.Force;
import std.units.Length;
import std.units.Mass;
import std.units.Power;
import std.units.Pressure;
import std.units.Torque;

struct Aabb {
  public final id:String;
  public final minX:Float;
  public final maxX:Float;
  public final minY:Float;
  public final maxY:Float;
  public final minZ:Float;
  public final maxZ:Float;
}

function readNum(fields:Map<String, Value>, key:String, fallback:Float = 0.0):Float {
  if (fields.get(key) is Number(n, _)) return n;
  return fallback;
}

function featureAabb(feat:BlueprintFeature):Null<Aabb> {
  final f = feat.fields;
  if (feat.kind == "box") {
    final sx = readNum(f, "x");
    final sy = readNum(f, "y");
    final sz = readNum(f, "z");
    final ox = readNum(f, "ox");
    final oy = readNum(f, "oy");
    final oz = readNum(f, "oz");
    return Aabb(feat.id, ox - sx * 0.5, ox + sx * 0.5, oy - sy * 0.5, oy + sy * 0.5, oz, oz + sz);
  }
  if (feat.kind == "cylinder") {
    final r = readNum(f, "diameter") * 0.5;
    final from = readNum(f, "from");
    final len = readNum(f, "length");
    final ox = readNum(f, "ox");
    final oy = readNum(f, "oy");
    final oz = readNum(f, "oz");
    var ax = 0.0;
    var ay = 0.0;
    var az = 1.0;
    if (f.get("axis") is List(items)) {
      if (items.length == 3) {
        if (items[0] is Number(x, _)) ax = x;
        if (items[1] is Number(y, _)) ay = y;
        if (items[2] is Number(z, _)) az = z;
      }
    }
    // Axis-aligned cylinders only
    final eps = 1e-4;
    if (Math.abs(Math.abs(az) - 1.0) < eps) {
      final z0 = oz + az * from;
      final z1 = oz + az * (from + len);
      return Aabb(feat.id, ox - r, ox + r, oy - r, oy + r, Math.min(z0, z1), Math.max(z0, z1));
    }
    if (Math.abs(Math.abs(ay) - 1.0) < eps) {
      final y0 = oy + ay * from;
      final y1 = oy + ay * (from + len);
      return Aabb(feat.id, ox - r, ox + r, Math.min(y0, y1), Math.max(y0, y1), oz - r, oz + r);
    }
    if (Math.abs(Math.abs(ax) - 1.0) < eps) {
      final x0 = ox + ax * from;
      final x1 = ox + ax * (from + len);
      return Aabb(feat.id, Math.min(x0, x1), Math.max(x0, x1), oy - r, oy + r, oz - r, oz + r);
    }
  }
  return null;
}

function assertNonOverlappingAxisAlignedFeatures(bp:Blueprint):Void {
  final boxes:Array<Aabb> = [];
  switch bp.body {
    case Part(Features(features)):
      Expect.that(features.length > 0);
      for (feat in features) {
        final box = featureAabb(feat);
        Expect.that(box != null);
        if (box != null) {
          Expect.that(box.maxX > box.minX && box.maxY > box.minY && box.maxZ > box.minZ);
          boxes.push(box);
        }
      }
    default:
      Expect.that(false);
  }
  final tol = 1e-2;
  for (i in 0...boxes.length) {
    for (j in (i + 1)...boxes.length) {
      final a = boxes[i];
      final b = boxes[j];
      final ox = Math.min(a.maxX, b.maxX) - Math.max(a.minX, b.minX);
      final oy = Math.min(a.maxY, b.maxY) - Math.max(a.minY, b.minY);
      final oz = Math.min(a.maxZ, b.maxZ) - Math.max(a.minZ, b.minZ);
      final overlaps = ox > tol && oy > tol && oz > tol;
      Expect.that(!overlaps);
    }
  }
}

function assertAllPortsValid(bp:Blueprint, expectedNames:Array<String>):Void {
  for (name in expectedNames) {
    final port = bp.port(name);
    Expect.that(port != null);
    if (port != null) {
      switch port.anchor {
        case DatumFrame(pose): Expect.that(pose.isValid());
        default: Expect.that(false);
      }
    }
  }
}

function assertPurchasingAndBom(bp:Blueprint):Void {
  final purchasing = bp.facet("machinekit.purchasing");
  Expect.that(purchasing != null);
  final bom = bp.facet("machinekit.bom");
  Expect.that(bom != null);
  if (bom != null) {
    switch bom.fields.get("items") {
      case List(items): Expect.that(items.length >= 2);
      default: Expect.that(false);
    }
  }
}

function portPose(bp:Blueprint, name:String):BlueprintPose {
  final port = bp.port(name);
  Expect.that(port != null);
  if (port != null) {
    if (port.anchor is DatumFrame(pose)) return pose;
  }
  Expect.that(false);
  return BlueprintPose.identity();
}

@:test function registerAllAndDeterministicHashes():Void {
  final registry = ComponentRegistry(CadPartFormatProvider());
  Expect.that(MechanismBlueprints.registerAll(registry).isOk());
  Expect.equal(registry.list().length, 9);
  // Duplicate registration is rejected cleanly
  Expect.that(MechanismBlueprints.registerAll(registry).isErr());

  final expectedIds = [
    RobotArmBlueprint.ID,
    MobileChassisBlueprint.ID,
    EnclosureBlueprint.ID,
    WorktableBlueprint.ID,
    GripperBlueprint.ID,
    ScrewdriverHeadBlueprint.ID,
    HotwireBowBlueprint.ID,
    MillHeadBlueprint.ID,
    PressRamBlueprint.ID
  ];
  for (id in expectedIds) {
    final desc = registry.resolve(id, "1").unwrap();
    Expect.equal(desc.id, id);
    Expect.equal(desc.version, "1");
    final bp1 = desc.build(Map()).unwrap();
    final bp2 = desc.build(Map()).unwrap();
    Expect.that(!bp1.hasErrors());
    Expect.equal(bp1.hash().byteLength(), 64);
    Expect.equal(bp1.hash(), bp2.hash());
    assertPurchasingAndBom(bp1);
  }
}

@:test function robotArmForwardKinematicsInversionAndFacets():Void {
  final desc = RobotArmBlueprint.descriptor();
  Expect.equal(desc.id, "machinekit:robot-arm");
  Expect.equal(desc.version, "1");

  // Dynamic describe bounds: cobot max payload 25 kg vs serial max payload 80 kg
  final cobotState = desc.describe(["armClass" => Text("cobot")]);
  final cobotPayloadCtrl = cobotState.controls.get("payloadKg");
  Expect.that(cobotPayloadCtrl != null && cobotPayloadCtrl.hints.maximum == 25.0);
  Expect.that(desc.build(["armClass" => Text("cobot"), "payloadKg" => Number(40.0, "mass")]).isErr());
  Expect.that(desc.build(["armClass" => Text("serial"), "payloadKg" => Number(40.0, "mass")]).isOk());

  // Nominal upright build
  final nominal = desc.build(Map()).unwrap();
  assertAllPortsValid(nominal, ["base_mount", "flange", "tool_io", "power_in"]);
  assertPurchasingAndBom(nominal);

  final flangeNominal = portPose(nominal, "flange");
  Expect.that(flangeNominal.oz > 200.0);

  // Moving J1 rotates flange around Z in XY plane
  final yawed = desc.build(["j1Deg" => Number(90.0, "angle")]).unwrap();
  final flangeYawed = portPose(yawed, "flange");
  Expect.that(Math.abs(flangeYawed.ox - (-flangeNominal.oy)) < 0.05);
  Expect.that(Math.abs(flangeYawed.oy - flangeNominal.ox) < 0.05);
  Expect.that(Math.abs(flangeYawed.oz - flangeNominal.oz) < 0.05);

  // Moving J2/J3/J5/reach changes flange pose and hash
  final extended = desc.build(["reachMm" => Number(1200.0, "length"), "j2Deg" => Number(10.0, "angle")]).unwrap();
  final flangeExt = portPose(extended, "flange");
  Expect.that(Math.abs(flangeExt.ox - flangeNominal.ox) > 50.0 || Math.abs(flangeExt.oz - flangeNominal.oz) > 50.0);
  Expect.that(extended.hash() != nominal.hash());

  // Moving J6 rotates flange X/Y axes without moving flange origin
  final rolled = desc.build(["j6Deg" => Number(90.0, "angle")]).unwrap();
  final flangeRolled = portPose(rolled, "flange");
  Expect.that(Math.abs(flangeRolled.ox - flangeNominal.ox) < 0.05);
  Expect.that(Math.abs(flangeRolled.oz - flangeNominal.oz) < 0.05);
  Expect.that(Math.abs(flangeRolled.xx - flangeNominal.yx) < 1e-3);

  // Ceiling inversion flips flange Z below z = 0
  final inverted = desc.build(["inverted" => Boolean(true)]).unwrap();
  final flangeInv = portPose(inverted, "flange");
  Expect.that(flangeInv.oz < -200.0);
  Expect.that(Math.abs(flangeInv.oz + flangeNominal.oz) < 0.05);

  // Facets round-trip: MotorDriveFacet + 2 BoltedFaceFacets (base_mount + ISO 9409-1 flange)
  final drive = MotorDriveFacet.fromBlueprint(nominal).unwrap();
  Expect.that(drive != null);
  if (drive != null) {
    final expectedPower = RobotArmBlueprint.ratedDrivePower(Length.mm(850.0), Mass.kg(5.0), "cobot");
    Expect.that(drive.power.approxEqual(expectedPower, Power.watts(0.1)));
  }
  final bolted = BoltedFaceFacet.allFrom(nominal).unwrap();
  Expect.equal(bolted.length, 2);
  Expect.equal(bolted[0].portName ?? "", "base_mount");
  Expect.equal(bolted[1].portName ?? "", "flange");
  Expect.equal(bolted[1].holes?.length ?? 0, 4);
}

@:test function mobileChassisGeometryPortsAndFacets():Void {
  final desc = MobileChassisBlueprint.descriptor();
  Expect.equal(desc.id, "machinekit:mobile-chassis");

  // Dynamic wheel max clamps on compact chassis
  final compactState = desc.describe(["lengthMm" => Number(420.0, "length")]);
  final wheelCtrl = compactState.controls.get("wheelDiameterMm");
  Expect.that(wheelCtrl != null && wheelCtrl.hints.maximum != null && wheelCtrl.hints.maximum < 160.0);

  final bp = desc.build(Map()).unwrap();
  assertNonOverlappingAxisAlignedFeatures(bp);
  assertAllPortsValid(bp, ["floor_contact", "top_deck", "front_bumper", "rear_panel", "charge_port"]);
  assertPurchasingAndBom(bp);

  final topDeck = portPose(bp, "top_deck");
  Expect.equal(topDeck.oz, 176.0);
  final front = portPose(bp, "front_bumper");
  Expect.equal(front.ox, 350.0);

  final drive = MotorDriveFacet.fromBlueprint(bp).unwrap();
  Expect.that(drive != null && drive.power > Power.zero() && drive.ratedTorque > Torque.zero());
  final bolted = BoltedFaceFacet.allFrom(bp).unwrap();
  Expect.equal(bolted.length, 1);
  Expect.equal(bolted[0].portName ?? "", "top_deck");
}

@:test function enclosureOpenInteriorAndGuardPanels():Void {
  final desc = EnclosureBlueprint.descriptor();
  Expect.equal(desc.id, "machinekit:enclosure");

  // Large span restricts series to 4040
  final hugeState = desc.describe(["widthMm" => Number(2800.0, "length")]);
  final seriesCtrl = hugeState.controls.get("series");
  Expect.that(seriesCtrl != null && seriesCtrl.hints.choices.length == 1 && seriesCtrl.hints.choices[0] == "4040");
  Expect.that(desc.build(["widthMm" => Number(2800.0, "length"), "series" => Text("3030")]).isErr());

  final bp = desc.build(Map()).unwrap();
  assertNonOverlappingAxisAlignedFeatures(bp);
  assertAllPortsValid(bp, ["floor_mount", "interior_floor", "exhaust_port", "interlock_io", "power_in"]);
  assertPurchasingAndBom(bp);

  // Verify interior volume is completely open (no feature overlaps an enclosed machine inside)
  final interiorProbe = Aabb("enclosed_machine", -600.0, 600.0, -500.0, 500.0, 100.0, 1700.0);
  switch bp.body {
    case Part(Features(features)):
      for (feat in features) {
        final box = featureAabb(feat);
        Expect.that(box != null);
        if (box != null) {
          final ox = Math.min(box.maxX, interiorProbe.maxX) - Math.max(box.minX, interiorProbe.minX);
          final oy = Math.min(box.maxY, interiorProbe.maxY) - Math.max(box.minY, interiorProbe.minY);
          final oz = Math.min(box.maxZ, interiorProbe.maxZ) - Math.max(box.minZ, interiorProbe.minZ);
          Expect.that(!(ox > 1e-2 && oy > 1e-2 && oz > 1e-2));
        }
      }
    default:
      Expect.that(false);
  }

  final vol = EnclosureBlueprint.interiorVolume(Length.mm(1400.0), Length.mm(1200.0), Length.mm(1900.0), "4040");
  Expect.that(vol.toLitres() > 2600.0);

  final bolted = BoltedFaceFacet.allFrom(bp).unwrap();
  Expect.equal(bolted.length, 1);
  Expect.equal(bolted[0].portName ?? "", "floor_mount");

  // Disabling door and fume port removes those features and updates hash
  final bare = desc.build(["hasInterlockDoor" => Boolean(false), "hasFumePort" => Boolean(false)]).unwrap();
  assertNonOverlappingAxisAlignedFeatures(bare);
  Expect.that(bare.hash() != bp.hash());
}

@:test function worktableVariantsShelvesAndWeldingReturn():Void {
  final desc = WorktableBlueprint.descriptor();
  Expect.equal(desc.id, "machinekit:worktable");

  // shelfCount visibility toggles by kind
  final slottedCtrl = desc.describe(["kind" => Text("slotted")]).controls.get("shelfCount");
  final rackCtrl = desc.describe(["kind" => Text("rack")]).controls.get("shelfCount");
  Expect.that(slottedCtrl != null && !slottedCtrl.visible);
  Expect.that(rackCtrl != null && rackCtrl.visible && rackCtrl.enabled);

  // Slotted table
  final slotted = desc.build(Map()).unwrap();
  assertNonOverlappingAxisAlignedFeatures(slotted);
  assertAllPortsValid(slotted, ["floor_mount", "top_surface", "fixture_datum"]);
  Expect.that(slotted.port("work_return") == null);
  Expect.equal(WeldingFacet.allFrom(slotted).unwrap().length, 0);

  // Weld table adds work_return port + WeldingFacet.workReturn
  final weld = desc.build(["kind" => Text("weld")]).unwrap();
  assertNonOverlappingAxisAlignedFeatures(weld);
  assertAllPortsValid(weld, ["floor_mount", "top_surface", "fixture_datum", "work_return"]);
  final weldFacets = WeldingFacet.allFrom(weld).unwrap();
  Expect.equal(weldFacets.length, 1);
  Expect.that(weldFacets[0].role.match(WorkReturn("work_return", "top_surface")));
  final weldBolted = BoltedFaceFacet.allFrom(weld).unwrap();
  Expect.equal(weldBolted.length, 1);
  Expect.equal(weldBolted[0].portName ?? "", "top_surface");

  // Rack table adds shelfCount non-overlapping shelves
  final rack = desc.build([
    "kind" => Text("rack"),
    "shelfCount" => Number(3.0, ""),
    "heightMm" => Number(1400.0, "length")
  ])
    .unwrap();
  assertNonOverlappingAxisAlignedFeatures(rack);
  switch rack.body {
    case Part(Features(features)):
      final shelfIds = [for (f in features) if (f.id.startsWith("shelf_")) f.id];
      Expect.equal(shelfIds.length, 3);
    default:
      Expect.that(false);
  }
}

@:test function gripperDynamicClampJawMotionAndActuationFacets():Void {
  final desc = GripperBlueprint.descriptor();
  Expect.equal(desc.id, "machinekit:gripper");

  // Dynamic clamp: openingMm max == strokeMm
  final state = desc.describe(["strokeMm" => Number(30.0, "length")]);
  final openCtrl = state.controls.get("openingMm");
  Expect.that(openCtrl != null && openCtrl.hints.minimum == 0.0 && openCtrl.hints.maximum == 30.0);
  Expect.that(desc.build(["strokeMm" => Number(30.0, "length"), "openingMm" => Number(35.0, "length")]).isErr());

  // Closed jaws (openingMm == 0) still non-overlapping and emit Warning finding
  final closed = desc.build(["openingMm" => Number(0.0, "length")]).unwrap();
  assertNonOverlappingAxisAlignedFeatures(closed);
  Expect.that(closed.findings.length == 1 && closed.findings[0].severity == Warning);

  // Jaw spacing tracks openingMm exactly
  final opened = desc.build(["strokeMm" => Number(80.0, "length"), "openingMm" => Number(60.0, "length")]).unwrap();
  assertNonOverlappingAxisAlignedFeatures(opened);
  assertAllPortsValid(opened, ["mount", "tcp", "power_in", "air_in"]);
  switch opened.body {
    case Part(Features(features)):
      var leftBox:Null<Aabb> = null;
      var rightBox:Null<Aabb> = null;
      for (f in features) {
        if (f.id == "jaw_left") leftBox = featureAabb(f);
        if (f.id == "jaw_right") rightBox = featureAabb(f);
      }
      Expect.that(leftBox != null && rightBox != null);
      if (leftBox != null && rightBox != null) {
        Expect.that(Math.abs((rightBox.minX - leftBox.maxX) - 60.0) < 0.05);
      }
    default:
      Expect.that(false);
  }

  // Electric actuation emits MotorDriveFacet; pneumatic emits PneumaticFacet
  Expect.that(MotorDriveFacet.fromBlueprint(opened).unwrap() != null);
  Expect.equal(PneumaticFacet.allFrom(opened).unwrap().length, 0);

  final pneumatic = desc.build(["actuation" => Text("pneumatic")]).unwrap();
  assertNonOverlappingAxisAlignedFeatures(pneumatic);
  Expect.that(MotorDriveFacet.fromBlueprint(pneumatic).unwrap() == null);
  final pFacets = PneumaticFacet.allFrom(pneumatic).unwrap();
  Expect.equal(pFacets.length, 1);
  Expect.that(pFacets[0].role.match(VacuumActuator("air_in")));
  final pistonArea = GripperBlueprint.requiredPistonArea(Force.n(140.0), Pressure.kpa(600.0));
  Expect.that(pistonArea.approxEqual(Area.mm2(233.333), Area.mm2(0.5)));
}

@:test function screwdriverHeadBoundsVacuumNoseAndFacets():Void {
  final desc = ScrewdriverHeadBlueprint.descriptor();
  Expect.equal(desc.id, "machinekit:screwdriver-head");

  // Dynamic torque bounds per screw size
  final m3Ctrl = desc.describe(["screwSize" => Text("M3")]).controls.get("maxTorqueNm");
  Expect.that(m3Ctrl != null && m3Ctrl.hints.maximum == 2.5);
  Expect.that(desc.build(["screwSize" => Text("M3"), "maxTorqueNm" => Number(4.0, "torque")]).isErr());

  final withVac = desc.build(Map()).unwrap();
  assertNonOverlappingAxisAlignedFeatures(withVac);
  assertAllPortsValid(withVac, ["mount", "bit_tip", "air_in", "power_in", "feeder_in"]);
  assertPurchasingAndBom(withVac);

  final drive = MotorDriveFacet.fromBlueprint(withVac).unwrap();
  Expect.that(drive != null && drive.ratedTorque.approxEqual(Torque.nm(3.5), Torque.nm(0.01)));
  final bolted = BoltedFaceFacet.allFrom(withVac).unwrap();
  Expect.equal(bolted.length, 1);
  Expect.equal(bolted[0].portName ?? "", "mount");

  final vacFacets = PneumaticFacet.allFrom(withVac).unwrap();
  Expect.equal(vacFacets.length, 1);
  final holdForce = vacFacets[0].holdingForceAt(Pressure.kpa(80.0));
  Expect.that(holdForce != null && holdForce > Force.zero());

  final noVac = desc.build(["hasVacuumNose" => Boolean(false)]).unwrap();
  assertNonOverlappingAxisAlignedFeatures(noVac);
  Expect.equal(PneumaticFacet.allFrom(noVac).unwrap().length, 0);
}

@:test function hotwireBowSpanElectricalUnitsAndMounts():Void {
  final desc = HotwireBowBlueprint.descriptor();
  Expect.equal(desc.id, "machinekit:hotwire-bow");

  // Power density diagnostics
  final coldState = desc.describe(["wireSpanMm" => Number(2000.0, "length"), "wirePowerW" => Number(50.0, "power")]);
  Expect.that(coldState.findings.length == 1 && coldState.findings[0].code == "hotwire.power.too-low");
  final hotState = desc.describe(["wireSpanMm" => Number(400.0, "length"), "wirePowerW" => Number(300.0, "power")]);
  Expect.that(hotState.findings.length == 1 && hotState.findings[0].code == "hotwire.power.burnout-risk");

  final bp = desc.build(Map()).unwrap();
  assertNonOverlappingAxisAlignedFeatures(bp);
  assertAllPortsValid(bp, ["mount_left", "mount_right", "wire_mid", "power_in"]);
  assertPurchasingAndBom(bp);

  // Electrical power consistency: V * I == P
  final span = Length.mm(1300.0);
  final dia = Length.mm(0.35);
  final power = Power.watts(180.0);
  final current = HotwireBowBlueprint.wireCurrent(span, dia, power);
  final voltage = HotwireBowBlueprint.wireVoltage(span, dia, power);
  Expect.that((voltage * current).approxEqual(power, Power.watts(0.05)));

  final bolted = BoltedFaceFacet.allFrom(bp).unwrap();
  Expect.equal(bolted.length, 2);
  Expect.equal(bolted[0].portName ?? "", "mount_left");
  Expect.equal(bolted[1].portName ?? "", "mount_right");
}

@:test function millHeadTaperTorqueUnitsAndDrawbar():Void {
  final desc = MillHeadBlueprint.descriptor();
  Expect.equal(desc.id, "machinekit:mill-head");

  // ISO20 vs BT30 dynamic bounds
  final isoCtrl = desc.describe(["taper" => Text("ISO20")]).controls.get("powerW");
  Expect.that(isoCtrl != null && isoCtrl.hints.maximum == 3000.0);
  Expect.that(desc.build(["taper" => Text("ISO20"), "powerW" => Number(5000.0, "power")]).isErr());

  final bt30 = desc.build(Map()).unwrap();
  assertNonOverlappingAxisAlignedFeatures(bt30);
  assertAllPortsValid(bt30, ["mount", "spindle_nose", "power_in", "air_blast"]);
  assertPurchasingAndBom(bt30);

  // Verify Torque = Power / AngularVelocity via std.units
  final expectedTorque = Power.watts(2200.0) / AngularVelocity.rpm(6000.0);
  final drive = MotorDriveFacet.fromBlueprint(bt30).unwrap();
  Expect.that(drive != null);
  if (drive != null) {
    Expect.that(drive.ratedTorque.approxEqual(expectedTorque, Torque.nm(0.01)));
    Expect.that(drive.shaftPower().approxEqual(Power.watts(2200.0), Power.watts(2.0)));
  }

  final bolted = BoltedFaceFacet.allFrom(bt30).unwrap();
  Expect.equal(bolted.length, 1);
  Expect.equal(bolted[0].portName ?? "", "mount");
  Expect.equal(PneumaticFacet.allFrom(bt30).unwrap().length, 1);

  final manual = desc.build(["hasDrawbar" => Boolean(false)]).unwrap();
  assertNonOverlappingAxisAlignedFeatures(manual);
  Expect.equal(PneumaticFacet.allFrom(manual).unwrap().length, 0);
  Expect.that(manual.findings.length == 1 && manual.findings[0].code == "mill-head.drawbar.manual");
}

@:test function pressRamDaylightClampAndBendingForce():Void {
  final desc = PressRamBlueprint.descriptor();
  Expect.equal(desc.id, "machinekit:press-ram");

  // Dynamic clamp: ramPosMm max == strokeMm
  final state = desc.describe(["strokeMm" => Number(100.0, "length")]);
  final ramCtrl = state.controls.get("ramPosMm");
  Expect.that(ramCtrl != null && ramCtrl.hints.minimum == 0.0 && ramCtrl.hints.maximum == 100.0);
  Expect.that(desc.build(["strokeMm" => Number(100.0, "length"), "ramPosMm" => Number(120.0, "length")]).isErr());

  // Top dead center (ramPosMm == 0) vs bottom dead center (ramPosMm == strokeMm)
  final tdc = desc.build(Map()).unwrap();
  assertNonOverlappingAxisAlignedFeatures(tdc);
  assertAllPortsValid(tdc, ["floor_mount", "die_datum", "backgauge_mount", "hydraulic_in", "power_in"]);
  assertPurchasingAndBom(tdc);

  final bdc = desc.build(["ramPosMm" => Number(140.0, "length")]).unwrap();
  assertNonOverlappingAxisAlignedFeatures(bdc);
  Expect.that(bdc.hash() != tdc.hash());

  function punchDaylight(bp:Blueprint):Float {
    var dieTop = 0.0;
    var punchBottom = 0.0;
    final features = bp.partFeatures();
    if (features != null) {
      for (f in features) {
        final box = featureAabb(f);
        if (box != null && f.id == "v_die") dieTop = box.maxZ;
        if (box != null && f.id == "punch_blade") punchBottom = box.minZ;
      }
    }
    return punchBottom - dieTop;
  }

  final dlTdc = punchDaylight(tdc);
  final dlBdc = punchDaylight(bdc);
  Expect.that(Math.abs(dlTdc - 150.0) < 0.05);
  Expect.that(Math.abs(dlBdc - 10.0) < 0.05);
  Expect.that(dlBdc > 0.0);

  // Bending force via std.units.Force
  final force35t = PressRamBlueprint.bendingForce(35.0);
  Expect.that(force35t.approxEqual(Force.kn(343.23275), Force.kn(0.1)));

  final bolted = BoltedFaceFacet.allFrom(tdc).unwrap();
  Expect.equal(bolted.length, 2);
  Expect.equal(bolted[0].portName ?? "", "floor_mount");
  Expect.equal(bolted[1].portName ?? "", "backgauge_mount");
}

function main():Int {
  return TestRun.run([
    TestCase("registerAllAndDeterministicHashes", registerAllAndDeterministicHashes),
    TestCase("robotArmForwardKinematicsInversionAndFacets", robotArmForwardKinematicsInversionAndFacets),
    TestCase("mobileChassisGeometryPortsAndFacets", mobileChassisGeometryPortsAndFacets),
    TestCase("enclosureOpenInteriorAndGuardPanels", enclosureOpenInteriorAndGuardPanels),
    TestCase("worktableVariantsShelvesAndWeldingReturn", worktableVariantsShelvesAndWeldingReturn),
    TestCase("gripperDynamicClampJawMotionAndActuationFacets", gripperDynamicClampJawMotionAndActuationFacets),
    TestCase("screwdriverHeadBoundsVacuumNoseAndFacets", screwdriverHeadBoundsVacuumNoseAndFacets),
    TestCase("hotwireBowSpanElectricalUnitsAndMounts", hotwireBowSpanElectricalUnitsAndMounts),
    TestCase("millHeadTaperTorqueUnitsAndDrawbar", millHeadTaperTorqueUnitsAndDrawbar),
    TestCase("pressRamDaylightClampAndBendingForce", pressRamDaylightClampAndBendingForce)
  ]);
}
