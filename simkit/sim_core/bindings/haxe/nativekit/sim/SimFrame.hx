package nativekit.sim;

import NativeKitSim;

/** Immutable view of a session's bodies and clock after one tick. */
class SimFrame {
    final owner:Ownednksim_frame;
    var disposed:Bool = false;

    @:allow(SimSession)
    private function new(owner:Ownednksim_frame) {
        this.owner = owner;
    }

    public function nativeHandle():nksim_frame {
        ensureLive();
        return owner.borrow();
    }

    public function stepIndex():haxe.Int64
        return clock().get_step_index();

    public function simulationTime():Float
        return clock().get_time();

    public function contactCount():Int {
        ensureLive();
        var result = NativeKitSim.nksim_frame_get_contact_count(owner.borrow());
        SimWorld.check(result.status, "frame.contactCount");
        return haxe.Int64.toInt(result.out_count);
    }

    public function contactWrenchesAvailable():Bool {
        ensureLive();
        var result = NativeKitSim.nksim_frame_get_features(owner.borrow());
        SimWorld.check(result.status, "frame.features");
        return (result.out_features & NativeKitSimConstants.NKSIM_WORLD_FEATURE_CONTACT_WRENCHES) != 0;
    }

    /** Total external contact load on a body, about a world point (default: body origin).
     * Supported free-flight bodies have measured zero contact load. Null means unavailable,
     * and a partial set of active load measurements is never reported as a complete wrench.
     */
    public function contactWrenchOn(body:nksim_body, ?about:Array<Float>):Null<SimWrench> {
        ensureLive();
        var state = bodyState(body);
        var origin = about == null ? [state.x, state.y, state.z] : about;
        if (origin.length != 3) throw "Contact wrench origin needs three coordinates";
        for (value in origin) if (!Math.isFinite(value)) throw "Contact wrench origin must be finite";
        if (!contactWrenchesAvailable()) return null;
        var total = new SimWrench(0, 0, 0, 0, 0, 0);
        for (i in 0...contactCount()) {
            var contact = contactAt(i);
            if (!contact.active || (contact.bodyA != body && contact.bodyB != body)) continue;
            var load = contact.wrenchOn(body, origin);
            if (load == null) return null;
            total = total.plus(load);
        }
        return total;
    }

    public function contactAt(index:Int):SimContact {
        ensureLive();
        if (index < 0) throw "Simulation contact index cannot be negative";
        var value = new nksim_contact(); value.set_struct_size(nksim_contact.size());
        var wrench = new nksim_contact_wrench(); wrench.set_struct_size(nksim_contact_wrench.size());
        SimWorld.check(NativeKitSim.nksim_frame_get_contact(owner.borrow(), index, value).status, "frame.contactAt");
        SimWorld.check(NativeKitSim.nksim_frame_get_contact_wrench(owner.borrow(), index, wrench).status, "frame.contactWrenchAt");
        return SimContact.fromNative(value, wrench);
    }

    /** Last-step applied impulse; null means recording unavailable, never measured zero. */
    public function contactWindowOn(body:nksim_body, counterpart:nksim_body):Null<SimContactWindow> {
        ensureLive();
        var value = new nksim_contact_window(); value.set_struct_size(nksim_contact_window.size());
        SimWorld.check(NativeKitSim.nksim_frame_get_contact_window(owner.borrow(),body,counterpart,value).status,"frame.contactWindowOn");
        return SimContactWindow.fromNative(value);
    }

    public function objectPose(object:SimObject):SimPose {
        ensureLive();
        var pose = new nksim_pose();
        pose.set_struct_size(nksim_pose.size());
        SimWorld.check(NativeKitSim.nksim_frame_get_object_pose(owner.borrow(), object.handle,
            pose).status, "frame.objectPose");
        return SimPose.fromNative(pose);
    }

    public function actorPose(actor:SimActor, part:Int):SimPose {
        ensureLive();
        var pose = new nksim_pose();
        pose.set_struct_size(nksim_pose.size());
        SimWorld.check(NativeKitSim.nksim_frame_get_actor_pose(owner.borrow(), actor.handle,
            part, pose).status, "frame.actorPose");
        return SimPose.fromNative(pose);
    }

    public function bodyState(body:nksim_body):BodyState {
        ensureLive();
        var value = new nksim_body_state();
        value.set_struct_size(nksim_body_state.size());
        SimWorld.check(NativeKitSim.nksim_frame_get_body_state(owner.borrow(), body,
            value).status, "frame.bodyState");
        return BodyState.fromNative(value);
    }

    public function dispose():Void {
        if (disposed)
            return;
        owner.close();
        disposed = true;
    }

    function clock():nksim_clock {
        ensureLive();
        var value = new nksim_clock();
        value.set_struct_size(nksim_clock.size());
        SimWorld.check(NativeKitSim.nksim_frame_get_clock(owner.borrow(), value).status,
            "frame.clock");
        return value;
    }

    function ensureLive():Void {
        if (disposed)
            throw "Simulation frame has been disposed";
    }
}
