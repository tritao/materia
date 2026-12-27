import processkit.ContactProbeRunner.ContactProbeRequest;
import processkit.perception.ContactMeasurement;
import processkit.perception.ContactPoseEnvelope;
import processkit.perception.ContactRegistration;
import processkit.perception.ContactRegistration.PlaneContact;
import processkit.perception.ContactRegistrationSequence;
import processkit.perception.ContactRegistrationSequence.ContactRegistrationStage;
import spatialkit.Quat;
import spatialkit.Transform3;
import spatialkit.Vec3;
import std.Int64;

class ContactRegistrationSequenceTests {
  static var checks = 0;
  static function check(ok:Bool, message:String):Void {
    checks++;
    if (!ok) throw message;
  }
  static function request(point:Vec3):ContactProbeRequest return new ContactProbeRequest(Transform3.from(point,
    Quat.identity()),
    new Vec3(0, 0, -1),
    0.1);
  static function observation(point:Vec3,
      sequence:Int,
      sensor:String = "probe/touch",
      frame:String = "tool/tcp",
      clock:String = "robot-clock",
      uncertainty:Float = 0.000001):ContactMeasurement {
    var timestamp = Int64.ofInt(sequence);
    return new ContactMeasurement(sensor,
      frame,
      "tool_contact",
      "arm/base",
      timestamp,
      timestamp,
      clock,
      timestamp,
      Int64.ofInt(0),
      point,
      uncertainty);
  }
  public static function run():Void {
    var points = [
      new Vec3(-0.1, -0.1, 0),
      new Vec3(0.1, -0.1, 0),
      new Vec3(0.1, 0.1, 0),
      new Vec3(-0.1, 0.02, 0.05),
      new Vec3(0.1, 0.02, 0.05),
      new Vec3(0.04, -0.04, 0.05)
    ];
    var planeNormals = [new Vec3(0, 0, 1), new Vec3(0, 1, 0), new Vec3(1, 0, 0)];
    var checkpoint = [0.03, -0.2];
    var checkpointStage = new ContactRegistrationStage(planeNormals[0], 0, [request(new Vec3())], checkpoint);
    checkpoint[0] = 0.04;
    var exposedCheckpoint:Array<Float> = checkpointStage.entryJoints
      ?? throw new Exception("Missing exposed checkpoint");
    exposedCheckpoint[0] = 0.05;
    var retainedCheckpoint = checkpointStage.entryJoints;
    check(retainedCheckpoint != null && retainedCheckpoint[0] == 0.03,
      "A selected stage protects its checked transition target from caller mutation");
    var nominal = Transform3.from(new Vec3(1.7, -0.2, 0.6), Quat.fromRollPitchYaw(0, 0, 0.7));
    var error = Transform3.from(new Vec3(0.012, -0.009, 0), Quat.fromRollPitchYaw(0, 0, 0.025));
    var actual = error.inverse().compose(nominal);
    var envelope = new ContactPoseEnvelope(nominal, new Vec3(0.02, 0.02, 0), new Vec3(0, 0, 0.04), 0.00001);
    check(envelope.containsWorkFrame(actual) && !envelope.containsWorkFrame(Transform3.from(new Vec3(0.03, 0, 0),
      Quat.identity()).inverse().compose(nominal)),
      "The retained pose envelope accepts an in-bound work placement and rejects a fitted pose outside it");
    var smallTilt = Transform3.from(new Vec3(), Quat.fromRollPitchYaw(0.000005, 0, 0));
    var noisyContacts:Array<PlaneContact> = [];
    var contactNormals = [
      planeNormals[0],
      planeNormals[0],
      planeNormals[0],
      planeNormals[1],
      planeNormals[1],
      planeNormals[2]
    ];
    for (i in 0...points.length) {
      noisyContacts.push(new PlaneContact(contactNormals[i],
        contactNormals[i].dot(points[i]),
        smallTilt.transformPointVec(points[i])));
    }
    var boundedEnvelope = new ContactPoseEnvelope(Transform3.identity(),
      new Vec3(0.01, 0.01, 0.01),
      new Vec3(),
      0.00001);
    boundedEnvelope.refine(noisyContacts);
    var noisyFit = ContactRegistration.fit(noisyContacts, Transform3.identity(), 0.00001, 0.02, 0.01);
    var boundedFit = boundedEnvelope.constrainWorkFrame(noisyFit.require());
    check(!boundedEnvelope.containsWorkFrame(noisyFit.estimate)
      && boundedFit != null
      && boundedEnvelope.containsWorkFrame(boundedFit)
      && boundedEnvelope.maximumPlaneResidual(boundedFit) <= 0.00001,
      "A fit just outside a zero-width authored tilt bound is clamped only when every noisy plane observation remains satisfied");
    var calls:Array<Int> = [];
    var sequence = new ContactRegistrationSequence(envelope, (count, normals, bounds) -> {
      calls.push(count);
      check(normals.length == 3 - count && bounds == envelope,
        "Selection receives prior independent normals and measured bounds");
      if (count < 3) {
        var unresolved = bounds.region(points[5],
          new Vec3(1, 0, 0),
          new Vec3(0, 1, 0),
          new Vec3(0, 0, 1),
          bounds.estimate());
        check(unresolved.normalTravel > 0.005,
          "Later stages retain unobserved displacement rather than a replaced zero prior");
      }
      var start = count == 3 ? 0 : count == 2 ? 3 : 5;
      var normal = planeNormals[3 - count];
      return new ContactRegistrationStage(normal,
        normal.dot(points[start]),
        [for (i in start...start + count) request(points[i])]);
    });
    var pending:Null<ContactProbeRequest> = sequence.start();
    var active = sequence.activeStage();
    check(active != null && active.probes.length == 3,
      "The sequence exposes the selected checked stage for CAD preflight and execution reporting");
    for (i in 0...points.length) {
      check(pending != null && sequence.result == null,
        "Every contact remains pending without publishing a work frame");
      pending = sequence.observeMeasurement(observation(actual.transformPointVec(points[i]), i + 1));
      if (i == 2) {
        check(pending == null && sequence.stageTransitionPending && sequence.activeStage() == null,
          "A completed plane pauses for its checked return before selecting the next plane");
        pending = sequence.selectNextStage();
        active = sequence.activeStage();
        check(active != null && active.probes.length == 2,
          "The next stage is selected after the first-plane transition");
      }
      if (i == 4) {
        check(pending == null && sequence.stageTransitionPending && sequence.activeStage() == null,
          "The second plane also pauses for its checked return");
        pending = sequence.selectNextStage();
        active = sequence.activeStage();
        check(active != null && active.probes.length == 1,
          "The final stage is selected after the second-plane transition");
      }
    }
    check(pending == null && sequence.result != null, "The sixth completed contact terminates the sequence");
    var measurementCopy = sequence.measurements;
    measurementCopy.pop();
    check(sequence.measurements.length == 6
      && sequence.measurements[0].unit == "m" && sequence.measurements[5].sequence == Int64.ofInt(6),
      "Accepted registration retains all typed observations");
    var fitted:processkit.perception.ContactRegistration.ContactRegistrationResult = sequence.result
      ?? throw new Exception("Missing fitted registration");
    check(fitted.accepted
      && fitted.rank == 6 && fitted.require().transformPointVec(new Vec3()).sub(actual.translation()).norm() < 1e-7,
      "Only the accepted full rigid fit publishes the recovered frame");
    check(calls.length == 3 && calls[0] == 3 && calls[1] == 2 && calls[2] == 1,
      "Stage selection follows the measured 3-2-1 sequence");
    var rejected = false;
    try sequence.start() catch (_:Exception) rejected = true;
    check(rejected, "Registration cannot reuse contacts at another parking pose");
    var invalid = new ContactRegistrationSequence(new ContactPoseEnvelope(Transform3.identity(),
      new Vec3(0.02, 0.02, 0.02), new Vec3(), 0.00001),
      (count, _, _) -> new ContactRegistrationStage(new Vec3(0, 0, 1), 0, [for (_ in 0...count) request(new Vec3())]));
    invalid.start();
    for (i in 1...4) invalid.observeMeasurement(observation(new Vec3(), i));
    rejected = false;
    try invalid.selectNextStage() catch (_:Exception) rejected = true;
    check(rejected && invalid.result == null, "Parallel later-stage planes fail without authorizing welding");
    var deficient = new ContactRegistrationSequence(new ContactPoseEnvelope(Transform3.identity(),
      new Vec3(0.02, 0.02, 0.02), new Vec3(0.01, 0.01, 0.01), 0.00001),
      (count, _, _) -> new ContactRegistrationStage(planeNormals[3 - count],
      0,
      [for (_ in 0...count) request(new Vec3())]));
    deficient.start();
    rejected = false;
    try {
      for (i in 1...4) deficient.observeMeasurement(observation(new Vec3(), i));
      deficient.selectNextStage();
      for (i in 4...6) deficient.observeMeasurement(observation(new Vec3(), i));
      deficient.selectNextStage();
      deficient.observeMeasurement(observation(new Vec3(), 6));
    } catch (_:Exception) rejected = true;
    check(rejected && deficient.result == null,
      "Independent planes alone cannot authorize a rank-deficient contact pattern");
    var inconsistent = new ContactRegistrationSequence(new ContactPoseEnvelope(Transform3.identity(),
      new Vec3(0.001, 0.001, 0.001), new Vec3(), 0.00001),
      (count, _, _) -> new ContactRegistrationStage(new Vec3(0, 0, 1), 0, [for (_ in 0...count) request(new Vec3())]));
    inconsistent.start();
    rejected = false;
    try for (i in 1...4) inconsistent.observeMeasurement(observation(new Vec3(0,
      0, 0.01), i)) catch (_:Exception) rejected = true;
    check(rejected && inconsistent.result == null,
      "Inconsistent measured contacts fail before selecting the next stage");
    var mixedSource = new ContactRegistrationSequence(new ContactPoseEnvelope(Transform3.identity(),
      new Vec3(0.02, 0.02, 0.02), new Vec3(), 0.00001),
      (count, _, _) -> new ContactRegistrationStage(new Vec3(0, 0, 1), 0, [for (_ in 0...count) request(new Vec3())]));
    mixedSource.start();
    mixedSource.observeMeasurement(observation(new Vec3(), 1));
    rejected = false;
    try mixedSource.observeMeasurement(observation(new Vec3(), 2, "another-probe")) catch (_:Exception) rejected = true;
    check(rejected && mixedSource.measurements.length == 1 && mixedSource.result == null,
      "A second sensor cannot be mixed into one accepted registration");
    var overBudget = new ContactRegistrationSequence(new ContactPoseEnvelope(Transform3.identity(),
      new Vec3(0.02, 0.02, 0.02), new Vec3(), 0.00001),
      (count, _, _) -> new ContactRegistrationStage(new Vec3(0, 0, 1), 0, [for (_ in 0...count) request(new Vec3())]));
    overBudget.start();
    rejected = false;
    try overBudget.observeMeasurement(observation(new Vec3(),
      1, "probe/touch", "tool/tcp", "robot-clock", 0.00002)) catch (_:Exception) rejected = true;
    check(rejected && overBudget.measurements.length == 0 && overBudget.result == null,
      "An observation outside the saved measurement-error budget cannot enter registration");
    limits();
    println('Contact registration sequence: $checks assertions passed');
  }

  /** Registers a chassis yawed by `yaw`, whose second-plane contacts read `noise` metres high and low. */
  static function registerYaw(yaw:Float, noise:Float):{sequence:ContactRegistrationSequence, actual:Transform3} {
    var points = [
      new Vec3(-0.1, -0.1, 0),
      new Vec3(0.1, -0.1, 0),
      new Vec3(0.1, 0.1, 0),
      new Vec3(-0.1, 0.02, 0.05),
      new Vec3(0.1, 0.02, 0.05),
      new Vec3(0.04, -0.04, 0.05)
    ];
    var normals = [new Vec3(0, 0, 1), new Vec3(0, 1, 0), new Vec3(1, 0, 0)];
    var noises = [0.0, 0.0, 0.0, noise, -noise, 0.0];
    var nominal = Transform3.from(new Vec3(1.7, -0.2, 0.6), Quat.fromRollPitchYaw(0, 0, 0.7));
    var error = Transform3.from(new Vec3(0.02, -0.02, 0), Quat.fromRollPitchYaw(0, 0, yaw));
    var actual = error.inverse().compose(nominal);
    var sequence = new ContactRegistrationSequence(new ContactPoseEnvelope(nominal,
      new Vec3(0.02, 0.02, 0),
      new Vec3(0, 0, 2 * Math.PI / 180),
      0.00001),
      (count, _, _) -> {
        var start = count == 3 ? 0 : count == 2 ? 3 : 5, normal = normals[3 - count];
        return new ContactRegistrationStage(normal,
          normal.dot(points[start]),
          [for (i in start...start + count) request(points[i])]);
      });
    sequence.start();
    for (i in 0...points.length) {
      var normal = normals[i < 3 ? 0 : i < 5 ? 1 : 2];
      sequence.observeMeasurement(observation(actual.transformPointVec(points[i].add(normal.scale(noises[i]))), i + 1));
      if (sequence.stageTransitionPending) sequence.selectNextStage();
    }
    return {sequence: sequence, actual: actual};
  }

  /** The authored chassis bounds decide acceptance, also where contact noise carries the free fit past them. */
  static function limits():Void {
    var bound = 2 * Math.PI / 180;
    for (yaw in [-bound, bound]) {
      for (noise in [-0.000008, 0.0, 0.000008]) {
        var registered = registerYaw(yaw, noise), result = registered.sequence.result;
        check(result != null && registered.sequence.envelope.containsWorkFrame(result.require()),
          "A chassis parked at its authored bound registers within that bound");
        check(result != null && result.require().translation().sub(registered.actual.translation()).norm() < 0.0002,
          "A registration at the authored bound recovers the parked pose");
      }
    }
    for (yaw in [-bound - 0.0005, bound + 0.0005]) {
      var refused = false;
      try registerYaw(yaw, 0.0) catch (_:Exception) refused = true;
      check(refused, "A chassis parked past its authored bound is refused");
    }
  }
}
