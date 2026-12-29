import materia.machine.assembly.MachineAssembly;
import materia.machine.component.MachineKitComponents;
import materia.machine.motion.LeadshineServo;
import materia.machine.motion.ServoMotor;

class LeadshineServoTests {
  static function near(a:Float, b:Float, message:String):Void {
    if (!Math.isFinite(a) || Math.abs(a - b) > 1e-7) throw '$message: $a != $b';
  }
  static function check(condition:Bool, message:String):Void if (!condition) throw message;
  public static function main():Void {
    final names = LeadshineServo.catalog().designations();
    if (names.length != 55) throw "Expected 54 PDF variants and one explicit MS1AE variant";
    MachineKitComponents.standard();
    final stated = [for (name in names) if (LeadshineServo.model(name).windingSource() != null) name];
    std.Comparison.sort(stated);
    if (stated.join(",") != ["ELM2H-0850LD130E-HD", "ELM2H-0850LD130F-HD", "ELM2H-1300LD130F-HD"].join(","))
      throw 'Windings from product pages: $stated';
    final y = LeadshineServo.model("ELM2H-1300LD130F-HD").electricalRating();
    if (y == null) throw "ELM2H-1300LD130F-HD states its winding";
    final yWinding:materia.machine.motion.ServoElectricalRating = y;
    near(yWinding.phaseResistance, 0.28, "Half the 0.56 Ω line resistance");
    for (name in names) {
      final motor = LeadshineServo.model(name);
      final spec = motor.spec;
      // A winding only where Leadshine's product page states one, never estimated.
      final winding = motor.electricalRating();
      if (motor.ratingsBasis != Catalog || (winding != null) != (motor.windingSource() != null))
        throw "Catalog mechanics must not invent winding constants";
      if (winding != null) {
        // The page's torque constant and its rated torque and current agree within rounding.
        if (Math.abs(winding.torqueConstant * spec.ratedCurrent - spec.ratedTorque) > 0.05 * spec.ratedTorque)
          throw '$name winding disagrees with its rated torque and current';
        if (!(winding.phaseResistance > 0) || !(winding.backEmfConstant > 0)) throw '$name winding must be positive';
      }
      near(motor.ratedPhaseCurrent(), spec.ratedCurrent, "Catalog phase current");
      near(motor.massProperties().mass + motor.shaft().massProperties().mass, spec.mass, "Published total mass");
      near(motor.rating.encoderCounts, 8388608, "23-bit encoder");
      for (p in motor.boltPattern()) near(Math.sqrt(p.x * p.x + p.y * p.y), spec.boltCircle / 2, "Bolt pitch radius");
      final preview = motor.geometry();
      final envelope = motor.geometry(Envelope);
      final shaft = motor.shaft().geometry();
      if (preview.solidCount() != 1
        || !(preview.volume() > 0) || !(shaft.volume() > 0)) {
        throw 'Invalid motor solid $name';
      }
      if (preview.volume() >= envelope.volume()) throw "Preview must fit inside envelope";
      final bounds = preview.shape.bounds();
      near(bounds.get_min().get_z(), -spec.bodyLength, "Housing rear");
      near(bounds.get_max().get_z(), spec.pilotHeight, "Pilot front; shaft is separate");
      near(bounds.get_max().get_y(), spec.connectorHeight, "Connector LH maximum");
      final assembly = MachineAssembly();
      assembly.addComponent("motor", motor);
      final restored = MachineAssembly.decode(assembly.encode());
      final saved = cast(restored.components()[0].component, LeadshineServo);
      if (saved.spec.designation != name || saved.spec.brake != spec.brake) throw "Assembly lost vendor variant";
      // Recipe reconstruction also checks generated solid and stable designation.
      final motorType = motor.componentType();
      if (motorType == null) throw 'Missing component type for $name';
      final rebuilt = cast(motorType.create(motor.values()), LeadshineServo);
      final rebuiltPart = rebuilt.geometry();
      near(rebuiltPart.volume(), preview.volume(), "Reconstructed geometry");
      if (rebuilt.designation != name || ServoMotor.model(name).designation != name) throw "Lost catalog designation";
      // A 10 mm plate takes the pilot with 0.2 mm clearance and the four bolts at the drawing's hole size, all through.
      final holes = motor.mountingHoles(10);
      if (holes.length != 5 || holes[0].name != "pilot") throw "Mounting plate holes are the pilot and four bolts";
      near(holes[0].diameter, spec.pilotDiameter + 0.2, "Pilot hole diameter");
      for (hole in holes.slice(1)) near(hole.diameter, spec.holeDiameter, "Bolt hole diameter");
      for (hole in holes) {
        if (hole.depth != 10
          || hole.through != true) {
          throw "Mounting plate holes go through the plate";
        }
      }
      preview.close();
      envelope.close();
      shaft.close();
      rebuiltPart.close();
    }
    final motor = LeadshineServo.model("ELM1H-0400MA60F");
    near(motor.spec.bodyLength, 88.8, "400 W unbraked length");
    near(motor.rating.ratedTorque, 1.27, "400 W rated torque");
    near(motor.rating.rotorInertia, 5.6e-5, "400 W rotor inertia SI");
    final brake = LeadshineServo.model("ELM2H-0400LA60E");
    near(brake.spec.bodyLength, 118.1, "400 W braked length");
    near(brake.rating.rotorInertia, 5.8e-5, "Braked rotor inertia SI");
    // Rows the flexspline hobber names: 400 W 60-frame unbraked (F) and braked (E), and the 1 kW 80-frame spindle servo.
    final hobber = ["ELM2H-0400LA60F", "ELM2H-0400LA60E", "ELM2H-1000LA80F", "ELM2H-1000LA80E"];
    for (name in hobber) check(LeadshineServo.catalog().exists(name), 'catalogue row $name');
    final plain400 = LeadshineServo.model("ELM2H-0400LA60F");
    final brake400 = LeadshineServo.model("ELM2H-0400LA60E");
    check(!plain400.spec.brake && brake400.spec.brake && brake400.spec.face == 60 && plain400.spec.face == 60,
      "400 W is 60 frame, E braked, F not");
    near(plain400.spec.bodyLength, 88.8, "400 W F length");
    near(brake400.spec.mass, 1.55, "400 W E mass");
    near(brake400.spec.bodyLength - plain400.spec.bodyLength, 29.3, "brake adds 29.3 mm");
    final kw = LeadshineServo.model("ELM2H-1000LA80F");
    final kwBrake = LeadshineServo.model("ELM2H-1000LA80E");
    check(kw.spec.face == 80 && kw.spec.voltage == 220 && !kw.spec.brake && kwBrake.spec.brake,
      "1 kW is 80 frame, 220 V");
    near(kw.rating.ratedTorque, 3.18, "1 kW rated torque");
    near(kw.spec.bodyLength, 103.9, "1 kW length");
    near(kwBrake.spec.bodyLength, 134.9, "1 kW braked length");
    // The catalogue holds no brake holding torque, delay or voltage: braked rows add length, inertia and mass only.
    final large = LeadshineServo.model("ELM2M-7500LD180ET-H");
    near(large.spec.bodyLength, 345, "7.5 kW braked length");
    near(large.spec.voltage, 380, "7.5 kW voltage");
    near(large.rating.ratedTorque, 48, "7.5 kW rated torque");
    near(large.rating.peakTorque, 119, "7.5 kW peak torque");
    near(large.rating.ratedSpeed, 50 * Math.PI, "Large motor 1500 rpm in rad/s");
    near(large.rating.rotorInertia, 0.014, "Large braked rotor inertia SI");
    near(large.spec.shaftDiameter, 42, "7.5 kW shaft diameter");
    near(large.spec.keyHeight, 8, "Large key height differs from width");
    final medium = LeadshineServo.model("ELM2M-2000LB130E-H");
    near(medium.spec.face, 131, "130-class actual face dimension");
    near(medium.rating.maxSpeed, 2800 * Math.PI / 30, "Medium inertia max speed");
    near(LeadshineServo.model("ELM2H-1800LD130F-HD").spec.maxRpm, 2000, "220 V high inertia max rpm");
    near(LeadshineServo.model("ELM2H-1800LD130FT-H").spec.maxRpm, 3000, "380 V high inertia max rpm");
    near(LeadshineServo.model("ELM2L-1000LA100FT-H").spec.maxRpm, 6000, "Low inertia max rpm");
    final variant = LeadshineServo.model("ELM2L-1500LA100FT-H MS1AE");
    near(variant.spec.voltage, 400, "MS1AE page voltage");
    near(variant.ratedPhaseCurrent(), 4.5, "MS1AE page current");
    if (LeadshineServo.model("ELM2L-1500LA100FT-H").studyContinuousTorque(3000)
      != null) {
      throw "Curve must not leak from MS1AE into the older PDF row";
    }
    final curve = materia.machine.motion.LeadshineTorqueCurves.studyCurve(variant.designation);
    if (curve == null || curve.operatingConditionsVerified) throw "Variant graph match is not qualification";
    final baseTorque:Float = variant.studyContinuousTorque(3000) ?? 0;
    final topTorque:Float = variant.studyContinuousTorque(5000) ?? 0;
    near(baseTorque, 4.66871764, "Continuous ordinate includes vertical and horizontal reading allowances");
    near(topTorque, 1.95930564, "Digitized continuous endpoint with reading allowances");
    if (baseTorque <= topTorque || topTorque <= 0) throw "Continuous torque must fall above base";
    if (variant.studyContinuousTorque(5001) != null
      || variant.studyContinuousTorque(-1) != null) {
      throw "Curve must not extrapolate";
    }
    if (materia.machine.motion.LeadshineTorqueCurves.qualifiedContinuousTorque(variant.designation,
      3000) != null) {
      throw "Unknown operating conditions must prevent qualification";
    }
    for (name in ["ELM2M-2900LD180FT-H",
      "ELM2M-7500LD180FT-H"]) {
      if (LeadshineServo.model(name).studyContinuousTorque(1500)
        != null) {
        throw "Conflicting graphs must remain blocked";
      }
    }
    for (args in [{t: 0.0, c: 0.2}, {t: 10.0, c: -1.0}, {t: Math.NaN, c: 0.2}]) {
      var rejected = false;
      try motor.mountingCutout(args.t, args.c) catch (_:Exception) rejected = true;
      if (!rejected) throw "Invalid cutout accepted";
    }
    println('Leadshine: all ${names.length} variants, geometry, interfaces, ratings and recipes passed');
  }
}
