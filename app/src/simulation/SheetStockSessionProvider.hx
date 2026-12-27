package app.simulation;

import app.simulation.SimulatedSheetStock.SheetStockCarrier;
import machinekit.process.pressbrake.PressBrakeMissionAdapter;
import machinekit.process.pressbrake.SheetSuctionPayload;
import machinekit.process.pressbrake.SimulatedSheet;
import processkit.session.AssemblyRobot;
import processkit.session.MissionSessionProvider;
import processkit.session.SessionBuild;
import processkit.session.SessionController;
import processkit.session.SessionKey;
import processkit.session.SessionMembers;
import processkit.session.SessionOrder;
import processkit.session.SessionProvider;
import processkit.session.SimulatedToolsSessionProvider;
import processkit.session.SimulationAssemblyParts.SimulationPartCarrier;
import robotkit.simulation.SimulatedSuctionPayload;

private final class SheetStocksSlot {
  public final value:Array<SimulatedSheetStock>;

  public function new(value:Array<SimulatedSheetStock>) this.value = value;
}

/** Publishes physical sheet-metal stock bodies, suction payloads, part carriers, and press-bending adapters. */
class SheetStockSessionProvider implements SessionProvider {
  public static inline final ID = "sheet-stocks";
  /** Physical sheet stocks constructed during environment build before tool and mission assembly. */
  public static final STOCKS = new SessionKey<Array<SimulatedSheetStock>>("sheets.stocks",
    raw -> (raw as? SheetStocksSlot)?.value, value -> new SheetStocksSlot(value));

  public function new() {}

  public function id():String return ID;

  /** All live physical sheet stocks in the session. */
  public static function stocks(members:SessionMembers):Array<SimulatedSheetStock>
    return [for (member in members.membersOf(ID)) member as? SimulatedSheetStock
      ?? throw new Exception("Expected SimulatedSheetStock session member")];

  /** The physical sheet stock for scene id `id`, or null when absent. */
  public static function stock(members:SessionMembers, id:String):Null<SimulatedSheetStock> {
    for (member in members.membersOf(ID)) {
      var candidate = member as? SimulatedSheetStock
        ?? throw new Exception("Expected SimulatedSheetStock session member");
      if (candidate.id == id) return candidate;
    }
    return null;
  }

  public function channels(build:SessionBuild, controller:SessionController):Void {}

  public function controllerBuilt(build:SessionBuild, controller:SessionController, robot:AssemblyRobot):Void {}

  public function environmentBuilt(build:SessionBuild):Void {
    var created = build.get(STOCKS);
    if (created == null || created.length == 0) return;
    var payloads = new Map<String, SimulatedSuctionPayload>();
    var carriers = new Map<String, SimulationPartCarrier>();
    var sheetsById = new Map<String, SimulatedSheet>();
    for (item in created) {
      build.add(ID, item, SessionOrder.SHEETS);
      payloads.set(item.id, new SheetSuctionPayload(item.sheet));
      carriers.set(item.id, new SheetStockCarrier(build.simulation, item));
      sheetsById.set(item.id, item.sheet);
    }
    build.put(SimulatedToolsSessionProvider.SUCTION_PAYLOADS, payloads);
    build.put(MissionSessionProvider.PART_CARRIERS, carriers);
    var bending:processkit.session.MissionBending.MissionBendingAdapter =
      new PressBrakeMissionAdapter(build.session, sheetsById);
    build.put(MissionSessionProvider.BENDING, bending);
  }

  public function sessionBuilt(build:SessionBuild):Void {}
}
