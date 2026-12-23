package robotkit.simulation;

import nativekit.sim.SimObject;

/** One carried root and the current bodies on which its tool can seal. */
interface SimulatedSuctionPayload {
  @:borrowed function rootObject():SimObject;
  function contactObjects():Array<SimObject>;
}

/** A rigid object is both the carried root and its only contact body. */
class RigidSuctionPayload implements SimulatedSuctionPayload {
  final object:SimObject;

  public function new(object:SimObject) {
    if (object == null) throw "Suction payload needs a physical root";
    this.object = object;
  }

  public function rootObject():SimObject return object;
  public function contactObjects():Array<SimObject> return [object];
}
