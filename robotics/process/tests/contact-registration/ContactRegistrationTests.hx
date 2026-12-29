import materia.process.perception.ContactRegistration;
import materia.process.perception.ContactRegistration.PlaneContact;
import materia.spatial.Quat;
import materia.spatial.Transform3;
import materia.spatial.Vec3;

class ContactRegistrationTests {
  static var checks:Int = 0;
  static function check(value:Bool, message:String):Void {
    checks++;
    if (!value) throw message;
  }
  static function contacts(actual:Transform3):Array<PlaneContact> {
    final points = [
      Vec3(-0.1, -0.1, 0),
      Vec3(0.1, -0.1, 0),
      Vec3(0.1, 0.1, 0),
      Vec3(-0.1, 0.02, 0.05),
      Vec3(0.1, 0.02, 0.05),
      Vec3(0.04, -0.04, 0.05)
    ];
    final normals = [
      Vec3(0, 0, 1),
      Vec3(0, 0, 1),
      Vec3(0, 0, 1),
      Vec3(0, 1, 0),
      Vec3(0, 1, 0),
      Vec3(1, 0, 0)
    ];
    return [for (i in 0...points.length) PlaneContact(normals[i],
      normals[i].dot(points[i]),
      actual.transformPointVec(points[i]))];
  }
  static function close(found:Transform3, expected:Transform3):Void {
    for (point in [Vec3(), Vec3(0.2, -0.1, 0.3), Vec3(-0.1, 0.2, 0.1)]) {
      check(found.transformPointVec(point).sub(expected.transformPointVec(point)).norm() < 1e-7,
        "Registration recovers the full rigid frame");
    }
  }
  public static function main():Void {
    ContactSearchTests.run();
    ContactPoseEnvelopeTests.run();
    ContactRegistrationSequenceTests.run();
    ContactRegistrationPrecisionTests.run();
    ScrewEntryTests.run();
    ScrewEntryPlantTests.run();
    final nominal = Transform3.from(Vec3(1.7, -0.2, 0.6), Quat.fromRollPitchYaw(0.1, -0.1, 0.7));
    for (x in [-0.02, 0.0, 0.02]) {
      for (y in [-0.02, 0.02]) {
        for (yaw in [-2.0, 2.0]) {
          final correction = Transform3.from(Vec3(x, y, 0.01),
            Quat.fromRollPitchYaw(0.01, -0.015, yaw * Math.PI / 180));
          final actual = nominal.compose(correction);
          final result = ContactRegistration.fit(contacts(actual), nominal);
          check(result.accepted && result.rank == 6, 'Three-face fit is accepted: ${result.reason}');
          close(result.require(), actual);
          check(result.maxResidual < 1e-8, "Exact contacts have negligible residual");
        }
      }
    }
    // Parking rotates about the chassis, so the distant work origin moves by more than 20 mm.
    for (x in [-0.02, 0.02]) {
      for (y in [-0.02, 0.02]) {
        for (yaw in [-2.0, 2.0]) {
          final parking = Transform3.from(Vec3(x, y, 0), Quat.fromRollPitchYaw(0, 0, yaw * Math.PI / 180));
          final observed = parking.inverse().compose(nominal);
          final result = ContactRegistration.fit(contacts(observed), nominal);
          check(result.accepted, "Chassis-origin parking uncertainty is recoverable");
          close(result.require(), observed);
        }
      }
    }
    final actual = nominal.compose(Transform3.from(Vec3(0.01, -0.02, 0.01), Quat.fromRollPitchYaw(0, 0, 0.03)));
    final samples = contacts(actual);
    final plane = ContactRegistration.fit(samples.slice(0, 3), nominal);
    check(!plane.accepted && plane.rank == 3, "One face cannot authorize a complete work frame");
    var refused = false;
    try plane.require() catch (_:Exception) refused = true;
    check(refused, "Provisional frames cannot be used as accepted registration");
    final two = ContactRegistration.fit(samples.slice(0, 5), nominal);
    check(!two.accepted && two.rank == 5, "Two faces leave translation along their intersection unobserved");
    final extra = samples.copy();
    extra.push(PlaneContact(samples[0].normal,
      samples[0].offset,
      samples[0].measured.add(actual.rotation().rotate(Vec3(0, 0, 0.003)))));
    check(!ContactRegistration.fit(extra, nominal).accepted, "Contradictory contacts are rejected");
    check(!ContactRegistration.fit(samples, nominal, 0.0005, 0.005).accepted,
      "Corrections outside the configured translation bound are rejected");
    check(!ContactRegistration.fit(samples, nominal, 0.0005, 0.15, 0.01).accepted,
      "Corrections outside the configured angular bound are rejected");
    final observer = Transform3.from(Vec3(-4, 2, 1), Quat.fromRollPitchYaw(0.2, -0.3, 1.1));
    close(ContactRegistration.fit(contacts(observer.compose(actual)), observer.compose(nominal)).require(),
      observer.compose(actual));
    final scaled = [for (sample in samples) PlaneContact(sample.normal.scale(3), sample.offset * 3, sample.measured)];
    close(ContactRegistration.fit(scaled, nominal).require(), actual);
    final duplicate = [for (_ in 0...6) samples[0]];
    check(!ContactRegistration.fit(duplicate, nominal).accepted, "Repeated contacts do not create observability");
    check(!ContactRegistration.fit(samples, nominal, 0.0005, 0.15, 0.1, 1).accepted,
      "An exhausted iteration budget is not accepted");
    var bad = false;
    try ContactRegistration.fit([], nominal) catch (_:Exception) bad = true;
    check(bad, "Empty observations are rejected");
    var invalidPlane = false;
    try PlaneContact(Vec3(), 0, Vec3()) catch (_:Exception) invalidPlane = true;
    check(invalidPlane, "A zero normal cannot describe a contact plane");
    println('Contact registration: $checks assertions passed');
  }
}
