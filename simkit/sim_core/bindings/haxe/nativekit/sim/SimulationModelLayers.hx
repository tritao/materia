package nativekit.sim;

import NativeKitSim;

/** Immutable layer selection read from the session's world. Backend capabilities
 * still govern individual observations; a layer is not a sensor capability. */
class SimulationModelLayers {
    public final dynamics:Bool;
    public final contacts:Bool;
    public final driveEffects:Bool;
    /** Diagnostic dynamics, projected joints and collision proxies. */
    public final testDynamics:Bool;

    @:allow(SimSession, KinematicSession)
    private function new(flags:Int) {
        testDynamics = (flags & NativeKitSimConstants.NKSIM_LAYER_TEST_DYNAMICS) != 0;
        dynamics = (flags & NativeKitSimConstants.NKSIM_LAYER_DYNAMICS) != 0;
        contacts = (flags & NativeKitSimConstants.NKSIM_LAYER_CONTACTS) != 0;
        driveEffects = (flags & NativeKitSimConstants.NKSIM_LAYER_DRIVE_EFFECTS) != 0;
    }
}
