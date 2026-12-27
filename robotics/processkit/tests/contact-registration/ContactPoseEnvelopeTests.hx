import processkit.perception.ContactPoseEnvelope;
import processkit.perception.ContactRegistration.PlaneContact;
import spatialkit.Quat;
import spatialkit.Transform3;
import spatialkit.Vec3;

class ContactPoseEnvelopeTests {
  static var checks = 0;
  static function check(ok:Bool, message:String):Void {
    checks++;
    if (!ok) throw message;
  }
  static function samples(actual:Transform3, noise:Float):Array<PlaneContact> {
    var points = [
      new Vec3(-0.1, 0.004, 0.02),
      new Vec3(0.1, 0.004, 0.02),
      new Vec3(0.1, 0.004, 0.08),
      new Vec3(-0.04, -0.03, 0.01),
      new Vec3(0.04, -0.03, 0.01),
      new Vec3(0.09, -0.03, 0.05)
    ];
    var normals = [
      new Vec3(0, 1, 0),
      new Vec3(0, 1, 0),
      new Vec3(0, 1, 0),
      new Vec3(0, 0, 1),
      new Vec3(0, 0, 1),
      new Vec3(1, 0, 0)
    ];
    return [for (i in 0...points.length) new PlaneContact(normals[i],
      normals[i].dot(points[i]),
      actual.transformPointVec(points[i])
      .add(actual.rotation().rotate(normals[i]).scale(i % 2 == 0 ? noise : -noise)))];
  }
  static function encloses(envelope:ContactPoseEnvelope, actual:Transform3, estimate:Transform3):Void {
    var point = new Vec3(0.29, 0.03, 0.04), normal = new Vec3(0, 1, 0), u = new Vec3(1, 0, 0), v = new Vec3(0, 0, 1);
    var bound = envelope.region(point, normal, u, v, estimate);
    var located = actual.inverse().transformPointVec(estimate.transformPointVec(point));
    var direction = actual.rotation().conjugate().rotate(estimate.rotation().rotate(normal));
    var travel = normal.dot(point.sub(located)) / normal.dot(direction);
    var delta = located.add(direction.scale(travel)).sub(point);
    check(Math.abs(delta.dot(u)) <= bound.halfU + 1e-10
      && Math.abs(delta.dot(v)) <= bound.halfV + 1e-10 && Math.abs(travel) <= bound.normalTravel + 1e-10,
      "The measured pose envelope encloses the real plane intersection");
  }
  public static function run():Void {
    var nominal = Transform3.from(new Vec3(1.7, -0.2, 0.6), Quat.fromRollPitchYaw(0, 0, 0.7));
    for (x in [-0.02, 0.02]) {
      for (y in [-0.02, 0.02]) {
        for (yaw in [-2.0, 2.0]) {
          var error = Transform3.from(new Vec3(x, y, 0), Quat.fromRollPitchYaw(0, 0, yaw * Math.PI / 180));
          var actual = error.inverse().compose(nominal);
          var contacts = samples(actual, 0.000005);
          var envelope = new ContactPoseEnvelope(nominal,
            new Vec3(0.02, 0.02, 0),
            new Vec3(0, 0, 2 * Math.PI / 180),
            0.00001);
          encloses(envelope, actual, nominal);
          envelope.refine(contacts.slice(0, 3));
          var estimate = envelope.estimate();
          encloses(envelope, actual, estimate);
          var remaining = envelope.region(new Vec3(0.29, 0.03, 0.04),
            new Vec3(0, 1, 0),
            new Vec3(1, 0, 0),
            new Vec3(0, 0, 1),
            estimate);
          check(remaining.normalTravel < 0.003,
            'Measured first-plane normal uncertainty is reduced (${remaining.normalTravel})');
          envelope.refine(contacts);
          var noisyFit = processkit.perception.ContactRegistration.fit(contacts, nominal).require();
          var boundedFit = envelope.constrainWorkFrame(noisyFit);
          check(boundedFit != null && envelope.containsWorkFrame(boundedFit),
            "Noisy contact registration respects every corner of the authored planar root bounds");
          estimate = envelope.estimate();
          encloses(envelope, actual, estimate);
          check(estimate.transformPointVec(new Vec3(0.2,
            -0.03, 0.05)).sub(actual.transformPointVec(new Vec3(0.2, -0.03, 0.05))).norm() < 0.001,
            "Additional independent contacts reduce the provisional pose error");
        }
      }
    }
    var interiorActual = Transform3.from(new Vec3(), Quat.fromRollPitchYaw(0, 0, 0.03)).inverse().compose(nominal);
    for (x in [-0.02, 0.02]) {
      for (y in [-0.02, 0.02]) {
        for (yaw in [-2.0, 2.0]) {
          var error = Transform3.from(new Vec3(x, y, 0), Quat.fromRollPitchYaw(0, 0, yaw * Math.PI / 180));
          var actual = error.inverse().compose(nominal);
          var horizontal = new ContactPoseEnvelope(nominal,
            new Vec3(0.02, 0.02, 0),
            new Vec3(0, 0, 2 * Math.PI / 180),
            0.00001);
          var normal = new Vec3(0, 0, 1);
          horizontal.refine([for (point in [
            new Vec3(-0.1,
              -0.1, 0.05),
            new Vec3(0.1, -0.1, 0.05),
            new Vec3(0, 0.1, 0.05)
          ]) new PlaneContact(normal,
            0.05,
            actual.transformPointVec(point))]);
          check(horizontal.cells == 1, "A horizontal plane does not subdivide unobservable parking yaw");
          encloses(horizontal, actual, horizontal.estimate());
        }
      }
    }
    var interior = new ContactPoseEnvelope(nominal, new Vec3(0.02, 0.02, 0), new Vec3(0, 0, 0.04), 0.00001);
    interior.refine(samples(interiorActual, 0.000005).slice(0, 3));
    var unresolved = interior.region(new Vec3(0.29, 0.03, 0.04),
      new Vec3(0, 1, 0),
      new Vec3(1, 0, 0),
      new Vec3(0, 0, 1),
      interior.estimate());
    check(unresolved.halfU > 0.01, "Unobserved in-plane displacement remains bounded rather than assumed absent");
    encloses(interior, interiorActual, interior.estimate());
    var spatialError = Transform3.from(new Vec3(0.01, -0.015, 0.008), Quat.fromRollPitchYaw(0.01, -0.015, 0.025));
    var spatialActual = spatialError.inverse().compose(nominal);
    var spatial = new ContactPoseEnvelope(nominal, new Vec3(0.02, 0.02, 0.02), new Vec3(0.03, 0.03, 0.04), 0.00001);
    encloses(spatial, spatialActual, nominal);
    spatial.refine(samples(spatialActual, 0.000005).slice(0, 3), 128, 32);
    encloses(spatial, spatialActual, spatial.estimate());
    spatial.refine(samples(spatialActual, 0.000005), 4096, 256);
    encloses(spatial, spatialActual, spatial.estimate());
    spatial.refine(samples(spatialActual, 0.000005), 0, 1);
    check(spatial.cells == 1, "Reducing the cell budget merges feasible regions conservatively");
    encloses(spatial, spatialActual, spatial.estimate());
    var boundary = new ContactPoseEnvelope(nominal, new Vec3(), new Vec3(), 0.00001);
    boundary.refine(samples(nominal, 0.00001));
    encloses(boundary, nominal, boundary.estimate());
    var coarse = new ContactPoseEnvelope(nominal, new Vec3(0.02, 0.02, 0), new Vec3(0, 0, 0.04), 0.00001);
    var actual = Transform3.from(new Vec3(0.01, -0.02, 0),
      Quat.fromRollPitchYaw(0, 0, 0.03)).inverse().compose(nominal);
    coarse.refine(samples(actual, 0), 0, 1);
    encloses(coarse, actual, coarse.estimate());
    check(coarse.cells == 1, "An exhausted subdivision budget retains a conservative unsplit cell");
    var bad = new ContactPoseEnvelope(nominal, new Vec3(0.02, 0.02, 0), new Vec3(0, 0, 0.04), 0.00001);
    var outside = Transform3.from(new Vec3(0, 0, 0.01), Quat.identity()).compose(nominal);
    var rejected = false;
    try bad.refine(samples(outside, 0)) catch (_:Exception) rejected = true;
    check(rejected, "Observations inconsistent with the declared chassis error are rejected");
    // Six calibrated contacts can fit exactly by inventing forbidden root tilt.
    // A planar frame still satisfies every observation within its calibrated error.
    var planarNominal = Transform3.from(new Vec3(1.546042238242901, -0.20447724545865004, 0.5780000042915344),
      Quat.fromRollPitchYaw(0, 0, 1.5304526597576116));
    var observations:Array<PlaneContact> = [
      new PlaneContact(new Vec3(0, 1, 0), 0.03, new Vec3(1.5267074166384809, 0.060342180055366866, 0.6113416871420038)),
      new PlaneContact(new Vec3(0, 1, 0), 0.03, new Vec3(1.5288355491047927, 0.11306072921008412, 0.5935848431822314)),
      new PlaneContact(new Vec3(0, 1, 0), 0.03, new Vec3(1.5266915077365575, 0.05993830216882708, 0.5935376524321364)),
      new PlaneContact(new Vec3(0, 0, 1), 0.09,
        new Vec3(1.5436778763329626, -0.26436886344852306, 0.6679992944202088)),
      new PlaneContact(new Vec3(0, 0, 1), 0.09,
        new Vec3(1.5484770988464382, -0.14468770432858788, 0.6679991243649168)),
      new PlaneContact(new Vec3(-1, 0, 0), -0.19,
        new Vec3(1.5372763047336941, -0.01396467134201304, 0.6727633249220086))
    ];
    var planar = new ContactPoseEnvelope(planarNominal,
      new Vec3(0.02, 0.02, 0),
      new Vec3(0, 0, 2 * Math.PI / 180),
      0.00001);
    planar.refine(observations);
    check(planar.containsWorkFrame(planarNominal), "Calibrated contact noise retains a feasible planar work frame");
    var unconstrained = processkit.perception.ContactRegistration.fit(observations, planarNominal).require();
    check(!planar.containsWorkFrame(unconstrained), "An exact free fit can violate the authored planar root bounds");
    var constrained = planar.constrainWorkFrame(unconstrained);
    check(constrained != null && planar.containsWorkFrame(constrained),
      "Noisy registration finds a frame satisfying both root bounds and every measured plane");
    println('Contact pose envelope: $checks assertions passed');
  }
}
