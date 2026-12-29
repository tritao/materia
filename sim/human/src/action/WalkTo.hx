package materia.human.action;

import materia.human.HumanBody;
import materia.human.HumanTargetBox;

/** Walks to one floor point, or along an explicit sequence of floor points. */
class WalkTo extends HumanActionBase {
  final point:Null<Array<Float>>;
  final path:Null<Array<Array<Float>>>;
  final pointProvider:Null<() -> Array<Float>>;
  /** The route to start once the body has stood up from a crouch; null when walking or not yet planned. */
  var waiting:Null<Array<Array<Float>>> = null;
  var obstacles:Array<HumanTargetBox> = [];
  /** The first leg, when the walk sets off from tight against a platform: walked backwards, before the route proper. */
  var stepOut:Null<Array<Array<Float>>> = null;
  /** The route proper, once the step out is done. */
  var afterStep:Null<Array<Array<Float>>> = null;

  /** Bends the route this walk takes round these boxes (see `RouteAround`). */
  public function avoiding(boxes:Array<HumanTargetBox>):WalkTo {
    obstacles = boxes;
    return this;
  }

  /** Resolve a destination from the worker's pose when this action starts. */
  public static function deferred(pointProvider:() -> Array<Float>,
      speed:Float, preserveFacing:Bool = false):WalkTo return WalkTo(null,
    speed,
    null,
    pointProvider,
    preserveFacing);

  public static function along(path:Array<Array<Float>>,
      speed:Float, ?destination:() -> Array<Float>):WalkTo return WalkTo(null,
    speed,
    path,
    destination);

  public function new(point:Null<Array<Float>>,
      public final speed:Float,
      ?path:Array<Array<Float>>,
      ?pointProvider:() -> Array<Float>,
      final preserveFacing:Bool = false) {
    super();
    this.point = point?.copy();
    this.path = path == null ? null : [for (p in path) p.copy()];
    this.pointProvider = pointProvider;
  }

  override public function start(worker:HumanBody):Void {
    super.start(worker);
    if (!(speed > 0.0)) {
      fail("Walking speed must be positive");
      return;
    }
    final root = worker.rootTransform();
    final start = [root[12], root[13]];
    var route:Array<Array<Float>>;
    final pathValue = path;
    if (pathValue != null) {
      if (pathValue.length == 0) {
        fail("Walking route is empty");
        return;
      }
      route = [start];
      for (p in pathValue) {
        if (p == null || p.length < 2 || !Math.isFinite(p[0]) || !Math.isFinite(p[1])) {
          fail("Walking point needs finite x and y");
          return;
        }
        if (Math.sqrt(Math.pow(p[0] - route[route.length - 1][0],
          2) + Math.pow(p[1] - route[route.length - 1][1], 2)) > 1e-5) {
          route.push([
            p[0],
            p[1]
          ]);
        }
      }
      if (pointProvider != null) {
        final destination = pointProvider();
        if (destination == null
          || destination.length < 2 || !Math.isFinite(destination[0]) || !Math.isFinite(destination[1])) {
          fail("Walking point needs finite x and y");
          return;
        }
        if (Math.sqrt(Math.pow(destination[0] - route[route.length - 1][0],
          2) + Math.pow(destination[1] - route[route.length - 1][1],
          2)) > 1e-5) {
          route.push([
            destination[0],
            destination[1]
          ]);
        }
      }
    } else {
      final goal = pointProvider == null ? point : pointProvider();
      if (goal == null || goal.length < 2 || !Math.isFinite(goal[0]) || !Math.isFinite(goal[1])) {
        fail("Walking point needs finite x and y");
        return;
      }
      route = [start, [goal[0], goal[1]]];
    }
    if (route.length < 2) {
      done = true;
      return;
    }
    // Setting off from tight against a platform: step back out of it first, then turn and go round it.
    final pad = RouteAround.paddingFor(worker);
    final back = preserveFacing ? null : RouteAround.stepBack(route[0], route[1], RouteAround.blocking(obstacles), pad);
    if (back != null) {
      stepOut = [route[0], back];
      route = RouteAround.route([back].concat(route.slice(1)), obstacles, pad);
    } else {
      route = RouteAround.route(route, obstacles, pad);
    }
    // A crouched or bent body does not walk: it stands up first, and the walk starts when it has. A torso still leaned over a
    // platform would sweep through it as the body turns to go.
    if (!standing(worker)) {
      worker.setCrouch(0.0);
      worker.setKneel(0.0);
      worker.setLean(0.0);
      worker.setHinge(0.0);
      waiting = route;
      return;
    }
    begin(route);
  }

  /** Upright enough to set off: not down, and the lean or hinge nearly eased out. */
  static function standing(worker:HumanBody):Bool return worker.downAmount() <= 1e-3 && worker.downReached()
    && worker.bentAmount() <= 0.05;

  function begin(route:Array<Array<Float>>):Void {
    final worker = requireWorker();
    waiting = null;
    final step = stepOut;
    if (step != null) {
      stepOut = null;
      afterStep = route;
      worker.walker.retreatAlong(step, speed);
    } else if (preserveFacing) worker.walker.retreatAlong(route, speed);
    else worker.walker.continueAlong(route, speed);
  }

  override public function advance(seconds:Float):Void {
    final worker = requireWorker();
    final route = waiting;
    if (route != null && standing(worker)) begin(route);
    final next = afterStep;
    if (next != null && !worker.walker.isWalking()) {
      afterStep = null;
      worker.walker.continueAlong(next, speed);
    }
  }

  override public function isDone():Bool {
    final worker = this.worker;
    return done || (worker != null && waiting == null && afterStep == null && !worker.walker.isWalking());
  }
}
