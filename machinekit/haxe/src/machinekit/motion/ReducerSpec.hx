package machinekit.motion;

/** Input/output shaft reduction, independent of its housing geometry. */
typedef ReducerSpec = {
    var ratio:Float;
    var efficiency:Float;
    var inputInertia:Float;
    /** Output torsional stiffness in N m/rad; zero denotes an undeclared rigid reducer. */
    var outputStiffness:Float;
    var stiffnessAssumed:Bool;
    var inertiaAssumed:Bool;
    var assumed:Bool;
    var diameter:Float;
    var length:Float;
    var bore:Float;
}
