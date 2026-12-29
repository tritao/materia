import ProjectKitTestSupport.check;
import ProjectKitTestSupport.definition;
import ProjectKitTestSupport.near;
import ProjectKitTestSupport.refusal;
import ProjectKitTestSupport.rejects;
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
    final motion = withMotion(baseMotion, {clearProgram: true, virtualDevice: false});
    final digital:materia.project.SceneArtifact.SceneArtifactDigitalProgram = {
      durationSec: 2,
      loop: false,
      events: [{timeSec: 0.1, channel: "valve/A", value: true}, {timeSec: 1.5, channel: "valve/A", value: false}]
    };
    final digitalMotion = withMotion(motion, {digitalProgram: digital});
    final digitalData = withData(data, {machineMotion: digitalMotion});
    final saved = SceneArtifact.decode(SceneArtifact.encode(digitalData)).machineMotion;
    if (saved == null) throw "Digital program disappeared";
    final savedProgram = saved.digitalProgram;
    if (savedProgram == null) throw "Digital program disappeared";
    check(savedProgram.events[1].channel == "valve/A" && !savedProgram.events[1].value,
      "typed digital terminal output round trip");
    near(savedProgram.durationSec, 2, "typed digital duration round trip");
    rejects(() -> SceneArtifact.encode(withData(digitalData, {machineMotion: withMotion(digitalMotion, {contacts: [
      contacts[0],
      contacts[0]
    ]})})), "duplicate hull contact occurrence");
    rejects(() -> SceneArtifact.encode(withData(digitalData, {machineMotion: withMotion(digitalMotion, {contacts: [{
      occurrence: "absent",
      surface: surface
    }]})})), "unknown hull contact occurrence");
    rejects(() -> SceneArtifact.encode(withData(digitalData, {machineMotion: withMotion(digitalMotion, {contacts: [{
      occurrence: "arm",
      surface: {
        friction: surface.friction,
        frictionDimensions: 2,
        contactTimeConstant: surface.contactTimeConstant,
        contactDampingRatio: surface.contactDampingRatio,
        filter: surface.filter
      }
    }]})})), "unsupported contact friction dimensions");
    rejects(() -> SceneArtifact.encode(withData(digitalData, {machineMotion: withMotion(digitalMotion, {contacts: [{
      occurrence: "arm",
      surface: {
        friction: surface.friction,
        frictionDimensions: 3,
        contactTimeConstant: -1,
        contactDampingRatio: surface.contactDampingRatio,
        filter: surface.filter
      }
    }]})})), "negative contact compliance");
    function withDigital(t1:Float):SceneArtifactData
      return withData(digitalData, {machineMotion: withMotion(digitalMotion, {digitalProgram: {
        durationSec: 2,
        loop: false,
        events: [{timeSec: 0.1, channel: "valve/A", value: true}, {timeSec: t1, channel: "valve/A", value: false}]
      }})});
    rejects(() -> SceneArtifact.encode(withDigital(0.05)), "digital events out of order");
    rejects(() -> SceneArtifact.encode(withDigital(2)), "digital terminal event at program end");
    rejects(() -> SceneArtifact.encode(withDigital(0.1)), "digital output assigned twice at one time");
    rejects(() -> SceneArtifact.encode(withData(digitalData, {machineMotion: withMotion(digitalMotion, {program: {
      axes: ["hinge"],
      waypoints: [[0.2]],
      loop: false
    }})})),
      "axis and digital program execution conflict");
    final basePressDef = definition();
    final frame = AssemblyFrames.identity();
    final pressOccs = basePressDef.occurrences.copy();
    final pressJoints = [withJoint(basePressDef.joints[0], {
      type: AssemblyJointType.Prismatic,
      limits: withLimits(basePressDef.joints[0].limits, null, 300)
    })];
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
    final pressAssembly = withDef(basePressDef, {occurrences: pressOccs, joints: pressJoints, sensors: pressSensors});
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
      return withData(data, {
        assemblyDefinition: def ?? pressAssembly,
        machineMotion: withMotion(motion, {digitalProgram: d, clearDigital: d == null, pressBrake: p}),
        controllers: ctrls,
        signals: sigs
      });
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
    final rAssembly = withDef(pressAssembly, {
      occurrences: pressOccs.concat([{id: "R", definition: "body", initialPose: frame}]),
      joints: pressJoints.concat([{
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
      }])
    });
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
}
