import materia.machine.motion.BallNut;
import materia.machine.motion.BallScrew;
import materia.machine.motion.LeadScrew;
import materia.machine.motion.ServoMotor;

/** Mill drive parts use the existing transmission resolver and survive recipe reconstruction. */
class MillPartTests {
  static function near(actual:Float, expected:Float, label:String):Void {
    if (!(Math.abs(actual - expected) < 1e-8)) throw '$label: $actual != $expected';
  }
  public static function run():Void {
    final screw = BallScrew.sfu1605(400);
    final nut = BallNut();
    final relation = LeadScrew.relation(screw, nut, 1);
    near(relation.ratio, -2 * Math.PI / 5, "SFU1605 radians per millimetre");
    near(relation.efficiency, 0.9, "Ball nut efficiency");
    near(nut.backlash(), 0, "Preloaded reversal clearance");
    near(BallNut(false).backlash(), 0.01, "Unpreloaded reference clearance");
    near(nut.rotationFor(-5), 2 * Math.PI, "Ball nut signed travel");
    near(screw.axialStiffness(), 200000 * Math.PI * 13 * 13 / 1600, "Shaft axial stiffness");
    near(BallScrew(200).axialStiffness(), 2 * screw.axialStiffness(), "Shorter shaft stiffness");
    // The coupling carries it in the linear axis's units, N/m (it once took the N/mm value as N/m: a thousand times soft).
    final journalEA = 200000 * Math.PI * 12 * 12 / 4;
    final raceEA = 200000 * Math.PI * 13 * 13 / 4;
    near(screw.axialComplianceBetween(37.5, 200),
      12.5 / journalEA + 150 / raceEA,
      "actual shaft path integrates its journal and race");
    near(screw.axialComplianceBetween(200, 37.5),
      screw.axialComplianceBetween(37.5, 200),
      "shaft path is independent of direction");
    final stiffness = relation.stiffness;
    // Assembly travel and the ratio above use mm, so coupling stiffness is in N/mm (shaft, nut and bearings in series).
    final series = 1.0 / (1.0 / screw.axialStiffness() + 1.0 / 200000.0 + 1.0 / 300000.0);
    near(stiffness ?? 0,
      series,
      "a ball screw coupling's stiffness is in N/mm, with the nut and bearings in series");
    if (!((stiffness ?? 0)
      < screw.axialStiffness() * 0.8)) {
      throw "the nut and bearings make the drive softer than its shaft alone";
    }
    if (relation.assumptions().count(a -> a.label.contains("ball screw drive stiffness")) != 1)
      throw "A ball screw's stiffness is stated as assumed (shaft, nut and bearings), not as rigid";
    final screwType = screw.componentType();
    if (screwType == null) throw "Missing screw component type";
    final rebuilt = cast(screwType.create(screw.values()), BallScrew);
    near(rebuilt.criticalSpeed(Fixed, Simple), screw.criticalSpeed(Fixed, Simple), "Rebuilt support speed");
    final nutType = nut.componentType();
    if (nutType == null) throw "Missing nut component type";
    final rebuiltNut = cast(nutType.create(nut.values()), BallNut);
    near(rebuiltNut.connector("mountFace").frame.z, 45, "Catalogue flange face");
    near(rebuiltNut.flangeDiameter, 48, "Rebuilt flange diameter");
    final fixed = materia.machine.motion.ScrewSupportUnit.bk12();
    final floating = materia.machine.motion.ScrewSupportUnit.bf12();
    if (fixed.support != Fixed || floating.support != Simple) throw "BK/BF support conditions";
    final floatingType = floating.componentType();
    if (floatingType == null) throw "Missing support component type";
    final rebuiltSupport = cast(floatingType.create(floating.values()), materia.machine.motion.ScrewSupportUnit);
    if (rebuiltSupport.support != Simple) throw "Support recipe must retain floating bearing";
    near(fixed.connector("mount").frame.y, -25, "Support foot frame");
    final rail = materia.machine.motion.LinearRailSystem.forProfile("HGH15CA", 400, 2);
    near(rail.stroke, 400 - 40 - 61.4, "Rail room defines travel");
    near(rail.blocks[0].connector("mount1").frame.y, 13, "HGR15 block mounting plane");
    final verified = materia.machine.motion.LinearRailSystem.catalog().metadata("HGH15CA").verifiedFields;
    if (verified == null || !verified.contains("blockHoleSpacingAlong")
      || !verified.contains("ratings")) {
      throw "HG rows are checked against the supplier table";
    }
    final spindle = materia.machine.milling.SpindleCartridge();
    near(spindle.connector("gaugeLine").frame.z, 0, "Spindle gauge line");
    near(spindle.connector("pulley").frame.z, materia.machine.milling.SpindleCartridge.LENGTH, "Spindle pulley seat");
    final spindleMotor = materia.machine.milling.SpindleMotor();
    near(spindleMotor.rating.ratedTorque * spindleMotor.rating.ratedSpeed, 1100, "Spindle power");
    for (kind in [
      materia.machine.milling.MillCasting.MillCastingKind.Base,
      materia.machine.milling.MillCasting.MillCastingKind.Column,
      materia.machine.milling.MillCasting.MillCastingKind.Saddle,
      materia.machine.milling.MillCasting.MillCastingKind.Table,
      materia.machine.milling.MillCasting.MillCastingKind.Head
    ]) {
      final casting = materia.machine.milling.MillCasting(kind);
      final mass = casting.massProperties();
      final expectedMass = switch kind {
        case Base:
          // With the chip gutters and drains the Y covers drain into.
          58.2843;
        case Column:
          // With the bay for the Y screw's rear bearing.
          50.6280;
        case Saddle:
          // Its screw bore clears the Y nut's grease fitting.
          25.0373;
        case Table:
          // Its X-nut recess clears the nut's grease fitting.
          11.2805;
        case Head:
          33.2253;
      };
      if (!Math.isFinite(mass.mass) || Math.abs(mass.mass - expectedMass) > 0.01 || mass.inertia
        == null) {
        throw 'Mill casting $kind mass ${mass.mass} kg differs from its checked design ($expectedMass kg)';
      }
      near(casting.connector("top").frame.z, casting.height, "Casting top frame");
      final castingType = casting.componentType();
      if (castingType == null) throw 'Missing component type for mill casting $kind';
      final rebuiltCasting = castingType.create(casting.values());
      near(rebuiltCasting.massProperties().mass, mass.mass, "Rebuilt casting mass");
      println('mill casting ${kind}: ${mass.mass} kg');
    }
    for (watts in [400, 750]) {
      final motor = ServoMotor.model('GENERIC-SERVO-${watts}W');
      near(motor.rating.ratedTorque * motor.rating.ratedSpeed, watts, "Servo rated power");
      final motorType = motor.componentType();
      if (motorType == null) throw 'Missing component type for servo $watts';
      final restoredMotor = cast(motorType.create(motor.values()), ServoMotor);
      near(restoredMotor.rating.ratedTorque, motor.rating.ratedTorque, "Rebuilt servo rated torque");
      if (motor.actuator("motor", "axis", 48, 0.5).assumed == null) throw "Generic servo must declare assumed ratings";
    }
  }
}
