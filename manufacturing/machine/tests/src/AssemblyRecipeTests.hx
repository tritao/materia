import materia.machine.process.assembly.AssemblyFasteningCapture;
import materia.machine.process.assembly.AssemblyRecipe;
import materia.machine.process.assembly.AssemblyRecipe.AssemblyEvidence;
import materia.machine.process.assembly.AssemblyRecipe.AssemblyRun;
import materia.machine.process.assembly.PlanningFasteningEvidence;
import materia.machine.process.assembly.PlanningFasteningEvidence.PlanningFasteningReceipt;
import materia.process.screwdriving.ScrewStartBinding;
import materia.process.screwdriving.ScrewStartBinding.ScrewStartObservation;
import materia.process.screwdriving.TighteningModel;
import materia.process.screwdriving.TighteningProgram;
import materia.process.screwdriving.simulation.ClockedTighteningProcess;
import materia.process.screwdriving.SceneScrewDefinition.TighteningSettings;
import materia.robot.manipulation.FasteningEvidence;
import materia.robot.manipulation.FasteningEvidence.FasteningAcquisition;
import materia.robot.manipulation.FasteningPolicy;
import materia.robot.manipulation.FasteningPolicy.FasteningConfig;
import materia.robot.manipulation.FasteningRetentionEvidence;
import materia.robot.manipulation.FasteningRetentionEvidence.FasteningRetentionAcquisition;
import materia.robot.tool.ScrewdriverContract;
import std.Int64;
import std.json.Json;
import std.json.JsonObject;
import std.json.JsonValue;

/** Synthetic recipe-boundary evidence; no executed product assembly is claimed. */
class AssemblyRecipeTests {
  static function check(ok:Bool, message:String):Void {
    if (!ok) throw message;
  }

  static function rejects(action:() -> Void):Void {
    var refused = false;
    try action() catch (_:Exception) refused = true;
    check(refused, "An incomplete or mismatched installed fastening was recorded");
  }

  static function parseObject(text:String):JsonObject return switch Json.parse(text).unwrap() {
    case Object(obj): obj;
    case _: throw "Expected JSON object";
  };

  static function fieldObject(obj:JsonObject, name:String):JsonObject {
    final value = obj.field(name);
    if (value == null) throw 'Expected object field "$name"';
    return switch value {
      case Object(child): child;
      case _: throw 'Expected object field "$name"';
    };
  }

  static function fieldList(obj:JsonObject, name:String):Array<JsonValue> {
    final value = obj.field(name);
    if (value == null) throw 'Expected array field "$name"';
    return switch value {
      case List(items): items;
      case _: throw 'Expected array field "$name"';
    };
  }

  static function asObject(value:JsonValue):JsonObject return switch value {
    case Object(obj): obj;
    case _: throw "Expected object item";
  };

  static function fieldNumber(obj:JsonObject, name:String):Float {
    final value = obj.field(name);
    if (value == null) throw 'Expected number field "$name"';
    return switch value {
      case Number(n): n;
      case Integer(i): i.toFloat();
      case _: throw 'Expected number field "$name"';
    };
  }

  static function fieldText(obj:JsonObject, name:String):String {
    final value = obj.field(name);
    if (value == null) throw 'Expected text field "$name"';
    return switch value {
      case Text(s): s;
      case _: throw 'Expected text field "$name"';
    };
  }

  static function config():FasteningConfig return {
    pitchM: 0.001,
    advanceM: 0.001,
    depthToleranceM: 0.0001,
    leadToleranceM: 0.0001,
    driveSpeedRadps: 2,
    targetTorqueNm: 0.1,
    torqueToleranceNm: 0.01,
    maximumTorqueNm: 0.2,
    maximumRundownTorqueNm: 0.05,
    minimumClampN: 5,
    maximumClampN: 100,
    stableSeconds: 0.1,
    timeoutSeconds: 10,
    maximumSampleAgeSeconds: 0.02,
    restAngularSpeedRadps: 0.01,
    restAxialSpeedMps: 0.00001,
    reverseToleranceRad: 0.1
  };

  static function recipe(scope:String = "installed"):AssemblyRecipe return AssemblyRecipe({
    version: AssemblyRecipe.VERSION,
    product: "synthetic-withdrawal-boundary",
    lengthUnit: "mm",
    parts: ["screw"],
    tools: ["driver"],
    connections: [],
    operations: [
      {
        id: "install",
        label: "Reference screw",
        skill: "screwdrive",
        executor: "robot",
        requires: [],
        parts: ["screw"],
        tools: ["driver"],
        recovery: "Stop and inspect",
        checks: [
          {
            id: "secured",
            kind: "fastener",
            subject: "screw",
            fasteningScope: scope,
            fasteningPolicy: config(),
            fasteningTorqueSource: Actuator,
            fasteningRetention: scope == "installed" ? {toolId: "driver", minimumClearanceM: 0.02} : null
          }
        ]
      },
      {
        id: "inspect",
        label: "Reference inspection",
        skill: "inspect",
        executor: "test-station",
        requires: ["install"],
        parts: ["screw"],
        tools: [],
        recovery: "Rework installation",
        checks: [{id: "checked", kind: "inspection", subject: "screw"}]
      }
    ]
  });

  static function drive(advanceM:Float = 0.001):FasteningEvidence {
    final result = FasteningEvidence(FasteningPolicy(config()).withAdvanceM(advanceM),
      "screw",
      Actuator,
      "simulation");
    final baseSeq = Int64.parseString("9007199254740993");
    for (i in 0...100) {
      result.observe({
        domain: "simulation",
        sequence: Int64.toStr(baseSeq + Int64.ofInt(i)),
        receivedClock: "fixture",
        receivedAt: i * 0.005,
        torqueSource: Actuator,
        observation: {
          sourceClock: "fixture",
          timeSeconds: i * 0.005,
          fastenerId: "screw",
          present: true,
          driveStopped: i >= 30,
          angleRad: i == 0 ? 0 : 2 * Math.PI * advanceM / 0.001,
          advanceM: i == 0 ? 0 : advanceM,
          angularSpeedRadps: 0,
          axialSpeedMps: 0,
          torqueNm: i < 30 ? 0.1 : 0,
          clampForceN: i == 0 ? 0 : 20
        }
      });
      if (result.phase == Complete) return result;
    }
    throw "Synthetic fixture failed to establish drive-stop acceptance";
  }

  static function withdrawal(base:FasteningEvidence):Array<FasteningRetentionAcquisition> {
    final gate = FasteningRetentionEvidence(base, "driver", 0.02);
    final samples = base.snapshot();
    final last = samples[samples.length - 1];
    final lastSeq = Int64.parseString(last.sequence);
    for (i in 1...100) {
      final copied = FasteningEvidence.copy(last);
      final obs = copied.observation;
      final timeSeconds = obs.timeSeconds + i * 0.005;
      final seq = Int64.toStr(lastSeq + Int64.ofInt(i));
      final a:FasteningAcquisition = {
        domain: copied.domain,
        sequence: seq,
        receivedClock: copied.receivedClock,
        receivedAt: timeSeconds,
        torqueSource: copied.torqueSource,
        observation: {
          sourceClock: obs.sourceClock,
          timeSeconds: timeSeconds,
          fastenerId: obs.fastenerId,
          present: obs.present,
          driveStopped: obs.driveStopped,
          angleRad: obs.angleRad,
          advanceM: obs.advanceM,
          angularSpeedRadps: obs.angularSpeedRadps,
          axialSpeedMps: obs.axialSpeedMps,
          torqueNm: obs.torqueNm,
          clampForceN: obs.clampForceN
        }
      };
      gate.observe({
        acquisition: a,
        withdrawal: {
          sourceClock: "fixture",
          timeSeconds: a.observation.timeSeconds,
          sequence: a.sequence,
          fastenerId: "screw",
          toolId: "driver",
          socketReleased: true,
          clearanceM: 0.021
        }
      });
      if (gate.phase == Complete) return gate.snapshot();
    }
    throw "Synthetic fixture failed to establish withdrawal acceptance";
  }

  static function withConfig(c:FasteningConfig, ?maximumClampN:Float):FasteningConfig return {
    pitchM: c.pitchM,
    advanceM: c.advanceM,
    depthToleranceM: c.depthToleranceM,
    leadToleranceM: c.leadToleranceM,
    driveSpeedRadps: c.driveSpeedRadps,
    targetTorqueNm: c.targetTorqueNm,
    torqueToleranceNm: c.torqueToleranceNm,
    maximumTorqueNm: c.maximumTorqueNm,
    maximumRundownTorqueNm: c.maximumRundownTorqueNm,
    minimumClampN: c.minimumClampN,
    maximumClampN: maximumClampN ?? c.maximumClampN,
    stableSeconds: c.stableSeconds,
    timeoutSeconds: c.timeoutSeconds,
    maximumSampleAgeSeconds: c.maximumSampleAgeSeconds,
    restAngularSpeedRadps: c.restAngularSpeedRadps,
    restAxialSpeedMps: c.restAxialSpeedMps,
    reverseToleranceRad: c.reverseToleranceRad
  };

  static function patchAcq(a:FasteningAcquisition, ?domain:String, ?sequence:String,
      ?clampForceN:Float, nullObservation:Bool = false):FasteningAcquisition {
    final obs = a.observation;
    return {
      domain: domain ?? a.domain,
      sequence: sequence ?? a.sequence,
      receivedClock: a.receivedClock,
      receivedAt: a.receivedAt,
      torqueSource: a.torqueSource,
      observation: nullObservation ? materia.machine.testing.MissingValue.like(obs) : {
        sourceClock: obs.sourceClock,
        timeSeconds: obs.timeSeconds,
        fastenerId: obs.fastenerId,
        present: obs.present,
        driveStopped: obs.driveStopped,
        angleRad: obs.angleRad,
        advanceM: obs.advanceM,
        angularSpeedRadps: obs.angularSpeedRadps,
        axialSpeedMps: obs.axialSpeedMps,
        torqueNm: obs.torqueNm,
        clampForceN: clampForceN ?? obs.clampForceN
      }
    };
  }

  static function patchRet(r:FasteningRetentionAcquisition, ?acq:FasteningAcquisition,
      ?toolId:String, ?sourceClock:String, ?socketReleased:Bool, ?clearanceM:Float,
      nullWithdrawal:Bool = false):FasteningRetentionAcquisition {
    final w = r.withdrawal;
    return {
      acquisition: acq ?? r.acquisition,
      withdrawal: nullWithdrawal
        ? materia.machine.testing.MissingValue.like(w) : {
          sourceClock: sourceClock ?? w.sourceClock,
          timeSeconds: w.timeSeconds,
          sequence: w.sequence,
          fastenerId: w.fastenerId,
          toolId: toolId ?? w.toolId,
          socketReleased: socketReleased ?? w.socketReleased,
          clearanceM: clearanceM ?? w.clearanceM
        }
    };
  }

  static function patchCheck(c:materia.machine.process.assembly.AssemblyRecipe.AssemblyCheck,
      ?fasteningRetention:materia.machine.process.assembly.AssemblyRecipe.AssemblyRetentionPolicy,
      clearRetention:Bool = false,
      ?fasteningScope:materia.machine.process.assembly.AssemblyRecipe.AssemblyFasteningScope,
      clearScope:Bool = false,
      ?fasteningLeadInM:Float,
      clearPolicy:Bool = false):materia.machine.process.assembly.AssemblyRecipe.AssemblyCheck return {
        id: c.id,
        kind: c.kind,
        subject: c.subject,
        positionToleranceMm: c.positionToleranceMm,
        angleToleranceRad: c.angleToleranceRad,
        fasteningPolicy: clearPolicy ? null : c.fasteningPolicy,
        fasteningTorqueSource: clearPolicy ? null : c.fasteningTorqueSource,
        fasteningScope: clearScope ? null : (fasteningScope ?? c.fasteningScope),
        fasteningRetention: clearRetention
          ? null : (fasteningRetention ?? c.fasteningRetention),
        fasteningLeadInM: fasteningLeadInM ?? c.fasteningLeadInM,
        planningFastening: c.planningFastening
      };

  static function withInstallCheck(r:AssemblyRecipe,
      c:materia.machine.process.assembly.AssemblyRecipe.AssemblyCheck):AssemblyRecipe {
    final ops = [for (op in r.data.operations) op.id != "install" ? op : {
      id: op.id,
      label: op.label,
      skill: op.skill,
      executor: op.executor,
      requires: op.requires,
      parts: op.parts,
      tools: op.tools,
      checks: [c],
      recovery: op.recovery,
      pick: op.pick,
      place: op.place,
      approachMm: op.approachMm
    }];
    return AssemblyRecipe({
      version: r.data.version,
      product: r.data.product,
      lengthUnit: r.data.lengthUnit,
      parts: r.data.parts,
      tools: r.data.tools,
      connections: r.data.connections,
      operations: ops
    });
  }

  public static function run():Void {
    planningRecipeChecks();
    final qualified = FasteningPolicy(config());
    var exported = qualified.configuration();
    exported = withConfig(exported, 999);
    check(exported.maximumClampN == 999
      && qualified.maximumClampN == 100 && qualified.withAdvanceM(0.0012).maximumClampN == 100,
      "Exporting or rebinding travel must preserve the immutable authored force limit");
    final base = drive();
    final driveTrace = base.snapshot();
    final withdrawalTrace = withdrawal(base);
    function record():Array<AssemblyEvidence> return [
      {
        checkId: "secured",
        passed: true,
        fasteningAcquisitions: [for (s in driveTrace) FasteningEvidence.copy(s)],
        fasteningRetentionAcquisitions: [for (s in withdrawalTrace) FasteningRetentionEvidence.copy(s)]
      }
    ];
    final authoring = recipe();
    final run = AssemblyRun(authoring, "simulation");
    final hash = run.recipeSha256;
    final retention = authoring.operation("install").checks[0].fasteningRetention;
    if (retention == null) throw "Synthetic fixture lost its retention policy";
    final badRetentionAuthoring = withInstallCheck(authoring,
      patchCheck(authoring.operation("install").checks[0], {toolId: retention.toolId, minimumClearanceM: 100}));
    rejects(() -> {
      AssemblyRun(badRetentionAuthoring, "simulation").complete("install", "simulation", record());
    });
    rejects(() -> {
      run.complete("install", "simulation", [{checkId: "secured", passed: true}]);
    });
    rejects(() -> {
      run.complete("install", "simulation", [{checkId: "secured", passed: true, fasteningAcquisitions: driveTrace}]);
    });
    for (fault in ["truncated", "tool", "clock", "release", "sequence", "domain", "check"]) {
      final e = record();
      final r = e[0].fasteningRetentionAcquisitions;
      if (r == null) throw "Synthetic fixture lost its withdrawal trace";
      switch fault {
        case "truncated": r.pop();
        case "tool": r[0] = patchRet(r[0], null, "other");
        case "clock": r[0] = patchRet(r[0], null, null, "other");
        case "release": for (i in 0...r.length) r[i] = patchRet(r[i], null, null, null, false);
        case "sequence": r[0] = patchRet(r[0],
          patchAcq(r[0].acquisition, null, driveTrace[driveTrace.length - 1].sequence));
        case "domain": r[0] = patchRet(r[0], patchAcq(r[0].acquisition, "physical"));
        case "check":
          e[0] = {
            checkId: "other",
            passed: e[0].passed,
            positionErrorMm: e[0].positionErrorMm,
            angleErrorRad: e[0].angleErrorRad,
            fasteningAcquisitions: e[0].fasteningAcquisitions,
            fasteningRetentionAcquisitions: e[0].fasteningRetentionAcquisitions,
            fasteningStart: e[0].fasteningStart,
            planningFastening: e[0].planningFastening
          };
      }
      rejects(() -> {
        run.complete("install", "simulation", e);
      });
      check(run.completed().length == 0, 'Refused $fault evidence must leave the whole operation pending');
    }
    final evidence = record();
    run.complete("install", "simulation", evidence);
    final savedRetention = evidence[0].fasteningRetentionAcquisitions;
    if (savedRetention == null) throw "Synthetic fixture lost its retention acquisitions";
    savedRetention[0] = patchRet(savedRetention[0], null, null, null, null, 999);
    run.complete("inspect", "simulation", [{checkId: "checked", passed: true}]);
    final report = run.report();
    final decoded = parseObject(report);
    final records = fieldList(decoded, "evidence");
    final checks = fieldList(asObject(records[0]), "checks");
    final retained = fieldList(asObject(checks[0]), "fasteningRetentionAcquisitions");
    check(fieldNumber(decoded, "version") == AssemblyRun.REPORT_VERSION && run.finished() && run.recipeSha256 == hash,
      "Installed recipe completion must preserve its bound qualification and versioned evidence");
    check(fieldNumber(fieldObject(asObject(retained[0]), "withdrawal"), "clearanceM") == 0.021
      && fieldText(fieldObject(asObject(retained[0]), "acquisition"), "sequence")
      == withdrawalTrace[0].acquisition.sequence,
      "Assembly reports must detach withdrawal measurements and preserve decimal 64-bit sequences");
    final missing = recipe();
    missing.operation("install").checks[0] = patchCheck(missing.operation("install").checks[0], null, true);
    rejects(() -> {
      AssemblyRun(missing, "simulation").complete("install", "simulation", record());
    });
    var invalid = recipe();
    invalid.operation("install").checks[0] = patchCheck(invalid.operation("install").checks[0],
      null, false, "drive-stop");
    rejects(() -> {
      AssemblyRecipe(invalid.data);
    });
    invalid = recipe();
    invalid.operation("install").checks[0] = patchCheck(invalid.operation("install").checks[0],
      null, false, null, true);
    rejects(() -> {
      AssemblyRecipe(invalid.data);
    });
    final reference = AssemblyRun(recipe("drive-stop"), "simulation");
    rejects(() -> {
      reference.complete("install", "simulation", record());
    });
    reference.complete("install", "simulation",
      [{checkId: "secured", passed: true, fasteningAcquisitions: driveTrace}]);
    check(run.invalidate("install").length == 2 && !run.finished(),
      "Installed fastening rework must invalidate downstream inspection");
    measuredStartChecks();
    captureChecks();
    println("Assembly recipe: explicit fastening scope, measured-start binding, continuous withdrawal replay, atomic refusal, bound policies, detached persistence and rework passed.");
  }

  static function measuredStartChecks():Void {
    final acquired = drive(0.0012);
    final trace = acquired.snapshot();
    final first = trace[0];
    final retained = withdrawal(acquired);
    final start:ScrewStartObservation = {
      fastenerId: "screw",
      sourceClock: first.observation.sourceClock,
      timeSeconds: first.observation.timeSeconds,
      sequence: first.sequence,
      axisMember: [0, 0, 1],
      entryHeadMember: [0, 0, 0],
      seatHeadMember: [0, 0, 0.001],
      startHeadMember: [0, 0, -0.0002]
    };
    function record():Array<AssemblyEvidence> return [
      {
        checkId: "secured",
        passed: true,
        fasteningStart: ScrewStartBinding.copy(start),
        fasteningAcquisitions: [for (a in trace) FasteningEvidence.copy(a)],
        fasteningRetentionAcquisitions: [for (a in retained) FasteningRetentionEvidence.copy(a)]
      }
    ];
    final baseAuthoring = recipe();
    final authoring = withInstallCheck(baseAuthoring,
      patchCheck(baseAuthoring.operation("install").checks[0], null, false, null, false, 0.0003));
    final decoded = AssemblyRecipe.decode(authoring.encode());
    check(decoded.operation("install").checks[0].fasteningLeadInM == 0.0003,
      "Measured-start lead-in must survive recipe serialization");
    final run = AssemblyRun(decoded, "simulation");
    final liveRun = AssemblyRun(decoded, "simulation");
    final live = AssemblyFasteningCapture(liveRun, "install", "secured");
    for (i in 0...trace.length) {
      final a = trace[i];
      live.observe({
        acquisition: a,
        withdrawal: {
          sourceClock: a.observation.sourceClock,
          timeSeconds: a.observation.timeSeconds,
          sequence: a.sequence,
          fastenerId: "screw",
          toolId: "driver",
          socketReleased: false,
          clearanceM: 0
        }
      },
        i == 0 ? start : null);
    }
    for (a in retained) live.observe(a);
    live.complete();
    check(liveRun.completed().length == 1,
      "Live measured-start capture and persisted replay must accept the same travel");
    function patchStart(s:ScrewStartObservation, ?fastenerId:String, ?sourceClock:String, ?timeSeconds:Float,
        ?sequence:String):ScrewStartObservation return {
          fastenerId: fastenerId ?? s.fastenerId,
          sourceClock: sourceClock ?? s.sourceClock,
          timeSeconds: timeSeconds ?? s.timeSeconds,
          sequence: sequence ?? s.sequence,
          axisMember: s.axisMember,
          entryHeadMember: s.entryHeadMember,
          seatHeadMember: s.seatHeadMember,
          startHeadMember: s.startHeadMember
        };
    for (fault in ["missing", "clock", "sequence", "time", "identity", "outside", "radial", "seat", "axis", "first"]) {
      final records = record();
      final r = records[0];
      final s = r.fasteningStart;
      if (s == null) throw "Synthetic measured start unavailable";
      switch fault {
        case "missing":
          records[0] = {
            checkId: r.checkId,
            passed: r.passed,
            positionErrorMm: r.positionErrorMm,
            angleErrorRad: r.angleErrorRad,
            fasteningAcquisitions: r.fasteningAcquisitions,
            fasteningRetentionAcquisitions: r.fasteningRetentionAcquisitions,
            fasteningStart: null,
            planningFastening: r.planningFastening
          };
        case "clock":
          records[0] = {
            checkId: r.checkId,
            passed: r.passed,
            positionErrorMm: r.positionErrorMm,
            angleErrorRad: r.angleErrorRad,
            fasteningAcquisitions: r.fasteningAcquisitions,
            fasteningRetentionAcquisitions: r.fasteningRetentionAcquisitions,
            fasteningStart: patchStart(s, null, "other"),
            planningFastening: r.planningFastening
          };
        case "sequence":
          records[0] = {
            checkId: r.checkId,
            passed: r.passed,
            positionErrorMm: r.positionErrorMm,
            angleErrorRad: r.angleErrorRad,
            fasteningAcquisitions: r.fasteningAcquisitions,
            fasteningRetentionAcquisitions: r.fasteningRetentionAcquisitions,
            fasteningStart: patchStart(s, null, null, null, "1"),
            planningFastening: r.planningFastening
          };
        case "time":
          records[0] = {
            checkId: r.checkId,
            passed: r.passed,
            positionErrorMm: r.positionErrorMm,
            angleErrorRad: r.angleErrorRad,
            fasteningAcquisitions: r.fasteningAcquisitions,
            fasteningRetentionAcquisitions: r.fasteningRetentionAcquisitions,
            fasteningStart: patchStart(s, null, null, 0.001),
            planningFastening: r.planningFastening
          };
        case "identity":
          records[0] = {
            checkId: r.checkId,
            passed: r.passed,
            positionErrorMm: r.positionErrorMm,
            angleErrorRad: r.angleErrorRad,
            fasteningAcquisitions: r.fasteningAcquisitions,
            fasteningRetentionAcquisitions: r.fasteningRetentionAcquisitions,
            fasteningStart: patchStart(s, "other"),
            planningFastening: r.planningFastening
          };
        case "outside": s.startHeadMember[2] = -0.0004;
        case "radial": s.startHeadMember[0] = 0.0004;
        case "seat": s.seatHeadMember[2] = 0.0012;
        case "axis": s.axisMember[2] = 2;
        case "first":
          final acq = r.fasteningAcquisitions;
          if (acq == null) throw "Synthetic fixture lost its acquisitions";
          acq.shift();
      }
      rejects(() -> run.complete("install", "simulation", records));
      check(run.completed().length == 0, 'Refused measured start $fault must leave operation pending');
    }
    rejects(() -> AssemblyRun(recipe(), "simulation").complete("install", "simulation", record()));
    final valid = record();
    run.complete("install", "simulation", valid);
    final savedStart = valid[0].fasteningStart;
    if (savedStart == null) throw "Synthetic measured start unavailable";
    savedStart.startHeadMember[2] = 100;
    final report = parseObject(run.report());
    final evidence = fieldList(report, "evidence");
    final checks = fieldList(asObject(evidence[0]), "checks");
    final saved = fieldObject(asObject(checks[0]), "fasteningStart");
    final head = fieldList(saved, "startHeadMember");
    final headZ = switch head[2] {
      case Number(n): n;
      case Integer(i): i.toFloat();
      case _: throw "Expected numeric head coordinate";
    };
    check(headZ == -0.0002, "Run must detach saved measured-start geometry");
    for (lead in [0.0, -1.0, Math.NaN, Math.POSITIVE_INFINITY]) {
      final invalid = recipe();
      invalid.operation("install").checks[0] = patchCheck(invalid.operation("install").checks[0],
        null, false, null, false, lead);
      rejects(() -> AssemblyRecipe(invalid.data));
    }
    final missingPolicy = recipe();
    missingPolicy.operation("install").checks[0] = patchCheck(missingPolicy.operation("install").checks[0],
      null, false, null, false, 0.0003, true);
    rejects(() -> AssemblyRecipe(missingPolicy.data));
  }

  static function captureChecks():Void {
    final accepted = drive();
    final trace = accepted.snapshot();
    final withdrawn = withdrawal(accepted);
    function paired(a:FasteningAcquisition):FasteningRetentionAcquisition return {
      acquisition: FasteningEvidence.copy(a),
      withdrawal: {
        sourceClock: a.observation.sourceClock,
        timeSeconds: a.observation.timeSeconds,
        sequence: a.sequence,
        fastenerId: "screw",
        toolId: "driver",
        socketReleased: false,
        clearanceM: 0
      }
    };
    final authoring = recipe();
    authoring.operation("install").checks.push({id: "inspected", kind: "inspection", subject: "screw"});
    final run = AssemblyRun(authoring, "simulation");
    final capture = AssemblyFasteningCapture(run, "install", "secured");
    rejects(() -> AssemblyFasteningCapture(run, "inspect", "checked"));
    rejects(() -> AssemblyFasteningCapture(AssemblyRun(recipe(), "walkthrough"), "install", "secured"));
    rejects(() -> capture.complete());
    for (a in trace) capture.observe(paired(a));
    check(capture.phase == Stopping, "Installed capture must continue after accepted drive stop");
    rejects(() -> capture.evidence());
    for (a in withdrawn) capture.observe(a);
    check(capture.phase == Complete && run.completed().length == 0,
      "Accepted passive capture must not record an operation automatically");
    final copy = capture.evidence();
    final copied = copy.fasteningAcquisitions;
    if (copied == null) throw "Capture lost accepted drive evidence";
    copied[0] = patchAcq(copied[0], null, "1");
    check(capture.driveAcquisitions()[0].sequence == trace[0].sequence, "Capture must detach evidence views");
    rejects(() -> capture.complete());
    check(run.completed().length == 0, "Missing sibling check must leave the entire operation pending");
    capture.complete([{checkId: "inspected", passed: true}]);
    rejects(() -> AssemblyFasteningCapture(run, "install", "secured"));
    run.invalidate("install");
    check(capture.phase == Failed, "Rework must invalidate previously accepted live captures");
    rejects(() -> capture.complete([{checkId: "inspected", passed: true}]));

    for (fault in [
      "duplicate",
      "domain",
      "load",
      "gap",
      "withdrawal",
      "missing-withdrawal",
      "missing",
      "observation",
      "rework"
    ]) {
      final candidateRun = AssemblyRun(recipe(), "simulation");
      final candidate = AssemblyFasteningCapture(candidateRun, "install", "secured");
      var first = paired(trace[0]);
      if (fault == "domain") first = patchRet(first, patchAcq(first.acquisition, "physical"));
      candidate.observe(first);
      switch fault {
        case "duplicate":
          candidate.observe(first);
        case "domain":
          {}
        case "load":
          var next = paired(trace[1]);
          next = patchRet(next, patchAcq(next.acquisition, null, null, 101));
          candidate.observe(next);
        case "gap":
          candidate.observe(paired(trace[10]));
        case "withdrawal":
          for (i in 1...trace.length) candidate.observe(paired(trace[i]));
          final next = patchRet(FasteningRetentionEvidence.copy(withdrawn[0]), null, "other");
          candidate.observe(next);
          final rejected = candidate.rejectedWithdrawalAcquisition();
          check(rejected != null && rejected.withdrawal.toolId == "other",
            "Capture must preserve the rejecting withdrawal frame");
        case "missing-withdrawal":
          for (i in 1...trace.length) candidate.observe(paired(trace[i]));
          final missingWithdrawal = patchRet(FasteningRetentionEvidence.copy(withdrawn[0]), null, null, null, null,
            null,
            true);
          candidate.observe(missingWithdrawal);
        case "missing":
          candidate.observe(null);
        case "observation":
          var next = paired(trace[1]);
          next = patchRet(next, patchAcq(next.acquisition, null, null, null, true));
          candidate.observe(next);
        case "rework":
          candidateRun.invalidate("install");
          candidate.observe(paired(trace[1]));
      }
      check(candidate.phase == Failed && candidateRun.completed().length == 0, 'Live capture must refuse $fault');
      final reason = candidate.failure;
      candidate.observe(paired(trace[trace.length - 1]));
      check(candidate.failure == reason, "Later braking observations must not replace the first capture refusal");
      rejects(() -> candidate.complete());
    }
  }

  static function planningProgram():TighteningSettings return {
    targetTorqueSource: "synthetic planning fixture",
    runDownSpeed: 2,
    finalSpeed: 0.5,
    targetTorque: 0.1,
    minimumAngle: 0.05,
    maximumAngle: 0.3,
    runDownTorqueLimit: 0.05,
    finalTorqueLimit: 0.2,
    maximumRunDownAngle: 10,
    minimumStroke: 0.5,
    maximumStroke: 2
  };

  static function planningRecipe():AssemblyRecipe return AssemblyRecipe({
    version: AssemblyRecipe.VERSION,
    product: "planning-reference",
    lengthUnit: "mm",
    parts: ["screw", "support"],
    tools: ["driver"],
    connections: [],
    operations: [
      {
        id: "install",
        label: "Install reference screw",
        skill: "screwdrive",
        executor: "robot",
        requires: [],
        parts: ["screw"],
        tools: ["driver"],
        recovery: "Stop and inspect",
        checks: [
          {
            id: "secured",
            kind: "fastener",
            subject: "screw",
            fasteningScope: "installed",
            planningFastening: {
              fastening: "joint",
              member: "support",
              program: planningProgram(),
              maximumSeconds: 5
            }
          }
        ]
      },
      {
        id: "inspect",
        label: "Inspect installation",
        skill: "inspect",
        executor: "operator",
        requires: ["install"],
        parts: ["screw"],
        tools: [],
        recovery: "Rework installation",
        checks: [{id: "checked", kind: "inspection", subject: "screw"}]
      }
    ]
  });

  static function modeledPlanning(generation:Int = 0):PlanningFasteningReceipt {
    final model = TighteningModel(TighteningProgram(planningProgram()),
      {
        leadMm: 1,
        runDownMm: 1,
        leadInMm: 0.5,
        maximumAxisAngle: 0.1,
        springRate: 1000,
        prevailingTorque: 0.01,
        stiffnessNmPerRad: 1,
        stripTorque: 0.3
      });
    var attached = false;
    final process = ClockedTighteningProcess(model,
      1,
      TighteningInput(screwPresent: true,
      vacuum: true, start: false,
      angle: 0,
      strokeMm: 1,
      radialErrorMm: 0,
      axialErrorMm: 0,
      axisAngle: 0,
      damagedLeadIn: false),
      () -> attached = true);
    process.start(true);
    for (_ in 0...1000) {
      process.update(0.01);
      if (process.reading().result != ScrewdriverContract.NONE) break;
    }
    final reading = process.reading();
    check(reading.result == ScrewdriverContract.OK, "Shared model must accept the synthetic joint");
    process.start(false);
    process.vacuum(false);
    check(attached && !process.reading().vacuum, "Process must release through its actual attachment owner");
    return {
      fastener: "screw",
      programSha256: PlanningFasteningEvidence.programHash(planningProgram()),
      result: {fastening: "joint", torqueNm: reading.torqueNm, angle: reading.angle, outcome: reading.result},
      startedAt: 1,
      finishedAt: 1 + process.elapsedSeconds,
      socketReleased: !process.reading().vacuum,
      attachedTo: attached ? "support" : "",
      generation: generation
    };
  }

  static function planningRecipeChecks():Void {
    function evidence(receipt:PlanningFasteningReceipt):Array<AssemblyEvidence>
      return [{checkId: "secured", passed: true, planningFastening: receipt}];
    final authoring = planningRecipe();
    final run = AssemblyRun(authoring, "planning");
    var accepted = modeledPlanning();
    rejects(() -> run.complete("inspect", "planning", [{checkId: "checked", passed: true}]));
    rejects(() -> run.complete("install", "planning", [{checkId: "secured", passed: true}]));
    function patchReceipt(r:PlanningFasteningReceipt, ?programSha256:String, ?attachedTo:String,
        ?fastener:String, ?joint:String, ?outcome:Int, ?torqueNm:Float, ?angle:Float,
        ?socketReleased:Bool, ?finishedAt:Float, ?generation:Int):PlanningFasteningReceipt {
      final res = r.result;
      return {
        fastener: fastener ?? r.fastener,
        programSha256: programSha256 ?? r.programSha256,
        result: {
          fastening: joint ?? res.fastening,
          torqueNm: torqueNm ?? res.torqueNm,
          angle: angle ?? res.angle,
          outcome: outcome ?? res.outcome,
          diagnostic: res.diagnostic
        },
        startedAt: r.startedAt,
        finishedAt: finishedAt ?? r.finishedAt,
        socketReleased: socketReleased ?? r.socketReleased,
        attachedTo: attachedTo ?? r.attachedTo,
        generation: generation ?? r.generation
      };
    }
    for (fault in [
      "program",
      "member",
      "screw",
      "joint",
      "outcome",
      "torque",
      "angle",
      "short-angle",
      "nan",
      "released",
      "reverse-time",
      "timeout",
      "generation"
    ]) {
      final baseBad = PlanningFasteningEvidence.copy(accepted);
      final bad = switch fault {
        case "program": patchReceipt(baseBad, "changed");
        case "member": patchReceipt(baseBad, null, "other");
        case "screw": patchReceipt(baseBad, null, null, "other");
        case "joint": patchReceipt(baseBad, null, null, null, "other");
        case "outcome": patchReceipt(baseBad, null, null, null, null, ScrewdriverContract.ANGLE_OUT_OF_WINDOW);
        case "torque": patchReceipt(baseBad, null, null, null, null, null, 0.11);
        case "angle": patchReceipt(baseBad, null, null, null, null, null, null, 11);
        case "short-angle": patchReceipt(baseBad, null, null, null, null, null, null, 0);
        case "nan": patchReceipt(baseBad, null, null, null, null, null, null, Math.NaN);
        case "released": patchReceipt(baseBad, null, null, null, null, null, null, null, false);
        case "reverse-time": patchReceipt(baseBad, null, null, null, null, null, null, null, null, baseBad.startedAt);
        case "timeout": patchReceipt(baseBad, null, null, null, null, null, null, null, null, baseBad.startedAt + 6);
        case "generation": patchReceipt(baseBad, null, null, null, null, null, null, null, null, null, 1);
        case _: baseBad;
      };
      rejects(() -> run.complete("install", "planning", evidence(bad)));
      check(run.completed().length == 0, "A refused result must leave every operation pending");
    }
    for (mode in ["simulation", "physical", "walkthrough"])
      rejects(() -> AssemblyRun(planningRecipe(), mode).complete("install", mode, evidence(accepted)));
    final mixed = evidence(accepted);
    mixed[0] = {
      checkId: mixed[0].checkId,
      passed: mixed[0].passed,
      positionErrorMm: mixed[0].positionErrorMm,
      angleErrorRad: mixed[0].angleErrorRad,
      fasteningAcquisitions: [],
      fasteningRetentionAcquisitions: mixed[0].fasteningRetentionAcquisitions,
      fasteningStart: mixed[0].fasteningStart,
      planningFastening: mixed[0].planningFastening
    };
    rejects(() -> run.complete("install", "planning", mixed));
    final installCheck = authoring.operation("install").checks[0];
    final policy = installCheck.planningFastening;
    if (policy == null) throw "Missing authored planning policy";
    final s = policy.program;
    final badAuthoring = withInstallCheck(authoring, {
      id: installCheck.id,
      kind: installCheck.kind,
      subject: installCheck.subject,
      positionToleranceMm: installCheck.positionToleranceMm,
      angleToleranceRad: installCheck.angleToleranceRad,
      fasteningPolicy: installCheck.fasteningPolicy,
      fasteningTorqueSource: installCheck.fasteningTorqueSource,
      fasteningScope: installCheck.fasteningScope,
      fasteningRetention: installCheck.fasteningRetention,
      fasteningLeadInM: installCheck.fasteningLeadInM,
      planningFastening: {
        fastening: policy.fastening,
        member: policy.member,
        program: {
          runDownSpeed: s.runDownSpeed,
          finalSpeed: s.finalSpeed,
          targetTorque: 0.15,
          minimumAngle: s.minimumAngle,
          maximumAngle: s.maximumAngle,
          runDownTorqueLimit: s.runDownTorqueLimit,
          finalTorqueLimit: s.finalTorqueLimit,
          maximumRunDownAngle: s.maximumRunDownAngle,
          minimumStroke: s.minimumStroke,
          maximumStroke: s.maximumStroke,
          targetTorqueSource: s.targetTorqueSource
        },
        maximumSeconds: policy.maximumSeconds
      }
    });
    rejects(() -> AssemblyRun(badAuthoring, "planning").complete("install", "planning", evidence(accepted)));
    run.complete("install", "planning", evidence(accepted));
    accepted = patchReceipt(accepted, null, null, null, null, null, 999);
    final report = parseObject(run.report());
    final entries = fieldList(report, "evidence");
    final checks = fieldList(asObject(entries[0]), "checks");
    final stored = fieldObject(fieldObject(asObject(checks[0]), "planningFastening"), "result");
    check(fieldText(report, "mode") == "planning" && fieldNumber(stored, "torqueNm") == 0.1,
      "Report must preserve detached modeled evidence with its explicit domain");
    run.complete("inspect", "planning", [{checkId: "checked", passed: true}]);
    check(run.finished(), "Planning process result must unblock dependent recipe operations");
    check(run.invalidate("install").length == 2 && !run.finished(),
      "Rework must invalidate downstream inspection");
    rejects(() -> run.complete("install", "planning", evidence(modeledPlanning())));
    run.complete("install", "planning", evidence(modeledPlanning(run.generation)));
    check(run.completed().length == 1, "Fresh process execution must qualify the current rework generation");
    println("Planning recipe: shared process result/attachment, immutable policy, domain separation, faults and rework passed.");
  }
}
