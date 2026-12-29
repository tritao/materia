package materia.human.action;

import materia.human.HumanBody;
import materia.human.HumanLimb;
import materia.human.HumanWalker;
import materia.human.job.HumanJob;

/** Phase of a HumanReachTask's walk-then-reach sequence. */
enum abstract HumanReachPhase(Int) from Int to Int {
  var Approaching = 0;
  var RampingIn = 1;
  var Holding = 2;
  var RampingOut = 3;
  var Finished = 4;
}

/** Optional timing, pole vector, and animation settings for a `HumanReachTask`. */
typedef HumanReachOptions = {
  ?rampSeconds:Float,
  ?holdSeconds:Float,
  ?pole:Array<Float>,
  ?clip:String,
  ?fadeSeconds:Float
}

/** Legacy walk, reach, wait, and release convenience task. */
class HumanReachTask {
  public final target:Array<Float>;
  public final rampSeconds:Float;
  public final holdSeconds:Float;
  public private(set) var phase:HumanReachPhase = Approaching;

  final job:HumanJob;
  final reachIndex:Int;
  final waitIndex:Int;
  final releaseIndex:Int;

  /**
   * The legacy target remains in model space. The composed job's walk uses
   * floor-world points; its reach uses Reach.inModelSpace.
   */
  public function new(public final walker:HumanWalker,
      route:Array<Array<Float>>,
      metresPerSecond:Float,
      public final limb:HumanLimb,
      target:Array<Float>,
      ?options:HumanReachOptions) {
    final rampSeconds = options?.rampSeconds ?? 0.4;
    final holdSeconds = options?.holdSeconds ?? 0.6;
    final pole = options?.pole;
    final clip = options?.clip;
    final fadeSeconds = options?.fadeSeconds ?? 0.2;
    if (!(rampSeconds > 0.0) || holdSeconds < 0.0) throw "A reach task needs a positive ramp and a non-negative hold";
    this.rampSeconds = rampSeconds;
    this.holdSeconds = holdSeconds;
    this.target = target.copy();
    if (clip != null && walker.character.asset.clipIndex(clip) < 0) throw 'The character needs a "$clip" clip';
    if (route.length == 0) throw "Reach route needs a start point";
    for (point in route) {
      if (point == null || point.length < 2
        || !Math.isFinite(point[0]) || !Math.isFinite(point[1])) {
        throw "Reach route points need finite x and y";
      }
    }
    final direction = route.length > 1 ? Math.atan2(route[1][1] - route[0][1], route[1][0] - route[0][0]) : 0.0;
    walker.place(route[0][0], route[0][1], direction);
    job = HumanJob(HumanBody(walker.character, walker));
    job.add(WalkTo.along(route, metresPerSecond));
    if (clip != null) job.add(PlayClip(clip, 0.0, fadeSeconds));
    reachIndex = clip == null ? 1 : 2;
    waitIndex = reachIndex + 1;
    releaseIndex = waitIndex + 1;
    job.add(Reach.inModelSpace(limb, target, rampSeconds, pole));
    job.add(Wait(holdSeconds));
    job.add(ReleaseLimb(limb, rampSeconds));
    job.advance(0.0);
  }

  public function isDone():Bool return phase == Finished;

  public function advance(seconds:Float):Void {
    job.advance(seconds);
    final index = job.currentIndex();
    phase = if (job.isDone()) Finished else if (index < reachIndex) Approaching else if (index < waitIndex) RampingIn
      else if (index < releaseIndex) Holding else RampingOut;
  }
}
