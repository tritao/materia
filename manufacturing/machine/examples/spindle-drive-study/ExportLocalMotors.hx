import materia.cad.modeling.Part;
import materia.machine.milling.Bt30SpindleMotor;
import materia.machine.motion.LeadshineServo;
import std.json.JsonValue;

private typedef MotorBounds = {width_mm:Float, depth_mm:Float, height_mm:Float}

/** Export analysis inputs from executable MachineKit models, without a second motor table. */
class ExportLocalMotors {
  static function bounds(part:Part):MotorBounds {
    defer part.close();
    final box = part.shape.bounds();
    final lo = box.get_min();
    final hi = box.get_max();
    final result = {
      width_mm: hi.get_x() - lo.get_x(),
      depth_mm: hi.get_y() - lo.get_y(),
      height_mm: hi.get_z() - lo.get_z()
    };
    return result;
  }
  public static function main():Void {
    final path = std.process.Environment.variable("LOCAL_MOTOR_CATALOG_OUTPUT");
    if (path == null) throw "Set LOCAL_MOTOR_CATALOG_OUTPUT to the snapshot JSON path";
    final baseline = Bt30SpindleMotor();
    final rows:Array<JsonValue> = [];
    for (name in LeadshineServo.catalog().designations()) {
      final motor = LeadshineServo.model(name);
      rows.push(materia.cad.parametric.DocumentCodec.toJsonValue({
        spec: motor.spec,
        envelope: bounds(motor.geometry(Envelope)),
        encoder_counts_per_rev: motor.rating.encoderCounts,
        rated_speed_rad_s: motor.rating.ratedSpeed,
        maximum_speed_rad_s: motor.rating.maxSpeed,
        winding_verified: motor.electricalRating() != null,
        curve_evidence: motor.torqueCurveEvidence(),
        study_continuous_curve: materia.machine.motion.LeadshineTorqueCurves.studyCurve(name),
        continuous_torque_curve_verified: false
      }));
    }
    final text = std.json.Json.print(materia.cad.parametric.DocumentCodec.toJsonValue({
      schema_version: 1,
      source_models: ["materia.machine.motion.LeadshineServo", "materia.machine.milling.Bt30SpindleMotor"],
      baseline: {
        designation: baseline.designation,
        rating: baseline.rating,
        envelope: bounds(baseline.geometry(Envelope)),
        basis: baseline.basisToken()
      },
      motors: rows
    }),
      "  ") + "\n";
    if (std.process.Environment.variable("LOCAL_MOTOR_CATALOG_CHECK") == "1") {
      // Compare values rather than object-field serialization order.
      if (!std.fs.Files.metadata(path).isOk() || materia.project.CanonicalJson
        .write(materia.cad.parametric.DocumentCodec.parseJson(std.fs.Files.readText(path).unwrap()))
        != materia.project.CanonicalJson.write(materia.cad.parametric.DocumentCodec.parseJson(text))) {
        throw "Local motor snapshot is stale; regenerate it from MachineKit";
      }
    } else {
      std.fs.Files.writeText(path, text).unwrap();
    }
    println('Exported ${rows.length} local motor models and BT30 reference');
  }
}
