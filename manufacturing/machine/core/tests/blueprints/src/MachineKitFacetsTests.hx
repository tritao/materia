import materia.component.Blueprint;
import materia.machine.facets.BoltedFaceFacet;
import materia.machine.facets.CouplingFacet;
import materia.machine.facets.LocatingKeyFacet;
import materia.machine.facets.MotorDriveFacet;
import materia.machine.facets.PinnedFaceFacet;
import materia.machine.facets.PneumaticFacet;
import materia.machine.facets.WeldingFacet;
import std.expression.Value;
import std.test.Expect;
import std.test.TestCase;
import std.units.Angle;
import std.units.AngularVelocity;
import std.units.Area;
import std.units.Current;
import std.units.Force;
import std.units.Length;
import std.units.Power;
import std.units.Pressure;
import std.units.Speed;
import std.units.Torque;
import std.units.Voltage;

@:test function motorDriveFacetRoundTripAndValidation():Void {
  final power = Power.watts(750.0);
  final ratedSpeed = AngularVelocity.rpm(3000.0);
  final maxSpeed = AngularVelocity.rpm(5000.0);
  final ratedTorque = power / ratedSpeed;
  final peakTorque = ratedTorque * 3.0;
  final voltage = Voltage.volts(230.0);
  final current = power / voltage;

  final facet = MotorDriveFacet("60mm", power, ratedTorque, peakTorque, ratedSpeed, maxSpeed, true, "IP67",
    voltage, current, "shaft", "flange");
  Expect.that(facet.validate().isOk());
  Expect.that(facet.shaftPower().approxEqual(power, Power.watts(0.01)));

  final wire = facet.toFacet();
  Expect.equal(wire.kind, MotorDriveFacet.KIND);
  Expect.that(wire.fields.get("series") == Value.Text("60mm"));
  Expect.that(wire.fields.get("brake") == Value.Boolean(true));

  final bp = Blueprint("test.motor", "1.0.0", Blueprint.featuresBody([]), [], [wire], []);
  final decoded = MotorDriveFacet.fromBlueprint(bp).unwrap();
  Expect.that(decoded != null);
  if (decoded != null) {
    Expect.equal(decoded.series, "60mm");
    Expect.that(decoded.power.approxEqual(power, Power.watts(0.01)));
    Expect.that(decoded.ratedTorque.approxEqual(ratedTorque, Torque.nm(0.01)));
    Expect.that(decoded.peakTorque.approxEqual(peakTorque, Torque.nm(0.01)));
    Expect.that(decoded.ratedSpeed.approxEqual(ratedSpeed, AngularVelocity.rpm(0.1)));
    Expect.that(decoded.maxSpeed.approxEqual(maxSpeed, AngularVelocity.rpm(0.1)));
    Expect.that(decoded.brake);
    Expect.equal(decoded.sealing, "IP67");
    Expect.that(decoded.busVoltage != null && decoded.busVoltage.approxEqual(voltage, Voltage.volts(0.01)));
    Expect.that(decoded.ratedCurrent != null && decoded.ratedCurrent.approxEqual(current, Current.amps(0.01)));
    Expect.equal(decoded.shaftPort ?? "", "shaft");
    Expect.equal(decoded.flangePort ?? "", "flange");
  }

  // Invalid motor drive (peak < rated torque) fails validation.
  final bad = MotorDriveFacet("60mm", power, Torque.nm(5.0), Torque.nm(2.0), ratedSpeed, maxSpeed, false, "IP65");
  Expect.that(bad.validate().isErr());
  Expect.that(MotorDriveFacet.fromFacet(bad.toFacet()).isErr());
}

@:test function boltedPinnedAndLocatingKeyFacetsRoundTrip():Void {
  // 1. BoltedFaceFacet: Clamped with recess & slots, Receiving (tapped + drilledToSuit), and Through.
  final holes = BoltedFaceFacet.boltCircleHoles(Length.mm(70.0), 4, Angle.deg(45.0));
  Expect.equal(holes.length, 4);
  final radius = Math.sqrt(holes[0].x.toMm() * holes[0].x.toMm() + holes[0].y.toMm() * holes[0].y.toMm());
  Expect.that(Math.abs(radius - 35.0) < 1e-4);

  final clamped = BoltedFaceFacet("flange", BlueprintPose.translate(0.0, 0.0, 10.0),
    Clamped("M5", Length.mm(5.5), Length.mm(6.6), BoltRecessSpec(Length.mm(9.5), Length.mm(5.4))), holes,
    Length.zero(), Length.zero(), true, true, "front", false, true,
    BoltSlotSpec(Length.mm(5.5), Length.mm(3.0), "x"), "flange_port");
  Expect.that(clamped.validate().isOk());
  Expect.that(clamped.isClamped());

  final tapped = BoltedFaceFacet.tapped("base", BlueprintPose.identity(),
    BoltedFaceFacet.rectangularHoles(Length.mm(100.0), Length.mm(80.0)), "M6", Length.mm(12.0), Length.mm(18.0), {
      material: Aluminium,
      rated: true,
      portName: "base_port"
    });
  Expect.that(tapped.validate().isOk());
  Expect.equal(BoltedFaceFacet.engagementFactor(Steel), 1.0);
  Expect.equal(BoltedFaceFacet.engagementFactor(CastIron), 1.5);
  Expect.equal(BoltedFaceFacet.engagementFactor(Aluminium), 2.0);

  final drilled = BoltedFaceFacet.drilledToSuit("bed", BlueprintPose.identity(), Length.mm(200.0), Length.mm(120.0),
    Length.mm(14.0), Length.mm(20.0), {material: CastIron});
  Expect.that(drilled.validate().isOk());

  final through = BoltedFaceFacet.through("bracket", BlueprintPose.translate(10.0, 20.0, 0.0),
    [BoltHole2D(Length.mm(-15.0), Length.zero()), BoltHole2D(Length.mm(15.0), Length.zero())], Length.mm(6.6),
    Length.mm(8.0), {size: "M6"});
  Expect.that(through.validate().isOk());

  // 2. PinnedFaceFacet: blind vs through usableDepth.
  final pins = PinnedFaceFacet("locating_pins", BlueprintPose.translate(0.0, 0.0, 5.0),
    [BoltHole2D(Length.mm(-20.0), Length.zero()), BoltHole2D(Length.mm(20.0), Length.zero())], Length.mm(6.0),
    Length.mm(10.0), false, false, "H7", "base_port");
  Expect.that(pins.validate().isOk());
  Expect.that(pins.usableDepth().approxEqual(Length.mm(9.0), Length.mm(1e-6)));
  Expect.that(pins.minimumEngagement().approxEqual(Length.mm(6.0), Length.mm(1e-6)));

  final throughPins = PinnedFaceFacet("through_pins", BlueprintPose.identity(),
    [BoltHole2D(Length.zero(), Length.zero())], Length.mm(5.0), Length.mm(12.0), true, true, "H7");
  Expect.that(throughPins.usableDepth().approxEqual(Length.mm(12.0), Length.mm(1e-6)));

  // 3. LocatingKeyFacet: bearingArea / rootShearArea / effectiveArea via std.units.
  final key = LocatingKeyFacet("base", Length.mm(4.0), Length.mm(40.0), Length.mm(6.0));
  Expect.that(key.validate().isOk());
  Expect.that(key.bearingArea().approxEqual(Area.mm2(160.0), Area.mm2(1e-4)));
  Expect.that(key.rootShearArea().approxEqual(Area.mm2(240.0), Area.mm2(1e-4)));
  Expect.that(key.effectiveArea().approxEqual(Area.mm2(160.0), Area.mm2(1e-4)));

  // Round-trip all of them through one Blueprint.
  final bp = Blueprint("test.mounting", "1.0.0", Blueprint.featuresBody([]), [], [
    clamped.toFacet(),
    tapped.toFacet(),
    drilled.toFacet(),
    through.toFacet(),
    pins.toFacet(),
    key.toFacet()
  ], []);

  final decodedBolts = BoltedFaceFacet.allFrom(bp).unwrap();
  Expect.equal(decodedBolts.length, 4);
  Expect.equal(decodedBolts[0].id, "flange");
  Expect.that(decodedBolts[0].lowHead && decodedBolts[0].washer);
  Expect.equal(decodedBolts[0].slot?.axis ?? "", "x");
  Expect.equal(decodedBolts[0].portName ?? "", "flange_port");
  Expect.that(decodedBolts[1].rated);
  Expect.that(decodedBolts[2].holes == null && decodedBolts[2].width.approxEqual(Length.mm(200.0), Length.mm(1e-4)));
  Expect.equal(decodedBolts[3].holes?.length ?? 0, 2);

  final decodedPins = PinnedFaceFacet.allFrom(bp).unwrap();
  Expect.equal(decodedPins.length, 1);
  Expect.equal(decodedPins[0].id, "locating_pins");
  Expect.that(decodedPins[0].diameter.approxEqual(Length.mm(6.0), Length.mm(1e-4)));
  Expect.equal(decodedPins[0].fit, "H7");

  final decodedKeys = LocatingKeyFacet.allFrom(bp).unwrap();
  Expect.equal(decodedKeys.length, 1);
  Expect.equal(decodedKeys[0].face, "base");
  Expect.that(decodedKeys[0].effectiveArea().approxEqual(Area.mm2(160.0), Area.mm2(1e-4)));

  // Invalid bolted face (recess diameter <= clearance) rejected.
  final badClamped = BoltedFaceFacet.clamped("bad", BlueprintPose.identity(),
    [BoltHole2D(Length.zero(), Length.zero())], Length.mm(6.6), Length.mm(8.0), {
      size: "M6",
      recess: BoltRecessSpec(Length.mm(6.0), Length.mm(4.0))
    });
  Expect.that(badClamped.validate().isErr());
}

@:test function couplingPneumaticAndWeldingFacetsRoundTrip():Void {
  // 1. CouplingFacet
  final motorHalf = CouplingFacet("iso-9409-1-50", "shaft", Length.mm(14.0), Torque.nm(12.5),
    AngularVelocity.rpm(6000.0));
  final reducerHalf = CouplingFacet("iso-9409-1-50", "input_shaft");
  final mismatchHalf = CouplingFacet("jaw-d25", "shaft");
  Expect.that(motorHalf.validate().isOk());
  Expect.that(motorHalf.canMateWith(reducerHalf));
  Expect.that(!motorHalf.canMateWith(mismatchHalf));

  // 2. PneumaticFacet: all 5 roles + Pressure * Area -> Force holding calculation!
  final cup = PneumaticFacet.suction(Area.mm2(1250.0), Torque.nm(1.8), "vac_in", "cup_face");
  final holding = cup.holdingForceAt(Pressure.kpa(80.0));
  // 80 kPa * 1250 mm2 = 80e3 Pa * 1.25e-3 m2 = 100 N
  Expect.that(holding != null && holding.approxEqual(Force.n(100.0), Force.n(1e-4)));
  final pump = PneumaticFacet.vacuumSource(Pressure.kpa(85.0), "vac_out");
  final ejector = PneumaticFacet.vacuumActuator("air_in");
  final valve = PneumaticFacet.vacuumValve("ctrl_sig");
  final sensor = PneumaticFacet.vacuumPressureSensor("vac_sense", "io_out");

  // 3. WeldingFacet: all 4 roles + Voltage * Current -> Power calculation!
  final torch = WeldingFacet.arcTorch("tcp", "arc_start", Length.mm(15.0), Current.amps(350.0), "air-cooled");
  final supply = WeldingFacet.weldingSupply([Mig, Mag, FluxCored], Current.amps(400.0), ModbusTcp, 0.85,
    Voltage.volts(30.0));
  final arcPower = supply.maxArcPower();
  final inputPower = supply.maxInputPower();
  Expect.that(arcPower != null && arcPower.approxEqual(Power.kw(12.0), Power.watts(0.1)));
  Expect.that(inputPower != null && inputPower.approxEqual(Power.watts(12000.0 / 0.85), Power.watts(1.0)));
  final feeder = WeldingFacet.wireFeed(Length.mm(1.2), Speed.mps(0.3), 0.95, "integrated");
  final clamp = WeldingFacet.workReturn("ground_in", "clamp_jaw");

  final bp = Blueprint("test.subsystems", "1.0.0", Blueprint.featuresBody([]), [], [
    motorHalf.toFacet(),
    cup.toFacet(),
    pump.toFacet(),
    ejector.toFacet(),
    valve.toFacet(),
    sensor.toFacet(),
    torch.toFacet(),
    supply.toFacet(),
    feeder.toFacet(),
    clamp.toFacet()
  ], []);

  final decodedCouplings = CouplingFacet.allFrom(bp).unwrap();
  Expect.equal(decodedCouplings.length, 1);
  Expect.equal(decodedCouplings[0].key, "iso-9409-1-50");
  Expect.that(decodedCouplings[0].boreDiameter != null
    && decodedCouplings[0].boreDiameter.approxEqual(Length.mm(14.0), Length.mm(1e-4)));
  Expect.that(decodedCouplings[0].maxTorque != null
    && decodedCouplings[0].maxTorque.approxEqual(Torque.nm(12.5), Torque.nm(1e-3)));

  final decodedPneumatics = PneumaticFacet.allFrom(bp).unwrap();
  Expect.equal(decodedPneumatics.length, 5);
  Expect.that(decodedPneumatics[0].holdingForceAt(Pressure.kpa(80.0))?.approxEqual(Force.n(100.0), Force.n(1e-3))
    == true);
  switch decodedPneumatics[1].role {
    case VacuumSource(vac, out):
      Expect.equal(out, "vac_out");
      Expect.that(vac != null && vac.approxEqual(Pressure.kpa(85.0), Pressure.kpa(0.01)));
    default:
      Expect.that(false);
  }

  final decodedWelding = WeldingFacet.allFrom(bp).unwrap();
  Expect.equal(decodedWelding.length, 4);
  switch decodedWelding[0].role {
    case ArcTorch(tcp, ctrl, stickout, maxCur, cool):
      Expect.equal(tcp, "tcp");
      Expect.equal(ctrl, "arc_start");
      Expect.that(stickout.approxEqual(Length.mm(15.0), Length.mm(1e-4)));
      Expect.that(maxCur != null && maxCur.approxEqual(Current.amps(350.0), Current.amps(0.01)));
      Expect.equal(cool ?? "", "air-cooled");
    default:
      Expect.that(false);
  }
  Expect.that(decodedWelding[1].maxArcPower()?.approxEqual(Power.kw(12.0), Power.watts(0.5)) == true);
  switch decodedWelding[2].role {
    case WireFeed(dia, maxSpd, eff, mode):
      Expect.that(dia.approxEqual(Length.mm(1.2), Length.mm(1e-4)));
      Expect.that(maxSpd.approxEqual(Speed.mps(0.3), Speed.mps(1e-4)));
      Expect.that(Math.abs(eff - 0.95) < 1e-6);
      Expect.equal(mode ?? "", "integrated");
    default:
      Expect.that(false);
  }
  switch decodedWelding[3].role {
    case WorkReturn(lead, contact):
      Expect.equal(lead, "ground_in");
      Expect.equal(contact, "clamp_jaw");
    default:
      Expect.that(false);
  }

  // Invalid efficiency (> 1.0) rejected.
  final badSupply = WeldingFacet.weldingSupply([Mig], Current.amps(300.0), AnalogIo, 1.2);
  Expect.that(badSupply.validate().isErr());
  Expect.that(WeldingFacet.fromFacet(badSupply.toFacet()).isErr());
}

class MachineKitFacetsTests {
  public static function cases():Array<TestCase> {
    return [
      TestCase("motorDriveFacetRoundTripAndValidation", motorDriveFacetRoundTripAndValidation),
      TestCase("boltedPinnedAndLocatingKeyFacetsRoundTrip", boltedPinnedAndLocatingKeyFacetsRoundTrip),
      TestCase("couplingPneumaticAndWeldingFacetsRoundTrip", couplingPneumaticAndWeldingFacetsRoundTrip)
    ];
  }
}
