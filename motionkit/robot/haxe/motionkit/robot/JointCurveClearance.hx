package motionkit.robot;

import motionkit.planner.JointPathClearanceProof;
import motionkit.planner.JointPathPolynomial;
import motionkit.planner.JointPathSamples;
import robotkit.manipulation.ClearanceViolation;
import robotkit.manipulation.ClearanceWorld;
import spatialkit.Transform3;

/** Continuous quintic-path certificate, with hull displacement reserved for
 * native lowering. Bernstein subdivision bounds every configuration between
 * samples; it never treats a sampled chord sweep as a continuous proof. */
class JointCurveClearance implements JointPathClearanceProof {
  public final world:ClearanceWorld;
  public final contact:Bool;
  public final policy:Null<Transform3->Bool>;
  final guard:Null<(Transform3, Float) -> Bool>;
  final tolerance:Array<Float>;
  final snapshot:JointPathSamples;
  final envelope:kinematicskit.ClearanceMotionEnvelope;
  final loweringDelta:Array<Float>;
  var checked:Bool = false;
  public var queries(default, null):Int = 0;
  public var maximumDelta(default, null):Float = 0.0;
  public var failedSpan(default, null):Int = -1;
  public var failure(default, null):Null<ClearanceViolation> = null;
  public function new(world:ClearanceWorld,
      path:JointPathSamples,
      tolerance:Array<Float>,
      contact:Bool,
      ?policy:Transform3->Bool,
      ?guard:(Transform3, Float) -> Bool) {
    if (world == null || path == null
      || tolerance == null || tolerance.length != path.jointCount || tolerance.filter(value -> !Math.isFinite(value)
      || value <= 0).length != 0) throw "Curve clearance requires a world and finite positive lowering tolerance";
    if (policy != null && guard == null) throw "Contact permission requires a conservative neighborhood guard";
    this.world = world;
    this.tolerance = tolerance.copy();
    this.contact = contact;
    this.policy = policy;
    this.guard = guard;
    snapshot = new JointPathSamples(path.s, path.q, path.qPrime, path.qDoublePrime, path.qDoublePrimeBefore);
    var lower = path.q[0].copy(), upper = lower.copy();
    for (span in 0...snapshot.s.length - 1) {
      var controls = JointPathPolynomial.bernstein(JointPathPolynomial.coefficients(snapshot, span));
      for (j in 0...lower.length) for (v in controls[j]) {
        lower[j] = Math.min(lower[j], v);
        upper[j] = Math.max(upper[j], v);
      }
    }
    for (j in 0...lower.length) {
      lower[j] -= 1.01 * tolerance[j];
      upper[j] += 1.01 * tolerance[j];
    }
    envelope = world.motionEnvelope(lower, upper);
    loweringDelta = envelope.bounds([for (value in tolerance) 1.01 * value]);
  }
  public function samePolicy(world:ClearanceWorld,
      contact:Bool,
      policy:Null<Transform3->Bool>,
      guard:Null<(Transform3, Float) -> Bool>):Bool return this.world == world
    && this.contact == contact
    && (this.policy == null ? policy == null : policy != null && Reflect.compareMethods(this.policy,
    policy)) && (this.guard == null ? guard == null : guard != null && Reflect.compareMethods(this.guard,
    guard));
  public function covers(path:JointPathSamples, tolerance:Array<Float>):Bool {
    if (!checked || failedSpan >= 0 || tolerance == null || tolerance.length != this.tolerance.length
      || path.s.length != snapshot.s.length || path.jointCount != snapshot.jointCount) return false;
    for (joint in 0...tolerance.length) if (!Math.isFinite(tolerance[joint])
      || tolerance[joint] <= 0 || tolerance[joint] > this.tolerance[joint]) return false;
    // Re-aligned distance grids may change Hermite coefficients slightly.
    // Compare polynomial ranges, not an arbitrary tolerance on the grid.
    for (span in 0...path.s.length - 1) {
      if (!Math.isFinite(path.s[span])
        || !Math.isFinite(path.s[span + 1]) || path.s[span + 1] <= path.s[span]) return false;
      var a = JointPathPolynomial.coefficients(snapshot, span), b = JointPathPolynomial.coefficients(path, span);
      for (j in 0...a.length) {
        var error = 0.0;
        for (k in 0...6) error += Math.abs(a[j][k] - b[j][k]);
        if (!Math.isFinite(error) || error > this.tolerance[j] * 0.01) return false;
      }
    }
    return true;
  }
  public function check():Bool {
    for (span in 0...snapshot.s.length - 1) {
      var control = JointPathPolynomial.bernstein(JointPathPolynomial.coefficients(snapshot, span));
      if (!piece(control, 0)) {
        failedSpan = span;
        return false;
      }
    }
    checked = true;
    return true;
  }
  /** Phase-gate audit: compare actual lowered motion with the authored quintic
   * at distances from the native time law, and measure hull displacement. */
  public function auditTrajectory(path:JointPathSamples,
      trajectory:motionkit.trajectory.Trajectory,
      distances:Array<Float>):Void {
    if (!covers(path, tolerance)
      || distances.length < 2) throw "Lowering audit requires the certified curve and exact time-law distances";
    var span = 0, worstError = 0.0, worstRatio = 0.0, samples = 0;
    // The compiler's map is at controller resolution; use a bounded 100 ms
    // audit cadence plus both ends. The continuous proof remains analytical.
    var stride = Std.int(Math.max(1, Math.floor(0.1 * (distances.length - 1) / trajectory.durationSeconds())));
    var indices = [for (i in 0...distances.length) if (i % stride == 0 || i == distances.length - 1) i];
    for (i in indices) {
      var distance = distances[i];
      while (span < path.s.length - 2 && distance > path.s[span + 1]) span++;
      var q = JointPathPolynomial.at(JointPathPolynomial.coefficients(path, span),
        (distance - path.s[span]) / (path.s[span + 1] - path.s[span]));
      var actual = trajectory.evaluate(trajectory.durationSeconds() * i / (distances.length - 1)).positions;
      for (j in 0...q.length) {
        var error = Math.abs(q[j] - actual[j]);
        worstError = Math.max(worstError, error);
        if (error > 1.01
          * tolerance[j] + 1e-10) throw 'Lowered joint $j exceeds certified error: $error > ${1.01*tolerance[j]}';
      }
      worstRatio = Math.max(worstRatio,
        world.auditDisplacement(q, actual, [for (value in tolerance) 1.01 * value], envelope));
      samples++;
    }
    Sys.println("PROCESS_PATH_CLEARANCE_AUDIT "
      + std.json.Json.print(std.json.JsonValue.Object(std.json.JsonObject.of([
        new std.json.JsonField("samples", std.json.JsonValue.Integer(std.Int64.ofInt(samples))),
        new std.json.JsonField("maximumJointError", std.json.JsonValue.Number(worstError)),
        new std.json.JsonField("maximumHullBoundRatio", std.json.JsonValue.Number(worstRatio)),
        new std.json.JsonField("loweringTolerance",
          std.json.JsonValue.List([for (t in tolerance) std.json.JsonValue.Number(t)]))
      ]))));
  }
  function piece(control:Array<Array<Float>>, depth:Int):Bool {
    var predicate:(Transform3, Float) -> Bool = cast guard;
    var halves = JointPathPolynomial.split(control), q = [for (row in halves[0]) row[5]];
    var errors = [for (j in 0...q.length) {
      var e = 0.0;
      for (v in control[j]) e = Math.max(e, Math.abs(v - q[j]));
      e + 1.01 * tolerance[j];
    }];
    var delta = envelope.bounds(errors);
    var contactHere = contact;
    if (policy != null) {
      var tcp = world.group().tcpPose(q);
      contactHere = predicate(new Transform3(tcp.translation.x,
        tcp.translation.y,
        tcp.translation.z,
        tcp.rotation.x,
        tcp.rotation.y,
        tcp.rotation.z,
        tcp.rotation.w),
        envelope.tcp(errors));
    }
    queries++;
    var found = world.violation(q, contactHere, null, delta);
    if (found == null) {
      for (v in loweringDelta) maximumDelta = Math.max(maximumDelta, v);
      return true;
    }
    if (depth >= 20) {
      failure = found;
      return false;
    }
    // Subdivision alone proves or rejects the piece. An extra midpoint
    // query under only the lowering margin cannot certify its neighborhood.
    return piece(halves[0], depth + 1) && piece(halves[1], depth + 1);
  }
}
