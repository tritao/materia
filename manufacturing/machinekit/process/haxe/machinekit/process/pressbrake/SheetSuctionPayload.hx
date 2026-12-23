package machinekit.process.pressbrake;

import nativekit.sim.SimObject;
import robotkit.simulation.SimulatedSuctionPayload;

/** Carry the sheet root while resolving sealable walls after each physical rebuild. */
class SheetSuctionPayload implements SimulatedSuctionPayload {
  final sheet:SimulatedSheet;

  public function new(sheet:SimulatedSheet) {
    if (sheet == null) throw "Sheet suction payload needs physical stock";
    this.sheet = sheet;
  }

  public function rootObject():SimObject return sheet.root;
  public function contactObjects():Array<SimObject> return sheet.wallBodies();
}
