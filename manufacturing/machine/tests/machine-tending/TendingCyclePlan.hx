import TendingPoses.TendingGuide;
import TendingPoses.TendingPose;
import TendingPoses.TendingSite;
import TendingPoses.TendingStance;
import TendingPoses.TendingTray;
import materia.machine.robotics.DualArmGripperTool;
import std.collections.ReadonlyArray;

/**
 * Production operations before CAD frames and certified paths are resolved.
 * The robot never reports itself clear: the machine's robot zone measures it. The door is asked
 * to close as the arm starts to leave the vise in the pneumatic sequence, and moves once the zone
 * reads clear. The electric sequence returns to park, clamps with the door open, and waits for
 * full door closure before moving again.
 */
enum TendingOperation {
  /** Calibrates the wrist camera from its views of the infeed tray, before production. */
  Calibrate(tool:String);
  /** Measures the infeed tray (pneumatic) and picks the slot's blank. */
  Collect(slot:Int, tool:String, fromTool:String, initial:Bool);
  OpenDoor;
  RequestDoorClose;
  DoorClosed;
  Unclamp;
  Clamp;
  /** Places a blank; pneumatic mode also clamps here. Electric mode uses explicit Clamp after withdrawal. */
  Load(tool:String, fromTool:Null<String>);
  /** Leaves the vise after loading, through the loading route. */
  LeaveVise(tool:String);
  StartCycle;
  CycleReady;
  /** Changes the empty tool posture outside the closed enclosure while the final cut runs. */
  Reorient(tool:String, fromTool:String);
  Unload(slot:Int, tool:String);
  Retreat(tool:String);
  /** Checks the outfeed slot is empty (pneumatic), then sets the finished part down in it. */
  Deliver(slot:Int, tool:String, fromTool:String, returnToStage:Bool);
}

class TendingCyclePlanChecks {
  public static function run():Void {
    final a = DualArmGripperTool.TOOL_CHANNEL_A;
    final b = DualArmGripperTool.TOOL_CHANNEL_B;
    final plan = TendingCyclePlan.bearingBlocks();
    final requests = plan.transferRequests();
    final closed = [for (request in requests) if (request.role == TendingTransferRole.Inventory) request];
    final expected:Array<{site:TendingSite, tool:String}> = [
      {site: Infeed(0, 0), tool: a},
      {site: Infeed(0, 1), tool: b},
      {site: Outfeed(0, 0), tool: a},
      {site: Infeed(0, 2), tool: a},
      {site: Outfeed(0, 1), tool: b},
      {site: Infeed(1, 0), tool: b},
      {site: Outfeed(0, 2), tool: a},
      {site: Outfeed(1, 0), tool: a}
    ];
    if (requests.length != 35 || closed.length != expected.length)
      throw 'Four-part production needs calibration, look, inventory, tray approach, startup and vise routes, not ${requests.length}';
    for (index in 0...expected.length) {
      final actual = closed[index];
      final fixture = expected[index];
      if (!TendingPoses.sameOptionalSite(actual.site, fixture.site) || actual.tool != fixture.tool
        || actual.fromTool != fixture.tool
        || !TendingPoses.same(actual.from, Look(TendingCyclePlan.trayOf(fixture.site), 0))) {
        throw 'Wrong tray inventory transition $index: ${TendingPoses.name(actual.to)}/${actual.tool}/${actual.fromTool}';
      }
    }
    final looks = [for (request in requests) if (request.role == TendingTransferRole.TrayLook) request];
    if (looks.length != 6) throw 'Production needs six staging-to-look routes, not ${looks.length}';
    final legs = [for (request in requests) if (request.role == TendingTransferRole.Calibration) request];
    if (legs.length != TendingPoses.CALIBRATION_VIEWS + 1 || !TendingPoses.same(legs[0].from, Ready)
      || !TendingPoses.same(legs[legs.length - 1].to, Look(InfeedTray, 0))) {
      throw "Calibration must run from the ready posture through every view to the infeed look";
    }
    var cycles = 0;
    var unloads = 0;
    var deliveries = 0;
    var exchanges = 0;
    for (operation in plan.operations()) {
      switch operation {
        case StartCycle: cycles++;
        case Unload(_, _): unloads++;
        case Deliver(_, _, _, _): deliveries++;
        case Load(_, fromTool): if (fromTool != null) exchanges++;
        case _: {}
      }
    }
    if (cycles != 4 || unloads != 4 || deliveries != 4 || exchanges != 3)
      throw "Production sequence lost a cut, unload, delivery or dual-gripper exchange";
    if (plan.exchangeCount(a, b) != 2 || plan.exchangeCount(b, a) != 1)
      throw "Exchange ranking lost the production frequencies";
    if (!plan.retreatsAfterUnload(a) || plan.retreatsAfterUnload(b))
      throw "Final retreat payload state does not follow the production sequence";
    final reorientations:Array<{tool:String, fromTool:String}> = [];
    for (operation in plan.operations()) {
      switch operation {
        case Reorient(tool, fromTool): reorientations.push({tool: tool, fromTool: fromTool});
        case _: {}
      }
    }
    if (reorientations.length != 1 || reorientations[0].tool != a || reorientations[0].fromTool != b)
      throw "Final unload needs one explicit empty-tool staging transition from B to A";
    var closing = false;
    var deliveriesWhileClosing = 0;
    var leavesWhileClosing = 0;
    for (operation in plan.operations()) {
      switch operation {
        case RequestDoorClose:
          if (closing) throw "Door close requests cannot overlap";
          closing = true;
        case LeaveVise(_) | Retreat(_):
          if (!closing) throw "The arm leaves the vise only after asking for the door to close";
          leavesWhileClosing++;
        case DoorClosed:
          if (!closing) throw "Door confirmation needs its owning request";
          closing = false;
        case StartCycle:
          if (closing) throw "A cut cannot start before door-closed confirmation";
        case Deliver(_, _, _, returnToStage):
          if (closing) {
            if (returnToStage) throw "Only final delivery overlaps door closure";
            deliveriesWhileClosing++;
          }
        case _: {}
      }
    }
    if (closing || deliveriesWhileClosing != 1)
      throw "Final delivery overlaps closure and still confirms the closed door";
    if (leavesWhileClosing != 5) throw "Every vise exit overlaps its measured door closure";
    final reordered = TendingCyclePlan(2, 3, [5, 1]);
    final alternate =
      [for (request in reordered.transferRequests()) if (request.role == TendingTransferRole.Inventory) request];
    final sites:Array<TendingSite> = [Infeed(1, 2), Infeed(0, 1), Outfeed(1, 2), Outfeed(0, 1)];
    if (reordered.firstSlot != 5 || alternate.length != sites.length) throw "Reordered job lost its selected slots";
    for (index in 0...sites.length) {
      if (!TendingPoses.sameOptionalSite(alternate[index].site, sites[index]))
        throw "Production routes do not follow the selected row-major slot addresses";
    }
    reject(() -> TendingCyclePlan(2, 3, []));
    reject(() -> TendingCyclePlan(2, 3, [1, 1]));
    reject(() -> TendingCyclePlan(2, 3, [6]));
    final approaches = [for (request in requests) if (request.role == TendingTransferRole.TrayApproach) request];
    final starts = [for (request in requests) if (request.role == TendingTransferRole.Startup) request];
    if (approaches.length != 8 || starts.length != 1 || !TendingPoses.same(starts[0].from, Look(InfeedTray, 0))
      || !TendingPoses.same(starts[0].to, At(Infeed(0, 0), Clearance))) {
      throw "Production lost its approach or startup certificates";
    }
    for (index in 0...approaches.length) {
      final route = approaches[index];
      final fixture = expected[index];
      if (!TendingPoses.same(route.from, At(fixture.site, Clearance))
        || !TendingPoses.same(route.to, At(fixture.site, Approach)) || route.tool != fixture.tool
        || route.fromTool != fixture.tool || route.door != TendingTransferDoor.Closed) {
        throw "Tray approach certificate does not match its actual tool and endpoints";
      }
    }
    final closedDoor = [for (request in requests) if (request.door == TendingTransferDoor.Closed) request].length;
    if (closedDoor != 29) throw 'Production needs 29 closed-door routes, not $closedDoor';
    trace('Tending production plan passed: ${requests.length} requested transfers, $closedDoor closed-door routes');
  }

  static function reject(make:() -> TendingCyclePlan):Void {
    var refused = false;
    try {
      make();
    } catch (_:Exception) refused = true;
    if (!refused) throw "Invalid tending production was accepted";
  }
}

enum TendingTransferDoor {
  Open;
  Closed;
}
enum TendingTransferRole {
  /** Between the two empty-tool staging postures, with the door closed. */
  Reorientation;
  /** From a tray's look over it to a slot's clearance. */
  Inventory;
  TrayApproach;
  /** From the camera's last calibration view, its look over the infeed tray, to the first slot. */
  Startup;
  ViseEntry;
  Exchange;
  /** From the outside staging to the camera's look over a tray. */
  TrayLook;
  /** Between the camera's calibration views, from the ready posture to its look over the infeed tray. */
  Calibration;
}

/**
 * One certified path production needs. Its role, site and both tools identify it: the site is the tray slot or
 * vise end the path serves, and null only for the exchange between the two grippers.
 */
typedef TendingTransferRequest = {
  var role:TendingTransferRole;
  var site:Null<TendingSite>;
  var tool:String;
  var fromTool:String;
  /** The pose `fromTool` starts at; `to` is the pose `tool` ends at. */
  var from:TendingPose;
  var to:TendingPose;
  var door:TendingTransferDoor;
}

/** One production sequence owns both mission ordering and the paths it needs. */
class TendingCyclePlan {
  public final firstSlot:Int;
  final sequence:Array<TendingOperation>;

  public static function bearingBlocks():TendingCyclePlan return TendingCyclePlan(2, 3, [0, 1, 2, 3]);

  public static function electricBearingBlocks():TendingCyclePlan return TendingCyclePlan(2, 3, [0, 1, 2, 3], true);

  public function new(public final rows:Int, public final columns:Int, slots:Array<Int>,
      public final electricProcess:Bool = false) {
    if (rows < 1 || columns < 1 || slots == null || slots.length == 0)
      throw "Tending production needs a tray grid and at least one infeed slot";
    firstSlot = slots[0];
    final seen = Map<Int, Bool>();
    for (slot in slots) {
      if (slot < 0 || slot >= rows * columns || seen.exists(slot)) throw 'Invalid or repeated tending slot $slot';
      seen.set(slot, true);
    }
    var built:Array<TendingOperation>;
    if (electricProcess) {
      built = [
        Collect(firstSlot, toolFor(0), toolFor(0), true),
        OpenDoor,
        Unclamp,
        Load(toolFor(0), null),
        LeaveVise(toolFor(0)),
        Clamp,
        RequestDoorClose,
        DoorClosed,
        StartCycle
      ];
      for (cycle in 0...slots.length) {
        final slot = slots[cycle];
        final tool = toolFor(cycle);
        final hasNext = cycle + 1 < slots.length;
        final nextTool = hasNext ? toolFor(cycle + 1) : tool;
        if (hasNext) built.push(Collect(slots[cycle + 1], nextTool, tool, false));
        built.push(CycleReady);
        built.push(OpenDoor);
        built.push(Unload(slot, tool));
        built.push(Retreat(tool));
        if (hasNext) {
          built.push(Load(nextTool, null));
          built.push(LeaveVise(nextTool));
          built.push(Clamp);
        }
        built.push(RequestDoorClose);
        built.push(DoorClosed);
        if (hasNext) built.push(StartCycle);
        built.push(Deliver(slot, tool, nextTool, true));
      }
    } else {
      built = [
        Calibrate(toolFor(0)),
        Collect(firstSlot, toolFor(0), toolFor(0), true),
        OpenDoor,
        Unclamp,
        Load(toolFor(0), null),
        RequestDoorClose,
        LeaveVise(toolFor(0)),
        DoorClosed,
        StartCycle
      ];
      for (cycle in 0...slots.length) {
        final slot = slots[cycle];
        final tool = toolFor(cycle);
        final hasNext = cycle + 1 < slots.length;
        final unloadTool = hasNext ? tool : DualArmGripperTool.TOOL_CHANNEL_A;
        final nextTool = hasNext ? toolFor(cycle + 1) : unloadTool;
        if (hasNext) built.push(Collect(slots[cycle + 1], nextTool, tool, false));
        else if (unloadTool != tool) built.push(Reorient(unloadTool, tool));
        built.push(CycleReady);
        built.push(OpenDoor);
        built.push(Unload(slot, unloadTool));
        if (hasNext) built.push(Load(nextTool, tool));
        built.push(RequestDoorClose);
        built.push(hasNext ? LeaveVise(nextTool) : Retreat(unloadTool));
        if (hasNext) {
          built.push(DoorClosed);
          built.push(StartCycle);
        }
        built.push(Deliver(slot, unloadTool, nextTool, hasNext));
        if (!hasNext) built.push(DoorClosed);
      }
    }
    this.sequence = built;
  }

  public function operations():ReadonlyArray<TendingOperation> return sequence;

  /** Frequency comes from the authored sequence, rather than a pose-ranking constant. */
  public function exchangeCount(fromTool:String, tool:String):Int {
    var count = 0;
    for (operation in sequence) {
      switch operation {
        case Load(destination, source): if (source == fromTool && destination == tool) count++;
        case _: {}
      }
    }
    return count;
  }

  /** Only the final unload retreats carrying its finish instead of exchanging it. */
  public function retreatsAfterUnload(tool:String):Bool {
    for (operation in sequence) {
      switch operation {
        case Retreat(heldTool): if (heldTool == tool) return true;
        case _: {}
      }
    }
    return false;
  }
  public function rowOf(slot:Int):Int return (slot / columns).toInt();
  public function columnOf(slot:Int):Int return slot % columns;

  static function toolFor(cycle:Int):String return cycle % 2 == 0 ? DualArmGripperTool.TOOL_CHANNEL_A
    : DualArmGripperTool.TOOL_CHANNEL_B;

  public function infeedSite(slot:Int):TendingSite return Infeed(rowOf(slot), columnOf(slot));
  public function outfeedSite(slot:Int):TendingSite return Outfeed(rowOf(slot), columnOf(slot));

  /** Whether two requests name the same certified path. */
  public static function sameRequest(a:TendingTransferRequest, b:TendingTransferRequest):Bool
    return a.role == b.role && TendingPoses.sameOptionalSite(a.site, b.site) && a.tool == b.tool
      && a.fromTool == b.fromTool && TendingPoses.same(a.from, b.from) && TendingPoses.same(a.to, b.to);

  /** The order the camera calibrates in: its tilted views, then its straight-down look, which it measures from too. */
  public static function calibrationViews():Array<Int>
    return [for (view in 1...TendingPoses.CALIBRATION_VIEWS + 1) view].concat([0]);

  public static function trayOf(site:TendingSite):TendingTray return switch site {
    case Infeed(_, _): InfeedTray;
    case Outfeed(_, _): OutfeedTray;
    case _: throw "A vise is no tray";
  };

  /** The staging route to the camera's look over `tray`, from `fromTool`'s staging posture, for `tool`'s work there. */
  public static function trayLook(tray:TendingTray, tool:String, fromTool:String):TendingTransferRequest return {
    role: TrayLook,
    site: null,
    tool: tool,
    fromTool: fromTool,
    from: Guide(OutsideStaging),
    to: Look(tray, 0),
    door: Closed
  };

  /** From the look over a slot's tray to that slot's clearance. */
  public static function inventory(site:TendingSite, tool:String):TendingTransferRequest return {
    role: Inventory,
    site: site,
    tool: tool,
    fromTool: tool,
    from: Look(trayOf(site), 0),
    to: At(site, Clearance),
    door: Closed
  };

  public static function startup(site:TendingSite, tool:String):TendingTransferRequest return {
    role: Startup,
    site: site,
    tool: tool,
    fromTool: tool,
    from: Look(InfeedTray, 0),
    to: At(site, Clearance),
    door: Closed
  };

  /** One leg of the calibration views: from the ready posture or view `view`, to view `next`. */
  public static function calibration(view:Null<Int>, next:Int, tool:String):TendingTransferRequest return {
    role: Calibration,
    site: null,
    tool: tool,
    fromTool: tool,
    from: view == null ? Ready : Look(InfeedTray, view),
    to: Look(InfeedTray, next),
    door: Closed
  };

  public static function trayApproachRoute(site:TendingSite, tool:String):TendingTransferRequest return {
    role: TrayApproach,
    site: site,
    tool: tool,
    fromTool: tool,
    from: At(site, Clearance),
    to: At(site, Approach),
    door: Closed
  };

  public static function viseEntry(site:TendingSite, tool:String):TendingTransferRequest return {
    role: ViseEntry,
    site: site,
    tool: tool,
    fromTool: tool,
    from: Guide(OutsideStaging),
    to: At(site, Approach),
    door: Open
  };

  public static function reorientation(tool:String, fromTool:String):TendingTransferRequest return {
    role: Reorientation,
    site: null,
    tool: tool,
    fromTool: fromTool,
    from: Guide(OutsideStaging),
    to: Guide(OutsideStaging),
    door: Closed
  };

  public static function exchange(tool:String, fromTool:String):TendingTransferRequest return {
    role: Exchange,
    site: null,
    tool: tool,
    fromTool: fromTool,
    from: At(Vise, Approach),
    to: At(ViseLoad, Approach),
    door: Open
  };

  /** Every exported move consumes one of these complete, conservatively checked paths. */
  public function transferRequests():Array<TendingTransferRequest> {
    final result:Array<TendingTransferRequest> = [];
    for (operation in sequence) {
      switch operation {
        case Calibrate(tool):
          var previous:Null<Int> = null;
          for (view in calibrationViews()) {
            add(result, calibration(previous, view, tool));
            previous = view;
          }
        case Collect(slot, tool, fromTool, initial):
          final site = infeedSite(slot);
          if (initial) add(result, startup(site, tool));
          // Every collection returns through the infeed look to its staging; later ones also arrive that way.
          add(result, trayLook(InfeedTray, tool, fromTool));
          add(result, inventory(site, tool));
          add(result, trayApproachRoute(site, tool));
        case Load(tool, fromTool):
          // Loading always leaves through this route, including after an exchange.
          add(result, viseEntry(ViseLoad, tool));
          if (fromTool != null) add(result, exchange(tool, fromTool));
        case LeaveVise(tool): add(result, viseEntry(ViseLoad, tool));
        case Unload(_, tool): add(result, viseEntry(Vise, tool));
        case Retreat(tool): add(result, viseEntry(Vise, tool));
        case Reorient(tool, fromTool): add(result, reorientation(tool, fromTool));
        case Deliver(slot, tool, fromTool, _):
          final site = outfeedSite(slot);
          add(result, trayLook(OutfeedTray, tool, fromTool));
          add(result, inventory(site, tool));
          add(result, trayApproachRoute(site, tool));
        case _: {}
      }
    }
    return result;
  }

  static function add(result:Array<TendingTransferRequest>, request:TendingTransferRequest):Void {
    for (previous in result) {
      if (sameRequest(previous, request)) {
        if (previous.door != request.door)
          throw 'Conflicting tending certificate for ${TendingPoses.name(request.to)}';
        return;
      }
    }
    result.push(request);
  }
}
