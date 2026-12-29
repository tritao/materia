import SheetRouterAtc.RouterTool;
import SheetRouterAtcSimulation.RouterAtcRunResult;
import materia.assembly.AssemblyFrames as F;
import materia.cad.modeling.AssemblyState;
import materia.cnc.CncController;
import materia.machine.testing.GantryClearanceChecks;

/** Native cover/setter sweeps; rack transfer checks are added with the ATC policy. */
class SheetRouterAtcChecks {
  static var assertions:Int = 0;
  static function check(ok:Bool, message:String):Void {
    assertions++;
    if (!ok) throw 'SR7: $message';
  }
  static function tools():Array<RouterTool> {
    final result = SheetRouterAtc.savedTools(SheetRouterAtc.savedState(std.fs.Files
      .readText("manufacturing/machine/tests/sheet-router/atc/tool-table.json").unwrap()));
    result[0].measuredGaugeTipMm = 120;
    return result;
  }
  static function policy():Void {
    final machine = SheetRouter();
    final cases = [
      {inject: "missing_tool", expected: "missing_tool"},
      {inject: "occupied_return_pocket", expected: "occupied_return_pocket"},
      {inject: "clamp_timeout", expected: "clamped_timeout"},
      {inject: "vfd_at_speed", expected: "spindle_stop_timeout"},
      {inject: "independent_running", expected: "spindle_stop_timeout"},
      {inject: "air_low", expected: "air_timeout"},
      {inject: "release_pressure_loss", expected: "release_interlock_lost"},
      {inject: "cover_timeout", expected: "cover_open_timeout"},
      {inject: "stale_observation", expected: "stale_or_invalid_observation"},
      {inject: "wrong_motion_ack", expected: "retract_timeout"},
      {inject: "setter_stuck", expected: "setter_clear_timeout"},
      {inject: "setter_no_trigger", expected: "setter_no_trigger"},
      {inject: "stale_setter_edge", expected: "setter_no_trigger"},
      {inject: "axis_lease_missing", expected: "axis_lease_missing"},
      {inject: "axis_lease_lost", expected: "axis_lease_lost"}
    ];
    final results:Array<{injection:String, result:RouterAtcRunResult}> = [];
    for (c in cases) {
      var saved = "";
      final atc = SheetRouterAtc(machine, tools(), 1, json -> saved = json);
      final sim = SheetRouterAtcSimulation(atc, {useNative: false, injected: c.inject});
      final result = sim.run(3);
      check(atc.fault == c.expected, '${c.inject}: expected ${c.expected}, got ' + atc.fault + ' trace=' + atc.trace);
      check(!atc.release
        && !atc.spindleRun && atc.motionAbort && atc.recoveryRequired && !result.ack && !atc.actuatorCommandsEnabled(),
        '${c.inject} leaves safe outputs, held motion and no acknowledgement');
      if (c.inject == "clamp_timeout") {
        check(atc.loaded == 0 && atc.pocketOwner[0] == 1 && atc.pocketOwner[2] == 3,
          "clamp timeout retains both tools in their pockets");
      }
      results.push({injection: c.inject, result: result});
    }
    var writes = 0;
    var saved = "";
    final failed = SheetRouterAtc(machine, tools(), 1, json -> {
      writes++;
      if (writes == 4) throw "injected disk failure";
      saved = json;
    });
    final disk = SheetRouterAtcSimulation(failed, {useNative: false}).run(3);
    check(failed.fault == "persistence_failed" && failed.loaded == 3 && !disk.ack,
      "completed physical exchange is not acknowledged when the final durable commit fails");
    final recovered = SheetRouterAtc.fromJson(machine, saved, json -> {});
    var denied = false;
    check(recovered.recoveryRequired, "interrupted state is not silently resumed");
    check(recovered.motionAbort && !recovered.actuatorCommandsEnabled() && !recovered.release && !recovered.spindleRun,
      "loading an interrupted checkpoint holds motion and cannot apply default actuator targets");
    final outside = SheetRouterAtc(machine, tools(), 1, json -> {});
    final outsidePlant = SheetRouterAtcSimulation(outside, {useNative: false});
    check(!outside.actuatorCommandsEnabled(), "construction does not arm actuator targets");
    outside.request(3, 0, outsidePlant.feedback(), [100, machine.routerSpec.workY + 100, 0]);
    check(outside.fault == "change_start_outside_work_area" && outside.motionAbort
      && !outside.actuatorCommandsEnabled(),
      "an exchange cannot start from an unvalidated service-bay pose");
    try {
      SheetRouterAtcSimulation(recovered, {useNative: false}).run(1);
    } catch (_:Exception) {
      denied = true;
    }
    check(denied, "in-progress disk state needs explicit physical recovery");
    final controller = CncController();
    final noop = SheetRouterAtc(machine, tools(), 1, json -> {
      for (t in SheetRouterAtc.savedState(json).tools) {
        final measured = t.measuredGaugeTipMm;
        if (measured != null) controller.setToolLength(t.number, measured / 1000);
      }
    });
    final noChangePlant = SheetRouterAtcSimulation(noop, {useNative: false});
    final noChange = noChangePlant.run(1);
    check(noChange.ack && !noop.release && Math.abs(controller.toolLength(1) - 0.12) < 1e-9,
      "same-tool acknowledgement still applies the measured H value");
    check(!noop.acknowledge("cnc.tool_change.1", noop.requestSerial - 1, noChangePlant.now, noChangePlant.feedback()),
      "a previous request cannot acknowledge a new barrier");
    final lostClamp = noChangePlant.feedback();
    lostClamp.clamped = false;
    check(!noop.acknowledge("cnc.tool_change.1",
      noop.requestSerial, noChangePlant.now, lostClamp) && noop.fault == "completion_feedback_lost",
      "completion feedback is revalidated at acknowledgement");
    final unmeasured = tools();
    unmeasured[0].measuredGaugeTipMm = null;
    final unknownLength = SheetRouterAtc(machine, unmeasured, 1, json -> {});
    SheetRouterAtcSimulation(unknownLength, {useNative: false}).run(1);
    check(unknownLength.fault == "tool_length_unmeasured" && !unknownLength.complete,
      "same-tool unmeasured request fails without hanging");
    final cold = SheetRouterAtc(machine, tools(), 0, json -> {});
    final coldResult = SheetRouterAtcSimulation(cold, {useNative: false}).run(3);
    check(coldResult.ack && cold.loaded == 3 && cold.pocketOwner[0] == 1 && cold.pocketOwner[2] == 0,
      "empty spindle pickup confirms released drawbar before insertion");
    std.fs.Files.writeText("build/sheet-router-work/sr7/faults.json",
      std.json.Json.print(materia.cad.parametric.DocumentCodec.toJsonValue({
        status: "PASS",
        cases: results,
        persistenceFailure: disk,
        assertions: assertions
      }),
      "  ") + "\n").unwrap();
    println('SR7 policy: $assertions assertions pass');
    _ = std.io.Stdio.stdout().flush();
  }
  static function sequence():Void {
    var sampler = std.process.Environment.variable("SHEET_ROUTER_PLANNER_SAMPLE");
    if (sampler == null) sampler = "build/sheet-router-work/sr7/planner-sample";
    final reports:Array<{
      workY:Float,
      result:RouterAtcRunResult,
      trace:Array<String>,
      measuredGaugeTipMm:Null<Float>
    }> = [];
    final selectedBed = if (std.process.Environment.arguments().contains("--bed2600")) 2600
      else if (std.process.Environment.arguments().contains("--bed3150")) 3150 else 0;
    final evidencePath = selectedBed
      == 0 ? "build/sheet-router-work/sr7/sequence.json" : 'build/sheet-router-work/sr7/sequence-y$selectedBed.json';
    final expectedChanges = selectedBed == 0 ? 4 : 2;
    for (bed in [2600.0, 3150.0]) {
      if (selectedBed != 0 && selectedBed != bed) continue;
      final machine = SheetRouter(SheetRouterSpec(bed));
      final inventory = tools();
      final controller = CncController();
      final statePath = 'build/sheet-router-work/sr7/state-y${bed.toInt()}.json';
      final atc = SheetRouterAtc(machine, inventory, 1, SheetRouterAtcState.checkpoint(statePath, controller));
      final physical = SheetRouterAtcAssembly(machine, inventory);
      final state = AssemblyState(physical.definition);
      final clearance = GantryClearanceChecks(machine, physical.definition, physical.interfaces);
      var time = 0.0;
      try {
        final poses:Array<{label:String, q:Array<Float>, cover:Float, loaded:Int}> = [];
        function pose(fixture:SheetRouterAtc, q:Array<Float>, label:String, cover:Float = 0):Void {
          state.setJoint("x", q[0]);
          state.setJoint("y", q[1]);
          state.setJoint("z", q[2]);
          state.setJoint("shoeLift", 0);
          state.setJoint("rackCoverLift", cover);
          physical.place(state, fixture);
          try {
            clearance.check(state);
            physical.verifySpecial(state, fixture);
          } catch (error:Exception) {
            throw 'ATC pocket sweep Y=$bed $label q=' + q + ': ' + error;
          }
          assertions++;
          poses.push({label: label, q: q, cover: cover, loaded: fixture.loaded});
        }
        {
          for (x in [0.0, 800.0, 1600.0]) {
            for (y in [0.0, bed / 2, bed]) {
              pose(atc,
                [x, y, 200],
                "full-Z cutting with closed cover",
                600);
            }
          }
          println('SR7 Y=$bed: ' + poses.length + ' closed-cover cutting poses pass');
          _ = std.io.Stdio.stdout().flush();
          if (std.process.Environment.arguments().contains("--cutting-only")) {
            clearance.close();
            physical.close();
            continue;
          }
        }
        var fixedY = 0.0;
        for (binding in machine.cableChainBindings) {
          if (binding.axis == "y") fixedY = binding.pose.y;
        }
        for (offset in [-120.0, -60.0, 0.0, 60.0, 120.0]) pose(atc, [0, fixedY + offset, 0], "Y-chain bracket transit");
        if (std.process.Environment.arguments().contains("--transit-only")) {
          println('SR7 Y=$bed: ' + poses.length + ' cutting/bracket poses pass');
          _ = std.io.Stdio.stdout().flush();
          clearance.close();
          physical.close();
          continue;
        }
        for (t in inventory) {
          final returning = SheetRouterAtc(machine, inventory, t.number, json -> {});
          final empty = SheetRouterAtc(machine,
            inventory,
            0,
            json -> {});
          final seat = atc.pocketGauge(t.number);
          final entry = atc.approachGauge(t.number, seat[2] - 55);
          pose(returning, entry, 'return high approach T${t.number}');
          for (lift in [55.0, 27.5, 0.0]) {
            pose(returning,
              [seat[0], seat[1], seat[2] - lift],
              'vertical return/lift T${t.number} $lift');
          }
          pose(empty, atc.approachGauge(t.number, seat[2] - 55), 'pickup approach T${t.number}');
          for (lift in [55.0, 27.5, 0.0]) {
            pose(empty,
              [seat[0], seat[1], seat[2] - lift],
              'pickup taper T${t.number} $lift');
          }
        }
        final empty = SheetRouterAtc(machine, inventory, 0, json -> {});
        for (cover in [0.0, 150.0, 300.0, 450.0, 600.0]) pose(empty, [0, 0, 0], "filled-rack cover", cover);
        std.fs.Files.writeText('build/sheet-router-work/sr7/pocket-poses-y${bed.toInt()}.json',
          std.json.Json.print(materia.cad.parametric.DocumentCodec.toJsonValue({status: "PASS", poses: poses}),
          "  ") + "\n").unwrap();
        println('SR7 Y=$bed: ' + poses.length + ' filled-rack/pocket poses pass');
        _ = std.io.Stdio.stdout().flush();
        // First exchange starts at full Z after a representative cut.
        state.setJoint("x", 800);
        state.setJoint("y", bed / 2);
        state.setJoint("z", 200);
        for (number in [3, 1]) {
          final sim = SheetRouterAtcSimulation(atc, {
            sampler: sampler,
            startS: time,
            assembly: physical,
            state: state,
            clearance: clearance
          });
          final result = sim.run(number);
          time = sim.now + 0.1;
          check(atc.complete && atc.loaded == number && result.ack, 'Y$bed T$number confirmed and acknowledged');
          final expected = number == 3 ? 120.003 : 119.996;
          check(Math.abs(controller.toolLength(number) * 1000 - expected) < 1e-7,
            'Y$bed measured H$number applied in SI before acknowledgement');
          check(Math.abs(controller.toolForH(number).diameter * 1000 - atc.tool(number).diameterMm) < 1e-8,
            "tool diameter applied without inventing flute reach");
          final compiled = materia.cnc.CncCompiler.compileDetailed('G21 G90\nT$number M6\nG43 H$number\nG0 Z10\nM2\n',
            controller);
          check(compiled.diagnostics.length == 0, "next CNC segment compiles without diagnostics");
          var applied = false;
          for (op in compiled.program.ops) {
            if (op is materia.toolpath.path.ToolpathOp.ToolLengthOffset(h, length, _)) {
              if (h == number && Math.abs(length - expected / 1000) < 1e-9) applied = true;
            }
          }
          check(applied, "next CNC segment compiles with the newly measured G43 H value");
          check(result.relativeTimeError <= 0.1 && result.maximumTransferJumpMm < 1e-5,
            "timing and continuous body handoff");
          final restored = SheetRouterAtcState.load(machine, statePath, CncController());
          check(restored.loaded == number && !restored.recoveryRequired,
            "completed inventory survives atomic persistence");
          reports.push({
            workY: bed,
            result: result,
            trace: atc.trace.copy(),
            measuredGaugeTipMm: atc.tool(number).measuredGaugeTipMm
          });
          std.fs.Files.writeText(evidencePath,
            std.json.Json.print(materia.cad.parametric.DocumentCodec.toJsonValue({
              status: reports.length == expectedChanges ? "PASS" : "IN_PROGRESS",
              reports: reports,
              assertions: assertions
            }),
            "  ") + "\n").unwrap();
          println('SR7 Y=$bed T$number: ' + materia.project.CanonicalJson.write(result));
          _ = std.io.Stdio.stdout().flush();
        }
        clearance.close();
        physical.close();
      } catch (error:Exception) {
        clearance.close();
        physical.close();
        throw error;
      }
    }
    if (!std.process.Environment.arguments().contains("--transit-only")
      && !std.process.Environment.arguments().contains("--cutting-only")) {
      std.fs.Files.writeText(evidencePath,
        std.json.Json.print(materia.cad.parametric.DocumentCodec.toJsonValue({
          status: reports.length == expectedChanges ? "PASS" : "IN_PROGRESS",
          reports: reports,
          assertions: assertions
        }),
        "  ") + "\n").unwrap();
    }
  }
  static function coverAndSetter():Void {
    var assertions = 0;
    for (bed in [2600.0, 3150.0]) {
      final machine = SheetRouter(SheetRouterSpec(bed));
      final definition = machine.definition();
      final state = AssemblyState(definition);
      final clearance = GantryClearanceChecks(machine,
        definition,
        [
          {a: "shoeLiftCylinder", b: "shoeLiftRod"},
          {a: "rackCoverLiftCylinder", b: "rackCoverLiftRod"},
          {a: "longestTool", b: "setter"}
        ]);
      defer clearance.close();
      state.setJoint("x", 0);
      state.setJoint("y", 0);
      state.setJoint("z", 0);
      state.setJoint("shoeLift", 0);
      for (i in 0...13) {
        state.setJoint("rackCoverLift", i * 50);
        state.forwardKinematics();
        clearance.check(state);
        assertions++;
      }
      state.setJoint("rackCoverLift", 0);
      final trigger = state.worldConnector("setter", "trigger");
      final target = machine.gaugeCoordinates(F.translation(trigger.x,
        trigger.y,
        trigger.z + machine.routerSpec.longestTool));
      if (target[0] < 0 || target[0] > 1600 || target[1] < 0
        || target[1] > bed + 300 || target[2] < 0 || target[2] > 200) {
        throw 'Unreachable setter on $bed';
      }
      state.setJoint("x", target[0]);
      state.setJoint("y", target[1]);
      for (i in 0...21) {
        state.setJoint("z", target[2] * i / 20);
        state.forwardKinematics();
        clearance.check(state);
        assertions++;
      }
      println('SR7 cover/setter Y=$bed: 34 native poses pass');
      _ = std.io.Stdio.stdout().flush();
    }
    println('SR7 cover/setter: $assertions assertions pass');
  }
  public static function main():Void {
    if (!std.fs.Files.metadata("build/sheet-router-work/sr7").isOk())
      std.fs.Files.createDirectory("build/sheet-router-work/sr7").unwrap();
    if (std.process.Environment.arguments().contains("--cover-only")) {
      coverAndSetter();
      return;
    }
    if (!std.process.Environment.arguments().contains("--sequence-only")) policy();
    if (std.process.Environment.arguments().contains("--policy-only")) return;
    sequence();
  }
}
