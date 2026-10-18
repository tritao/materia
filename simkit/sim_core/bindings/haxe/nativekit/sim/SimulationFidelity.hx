package nativekit.sim;

/** Simulation semantics, independent of the numerical backend. A level that
 * the backend has not implemented is rejected when the world is constructed. */
enum abstract SimulationFidelity(Int) to Int {
    /** Dynamics and contacts with the model's authored drive effects. */
    var Physical = 1;
    /** Rigid dynamics and contacts with ideal drives; reserved for the Ideal layer implementation. */
    var Ideal = 2;
    /** Exact timed-plan replay through KinematicSession, not the deterministic test backend. */
    var Kinematic = 3;
    /** Diagnostic simplified dynamics, never an engineering fidelity guarantee.
     * Levels are categories, not an ordered accuracy scale. */
    var Test = 4;
}
