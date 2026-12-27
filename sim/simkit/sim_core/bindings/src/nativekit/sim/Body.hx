package nativekit.sim;

import NativeKitScene;
import NativeKitSim;

/** Owns one body handle. The body remains bound to its scene node. */
class Body implements std.Disposable {
  var disposed:Bool = false;

  @:allow(nativekit.sim.SimWorld) private function new(final world:SimWorld, final value:nksim_body) {}

  public function nativeHandle():nksim_body {
    ensureLive();
    return value;
  }

  public function state():BodyState {
    ensureLive();
    final state = new nksim_body_state();
    state.set_struct_size(nksim_body_state.byteSize());
    final result = NativeKitSim.nksim_body_get_state(world.nativeHandle(), value, state);
    SimWorld.check(result.status, "body.state");
    return BodyState.fromNative(state);
  }

  public function dispose():Void {
    if (disposed) return;
    NativeKitSim.nksim_body_destroy(world.nativeHandle(), value);
    disposed = true;
  }

  public function isDisposed():Bool return disposed;

  function ensureLive():Void {
    if (disposed) throw "Simulation body has been disposed";
    world.ensureLive();
  }
}
