package nativekit.sim;

import NativeKitSim;

/** A removable rigid connection between two objects, owned by their session. */
class SimFixedJoint implements std.Disposable {

  @:allow(nativekit.sim.SimSession) private function new(final session:SimSession, final handle:nksim_joint) {}

  /** Remove the connection while stopped, before removing either object. */
  public function dispose():Void SimWorld.check(NativeKitSim.nksim_session_destroy_fixed_joint(session.nativeHandle(),
    handle),
    "session.destroyFixedJoint");
}
