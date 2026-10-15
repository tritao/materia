package nativekit.sim;

import NativeKitSim;

/** Immutable simulation state captured after a fixed tick. */
class SimSnapshot {
    final owner:Ownednksim_snapshot;
    var disposed:Bool = false;

    @:allow(SimWorld)
    private function new(owner:Ownednksim_snapshot) {
        this.owner = owner;
    }

    public function bodyCount():Int {
        ensureLive();
        var result = NativeKitSim.nksim_snapshot_get_body_count(owner.borrow());
        SimWorld.check(result.status, "snapshot.bodyCount");
        return haxe.Int64.toInt(result.out_count);
    }

    public function contactCount():Int {
        ensureLive();
        var result = NativeKitSim.nksim_snapshot_get_contact_count(owner.borrow());
        SimWorld.check(result.status, "snapshot.contactCount");
        return haxe.Int64.toInt(result.out_count);
    }

    public function contactWrenchesAvailable():Bool {
        ensureLive();
        var result = NativeKitSim.nksim_snapshot_get_features(owner.borrow());
        SimWorld.check(result.status, "snapshot.features");
        return (result.out_features & NativeKitSimConstants.NKSIM_WORLD_FEATURE_CONTACT_WRENCHES) != 0;
    }

    public function contactAt(index:Int):SimContact {
        ensureLive();
        if (index < 0) throw "Simulation contact index cannot be negative";
        var value = new nksim_contact(); value.set_struct_size(nksim_contact.size());
        var wrench = new nksim_contact_wrench(); wrench.set_struct_size(nksim_contact_wrench.size());
        SimWorld.check(NativeKitSim.nksim_snapshot_get_contact(owner.borrow(), index, value).status, "snapshot.contactAt");
        SimWorld.check(NativeKitSim.nksim_snapshot_get_contact_wrench(owner.borrow(), index, wrench).status, "snapshot.contactWrenchAt");
        return SimContact.fromNative(value, wrench);
    }

    public function bodyAt(index:Int):BodyState {
        ensureLive();
        if (index < 0)
            throw "Simulation snapshot body index cannot be negative";
        var value = new nksim_body_state();
        value.set_struct_size(nksim_body_state.size());
        var result = NativeKitSim.nksim_snapshot_get_body(owner.borrow(), index, value);
        SimWorld.check(result.status, "snapshot.bodyAt");
        return BodyState.fromNative(value);
    }

    public function contactWindowOn(body:nksim_body, counterpart:nksim_body):Null<SimContactWindow> {
        ensureLive();
        var value = new nksim_contact_window(); value.set_struct_size(nksim_contact_window.size());
        SimWorld.check(NativeKitSim.nksim_snapshot_get_contact_window(owner.borrow(),body,counterpart,value).status,"snapshot.contactWindowOn");
        return SimContactWindow.fromNative(value);
    }

    public function dispose():Void {
        if (disposed)
            return;
        owner.close();
        disposed = true;
    }

    public function isDisposed():Bool
        return disposed;

    function ensureLive():Void {
        if (disposed)
            throw "Simulation snapshot has been disposed";
    }
}
