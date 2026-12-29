package materia.motion.robot;

/** Owner-driven reference procedure; ordinary motion cannot interrupt it. */
interface HomingProcedure {
  function start():Void;
  function update(dt:Float):Bool;
  function cancel():Void;
  function status():String;
  function axisId():Null<String>;
  function isComplete():Bool;
  function isActive():Bool;
}
