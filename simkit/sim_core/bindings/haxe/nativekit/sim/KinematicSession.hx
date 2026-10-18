package nativekit.sim;

import haxe.Int64;

/** Geometry/scrub session over an authoritative timed-state source. No physics
 * world, device, integration substeps or contact observations are constructed.
 * The source owns its model and trajectory; a failed sample leaves the clock
 * unchanged. The owner decides which sample times its geometry needs. */
class KinematicSession<T> {
    public final fidelity:SimulationFidelity = SimulationFidelity.Kinematic;
    public final modelLayers:SimulationModelLayers;
    var sample:Null<Int64->T>;
    var timeNs:Int64 = Int64.ofInt(0);

    public function new(sample:Int64->T) {
        if (sample == null) throw "Kinematic replay needs a timed-state source";
        this.sample = sample;
        modelLayers = new SimulationModelLayers(0);
        SimulationAcceptance.observe(fidelity);
    }

    /** Declare the minimum semantics before evaluating an acceptance property. */
    public function acceptance(name:String, minimum:SimulationFidelity):SimulationCheck {
        SimulationAcceptance.observe(fidelity);
        return new SimulationCheck(name, minimum, fidelity);
    }

    public function simulationTimeNs():Int64 return timeNs;
    public function simulationTime():Float return Int64.toFloat(timeNs) * 1e-9;

    public function seek(time:Int64):T {
        var evaluate = sample;
        if (evaluate == null) throw "Kinematic session has been disposed";
        if (Int64.compare(time, Int64.ofInt(0)) < 0) throw "Negative kinematic replay time";
        var state = evaluate(time);
        timeNs = time;
        return state;
    }

    public function dispose():Void sample = null;
}
