import materia.assembly.AssemblyDefinition;
import materia.assembly.AssemblyDefinitionCodec;
import materia.assembly.AssemblyFrames;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.process.screwdriving.SceneScrewDefinition;
import materia.process.screwdriving.SceneScrewDefinition.SceneScrew;
import materia.process.screwdriving.SceneScrewInvocation;
import materia.process.screwdriving.SceneScrewInvocation.ScrewInvocation;
import materia.process.screwdriving.ScrewdrivingArtifact;
import materia.project.JsonWireNumbers;
import materia.project.SceneArtifact.SceneArtifactData;
import materia.project.SceneArtifact.SceneArtifactMissionStep;
import materia.project.ThreadRenderData;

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
  static function withFrame(f:AssemblyFrame, ?x:Float, ?z:Float, ?qx:Float,
      ?qw:Float):AssemblyFrame return AssemblyFrame(x ?? f.x, f.y, z ?? f.z,
    qx ?? f.qx, f.qy, f.qz, qw ?? f.qw);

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

  static function withJob(j:SceneScrew, patch:SceneScrewPatch):SceneScrew return {
    fastening: patch.fastening ?? j.fastening,
    screw: patch.screw ?? j.screw,
    frame: j.frame,
    threadFace: patch.threadFace ?? j.threadFace,
    presenter: j.presenter,
    presentSensor: patch.presentSensor ?? j.presentSensor,
    socket: j.socket,
    pickup: patch.pickup ?? j.pickup,
    entry: patch.entry ?? j.entry,
    seat: patch.seat ?? j.seat,
    hole: patch.hole ?? j.hole,
    leadMm: patch.leadMm ?? j.leadMm,
    hand: patch.hand ?? j.hand,
    slot: j.slot,
    program: patch.program ?? j.program,
    simulation: patch.simulation ?? j.simulation,
    approach: j.approach,
    recovery: patch.recovery ?? j.recovery,
    delivery: j.delivery,
    clamped: patch.clamped ?? j.clamped
  };

  static function withPartThreads(p:materia.project.SceneArtifact.SceneArtifactPart,
      threads:Array<ThreadRenderData>):materia.project.SceneArtifact.SceneArtifactPart return {
        id: p.id,
        name: p.name,
        closed: p.closed,
        comparisonTarget: p.comparisonTarget,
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
        extensions: d.extensions,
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
        printing: d.printing
      };

  static function part(threads:Array<ThreadRenderData>):materia.project.SceneArtifact.SceneArtifactPart return {
    id: "part",
    name: "Part",
    red: 0.2,
    green: 0.3,
    blue: 0.4,
    vertexCount: 0,
    indexCount: 0,
    vertices: std.bytes.Bytes.alloc(0),
    normals: std.bytes.Bytes.alloc(0),
    indices: std.bytes.Bytes.alloc(0),
    faceRanges: [],
    threads: threads
  };

  static function same(job:Null<SceneScrew>, expected:SceneScrew):Bool
    return job != null && std.wire.JsonWire.encode(job) == std.wire.JsonWire.encode(expected);

  static function bad(candidate:SceneScrew, diagnostic:String):Void {
    var error = "";
    try SceneScrewDefinition.validate(candidate,
      ["screw1", "work", "clamp", "nest"]) catch (value:Exception) error = '$value';
    check(error.contains(diagnostic), 'Expected "$diagnostic", got "$error"');
  }
  static function namedFace():Void {
    final thread:ThreadRenderData = {
      faceName: "bore:cyl.side",
      faceIndex: 7,
      origin: [4.0, 5.0, 6.0],
      xDirection: [1.0, 0.0, 0.0],
      direction: [0.0, 0.0, -1.0],
      spec: {
        designation: "M6x1 2-start LH",
        majorDiameter: 6.0,
        pitch: 1.0,
        starts: 2,
        hand: LeftHand,
        internal: true,
        toleranceClass: "6H",
        profile: Metric
      },
      length: 10.0,
      ringAtStart: true,
      ringAtEnd: true
    };
    final data:SceneArtifactData = {metresPerUnit: 0.001, parts: [part([thread])]};
    final occs:Array<materia.assembly.AssemblyDefinition.AssemblyComponentOccurrence> = [for (id in [
      "screw1",
      "work",
      "clamp",
      "nest"
    ]) {
      id: id, definition: "part", initialPose: AssemblyFrames.identity()
    }];
    final sensors:Array<materia.assembly.AssemblyDefinition.AssemblySensor> = [
      {id: "nest/present", kind: "presence", occurrence: "nest", connector: "sense", range: 8}
    ];
    final flat:AssemblyDefinition = {
      schemaVersion: AssemblyDefinitionCodec.VERSION,
      id: "screw-test",
      lengthUnit: "mm",
      definitions: [],
      joints: [],
      occurrences: occs,
      sensors: sensors
    };
    final hole:AssemblyFrame = AssemblyFrame(0.004, 0.005, 0.006, 1, 0, 0, 0);
    final candidate = withJob(job(), {
      entry: hole,
      seat: AssemblyFrames.compose(hole, AssemblyFrames.translation(0, 0, 0.01)),
      hole: hole,
      leadMm: 2,
      hand: -1
    });
    SceneScrewDefinition.validateScene(candidate, flat, data);
    check(true, "Named thread resolves its own millimetre origin, hand and multi-start lead");
    function refused(c:SceneScrew, d:SceneArtifactData, diagnostic:String):Void {
      var error = "";
      try SceneScrewDefinition.validateScene(c, flat, d) catch (value:Exception) error = '$value';
      check(error.contains(diagnostic), 'Expected "$diagnostic", got "$error"');
    }
    refused(withJob(candidate, {threadFace: "other:cyl.side"}), data, "has no internal thread");
    refused(withJob(candidate, {hand: 1}), data, "lead or hand");
    thread.origin[0] = 4.1;
    refused(candidate, data, "hole frame disagrees");
    thread.origin[0] = 4;
    refused(withJob(candidate, {presentSensor: "elsewhere/present"}), data, "missing or ambiguous");
    final dupParts = data.parts.copy();
    dupParts[0] = withPartThreads(dupParts[0], [thread, thread]);
    refused(candidate, withDataParts(data, dupParts), "named thread is ambiguous");
    println("Scene screw named faces: 6 checks passed");
    final spareOcc:materia.assembly.AssemblyDefinition.AssemblyComponentOccurrence = {
      id: "spare", definition: "part", initialPose: AssemblyFrames.identity()
    };
    occs.push(spareOcc);
    occs.push({id: "reserve", definition: "nest", initialPose: AssemblyFrames.identity()});
    occs.push({id: "bin", definition: "bin", initialPose: AssemblyFrames.identity()});
    final reserveSensor:materia.assembly.AssemblyDefinition.AssemblySensor = {
      id: "reserve/present", kind: "presence", occurrence: "reserve", connector: "sense", range: 8
    };
    sensors.push(reserveSensor);
    final rec:SceneScrewDefinition.ScrewRecovery = {
      replacement: {
        screw: "spare",
        presenter: "reserve",
        presentSensor: "reserve/present",
        pickup: AssemblyFrames.identity()
      },
      rejectMember: "bin",
      reject: AssemblyFrames.translation(0, 0, 0.1)
    };
    final withRec = withJob(candidate, {recovery: rec});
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
    final source = job();
    final restored = SceneScrewDefinition.decode(std.wire.JsonWire.encode(source));
    SceneScrewDefinition.validate(restored, ["screw1", "work", "clamp", "nest"]);
    check(restored.screw == "screw1" && restored.clamped == "clamp" && restored.threadFace == "bore:cyl.side",
      "Named screw, clamped member and face survive decoding");
    check(SceneScrewDefinition.runDownMm(restored) == 10 && restored.approach == 0.04,
      "Run-down converts metre frames to mm without changing approach units");
    check(restored.program.targetTorque == 10 && restored.program.targetTorqueSource == "test:joint-specification"
      && restored.simulation.stiffnessNmPerRad == 20,
      "Qualified program and simulation response remain independent");
    final base = job();
    bad(withJob(base, {screw: "missing"}), 'occurrence "missing"');
    bad(withJob(base, {threadFace: ""}), "topological face names");
    bad(withJob(base, {screw: "work"}), "own occurrence");
    bad(withJob(base, {clamped: "missing"}), 'occurrence "missing"');
    bad(withJob(base, {clamped: "work"}), "distinct");
    bad(withJob(base, {entry: withFrame(base.entry, null, null, null, 2)}), "unit rotation");
    bad(withJob(base, {entry: withFrame(base.entry, 0.001)}), "named thread axis");
    bad(withJob(base, {entry: withFrame(base.entry, null, 0.001)}), "behind the thread entry");
    bad(withJob(base, {seat: withFrame(base.seat, null, null, 1)}), "unit rotation");
    bad(withJob(base, {hand: 0}), "thread hand");
    bad(withJob(base, {leadMm: 0}), "lead and approach");
    final copied = SceneScrewDefinition.copyProgram(source.program);
    check(copied.targetTorqueSource == "test:joint-specification",
      "Program copies preserve target specification identity");
    final omitted = withJob(base, {program: withProgram(base.program, null, true)});
    final restoredOmitted = SceneScrewDefinition.decode(std.wire.JsonWire.encode(omitted));
    SceneScrewDefinition.validate(restoredOmitted, ["screw1", "work", "clamp", "nest"]);
    check(restoredOmitted.program.targetTorqueSource == null,
      "Directly authored programs may omit target specification identity");
    bad(withJob(base, {program: withProgram(base.program, " ")}), "torque source");
    bad(withJob(base, {program: withProgram(base.program, "")}), "torque source");
    bad(withJob(base, {program: withProgram(base.program, null, false, 18)}), "no room to follow");
    bad(withJob(base, {program: withProgram(base.program, null, false, null, 2)}), "inconsistent windows");
    bad(withJob(base, {simulation: withSim(base.simulation, -1)}), "prevailing torque");
    for (value in [1.5, 2147483648.0]) {
      final encoded = std.wire.JsonWire.encode(job());
      final malformed = encoded.replace('["14:slot",1]', '["14:slot",' + '$value' + ']');
      if (malformed == encoded) throw "Wire slot mutation did not find its explicit field ID";
      var refused = false;
      try {
        SceneScrewDefinition.decode(malformed);
      } catch (_:Exception) refused = true;
      check(refused, 'Fractional and overflowing slots are rejected before integer conversion: $value');
    }
    final validRecovery:SceneScrewDefinition.ScrewRecovery = {
      replacement: {
        screw: "spare",
        presenter: "reserve",
        presentSensor: "reserve/present",
        pickup: AssemblyFrames.translation(0, 0, 0.1)
      },
      rejectMember: "bin",
      reject: AssemblyFrames.translation(0, 0, 0.1)
    };
    final recovering = withJob(base, {recovery: validRecovery});
    final restoredRecovery = SceneScrewDefinition.decode(std.wire.JsonWire.encode(recovering));
    SceneScrewDefinition.validate(restoredRecovery, ["screw1", "work", "clamp", "nest", "spare", "reserve", "bin"]);
    final replacement = SceneScrewDefinition.replacement(restoredRecovery);
    check(replacement.screw == "spare" && replacement.fastening == recovering.fastening
      && replacement.threadFace == recovering.threadFace && replacement.clamped == recovering.clamped,
      "A replacement changes only supply identity while preserving the exact CAD connection");
    final badScrewRec:SceneScrewDefinition.ScrewRecovery = {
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
    try SceneScrewDefinition.validate(withJob(base, {recovery: badScrewRec}),
      ["screw1", "work", "clamp", "nest", "reserve", "bin"]) catch (_:Exception) rejected = true;
    check(rejected, "A replacement cannot reuse the original occurrence");
    final badRejectRec:SceneScrewDefinition.ScrewRecovery = {
      replacement: validRecovery.replacement,
      rejectMember: validRecovery.rejectMember,
      reject: withFrame(validRecovery.reject, null, null, null, 2)
    };
    rejected = false;
    try SceneScrewDefinition.validate(withJob(base, {recovery: badRejectRec}),
      ["screw1", "work", "clamp", "nest", "spare", "reserve", "bin"]) catch (_:Exception) rejected = true;
    check(rejected, "Reject frames require a unit rotation");
    println('Scene screw definitions: $checks checks passed');
    runInvocations();
    namedFace();
  }
  static function runInvocations():Void {
    checks = 0;
    final base = job();
    final pickup = base.pickup;
    if (pickup == null) throw "Qualified screw job is missing pickup frame";
    final qualified = withJob(base, {
      recovery: {
        replacement: {screw: "spare", presenter: "reserve", presentSensor: "reserve/present", pickup: pickup},
        rejectMember: "bin",
        reject: pickup
      }
    });
    final staged:Array<SceneArtifactMissionStep> = [
      {kind: "screw", extensions: [ScrewdrivingArtifact.screwExtension(Snug(qualified, 2))]},
      {kind: "screw", extensions: [ScrewdrivingArtifact.screwExtension(Final(qualified.fastening))]}
    ];
    SceneScrewInvocation.validate(staged);
    final invocation:ScrewInvocation = Snug(qualified, 2);
    var restored:ScrewInvocation =
      std.wire.JsonWire.decode<ScrewInvocation>(std.wire.JsonWire.encode(invocation)).unwrap();
    check(switch restored {
      case Snug(job, slot):
        slot == 2 && job.slot == 1 && job.recovery != null;
      case _:
        false;
    }, "Wire IDs retain distinct snug/final slots and one replacement definition");
    check(same(SceneScrewInvocation.job(ScrewdrivingArtifact.invocation(staged[1]), staged), qualified),
      "Final resolves the exact canonical snug job without another geometry or supply copy");
    final required:ScrewInvocation = Required(qualified);
    restored = SceneScrewInvocation.decode(std.wire.JsonWire.encode(required));
    check(switch restored {
      case Required(job):
        job.fastening == qualified.fastening && job.recovery != null;
      case _:
        false;
    }, "Required fastening success has its own wire constructor and retains the exact recovery supply");
    final requiredSteps:Array<SceneArtifactMissionStep> = [{
      kind: "screw",
      extensions: [ScrewdrivingArtifact.screwExtension(required)]
    }];
    SceneScrewInvocation.validate(requiredSteps);
    check(same(SceneScrewInvocation.job(required, requiredSteps), qualified),
      "A required single pass resolves its original CAD job");
    function refused(steps:Array<SceneArtifactMissionStep>):Void {
      var failed = false;
      try SceneScrewInvocation.validate(steps) catch (_:Exception) failed = true;
      check(failed, "Invalid stage or supply ownership must be rejected");
    }
    refused([staged[1]]);
    refused([requiredSteps[0], {kind: "screw", extensions: [ScrewdrivingArtifact.screwExtension(Single(qualified))]}]);
    refused([staged[0]]);
    refused([staged[0], staged[1], staged[1]]);
    refused([staged[1], staged[0]]);
    refused([{kind: "screw", extensions: [ScrewdrivingArtifact.screwExtension(Snug(qualified, 1))]}, staged[1]]);
    refused([
      {kind: "screw", extensions: [ScrewdrivingArtifact.screwExtension(Single(qualified))]},
      staged[0],
      staged[1]
    ]);
    final other = withJob(job(), {fastening: "second-connection"});
    refused([
      {kind: "screw", extensions: [ScrewdrivingArtifact.screwExtension(Single(qualified))]},
      {kind: "screw", extensions: [ScrewdrivingArtifact.screwExtension(Single(other))]}
    ]);
    final unqualified = job();
    refused([
      {kind: "screw", extensions: [ScrewdrivingArtifact.screwExtension(Snug(unqualified, 2))]},
      {kind: "screw", extensions: [ScrewdrivingArtifact.screwExtension(Final(unqualified.fastening))]}
    ]);
    refused([{kind: "screw"}]);
    final unnamed = withJob(job(), {fastening: ""});
    refused([{kind: "screw", extensions: [ScrewdrivingArtifact.screwExtension(Single(unnamed))]}]);
    final missingSupply = withJob(job(), {screw: ""});
    refused([{kind: "screw", extensions: [ScrewdrivingArtifact.screwExtension(Single(missingSupply))]}]);
    println('Scene screw invocation: $checks checks passed');
    runWireNumbers(qualified);
  }
  static function runWireNumbers(qualified:SceneScrew):Void {
    checks = 0;
    final encoded = std.wire.JsonWire.encode(qualified);
    final malformed = encoded.replace('["14:slot",1]', '["14:slot","1"]');
    var failed = false;
    try {
      SceneScrewDefinition.decode(malformed);
    } catch (_:Exception) failed = true;
    check(malformed != encoded && failed, "Numeric strings cannot stand in for a qualified integer slot");
    final badId = encoded.replace('"1:runDownSpeed"', '"4294967297:runDownSpeed"');
    failed = false;
    try {
      SceneScrewDefinition.decode(badId);
    } catch (_:Exception) failed = true;
    check(badId != encoded && failed,
      "Nested program field IDs cannot wrap into a valid field through annotated-string parsing");
    final invocation:ScrewInvocation = Snug(qualified, 2);
    final staged = std.wire.JsonWire.encode(invocation);
    for (value in ["2147483648", "-2147483649", "1.5", '"2"']) {
      // Replace the final argument without depending on field order inside the job.
      final split = staged.splitOnceLast(",2]]]");
      if (split == null) throw "Wire snug mutation did not find its final numeric argument";
      final corrupted = split.before + ',' + value + "]]]" + split.after;
      failed = false;
      try {
        SceneScrewInvocation.decode(corrupted);
      } catch (_:Exception) failed = true;
      check(failed, 'Snug slot refuses non-integer JSON values: $value');
    }
    final restored = SceneScrewInvocation.decode(staged);
    check(switch restored {
      case Snug(_, slot):
        slot == 2;
      case _:
        false;
    }, "Current valid snug slot remains decodable");
    final text = '{"coordinate":2147483648,"minimum":-2147483648,"label":"2147483648 \\\"quoted\\\""}';
    final preserved = JsonWireNumbers.preserveNumbers(text);
    final raw = std.json.Json.parse(preserved).unwrap().asObject();
    check(raw != null && raw.number("coordinate") == 2147483648.0 && raw.number("minimum") == -2147483648.0,
      "Large Float coordinates retain their value while the signed Int32 boundary remains valid");
    check(raw != null && raw.string("label") == '2147483648 "quoted"',
      "Numeric preservation leaves quoted and escaped text unchanged");
    final largeBase = job();
    final basePickup = largeBase.pickup;
    if (basePickup == null) throw "Fixture lost its presented pickup";
    final largePickup = withFrame(basePickup, 2147483648.0);
    final large = withJob(largeBase, {pickup: largePickup});
    final mission:materia.project.SceneArtifact.SceneArtifactMission = {steps: [{
      kind: "screw",
      extensions: [ScrewdrivingArtifact.screwExtension(Single(large))]
    }]};
    final encodedMission = @:privateAccess materia.project.SceneArtifact.encodeMission(mission);
    final decodedMission = @:privateAccess materia.project.SceneArtifact.decodeMission(encodedMission);
    final decodedJob = SceneScrewInvocation.job(ScrewdrivingArtifact.invocation(decodedMission.steps[0]),
      decodedMission.steps);
    if (decodedJob == null) throw "Decoded mission lost its fastening";
    final decodedPickup = decodedJob.pickup;
    if (decodedPickup == null) throw "Decoded presenter lost its pickup frame";
    check(decodedPickup.x == largePickup.x,
      "Mission envelope encoding preserves large Float coordinates through its intermediate JSON parse");
    println('Scene wire numbers: $checks checks passed');
  }
}

private typedef SceneScrewPatch = {
  ?fastening:String,
  ?screw:String,
  ?clamped:String,
  ?threadFace:String,
  ?presentSensor:String,
  ?pickup:AssemblyFrame,
  ?entry:AssemblyFrame,
  ?seat:AssemblyFrame,
  ?hole:AssemblyFrame,
  ?leadMm:Float,
  ?hand:Int,
  ?program:SceneScrewDefinition.TighteningSettings,
  ?simulation:SceneScrewDefinition.ScrewSimulationSettings,
  ?recovery:SceneScrewDefinition.ScrewRecovery
}
