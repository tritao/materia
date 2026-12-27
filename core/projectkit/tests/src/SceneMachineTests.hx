import ProjectKitTestSupport.check;
import ProjectKitTestSupport.definition;
import ProjectKitTestSupport.near;
import ProjectKitTestSupport.refusal;
import ProjectKitTestSupport.rejects;
import ProjectKitTestSupport.rejectsSheet;
import ProjectKitTestSupport.sceneData;
import ProjectKitTestSupport.withData;
import ProjectKitTestSupport.withDef;
import ProjectKitTestSupport.withFrame;
import ProjectKitTestSupport.withJoint;
import ProjectKitTestSupport.withLimits;
import ProjectKitTestSupport.withMotion;
import ProjectKitTestSupport.withOcc;
import ProjectKitTestSupport.withPart;
import materia.assembly.AssemblyDefinition;
import materia.assembly.AssemblyDefinition.AssemblyCylinderDrive;
import materia.assembly.AssemblyDefinition.AssemblyJointRole;
import materia.assembly.AssemblyDefinition.AssemblyJointType;
import materia.assembly.AssemblyDefinitionCodec;
import materia.assembly.AssemblyFrames;
import materia.assembly.AssemblyJointStop;
import materia.project.CabinetKind;
import materia.project.SceneArtifact;
import std.bytes.Bytes;

/** Machines in a scene artifact: motion metadata, machining and printing jobs. */
class SceneMachineTests {
  /** Saved machine metadata stays typed, including nested output events and contact filters. */
  public static function machineMetadata():Void {
    final vertices = Bytes.alloc(96);
    final normals = Bytes.alloc(96);
    final indices = Bytes.alloc(48);
    vertices.setDouble(24, 1);
    vertices.setDouble(56, 1);
    vertices.setDouble(88, 1);
    final corners = [0, 2, 1, 0, 1, 3, 0, 3, 2, 1, 2, 3];
    for (i in 0...corners.length) indices.setInt32(i * 4, corners[i]);
    final surface:materia.project.SceneContactSurface = {
      friction: [0.3, 0, 0],
      frictionDimensions: 3,
      contactTimeConstant: 0.002,
      contactDampingRatio: 1,
      filter: materia.project.SceneContactFilter.PairsAndEnvironment
    };
    final contacts:Array<materia.project.SceneArtifact.SceneArtifactHullContact> = [{
      occurrence: "arm",
      surface: surface
    }];
    final baseMotion:materia.project.SceneArtifact.SceneArtifactMachineMotion = {
      belts: [],
      contacts: contacts,
      program: {axes: ["hinge"], waypoints: [[0.2]], loop: true},
      virtualDevice: true
    };
    final data:materia.project.SceneArtifact.SceneArtifactData = {
      lengthUnit: "mm",
      metresPerUnit: 0.001,
      parts: [{
        id: "body",
        name: "Body",
        red: 0.2,
        green: 0.3,
        blue: 0.4,
        vertexCount: 4,
        indexCount: 12,
        vertices: vertices,
        normals: normals,
        indices: indices,
        faceRanges: []
      }],
      assemblyDefinition: definition(),
      machineMotion: baseMotion
    };
    final restored = SceneArtifact.decode(SceneArtifact.encode(data)).machineMotion;
    if (restored == null) throw "Machine metadata disappeared";
    final restoredProgram = restored.program;
    final restoredContacts = restored.contacts;
    if (restoredProgram == null || restoredContacts == null) throw "Machine metadata disappeared";
    near(restoredProgram.waypoints[0][0], 0.2, "typed axis waypoint round trip");
    check(restored.virtualDevice == true, "typed virtual axis device round trip");
    check(restoredContacts[0].surface.filter == materia.project.SceneContactFilter.PairsAndEnvironment,
      "typed hull contact filter round trip");
    near(restoredContacts[0].surface.contactTimeConstant, 0.002, "typed hull compliance round trip");
    final motion = withMotion(baseMotion, null, true, false);
    final digital:materia.project.SceneArtifact.SceneArtifactDigitalProgram = {
      durationSec: 2,
      loop: false,
      events: [{timeSec: 0.1, channel: "valve/A", value: true}, {timeSec: 1.5, channel: "valve/A", value: false}]
    };
    final digitalMotion = withMotion(motion, null, false, null, null, digital);
    final digitalData = withData(data, null, null, null, false, null, null, null, false, null, false, null, false, null,
      false, null, false, digitalMotion);
    final saved = SceneArtifact.decode(SceneArtifact.encode(digitalData)).machineMotion;
    if (saved == null) throw "Digital program disappeared";
    final savedProgram = saved.digitalProgram;
    if (savedProgram == null) throw "Digital program disappeared";
    check(savedProgram.events[1].channel == "valve/A" && !savedProgram.events[1].value,
      "typed digital terminal output round trip");
    near(savedProgram.durationSec, 2, "typed digital duration round trip");
    rejects(() -> SceneArtifact.encode(withData(digitalData, null, null, null, false, null, null, null, false, null,
      false, null, false, null, false, null, false, withMotion(digitalMotion, null, false, null,
      [contacts[0], contacts[0]]))), "duplicate hull contact occurrence");
    rejects(() -> SceneArtifact.encode(withData(digitalData, null, null, null, false, null, null, null, false, null,
      false, null, false, null, false, null, false, withMotion(digitalMotion, null, false, null,
      [{occurrence: "absent", surface: surface}]))), "unknown hull contact occurrence");
    rejects(() -> SceneArtifact.encode(withData(digitalData, null, null, null, false, null, null, null, false, null,
      false, null, false, null, false, null, false, withMotion(digitalMotion, null, false, null, [{
        occurrence: "arm",
        surface: {
          friction: surface.friction,
          frictionDimensions: 2,
          contactTimeConstant: surface.contactTimeConstant,
          contactDampingRatio: surface.contactDampingRatio,
          filter: surface.filter
        }
      }]))), "unsupported contact friction dimensions");
    rejects(() -> SceneArtifact.encode(withData(digitalData, null, null, null, false, null, null, null, false, null,
      false, null, false, null, false, null, false, withMotion(digitalMotion, null, false, null, [{
        occurrence: "arm",
        surface: {
          friction: surface.friction,
          frictionDimensions: 3,
          contactTimeConstant: -1,
          contactDampingRatio: surface.contactDampingRatio,
          filter: surface.filter
        }
      }]))), "negative contact compliance");
    function withDigital(t1:Float):SceneArtifactData
      return withData(digitalData, null, null, null, false, null, null, null, false, null, false, null, false, null,
        false, null, false, withMotion(digitalMotion, null, false, null, null, {
          durationSec: 2,
          loop: false,
          events: [{timeSec: 0.1, channel: "valve/A", value: true}, {timeSec: t1, channel: "valve/A", value: false}]
        }));
    rejects(() -> SceneArtifact.encode(withDigital(0.05)), "digital events out of order");
    rejects(() -> SceneArtifact.encode(withDigital(2)), "digital terminal event at program end");
    rejects(() -> SceneArtifact.encode(withDigital(0.1)), "digital output assigned twice at one time");
    rejects(() -> SceneArtifact.encode(withData(digitalData, null, null, null, false, null, null, null, false, null,
      false, null, false, null, false, null, false,
      withMotion(digitalMotion, {axes: ["hinge"], waypoints: [[0.2]], loop: false}))),
      "axis and digital program execution conflict");
    final basePressDef = definition();
    final frame = AssemblyFrames.identity();
    final pressOccs = basePressDef.occurrences.copy();
    final pressJoints = [withJoint(basePressDef.joints[0], null, AssemblyJointType.Prismatic, null, null, null,
      withLimits(basePressDef.joints[0].limits, null, 300))];
    for (id in ["depth", "X"]) {
      pressOccs.push({id: id, definition: "body", initialPose: frame});
      pressJoints.push({
        id: id,
        type: AssemblyJointType.Prismatic,
        role: AssemblyJointRole.Tree,
        parent: "base",
        parentConnector: "pin",
        child: id,
        childConnector: "pin",
        axis: AssemblyVector(0.0, 0.0, 1.0),
        limits: {lower: 0.0, upper: 300.0, velocity: null, effort: null},
        defaultValue: 0.0
      });
    }
    final pressSensors:Array<AssemblySensor> = [for (id in ["top", "left", "right"]) {
      id: id, kind: "joint_switch", joint: "hinge", windowLower: -0.1, windowUpper: 0.1, hysteresis: 0.001
    }];
    final pressAssembly = withDef(basePressDef, null, null, null, null, pressOccs, pressJoints, null, null, null,
      pressSensors);
    function withPress(p:SceneArtifactPressBrake, ?depthAxis:String, ?fingerSwitches:Array<String>,
        ?steps:Array<SceneArtifactPressBrakeStep>, ?extraction:SceneArtifactPressExtraction,
        clearExtraction:Bool = false, ?gaugeR:String, clearGaugeR:Bool = false, ?gaugeClearanceRmm:Float,
        clearClearance:Bool = false, ?controllerId:String,
        clearControllerId:Bool = false):SceneArtifactPressBrake return {
          ramJoint: p.ramJoint,
          depthAxis: depthAxis ?? p.depthAxis,
          gaugeX: p.gaugeX,
          topSwitch: p.topSwitch,
          fingerSwitches: fingerSwitches ?? p.fingerSwitches,
          steps: steps ?? p.steps,
          positionToleranceMm: p.positionToleranceMm,
          requestTimeoutSeconds: p.requestTimeoutSeconds,
          releaseTravelMm: p.releaseTravelMm,
          releaseClosingForceN: p.releaseClosingForceN,
          extraction: clearExtraction ? null : (extraction ?? p.extraction),
          gaugeR: clearGaugeR ? null : (gaugeR ?? p.gaugeR),
          gaugeClearanceRmm: clearClearance ? null : (gaugeClearanceRmm ?? p.gaugeClearanceRmm),
          controllerId: clearControllerId ? null : (controllerId ?? p.controllerId)
        };
    function withPressStep(s:SceneArtifactPressBrakeStep, ?gaugeXmm:Float, ?gaugeRmm:Float, ?depthTravelMm:Float,
        ?holdAfterDecompression:Bool):SceneArtifactPressBrakeStep return {
          station: s.station,
          gaugeXmm: gaugeXmm ?? s.gaugeXmm,
          gaugeRmm: gaugeRmm ?? s.gaugeRmm,
          clampTravelMm: s.clampTravelMm,
          depthTravelMm: depthTravelMm ?? s.depthTravelMm,
          withdrawalMm: s.withdrawalMm,
          holdAfterDecompression: holdAfterDecompression ?? s.holdAfterDecompression
        };
    final baseStep:SceneArtifactPressBrakeStep = {
      station: "V12",
      gaugeXmm: 150,
      gaugeRmm: 0,
      clampTravelMm: 78.5,
      depthTravelMm: 83,
      withdrawalMm: 20
    };
    final press:SceneArtifactPressBrake = {
      ramJoint: "hinge",
      depthAxis: "depth",
      gaugeX: "X",
      topSwitch: "top",
      fingerSwitches: ["left", "right"],
      steps: [baseStep],
      positionToleranceMm: 0.05,
      requestTimeoutSeconds: 20,
      releaseTravelMm: 0.5,
      releaseClosingForceN: 5000
    };
    function pressScene(p:SceneArtifactPressBrake, ?def:AssemblyDefinition,
        ?d:SceneArtifactDigitalProgram, ?ctrls:Array<SceneArtifactCellController>,
        ?sigs:Array<SceneArtifactCellSignal>):SceneArtifactData
      return withData(data, null, null, def ?? pressAssembly, false, null, null, null, false, null, false, null,
        false, null, false, null, false, withMotion(motion, null, false, null, null, d, d == null, p), ctrls, false,
        sigs);
    final pressData = pressScene(press);
    final pressSaved = SceneArtifact.decode(SceneArtifact.encode(pressData)).machineMotion;
    if (pressSaved == null || pressSaved.pressBrake == null) throw "Press controller disappeared";
    final savedPress = pressSaved.pressBrake;
    if (savedPress == null) throw "Press controller disappeared";
    near(savedPress.steps[0].depthTravelMm, 83, "typed press depth round trip");
    check(savedPress.extraction == null && savedPress.steps[0].holdAfterDecompression != true,
      "legacy press programs retain full opening without extraction wiring");
    final holdStep = withPressStep(baseStep, null, null, null, true);
    rejects(() -> SceneArtifact.encode(pressScene(withPress(press, null, null, [holdStep]))),
      "hold mode requires measured extraction capability");
    final pressExtraction = withPress(press, null, null, [holdStep],
      {stationarySpeedMmPerSecond: 0.1, stationarySeconds: 0.02});
    final extractionSaved = SceneArtifact.decode(SceneArtifact.encode(pressScene(pressExtraction))).machineMotion;
    if (extractionSaved == null || extractionSaved.pressBrake == null) throw "Extraction program disappeared";
    final savedExtractionPress = extractionSaved.pressBrake;
    if (savedExtractionPress == null || savedExtractionPress.extraction == null)
      throw "Extraction capability disappeared";
    final savedLimits = savedExtractionPress.extraction;
    if (savedLimits == null) throw "Extraction limits disappeared";
    check(savedExtractionPress.steps[0].holdAfterDecompression == true,
      "press-owned extraction mode and measured standstill capability round trip");
    near(savedLimits.stationarySeconds, 0.02, "standstill duration round trip");
    rejects(() -> SceneArtifact.encode(pressScene(withPress(pressExtraction, null, null, null,
      {stationarySpeedMmPerSecond: 0, stationarySeconds: 0.02}))), "extraction speed tolerance must be positive");
    rejects(() -> SceneArtifact.encode(pressScene(withPress(pressExtraction, null, null, null,
      {stationarySpeedMmPerSecond: 0.1, stationarySeconds: -1}))), "extraction dwell must be positive");
    rejects(() -> SceneArtifact.encode(pressScene(withPress(press, null, ["left", "left"]))),
      "press needs independent registration switches");
    rejects(() -> SceneArtifact.encode(pressScene(withPress(press, "hinge"))),
      "press cannot alias ram and depth ownership");
    rejects(() -> SceneArtifact.encode(pressScene(withPress(press, null, null,
      [withPressStep(baseStep, null, null, 78)]))), "press depth must follow clamp travel");
    rejects(() -> SceneArtifact.encode(pressScene(withPress(press, null, null,
      [withPressStep(baseStep, null, 1)]))), "press cannot program an absent R axis");
    final rAssembly = withDef(pressAssembly, null, null, null, null,
      pressOccs.concat([{id: "R", definition: "body", initialPose: frame}]),
      pressJoints.concat([{
        id: "R",
        type: AssemblyJointType.Prismatic,
        role: AssemblyJointRole.Tree,
        parent: "base",
        parentConnector: "pin",
        child: "R",
        childConnector: "pin",
        axis: AssemblyVector(0.0, 0.0, 1.0),
        limits: {lower: -25.0, upper: 120.0, velocity: null, effort: null},
        defaultValue: 0.0
      }]));
    final lowStep = withPressStep(baseStep, null, -18.5);
    final rPress = withPress(press, null, null, [lowStep], null, false, "R");
    rejects(() -> SceneArtifact.encode(pressScene(rPress, rAssembly)),
      "negative gauge R needs its tooling clearance datum");
    final lowMotion = SceneArtifact.decode(SceneArtifact.encode(pressScene(withPress(rPress, null, null, null, null,
      false, null, false, 4.5), rAssembly))).machineMotion;
    if (lowMotion == null || lowMotion.pressBrake == null) throw "Press R axis disappeared";
    final lowGauge = lowMotion.pressBrake;
    check(lowGauge.gaugeClearanceRmm == 4.5 && lowGauge.steps[0].gaugeRmm == -18.5,
      "below-datum gauge registration and safe clearance survive round trip");
    rejects(() -> SceneArtifact.encode(pressScene(withPress(rPress, null, null,
      [withPressStep(baseStep, null, -25.1)], null, false, null, false, 4.5), rAssembly)),
      "negative gauge R respects the physical lower stop");
    rejects(() -> SceneArtifact.encode(pressScene(withPress(rPress, null, null, null, null, false, null, false, 120.1),
      rAssembly)), "gauge clearance respects the physical upper stop");
    rejects(() -> SceneArtifact.encode(pressScene(withPress(rPress, null, null, null, null, false, null, false,
      Math.NaN), rAssembly)), "gauge clearance must be finite");
    rejects(() -> SceneArtifact.encode(pressScene(press, pressAssembly, digital)),
      "press cannot share hydraulic output authority");
    rejects(() -> SceneArtifact.encode(pressScene(withPress(press, null, null, null, null, false, null, false, null,
      false, "absent"))), "press cannot name an absent cabinet");
    rejects(() -> SceneArtifact.encode(pressScene(withPress(press, null, null,
      [withPressStep(baseStep, 290)]))), "press withdrawal must fit bounded backgauge travel");
    final cabPress = withPress(press, null, null, null, null, false, null, false, null, false, "press");
    final pressCtrl:SceneArtifactCellController = {
      id: "press",
      kind: CabinetKind.PressBrake,
      joints: ["hinge", "depth", "X"],
      sensors: ["top", "left", "right"],
      channels: [],
      analogChannels: []
    };
    rejects(() -> SceneArtifact.encode(pressScene(cabPress, pressAssembly, null, [{
      id: pressCtrl.id,
      kind: CabinetKind.Cnc,
      joints: pressCtrl.joints,
      sensors: pressCtrl.sensors,
      channels: pressCtrl.channels,
      analogChannels: pressCtrl.analogChannels
    }], [])), "press program requires its press-brake cabinet kind");
    final cabinetPress =
      SceneArtifact.decode(SceneArtifact.encode(pressScene(cabPress, pressAssembly, null, [pressCtrl],
      []))).machineMotion;
    check(cabinetPress != null && cabinetPress.pressBrake != null && cabinetPress.pressBrake.controllerId == "press",
      "press controller ownership round trip");
    rejects(() -> SceneArtifact.encode(pressScene(cabPress, pressAssembly, null, [
      {
        id: pressCtrl.id,
        kind: pressCtrl.kind,
        joints: ["hinge", "depth"],
        sensors: pressCtrl.sensors,
        channels: pressCtrl.channels,
        analogChannels: pressCtrl.analogChannels
      },
      {
        id: "robot",
        kind: CabinetKind.Robot,
        joints: ["X"],
        sensors: [],
        channels: [],
        analogChannels: []
      }
    ], [])), "press cannot drive another cabinet's gauge axis");
  }

  /** A machining job travels with its machine and names only what the scene has. */
  public static function machining():Void {
    final vertices = Bytes.alloc(96);
    final normals = Bytes.alloc(96);
    final indices = Bytes.alloc(48);
    vertices.setDouble(24, 1);
    vertices.setDouble(56, 1);
    vertices.setDouble(88, 1);
    final corners = [0, 2, 1, 0, 1, 3, 0, 3, 2, 1, 2, 3];
    for (i in 0...corners.length) indices.setInt32(i * 4, corners[i]);
    function part(id:String):materia.project.SceneArtifact.SceneArtifactPart return {
      id: id,
      name: id,
      red: 0.5,
      green: 0.5,
      blue: 0.5,
      vertexCount: 4,
      indexCount: 12,
      vertices: vertices,
      normals: normals,
      indices: indices,
      faceRanges: []
    };
    final frame = AssemblyFrames.identity();
    function slide(id:String, parent:String, child:String):materia.assembly.AssemblyDefinition.KinematicJoint return {
      id: id,
      type: AssemblyJointType.Prismatic,
      role: AssemblyJointRole.Tree,
      parent: parent,
      parentConnector: "pin",
      child: child,
      childConnector: "pin",
      axis: AssemblyVector(0.0, 0.0, 1.0),
      limits: {lower: -1.0, upper: 1.0, velocity: null, effort: null},
      defaultValue: 0.0
    };
    final machine:AssemblyDefinition = {
      schemaVersion: AssemblyDefinitionCodec.VERSION,
      id: "machine",
      lengthUnit: "mm",
      definitions: [{
        id: "body",
        connectors: [{name: "pin", frame: frame}]
      }],
      occurrences: [for (id in [
        "bed",
        "gantry",
        "carriage",
        "spindle",
        "rotary"
      ]) {
        id: id, definition: "body", initialPose: frame
      }],
      joints: [
        slide("y", "bed", "gantry"),
        slide("x", "gantry", "carriage"),
        slide("z", "carriage", "spindle"),
        slide("a", "bed", "rotary")
      ]
    };
    final job:materia.project.SceneArtifact.SceneArtifactMachining = {
      program: "G0 X1\nM2\n",
      axes: ["x", "y", "z"],
      spindle: "spindle",
      channelScope: "cabinet/process",
      workOffset: [0.1, 0.1, -0.05],
      tools: [{
        number: 1,
        length: 0.03,
        profile: [[0.0, 0.0, 0.0, 0.0, 0.003, 0.0], [0.0, 0.0, 0.003, 0.0, 0.003, 0.02]]
      }],
      stocks: ["bed"],
      sacrificial: ["gantry"],
      toolPart: "spindle",
      loadedTool: 1,
      target: "finished",
      loop: true,
      controller: {stepTickHz: 40000},
      rotaryAxis: "a"
    };
    final data:materia.project.SceneArtifact.SceneArtifactData = {
      lengthUnit: "mm",
      metresPerUnit: 0.001,
      parts: [part("body"), part("finished")],
      assemblyDefinition: machine,
      machining: job
    };
    function withJob(j:SceneArtifactMachining, ?program:String, clearProgram:Bool = false,
        ?axes:Array<String>, ?spindle:String, ?tools:Array<SceneArtifactTool>, ?loadedTool:Int,
        ?target:String, clearTarget:Bool = false, ?controller:SceneArtifactController, clearCtrl:Bool = false,
        ?rotaryAxis:String, ?workOffsets:Array<SceneArtifactWorkOffset>, ?stockSpacing:Float,
        ?targets:Array<SceneArtifactMachiningTarget>, ?programFile:String,
        ?programSha256:String):SceneArtifactMachining return {
          program: clearProgram ? null : (program ?? j.program),
          axes: axes ?? j.axes,
          spindle: spindle ?? j.spindle,
          channelScope: j.channelScope,
          workOffset: j.workOffset,
          tools: tools ?? j.tools,
          stocks: j.stocks,
          sacrificial: j.sacrificial,
          toolPart: j.toolPart,
          loadedTool: loadedTool ?? j.loadedTool,
          target: clearTarget ? null : (target ?? j.target),
          loop: j.loop,
          controller: clearCtrl ? null : (controller ?? j.controller),
          rotaryAxis: rotaryAxis ?? j.rotaryAxis,
          workOffsets: workOffsets ?? j.workOffsets,
          stockSpacing: stockSpacing ?? j.stockSpacing,
          targets: targets ?? j.targets,
          programFile: programFile ?? j.programFile,
          programSha256: programSha256 ?? j.programSha256
        };
    function jobScene(j:SceneArtifactMachining, clearDef:Bool = false):SceneArtifactData
      return withData(data, null, null, null, clearDef, null, null, j);
    final restored = SceneArtifact.decode(SceneArtifact.encode(data)).machining;
    if (restored == null) throw "machining job round trip lost the job";
    final restoredSacrificial = restored.sacrificial;
    check(restored.program == job.program && restored.axes.join(",") == "x,y,z"
      && restored.channelScope == "cabinet/process" && restored.spindle == "spindle" && restored.toolPart == "spindle"
      && restored.loadedTool == 1 && restored.stocks.length == 1 && restored.stocks[0] == "bed"
      && restoredSacrificial != null && restoredSacrificial[0] == "gantry" && restored.target == "finished"
      && restored.loop == true && restored.rotaryAxis == "a",
      "machining job round trip");
    rejects(() -> SceneArtifact.encode(jobScene(withJob(job, null, false, null, null, null, null, null, false, null,
      false, "x"))), "a rotary axis that is one of the linear axes");
    check(restored.tools.length == 1
      && restored.tools[0].number == 1 && restored.tools[0].length == 0.03 && restored.tools[0].profile[1][5] == 0.02,
      "machining tool table round trip");
    final wiring = restored.controller;
    check(wiring != null && wiring.stepTickHz == 40000, "machining controller round trip");
    check(!materia.project.CanonicalJson.write(restored.controller).contains("microsteps"),
      "machining jobs do not save driver microstepping");
    rejects(() -> SceneArtifact.encode(jobScene(withJob(job, null, false, null, null, null, null, null, false,
      {stepTickHz: 0}))), "machining controller with no step rate");
    final bare = SceneArtifact.decode(SceneArtifact.encode(jobScene(withJob(job, null, false, null, null, null, null,
      null, false, null, true)))).machining;
    check(bare != null && bare.controller == null, "a job names no controller unless it is given one");
    rejects(() -> SceneArtifact.encode(jobScene(withJob(job, null, false, null, "missing"))),
      "machining spindle outside the assembly");
    rejects(() -> SceneArtifact.encode(jobScene(withJob(job, null, false, ["x", "x", "z"]))),
      "repeated machining axis");
    rejects(() -> SceneArtifact.encode(jobScene(withJob(job, null, false, null, null, [job.tools[0], job.tools[0]]))),
      "duplicate machining tool number");
    rejects(() -> SceneArtifact.encode(jobScene(withJob(job, null, false, null, null, null, 2))),
      "machining job starting with a tool it lacks");
    rejects(() -> SceneArtifact.encode(jobScene(withJob(job, null, false, null, null, null, null, "absent"))),
      "machining target outside the scene");
    final workOffsets = [{number: 55, offset: [0.2, 0.3, 0.4]}];
    final machiningTargets:Array<SceneArtifactMachiningTarget> = [{
      id: "door-1",
      part: "finished",
      stock: "bed",
      position: [0.1, 0.2, 0.0],
      angle: 1.5707963267948966
    }];
    final sheetJob = withJob(job, null, false, null, null, null, null, null, true, null, false, null, workOffsets,
      0.001, machiningTargets);
    var sheet:materia.project.SceneArtifact.SceneArtifactMachining =
      SceneArtifact.decode(SceneArtifact.encode(jobScene(sheetJob))).machining
      ?? throw Exception("Missing sheet machining");
    final sheetOffsets = sheet.workOffsets;
    final sheetTargets = sheet.targets;
    check(sheetOffsets != null && sheetOffsets[0].number == 55 && sheetOffsets[0].offset[2] == 0.4
      && sheet.stockSpacing == 0.001 && sheetTargets != null && sheetTargets[0].id == "door-1"
      && sheetTargets[0].position[0] == 0.1,
      "sheet machining metadata round trip");
    rejects(() -> SceneArtifact.encode(jobScene(withJob(sheetJob, null, false, null, null, null, null, null, false,
      null, false, null, [workOffsets[0], workOffsets[0]]))), "duplicate work offsets");
    rejects(() -> SceneArtifact.encode(jobScene(withJob(sheetJob, null, false, null, null, null, null, null, false,
      null, false, null, null, 0))), "zero stock spacing");
    rejects(() -> SceneArtifact.encode(jobScene(withJob(sheetJob, null, false, null, null, null, null, null, false,
      null, false, null, null, 0.0005, [{
        id: "door-1",
        part: "finished",
        stock: "absent",
        position: [0.1, 0.2, 0.0],
        angle: 1.5707963267948966
      }]))), "target outside declared blanks");
    final program = Bytes.alloc(20000000);
    for (i in 0...program.length) program.set(i, i % 10 == 9 ? 10 : 32);
    final sha = materia.project.SceneArtifactProgram.digest(program);
    final sidecarJob = withJob(sheetJob, null, true, null, null, null, null, null, false, null, false, null, null,
      0.0005, null, "programs/cabinet.nc", sha);
    final packet = SceneArtifact.encode(jobScene(sidecarJob));
    check(packet.length < 100000, "large program is outside the metadata section");
    sheet = SceneArtifact.decode(packet).machining ?? throw Exception("Missing sidecar machining");
    check(materia.project.SceneArtifactProgram.resolve(sheet, p -> program).byteLength() == 20000000,
      "20 MB program loads by checked sidecar");
    rejects(() -> materia.project.SceneArtifactProgram.resolve(sheet, p -> Bytes.ofString("changed")),
      "changed program digest");
    rejects(() -> materia.project.SceneArtifactProgram.resolve(sheet), "missing program reader");
    rejects(() -> SceneArtifact.encode(jobScene(withJob(sidecarJob, null, false, null, null, null, null, null, false,
      null, false, null, null, null, null, "../cabinet.nc"))), "program path traversal");
    rejects(() -> SceneArtifact.encode(jobScene(withJob(sidecarJob, null, false, null, null, null, null, null, false,
      null, false, null, null, null, null, null, sha.toUpperCase()))), "uppercase SHA-256 digest");
    rejects(() -> SceneArtifact.encode(jobScene(withJob(sidecarJob, null, false, null, null, null, null, null, false,
      null, false, null, null, null, null, null, sha.slice(sha.startIndex(), sha.indexBefore(sha.endIndex()))))),
      "short SHA-256 digest");
    rejects(() -> SceneArtifact.encode(jobScene(withJob(sidecarJob, null, false, null, null, null, null, null, false,
      null, false, null, null, null, null, null, "g" + sha.slice(sha.indexAfter(sha.startIndex()))))),
      "non-hex SHA-256 digest");
    rejects(() -> SceneArtifact.encode(jobScene(withJob(sidecarJob, "M2"))), "ambiguous program source");
    rejects(() -> SceneArtifact.encode(jobScene(sheetJob, true)), "machining job without its machine");
  }

  /** A print job travels with its printer: its axes, extruder and heaters name only what the assembly has. */
  public static function printing():Void {
    final vertices = Bytes.alloc(96);
    final normals = Bytes.alloc(96);
    final indices = Bytes.alloc(48);
    vertices.setDouble(24, 1);
    vertices.setDouble(56, 1);
    vertices.setDouble(88, 1);
    final corners = [0, 2, 1, 0, 1, 3, 0, 3, 2, 1, 2, 3];
    for (i in 0...corners.length) indices.setInt32(i * 4, corners[i]);
    function part(id:String):materia.project.SceneArtifact.SceneArtifactPart return {
      id: id,
      name: id,
      red: 0.5,
      green: 0.5,
      blue: 0.5,
      vertexCount: 4,
      indexCount: 12,
      vertices: vertices,
      normals: normals,
      indices: indices,
      faceRanges: []
    };
    final frame = AssemblyFrames.identity();
    function joint(id:String,
        type:AssemblyJointType, parent:String, child:String):materia.assembly.AssemblyDefinition.KinematicJoint return {
          id: id,
          type: type,
          role: AssemblyJointRole.Tree,
          parent: parent,
          parentConnector: "pin",
          child: child,
          childConnector: "pin",
          axis: AssemblyVector(0.0, 0.0, 1.0),
          limits: {lower: -1.0, upper: 1.0, velocity: null, effort: null},
          defaultValue: 0.0
        };
    final printer:AssemblyDefinition = {
      schemaVersion: AssemblyDefinitionCodec.VERSION,
      id: "printer",
      lengthUnit: "mm",
      definitions: [{
        id: "body",
        connectors: [{name: "pin", frame: frame}]
      }],
      occurrences: [for (id in [
        "bed",
        "gantry",
        "carriage",
        "block",
        "gear",
        "sensor",
        "bedSensor"
      ]) {
        id: id, definition: "body", initialPose: frame
      }],
      joints: [
        joint("y", AssemblyJointType.Prismatic, "bed", "gantry"),
        joint("x", AssemblyJointType.Prismatic, "gantry", "carriage"),
        joint("z", AssemblyJointType.Prismatic, "carriage", "block"),
        joint("e", AssemblyJointType.Continuous, "block", "gear")
      ]
    };
    function heater(name:String,
        slot:Int, mount:String, ?fan:String):materia.project.SceneArtifact.SceneArtifactHeater {
      final made:materia.project.SceneArtifact.SceneArtifactHeater = {
        name: name,
        sensor: name,
        slot: slot,
        mount: mount,
        target: 'heater.$name.target',
        feedsExtruder: name == "hotend",
        r0Ohm: 100000.0,
        t0Celsius: 25.0,
        beta: 3950.0,
        pullupOhm: 4700.0,
        vRef: 3.3,
        kp: 0.06,
        ki: 0.004,
        kd: 0.0,
        maxDuty: 1.0,
        maxTemperature: 275.0,
        bandCelsius: 3.0,
        pidRangeCelsius: 10.0,
        gainWindowSeconds: 28.0,
        gainMinCelsius: 2.0,
        hysteresisCelsius: 15.0,
        hysteresisWindowSeconds: 10.0,
        heatCapacity: 13.5,
        power: 40.0,
        loss: 0.12,
        fanLoss: 0.05,
        ambient: 22.0,
        fan: fan
      };
      return made;
    }
    final job:materia.project.SceneArtifact.SceneArtifactPrinting = {
      source: "G21\nG90\nM83\nG1 X10 Y10 E0.5 F1200\n",
      axes: ["x", "y", "z"],
      extruder: "e",
      filamentDiameter: 1.75e-3,
      gearRadius: 3.65e-3,
      maxFlow: 15e-9,
      pressureAdvance: 0.04,
      pressureAdvanceWindow: 0.04,
      meltLag: 0.04,
      rampLength: 0.0005,
      minExtrusionTemperature: 170.0,
      heaters: [heater("hotend", 0, "sensor", "fan.part"), heater("bed", 1, "bedSensor")],
      controller: {stepTickHz: 40000}
    };
    final data:materia.project.SceneArtifact.SceneArtifactData = {
      lengthUnit: "mm",
      metresPerUnit: 0.001,
      parts: [part("body")],
      assemblyDefinition: printer,
      printing: job
    };
    function withPrint(j:SceneArtifactPrinting, ?axes:Array<String>, ?extruder:String, ?gearRadius:Float,
        ?pressureAdvance:Float, ?heaters:Array<SceneArtifactHeater>,
        ?shaping:Array<SceneArtifactShaper>):SceneArtifactPrinting return {
          source: j.source,
          axes: axes ?? j.axes,
          extruder: extruder ?? j.extruder,
          filamentDiameter: j.filamentDiameter,
          gearRadius: gearRadius ?? j.gearRadius,
          maxFlow: j.maxFlow,
          pressureAdvance: pressureAdvance ?? j.pressureAdvance,
          pressureAdvanceWindow: j.pressureAdvanceWindow,
          meltLag: j.meltLag,
          rampLength: j.rampLength,
          minExtrusionTemperature: j.minExtrusionTemperature,
          heaters: heaters ?? j.heaters,
          controller: j.controller,
          shaping: shaping ?? j.shaping
        };
    function printScene(j:SceneArtifactPrinting, ?m:SceneArtifactMachining,
        clearDef:Bool = false):SceneArtifactData
      return withData(data, null, null, null, clearDef, null, null, m, m == null, null, false, null, false, null,
        false, null, false, null, null, false, null, false, null, false, j);
    final hotend = heater("hotend", 0, "sensor", "fan.part");
    final restored = SceneArtifact.decode(SceneArtifact.encode(data)).printing;
    if (restored == null) throw "print job round trip lost the job";
    check(restored.source == job.source && restored.axes.join(",") == "x,y,z"
      && restored.extruder == "e" && restored.filamentDiameter == 1.75e-3 && restored.gearRadius == 3.65e-3
      && restored.maxFlow == 15e-9 && restored.pressureAdvance == 0.04 && restored.meltLag == 0.04
      && restored.minExtrusionTemperature == 170.0 && restored.controller.stepTickHz == 40000,
      "print job round trip");
    check(restored.heaters.length == 2 && restored.heaters[0].fan == "fan.part" && restored.heaters[1].fan == null
      && restored.heaters[0].feedsExtruder && !restored.heaters[1].feedsExtruder && restored.heaters[1].slot == 1
      && restored.heaters[0].heatCapacity == 13.5 && restored.heaters[0].mount == "sensor",
      "print job heaters round trip");
    check(restored.shaping == null, "a job without shapers has none");
    final shaped = SceneArtifact.decode(SceneArtifact.encode(printScene(withPrint(job, null, null, null, null, null, [
      {axis: "x", kind: "mzv", frequency: 52.5, damping: 0.1},
      {axis: "y", kind: "ei", frequency: 40.0, damping: 0.05}
    ])))).printing;
    check(shaped != null && shaped.shaping != null && shaped.shaping.length == 2 && shaped.shaping[0].axis == "x"
      && shaped.shaping[0].kind == "mzv" && shaped.shaping[0].frequency == 52.5 && shaped.shaping[1].damping == 0.05,
      "input shapers round trip");
    rejects(() -> SceneArtifact.encode(printScene(withPrint(job, null, null, null, null, null,
      [{axis: "e", kind: "mzv", frequency: 50.0, damping: 0.1}]))), "a shaper on a joint that is no print axis");
    rejects(() -> SceneArtifact.encode(printScene(withPrint(job, null, null, null, null, null, [
      {axis: "x", kind: "zv", frequency: 50.0, damping: 0.1},
      {axis: "x", kind: "zv", frequency: 50.0, damping: 0.1}
    ]))), "an axis shaped twice");
    rejects(() -> SceneArtifact.encode(printScene(withPrint(job, null, null, null, null, null,
      [{axis: "x", kind: "wiggle", frequency: 50.0, damping: 0.1}]))), "a shaper of unknown kind");
    rejects(() -> SceneArtifact.encode(printScene(withPrint(job, null, null, null, null, null,
      [{axis: "x", kind: "zv", frequency: 0.0, damping: 0.1}]))), "a shaper with no frequency");
    rejects(() -> SceneArtifact.encode(printScene(withPrint(job, null, null, null, null, null,
      [{axis: "x", kind: "zv", frequency: 50.0, damping: 1.0}]))), "a shaper with a damping ratio of one");
    // The job's own rules.
    rejects(() -> SceneArtifact.encode(printScene(withPrint(job, ["x", "y", "e"]))),
      "a print axis that does not slide");
    rejects(() -> SceneArtifact.encode(printScene(withPrint(job, ["x", "x", "z"]))), "a repeated print axis");
    rejects(() -> SceneArtifact.encode(printScene(withPrint(job, null, "x"))), "an extruder that is an axis");
    rejects(() -> SceneArtifact.encode(printScene(withPrint(job, null, null, null, null,
      [hotend, heater("bed", 0, "bedSensor")]))), "two heaters on one sensor slot");
    rejects(() -> SceneArtifact.encode(printScene(withPrint(job, null, null, null, null,
      [hotend, heater("bed", 1, "nowhere")]))), "a heater mounted on no occurrence");
    rejects(() -> SceneArtifact.encode(printScene(withPrint(job, null, null, null, null,
      [hotend, heater("bed", 1, "bedSensor", "fan.part")]))), "two heaters sharing a channel");
    rejects(() -> SceneArtifact.encode(printScene(withPrint(job, null, null, null, null, [
      {
        name: hotend.name,
        sensor: hotend.sensor,
        slot: hotend.slot,
        mount: hotend.mount,
        target: hotend.target,
        feedsExtruder: hotend.feedsExtruder,
        r0Ohm: hotend.r0Ohm,
        t0Celsius: hotend.t0Celsius,
        beta: hotend.beta,
        pullupOhm: hotend.pullupOhm,
        vRef: hotend.vRef,
        kp: Math.NaN,
        ki: hotend.ki,
        kd: hotend.kd,
        maxDuty: hotend.maxDuty,
        maxTemperature: hotend.maxTemperature,
        bandCelsius: hotend.bandCelsius,
        pidRangeCelsius: hotend.pidRangeCelsius,
        gainWindowSeconds: hotend.gainWindowSeconds,
        gainMinCelsius: hotend.gainMinCelsius,
        hysteresisCelsius: hotend.hysteresisCelsius,
        hysteresisWindowSeconds: hotend.hysteresisWindowSeconds,
        heatCapacity: hotend.heatCapacity,
        power: hotend.power,
        loss: hotend.loss,
        fanLoss: hotend.fanLoss,
        ambient: hotend.ambient,
        fan: hotend.fan
      },
      heater("bed", 1, "bedSensor")
    ]))), "a heater with a tuning that is not a number");
    rejects(() -> SceneArtifact.encode(printScene(withPrint(job, null, null, 0.0))),
      "an extruder gear with no radius");
    rejects(() -> SceneArtifact.encode(printScene(withPrint(job, null, null, null, 2.0))),
      "a pressure advance of seconds");
    rejects(() -> SceneArtifact.encode(printScene(withPrint(job, null, null, null, null, []))),
      "a print job with no heaters");
    rejects(() -> SceneArtifact.encode(printScene(withPrint(job, null, null, null, null, [hotend]), {
      program: "M2\n",
      axes: ["x", "y", "z"],
      spindle: "gear",
      channelScope: "",
      workOffset: [0.0, 0.0, 0.0],
      tools: [],
      stocks: [],
      controller: {stepTickHz: 40000}
    })), "machining and printing together");
    rejects(() -> SceneArtifact.encode(printScene(withPrint(job, null, null, null, null, [hotend]), null, true)),
      "a print job without its printer");
  }
}
