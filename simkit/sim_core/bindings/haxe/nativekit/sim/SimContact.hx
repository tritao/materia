package nativekit.sim;

import NativeKitSim;

/** Immutable geometry and optional measured load from one captured contact. SI units. */
class SimContact {
    public final bodyA:nksim_body;
    public final bodyB:nksim_body;
    public final partA:Int;
    public final partB:Int;
    public final x:Float;
    public final y:Float;
    public final z:Float;
    public final normalX:Float;
    public final normalY:Float;
    public final normalZ:Float;
    public final distance:Float;
    public final active:Bool;
    /** Null means the backend supplied no force measurement, including proximity-only records. */
    public final wrenchOnB:Null<SimWrench>;

    private function new(value:nksim_contact, wrench:nksim_contact_wrench) {
        bodyA = value.get_body_a(); bodyB = value.get_body_b();
        partA = value.get_part_a(); partB = value.get_part_b();
        x = value.get_position(0); y = value.get_position(1); z = value.get_position(2);
        normalX = value.get_normal(0); normalY = value.get_normal(1); normalZ = value.get_normal(2);
        distance = value.get_distance(); active = value.get_active() != 0;
        wrenchOnB = wrench.get_available() == 0 ? null : new SimWrench(
            wrench.get_force_on_b(0), wrench.get_force_on_b(1), wrench.get_force_on_b(2),
            wrench.get_torque_on_b(0), wrench.get_torque_on_b(1), wrench.get_torque_on_b(2));
    }

    /** Load on either participant, optionally referred to a world point in metres. */
    public function wrenchOn(body:nksim_body, ?about:Array<Float>):Null<SimWrench> {
        if (body != bodyA && body != bodyB) throw "Contact wrench requested for an unrelated body";
        if (about != null) {
            if (about.length != 3) throw "Wrench origin needs three coordinates";
            for (value in about) if (!Math.isFinite(value)) throw "Wrench origin must be finite";
        }
        var measured = wrenchOnB;
        if (measured == null) return null;
        var result = body == bodyB ? measured : measured.opposite();
        return about == null ? result : result.shifted(x - about[0], y - about[1], z - about[2]);
    }

    @:allow(SimFrame, SimSnapshot)
    static function fromNative(value:nksim_contact, wrench:nksim_contact_wrench):SimContact
        return new SimContact(value, wrench);
}
