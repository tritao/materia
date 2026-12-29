import TendingCyclePlan.TendingOperation;
import TendingElectricRecords;
import materia.cnc.controller.RobotInterface;
import materia.cnc.controller.RobotInterfaceInput;
import materia.cnc.controller.RobotInterfaceOutputs;
import materia.machine.robotics.DualArmGripperTool;
import materia.project.CanonicalJson;
import std.json.JsonValue;

/** The outcome of one simulated sequence; which fields accompany `passed` depends on whether a fault was injected. */
typedef TendingCycleSimulationResult = {
  var passed:Bool;
  @:optional var injectedGraspFailureStopped:Bool;
  @:optional var viseRemainsClamped:Bool;
  @:optional var companionPayloadRetained:Bool;
  @:optional var injectedFaultStopped:Bool;
  @:optional var payloadRetained:Bool;
  @:optional var automaticRetry:Bool;
  @:optional var machiningCycles:Int;
  @:optional var deliveredParts:Int;
  @:optional var operations:Int;
  @:optional var guardedActions:Int;
  @:optional var finalRobotParked:Bool;
  @:optional var plcAlarms:Int;
  @:optional var events:Array<JsonValue>;
  @:optional var scope:String;
}

/** Discrete process simulation consuming geometric certificates and the real CNC PLC. No hardware I/O. */
class TendingElectricCycleSimulation {
  final held:Map<String, Int> = [];
  final delivered:Map<Int, Bool> = [];
  final finished:Map<Int, Bool> = [];
  final collected:Map<Int, Bool> = [];
  final plc = RobotInterface();
  final events:Array<JsonValue> = [];
  var part:Null<Int> = null;
  var doorOpen = false;
  var closing = false;
  var clamped = false;
  var running = false;
  var inside = false;
  var parked = true;
  var cuts = 0;
  var guards = 0;
  var injected = false;
  public function new(final cases:Map<String, TendingReviewedCase>, doorCertified:Bool) {
    if (!doorCertified) throw "Door sweep certificate is required";
  }
  static function side(tool:String):String return if (tool
    == DualArmGripperTool.TOOL_CHANNEL_A) "a" else if (tool == DualArmGripperTool.TOOL_CHANNEL_B) "b"
    else throw "Unknown tool";
  function require(value:Bool, message:String):Void {
    if (!value) throw message;
  }
  function tick(request:Int = 0, complete:Bool = false):RobotInterfaceOutputs {
    final output = plc.update(RobotInterfaceInput({
      requestDoorOpen: request == 1,
      requestDoorClose: request == 2,
      requestClamp: request == 3,
      requestUnclamp: request == 4,
      cycleStart: request == 5,
      clear: !inside,
      faultReset: false,
      doorOpen: doorOpen,
      doorClosed: !doorOpen,
      clamped: clamped,
      unclamped: !clamped,
      partPresent: part != null,
      spindleStopped: !running,
      axesAtLoad: !running,
      cycleComplete: complete,
      toolChangeRequired: false
    }),
      0.01);
    require(output.alarm == 0, 'PLC interlock alarm ${output.alarm}');
    return output;
  }
  function route(station:String, tool:String):TendingReviewedCase {
    final row = cases.get(station + "/" + side(tool));
    if (row == null) throw "Missing route";
    final plan = row.plan;
    final withdrawal = plan.withdrawal;
    require(plan.transfer.found && plan.approachStateTransferClear, "Uncertified transfer");
    require(plan.constrainedApproachClear || plan.requiresGuardedContact, "Blocked approach");
    require(withdrawal != null && withdrawal.freeEdgesClear, "Blocked withdrawal");
    require(row.jawStrokeClear, "Uncertified jaw stroke");
    return row;
  }
  function guard(row:TendingReviewedCase, separating:Bool, inject:Bool = false):Void {
    final withdrawal = row.plan.withdrawal;
    if (withdrawal == null) throw "Blocked withdrawal";
    final needed = separating ? withdrawal.guardedEdges.length > 0 : row.plan.requiresGuardedContact;
    if (!needed && !inject) return;
    final limits = row.guardLimits;
    final maxTravelMm = separating ? limits.withdrawal.maxTravelMm : limits.approach.maxTravelMm;
    final expected = limits.expectedContacts;
    final action = TendingGuardedAction(expected,
      Math.max(0.12, maxTravelMm),
      90,
      null,
      null,
      limits.approach.requireContactAtArrival != false);
    action.observe({
      dt: 0.01,
      travelMm: 0,
      contacts: if (inject) ["unexpected robot/fixture"] else if (separating) [expected[0]] else [],
      penetrationMm: 0,
      arrived: false,
      separating: separating
    });
    if (!action.stopped) {
      action.observe({
        dt: 0.01,
        travelMm: Math.min(action.maxTravelMm, maxTravelMm),
        contacts: separating ? [] : [expected[0]],
        penetrationMm: 0,
        arrived: true,
        separating: separating
      });
    }
    if (inject) injected = true;
    require(action.complete && !action.stopped, 'Guarded action stopped: ${action.failure}');
    guards++;
  }
  function withdraw(row:TendingReviewedCase):Void {
    guard(row, true);
    inside = false;
    parked = true;
    tick();
  }
  public function run(injectLoadFailure:Bool = false, injectGraspFailure:Bool = false):TendingCycleSimulationResult {
    final production = TendingCyclePlan.electricBearingBlocks();
    tick();
    try {
      for (operation in production.operations()) {
        switch (operation) {
          case Collect(slot, tool, _, _):
            require(parked && !closing && !doorOpen && !held.exists(side(tool)) && !collected.exists(slot),
              "Invalid collect state");
            final row = route('infeedTray-${production.rowOf(slot)}-${production.columnOf(slot)}', tool);
            guard(row, false);
            held.set(side(tool), slot);
            collected.set(slot, true);
            withdraw(row);
          case OpenDoor:
            require(parked && !running && !closing, "Door open requires parked robot and stopped CNC");
            tick(1);
            doorOpen = true;
            tick();
          case Unclamp:
            require(doorOpen && !running, "Unclamp interlock");
            tick(4);
            clamped = false;
            tick();
          case Load(tool, fromTool):
            require(parked && doorOpen && !closing && !clamped && part == null && held.exists(side(tool))
              && fromTool == null,
              "Invalid electric load state");
            final row = route("vise-load", tool);
            inside = true;
            parked = false;
            tick();
            guard(row, false, injectLoadFailure && !injected);
            part = held.get(side(tool));
            held.remove(side(tool)); // Full release stroke certified before changing ownership.
          case LeaveVise(tool):
            require(inside && part != null && !clamped && !held.exists(side(tool)), "Release must precede withdrawal");
            withdraw(route("vise-load", tool));
          case Clamp:
            require(parked && doorOpen && part != null && !running && !closing,
              "Clamp must follow withdrawal and precede door closure");
            tick(3);
            clamped = true;
            tick();
          case RequestDoorClose:
            require(parked && !inside && doorOpen && !closing && !running && (part == null || clamped),
              "Unsafe door request");
            tick(2);
            closing = true;
          case DoorClosed:
            require(closing && parked, "Door confirmation without parked robot/request");
            doorOpen = false;
            closing = false;
            tick();
          case StartCycle:
            require(parked && !doorOpen && !closing && clamped && part != null && !running, "Invalid CNC start");
            require(tick(5).startCycle, "PLC refused cycle start");
            running = true;
            cuts++;
            tick();
          case CycleReady:
            require(running && clamped && part != null, "Cycle completion without stock");
            finished.set(part ?? throw Exception("Cycle completion without stock"), true);
            running = false;
            require(tick(0, true).cycleComplete, "PLC did not acknowledge cut completion");
            tick();
          case Unload(slot, tool):
            require(parked
              && doorOpen && !running && clamped && part == slot && finished.exists(slot) && !held.exists(side(tool)),
              "Invalid unload state");
            final row = route("vise-seat", tool);
            inside = true;
            parked = false;
            tick();
            guard(row, false);
            // Grasp feedback completes while the vise still holds the part; no motion until unclamped.
            if (injectGraspFailure && !injected) {
              injected = true;
              throw "grasp confirmation timeout";
            }
            events.push(CanonicalJson.toJsonValue({
              phase: "grasp confirmed before unclamp",
              slot: slot,
              tool: side(tool)
            }));
            tick(4);
            clamped = false;
            tick();
            held.set(side(tool), slot);
            part = null;
            tick();
          case Retreat(tool):
            require(inside && held.exists(side(tool)) && !clamped, "Pickup withdrawal before confirmed grasp/unclamp");
            withdraw(route("vise-seat", tool));
          case Deliver(slot, tool, _, returnToPark):
            require(parked && !closing && !doorOpen && held.get(side(tool)) == slot
              && held.exists(side(tool)) && finished.exists(slot) && !delivered.exists(slot) && returnToPark,
              "Invalid delivery state");
            final row = route('outfeedTray-${production.rowOf(slot)}-${production.columnOf(slot)}', tool);
            guard(row, false);
            held.remove(side(tool));
            delivered.set(slot, true);
            withdraw(row);
          case Calibrate(_) | Reorient(_, _):
            throw 'Unexpected pneumatic camera/reorientation operation in electric tending cycle: $operation';
        }
        events.push(CanonicalJson.toJsonValue({
          operation: '$operation',
          parked: parked,
          doorOpen: doorOpen,
          clamped: clamped,
          machineStock: part,
          heldA: held.get("a"),
          heldB: held.get("b"),
          running: running
        }));
      }
    } catch (error:Exception) {
      if (injectGraspFailure && injected) {
        require(clamped && part == 0 && !held.exists("a") && held.exists("b") && held.get("b") == 1 && cuts == 1,
          "Grasp failure opened the vise or lost a part");
        return {
          passed: true,
          injectedGraspFailureStopped: true,
          viseRemainsClamped: true,
          companionPayloadRetained: true,
          automaticRetry: false,
          events: events
        };
      }
      if (!injectLoadFailure || !injected) throw error;
      require(held.exists("a") && held.get("a") == 0 && part == null && cuts == 0 && !clamped,
        "Contact fault lost or released payload");
      return {passed: true, injectedFaultStopped: true, payloadRetained: true, automaticRetry: false, events: events};
    }
    require(!injectLoadFailure && !injectGraspFailure
      && cuts == 4 && part == null && !running && parked && !doorOpen && !held.exists("a") && !held.exists("b"),
      "Cycle did not finish in a safe final model state");
    for (slot in [0, 1, 2, 3]) require(delivered.exists(slot) && finished.exists(slot), "Production lost a part");
    return {
      passed: true,
      machiningCycles: cuts,
      deliveredParts: 4,
      operations: production.operations().length,
      guardedActions: guards,
      finalRobotParked: parked,
      plcAlarms: 0,
      events: events,
      scope: "Discrete stock ownership, jaw-state completion, certified access/withdrawal, guarded action supervisor and real CNC PLC; no rigid-body dynamics or hardware I/O"
    };
  }
}
