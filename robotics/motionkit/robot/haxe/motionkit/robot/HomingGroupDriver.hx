package motionkit.robot;

typedef HomingGroupTarget = {joint:Int, position:Float};

/**
 * Finite coordinated homing plans and an owner-wide controlled stop.
 * A group never moves one member alone until that stop has drained.
 */
interface HomingGroupDriver extends HomingDriver {
  function moveGroup(targets:Array<HomingGroupTarget>, velocity:Float, acceleration:Float):Void;
  function stopGroup(joints:Array<Int>, acceleration:Float):Void;
}
