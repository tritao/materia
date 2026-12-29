package materia.machine.process.pressbrake;

import materia.robot.simulation.SimulatedSuctionPayload;
import nativekit.sim.SimObject;

/** Carry the sheet root while resolving sealable walls after each physical rebuild. */
class SheetSuctionPayload implements SimulatedSuctionPayload {

  public function new(final sheet:SimulatedSheet) {
    if (sheet == null) throw "Sheet suction payload needs physical stock";
  }

  public function rootObject():SimObject return sheet.root;
  public function contactObjects():Array<SimObject> return sheet.wallBodies();
}
