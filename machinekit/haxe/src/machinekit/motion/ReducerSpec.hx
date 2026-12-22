package machinekit.motion;

/** Input/output shaft reduction, independent of its housing geometry. */
typedef ReducerSpec = {
  var ratio:Float;
  var efficiency:Float;
  var inputInertia:Float;
  /** Output torsional stiffness in N m/rad; zero or omitted denotes an undeclared rigid reducer. */
  @:optional var outputStiffness:Float;
  @:optional var stiffnessAssumed:Bool;
  var inertiaAssumed:Bool;
  var assumed:Bool;
  var diameter:Float;
  var length:Float;
  var bore:Float;
}
