package nativekit.sim;

/** How a simulation world steps; unset fields keep the defaults. */
typedef SimWorldOptions = {
    ?timestep:Float,
    ?physicsSubsteps:Int,
    ?gravity:Array<Float>,
    /** NKSIM_INTEGRATOR_* and NKSIM_FRICTION_CONE_*; zero keeps the backend default. */
    ?integrator:Int,
    ?frictionCone:Int,
    /** Optional NKSIM_JACOBIAN_* storage selection; unset preserves backend defaults. */
    ?jacobian:Int,
    /** Constraint solver iteration limits; zero keeps the backend default. */
    ?solverIterations:Int,
    ?lineSearchIterations:Int,
    /** Friction/normal impedance ratio; requires an elliptic-friction backend. */
    ?frictionImpedanceRatio:Float,
    /** Opt-in NoSlip friction post-processing work cap; zero disables it. */
    ?noSlipIterations:Int,
    /** NoSlip early-termination tolerance (default 1e-6), not a slip bound. Requires noSlipIterations. */
    ?noSlipTolerance:Float,
    /** Explicit positive solver arena/stack budget in bytes; unset keeps backend sizing. */
    ?solverMemoryBytes:haxe.Int64,
    /** Opt-in applied contact impulses and substep peak pair loads. */
    ?contactWindows:Bool
};
