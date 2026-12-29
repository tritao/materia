import materia.process.ContactProbeRunner.ContactProbeRequest;
import materia.process.perception.ContactRegistration;
import materia.process.perception.ContactRegistration.PlaneContact;
import materia.process.perception.ContactRegistrationPrecision;
import materia.spatial.Transform3;
import materia.spatial.Vec3;

class ContactRegistrationPrecisionTests {
  static var checks = 0;
  static function check(ok:Bool, reason:String):Void {
    checks++;
    if (!ok) throw reason;
  }
  public static function run():Void {
    final targets = [for (x in [0.0, 0.35]) for (y in [-0.07, 0.07]) for (z in [0.0, 0.4]) Vec3(x, y, z)];
    final precision = ContactRegistrationPrecision(targets);
    final normals = [Vec3(0, 0, 1), Vec3(0, 1, 0), Vec3(1, 0, 0)];
    final stages = [
      [Vec3(), Vec3(0.011, 0, 0), Vec3(0, 0.0045, 0)],
      [Vec3(0.2, 0.03, 0.04), Vec3(0.25, 0.03, 0.04)],
      [Vec3(0.19, 0.02, 0.09)]
    ];
    final errors = [for (i in 0...3) precision.contactError(stages[i], normals[i], normals.slice(0, i), 0.00001)];
    final broad = precision.contactError([Vec3(), Vec3(0.35, 0, 0), Vec3(0, 0.14, 0)],
      normals[0],
      [],
      0.00001);
    check(errors[0] < broad && errors[0] < 0.000001,
      "A narrow triangle needs finer sensing over the complete work extent");
    // All sign combinations exercise the rigid fit, independently of the budget's calculation.
    for (mask in 0...64) {
      final contacts:Array<PlaneContact> = [];
      var index = 0;
      for (stage in 0...3) {
        for (point in stages[stage]) {
          final noise = errors[stage] * ((mask & (1 << index)) == 0 ? -1 : 1);
          contacts.push(PlaneContact(normals[stage],
            normals[stage].dot(point),
            point.add(normals[stage].scale(noise))));
          index++;
        }
      }
      final fitted = ContactRegistration.fit(contacts, Transform3.identity()).require();
      for (target in targets) {
        check(fitted.transformPointVec(target).sub(target).norm()
          <= ContactRegistrationPrecision.DEFAULT_WORK_ERROR,
          "Bounded contact errors must preserve the work-point accuracy through the rank-six rigid fit");
      }
    }
    final request = ContactProbeRequest(Transform3.identity(), Vec3(0, 0, -1), 0.1, {
      coarseSpeed: 0.01,
      fineSpeed: 0.0005,
      backoff: 0.002,
      contactOffset: 0.0005
    });
    final calibratedError = errors[0] * 0.5;
    final refined = request.withPrecision(errors[0], calibratedError, 0.02);
    check(refined.fineSpeed * 0.02 <= errors[0] - calibratedError + 1e-15,
      "Fine speed keeps worst-case sampling and feedback skew within the remaining contact budget");
    check(refined.calibratedError == calibratedError,
      "Contact measurement records its calibrated sensor bound separately from timing uncertainty");
    check(refined.backoff > request.contactOffset + request.coarseSpeed * 0.04 && refined.backoff < request.backoff,
      "Fine entry clears the bounded coarse observation without a long precision search");
    var rejected = false;
    try precision.contactError([Vec3(),
      Vec3(), Vec3()], normals[0], [], 0.00001) catch (_:Exception) rejected = true;
    check(rejected, "A degenerate triangle cannot receive a precision budget");
    rejected = false;
    try request.withPrecision(0, 0, 0.02) catch (_:Exception) rejected = true;
    check(rejected, "Zero contact precision is rejected");
    rejected = false;
    try request.withPrecision(0.00001, 0.00001, 0.02) catch (_:Exception) rejected = true;
    check(rejected, "Calibrated error cannot consume the whole budget and leave no room for acquisition age");
    println('Contact registration precision: $checks assertions passed');
  }
}
