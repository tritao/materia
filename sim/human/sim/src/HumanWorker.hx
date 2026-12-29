package materia.human.sim;

import NativeKitSim;
import materia.human.HumanBody;
import materia.human.HumanBodyProxy;
import materia.human.HumanCharacter;
import materia.human.HumanLimb;
import materia.human.action.ApproachFor;
import materia.human.action.HumanAction;
import materia.human.action.Pick;
import materia.human.action.Place;
import materia.human.action.ReleaseLimb;
import materia.human.action.Wait;
import materia.human.action.WalkTo;
import materia.human.job.HumanJob;
import materia.human.job.HumanJobBuildResult;
import materia.human.job.HumanJobBuilder;
import materia.human.job.HumanJobSpec;
import materia.human.job.HumanJobTargets;
import materia.spatial.Transform3;
import nativekit.sim.MotionType;
import nativekit.sim.SimActor;
import nativekit.sim.SimObject;
import nativekit.sim.SimSession;
import nativekit.sim.SimShape;

/** A job-driven animated worker and its physical capsule actor. */
class HumanWorker implements std.Disposable {
  /** The tick about to run completes one step ahead of the session clock. */
  static inline final LEAD_TICKS:Int = 1;
  /** Pin a part where it rests: a reach toward it has started, or the hand has just opened on it. */
  static inline final PIN:Int = 0;
  /** Move the part to the hand, at the hand's grip-time pose. */
  static inline final HOLD:Int = 1;
  /** Let a pinned part go, once the hands are clear of it. */
  static inline final FREE:Int = 2;
  /** Re-hold a part at a new offset from the same hand (its carrier field is the offset). */
  static inline final REHOLD:Int = 3;
  /** How fast a Place turns a tilted part upright in the hand, in rad/s. */
  static inline final LEVEL_RATE:Float = 1.5;
  /** Where the stabiliser that pins parts during a reach sits, out of the way. */
  static final STABILISER_POSE = Transform3(0.0, 0.0, -10.0);
  public final body:HumanBody;
  public final actor:HumanActor;
  public final zones:Array<HumanZone> = [];
  public var onTick:Null<(HumanWorker, HumanWorkerSignals) -> Void>;
  /** Farthest an object's origin may be from the hand's grip point when a hold starts, in metres. */
  public var maxHoldDistance:Float = 0.15;
  /**
   * A fixed, tiny body that pins a part exactly where it is while the hand
   * works on it: from the start of a Pick's reach until the hand closes, and
   * from the moment a Place opens the hand until the hand has withdrawn. The
   * hand's collision capsule covers the fingers coarsely and overlaps the part
   * at those moments; it would otherwise knock or fling it.
   */
  final stabiliser:SimActor;
  final twoHandCarrier:SimActor;
  @:borrowed var pinned:Array<SimObject> = [];
  /** The Place whose part stays pinned until the action ends. */
  var placing:Null<{action:HumanAction, object:SimObject, hand:HumanLimb, both:Bool}> = null;
  /** Placed parts that stay pinned until the hands are back on their animation and clear of them. */
  var releasing:Array<{object:SimObject, hand:HumanLimb, both:Bool}> = [];
  /** Parts in a hand, with their offset from the hand capsule. */
  var held:Array<{object:SimObject, hand:HumanLimb, both:Bool, offset:Transform3}> = [];
  var job:Null<HumanJob>;
  var actionSteps:Array<Int> = [];
  var loopSpec:Null<HumanJobSpec>;
  var loopTargets:Null<HumanJobTargets>;
  @:borrowed var loopObjects:Null<Map<String, SimObject>>;
  /** The document job last started with runSpec, which reset() starts again. */
  var jobSpec:Null<HumanJobSpec>;
  final startX:Float;
  final startY:Float;
  final startHeading:Float;
  var bindings:Array<{action:HumanAction, object:SimObject, hand:HumanLimb, both:Bool, grasp:Array<Float>}> = [];
  var lastPick:Null<Pick> = null;
  var lastPlace:Null<Place> = null;
  var links:Array<{id:String, pose:() -> Transform3, radius:Float}> = [];
  /**
   * What one tick's pin, hold, free and re-hold decisions do. The decisions are
   * all made first and carried out together at the end of the tick, so none of
   * them sees the effect of another; empty between ticks.
   */
  final tickEvents:Array<{
    object:SimObject,
    hand:HumanLimb,
    both:Bool,
    kind:Int,
    carrier:Null<Transform3>,
    touch:Null<Array<Float>>
  }> = [];
  var lastAction:Null<HumanAction> = null;
  var lastGrip:Bool = false;
  var animationTime:Float = 0.0;
  var observer:Int;
  var disposed:Bool = false;

  public function new(public final session:SimSession, character:HumanCharacter, proxy:HumanBodyProxy,
      startPose:Transform3) {
    body = HumanBody(character);
    startX = startPose.x;
    startY = startPose.y;
    startHeading = Math.atan2(2 * (startPose.qw * startPose.qz + startPose.qx * startPose.qy),
      1 - 2 * (startPose.qy * startPose.qy + startPose.qz * startPose.qz));
    body.walker.place(startX, startY, startHeading);
    body.advance(0.0);
    actor = HumanActor(session, proxy, character.pose, body.rootTransform());
    stabiliser = session.createActor([SimShape.sphere(0.001)], [STABILISER_POSE]);
    twoHandCarrier = session.createActor([SimShape.sphere(0.001)], [STABILISER_POSE]);
    observer = session.addStepObserver(publishSignals);
  }

  /** Associates a Pick with a dynamic object and its world grasp point. */
  public function bindPick(action:Pick, object:SimObject, graspPoint:Array<Float>,
      hand:HumanLimb = ArmR):Void bind(action,
    object,
    graspPoint,
    hand,
    false);

  public function bindBothPick(action:Pick, object:SimObject, graspPoint:Array<Float>):Void bind(action,
    object,
    graspPoint,
    ArmL,
    true);

  /** Associates a Place with the object to release at its world target. */
  public function bindPlace(action:Place, object:SimObject, graspPoint:Array<Float>,
      hand:HumanLimb = ArmR):Void bind(action,
    object,
    graspPoint,
    hand,
    false);

  public function bindBothPlace(action:Place, object:SimObject, graspPoint:Array<Float>):Void bind(action,
    object,
    graspPoint,
    ArmL,
    true);

  function bind(action:HumanAction, object:SimObject, graspPoint:Array<Float>, hand:HumanLimb, both:Bool):Void {
    if (graspPoint.length < 3 || (hand != ArmL && hand != ArmR)) throw "A binding needs a grasp point and hand";
    if (action is Pick) lastPick = action;
    if (action is Place) lastPlace = action;
    bindings.push({action: action, object: object, hand: hand, both: both, grasp: graspPoint.copy()});
  }

  public function pickError():Null<Float> return lastPick?.pickError;
  public function placementError():Null<Float> return lastPlace?.placementError;

  public function run(job:HumanJob):Void {
    if (disposed) throw "Worker is disposed";
    if (this.job != null && !this.job.isDone()) throw "Worker already has a running job";
    job.bind(body);
    this.job = job;
    loopSpec = null;
    jobSpec = null;
    lastAction = null;
    lastGrip = false;
  }

  /** Resolves a document job and binds its dynamic parts to the session. */
  public function runSpec(spec:HumanJobSpec, targets:HumanJobTargets, objectsById:Map<String, SimObject>):Void {
    if (this.job != null && !this.job.isDone()) throw "Worker already has a running job";
    bindings = [];
    lastPick = null;
    lastPlace = null;
    loopTargets = targets;
    loopObjects = objectsById;
    var built:HumanJobBuildResult;
    try built = HumanJobBuilder.build(spec, targets, body) catch (error:Exception) {
      final failed = HumanJob(body).add(Wait(1.0));
      run(failed);
      failed.abort('Cannot resolve job targets: $error');
      return;
    }
    final seen:Array<HumanAction> = [];
    actionSteps = built.actionSteps;
    var failure:Null<String> = null;
    for (hold in built.holds) {
      if (seen.contains(hold.action)) continue;
      seen.push(hold.action);
      var both = false;
      for (other in built.holds) {
        if (other.action == hold.action && other.hand != hold.hand) both = true;
      }
      final object = objectsById.get(hold.objectId);
      if (object == null || object.motion != Dynamic) {
        failure = 'Job object "${hold.objectId}" is missing or not a dynamic SimObject';
        break;
      }
      if ((hold.action is Pick)) {
        if (both) bindBothPick(hold.action, object, hold.grasp);
        else bindPick(hold.action, object, hold.grasp, hold.hand);
      } else if (hold.action is Place) {
        if (both) bindBothPlace(hold.action, object, hold.grasp);
        else bindPlace(hold.action, object, hold.grasp, hold.hand);
      } else {
        throw Exception("Unsupported human hold action");
      }
    }
    run(built.job);
    if (failure != null) built.job.abort(failure);
    loopSpec = spec.loop && failure == null ? spec : null;
    jobSpec = spec;
  }

  /**
   * Returns the worker to where its session starts. The session's own reset has
   * already put its objects, actors and stabilisers back; this restores what
   * lives beside the session: the body at its start pose with nothing reaching,
   * carried or held, every hold and pin forgotten, and a document job started
   * again from its first step. A job given to run() cannot be rewound, so that
   * worker stands idle at its start pose.
   */
  public function reset():Void {
    if (disposed) throw "Worker is disposed";
    pinned = [];
    releasing = [];
    held = [];
    placing = null;
    bindings = [];
    lastPick = null;
    lastPlace = null;
    actionSteps = [];
    lastAction = null;
    lastGrip = false;
    animationTime = 0.0;
    body.reset(startX, startY, startHeading);
    job = null;
    final spec = jobSpec;
    final targets = loopTargets;
    final objects = loopObjects;
    if (spec != null && targets != null && objects != null) runSpec(spec, targets, objects);
  }

  public function currentJobDone():Bool return job != null && job.isDone();

  public function currentJobFailure():Null<String> return job?.failure();

  /**
   * The most any approach in the current job fell short of standing clear of its surface, in metres: above
   * zero where the reach needs a crouch the body does not do. See `ApproachFor.shortfall`.
   */
  public function approachShortfall():Float {
    var worst = 0.0;
    if (job != null) {
      for (action in job.orderedActions()) {
        final approach = action as? ApproachFor;
        if (approach != null) {
          worst = Math.max(worst, approach.shortfall);
        }
      }
    }
    return worst;
  }

  /** What the job is doing now, in a word, for reports: the running action's kind, or "idle". */
  public function currentActionLabel():String {
    final action = job?.currentAction();
    if (action == null) return "idle";
    if ((action is ApproachFor)) return "approach";
    if ((action is Pick)) return "pick";
    if ((action is Place)) return "place";
    if ((action is WalkTo)) return "walk";
    if ((action is ReleaseLimb)) return "release";
    if ((action is Wait)) return "wait";
    return "action";
  }

  /** Zero-based document step currently running, or null for an empty or finished job. */
  public function currentStep():Null<Int> {
    final activeJob = job;
    if (activeJob == null || activeJob.isDone()) return null;
    final index = activeJob.currentIndex();
    return index < actionSteps.length ? actionSteps[index] : null;
  }

  public function addZone(zone:HumanZone):Void zones.push(zone);

  /** A robot link's collision bound is approximated by a sphere around its body origin. */
  public function addRobotLink(id:String, link:nksim_body, radius:Float):Void {
    addRobotLinkPose(id, () -> {
      final frame = session.capture();
      final pose = frame.bodyState(link).pose;
      frame.dispose();
      return pose;
    }, radius);
  }

  /** Samples a robot runtime link's collision center after each physics tick. */
  public function addRobotLinkPose(id:String, pose:() -> Transform3, radius:Float):Void {
    if (radius < 0.0) throw "Robot link radius must be non-negative";
    links.push({id: id, pose: pose, radius: radius});
  }

  /**
   * Call once before every tick of the session, however the session is driven
   * (`SimSession.stepPaced` from the owner's loop, or `step`). The job and the
   * actor pose run one tick ahead: the pose for the tick about to complete, and
   * the pin, hold and release events that belong to it, land before it runs.
   */
  public function advance():Void {
    if (disposed) throw "Worker is disposed";
    var activeJob = job;
    if (loopSpec != null && activeJob != null && activeJob.isDone()) {
      if (activeJob.failure() != null) {
        loopSpec = null;
      }
      else {
        final spec = loopSpec;
        final targets = loopTargets;
        final objects = loopObjects;
        if (spec != null && targets != null && objects != null) runSpec(spec, targets, objects);
      }
    }
    final now = session.simulationTime();
    final dt = session.fixedTimestep();
    // A failed or cancelled job leaves nothing pinned in mid-reach.
    // A job stopped early (failed or cancelled) still has a current action.
    activeJob = job;
    if (activeJob != null && activeJob.isDone() && activeJob.currentAction() != null && pinned.length > 0) {
      for (object in pinned) session.releaseObject(object);
      pinned = [];
      releasing = [];
    }
    final target = now + LEAD_TICKS * dt;
    if (target + 1e-9 < animationTime) animationTime = now;
    final elapsed = Math.max(0.0, target - animationTime);
    if (elapsed > 1e-9) {
      if (job != null) job.advance(elapsed);
      else body.advance(elapsed);
      animationTime = target;
      actor.pushPose(target, body.character.pose, body.rootTransform());
      final current = job?.currentAction();
      var carryWithBoth = false;
      for (entry in held) {
        if (entry.both) carryWithBoth = true;
      }
      if (((current is Pick) && current.hands.length == 2) || ((current is Place)
        && current.hands.length == 2)) {
        carryWithBoth = true;
      }
      twoHandCarrier.pushKeyframe(target, [carryWithBoth ? twoHandPose() : STABILISER_POSE]);
      final placed = placing;
      if (placed != null && placed.action != current) {
        releasing.push({object: placed.object, hand: placed.hand, both: placed.both});
        placing = null;
      }
      for (waiting in releasing.copy()) {
        if (armsReleased(waiting) && handsClear(waiting.object)) {
          tickEvents.push({
            object: waiting.object,
            hand: waiting.hand,
            both: waiting.both,
            kind: FREE,
            carrier: null,
            touch: null
          });
          releasing.remove(waiting);
        }
      }
      for (binding in bindings) {
        if (binding.action == current) {
          final grip = if (current is Pick) current.grip else if (current is Place) current.grip else false;
          if (current != lastAction) {
            lastGrip = (current is Place);
            if ((current is Pick)) {
              tickEvents.push({
                object: binding.object,
                hand: binding.hand,
                both: binding.both,
                kind: PIN,
                carrier: null,
                touch: null
              });
            }
          }
          // The session carries a held object on the hand capsule's pose at
          // the event time, which is the animation pose right now.
          if (grip != lastGrip) {
            tickEvents.push({
              object: binding.object,
              hand: binding.hand,
              both: binding.both,
              kind: grip ? HOLD : PIN,
              carrier: if (grip)(if (binding.both) twoHandPose() else handPlacement(binding.hand)) else null,
              touch: grip ? body.gripPoint(binding.hand) : null
            });
            if (!grip) {
              placing = {
                action: binding.action,
                object: binding.object,
                hand: binding.hand,
                both: binding.both
              };
            }
          }
          lastGrip = grip;
          lastAction = current;
          if (grip && (current is Place)) level(binding.object, elapsed);
        }
      }
      applyTickEvents();
    }
  }

  /**
   * Turns a held part toward upright (keeping its heading) about its own
   * centre, at LEVEL_RATE, while a Place lowers it: the hand rolls during a
   * carry, and a part set down tilted would tip over on release.
   */
  function level(object:SimObject, seconds:Float):Void {
    for (index in 0...held.length) {
      final entry = held[index];
      if (entry.object != object) continue;
      final hand = entry.both ? twoHandPose() : handPlacement(entry.hand);
      final carrier = [hand.qx, hand.qy, hand.qz, hand.qw];
      final offset = [entry.offset.qx, entry.offset.qy, entry.offset.qz, entry.offset.qw];
      final world = multiply(carrier, offset);
      final yaw = Math.atan2(2 * (world[3] * world[2] + world[0] * world[1]),
        1 - 2 * (world[1] * world[1] + world[2] * world[2]));
      var upright = [0.0, 0.0, Math.sin(yaw * 0.5), Math.cos(yaw * 0.5)];
      var dot = world[0] * upright[0] + world[1] * upright[1] + world[2] * upright[2] + world[3] * upright[3];
      if (dot < 0.0) {
        upright = [for (value in upright) -value];
        dot = -dot;
      }
      final angle = 2 * Math.acos(Math.min(1.0, dot));
      if (angle < 1e-4) return;
      final t = Math.min(1.0, LEVEL_RATE * seconds / angle);
      final turned = [for (axis in 0...4) world[axis] + (upright[axis] - world[axis]) * t];
      final length = Math.sqrt(turned[0]
        * turned[0] + turned[1] * turned[1] + turned[2] * turned[2] + turned[3] * turned[3]);
      final next = multiply([-carrier[0], -carrier[1], -carrier[2], carrier[3]],
        [for (value in turned) value / length]);
      final nextOffset = Transform3(entry.offset.x, entry.offset.y, entry.offset.z, next[0], next[1], next[2],
        next[3]);
      held[index] = {object: entry.object, hand: entry.hand, both: entry.both, offset: nextOffset};
      tickEvents.push({
        object: object,
        hand: entry.hand,
        both: entry.both,
        kind: REHOLD,
        carrier: nextOffset,
        touch: null
      });
      return;
    }
  }

  static function multiply(a:Array<Float>, b:Array<Float>):Array<Float> return [
    a[3] * b[0] + a[0] * b[3] + a[1] * b[2] - a[2] * b[1],
    a[3] * b[1] - a[0] * b[2] + a[1] * b[3] + a[2] * b[0],
    a[3] * b[2] + a[0] * b[1] - a[1] * b[0] + a[2] * b[3],
    a[3] * b[3] - a[0] * b[0] - a[1] * b[1] - a[2] * b[2]
  ];

  function forgetHeld(object:SimObject):Void for (entry in held.copy()) if (entry.object == object) held.remove(entry);

  /** Carries out the tick's events in the order they were decided, then empties the list. */
  function applyTickEvents():Void {
    final events = tickEvents;
    for (eventIndex in 0...events.length) {
      final event = events[eventIndex];
      if (event.kind == PIN) {
        final frame = session.capture();
        final objectPose = frame.objectPose(event.object);
        frame.dispose();
        session.holdObject(event.object, stabiliser.partBody(0), relative(STABILISER_POSE, objectPose));
        if (!pinned.contains(event.object)) pinned.push(event.object);
        body.setHeldPoint(event.hand, null);
        if (event.both) body.setHeldPoint(ArmR, null);
        forgetHeld(event.object);
      } else if (event.kind == REHOLD) {
        final offset = event.carrier;
        if (offset != null) {
          session.holdObject(event.object,
            event.both ? twoHandCarrier.partBody(0) : handBody(event.hand),
            offset);
        }
      } else if (event.kind == HOLD) {
        final index = handIndex(event.hand);
        final carrierPose = event.carrier;
        if (carrierPose == null) throw "A hold needs the hand's pose at its grip time";
        final frame = session.capture();
        final objectPose = frame.objectPose(event.object);
        frame.dispose();
        final offset = relative(carrierPose, objectPose);
        final touch = event.touch;
        if (touch == null) throw "A hold needs the hand's grip point at its grip time";
        final reach = Math.sqrt(Math.pow(objectPose.x - touch[0], 2) + Math.pow(objectPose.y - touch[1],
          2) + Math.pow(objectPose.z - touch[2],
          2));
        if (reach > maxHoldDistance) {
          job?.abort('the object is $reach m from the hand, beyond the $maxHoldDistance m hold limit');
          events.truncate(0);
          return;
        }
        if (event.both) {
          final right = body.gripPoint(ArmR);
          final rightReach = Math.sqrt(Math.pow(objectPose.x - right[0],
            2) + Math.pow(objectPose.y - right[1], 2) + Math.pow(objectPose.z - right[2],
            2));
          if (rightReach > maxHoldDistance) {
            job?.abort('the object is $rightReach m from the right hand');
            events.truncate(0);
            return;
          }
        }
        // Holding again moves the part from the stabiliser to the hand.
        session.holdObject(event.object, event.both ? twoHandCarrier.partBody(0) : actor.actor.partBody(index), offset);
        pinned.remove(event.object);
        forgetHeld(event.object);
        held.push({object: event.object, hand: event.hand, both: event.both, offset: offset});
        final hand = event.hand;
        final both = event.both;
        body.setHeldPoint(hand, () -> {
          final carrier = both ? twoHandPose() : handPlacement(hand);
          final point = rotate(carrier, offset.x, offset.y, offset.z);
          final root = body.rootTransform();
          final side = both ? 0.08 : 0.0;
          return [carrier.x + point[0] + root[4] * side, carrier.y + point[1] + root[5] * side, carrier.z + point[2]];
        });
        if (event.both) {
          body.setHeldPoint(ArmR, () -> {
            final carrier = twoHandPose();
            final point = rotate(carrier, offset.x, offset.y, offset.z);
            final root = body.rootTransform();
            return [carrier.x + point[0] - root[4] * 0.08, carrier.y + point[1] - root[5] * 0.08, carrier.z + point[2]];
          });
        }
      } else if (pinned.remove(event.object)) {
        session.releaseObject(event.object);
      }
    }
    events.truncate(0);
  }

  /**
   * True once the hands that placed a part are back on their animation, or the job has ended. While
   * a hand is still held out by IK, the retreat is under way and the arm's pose can still swing
   * back toward the part, so a part freed on one moment of clearance could be knocked off a table.
   */
  function armsReleased(waiting:{object:SimObject, hand:HumanLimb, both:Bool}):Bool {
    if (job == null || job.isDone()) return true;
    for (hand in waiting.both ? [ArmL, ArmR] : [waiting.hand]) {
      if (body.reachWeight(hand) > 0.0) return false;
    }
    return true;
  }

  /**
   * True when no hand or forearm capsule, at the current animation pose, comes
   * within the object's bounding sphere (plus 5 mm).
   */
  function handsClear(object:SimObject):Bool {
    final frame = session.capture();
    final pose = frame.objectPose(object);
    frame.dispose();
    final reach = object.shape.boundingRadius() + 0.005;
    final placements = actor.proxy.place(body.character.pose, body.rootTransform());
    for (index in 0...actor.proxy.capsules.length) {
      final capsule = actor.proxy.capsules[index];
      if (!capsule.name.contains("hand") && !capsule.name.contains("forearm")) continue;
      final placement = placements[index];
      final centre = Transform3(placement.center[0],
        placement.center[1],
        placement.center[2],
        placement.rotation[0],
        placement.rotation[1],
        placement.rotation[2],
        placement.rotation[3]);
      final axis = axisZ(centre);
      final half = capsule.length * 0.5;
      var along = (pose.x - centre.x) * axis[0] + (pose.y - centre.y) * axis[1] + (pose.z - centre.z) * axis[2];
      along = Math.max(-half, Math.min(half, along));
      final dx = pose.x - centre.x - axis[0] * along;
      final dy = pose.y - centre.y - axis[1] * along;
      final dz = pose.z - centre.z - axis[2] * along;
      if (Math.sqrt(dx * dx + dy * dy + dz * dz) < capsule.radius + reach) return false;
    }
    return true;
  }

  /** The session body of a hand's collision capsule, which carries what that hand holds. */
  public function handBody(hand:HumanLimb):nksim_body return actor.actor.partBody(handIndex(hand));

  /** The hand capsule's world pose for the current animation pose. */
  function handPlacement(hand:HumanLimb):Transform3 {
    final placement = actor.proxy.place(body.character.pose, body.rootTransform())[handIndex(hand)];
    return Transform3(placement.center[0],
      placement.center[1],
      placement.center[2],
      placement.rotation[0],
      placement.rotation[1],
      placement.rotation[2],
      placement.rotation[3]);
  }

  /** A kinematic midpoint carrier driven by the left and right hand capsules. */
  function twoHandPose():Transform3 {
    final left = handPlacement(ArmL);
    final right = handPlacement(ArmR);
    final root = body.rootTransform();
    final yaw = Math.atan2(root[1], root[0]) * 0.5;
    return Transform3((left.x + right.x) * 0.5,
      (left.y + right.y) * 0.5,
      (left.z + right.z) * 0.5,
      0.0,
      0.0,
      Math.sin(yaw),
      Math.cos(yaw));
  }

  function handIndex(hand:HumanLimb):Int {
    final suffix = hand == ArmL ? ".L" : ".R";
    for (name in ["hand" + suffix,
      "forearm" + suffix]) {
      for (index in 0...actor.proxy.capsules.length) {
        if (actor.proxy.capsules[index].name
          == name) {
          return index;
        }
      }
    }
    throw 'No capsule for $hand';
  }

  function publishSignals():Void {
    final listener = onTick;
    if (disposed || listener == null) return;
    final signals = readSignals();
    if (signals != null) listener(this, signals);
  }

  /**
   * What the body is touching or near as of the last tick: the zones it stands in and its distance to each tracked
   * link. Reading captures the physics world, so a display asks when it draws; `onTick` is for a reader that wants
   * every tick.
   */
  public function readSignals():Null<HumanWorkerSignals> {
    if (disposed) return null;
    final frame = session.capture();
    final occupied:Array<String> = [];
    final distances:Map<String, Float> = Map();
    for (index in 0...actor.proxy.capsules.length) {
      final capsule = actor.proxy.capsules[index];
      final pose = frame.actorPose(actor.actor, index);
      final axis = axisZ(pose);
      final half = capsule.length * 0.5;
      for (zone in zones) {
        if (occupied.contains(zone.id)) continue;
        if (zone.contains(pose.x,
          pose.y) || zone.contains(pose.x + axis[0] * half, pose.y + axis[1] * half)
          || zone.contains(pose.x - axis[0] * half,
          pose.y - axis[1] * half)) {
          occupied.push(zone.id);
        }
      }
      for (link in links) {
        final other = link.pose();
        var along = (other.x - pose.x) * axis[0] + (other.y - pose.y) * axis[1] + (other.z - pose.z) * axis[2];
        along = Math.max(-half, Math.min(half, along));
        final dx = other.x - pose.x - axis[0] * along;
        final dy = other.y - pose.y - axis[1] * along;
        final dz = other.z - pose.z - axis[2] * along;
        final distance = Math.max(0.0, Math.sqrt(dx * dx + dy * dy + dz * dz) - capsule.radius - link.radius);
        final previous = distances.get(link.id);
        if (previous == null || distance < previous) distances.set(link.id, distance);
      }
    }
    final signals = HumanWorkerSignals(frame.simulationTime(), occupied, distances);
    frame.dispose();
    return signals;
  }

  public function dispose():Void {
    if (disposed) return;
    session.removeStepObserver(observer);
    // A sealed session owns its actor until the session itself is disposed.
    if (!session.isSealed()) actor.dispose();
    if (!session.isSealed()) {
      stabiliser.dispose();
      twoHandCarrier.dispose();
    }
    disposed = true;
  }

  static function axisZ(p:Transform3):Array<Float> return [
    2 * (p.qx * p.qz + p.qw * p.qy),
    2 * (p.qy * p.qz - p.qw * p.qx),
    1 - 2 * (p.qx * p.qx + p.qy * p.qy)
  ];

  static function rotate(q:Transform3, x:Float, y:Float, z:Float):Array<Float> {
    final v = q.transformVector(x, y, z);
    return [v.x, v.y, v.z];
  }

  static function relative(parent:Transform3, child:Transform3):Transform3 return parent.inverse().compose(child);
}
