package processkit.skill;

import processkit.manipulation.WorkPatch;
import robotkit.execution.FiredProcessEvent;
import robotkit.skill.*;
import spatialkit.Transform3;
import std.collections.ReadonlyArray;

/** Plan execution boundary used by finishing skills without a MotionKit dependency. */
interface SurfacePlanRunner {
  function runPatch(patch:WorkPatch, base_T_work:Transform3, seed:Array<Float>):Void;
  function update(dtSeconds:Float):Void;
  function hold():Void;
  function resume():Void;
  function abort():Void;
  function running():Bool;
  function completed():Bool;
  function failure():Null<String>;
  function firedEvents():ReadonlyArray<FiredProcessEvent>;
  function jointIndices():ReadonlyArray<Int>;
}
