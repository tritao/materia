/** Live feedback for one exact-stop electric joint edge. Distances are millimetres. */
typedef TendingElectricEdgeFeedback = {
  var joints:Array<Float>;
  var arrived:Bool;
  var contacts:Array<String>;
  var travelMm:Float;
  var penetrationMm:Float;
  @:optional var forceN:Float;
  @:optional var speedMmPerSecond:Float;
}

/** What a guarded edge's supervisor enforces. */
typedef TendingContactPolicy = {
  var expectedContacts:Array<String>;
  var approach:{maxTravelMm:Float, requireContactAtArrival:Null<Bool>};
  var withdrawal:{maxTravelMm:Float};
  var timeoutSeconds:Float;
  var forceLimitN:Null<Float>;
  var speedLimitMmPerSecond:Null<Float>;
}

/** One exact-stop joint edge to execute. */
typedef TendingElectricEdge = {
  var kind:String;
  var from:Array<Float>;
  var to:Array<Float>;
  var contactPolicy:Null<TendingContactPolicy>;
  var separating:Bool;
}

/** Host supplies measured feedback and owns physical motion; it must retain the gripper on stop. */
interface TendingElectricEdgeDriver {
  public function joints():Array<Float>;
  public function start(target:Array<Float>):Void;
  public function feedback():TendingElectricEdgeFeedback;
  public function stopAndHold():Void;
}

/** Tick-driven route executor. No synthesized contact feedback and no automatic recovery. */
class TendingElectricEdgeExecutor {
  final edges:Array<TendingElectricEdge>;
  final driver:TendingElectricEdgeDriver;
  final jointTolerance:Float;
  final beforeEdge:Null<TendingElectricEdge->Void>;
  var index = 0;
  var started = false;
  var elapsed = 0.0;
  var guardedTravel = 0.0;
  var guard:Null<TendingGuardedAction> = null;
  public var stopped(default, null) = false;
  public var complete(default, null) = false;
  public var failure(default, null):Null<String> = null;
  public function edgeIndex():Int return index;
  public function new(edges:Array<TendingElectricEdge>,
      driver:TendingElectricEdgeDriver,
      jointTolerance:Float = 1e-8,
      ?beforeEdge:TendingElectricEdge->Void) {
    if (edges.length == 0 || driver == null) throw "Electric executor needs edges and feedback driver";
    if (!Math.isFinite(jointTolerance) || jointTolerance <= 0) throw "Invalid joint observation tolerance";
    this.edges = edges;
    this.driver = driver;
    this.jointTolerance = jointTolerance;
    this.beforeEdge = beforeEdge;
  }
  function stop(reason:String):Void {
    stopped = true;
    failure = reason;
    driver.stopAndHold();
  }
  public function tick(dt:Float):Void {
    if (stopped || complete) return;
    if (!Math.isFinite(dt) || dt <= 0) {
      stop("Invalid runtime timestep");
      return;
    }
    try {
      var edge = edges[index];
      if (!started) {
        if (!TendingElectricRuntimeProfile.same(driver.joints(), edge.from, jointTolerance)) {
          stop("Route entry differs from measured joints");
          return;
        }
        if (edge.kind != "jointEdge" && edge.kind != "guardedJointEdge") {
          stop("Unknown electric edge kind");
          return;
        }
        if (edge.kind == "guardedJointEdge" && guard == null) {
          var policy = edge.contactPolicy;
          if (policy == null) throw "Guarded electric edge has no contact policy";
          guardedTravel = 0;
          guard = new TendingGuardedAction(policy.expectedContacts,
            edge.separating ? policy.withdrawal.maxTravelMm : policy.approach.maxTravelMm,
            policy.timeoutSeconds,
            policy.forceLimitN,
            policy.speedLimitMmPerSecond,
            policy.approach.requireContactAtArrival != false);
        }
        if (beforeEdge != null) beforeEdge(edge);
        driver.start(edge.to);
        started = true;
        elapsed = 0;
      }
      elapsed += dt;
      var observed = driver.feedback();
      if (elapsed > 90) {
        stop("Electric edge timeout");
        return;
      }
      if (observed == null || !TendingElectricRuntimeProfile.same(observed.joints,
        observed.joints) || observed.contacts == null || !Math.isFinite(observed.penetrationMm)
        || observed.penetrationMm < 0 || !Math.isFinite(observed.travelMm) || observed.travelMm < 0) {
        stop("Invalid runtime feedback");
        return;
      }
      if (guard != null) {
        var active:TendingGuardedAction = cast guard;
        var lastGuard = index + 1 == edges.length || edges[index + 1].kind != "guardedJointEdge";
        active.observe(dt,
          guardedTravel + observed.travelMm,
          observed.contacts,
          observed.penetrationMm,
          observed.arrived && lastGuard,
          edge.separating,
          observed.forceN,
          observed.speedMmPerSecond);
        if (active.stopped) {
          stop('${active.failure}'
            + "; contacts=" + observed.contacts.join(", ") + "; penetrationMm=" + observed.penetrationMm);
          return;
        }
      } else if (observed.contacts.length > 0 || observed.penetrationMm > 0) {
        stop("Unexpected free-space contact: "
          + observed.contacts.join(", ") + "; penetrationMm=" + observed.penetrationMm);
        return;
      }
      if (observed.arrived) {
        if (!TendingElectricRuntimeProfile.same(observed.joints, edge.to, jointTolerance)) {
          stop("Arrival joint mismatch");
          return;
        }
        if (guard != null) {
          var active:TendingGuardedAction = cast guard;
          var lastGuard = index + 1 == edges.length || edges[index + 1].kind != "guardedJointEdge";
          if (lastGuard && !active.complete) {
            stop("Guard did not complete");
            return;
          }
          guardedTravel += observed.travelMm;
          if (lastGuard) guard = null;
        }
        index++;
        started = false;
        if (index == edges.length) complete = true;
      }
    } catch (error:Exception) stop("Runtime feedback/driver failure: " + '$error');
  }
}
