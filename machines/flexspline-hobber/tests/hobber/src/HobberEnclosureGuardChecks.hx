import materia.cad.modeling.AssemblyModel;
import materia.machine.enclosure.SlidingDoor;
import materia.process.guard.EnclosureGuard.GuardFault;
import materia.process.guard.EnclosureGuard.GuardInput;
import materia.process.guard.EnclosureGuard.GuardOutput;

/** Exercises the fitted door's real assembly coordinate, sensor metadata, and motion permission consumer. */
class HobberEnclosureGuardChecks {
  static var checks = 0;
  static function require(ok:Bool, why:String):Void {
    checks++;
    if (!ok) throw why;
  }
  public static function run(assembly:materia.machine.assembly.MachineAssembly, stroke:Float):std.json.JsonValue {
    final model = AssemblyModel("mm");
    assembly.addTo(model, "");
    final state = model.initialState();
    var cutEnabled = false;
    var stop = true;
    var locked = true;
    var lockDelay = 0.0;
    final controller = HobberEnclosureControl(state, stroke, o -> {
      cutEnabled = o.allowCut;
      stop = o.stop;
    });
    final input = GuardInput {
      safetyReady = true,
      boundaryClear = true,
      spindleStandstill = true,
      axesStandstill = true,
      locked = true
    };
    final dt = 0.01;
    function tick():GuardOutput {
      input.locked = locked;
      final output = controller.update(input, dt);
      // Independent simulated lock feedback, delayed after its command; not inferred from door position alone.
      if (output.lock != locked) {
        lockDelay += dt;
        if (lockDelay >= 0.05) {
          locked = output.lock && input.closed;
          lockDelay = 0;
        }
      } else {
        lockDelay = 0;
      }
      return output;
    }
    var output = tick();
    require(input.closed && !input.open && !cutEnabled, "Initial door is closed and idle");
    input.cutRequest = true;
    output = tick();
    require(cutEnabled && !stop, "Safety consumer receives cut permission");
    input.cutActive = true;
    input.spindleStandstill = false;
    input.openRequest = true;
    output = tick();
    require(stop && !cutEnabled && output.lock && state.joint(HobberEnclosureControl.JOINT) == 0,
      "Spinning spindle keeps door stationary and locked");
    input.openRequest = false;
    for (_ in 0...25) {
      tick();
      require(state.joint(HobberEnclosureControl.JOINT) == 0, "No timed standstill assumption");
    }
    input.spindleStandstill = true;
    input.axesStandstill = false;
    input.cutActive = false;
    for (_ in 0...10) tick();
    require(locked, "Moving axes still retain the lock");
    input.axesStandstill = true;
    var elapsed = 0.0;
    var previous = state.joint(HobberEnclosureControl.JOINT);
    while (!input.open && elapsed < 10) {
      output = tick();
      final now = state.joint(HobberEnclosureControl.JOINT);
      require(now >= previous && now - previous <= SlidingDoor.SPEED_MM_PER_SECOND * dt + 1e-8,
        "Door respects actuator rate");
      require(!cutEnabled, "Cutting stays inhibited throughout opening");
      previous = now;
      elapsed += dt;
    }
    require(input.open && !input.closed && Math.abs(state.joint(HobberEnclosureControl.JOINT) - stroke) < 1e-8,
      "Actual joint reaches full open travel");
    require(elapsed >= stroke / SlidingDoor.SPEED_MM_PER_SECOND, "Open feedback cannot arrive before physical travel");
    input.setupMode = true;
    input.holdToRun = true;
    input.axisSpeed = 0.02;
    input.axesStandstill = false;
    output = tick();
    require(output.allowSetupMotion && !cutEnabled, "Door-open setup is reduced-speed and hold-to-run only");
    input.axesStandstill = true;
    input.axisSpeed = 0;
    input.holdToRun = false;
    input.setupMode = false;
    input.cutRequest = false;
    input.closeRequest = true;
    tick();
    input.closeRequest = false;
    elapsed = 0;
    while ((!input.closed || !locked) && elapsed < 10) {
      tick();
      elapsed += dt;
      require(!cutEnabled, "Closing cannot enable a stale cut request");
    }
    output = tick();
    require(input.closed && locked && output.phase == Secured, "Closed and lock feedback confirm the secured state");
    input.cutRequest = true;
    tick();
    require(cutEnabled, "Fresh cut request works after reclosure");
    input.safetyReady = false;
    output = tick();
    require(output.fault == SafetyChain && stop && !cutEnabled, "E-stop output immediately removes cut permission");
    input.safetyReady = true;
    input.cutRequest = false;
    input.reset = true;
    output = tick();
    require(output.fault == None && !cutEnabled, "Safe reset does not restart the cut");
    final definition = model.definition("hobber-guard-checks");
    final sensors = definition.sensors;
    if (sensors == null) throw "Exported assembly missing sensors";
    final switches = [for (sensor in sensors) if (sensor.id == "enclosure/door/closed"
      || sensor.id == "enclosure/door/open") sensor];
    require(switches.length == 2, "Exported assembly contains both door end switches");
    for (sensor in switches) {
      require(sensor.joint == HobberEnclosureControl.JOINT && sensor.kind == "joint_switch",
        "Door feedback binds to the actual sliding joint");
    }
    final roundtrip = materia.machine.assembly.MachineAssembly.decode(assembly.encode(),
      hobber.HobberComponents.registry());
    final reopened = AssemblyModel("mm");
    roundtrip.addTo(reopened, "");
    final reopenedSensors = reopened.definition("reopened").sensors;
    if (reopenedSensors == null) throw "Reopened assembly missing sensors";
    require([for (s in reopenedSensors) if (s.id == "enclosure/door/closed"
      || s.id == "enclosure/door/open") s].length == 2,
      "Door switches survive assembly save/reopen");
    println('Hobber door guard: $checks joint travel and interlock checks passed');
    return materia.project.CanonicalJson.toJsonValue({
      checks: checks,
      strokeMm: stroke,
      doorSpeedMmPerSecond: SlidingDoor.SPEED_MM_PER_SECOND,
      setupSpeedLimitMetresPerSecond: controller.guard.setupSpeedLimit,
      standstillConfirmedUnlock: true,
      closedAndLockedCutGate: true,
      emergencyStop: true,
      feedbackSource: "assembly joint switches; independent simulated lock and standstill feedback",
      scope: "Kinematic controller simulation; not a hardware safety qualification or a desktop cutting-runtime binding"
    });
  }
  public static function main():Void {
    final fitted = HobberEnclosurePreview.cell();
    final report = run(fitted.assembly, fitted.shell.layout.stroke);
    final output = std.fs.Files.workingDirectory().toString() + "/machines/flexspline-hobber/build/enclosure";
    std.fs.Files.createDirectory(output).unwrap();
    std.fs.Files.writeText(output + "/guard-checks.json",
      std.json.Json.print(materia.cad.parametric.DocumentCodec.toJsonValue(report), "  ")).unwrap();
  }
}
