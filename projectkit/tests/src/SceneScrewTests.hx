import materia.project.SceneScrewDefinition;
import materia.project.SceneScrewDefinition.SceneScrew;
import materia.assembly.AssemblyFrames;
import materia.assembly.AssemblyDefinition;
import materia.assembly.AssemblyDefinitionCodec;
import materia.project.SceneArtifact.SceneArtifactData;
import materia.project.ThreadRenderData;
import materia.project.SceneScrewInvocation;
import materia.project.SceneScrewInvocation.ScrewInvocation;
import materia.project.SceneWireJson;
import materia.project.SceneArtifact.SceneArtifactMissionStep;

/** Saved screw missions keep identity and qualified units at the boundary. */
class SceneScrewTests {
  static var checks = 0;
  static function check(ok:Bool, message:String):Void {
    checks++;
    if (!ok) throw message;
  }
  static function job():SceneScrew {
    return {
      delivery: Presented,
      fastening: "work/screw1:bore",
      screw: "screw1",
      clamped: "clamp",
      frame: "work",
      threadFace: "bore:cyl.side",
      presenter: "nest",
      presentSensor: "nest/present",
      socket: AssemblyFrames.identity(),
      pickup: AssemblyFrames.translation(0, 0, 0.1),
      entry: AssemblyFrames.translation(0, 0, -0.01),
      seat: AssemblyFrames.identity(),
      hole: AssemblyFrames.identity(),
      leadMm: 1,
      hand: 1,
      slot: 1,
      approach: 0.04,
      program: {
        runDownSpeed: 20,
        finalSpeed: 2,
        targetTorque: 10,
        targetTorqueSource: "test:joint-specification",
        minimumAngle: 0.2,
        maximumAngle: 1,
        runDownTorqueLimit: 2,
        finalTorqueLimit: 12,
        maximumRunDownAngle: 80,
        minimumStroke: 2,
        maximumStroke: 18
      },
      simulation: {leadInMm: 0.5, maximumAxisAngle: 0.1, prevailingTorque: 0.1, stiffnessNmPerRad: 20, stripTorque: 15}
    };
  }
  static function withFrame(f:materia.assembly.AssemblyRecord.AssemblyFrame, ?x:Float, ?z:Float, ?qx:Float,
      ?qw:Float):materia.assembly.AssemblyRecord.AssemblyFrame return {
        x: x ?? f.x,
        y: f.y,
        z: z ?? f.z,
        qx: qx ?? f.qx,
        qy: f.qy,
        qz: f.qz,
        qw: qw ?? f.qw
      };

  static function withProgram(p:SceneScrewDefinition.TighteningSettings, ?targetTorqueSource:String,
      clearSource:Bool = false, ?minimumStroke:Float,
      ?minimumAngle:Float):SceneScrewDefinition.TighteningSettings return {
        runDownSpeed: p.runDownSpeed,
        finalSpeed: p.finalSpeed,
        targetTorque: p.targetTorque,
        targetTorqueSource: clearSource ? null : (targetTorqueSource ?? p.targetTorqueSource),
        minimumAngle: minimumAngle ?? p.minimumAngle,
        maximumAngle: p.maximumAngle,
        runDownTorqueLimit: p.runDownTorqueLimit,
        finalTorqueLimit: p.finalTorqueLimit,
        maximumRunDownAngle: p.maximumRunDownAngle,
        minimumStroke: minimumStroke ?? p.minimumStroke,
        maximumStroke: p.maximumStroke
      };

  static function withSim(s:SceneScrewDefinition.ScrewSimulationSettings,
      ?prevailingTorque:Float):SceneScrewDefinition.ScrewSimulationSettings return {
        leadInMm: s.leadInMm,
        maximumAxisAngle: s.maximumAxisAngle,
        prevailingTorque: prevailingTorque ?? s.prevailingTorque,
        stiffnessNmPerRad: s.stiffnessNmPerRad,
        stripTorque: s.stripTorque
      };

  static function withJob(j:SceneScrew, ?fastening:String, ?screw:String, ?clamped:String, ?threadFace:String,
      ?presentSensor:String, ?pickup:materia.assembly.AssemblyRecord.AssemblyFrame,
      ?entry:materia.assembly.AssemblyRecord.AssemblyFrame, ?seat:materia.assembly.AssemblyRecord.AssemblyFrame,
      ?hole:materia.assembly.AssemblyRecord.AssemblyFrame, ?leadMm:Float, ?hand:Int,
      ?program:SceneScrewDefinition.TighteningSettings, ?simulation:SceneScrewDefinition.ScrewSimulationSettings,
      ?recovery:SceneScrewDefinition.ScrewRecovery):SceneScrew return {
        fastening: fastening ?? j.fastening,
        screw: screw ?? j.screw,
        frame: j.frame,
        threadFace: threadFace ?? j.threadFace,
        presenter: j.presenter,
        presentSensor: presentSensor ?? j.presentSensor,
        socket: j.socket,
        pickup: pickup ?? j.pickup,
        entry: entry ?? j.entry,
        seat: seat ?? j.seat,
        hole: hole ?? j.hole,
        leadMm: leadMm ?? j.leadMm,
        hand: hand ?? j.hand,
        slot: j.slot,
        program: program ?? j.program,
        simulation: simulation ?? j.simulation,
        approach: j.approach,
        recovery: recovery ?? j.recovery,
        delivery: j.delivery,
        clamped: clamped ?? j.clamped
      };

  static function withPartThreads(p:materia.project.SceneArtifact.SceneArtifactPart,
      threads:Array<ThreadRenderData>):materia.project.SceneArtifact.SceneArtifactPart return {
        id: p.id,
        name: p.name,
        closed: p.closed,
        red: p.red,
        green: p.green,
        blue: p.blue,
        appearance: p.appearance,
        materialId: p.materialId,
        materialDensity: p.materialDensity,
        materialSpec: p.materialSpec,
        volume: p.volume,
        centerOfMass: p.centerOfMass,
        inertia: p.inertia,
        physicalMassKg: p.physicalMassKg,
        physicalMassDeclared: p.physicalMassDeclared,
        physicalInertiaKgM2: p.physicalInertiaKgM2,
        vertexCount: p.vertexCount,
        indexCount: p.indexCount,
        vertices: p.vertices,
        normals: p.normals,
        indices: p.indices,
        edgeSegments: p.edgeSegments,
        edgeIds: p.edgeIds,
        faceRanges: p.faceRanges,
        faceDescriptors: p.faceDescriptors,
        threads: threads,
        details: p.details
      };

  static function withDataParts(d:SceneArtifactData,
      parts:Array<materia.project.SceneArtifact.SceneArtifactPart>):SceneArtifactData return {
        sheets: d.sheets,
        lengthUnit: d.lengthUnit,
        metresPerUnit: d.metresPerUnit,
        parts: parts,
        assemblyDefinition: d.assemblyDefinition,
        assemblyState: d.assemblyState,
        presentation: d.presentation,
        recipeDocument: d.recipeDocument,
        recipeDiagnostics: d.recipeDiagnostics,
        machining: d.machining,
        mobileBase: d.mobileBase,
        missions: d.missions,
        robotTools: d.robotTools,
        robotSensors: d.robotSensors,
        machineMotion: d.machineMotion,
        controllers: d.controllers,
        signals: d.signals,
        project: d.project,
        printing: d.printing,
        wireCutting: d.wireCutting
      };

  static function bad(candidate:SceneScrew, diagnostic:String):Void {
    var error = "";
    try SceneScrewDefinition.validate(candidate,
      ["screw1", "work", "clamp", "nest"]) catch (value:Exception) error = '$value';
    check(error.indexOf(diagnostic) >= 0, 'Expected "$diagnostic", got "$error"');
  }
  public static function namedFace(data:SceneArtifactData, thread:ThreadRenderData):Void {
    var occs:Array<materia.assembly.AssemblyDefinition.AssemblyComponentOccurrence> = [for (id in [
      "screw1",
      "work",
      "clamp",
      "nest"
    ]) {
      id: id, definition: "part", initialPose: AssemblyFrames.identity()
    }];
    var sensors:Array<materia.assembly.AssemblyDefinition.AssemblySensor> = [
      {id: "nest/present", kind: "presence", occurrence: "nest", connector: "sense", range: 8}
    ];
    var flat:AssemblyDefinition = {
      schemaVersion: AssemblyDefinitionCodec.VERSION,
      id: "screw-test",
      lengthUnit: "mm",
      definitions: [],
      joints: [],
      occurrences: occs,
      sensors: sensors
    };
    var hole:materia.assembly.AssemblyRecord.AssemblyFrame = {x: 0.004, y: 0.005, z: 0.006, qx: 1, qy: 0, qz: 0, qw: 0};
    var candidate = withJob(job(), null, null, null, null, null, null, hole,
      AssemblyFrames.compose(hole, AssemblyFrames.translation(0, 0, 0.01)), hole, 2, -1);
    SceneScrewDefinition.validateScene(candidate, flat, data);
    check(true, "Named thread resolves its own millimetre origin, hand and multi-start lead");
    function refused(c:SceneScrew, d:SceneArtifactData, diagnostic:String):Void {
      var error = "";
      try SceneScrewDefinition.validateScene(c, flat, d) catch (value:Exception) error = '$value';
      check(error.indexOf(diagnostic) >= 0, 'Expected "$diagnostic", got "$error"');
    }
    refused(withJob(candidate, null, null, null, "other:cyl.side"), data, "has no internal thread");
    refused(withJob(candidate, null, null, null, null, null, null, null, null, null, null, 1), data, "lead or hand");
    thread.origin[0] = 4.1;
    refused(candidate, data, "hole frame disagrees");
    thread.origin[0] = 4;
    refused(withJob(candidate, null, null, null, null, "elsewhere/present"), data, "missing or ambiguous");
    var dupParts = data.parts.copy();
    dupParts[0] = withPartThreads(dupParts[0], [thread, thread]);
    refused(candidate, withDataParts(data, dupParts), "named thread is ambiguous");
    println("Scene screw named faces: 6 checks passed");
    var spareOcc:materia.assembly.AssemblyDefinition.AssemblyComponentOccurrence = {
      id: "spare", definition: "part", initialPose: AssemblyFrames.identity()
    };
    occs.push(spareOcc);
    occs.push({id: "reserve", definition: "nest", initialPose: AssemblyFrames.identity()});
    occs.push({id: "bin", definition: "bin", initialPose: AssemblyFrames.identity()});
    var reserveSensor:materia.assembly.AssemblyDefinition.AssemblySensor = {
      id: "reserve/present", kind: "presence", occurrence: "reserve", connector: "sense", range: 8
    };
    sensors.push(reserveSensor);
    var rec:SceneScrewDefinition.ScrewRecovery = {
      replacement: {
        screw: "spare",
        presenter: "reserve",
        presentSensor: "reserve/present",
        pickup: AssemblyFrames.identity()
      },
      rejectMember: "bin",
      reject: AssemblyFrames.translation(0, 0, 0.1)
    };
    var withRec = withJob(candidate, null, null, null, null, null, null, null, null, null, null, null, null, null, rec);
    SceneScrewDefinition.validateScene(withRec, flat, data);
    check(true, "The replacement resolves its exact component and scoped presence sensor");
    occs[4] = {id: "spare", definition: "similar-part", initialPose: AssemblyFrames.identity()};
    refused(withRec, data, "exact screw component definition");
    occs[4] = spareOcc;
    sensors[1] = {id: "reserve/present", kind: "presence", occurrence: "nest", connector: "sense", range: 8};
    refused(withRec, data, "replacement presenter sensor");
    sensors[1] = reserveSensor;
    sensors.push(reserveSensor);
    refused(withRec, data, "replacement presenter sensor");
    sensors.pop();
    occs.pop();
    refused(withRec, data, 'recovery occurrence "bin"');
    println("Scene screw recovery identity: 5 checks passed");
  }
  public static function run():Void {
    var source = job();
    var restored = SceneScrewDefinition.decode(std.wire.JsonWire.encode(source));
    SceneScrewDefinition.validate(restored, ["screw1", "work", "clamp", "nest"]);
    check(restored.screw == "screw1" && restored.clamped == "clamp" && restored.threadFace == "bore:cyl.side",
      "Named screw, clamped member and face survive decoding");
    check(SceneScrewDefinition.runDownMm(restored) == 10 && restored.approach == 0.04,
      "Run-down converts metre frames to mm without changing approach units");
    check(restored.program.targetTorque == 10 && restored.program.targetTorqueSource == "test:joint-specification"
      && restored.simulation.stiffnessNmPerRad == 20,
      "Qualified program and simulation response remain independent");
    var base = job();
    bad(withJob(base, null, "missing"), 'occurrence "missing"');
    bad(withJob(base, null, null, null, ""), "topological face names");
    bad(withJob(base, null, "work"), "own occurrence");
    bad(withJob(base, null, null, "missing"), 'occurrence "missing"');
    bad(withJob(base, null, null, "work"), "distinct");
    bad(withJob(base, null, null, null, null, null, null, withFrame(base.entry, null, null, null, 2)), "unit rotation");
    bad(withJob(base, null, null, null, null, null, null, withFrame(base.entry, 0.001)), "named thread axis");
    bad(withJob(base, null, null, null, null, null, null, withFrame(base.entry, null, 0.001)),
      "behind the thread entry");
    bad(withJob(base, null, null, null, null, null, null, null, withFrame(base.seat, null, null, 1)), "unit rotation");
    bad(withJob(base, null, null, null, null, null, null, null, null, null, null, 0), "thread hand");
    bad(withJob(base, null, null, null, null, null, null, null, null, null, 0), "lead and approach");
    var copied = SceneScrewDefinition.copyProgram(source.program);
    check(copied.targetTorqueSource == "test:joint-specification",
      "Program copies preserve target specification identity");
    var omitted = withJob(base, null, null, null, null, null, null, null, null, null, null, null,
      withProgram(base.program, null, true));
    var restoredOmitted = SceneScrewDefinition.decode(std.wire.JsonWire.encode(omitted));
    SceneScrewDefinition.validate(restoredOmitted, ["screw1", "work", "clamp", "nest"]);
    check(restoredOmitted.program.targetTorqueSource == null,
      "Directly authored programs may omit target specification identity");
    bad(withJob(base, null, null, null, null, null, null, null, null, null, null, null,
      withProgram(base.program, " ")), "torque source");
    bad(withJob(base, null, null, null, null, null, null, null, null, null, null, null,
      withProgram(base.program, "")), "torque source");
    bad(withJob(base, null, null, null, null, null, null, null, null, null, null, null,
      withProgram(base.program, null, false, 18)), "no room to follow");
    bad(withJob(base, null, null, null, null, null, null, null, null, null, null, null,
      withProgram(base.program, null, false, null, 2)), "inconsistent windows");
    bad(withJob(base, null, null, null, null, null, null, null, null, null, null, null, null,
      withSim(base.simulation, -1)), "prevailing torque");
    for (value in [1.5, 2147483648.0]) {
      var encoded = std.wire.JsonWire.encode(job());
      var malformed = encoded.replace('["14:slot",1]', '["14:slot",' + '$value' + ']');
      if (malformed == encoded) throw "Wire slot mutation did not find its explicit field ID";
      var refused = false;
      try {
        SceneScrewDefinition.decode(malformed);
      } catch (_:Exception) refused = true;
      check(refused, 'Fractional and overflowing slots are rejected before integer conversion: $value');
    }
    var validRecovery:SceneScrewDefinition.ScrewRecovery = {
      replacement: {
        screw: "spare",
        presenter: "reserve",
        presentSensor: "reserve/present",
        pickup: AssemblyFrames.translation(0, 0, 0.1)
      },
      rejectMember: "bin",
      reject: AssemblyFrames.translation(0, 0, 0.1)
    };
    var recovering = withJob(base, null, null, null, null, null, null, null, null, null, null, null, null, null,
      validRecovery);
    var restoredRecovery = SceneScrewDefinition.decode(std.wire.JsonWire.encode(recovering));
    SceneScrewDefinition.validate(restoredRecovery, ["screw1", "work", "clamp", "nest", "spare", "reserve", "bin"]);
    var replacement = SceneScrewDefinition.replacement(restoredRecovery);
    check(replacement.screw == "spare" && replacement.fastening == recovering.fastening
      && replacement.threadFace == recovering.threadFace && replacement.clamped == recovering.clamped,
      "A replacement changes only supply identity while preserving the exact CAD connection");
    var badScrewRec:SceneScrewDefinition.ScrewRecovery = {
      replacement: {
        screw: "screw1",
        presenter: validRecovery.replacement.presenter,
        presentSensor: validRecovery.replacement.presentSensor,
        pickup: validRecovery.replacement.pickup
      },
      rejectMember: validRecovery.rejectMember,
      reject: validRecovery.reject
    };
    var rejected = false;
    try SceneScrewDefinition.validate(withJob(base, null, null, null, null, null, null, null, null, null, null, null,
      null, null, badScrewRec),
      ["screw1", "work", "clamp", "nest", "reserve", "bin"]) catch (_:Exception) rejected = true;
    check(rejected, "A replacement cannot reuse the original occurrence");
    var badRejectRec:SceneScrewDefinition.ScrewRecovery = {
      replacement: validRecovery.replacement,
      rejectMember: validRecovery.rejectMember,
      reject: withFrame(validRecovery.reject, null, null, null, 2)
    };
    rejected = false;
    try SceneScrewDefinition.validate(withJob(base, null, null, null, null, null, null, null, null, null, null, null,
      null, null, badRejectRec),
      ["screw1", "work", "clamp", "nest", "spare", "reserve", "bin"]) catch (_:Exception) rejected = true;
    check(rejected, "Reject frames require a unit rotation");
    println('Scene screw definitions: $checks checks passed');
    runInvocations();
  }
  static function runInvocations():Void {
    checks = 0;
    var base = job();
    var pickup = base.pickup;
    if (pickup == null) throw "Qualified screw job is missing pickup frame";
    var qualified = withJob(base, null, null, null, null, null, null, null, null, null, null, null, null, null, {
      replacement: {screw: "spare", presenter: "reserve", presentSensor: "reserve/present", pickup: pickup},
      rejectMember: "bin",
      reject: pickup
    });
    var staged:Array<SceneArtifactMissionStep> = [
      {kind: "screw", screw: Snug(qualified, 2)},
      {kind: "screw", screw: Final(qualified.fastening)}
    ];
    SceneScrewInvocation.validate(staged);
    var invocation:ScrewInvocation = Snug(qualified, 2);
    var restored:ScrewInvocation =
      std.wire.JsonWire.decode<ScrewInvocation>(std.wire.JsonWire.encode(invocation)).unwrap();
    check(switch restored {
      case Snug(job, slot):
        slot == 2 && job.slot == 1 && job.recovery != null;
      case _:
        false;
    }, "Wire IDs retain distinct snug/final slots and one replacement definition");
    check(SceneScrewInvocation.job(staged[1].screw, staged) == qualified,
      "Final resolves the exact canonical snug job without another geometry or supply copy");
    var required:ScrewInvocation = Required(qualified);
    restored = SceneScrewInvocation.decode(std.wire.JsonWire.encode(required));
    check(switch restored {
      case Required(job):
        job.fastening == qualified.fastening && job.recovery != null;
      case _:
        false;
    }, "Required fastening success has its own wire constructor and retains the exact recovery supply");
    var requiredSteps:Array<SceneArtifactMissionStep> = [{kind: "screw", screw: required}];
    SceneScrewInvocation.validate(requiredSteps);
    check(SceneScrewInvocation.job(required, requiredSteps) == qualified,
      "A required single pass resolves its original CAD job");
    function refused(steps:Array<SceneArtifactMissionStep>):Void {
      var failed = false;
      try SceneScrewInvocation.validate(steps) catch (_:Exception) failed = true;
      check(failed, "Invalid stage or supply ownership must be rejected");
    }
    refused([staged[1]]);
    refused([requiredSteps[0], {kind: "screw", screw: Single(qualified)}]);
    refused([staged[0]]);
    refused([staged[0], staged[1], staged[1]]);
    refused([staged[1], staged[0]]);
    refused([{kind: "screw", screw: Snug(qualified, 1)}, staged[1]]);
    refused([{kind: "screw", screw: Single(qualified)}, staged[0], staged[1]]);
    var other = withJob(job(), "second-connection");
    refused([{kind: "screw", screw: Single(qualified)}, {kind: "screw", screw: Single(other)}]);
    var unqualified = job();
    refused([{kind: "screw", screw: Snug(unqualified, 2)}, {kind: "screw", screw: Final(unqualified.fastening)}]);
    refused([{kind: "screw"}]);
    var unnamed = withJob(job(), "");
    refused([{kind: "screw", screw: Single(unnamed)}]);
    var missingSupply = withJob(job(), null, "");
    refused([{kind: "screw", screw: Single(missingSupply)}]);
    println('Scene screw invocation: $checks checks passed');
    runWireNumbers(qualified);
  }
  static function runWireNumbers(qualified:SceneScrew):Void {
    checks = 0;
    var encoded = std.wire.JsonWire.encode(qualified);
    var malformed = encoded.replace('["14:slot",1]', '["14:slot","1"]');
    var failed = false;
    try {
      SceneScrewDefinition.decode(malformed);
    } catch (_:Exception) failed = true;
    check(malformed != encoded && failed, "Numeric strings cannot stand in for a qualified integer slot");
    var badId = encoded.replace('"1:runDownSpeed"', '"4294967297:runDownSpeed"');
    failed = false;
    try {
      SceneScrewDefinition.decode(badId);
    } catch (_:Exception) failed = true;
    check(badId != encoded && failed,
      "Nested program field IDs cannot wrap into a valid field through annotated-string parsing");
    var invocation:ScrewInvocation = Snug(qualified, 2);
    var staged = std.wire.JsonWire.encode(invocation);
    for (value in ["2147483648", "-2147483649", "1.5", '"2"']) {
      // Replace the final argument without depending on field order inside the job.
      var end = staged.lastIndexOf(",2]]]");
      if (end < 0) throw "Wire snug mutation did not find its final numeric argument";
      var corrupted = staged.substr(0, end) + ',' + value + staged.substr(end + 2);
      failed = false;
      try {
        SceneScrewInvocation.decode(corrupted);
      } catch (_:Exception) failed = true;
      check(failed, 'Snug slot refuses non-integer JSON values: $value');
    }
    var restored = SceneScrewInvocation.decode(staged);
    check(switch restored {
      case Snug(_, slot):
        slot == 2;
      case _:
        false;
    }, "Current valid snug slot remains decodable");
    var text = '{"coordinate":2147483648,"minimum":-2147483648,"label":"2147483648 \\\"quoted\\\""}';
    var preserved = SceneWireJson.preserveNumbers(text);
    var raw = std.json.Json.parse(preserved).unwrap().asObject();
    check(raw != null && raw.number("coordinate") == 2147483648.0 && raw.number("minimum") == -2147483648.0,
      "Large Float coordinates retain their value while the signed Int32 boundary remains valid");
    check(raw != null && raw.string("label") == '2147483648 "quoted"',
      "Numeric preservation leaves quoted and escaped text unchanged");
    var largeBase = job(), basePickup = largeBase.pickup;
    if (basePickup == null) throw "Fixture lost its presented pickup";
    var largePickup = withFrame(basePickup, 2147483648.0);
    var large = withJob(largeBase, null, null, null, null, null, largePickup);
    var mission:materia.project.SceneArtifact.SceneArtifactMission = {steps: [{kind: "screw", screw: Single(large)}]};
    var encodedMission = @:privateAccess materia.project.SceneArtifact.encodeMission(mission);
    var decodedMission = @:privateAccess materia.project.SceneArtifact.decodeMission(encodedMission);
    var decodedJob = SceneScrewInvocation.job(decodedMission.steps[0].screw, decodedMission.steps);
    if (decodedJob == null) throw "Decoded mission lost its fastening";
    var decodedPickup = decodedJob.pickup;
    if (decodedPickup == null) throw "Decoded presenter lost its pickup frame";
    check(decodedPickup.x == largePickup.x,
      "Mission envelope encoding preserves large Float coordinates through its intermediate JSON parse");
    println('Scene wire numbers: $checks checks passed');
  }
}
