package nativekit.sim;

import NativeKitSim;

/** Immutable solver contact impulse and peak for one captured time interval.
 * This is separate from the instantaneous contacts at the capture time.
 */
class SimContactWindow {
    public final bodyA:nksim_body;
    public final bodyB:nksim_body;
    public final startTimeSeconds:Float;
    public final endTimeSeconds:Float;
    public final durationSeconds:Float;
    public final substepCount:Int;
    public final impulseXNs:Float;
    public final impulseYNs:Float;
    public final impulseZNs:Float;
    public final angularImpulseWorldXNms:Float;
    public final angularImpulseWorldYNms:Float;
    public final angularImpulseWorldZNms:Float;
    public final peakPairLoadN:Float;

    private function new(value:nksim_contact_window) {
        bodyA = value.get_body_a(); bodyB = value.get_body_b();
        startTimeSeconds = value.get_start_time(); endTimeSeconds = value.get_end_time();
        durationSeconds = endTimeSeconds-startTimeSeconds;
        substepCount = value.get_substep_count();
        if (!Math.isFinite(durationSeconds) || durationSeconds <= 0 || substepCount <= 0)
            throw "Contact window needs a finite positive measured interval";
        impulseXNs = value.get_impulse_on_b(0); impulseYNs = value.get_impulse_on_b(1); impulseZNs = value.get_impulse_on_b(2);
        angularImpulseWorldXNms = value.get_angular_impulse_world_on_b(0);
        angularImpulseWorldYNms = value.get_angular_impulse_world_on_b(1);
        angularImpulseWorldZNms = value.get_angular_impulse_world_on_b(2);
        peakPairLoadN = value.get_peak_pair_load();
    }
    @:allow(SimFrame, SimSnapshot)
    private static function fromNative(value:nksim_contact_window):Null<SimContactWindow>
        return value.get_available() == 0 ? null : new SimContactWindow(value);

    /** Interval-mean wrench about a FIXED world point, default world origin.
     * Translating the reference uses the integrated world moment; it never
     * substitutes a final contact position for positions earlier in the step.
     */
    public function meanWrenchOn(body:nksim_body, ?aboutWorldPoint:Array<Float>):SimWrench {
        if (body != bodyA && body != bodyB) throw "Body is not in this captured contact interval";
        var point = aboutWorldPoint == null ? [0.0,0.0,0.0] : aboutWorldPoint;
        if (point.length != 3) throw "Contact interval moment reference needs three coordinates";
        for (value in point) if (!Math.isFinite(value)) throw "Contact interval moment reference must be finite";
        var scale = (body == bodyB ? 1.0 : -1.0)/durationSeconds;
        var x = impulseXNs*scale, y = impulseYNs*scale, z = impulseZNs*scale;
        return new SimWrench(x,y,z,
            angularImpulseWorldXNms*scale-(point[1]*z-point[2]*y),
            angularImpulseWorldYNms*scale-(point[2]*x-point[0]*z),
            angularImpulseWorldZNms*scale-(point[0]*y-point[1]*x));
    }
}
