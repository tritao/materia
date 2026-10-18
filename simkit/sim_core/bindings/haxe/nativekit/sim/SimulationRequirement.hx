package nativekit.sim;

/** Every acceptance case names its evidence contract. Model is an explicit
 * simulation-free check, never an absent or unclassified fidelity value. */
enum SimulationRequirement {
    Model;
    AtLeast(minimum:SimulationFidelity, diagnosticComparison:Bool);
}
