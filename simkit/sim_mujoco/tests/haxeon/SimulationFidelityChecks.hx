/** Normal test entry around the binding ABI probe's conventional return value. */
class SimulationFidelityChecks {
    static function main():Void {
        var result = @:privateAccess SimulationFidelityRuntime.main();
        if (result != 42) throw 'Simulation fidelity probe failed: $result';
    }
}
