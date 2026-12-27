package motionkit.robot;

import motionkit.trajectory.ExecutionPlan;

/**
  Exact-stop plans followed by an optional host-side barrier. A block being
  planned is open: plans are added as they are made, and it is complete once
  its barrier (or the program's end) is reached.
 **/
class ProgramBlock {
  public final plans:Array<ExecutionPlan>;
  public final opIndices:Array<Int>;
  public final pathLengths:Array<Float>;
  public final pathDistances:Array<Array<Float>>;
  public final pathTimes:Array<Array<Float>>;
  public private(set) var barrier:Null<ProgramBarrier>;
  public private(set) var complete:Bool;

  public function new(plans:Array<ExecutionPlan>,
      opIndices:Array<Int>,
      barrier:Null<ProgramBarrier>,
      ?pathLengths:Array<Float>,
      ?pathDistances:Array<Array<Float>>,
      ?pathTimes:Array<Array<Float>>,
      complete:Bool = true) {
    this.plans = plans.copy();
    this.opIndices = opIndices.copy();
    this.pathLengths = pathLengths?.copy() ?? [for (_ in plans) 0.0];
    this.pathDistances = pathDistances == null ? [for (_ in plans) []] : [for (values in pathDistances) values.copy()];
    this.pathTimes = pathTimes == null ? [for (_ in plans) []] : [for (values in pathTimes) values.copy()];
    this.barrier = barrier;
    this.complete = complete;
  }

  /** An open block, to be filled by `add` and finished by `close`. */
  public static function open():ProgramBlock return new ProgramBlock([], [], null, [], [], [], false);

  public function add(plan:ExecutionPlan, opIndex:Int, length:Float, distances:Array<Float>, times:Array<Float>):Void {
    if (complete) throw "Program block is already complete";
    plans.push(plan);
    opIndices.push(opIndex);
    pathLengths.push(length);
    pathDistances.push(distances);
    pathTimes.push(times);
  }

  /** Source-path progress metadata, shared by device execution and exact replay.
   * This locates provenance; it never supplies joint positions or derivatives. */
  public function distanceAt(planIndex:Int, seconds:Float):Float {
    if (planIndex < 0 || planIndex >= plans.length) throw "Program progress needs a live plan";
    var times = pathTimes[planIndex], distances = pathDistances[planIndex];
    var distance = 0.0;
    if (times.length > 1) {
      distance = distances[distances.length - 1];
      for (index in 1...times.length) {
        if (seconds <= times[index]) {
          var fraction = (seconds - times[index - 1]) / (times[index] - times[index - 1]);
          distance = distances[index - 1] + fraction * (distances[index] - distances[index - 1]);
          break;
        }
      }
    }
    return distance;
  }

  /** Retire consumed native coefficients and their aligned path/event metadata. */
  public function retireFirstPlan():Void {
    if (plans.length == 0) throw "No consumed plan to retire";
    var plan = plans[0];
    plans.shift();
    opIndices.shift();
    pathLengths.shift();
    pathDistances.shift();
    pathTimes.shift();
    plan.dispose();
  }

  /** Transfer a separately admitted Held revision into the same program
   * owner, preserving the unconsumed future and aligned progress metadata.
   * Executor arrays must already have detached the retired publications.
   */
  public function replacePrefix(count:Int,
      plan:ExecutionPlan,
      op:Int,
      length:Float,
      distances:Array<Float>,
      times:Array<Float>):Void {
    if (count < 1 || count > plans.length || plan == null || distances == null || times == null
      || distances.length != times.length) {
      throw "Program replacement requires an owned prefix and aligned progress";
    }
    for (_ in 0...count) retireFirstPlan();
    plans.unshift(plan);
    opIndices.unshift(op);
    pathLengths.unshift(length);
    pathDistances.unshift(distances);
    pathTimes.unshift(times);
  }

  public function close(barrier:Null<ProgramBarrier>):Void {
    if (complete) throw "Program block is already complete";
    this.barrier = barrier;
    complete = true;
  }
}
