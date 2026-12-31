package tests;

import eoat.EndEffectorExample;
import materia.cadbridge.robot.EndEffectorControlBinding;
import materia.cadbridge.robot.EndEffectorRuntimeBridge;
import materia.machine.fluid.pneumatic.SuctionCup;
import materia.machine.fluid.pneumatic.VacuumControlValve;
import materia.machine.fluid.pneumatic.VacuumGenerator;
import materia.machine.fluid.pneumatic.VacuumPressureSensor;
import materia.machine.robotics.EndEffector;
import materia.machine.robotics.EndEffectorSet;
import materia.machine.robotics.ParallelGripperSpec;
import materia.machine.welding.WeldingTorch;
import materia.robot.core.SensorFrame;
import materia.robot.execution.FiredProcessEvent;
import materia.robot.execution.ProcessEventValue;
import materia.robot.tool.SimulatedGripper;
import materia.robot.tool.SimulatedVacuum;
import materia.robot.tool.ToolRuntimeSelection;
import std.Int64;
import tests.CadBridgeFixtures.BridgeEndEffectorPart;
import tests.CadBridgeFixtures.BridgeRuntimePart;
import tests.CadBridgeFixtures.BridgeServiceSourcePart;
import tests.CadBridgeFixtures.BridgeWelderSourcePart;
import tests.CadBridgeTestSupport.check;

/** Runtime tools, control bindings, changer locks and torch channels derived from end effector assemblies. */
class EndEffectorRuntimeBridgeTests {
  public static function run():Void {
    testEndEffectorRuntimeBridge();
    testDerivedRuntimeBindings();
    testSharedChangerLock();
    testTorchBindings();
  }

  static function testEndEffectorRuntimeBridge():Void {
    final set = EndEffectorSet();
    set.addComponent("base", BridgeEndEffectorPart());
    set.mount("base", "mount");
    set.changer("coupling", "base", "contact", []);
    for (kind in ["cup", "gripper", "combo"]) {
      final endEffector = EndEffector();
      endEffector.addComponent("body", BridgeRuntimePart(kind != "cup", kind != "gripper"));
      endEffector.mount("body", "mount");
      endEffector.workingFrame("contact", "body", "contact", true);
      if (kind != "cup") {
        endEffector.connectPorts("open-feed", "body", "openSupply", "body", "open");
        endEffector.connectPorts("close-feed", "body", "closeSupply", "body", "close");
      }
      if (kind != "gripper") endEffector.connectPorts("vacuum-feed", "body", "vacuumSupply", "body", "vacuum");
      set.addTool(kind, endEffector);
    }

    final cup = EndEffectorRuntimeBridge.toRuntime(set,
      "cup",
      "contact",
      [EndEffectorControlBinding.Vacuum("cup.vacuum", "tool/body", "vacuum")]);
    final gripper = EndEffectorRuntimeBridge.toRuntime(set,
      "gripper",
      "contact",
      [EndEffectorControlBinding.Gripper("gripper.close", "tool/body", "open", "close")]);
    check(cup.tool.id == "cup/contact" && gripper.tool.id == "gripper/contact" && cup.tool.id != gripper.tool.id,
      "configuration creates a distinct mounted tool ID");
    check(cup.tool.mass < gripper.tool.mass
      && cup.tool.flangeTTcp.translation().z < gripper.tool.flangeTTcp.translation().z,
      "configuration selects its own mass and TCP");
    final cupVacuum = cup.vacuum;
    final gripperActuator = gripper.gripper;
    check(cupVacuum != null && cup.gripper == null && gripperActuator != null && gripper.vacuum == null,
      "configuration selects only its bound runtime capabilities");
    if (cupVacuum == null || gripperActuator == null) throw "Missing expected runtime capabilities";
    check(cup.channelDeclarations().length == 1 && cup.channelDeclarations()[0].id == "cup.vacuum"
      && gripper.channelDeclarations().length == 1 && gripper.channelDeclarations()[0].id == "gripper.close",
      "configuration selects its own process channel bindings");
    final selected = ToolRuntimeSelection();
    selected.select(cup, Int64.ofInt(0));
    selected.apply(FiredProcessEvent(Int64.ofInt(1),
      "cup.vacuum",
      ProcessEventValue.Digital(true),
      Int64.ofInt(100),
      Int64.ofInt(110),
      1));
    check(cupVacuum.isEnabled() && !cupVacuum.isHolding(), "active vacuum command waits for pressure feedback");
    final cupSensor = cast(cupVacuum, SimulatedVacuum);
    cupSensor.observeVacuumKpa(45, Int64.ofInt(120));
    check(cupVacuum.isHolding(), "active vacuum configuration accepts pressure feedback");
    selected.select(gripper, Int64.ofInt(150));
    check(!cupVacuum.isHolding() && selected.active() == gripper,
      "switching releases the old tool and selects the new runtime");
    selected.apply(FiredProcessEvent(Int64.ofInt(2),
      "gripper.close",
      ProcessEventValue.Digital(true),
      Int64.ofInt(200),
      Int64.ofInt(210),
      1));
    check(!gripperActuator.isOpen() && !gripperActuator.isGrasped(),
      "selected gripper command waits for contact feedback");
    final gripperSensor = cast(gripperActuator, SimulatedGripper);
    gripperSensor.observeContact(true, Int64.ofInt(220));
    check(gripperActuator.isGrasped(), "selected gripper configuration accepts contact feedback");
    var rejected = false;
    try selected.apply(FiredProcessEvent(Int64.ofInt(2),
      "cup.vacuum",
      ProcessEventValue.Digital(true),
      Int64.ofInt(300),
      Int64.ofInt(310),
      1)) catch (_:Exception) rejected = true;
    check(rejected, "inactive configuration channels are not bound");
    rejected = false;
    try EndEffectorRuntimeBridge.toRuntime(set,
      "cup",
      "contact",
      [EndEffectorControlBinding.Gripper("wrong", "tool/body", "open", "close")]) catch (_:Exception) rejected = true;
    check(rejected, "binding a capability to missing actuator ports is rejected");
    final combo = EndEffectorRuntimeBridge.toRuntime(set,
      "combo",
      "contact",
      [
        EndEffectorControlBinding.Gripper("combo.close", "tool/body", "open", "close"),
        EndEffectorControlBinding.Vacuum("combo.vacuum", "tool/body", "vacuum")
      ]);
    check(combo.gripper != null && combo.vacuum != null && combo.channelDeclarations().length == 2,
      "one coupled end effector can bind gripper and vacuum together");
  }

  static function testDerivedRuntimeBindings():Void {
    final generic = EndEffectorExample.build();
    final derived = EndEffectorRuntimeBridge.toRuntimeFromDesign(generic, "short", "contact");
    final derivedLock = derived.runtime.changerLock;
    check(derived.runtime.vacuum != null && derivedLock != null
      && derived.runtime.channelDeclarations().length == 2 && derived.bindings.vacuumSensorId == null,
      "generic EOAT derives vacuum and changer lock outputs from ports");
    if (derivedLock == null) throw "Missing derived changer lock";
    final selected = ToolRuntimeSelection();
    selected.select(derived.runtime, Int64.ofInt(0));
    selected.apply(FiredProcessEvent(Int64.ofInt(1),
      "short/robot/master.lock",
      ProcessEventValue.Digital(false),
      Int64.ofInt(1),
      Int64.ofInt(2),
      1));
    check(!derivedLock.observation().locked, "declared changer lock accepts release command");
    selected.select(null, Int64.ofInt(3));
    check(selected.active() == null && derivedLock.observation().locked
      && derivedLock.observation().toolId == "short",
      "software deselection safes the lock without claiming physical tool detachment");

    final set = EndEffectorSet();
    set.addComponent("base", BridgeServiceSourcePart());
    set.mount("base", "mount");
    set.exposePort("coupledAir", "base", "air");
    set.exposePort("valveCommand", "base", "valveCommand");
    set.changer("manual",
      "base",
      "contact",
      [{robot: "coupledAir", tool: "air"}, {robot: "valveCommand", tool: "valveCommand"}]);
    final effector = EndEffector();
    effector.addComponent("generator", VacuumGenerator());
    effector.addComponent("valve", VacuumControlValve(6));
    effector.addComponent("sensor", VacuumPressureSensor(6));
    effector.addComponent("cup", SuctionCup(25, 18));
    effector.mount("generator", "mount");
    effector.addMate("valve-seat", "fixed", "generator", "mount", "valve", "mount");
    effector.addMate("sensor-seat", "fixed", "generator", "mount", "sensor", "mount");
    effector.addMate("cup-seat", "fixed", "generator", "mount", "cup", "mount");
    effector.connectPorts("valve-feed", "generator", "vacuum", "valve", "vacuumIn");
    effector.connectPorts("pressure-feed", "valve", "vacuumOut", "sensor", "vacuumIn");
    effector.connectPorts("cup-feed", "sensor", "vacuumOut", "cup", "vacuum");
    effector.exposePort("air", "generator", "air");
    effector.exposePort("valveCommand", "valve", "control");
    effector.workingFrame("contact", "cup", "contact", true);
    set.addTool("sensor", effector);
    final sensed = EndEffectorRuntimeBridge.toRuntimeFromDesign(set, "sensor", "contact");
    final sensedVacuumSensorId = sensed.bindings.vacuumSensorId;
    final sensedVacuum = sensed.runtime.vacuum;
    check(sensedVacuumSensorId == "sensor/tool/sensor.pressureSignal"
      && sensedVacuum != null && sensed.runtime.channelDeclarations()[0].id == "sensor/tool/valve.enable",
      "pressure sensor and explicit vacuum valve derive feedback and command IDs");
    if (sensedVacuumSensorId == null || sensedVacuum == null) throw "Missing derived vacuum sensor or runtime";
    final sensorSelection = ToolRuntimeSelection();
    final sensorAdapter = EndEffectorRuntimeBridge.bindSensors(sensorSelection, sensed);
    sensorSelection.select(sensed.runtime, Int64.ofInt(0));
    sensorSelection.apply(FiredProcessEvent(Int64.ofInt(1),
      "sensor/tool/valve.enable",
      ProcessEventValue.Digital(true),
      Int64.ofInt(1),
      Int64.ofInt(2),
      1));
    final frame = SensorFrame(sensedVacuumSensorId, "tool_vacuum_kpa", "tool", Int64.ofInt(1), Int64.ofInt(3), [45.0], {
      receivedTimestampNs: Int64.ofInt(3),
      linkId: "",
      sourceClockId: "robotkit.monotonic"
    });
    check(sensorAdapter.apply(frame) && sensedVacuum.isHolding(),
      "derived pressure sensor feeds active vacuum capability");

    final gripperSet = EndEffectorSet();
    gripperSet.addComponent("base", BridgeServiceSourcePart());
    gripperSet.mount("base", "mount");
    gripperSet.exposePort("open", "base", "open");
    gripperSet.exposePort("close", "base", "close");
    gripperSet.exposePort("air", "base", "air");
    gripperSet.changer("manual",
      "base",
      "contact",
      [{robot: "open", tool: "openAir"}, {robot: "close", tool: "closeAir"}, {robot: "air", tool: "compressedAir"}]);
    final gripperTool = EndEffector();
    gripperTool.include("gripper", materia.machine.robotics.ParallelGripper(ParallelGripperSpec(40, 60, 60, 12)));
    gripperTool.mount("gripper/body", "mount");
    gripperTool.exposePort("openAir", "gripper/body", "open");
    gripperTool.exposePort("closeAir", "gripper/body", "close");
    gripperTool.workingFrame("contact", "gripper/body", "tcp", true);
    gripperTool.addComponent("valve", materia.machine.fluid.pneumatic.SolenoidValve(true, false));
    gripperTool.addMate("valve-seat", "fixed", "gripper/body", "valveSeat", "valve", "mount");
    gripperTool.connectPorts("cylinder-a", "valve", "A", "gripper/cylinder", "A");
    gripperTool.connectPorts("cylinder-b", "valve", "B", "gripper/cylinder", "B");
    gripperTool.exposePort("compressedAir", "valve", "P");
    gripperSet.addTool("gripper", gripperTool);
    final derivedGripper = EndEffectorRuntimeBridge.toRuntimeFromDesign(gripperSet, "gripper", "contact");
    check(derivedGripper.runtime.gripper != null
      && derivedGripper.runtime.channelDeclarations()[0].id == "gripper/tool/gripper/body.close",
      "gripper valve command derives from declared open and close ports");
  }

  static function testSharedChangerLock():Void {
    final set = EndEffectorExample.build();
    final staleLock = materia.robot.tool.SimulatedChangerLock("short");
    var staleRejected = false;
    try EndEffectorRuntimeBridge.toChangerRuntimeFromDesign(set,
      "contact",
      "short",
      Int64.ofInt(11),
      Int64.ofInt(10),
      null,
      staleLock) catch (error:Exception) staleRejected = '$error'.contains("stale");
    check(staleRejected, "CAD changer factory rejects stale initial lock and identity feedback");
    final changer = EndEffectorRuntimeBridge.toChangerRuntimeFromDesign(set,
      "contact",
      "short",
      Int64.ofInt(0),
      Int64.ofInt(10));
    final shortBundle = changer.tools.get("short");
    final longBundle = changer.tools.get("long");
    if (shortBundle == null || longBundle == null) throw "CAD changer factory omitted one of its declared tools";
    final checkedShortBundle = shortBundle;
    final checkedLongBundle = longBundle;
    check(changer.selection.active() == checkedShortBundle.runtime
      && checkedShortBundle.runtime.changerLock == changer.lock
      && checkedLongBundle.runtime.changerLock == changer.lock,
      "CAD changer factory builds every tool on one measured lock and selects its declared initial tool");
    changer.transaction.begin("long", Int64.ofInt(0));
    final simulatedLock = cast(changer.lock, materia.robot.tool.SimulatedChangerLock);
    changer.transaction.confirmUnlocked(Int64.ofInt(1));
    simulatedLock.detachTool(Int64.ofInt(2));
    changer.transaction.confirmDetached(Int64.ofInt(2));
    simulatedLock.attachTool("long", Int64.ofInt(3));
    changer.transaction.confirmAttached(Int64.ofInt(3));
    changer.transaction.confirmLocked(Int64.ofInt(3));
    check(changer.selection.active() == checkedLongBundle.runtime
      && checkedLongBundle.runtime.tool.flangeTTcp.translation().z
      != checkedShortBundle.runtime.tool.flangeTTcp.translation().z && simulatedLock.observation().toolId == "long",
      "confirmed CAD tool exchange switches the live runtime TCP with measured physical identity");

    final independentShort = EndEffectorRuntimeBridge.toRuntimeFromDesign(set, "short", "contact").runtime;
    final independentLong = EndEffectorRuntimeBridge.toRuntimeFromDesign(set, "long", "contact").runtime;
    final independentSelection = ToolRuntimeSelection();
    independentSelection.select(independentShort, Int64.ofInt(5));
    var rejected = false;
    try independentSelection.select(independentLong,
      Int64.ofInt(6)) catch (error:Exception) rejected = '$error'.contains("share one changer lock");
    check(rejected && independentSelection.active() == independentShort,
      "separate per-configuration lock simulations cannot masquerade as one changer");

    final lock = materia.robot.tool.SimulatedChangerLock("short");
    final shortTool = EndEffectorRuntimeBridge.toRuntimeFromDesign(set, "short", "contact", null, lock).runtime;
    final longTool = EndEffectorRuntimeBridge.toRuntimeFromDesign(set, "long", "contact", null, lock).runtime;
    check(shortTool.changerLock == lock && longTool.changerLock == lock,
      "interchangeable configurations share the physical changer lock");
    final foreignClockLock = materia.robot.tool.SimulatedChangerLock("short", "cell.device");
    final foreignClockTool = EndEffectorRuntimeBridge.toRuntimeFromDesign(set,
      "short", "contact", null, foreignClockLock).runtime;
    final foreignClockSelection = ToolRuntimeSelection();
    rejected = false;
    try foreignClockSelection.select(foreignClockTool,
      Int64.ofInt(5)) catch (error:Exception) rejected = '$error'.contains("does not match selection clock");
    check(rejected, "tool selection rejects changer feedback from another clock");

    final selection = ToolRuntimeSelection();
    selection.select(shortTool, Int64.ofInt(10));
    selection.beginProcess("short:qualification");
    check(selection.activeProcessToolId() == "short", "process ownership captures the physical changer tool identity");
    selection.finishProcess("short:qualification");
    selection.apply(FiredProcessEvent(Int64.ofInt(1),
      "short/robot/master.lock",
      ProcessEventValue.Digital(false),
      Int64.ofInt(11),
      Int64.ofInt(11),
      1));
    rejected = false;
    try selection.select(longTool,
      Int64.ofInt(12)) catch (error:Exception) rejected = '$error'.contains("state reports engagement");
    check(rejected && selection.active() == shortTool && !lock.observation().locked,
      "unlocked changer state prevents premature TCP and capability selection");
    lock.detachTool(Int64.ofInt(12));
    lock.attachTool("wrong", Int64.ofInt(13));
    selection.apply(FiredProcessEvent(Int64.ofInt(2),
      "short/robot/master.lock",
      ProcessEventValue.Digital(true),
      Int64.ofInt(14),
      Int64.ofInt(14),
      1));
    rejected = false;
    try selection.select(longTool,
      Int64.ofInt(15)) catch (error:Exception) rejected = '$error'.contains("selection requested");
    check(rejected && selection.active() == shortTool,
      "locked changer with the wrong measured identity cannot select another TCP");
    selection.apply(FiredProcessEvent(Int64.ofInt(3),
      "short/robot/master.lock",
      ProcessEventValue.Digital(false),
      Int64.ofInt(16),
      Int64.ofInt(16),
      1));
    lock.detachTool(Int64.ofInt(17));
    lock.attachTool("long", Int64.ofInt(18));
    selection.apply(FiredProcessEvent(Int64.ofInt(4),
      "short/robot/master.lock",
      ProcessEventValue.Digital(true),
      Int64.ofInt(19),
      Int64.ofInt(19),
      1));
    rejected = false;
    try selection.select(longTool,
      Int64.ofInt(18)) catch (error:Exception) rejected = '$error'.contains("newer than the tool selection event");
    check(rejected, "tool selection rejects changer feedback newer than its event time");
    selection.select(longTool, Int64.ofInt(20));
    check(selection.active() == longTool && lock.observation().locked && lock.observation().toolId == "long",
      "tool configuration changes only after the shared lock state reports engaged");
  }

  /** A welding torch derives an arc control, bound to its signal inlet, and its other channels. */
  static function testTorchBindings():Void {
    final services = ["power", "gas", "wire", "control"];
    final set = EndEffectorSet();
    set.addComponent("base", BridgeWelderSourcePart());
    set.mount("base", "mount");
    for (name in services) set.exposePort(name, "base", name);
    set.changer("manual", "base", "contact", [for (name in services) {
      robot: name, tool: name
    }]);
    final tool = EndEffector();
    tool.addComponent("torch", WeldingTorch(45));
    tool.mount("torch", "robot");
    for (name in services) tool.exposePort(name, "torch", name);
    tool.workingFrame("tcp", "torch", "tcp", true);
    set.addTool("weld", tool);
    final bindings = EndEffectorRuntimeBridge.deriveBindings(set, "weld");
    check(bindings.controls.length == 1 && bindings.vacuumSensorId == null,
      "a torch derives one control and no vacuum sensor");
    switch bindings.controls[0] {
      case Arc(channel, instanceId, controlPort):
        check(channel == "weld/tool/torch.arc" && instanceId == "tool/torch" && controlPort == "control",
          "the arc control is the torch's trigger channel on its signal inlet");
      case _:
        check(false, "a torch derives an arc binding");
    }
    final derived = materia.cadbridge.robot.EndEffectorControls.derive(set.configuration("weld"), "weld");
    check(derived.arcs.length == 1 && derived.arcs[0].wireSpeedChannel == "weld/tool/torch.wire_speed"
      && derived.arcs[0].voltageChannel == "weld/tool/torch.voltage"
      && derived.arcs[0].sensor == "weld/tool/torch.weld" && derived.arcs[0].tcpConnector == "tcp",
      "the torch's analogue channels and weld sensor are named after its member");
    final runtime = EndEffectorRuntimeBridge.toRuntimeFromDesign(set, "weld", "tcp");
    check(runtime.runtime.gripper == null
      && runtime.runtime.vacuum == null && runtime.runtime.channelDeclarations().length == 0,
      "the arc is worked by the robot's welder, so the kinematic tool runtime declares no channel for it");
  }
}
