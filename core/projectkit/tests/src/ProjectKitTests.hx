import materia.assembly.AssemblyBodies;
import materia.assembly.AssemblyDefinition;
import materia.assembly.AssemblyDefinition.AssemblyCylinderDrive;
import materia.assembly.AssemblyDefinition.AssemblyJointRole;
import materia.assembly.AssemblyDefinition.AssemblyJointType;
import materia.assembly.AssemblyDefinition.AssemblyStateRecord;
import materia.assembly.AssemblyDefinitionCodec;
import materia.assembly.AssemblyDefinitionFlattener;
import materia.assembly.AssemblyFrames;
import materia.assembly.AssemblyJointStop;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.project.Appearance.Appearances;
import materia.project.CabinetKind;
import materia.project.MaterialDef;
import materia.project.MaterialLibrary;
import materia.project.SceneArtifact;
import materia.project.SceneArtifactSuction.SuctionModels;
import materia.project.ScrewEntrySearchBounds;
import materia.sheetmetal.BoundaryOrigin;
import materia.sheetmetal.SheetDefinition.SheetSegmentDefinition;
import materia.sheetmetal.SheetDiagnosis;
import spatialkit.LengthUnit;
import std.bytes.Bytes;
import std.wire.JsonWire;
import std.wire.WireFailure;

class ProjectKitTests {
  static var assertions = 0;

  static function rejectsSheet(action:Void->Void, code:String):Void {
    try {
      action();
    } catch (failure:SheetDiagnosis) {
      check(failure.code == code, "shared named sheet-material diagnosis");
      return;
    }
    throw 'Expected sheet material diagnosis $code';
  }
  static function check(value:Bool, message:String):Void {
    assertions++;
    if (!value) throw message;
  }
  static function near(actual:Float, expected:Float, message:String):Void check(Math.abs(actual - expected) < 1e-8,
    message);
  static function rejects(action:Void->Void, message:String):Void {
    var threw = false;
    try action() catch (_:Exception) threw = true;
    check(threw, message);
  }

  /** The message of the error `action` throws, or empty when it does not throw. */
  static function refusal(action:Void->Void):String {
    try action() catch (error:Exception) return '$error';
    return "";
  }

  static function withData(d:SceneArtifactData,
      ?sheets:Array<materia.project.SceneArtifactSheet>,
      ?parts:Array<SceneArtifactPart>,
      ?assemblyDefinition:AssemblyDefinition,
      clearDef:Bool = false,
      ?assemblyState:AssemblyStateRecord,
      ?presentation:materia.presentation.AssemblyPresentation,
      ?machining:SceneArtifactMachining,
      clearMachining:Bool = false,
      ?mobileBase:SceneArtifactMobileBase,
      clearBase:Bool = false,
      ?missions:Array<SceneArtifactMission>,
      clearMissions:Bool = false,
      ?robotTools:Array<SceneArtifactRobotTool>,
      clearTools:Bool = false,
      ?robotSensors:Array<SceneArtifactRobotSensor>,
      clearSensors:Bool = false,
      ?machineMotion:SceneArtifactMachineMotion,
      ?controllers:Array<SceneArtifactCellController>,
      clearControllers:Bool = false,
      ?signals:Array<SceneArtifactCellSignal>,
      clearSignals:Bool = false,
      ?project:SceneArtifactProject,
      clearProject:Bool = false,
      ?printing:SceneArtifactPrinting):SceneArtifactData return {
        sheets: sheets ?? d.sheets,
        lengthUnit: d.lengthUnit,
        metresPerUnit: d.metresPerUnit,
        parts: parts ?? d.parts,
        assemblyDefinition: clearDef ? null : (assemblyDefinition ?? d.assemblyDefinition),
        assemblyState: assemblyState ?? d.assemblyState,
        presentation: presentation ?? d.presentation,
        recipeDocument: d.recipeDocument,
        recipeDiagnostics: d.recipeDiagnostics,
        machining: clearMachining ? null : (machining ?? d.machining),
        mobileBase: clearBase ? null : (mobileBase ?? d.mobileBase),
        missions: clearMissions ? null : (missions ?? d.missions),
        robotTools: clearTools ? null : (robotTools ?? d.robotTools),
        robotSensors: clearSensors ? null : (robotSensors ?? d.robotSensors),
        machineMotion: machineMotion ?? d.machineMotion,
        controllers: clearControllers ? null : (controllers ?? d.controllers),
        signals: clearSignals ? null : (signals ?? d.signals),
        project: clearProject ? null : (project ?? d.project),
        printing: printing ?? d.printing,
        wireCutting: d.wireCutting
      };

  static function withPart(p:SceneArtifactPart, ?id:String, ?faceRanges:Array<SceneArtifactFaceRange>,
      ?threads:Array<materia.project.ThreadRenderData>,
      ?details:Array<materia.project.SurfaceDetailRenderData>):SceneArtifactPart return {
        id: id ?? p.id,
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
        faceRanges: faceRanges ?? p.faceRanges,
        faceDescriptors: p.faceDescriptors,
        threads: threads ?? p.threads,
        details: details ?? p.details
      };

  static function withDef(d:AssemblyDefinition, ?schemaVersion:Int, ?id:String, ?lengthUnit:String,
      ?definitions:Array<AssemblyComponentDefinition>, ?occurrences:Array<AssemblyComponentOccurrence>,
      ?joints:Array<KinematicJoint>, ?couplings:Array<AssemblyJointCoupling>,
      ?assemblies:Array<AssemblySubdefinition>, ?actuators:Array<AssemblyActuator>,
      ?sensors:Array<AssemblySensor>, clearSensors:Bool = false,
      ?switches:Array<AssemblySwitch>):AssemblyDefinition return {
        schemaVersion: schemaVersion ?? d.schemaVersion,
        id: id ?? d.id,
        lengthUnit: lengthUnit ?? d.lengthUnit,
        definitions: definitions ?? d.definitions,
        occurrences: occurrences ?? d.occurrences,
        joints: joints ?? d.joints,
        couplings: couplings ?? d.couplings,
        assemblies: assemblies ?? d.assemblies,
        exposedConnectors: d.exposedConnectors,
        mates: d.mates,
        actuators: actuators ?? d.actuators,
        encoders: d.encoders,
        elasticNetworks: d.elasticNetworks,
        sensors: clearSensors ? null : (sensors ?? d.sensors),
        switches: switches ?? d.switches
      };

  static function withJoint(j:KinematicJoint, ?id:String, ?type:AssemblyJointType, ?role:AssemblyJointRole,
      ?child:String, ?axis:AssemblyVector, ?limits:AssemblyJointLimits, ?driven:Bool, ?passive:Bool,
      ?stop:AssemblyJointStop):KinematicJoint return {
        id: id ?? j.id,
        type: type ?? j.type,
        role: role ?? j.role,
        parent: j.parent,
        parentConnector: j.parentConnector,
        child: child ?? j.child,
        childConnector: j.childConnector,
        axis: axis ?? j.axis,
        limits: limits ?? j.limits,
        defaultValue: j.defaultValue,
        driven: driven ?? j.driven,
        passive: passive ?? j.passive,
        closureTolerance: j.closureTolerance,
        stop: stop ?? j.stop,
        biasForce: j.biasForce,
        includePath: j.includePath
      };

  static function withLimits(l:AssemblyJointLimits, ?lower:Null<Float>, ?upper:Null<Float>, clearUpper:Bool = false,
      ?jerk:materia.assembly.AssemblyDefinition.AssemblyJointJerkLimit, ?detents:Array<Float>,
      ?rest:Float):AssemblyJointLimits return {
        lower: lower ?? l.lower,
        upper: clearUpper ? null : (upper ?? l.upper),
        velocity: l.velocity,
        effort: l.effort,
        acceleration: l.acceleration,
        jerk: jerk ?? l.jerk,
        detents: detents ?? l.detents,
        rest: rest ?? l.rest,
        overtravel: l.overtravel,
        rackingTolerance: l.rackingTolerance,
        assumptions: l.assumptions
      };

  static function withOcc(o:AssemblyComponentOccurrence, ?id:String, ?visible:Bool):AssemblyComponentOccurrence return {
    id: id ?? o.id,
    definition: o.definition,
    initialPose: o.initialPose,
    assembly: o.assembly,
    grounded: o.grounded,
    includePath: o.includePath,
    visible: visible ?? o.visible,
    groupPath: o.groupPath,
    selectionKinds: o.selectionKinds,
    includeFolder: o.includeFolder
  };

  static function withMotion(m:SceneArtifactMachineMotion, ?program:Null<SceneArtifactAxisProgram>,
      clearProgram:Bool = false, ?virtualDevice:Bool, ?contacts:Array<SceneArtifactHullContact>,
      ?digitalProgram:Null<SceneArtifactDigitalProgram>, clearDigital:Bool = false,
      ?pressBrake:SceneArtifactPressBrake):SceneArtifactMachineMotion return {
        belts: m.belts,
        program: clearProgram ? null : (program ?? m.program),
        virtualDevice: virtualDevice ?? m.virtualDevice,
        contacts: contacts ?? m.contacts,
        digitalProgram: clearDigital ? null : (digitalProgram ?? m.digitalProgram),
        pressBrake: pressBrake ?? m.pressBrake,
        hobbing: m.hobbing,
        enclosureGuard: m.enclosureGuard,
        cableChains: m.cableChains,
        printedPatterns: m.printedPatterns
      };

  static function withFrame(f:materia.assembly.AssemblyRecord.AssemblyFrame, ?x:Float, ?y:Float, ?z:Float,
      ?qw:Float):materia.assembly.AssemblyRecord.AssemblyFrame return new AssemblyFrame(x ?? f.x, y ?? f.y, z ?? f.z,
    f.qx, f.qy, f.qz, qw ?? f.qw);


  /** Force-search commissioning data is explicit, sensor-bound and stable before it reaches a mission. */
  static function screwEntrySearchProfile():Void {
    var profile:materia.project.SceneArtifact.SceneArtifactScrewEntrySearch = {
      sensor: "tool/force-torque",
      maximumAgeSeconds: 0.02,
      contactForceN: 5,
      contactThresholdN: 2,
      confirmationSamples: 2,
      virtualMass: [80, 80, 80, 1, 1, 1],
      damping: [4000, 4000, 4000, 20, 20, 20],
      maximumLinearSpeed: 0.004,
      maximumAngularSpeed: 0.0008,
      maximumStepSeconds: 0.01,
      approachSpeed: 0.002,
      maximumForceN: 25,
      maximumTorqueNm: 2,
      maximumTravelMeters: 0.045,
      maximumTravelRadians: 0.06,
      maximumRunSeconds: 60,
      regionHalfUMeters: 0.0021,
      regionHalfVMeters: 0.0021,
      spiralRadiusMeters: 0.0016,
      spiralPitchMeters: 0.0004,
      spiralSpeed: 0.002,
      spiralTrackingGainPerSecond: 10,
      spiralTrackingToleranceMeters: 0.00015,
      entryAdvanceMeters: 0.0003,
      stallSeconds: 5
    };
    var sensor:materia.project.SceneArtifact.SceneArtifactRobotSensor = {
      kind: "force_torque",
      id: "tool/force-torque",
      mount: {occurrence: "tool", connector: "tcp"}
    };
    var tool:materia.project.SceneArtifact.SceneArtifactRobotTool = {
      kind: "screwdriver",
      members: ["tool"],
      contact: {occurrence: "tool", connector: "tcp"},
      channel: "tool/start",
      screwdriver: {
        bit: {kind: "hex", size: "5"},
        bitMember: "tool",
        directionChannel: "tool/direction",
        programChannel: "tool/program",
        vacuumChannel: "tool/vacuum",
        feedJoint: "tool/feed",
        spindleJoint: "tool/spindle",
        strokeEncoder: "tool/stroke",
        maxTorque: 20,
        maxSpeed: 1,
        strokeMm: 20,
        springRate: 10
      }
    };
    var data:materia.project.SceneArtifact.SceneArtifactData = {
      metresPerUnit: 0.001,
      lengthUnit: "mm",
      parts: [],
      robotTools: [tool],
      robotSensors: [sensor]
    };
    function withProfile(p:materia.project.SceneArtifact.SceneArtifactScrewEntrySearch,
        ?maximumAngularSpeed:Float, ?maximumStepSeconds:Float, ?approachSpeed:Float, ?maximumForceN:Float,
        ?contactThresholdN:Float, ?maximumRunSeconds:Float, ?spiralRadiusMeters:Float, ?spiralPitchMeters:Float,
        ?spiralSpeed:Float):materia.project.SceneArtifact.SceneArtifactScrewEntrySearch return {
          sensor: p.sensor,
          maximumAgeSeconds: p.maximumAgeSeconds,
          contactForceN: p.contactForceN,
          contactThresholdN: contactThresholdN ?? p.contactThresholdN,
          confirmationSamples: p.confirmationSamples,
          virtualMass: p.virtualMass,
          damping: p.damping,
          maximumLinearSpeed: p.maximumLinearSpeed,
          maximumAngularSpeed: maximumAngularSpeed ?? p.maximumAngularSpeed,
          maximumStepSeconds: maximumStepSeconds ?? p.maximumStepSeconds,
          approachSpeed: approachSpeed ?? p.approachSpeed,
          maximumForceN: maximumForceN ?? p.maximumForceN,
          maximumTorqueNm: p.maximumTorqueNm,
          maximumTravelMeters: p.maximumTravelMeters,
          maximumTravelRadians: p.maximumTravelRadians,
          maximumRunSeconds: maximumRunSeconds ?? p.maximumRunSeconds,
          regionHalfUMeters: p.regionHalfUMeters,
          regionHalfVMeters: p.regionHalfVMeters,
          spiralRadiusMeters: spiralRadiusMeters ?? p.spiralRadiusMeters,
          spiralPitchMeters: spiralPitchMeters ?? p.spiralPitchMeters,
          spiralSpeed: spiralSpeed ?? p.spiralSpeed,
          spiralTrackingGainPerSecond: p.spiralTrackingGainPerSecond,
          spiralTrackingToleranceMeters: p.spiralTrackingToleranceMeters,
          entryAdvanceMeters: p.entryAdvanceMeters,
          stallSeconds: p.stallSeconds
        };
    function accepted(hasScrews:Bool, approachMeters:Float = 0.04,
        ?p:materia.project.SceneArtifact.SceneArtifactScrewEntrySearch,
        ?d:materia.project.SceneArtifact.SceneArtifactData):Bool {
      try {
        @:privateAccess SceneArtifact.validateScrewEntrySearch(p ?? profile,
          hasScrews,
          approachMeters,
          d ?? data,
          function(detail:String):Void throw detail);
        return true;
      } catch (_:Exception) return false;
    }
    var spiral = ScrewEntrySearchBounds.spiralLengthMeters(0.0016, 0.0004);
    check(Math.abs(spiral - Math.PI * 0.0016 * 0.0016 / 0.0004) < 0.0004,
      "an Archimedean spiral's length is close to the area it covers over its pitch");
    check(Math.abs(ScrewEntrySearchBounds.minimumRunSeconds(0.04,
      0.0003, 0.002, 0.0016, 0.0004, 0.002) - (20.15 + spiral / 0.002)) < 1e-9,
      "the run bound covers the guarded descent and one full spiral");
    check(accepted(true), "a bounded force-search profile matches one mounted screwdriver sensor");
    check(!accepted(false), "force-search profile requires a screw step");
    check(!accepted(true, 0.045), "force-search travel covers the authored approach, entry advance and region");
    check(!accepted(true, 0.04, withProfile(profile, null, null, null, null, null, 30)),
      "force-search time covers the guarded descent and one full spiral");
    check(accepted(true, 0.04, withProfile(profile, null, null, null, null, null, 32)),
      "a run bound just above the descent and spiral is accepted");
    check(!accepted(true, 0.04, withProfile(profile, 0.002)),
      "angular speed over the run cannot exceed the commissioned angular travel bound");
    check(!accepted(true, 0.04, withProfile(profile, null, null, 0.005)),
      "the guarded descent cannot exceed the linear speed bound");
    check(!accepted(true, 0.04, withProfile(profile, null, null, null, null, null, null, null, null, 0.005)),
      "spiral speed must fit the linear speed bound");
    check(!accepted(true, 0.04, profile, withData(data, null, null, null, false, null, null, null, false, null, false,
      null, false, null, false, [{kind: sensor.kind, id: "other-sensor", mount: sensor.mount}])),
      "force-search profile rejects a missing named sensor");
    check(!accepted(true, 0.04, profile, withData(data, null, null, null, false, null, null, null, false, null, false,
      null, false, null, false, [{
        kind: sensor.kind,
        id: profile.sensor,
        mount: {occurrence: "other-tool", connector: sensor.mount.connector}
      }])),
      "force-search profile rejects a sensor mounted off the screwdriver");
    check(!accepted(true, 0.04, withProfile(profile, null, null, null, 4)),
      "the regulated contact force stays below the hard force bound");
    check(!accepted(true, 0.04, withProfile(profile, null, null, null, null, 5)),
      "contact is confirmed below the force the regulation holds");
    check(!accepted(true, 0.04, withProfile(profile, null, 0.1)),
      "force-search profile rejects an unstable admittance step");
    check(!accepted(true, 0.04, withProfile(profile, null, null, null, null, null, null, 0.002)),
      "the spiral and its tracking tolerance fit the registered region");
    check(!accepted(true, 0.04, withProfile(profile, null, null, null, null, null, null, null, 0.002)),
      "the spiral pitch is below its radius");
    check(accepted(true), "the restored profile is accepted again");
    var engagement:materia.project.SceneArtifact.SceneArtifactScrewEngagement = {
      mode: materia.project.SceneArtifact.SceneArtifactScrewEngagementMode.PhysicalThread,
      maximumAxialForceN: 25,
      threadStiffnessNPerM: 1.0e7
    };
    var mission:materia.project.SceneArtifact.SceneArtifactMission = {
      steps: [{kind: "screw"}],
      screwEntrySearch: profile,
      screwEngagement: engagement
    };
    var serialized = @:privateAccess SceneArtifact.encodeMission(mission);
    var decoded:materia.project.SceneArtifact.SceneArtifactMission =
      @:privateAccess SceneArtifact.decodeMission(serialized);
    check(decoded.screwEntrySearch != null && decoded.screwEntrySearch.sensor == profile.sensor
      && decoded.screwEntrySearch.contactForceN == 5 && decoded.screwEntrySearch.spiralPitchMeters == 0.0004
      && decoded.screwEntrySearch.entryAdvanceMeters == profile.entryAdvanceMeters
      && decoded.screwEntrySearch.stallSeconds == profile.stallSeconds && decoded.screwEntrySearch.damping[2] == 4000
      && decoded.screwEntrySearch.confirmationSamples == 2 && decoded.screwEngagement != null
      && decoded.screwEngagement.mode == engagement.mode && decoded.screwEngagement.maximumAxialForceN
      == engagement.maximumAxialForceN && decoded.screwEngagement.threadStiffnessNPerM == 1.0e7,
      "mission force-search and physical-thread selections survive their independent JSON fields");
    var toolChanger:materia.project.SceneArtifact.SceneArtifactToolChanger = {
      master: {occurrence: "robot/master", connector: "tool"},
      lockOutput: "changer.lock",
      lockedInput: "changer.locked",
      identityInputs: ["changer.id0", "changer.id1"],
      initialToolId: "gripper",
      maximumObservationAgeSeconds: 0.1,
      tools: [
        {
          id: "gripper",
          channel: "grip.close",
          occurrence: "robot/gripper",
          connector: "mount",
          dock: {occurrence: "dock/gripper", connector: "seat"},
          identityCode: 1
        },
        {
          id: "screwdriver",
          channel: "driver.start",
          occurrence: "robot/driver",
          connector: "mount",
          dock: {occurrence: "dock/driver", connector: "seat"},
          identityCode: 2
        }
      ]
    };
    var changerMission:materia.project.SceneArtifact.SceneArtifactMission = {
      steps: [{kind: "changeTool", targetToolId: "screwdriver"}],
      toolChanger: toolChanger
    };
    var changerBytes = @:privateAccess SceneArtifact.encodeMission(changerMission);
    var changerDecoded:materia.project.SceneArtifact.SceneArtifactMission =
      @:privateAccess SceneArtifact.decodeMission(changerBytes);
    check(changerDecoded.toolChanger != null && changerDecoded.toolChanger.initialToolId == "gripper"
      && changerDecoded.toolChanger.identityInputs[1] == "changer.id1"
      && changerDecoded.toolChanger.tools[1].identityCode == 2 && changerDecoded.steps[0].targetToolId == "screwdriver",
      "tool changer CAD interfaces, measured identity and change step round trip independently");
    var changerJson = std.wire.JsonWire.encode(changerMission);
    rejects(() -> std.wire.JsonWire
      .decode<materia.project.SceneArtifact.SceneArtifactMission>(changerJson.replace('"6:identityCode",2',
      '"6:identityCode",2.5')).unwrap(),
      "tool changer decoder rejects fractional physical identity codes");
    var noThreadForce:materia.project.SceneArtifact.SceneArtifactScrewEngagement =
      {mode: materia.project.SceneArtifact.SceneArtifactScrewEngagementMode.PhysicalThread};
    rejects(() -> @:privateAccess SceneArtifact.validateScrewEngagement(noThreadForce,
      true,
      function(detail:String):Void throw detail),
      "Physical thread mode requires an explicit force cap");
    rejects(() -> @:privateAccess SceneArtifact.validateScrewEngagement({
      mode: engagement.mode,
      maximumAxialForceN: 0,
      threadStiffnessNPerM: engagement.threadStiffnessNPerM
    }, true, function(detail:String):Void throw detail),
      "Physical thread mode rejects a non-positive force cap");
    rejects(() -> @:privateAccess SceneArtifact.validateScrewEngagement({
      mode: engagement.mode,
      maximumAxialForceN: 25,
      threadStiffnessNPerM: null
    }, true, function(detail:String):Void throw detail),
      "Physical thread mode requires an explicit thread stiffness");
    rejects(() -> @:privateAccess SceneArtifact.validateScrewEngagement(engagement,
      false,
      function(detail:String):Void throw detail),
      "Physical thread mode requires a screw mission");
    var processWithForce:materia.project.SceneArtifact.SceneArtifactScrewEngagement = {
      mode: materia.project.SceneArtifact.SceneArtifactScrewEngagementMode.ProcessModel,
      maximumAxialForceN: 25
    };
    rejects(() -> @:privateAccess SceneArtifact.validateScrewEngagement(processWithForce,
      true,
      function(detail:String):Void throw detail),
      "Process-model mode cannot declare a physical thread force cap");
  }

  static function definition():AssemblyDefinition {
    var frame = AssemblyFrames.identity();
    return {
      schemaVersion: AssemblyDefinitionCodec.VERSION,
      id: "fixture",
      lengthUnit: "mm",
      definitions: [{id: "body", connectors: [{name: "pin", frame: frame}]}],
      occurrences: [
        {id: "base", definition: "body", initialPose: frame},
        {id: "arm", definition: "body", initialPose: frame}
      ],
      joints: [{
        id: "hinge",
        type: AssemblyJointType.Revolute,
        role: AssemblyJointRole.Tree,
        parent: "base",
        parentConnector: "pin",
        child: "arm",
        childConnector: "pin",
        axis: new AssemblyVector(0.0, 0.0, 1.0),
        limits: {lower: -1.0, upper: 1.0, velocity: null, effort: null},
        defaultValue: 0.0
      }]
    };
  }

  static function assembly():Void {
    var frame = AssemblyFrames.identity();
    var model = definition();
    var decoded = AssemblyDefinitionCodec.decode(AssemblyDefinitionCodec.encode(model));
    check(decoded.joints[0].role == AssemblyJointRole.Tree, "tree role round trip");
    var jerkBase = definition();
    var statedJerk = {maximum: 35.0, source: "ProjectKit fixture explicit rotary drive bound"};
    var jerkModel = withDef(jerkBase, null, null, null, null, null,
      [withJoint(jerkBase.joints[0], null, null, null, null, null,
      withLimits(jerkBase.joints[0].limits, null, null, false, statedJerk, [-1.0, 0.0, 1.0], 0.0))]);
    var savedJerk = AssemblyDefinitionCodec.decode(AssemblyDefinitionCodec.encode(jerkModel));
    var actualJerk = savedJerk.joints[0].limits.jerk;
    check(actualJerk != null && actualJerk.maximum == 35.0 && actualJerk.source == statedJerk.source,
      "stated jerk and provenance survive assembly transport");
    var savedDetents = savedJerk.joints[0].limits.detents;
    check(savedDetents != null && savedDetents.join(",") == "-1,0,1" && savedJerk.joints[0].limits.rest == 0.0,
      "jerk, detents and spring rest remain distinct transport fields");
    var badJerkModel = withDef(jerkModel, null, null, null, null, null,
      [withJoint(jerkModel.joints[0], null, null, null, null, null,
      withLimits(jerkModel.joints[0].limits, null, null, false, {maximum: 35.0, source: ""}))]);
    rejects(() -> AssemblyDefinitionCodec.encode(badJerkModel), "jerk without provenance is rejected");
    check(decoded.occurrences[1].visible != false, "Legacy occurrences default visible");
    var hiddenModel = withDef(model, null, null, null, null,
      [model.occurrences[0], withOcc(model.occurrences[1], null, false)]);
    var hidden = AssemblyDefinitionCodec.decode(AssemblyDefinitionCodec.encode(hiddenModel));
    check(hidden.occurrences[1].visible == false, "Authored occurrence visibility survives round trip");
    var springBase = definition();
    var motor = withJoint(springBase.joints[0], "motor", null, null, "rotor");
    var springStiffnessLaw = [{compliance: 0.001, coordinates: [{joint: "hinge", coefficient: 0.0001}]}];
    var springCouplings = [{
      id: "belt",
      source: "hinge",
      target: "motor",
      ratio: 2.0,
      offset: 0.0,
      stiffness: 4000.0,
      stiffnessLaw: springStiffnessLaw
    }];
    var springModel = withDef(springBase, null, null, null, null,
      springBase.occurrences.concat([{id: "rotor", definition: "body", initialPose: frame}]),
      springBase.joints.concat([motor]), springCouplings);
    var savedSpring = AssemblyDefinitionCodec.decode(AssemblyDefinitionCodec.encode(springModel));
    var savedCouplings = savedSpring.couplings;
    var savedLaw = savedCouplings == null || savedCouplings.length == 0 ? null : savedCouplings[0].stiffnessLaw;
    if (savedLaw == null) throw "Saved assembly lost compliance law";
    near(savedLaw[0].coordinates[0].coefficient, 0.0001, "compliance wire round trip");
    var nestedSpring:AssemblyDefinition = {
      schemaVersion: AssemblyDefinitionCodec.VERSION,
      id: "cell",
      lengthUnit: "mm",
      definitions: [],
      occurrences: [{id: "printer", definition: springModel.id, assembly: springModel.id, initialPose: frame}],
      joints: [],
      assemblies: [{
        id: springModel.id,
        definitions: springModel.definitions,
        occurrences: springModel.occurrences,
        joints: springModel.joints,
        couplings: springModel.couplings
      }]
    };
    var flatSpring =
      AssemblyDefinitionFlattener.flatten(AssemblyDefinitionCodec.decode(AssemblyDefinitionCodec.encode(nestedSpring)));
    var flatCouplings = flatSpring.couplings;
    var flatLaw = flatCouplings == null || flatCouplings.length == 0 ? null : flatCouplings[0].stiffnessLaw;
    if (flatLaw == null) throw "Flattened assembly lost compliance law";
    check(flatLaw[0].coordinates[0].joint == "printer/hinge",
      "nested compliance coordinate follows joint scope");
    var hiddenNested = withDef(nestedSpring, null, null, null, null,
      [withOcc(nestedSpring.occurrences[0], null, false)]);
    var hiddenInclude =
      AssemblyDefinitionFlattener.flatten(AssemblyDefinitionCodec.decode(AssemblyDefinitionCodec.encode(hiddenNested)));
    for (occurrence in hiddenInclude.occurrences) check(occurrence.visible == false,
      "Hidden include propagates to leaf occurrences");
    flatLaw[0].coordinates[0] = {joint: flatLaw[0].coordinates[0].joint, coefficient: 1.0};
    near(springStiffnessLaw[0].coordinates[0].coefficient,
      0.0001,
      "flattened compliance owns its data");
    var response:AssemblyJointStop = {timeConstantSec: 0.001, dampingRatio: 1.0};
    model = withDef(model, null, null, null, null, null,
      [withJoint(model.joints[0], null, null, null, null, null, null, null, null, response)]);
    var stopped = AssemblyDefinitionCodec.decode(AssemblyDefinitionCodec.encode(model));
    var stop = stopped.joints[0].stop;
    if (stop == null) throw "Saved assembly lost its mechanical end stop";
    near(stop.timeConstantSec, 0.001, "end-stop response time round trip");
    near(stop.dampingRatio, 1, "end-stop damping round trip");
    var flattenedStop = AssemblyDefinitionFlattener.flatten(stopped).joints[0].stop;
    check(flattenedStop != null && flattenedStop.timeConstantSec == stop.timeConstantSec,
      "flattening retains the authored mechanical end stop");
    for (value in [0.0, -1.0, Math.NaN]) {
      var badResponse:AssemblyJointStop = {timeConstantSec: value, dampingRatio: 1.0};
      var invalidBase = definition();
      var invalid = withDef(invalidBase, null, null, null, null, null,
        [withJoint(invalidBase.joints[0], null, null, null, null, null, null, null, null, badResponse)]);
      rejects(() -> AssemblyDefinitionCodec.encode(invalid), "invalid mechanical stop response");
    }
    var undampedBase = definition();
    var noDamping:AssemblyJointStop = {timeConstantSec: 0.001, dampingRatio: 0.0};
    var undamped = withDef(undampedBase, null, null, null, null, null,
      [withJoint(undampedBase.joints[0], null, null, null, null, null, null, null, null, noDamping)]);
    rejects(() -> AssemblyDefinitionCodec.encode(undamped), "mechanical stop needs positive damping");
    var fixedStopBase = definition();
    var fixedStop = withDef(fixedStopBase, null, null, null, null, null,
      [withJoint(fixedStopBase.joints[0], null, AssemblyJointType.Fixed, null, null, null, null, null, null,
      response)]);
    rejects(() -> AssemblyDefinitionCodec.encode(fixedStop), "fixed joint cannot have moving end stops");
    var passiveModel = withDef(model, null, null, null, null, null,
      [withJoint(model.joints[0], null, null, null, null, null, null, null, true)]);
    var passive = AssemblyDefinitionCodec.decode(AssemblyDefinitionCodec.encode(passiveModel));
    check(passive.joints[0].passive == true, "passive ownership round trip");
    rejects(() -> AssemblyDefinitionCodec.encode(withDef(passiveModel, null, null, null, null, null,
      [withJoint(passiveModel.joints[0], null, null, null, null, null, null, true)])),
      "passive joint cannot be driven");
    rejects(() -> AssemblyDefinitionCodec.encode(withDef(passiveModel, null, null, null, null, null,
      [withJoint(passiveModel.joints[0], null, AssemblyJointType.Fixed, null, null, null, null, false)])),
      "fixed joint cannot be passive");
    model = withDef(definition(), null, null, null, null, null,
      [withJoint(definition().joints[0], null, null, AssemblyJointRole.Closure)]);
    check(AssemblyDefinitionCodec.decode(AssemblyDefinitionCodec.encode(model)).joints[0].role
      == AssemblyJointRole.Closure,
      "closure role round trip");
    model = definition();
    var state:AssemblyStateRecord = {
      schemaVersion: AssemblyDefinitionCodec.VERSION,
      definition: model.id,
      jointCoordinates: [{joint: "hinge", value: 0.25}],
      rootPoses: [{occurrence: "base", pose: AssemblyFrames.translation(1, 2, 3)}]
    };
    var restored = AssemblyDefinitionCodec.decodeState(model, AssemblyDefinitionCodec.encodeState(model, state));
    near(restored.jointCoordinates[0].value, 0.25, "state coordinate round trip");
    near(restored.rootPoses[0].pose.z, 3, "state root round trip");
    var badState:AssemblyStateRecord = {
      schemaVersion: state.schemaVersion,
      definition: state.definition,
      jointCoordinates: [{joint: "hinge", value: 2}],
      rootPoses: state.rootPoses
    };
    rejects(() -> AssemblyDefinitionCodec.encodeState(model, badState), "state outside joint limits");
    rejects(() -> AssemblyDefinitionCodec.encode(withDef(model, 99)), "bad definition version");
    rejects(() -> AssemblyDefinitionCodec.encode(withDef(model, null, null, "yards")), "invalid definition unit");
    rejects(() -> AssemblyDefinitionCodec.encode(withDef(model, null, null, null, null,
      [model.occurrences[0], withOcc(model.occurrences[1], "base")])), "duplicate occurrence ID");
    rejects(() -> AssemblyDefinitionCodec.encode(withDef(model, null, null, null, null, null,
      [withJoint(model.joints[0], null, null, null, null,
      new AssemblyVector(model.joints[0].axis.x, model.joints[0].axis.y, 0))])),
      "zero joint axis");
    rejects(() -> AssemblyDefinitionCodec.encode(withDef(model, null, null, null, null, null,
      [withJoint(model.joints[0], null, null, null, null, null, withLimits(model.joints[0].limits, 2))])),
      "inverted joint limits");
    var cylModel = withDef(model, AssemblyDefinitionCodec.VERSION, null, null, null, null,
      [withJoint(model.joints[0], null, AssemblyJointType.Prismatic)], null, null, [{
        id: "air",
        joint: "hinge",
        maxEffort: 100.0,
        maxRate: 0.1,
        cylinder: {
          bore: 25.0,
          rod: 10.0,
          stroke: 20.0,
          pressurePa: 600000.0,
          channelA: "valve/coilA",
          extendSign: 1.0,
          control: Pneumatic(100.0, true, true),
          supply: "airSupply"
        }
      }]);
    rejects(() -> AssemblyDefinitionCodec.encode(cylModel),
      "a cylinder block without the cylinder drive kind is invalid");
  }

  static function homingDependencies():Void {
    var baseModel = definition();
    var model = withDef(baseModel, null, null, null, null,
      baseModel.occurrences.concat([{id: "tool", definition: "body", initialPose: AssemblyFrames.identity()}]),
      [
        withJoint(baseModel.joints[0], null, AssemblyJointType.Prismatic),
        {
          id: "slide",
          type: AssemblyJointType.Prismatic,
          role: AssemblyJointRole.Tree,
          parent: "arm",
          parentConnector: "pin",
          child: "tool",
          childConnector: "pin",
          axis: new AssemblyVector(1.0, 0.0, 0.0),
          limits: {lower: -1.0, upper: 1.0, velocity: null, effort: null},
          defaultValue: 0.0
        }
      ]);
    function withSwitchHome(s:AssemblySwitch, homeAfter:Array<String>):AssemblySwitch return {
      id: s.id,
      joint: s.joint,
      part: s.part,
      connector: s.connector,
      trigger: s.trigger,
      triggerConnector: s.triggerConnector,
      role: s.role,
      side: s.side,
      trip: s.trip,
      hysteresis: s.hysteresis,
      repeatability: s.repeatability,
      seed: s.seed,
      driveJoint: s.driveJoint,
      homeAfter: homeAfter,
      limitOnceReferenced: s.limitOnceReferenced
    };
    var switches:Array<materia.assembly.AssemblyDefinition.AssemblySwitch> = [
      {
        id: "homeLift",
        joint: "hinge",
        part: "base",
        connector: "pin",
        trigger: "arm",
        triggerConnector: "pin",
        role: "home",
        side: -1,
        trip: -0.1,
        hysteresis: 0.01,
        repeatability: 0.001,
        seed: 1
      },
      {
        id: "homeSlide",
        joint: "slide",
        part: "arm",
        connector: "pin",
        trigger: "tool",
        triggerConnector: "pin",
        role: "home",
        side: -1,
        trip: -0.1,
        hysteresis: 0.01,
        repeatability: 0.001,
        seed: 1,
        homeAfter: ["hinge"]
      }
    ];
    model = withDef(model, null, null, null, null, null, null, null, null, null, null, false, switches);
    var restored = AssemblyDefinitionCodec.decode(AssemblyDefinitionCodec.encode(model));
    var restoredSwitches = restored.switches;
    var restoredHomeAfter = restoredSwitches == null
      || restoredSwitches.length < 2 ? null : restoredSwitches[1].homeAfter;
    check(restoredHomeAfter != null && restoredHomeAfter[0] == "hinge",
      "home dependency survives assembly serialization");
    if (restoredSwitches == null || restoredSwitches.length < 2) throw "Restored assembly lost switches";
    var scoped = materia.assembly.AssemblyDefinitionFlattener.copySwitch(restoredSwitches[1], id -> "cell/" + id);
    var scopedHomeAfter = scoped.homeAfter;
    check(scoped.joint == "cell/slide" && scopedHomeAfter != null && scopedHomeAfter[0] == "cell/hinge",
      "included machines scope home dependencies with their joints");
    rejects(() -> AssemblyDefinitionCodec.encode(withDef(model, null, null, null, null, null, null, null, null, null,
      null, false, [withSwitchHome(switches[0], ["slide"]), switches[1]])),
      "cyclic home dependencies are invalid design data");
    rejects(() -> AssemblyDefinitionCodec.encode(withDef(model, null, null, null, null, null, null, null, null, null,
      null, false, [withSwitchHome(switches[0], ["missing"]), switches[1]])),
      "home prerequisites must have physical home switches");
    rejects(() -> AssemblyDefinitionCodec.encode(withDef(model, null, null, null, null, null, null, null, null, null,
      null, false, [withSwitchHome(switches[0], []), withSwitchHome(switches[1], ["hinge", "hinge"])])),
      "duplicate home prerequisites are invalid");
  }

  static function frames():Void {
    var turn = AssemblyFrames.axisMotion(AssemblyJointType.Revolute, new AssemblyVector(0, 0, 1), Math.PI / 2);
    near(turn.qz, Math.sin(Math.PI / 4), "quaternion z component");
    near(turn.qw, Math.cos(Math.PI / 4), "quaternion w component");
    near(turn.qx, 0, "quaternion x component");
    near(turn.qy, 0, "quaternion y component");
    var placed = AssemblyFrames.compose(AssemblyFrames.translation(2, 3, 4), turn);
    var point = AssemblyFrames.transformPoint(placed, 1, 0, 0);
    near(point.x, 2, "composed x");
    near(point.y, 4, "composed y");
    var rotatedVec = AssemblyFrames.transformVector(AssemblyFrames.compose(AssemblyFrames.translation(1e9, -2e9, 3e9),
      turn), 1, 2, 3);
    near(rotatedVec.x, -2, "transformVector x independent of large translation");
    near(rotatedVec.y, 1, "transformVector y independent of large translation");
    near(rotatedVec.z, 3, "transformVector z independent of large translation");
    var childComposed = AssemblyFrames.compose(placed, AssemblyFrames.translation(1, -2, 3));
    near(childComposed.x, 4, "inlined compose x");
    near(childComposed.y, 4, "inlined compose y");
    near(childComposed.z, 7, "inlined compose z");
    var identity = AssemblyFrames.compose(placed, AssemblyFrames.inverse(placed));
    near(identity.x, 0, "inverse x");
    near(identity.y, 0, "inverse y");
    near(identity.qw, 1, "inverse rotation");
    var shifted = AssemblyFrames.translated(placed, 10, -5, 2);
    near(shifted.x, 12, "translated x");
    near(shifted.y, -2, "translated y");
    near(shifted.z, 6, "translated z");
    near(shifted.qz, placed.qz, "translated preserves qz");
    near(shifted.qw, placed.qw, "translated preserves qw");
    near(placed.x, 2, "translated does not mutate input");
    var moved = AssemblyFrames.withTranslation(placed, -1, 0, 9);
    near(moved.x, -1, "withTranslation x");
    near(moved.y, 0, "withTranslation y");
    near(moved.z, 9, "withTranslation z");
    near(moved.qz, placed.qz, "withTranslation preserves qz");
    near(moved.qw, placed.qw, "withTranslation preserves qw");
    near(placed.z, 4, "withTranslation does not mutate input");
    var t = AssemblyFrames.toTransform(placed);
    near(t.x, placed.x, "toTransform x");
    near(t.y, placed.y, "toTransform y");
    near(t.z, placed.z, "toTransform z");
    near(t.qx, placed.qx, "toTransform qx");
    near(t.qy, placed.qy, "toTransform qy");
    near(t.qz, placed.qz, "toTransform qz");
    near(t.qw, placed.qw, "toTransform qw");
    var restored = AssemblyFrames.fromTransform(t);
    near(restored.x, placed.x, "fromTransform x");
    near(restored.y, placed.y, "fromTransform y");
    near(restored.z, placed.z, "fromTransform z");
    near(restored.qz, placed.qz, "fromTransform qz");
    near(restored.qw, placed.qw, "fromTransform qw");
    var inMetres = AssemblyFrames.toTransform(placed, LengthUnit.METRES_PER_MM);
    near(inMetres.x, 0.002, "toTransform mm to m x");
    near(inMetres.y, 0.003, "toTransform mm to m y");
    near(inMetres.z, 0.004, "toTransform mm to m z");
    var backMm = AssemblyFrames.fromTransform(inMetres, LengthUnit.MM_PER_METRE);
    near(backMm.x, 2, "fromTransform m to mm x");
    near(backMm.y, 3, "fromTransform m to mm y");
    near(backMm.z, 4, "fromTransform m to mm z");
    rejects(() -> AssemblyFrames.toTransform(placed, 0.0), "toTransform rejects zero scale");
    rejects(() -> AssemblyFrames.toTransform(placed, -0.001), "toTransform rejects negative scale");
    rejects(() -> AssemblyFrames.fromTransform(t, Math.NaN), "fromTransform rejects NaN scale");
  }

  static function withCyl(c:AssemblyCylinderDrive, ?bore:Float, ?pressurePa:Float, ?channelB:String,
      clearChannelB:Bool = false, ?extendSign:Float,
      ?control:materia.assembly.AssemblyDefinition.AssemblyCylinderControl,
      ?supply:String):AssemblyCylinderDrive return {
        bore: bore ?? c.bore,
        rod: c.rod,
        stroke: c.stroke,
        pressurePa: pressurePa ?? c.pressurePa,
        channelA: c.channelA,
        channelB: clearChannelB ? null : (channelB ?? c.channelB),
        extendSign: extendSign ?? c.extendSign,
        control: control ?? c.control,
        supply: supply ?? c.supply
      };

  static function withActuator(a:AssemblyActuator, ?drive:String, clearDrive:Bool = false, ?maxRate:Float,
      ?cylinder:AssemblyCylinderDrive):AssemblyActuator return {
        id: a.id,
        joint: a.joint,
        drive: clearDrive ? null : (drive ?? a.drive),
        maxEffort: a.maxEffort,
        maxRate: maxRate ?? a.maxRate,
        cylinder: cylinder ?? a.cylinder,
        encoder: a.encoder,
        encoderCounts: a.encoderCounts,
        fullStepsPerRevolution: a.fullStepsPerRevolution,
        gearEfficiency: a.gearEfficiency,
        gearRatio: a.gearRatio,
        gearStiffness: a.gearStiffness,
        holdingTorque: a.holdingTorque,
        maxSpeed: a.maxSpeed,
        maxStepRate: a.maxStepRate,
        microsteps: a.microsteps,
        peakTorque: a.peakTorque,
        positionLoopRate: a.positionLoopRate,
        processVelocity: a.processVelocity,
        ratedSpeed: a.ratedSpeed,
        ratedTorque: a.ratedTorque,
        rotorInertia: a.rotorInertia,
        servoBandwidthHz: a.servoBandwidthHz,
        servoDamping: a.servoDamping,
        servoDampingRatio: a.servoDampingRatio,
        servoEncoderPlacement: a.servoEncoderPlacement,
        servoStiffness: a.servoStiffness,
        torqueSpeed: a.torqueSpeed,
        brake: a.brake,
        assumed: a.assumed,
        assumptions: a.assumptions
      };

  static function hydraulicDefinition():AssemblyDefinition {
    var base = definition();
    return withDef(base, null, "hydraulic-reference", null, null, null,
      [withJoint(base.joints[0], null, AssemblyJointType.Prismatic, null, null, null,
      withLimits(base.joints[0].limits, 0, 100))], null, null, [{
        id: "ram",
        joint: "hinge",
        drive: "cylinder",
        maxEffort: 201061.92982974676,
        maxRate: 80,
        cylinder: {
          bore: 160,
          rod: 100,
          stroke: 100,
          pressurePa: 10e6,
          channelA: "valve/coilA",
          channelB: "valve/coilB",
          extendSign: 1,
          control: Hydraulic(80, 8, 70, 68.5),
          supply: "hydraulicSupply"
        }
      }]);
  }

  static function rejectHydraulic(change:AssemblyCylinderDrive->AssemblyCylinderDrive, message:String):Void {
    var model = hydraulicDefinition();
    var actuators = model.actuators;
    var hydraulic = actuators == null || actuators.length == 0 ? null : actuators[0].cylinder;
    if (actuators == null || hydraulic == null) throw "Missing hydraulic fixture data";
    var badModel = withDef(model, null, null, null, null, null, null, null, null,
      [withActuator(actuators[0], null, false, null, change(hydraulic))]);
    rejects(() -> AssemblyDefinitionCodec.encode(badModel), message);
  }

  static function hydraulic():Void {
    var model = hydraulicDefinition();
    var encoded = AssemblyDefinitionCodec.encode(model);
    var restored = AssemblyDefinitionCodec.decode(encoded);
    var restoredActuators = restored.actuators;
    if (restoredActuators == null || restoredActuators.length == 0) throw "Hydraulic round trip lost actuators";
    var h = restoredActuators[0].cylinder;
    if (h == null) throw "Hydraulic round trip lost its typed drive";
    check(restored.schemaVersion == AssemblyDefinitionCodec.VERSION && restoredActuators[0].drive == "cylinder",
      "current cylinder format");
    near(h.bore, 160, "hydraulic bore round trip");
    near(h.rod, 100, "hydraulic rod round trip");
    near(h.stroke, 100, "hydraulic stroke round trip");
    near(h.pressurePa, 10e6, "hydraulic pressure round trip");
    switch h.control {
      case Hydraulic(approach, working, back, change):
        near(approach, 80, "hydraulic approach speed round trip");
        near(working, 8, "hydraulic working speed round trip");
        near(back, 70, "hydraulic return speed round trip");
        near(change, 68.5, "hydraulic change point round trip");
      case Pneumatic(_, _, _):
        throw "Hydraulic round trip changed its control";
    }
    near(h.extendSign, 1, "hydraulic extension sign round trip");
    check(h.supply == "hydraulicSupply", "hydraulic supply round trip");
    var copy = AssemblyDefinitionFlattener.copyActuator(restoredActuators[0], "press/ram", "press/hinge", "press/");
    var copied = copy.cylinder;
    if (copied == null) throw "Hydraulic copy lost its drive";
    check(copied.channelA == "press/valve/coilA" && copied.channelB == "press/valve/coilB"
      && copied.supply == "press/hydraulicSupply",
      "hydraulic channels and supply follow nested member scope");
    var detachedCopy = withCyl(copied, null, 1);
    _ = detachedCopy;
    near(h.pressurePa, 10e6, "hydraulic copies own their data");
    var nested:AssemblyDefinition = {
      schemaVersion: AssemblyDefinitionCodec.VERSION,
      id: "cell",
      lengthUnit: "mm",
      definitions: [],
      occurrences: [{id: "press", definition: model.id, assembly: model.id, initialPose: AssemblyFrames.identity()}],
      joints: [],
      assemblies: [{
        id: model.id,
        definitions: model.definitions,
        occurrences: model.occurrences,
        joints: model.joints,
        actuators: model.actuators
      }]
    };
    var flat =
      AssemblyDefinitionFlattener.flatten(AssemblyDefinitionCodec.decode(AssemblyDefinitionCodec.encode(nested)));
    var flatActuators = flat.actuators;
    if (flatActuators == null || flatActuators.length == 0) throw "Flattening lost hydraulic actuators";
    check(flatActuators[0].joint == "press/hinge", "nested hydraulic joint scope");
    var flatDrive = flatActuators[0].cylinder;
    if (flatDrive == null) throw "Flattening lost hydraulic data";
    check(flatDrive.channelA == "press/valve/coilA" && flatDrive.channelB == "press/valve/coilB"
      && flatDrive.supply == "press/hydraulicSupply",
      "nested hydraulic valve channels and supply scope");
    var fixture = "fixtures/hydraulic-assembly.json";
    if (std.process.Environment.variable("PROJECTKIT_WRITE_FIXTURES") == "1") std.fs.Files.writeText(fixture,
      encoded + "\n").unwrap();
    check(AssemblyDefinitionCodec.encode(AssemblyDefinitionCodec.decode(std.fs.Files.readText(fixture).unwrap()))
      == encoded,
      "hydraulic fixture is generated by the current codec");
    for (version in 3...AssemblyDefinitionCodec.VERSION) {
      var old = withDef(hydraulicDefinition(), version);
      rejects(() -> AssemblyDefinitionCodec.encode(old), "old assembly definition rejected");
    }
    rejectHydraulic(c -> withCyl(c, 100), "hydraulic rod consumes its bore");
    rejectHydraulic(c -> withCyl(c, null, null, null, false, null, Hydraulic(80, 0, 70, 68.5)),
      "zero hydraulic working speed");
    rejectHydraulic(c -> withCyl(c, null, null, null, false, null, Hydraulic(80, 8, 70, 101)),
      "hydraulic change point past stroke");
    rejectHydraulic(c -> withCyl(c, null, null, null, false, null, Hydraulic(80, 8, 70, -1)),
      "negative hydraulic change point");
    rejectHydraulic(c -> withCyl(c, null, -1), "negative hydraulic pressure");
    rejectHydraulic(c -> withCyl(c, null, null, null, false, null, Hydraulic(80, 8, Math.NaN, 68.5)),
      "nonfinite hydraulic return speed");
    rejectHydraulic(c -> withCyl(c, null, null, null, true), "a hydraulic valve needs both coils");
    rejectHydraulic(c -> withCyl(c, null, null, c.channelA), "hydraulic coils share a channel");
    rejectHydraulic(c -> withCyl(c, null, null, null, false, 0), "invalid hydraulic direction");
    rejectHydraulic(c -> withCyl(c, null, null, null, false, null, null, ""), "missing cylinder supply");
    var passiveBase = hydraulicDefinition();
    rejects(() -> AssemblyDefinitionCodec.encode(withDef(passiveBase, null, null, null, null, null,
      [withJoint(passiveBase.joints[0], null, null, null, null, null, null, null, true)])),
      "passive ram cannot have a hydraulic actuator");
    var rotatingBase = hydraulicDefinition();
    rejects(() -> AssemblyDefinitionCodec.encode(withDef(rotatingBase, null, null, null, null, null,
      [withJoint(rotatingBase.joints[0], null, AssemblyJointType.Revolute)])), "hydraulic joint cannot rotate");
    var wrongKindBase = hydraulicDefinition();
    var wrongActuators = wrongKindBase.actuators;
    if (wrongActuators != null) rejects(() -> AssemblyDefinitionCodec.encode(withDef(wrongKindBase, null, null, null,
      null, null, null, null, null, [withActuator(wrongActuators[0], "servo")])),
      "hydraulic data cannot describe an electric drive");
    var untypedBase = hydraulicDefinition();
    var untypedActuators = untypedBase.actuators;
    if (untypedActuators != null) rejects(() -> AssemblyDefinitionCodec.encode(withDef(untypedBase, null, null, null,
      null, null, null, null, null, [withActuator(untypedActuators[0], null, true)])),
      "hydraulic data needs a declared drive kind");
    var shortGuideBase = hydraulicDefinition();
    rejects(() -> AssemblyDefinitionCodec.encode(withDef(shortGuideBase, null, null, null, null, null,
      [withJoint(shortGuideBase.joints[0], null, null, null, null, null,
      withLimits(shortGuideBase.joints[0].limits, null, 99))])), "hydraulic stroke differs from guide travel");
    var lowCeilingBase = hydraulicDefinition();
    var lowActuators = lowCeilingBase.actuators;
    if (lowActuators != null) rejects(() -> AssemblyDefinitionCodec.encode(withDef(lowCeilingBase, null, null, null,
      null, null, null, null, null, [withActuator(lowActuators[0], null, false, 79)])),
      "hydraulic phase speed exceeds ceiling");
  }

  static function sceneData():materia.project.SceneArtifact.SceneArtifactData {
    var vertices = Bytes.alloc(96), normals = Bytes.alloc(96), indices = Bytes.alloc(48);
    vertices.setDouble(24, 1);
    vertices.setDouble(56, 1);
    vertices.setDouble(88, 1);
    var corners = [0, 2, 1, 0, 1, 3, 0, 3, 2, 1, 2, 3];
    for (i in 0...corners.length) indices.setInt32(i * 4, corners[i]);
    var data:materia.project.SceneArtifact.SceneArtifactData = {
      lengthUnit: "mm",
      metresPerUnit: 0.001,
      parts: [{
        id: "part",
        name: "Part",
        red: 0.2,
        green: 0.3,
        blue: 0.4,
        appearance: Appearances.machinedSteel(),
        vertexCount: 4,
        indexCount: 12,
        vertices: vertices,
        normals: normals,
        indices: indices,
        faceRanges: [],
        faceDescriptors: "[{\"index\":0}]",
        physicalMassKg: 2.4,
        physicalMassDeclared: true,
        physicalInertiaKgM2: [0.2, 0, 0, 0, 0.3, 0, 0, 0, 0.4]
      }],
      recipeDocument: "cube",
      recipeDiagnostics: ["ok"]
    };
    return data;
  }

  static function sourceLinks():Void {
    var base = sceneData();
    var map:materia.project.SceneSourceMap = {
      features: [{id: "seat", label: "Guide seat", occurrence: "base", faces: [0], whole: false}],
      members: [{occurrence: "arm", sources: ["seat"], shared: false}]
    };
    var nav:Array<materia.project.SceneSourceMap.SceneNavigation> = [
      {occurrence: "base", label: "Open mold", variant: "fixture-mold", target: "finished-casting"}
    ];
    var data = withData(base, null,
      [withPart(base.parts[0], "body", [{faceIndex: 0, firstIndex: 0, indexCount: 12}])],
      definition(), false, null, null, null, false, null, false, null, false, null, false, null, false, null, null,
      false, null, false, {dynamicParts: [], motions: [], sources: map, navigation: nav});
    var encoded = SceneArtifact.encode(data), decoded = SceneArtifact.decode(encoded);
    var project:materia.project.SceneArtifact.SceneArtifactProject = decoded.project
      ?? throw new Exception("Missing project");
    var copied:materia.project.SceneSourceMap = project.sources ?? throw new Exception("Missing scene sources");
    check(materia.project.SceneSourceMap.SceneSourceMaps.tooling(copied, "seat")[0] == "arm",
      "Source resolves forming tooling");
    check(materia.project.SceneSourceMap.SceneSourceMaps.sources(copied, "arm")[0] == "seat",
      "Tooling resolves source intent");
    var projectNav = project.navigation;
    check(copied.features[0].faces[0] == 0 && projectNav != null && projectNav[0].target == "finished-casting",
      "Face and navigation links round trip");
    function withSrcMap(s:materia.project.SceneSourceMap):SceneArtifactData
      return withData(data, null, null, null, false, null, null, null, false, null, false, null, false, null, false,
        null, false, null, null, false, null, false, {dynamicParts: [], motions: [], sources: s, navigation: nav});
    rejects(() -> SceneArtifact.encode(withSrcMap({
      features: [{id: "seat", label: "Guide seat", occurrence: "base", faces: [1], whole: false}],
      members: map.members
    })), "Unknown source face rejected");
    rejects(() -> SceneArtifact.encode(withSrcMap({
      features: map.features,
      members: [{occurrence: "arm", sources: ["missing"], shared: false}]
    })), "Dangling source rejected");
    rejects(() -> SceneArtifact.encode(withSrcMap({
      features: map.features,
      members: [map.members[0], map.members[0]]
    })), "Duplicate member provenance rejected");
    rejects(() -> SceneArtifact.encode(withSrcMap({
      features: map.features,
      members: [{occurrence: "arm", sources: ["seat"], shared: true}]
    })), "Shared hardware cannot claim source ownership");
    rejects(() -> SceneArtifact.encode(withData(data, null, null, null, false, null, null, null, false, null, false,
      null, false, null, false, null, false, null, null, false, null, false, {
        dynamicParts: [],
        motions: [],
        sources: map,
        navigation: [{occurrence: "missing", label: "Open mold", variant: "fixture-mold", target: "finished-casting"}]
      })), "Dangling navigation occurrence rejected");
  }

  static function scene():Void {
    var data = sceneData();
    var encoded = SceneArtifact.encode(data);
    check(encoded.getInt32(4) == SceneArtifact.VERSION, "current scene version");
    var legacy = Bytes.alloc(encoded.length - 4);
    legacy.blit(0, encoded, 0, legacy.length);
    var rejectedVersion = SceneArtifact.VERSION - 1;
    legacy.setInt32(4, rejectedVersion);
    var oldRefusal = refusal(() -> SceneArtifact.decodeView(legacy));
    check(oldRefusal.indexOf('schema v$rejectedVersion is unsupported') >= 0
      && oldRefusal.indexOf('expected v${SceneArtifact.VERSION}') >= 0,
      "clean scene format break rejects the previous schema and names the current version");
    var bodyData = withData(data, null, [withPart(data.parts[0], "body")], definition());
    var contactSensor:materia.project.SceneArtifact.SceneArtifactRobotSensor = {
      kind: "tool_contact",
      id: "arm/tool/tip-contact",
      mount: {occurrence: "base", connector: "pin"}
    };
    var contactData = withData(bodyData, null, null, null, false, null, null, null, false, null, false, null, false,
      null, false, [contactSensor]);
    var decodedContactSensors = SceneArtifact.decode(SceneArtifact.encode(contactData)).robotSensors;
    if (decodedContactSensors == null || decodedContactSensors.length == 0) throw "Contact sensor was lost";
    var decodedContact = decodedContactSensors[0];
    check(decodedContact.kind == "tool_contact" && decodedContact.id == "arm/tool/tip-contact"
      && decodedContact.mount.occurrence == "base" && decodedContact.lidar == null && decodedContact.camera == null,
      "A mounted digital contact source round trips without LiDAR scan fields");
    rejects(() -> SceneArtifact.encode(withData(contactData, null, null, null, false, null, null, null, false, null,
      false, null, false, null, false, [{
        kind: contactSensor.kind,
        id: contactSensor.id,
        mount: contactSensor.mount,
        updateRate: 10
      }])), "Digital contact sources cannot carry LiDAR scan settings");
    var threadSpec:materia.project.ThreadSpecData = {
      designation: "M6",
      majorDiameter: 6,
      pitch: 1,
      starts: 2,
      hand: materia.project.ThreadSpecData.ThreadHand.LeftHand,
      internal: true,
      toleranceClass: "6H",
      profile: materia.project.ThreadSpecData.ThreadProfile.Metric
    };
    var thread:materia.project.ThreadRenderData = {
      faceName: "bore:cyl.side",
      faceIndex: 7,
      spec: threadSpec,
      origin: [4, 5, 6],
      xDirection: [1, 0, 0],
      direction: [0, 0, -1],
      length: 20,
      ringAtStart: false,
      ringAtEnd: true
    };
    function withThread(?faceIndex:Int, ?direction:Array<Float>, ?origin:Array<Float>, ?length:Float,
        ?pitch:Float):SceneArtifactData {
      var spec:materia.project.ThreadSpecData = pitch == null ? threadSpec : {
        designation: threadSpec.designation,
        majorDiameter: threadSpec.majorDiameter,
        pitch: pitch,
        starts: threadSpec.starts,
        hand: threadSpec.hand,
        internal: threadSpec.internal,
        toleranceClass: threadSpec.toleranceClass,
        profile: threadSpec.profile
      };
      var t:materia.project.ThreadRenderData = {
        faceName: thread.faceName,
        faceIndex: faceIndex ?? thread.faceIndex,
        spec: spec,
        origin: origin ?? thread.origin,
        xDirection: thread.xDirection,
        direction: direction ?? thread.direction,
        length: length ?? thread.length,
        ringAtStart: thread.ringAtStart,
        ringAtEnd: thread.ringAtEnd
      };
      return withData(data, null,
        [withPart(data.parts[0], null, [{faceIndex: 7, firstIndex: 0, indexCount: 12}], [t])]);
    }
    var threadData = withThread();
    var threaded = SceneArtifact.decodeView(SceneArtifact.encode(threadData)).parts[0].threads;
    check(threaded != null && threaded.length == 1 && threaded[0].faceName == thread.faceName
      && threaded[0].faceIndex == 7 && threaded[0].length == 20 && threaded[0].origin[2] == 6
      && threaded[0].direction[2] == -1 && threaded[0].ringAtEnd && !threaded[0].ringAtStart,
      "named thread interval and frame round trip");
    check(threaded != null && threaded[0].spec.starts == 2 && threaded[0].spec.pitch == 1
      && threaded[0].spec.hand == thread.spec.hand,
      "nominal thread facts round trip without a kernel");
    rejects(() -> SceneArtifact.encode(withThread(8)), "thread must reference a base face range");
    rejects(() -> SceneArtifact.encode(withThread(null, [1, 0, 0])), "thread frame must have perpendicular axes");
    rejects(() -> SceneArtifact.encode(withThread(null, null, [Math.NaN, 5, 6])), "thread frame must be finite");
    rejects(() -> SceneArtifact.encode(withThread(null, null, null, 0)), "thread display interval must be positive");
    rejects(() -> SceneArtifact.encode(withThread(null, null, null, null, 0)), "nominal thread pitch must be positive");
    // Cosmetic surface details (knurling, a scale) ride beside the threads and are validated the same way.
    var detail:materia.project.SurfaceDetailRenderData = {
      faceName: "wheel:side(seg.2)",
      faceIndex: 7,
      kind: materia.project.SurfaceDetailRenderData.SurfaceDetailKinds.KNURL,
      origin: [0, 0, 17],
      xDirection: [1, 0, 0],
      direction: [0, 0, 1],
      length: 9,
      radius: 24.5,
      count: 120,
      depth: 0.5,
      numberedEvery: 0,
      surface: 9,
      radiusEnd: 24.5,
      width: 0.0,
      height: 0.0,
      source: "",
      profile: "",
      channel: "",
      round: false,
      bindings: []
    };
    function withDetail(baseDetail:materia.project.SurfaceDetailRenderData, ?faceIndex:Int, ?count:Int,
        ?direction:Array<Float>, ?source:String, ?width:Float,
        ?bindings:Array<materia.project.SurfaceDetailRenderData.DisplayBindingData>):SceneArtifactData {
      var det:materia.project.SurfaceDetailRenderData = {
        faceName: baseDetail.faceName,
        faceIndex: faceIndex ?? baseDetail.faceIndex,
        kind: baseDetail.kind,
        origin: baseDetail.origin,
        xDirection: baseDetail.xDirection,
        direction: direction ?? baseDetail.direction,
        length: baseDetail.length,
        radius: baseDetail.radius,
        count: count ?? baseDetail.count,
        depth: baseDetail.depth,
        numberedEvery: baseDetail.numberedEvery,
        surface: baseDetail.surface,
        radiusEnd: baseDetail.radiusEnd,
        width: width ?? baseDetail.width,
        height: baseDetail.height,
        source: source ?? baseDetail.source,
        profile: baseDetail.profile,
        channel: baseDetail.channel,
        round: baseDetail.round,
        bindings: bindings ?? baseDetail.bindings
      };
      return withData(data, null,
        [withPart(data.parts[0], null, [{faceIndex: 7, firstIndex: 0, indexCount: 12}], null, [det])]);
    }
    var detailed = SceneArtifact.decodeView(SceneArtifact.encode(withDetail(detail))).parts[0].details;
    check(detailed != null && detailed.length == 1 && detailed[0].faceName == detail.faceName
      && detailed[0].count == 120
      && detailed[0].depth == 0.5 && detailed[0].length == 9 && detailed[0].origin[2] == 17 && detailed[0].surface == 9,
      "surface detail round trips");
    rejects(() -> SceneArtifact.encode(withDetail(detail, 8)), "a surface detail must reference a base face range");
    rejects(() -> SceneArtifact.encode(withDetail(detail, null, 1)),
      "a surface detail needs at least two teeth or divisions");
    rejects(() -> SceneArtifact.encode(withDetail(detail, null, null, [1, 0, 0])),
      "a surface detail frame must have perpendicular axes");
    // A live display on a planar face rides the same way: a size and the source that fills it.
    var display:materia.project.SurfaceDetailRenderData = {
      faceName: "glass:box.+z",
      faceIndex: 7,
      kind: materia.project.SurfaceDetailRenderData.SurfaceDetailKinds.DISPLAY,
      origin: [0, 0, -3],
      xDirection: [1, 0, 0],
      direction: [0, 0, 1],
      length: 29.49,
      radius: 28.505,
      count: 2,
      depth: 0.0,
      numberedEvery: 0,
      surface: 29.49,
      radiusEnd: 28.505,
      width: 57.01,
      height: 29.49,
      source: "pendant-oled",
      profile: "hobber",
      channel: "start",
      round: true,
      bindings: [{signal: "axis", joint: "selectors/axis/position"}]
    };
    var shown = SceneArtifact.decodeView(SceneArtifact.encode(withDetail(display))).parts[0].details;
    check(shown != null && shown.length == 1
      && shown[0].kind == materia.project.SurfaceDetailRenderData.SurfaceDetailKinds.DISPLAY && shown[0].width == 57.01
      && shown[0].height == 29.49 && shown[0].source == "pendant-oled" && shown[0].profile == "hobber"
      && shown[0].bindings.length == 1 && shown[0].bindings[0].joint == "selectors/axis/position",
      "a display round trips with its size, source, profile and bindings");
    check(shown != null && shown[0].channel == "start" && shown[0].round,
      "a display round trips with its channel and its shape");
    rejects(() -> SceneArtifact.encode(withDetail(display, null, null, null, "")), "a display needs a source");
    rejects(() -> SceneArtifact.encode(withDetail(display, null, null, null, null, null,
      [{signal: "axis", joint: ""}])), "a binding needs a joint");
    rejects(() -> SceneArtifact.encode(withDetail(display, null, null, null, null, 0)),
      "a display needs a positive size");
    SceneScrewTests.namedFace(withData(data, null,
      [withPart(data.parts[0], null, [{faceIndex: 7, firstIndex: 0, indexCount: 12}], [thread], [])]), thread);
    var bundledData = withData(data, null, null, null, false, null, null, null, false, null, false, null, false, null,
      false, null, false, null, null, false, null, false, {variant: "fixture", dynamicParts: ["part"], motions: []});
    var bundled = SceneArtifact.decode(SceneArtifact.encode(bundledData));
    check(bundled.project != null && bundled.project.variant == "fixture" && bundled.project.dynamicParts[0] == "part",
      "published project variant and dynamic parts round trip");
    rejects(() -> SceneArtifact.encode(withData(data, null, null, null, false, null, null, null, false, null, false,
      null, false, null, false, null, false, null, null, false, null, false,
      {variant: "fixture", dynamicParts: ["missing"], motions: []})),
      "project settings reject unknown dynamic parts");
    var movingBase = SceneArtifact.decode(encoded);
    var publishedMotion:materia.project.SceneArtifact.SceneArtifactProject = {
      dynamicParts: ["arm"],
      motions: [{
        joint: "hinge",
        loop: true,
        keys: [{time: 0.0, position: 0.0}, {time: 1.0, position: 0.25}, {time: 2.0, position: 0.0}]
      }]
    };
    var moving = withData(movingBase, null, [withPart(movingBase.parts[0], "body")], definition(), false, null, null,
      null, false, null, false, null, false, null, false, null, false, null, null, false, null, false,
      publishedMotion);
    var moved = SceneArtifact.decode(SceneArtifact.encode(moving));
    var movedProject:materia.project.SceneArtifact.SceneArtifactProject = moved.project
      ?? throw new Exception("Missing moved project");
    check(movedProject.motions[0].joint == "hinge" && movedProject.motions[0].keys[1].position == 0.25,
      "published joint motion round trips");
    rejects(() -> SceneArtifact.encode(withData(moving, null, null, null, false, null, null, null, false, null, false,
      null, false, null, false, null, false, null, null, false, null, false, {
        dynamicParts: ["arm"],
        motions: [{joint: "missing", loop: true, keys: publishedMotion.motions[0].keys}]
      })), "project settings reject unknown joints");
    rejects(() -> SceneArtifact.encode(withData(moving, null, null, null, false, null, null, null, false, null, false,
      null, false, null, false, null, false, null, null, false, null, false, {
        dynamicParts: ["arm"],
        motions: [{
          joint: "hinge",
          loop: true,
          keys: [{time: 0.0, position: 0.0}, {time: 1.0, position: 0.25}, {time: 2.0, position: 0.3}]
        }]
      })), "project settings reject discontinuous loops");
    var restored = SceneArtifact.decode(encoded);
    check(restored.parts[0].id == "part", "scene part round trip");
    var inertia = restored.parts[0].physicalInertiaKgM2;
    check(restored.parts[0].physicalMassKg == 2.4 && restored.parts[0].physicalMassDeclared == true
      && inertia != null && inertia[0] == 0.2 && inertia[8] == 0.4,
      "resolved physical mass and inertia round trip");
    var appearance = restored.parts[0].appearance;
    check(appearance != null && appearance.finish == "machined-steel", "scene appearance round trip");
    check(restored.recipeDocument == "cube", "scene source round trip");
    check(restored.parts[0].faceDescriptors == "[{\"index\":0}]", "scene face descriptors round trip");
    var diagnostics = restored.recipeDiagnostics;
    check(diagnostics != null && diagnostics[0] == "ok", "scene diagnostics round trip");
    var truncated = Bytes.alloc(10);
    truncated.blit(0, encoded, 0, 10);
    rejects(() -> SceneArtifact.decode(truncated), "truncated scene");
    var previousVersion = Bytes.alloc(encoded.length);
    previousVersion.blit(0, encoded, 0, encoded.length);
    previousVersion.setInt32(4, SceneArtifact.VERSION - 1);
    rejects(() -> SceneArtifact.decode(previousVersion), "previous scene version is rejected");
    var invalidScale = Bytes.alloc(encoded.length);
    invalidScale.blit(0, encoded, 0, encoded.length);
    invalidScale.setDouble(8, -1);
    rejects(() -> SceneArtifact.decode(invalidScale), "invalid scene unit scale");
    var borrowed = SceneArtifact.decodeView(encoded);
    check(borrowed.parts[0].vertices.getDouble(24) == restored.parts[0].vertices.getDouble(24),
      "borrowed mesh matches copied decoding");
    check(borrowed.recipeDocument == restored.recipeDocument
      && borrowed.parts[0].faceDescriptors == restored.parts[0].faceDescriptors,
      "borrowed metadata round trip");
    borrowed.parts[0].vertices.setDouble(24, 2);
    check(SceneArtifact.decode(encoded).parts[0].vertices.getDouble(24) == 2,
      "borrowed meshes retain and share source storage");
    check(restored.parts[0].vertices.getDouble(24) == 1, "ordinary decoding owns independent mesh buffers");
    borrowed.parts[0].vertices.setDouble(24, Math.NaN);
    rejects(() -> SceneArtifact.decodeView(encoded), "borrowed decoder rejects nonfinite vertices");
    borrowed.parts[0].vertices.setDouble(24, 1);
    borrowed.parts[0].indices.setInt32(0, -1);
    rejects(() -> SceneArtifact.decodeView(encoded), "borrowed decoder rejects invalid indices");
    borrowed.parts[0].indices.setInt32(0, 0);
    for (length in [0, 3, 7, 15, encoded.length - 1]) {
      var short = Bytes.view(encoded, 0, length);
      rejects(() -> SceneArtifact.decode(short), "copied decoder rejects truncation");
      rejects(() -> SceneArtifact.decodeView(short), "borrowed decoder rejects truncation");
    }
    var original = definition();
    var beforeValidation = AssemblyDefinitionCodec.encode(original);
    AssemblyDefinitionCodec.validate(original);
    AssemblyDefinitionCodec.validateState(original,
      {schemaVersion: AssemblyDefinitionCodec.VERSION, definition: original.id, jointCoordinates: [], rootPoses: []});
    check(AssemblyDefinitionCodec.encode(original) == beforeValidation, "validation leaves its input unchanged");
    check(materia.assembly.AssemblyDefinitionFlattener.flattenView(original) == original,
      "flat read-only view borrows the definition");
    var independent = withDef(materia.assembly.AssemblyDefinitionFlattener.flatten(original), null, "edited");
    _ = independent;
    check(original.id == "fixture", "flatten still returns an independent editable copy");
    var nestedAssemblies = [{
      id: "unit",
      definitions: original.definitions,
      occurrences: original.occurrences,
      joints: original.joints
    }];
    var nested:AssemblyDefinition = {
      schemaVersion: AssemblyDefinitionCodec.VERSION,
      id: "nested",
      lengthUnit: "mm",
      definitions: [],
      joints: [],
      occurrences: [{id: "cell", definition: "unit", assembly: "unit", initialPose: AssemblyFrames.identity()}],
      assemblies: nestedAssemblies
    };
    var nestedBefore = AssemblyDefinitionCodec.encode(nested);
    var expanded = materia.assembly.AssemblyDefinitionFlattener.flattenView(nested);
    check(expanded != nested && expanded.occurrences[0].id == "cell/base", "nested views still expand members");
    check(AssemblyDefinitionCodec.encode(nested) == nestedBefore, "nested view leaves its source unchanged");
    var badNested = withDef(nested, null, null, null, null, null, null, null, [{
      id: "unit",
      definitions: original.definitions,
      occurrences: original.occurrences,
      joints: [{
        id: original.joints[0].id,
        type: original.joints[0].type,
        role: original.joints[0].role,
        parent: "missing",
        parentConnector: original.joints[0].parentConnector,
        child: original.joints[0].child,
        childConnector: original.joints[0].childConnector,
        axis: original.joints[0].axis,
        limits: original.joints[0].limits,
        defaultValue: original.joints[0].defaultValue
      }]
    }]);
    rejects(() -> AssemblyDefinitionCodec.validate(badNested), "nested views still reject missing joint members");

    var sheetBase = SceneArtifact.decode(encoded);
    var sheetDef = withDef(definition(), null, null, null, null, null, []);
    var sheetProject:materia.project.SceneArtifact.SceneArtifactProject = {dynamicParts: ["arm"], motions: []};
    var points = [{x: 0.0, y: 0.0}, {x: 10.0, y: 0.0}, {x: 10.0, y: 20.0}, {x: 0.0, y: 20.0}];
    function makeStock(?occurrence:String, ?maximumErrorMm:Float,
        ?initialAngles:Array<materia.project.SceneArtifactSheet.SceneArtifactSheetAngle>,
        ?version:Int):materia.project.SceneArtifactSheet return {
          occurrence: occurrence ?? "arm",
          maximumErrorMm: maximumErrorMm ?? 0.05,
          initialAngles: initialAngles ?? [],
          graph: {
            version: version ?? materia.sheetmetal.SheetDefinition.SheetDefinitions.VERSION,
            thickness: 1.0,
            placement: AssemblyFrames.identity(),
            material: {
              id: "steel",
              kFactors: [{ratio: 0.0, k: 0.33}],
              process: null,
              mechanical: {uts: 400, yield: 250, youngs: 205000},
              defaultRadiusRatio: null,
              minRadiusRatio: null,
              grainAngle: null
            },
            walls: [{
              id: 1,
              outline: {
                loops: [[for (i in 0...4) SheetSegmentDefinition.Line(points[i], points[(i + 1) % 4])]],
                identities: [["a", "b", "c", "d"]],
                origins: [[
                  BoundaryOrigin.Authored,
                  BoundaryOrigin.Authored,
                  BoundaryOrigin.Authored,
                  BoundaryOrigin.Authored
                ]]
              }
            }],
            bends: [],
            rips: []
          }
        };
    var stock = makeStock();
    var sheetScene = withData(sheetBase, [stock], [withPart(sheetBase.parts[0], "body")], sheetDef, false, null, null,
      null, false, null, false, null, false, null, false, null, false, null, null, false, null, false, sheetProject);
    var sheetBytes = SceneArtifact.encode(sheetScene);
    var sheetCopy = SceneArtifact.decode(sheetBytes), sheetView = SceneArtifact.decodeView(sheetBytes);
    var copySheets = sheetCopy.sheets, viewSheets = sheetView.sheets;
    check(copySheets != null && copySheets[0].occurrence == "arm" && copySheets[0].graph.thickness == 1,
      "typed authored sheet metadata round trips with its occurrence");
    check(viewSheets != null && copySheets != null && JsonWire.encode(viewSheets) == JsonWire.encode(copySheets),
      "borrowed scene decoding retains the same typed authored sheet records");
    rejects(() -> SceneArtifact.encode(withData(sheetScene, [stock, stock])), "duplicate sheet occurrence");
    rejects(() -> SceneArtifact.encode(withData(sheetScene, [makeStock("missing")])), "unknown sheet occurrence");
    rejects(() -> SceneArtifact.encode(withData(sheetScene, null, null, null, false, null, null, null, false, null,
      false, null, false, null, false, null, false, null, null, false, null, false,
      {dynamicParts: [], motions: []})), "sheet stock cannot be static");
    rejects(() -> SceneArtifact.encode(withData(sheetScene, null, null, definition())),
      "sheet stock cannot be a joint member");
    rejects(() -> SceneArtifact.encode(withData(sheetScene, [makeStock(null, Math.NaN)])),
      "sheet patch resolution must be finite");
    rejects(() -> SceneArtifact.encode(withData(sheetScene, [makeStock(null, null, [{bend: 99, angle: 0.2}])])),
      "actual sheet angle must name an authored bend");
    rejects(() -> SceneArtifact.encode(withData(sheetScene, [makeStock(null, null, null, 0)])),
      "old authored sheet graph format is rejected");

    data.parts.push(data.parts[0]);
    rejects(() -> SceneArtifact.encode(data), "duplicate scene part ID");
    data.parts.pop();
    data.parts[0].indices.setInt32(0, 99);
    rejects(() -> SceneArtifact.encode(data), "out of range mesh index");
    data.parts[0].indices.setInt32(0, 0);

  }

  /** A mobile base names its robot's wheel joints and carries positive dimensions and limits. */
  /** Saved machine metadata stays typed, including nested output events and contact filters. */
  static function machineMetadata():Void {
    var vertices = Bytes.alloc(96), normals = Bytes.alloc(96), indices = Bytes.alloc(48);
    vertices.setDouble(24, 1);
    vertices.setDouble(56, 1);
    vertices.setDouble(88, 1);
    var corners = [0, 2, 1, 0, 1, 3, 0, 3, 2, 1, 2, 3];
    for (i in 0...corners.length) indices.setInt32(i * 4, corners[i]);
    var surface:materia.project.SceneContactSurface = {
      friction: [0.3, 0, 0],
      frictionDimensions: 3,
      contactTimeConstant: 0.002,
      contactDampingRatio: 1,
      filter: materia.project.SceneContactFilter.PairsAndEnvironment
    };
    var contacts:Array<materia.project.SceneArtifact.SceneArtifactHullContact> = [{occurrence: "arm",
      surface: surface}];
    var baseMotion:materia.project.SceneArtifact.SceneArtifactMachineMotion = {
      belts: [],
      contacts: contacts,
      program: {axes: ["hinge"], waypoints: [[0.2]], loop: true},
      virtualDevice: true
    };
    var data:materia.project.SceneArtifact.SceneArtifactData = {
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
    var restored = SceneArtifact.decode(SceneArtifact.encode(data)).machineMotion;
    if (restored == null) throw "Machine metadata disappeared";
    var restoredProgram = restored.program, restoredContacts = restored.contacts;
    if (restoredProgram == null || restoredContacts == null) throw "Machine metadata disappeared";
    near(restoredProgram.waypoints[0][0], 0.2, "typed axis waypoint round trip");
    check(restored.virtualDevice == true, "typed virtual axis device round trip");
    check(restoredContacts[0].surface.filter == materia.project.SceneContactFilter.PairsAndEnvironment,
      "typed hull contact filter round trip");
    near(restoredContacts[0].surface.contactTimeConstant, 0.002, "typed hull compliance round trip");
    var motion = withMotion(baseMotion, null, true, false);
    var digital:materia.project.SceneArtifact.SceneArtifactDigitalProgram = {
      durationSec: 2,
      loop: false,
      events: [{timeSec: 0.1, channel: "valve/A", value: true}, {timeSec: 1.5, channel: "valve/A", value: false}]
    };
    var digitalMotion = withMotion(motion, null, false, null, null, digital);
    var digitalData = withData(data, null, null, null, false, null, null, null, false, null, false, null, false, null,
      false, null, false, digitalMotion);
    var saved = SceneArtifact.decode(SceneArtifact.encode(digitalData)).machineMotion;
    if (saved == null) throw "Digital program disappeared";
    var savedProgram = saved.digitalProgram;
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
    var basePressDef = definition(), frame = AssemblyFrames.identity();
    var pressOccs = basePressDef.occurrences.copy();
    var pressJoints = [withJoint(basePressDef.joints[0], null, AssemblyJointType.Prismatic, null, null, null,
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
        axis: new AssemblyVector(0.0, 0.0, 1.0),
        limits: {lower: 0.0, upper: 300.0, velocity: null, effort: null},
        defaultValue: 0.0
      });
    }
    var pressSensors:Array<AssemblySensor> = [for (id in ["top", "left", "right"]) {
      id: id, kind: "joint_switch", joint: "hinge", windowLower: -0.1, windowUpper: 0.1, hysteresis: 0.001
    }];
    var pressAssembly = withDef(basePressDef, null, null, null, null, pressOccs, pressJoints, null, null, null,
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
    var baseStep:SceneArtifactPressBrakeStep = {
      station: "V12",
      gaugeXmm: 150,
      gaugeRmm: 0,
      clampTravelMm: 78.5,
      depthTravelMm: 83,
      withdrawalMm: 20
    };
    var press:SceneArtifactPressBrake = {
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
    var pressData = pressScene(press);
    var pressSaved = SceneArtifact.decode(SceneArtifact.encode(pressData)).machineMotion;
    if (pressSaved == null || pressSaved.pressBrake == null) throw "Press controller disappeared";
    var savedPress = pressSaved.pressBrake;
    if (savedPress == null) throw "Press controller disappeared";
    near(savedPress.steps[0].depthTravelMm, 83, "typed press depth round trip");
    check(savedPress.extraction == null && savedPress.steps[0].holdAfterDecompression != true,
      "legacy press programs retain full opening without extraction wiring");
    var holdStep = withPressStep(baseStep, null, null, null, true);
    rejects(() -> SceneArtifact.encode(pressScene(withPress(press, null, null, [holdStep]))),
      "hold mode requires measured extraction capability");
    var pressExtraction = withPress(press, null, null, [holdStep],
      {stationarySpeedMmPerSecond: 0.1, stationarySeconds: 0.02});
    var extractionSaved = SceneArtifact.decode(SceneArtifact.encode(pressScene(pressExtraction))).machineMotion;
    if (extractionSaved == null || extractionSaved.pressBrake == null) throw "Extraction program disappeared";
    var savedExtractionPress = extractionSaved.pressBrake;
    if (savedExtractionPress == null || savedExtractionPress.extraction == null)
      throw "Extraction capability disappeared";
    var savedLimits = savedExtractionPress.extraction;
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
    var rAssembly = withDef(pressAssembly, null, null, null, null,
      pressOccs.concat([{id: "R", definition: "body", initialPose: frame}]),
      pressJoints.concat([{
        id: "R",
        type: AssemblyJointType.Prismatic,
        role: AssemblyJointRole.Tree,
        parent: "base",
        parentConnector: "pin",
        child: "R",
        childConnector: "pin",
        axis: new AssemblyVector(0.0, 0.0, 1.0),
        limits: {lower: -25.0, upper: 120.0, velocity: null, effort: null},
        defaultValue: 0.0
      }]));
    var lowStep = withPressStep(baseStep, null, -18.5);
    var rPress = withPress(press, null, null, [lowStep], null, false, "R");
    rejects(() -> SceneArtifact.encode(pressScene(rPress, rAssembly)),
      "negative gauge R needs its tooling clearance datum");
    var lowMotion = SceneArtifact.decode(SceneArtifact.encode(pressScene(withPress(rPress, null, null, null, null,
      false, null, false, 4.5), rAssembly))).machineMotion;
    if (lowMotion == null || lowMotion.pressBrake == null) throw "Press R axis disappeared";
    var lowGauge = lowMotion.pressBrake;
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
    var cabPress = withPress(press, null, null, null, null, false, null, false, null, false, "press");
    var pressCtrl:SceneArtifactCellController = {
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
    var cabinetPress = SceneArtifact.decode(SceneArtifact.encode(pressScene(cabPress, pressAssembly, null, [pressCtrl],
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

  static function mobileBase():Void {
    var vertices = Bytes.alloc(96), normals = Bytes.alloc(96), indices = Bytes.alloc(48);
    vertices.setDouble(24, 1);
    vertices.setDouble(56, 1);
    vertices.setDouble(88, 1);
    var corners = [0, 2, 1, 0, 1, 3, 0, 3, 2, 1, 2, 3];
    for (i in 0...corners.length) indices.setInt32(i * 4, corners[i]);
    var frame = AssemblyFrames.identity();
    function wheel(id:String,
        child:String, type:AssemblyJointType):materia.assembly.AssemblyDefinition.KinematicJoint return {
          id: id,
          type: type,
          role: AssemblyJointRole.Tree,
          parent: "chassis",
          parentConnector: "pin",
          child: child,
          childConnector: "pin",
          axis: new AssemblyVector(0.0, 1.0, 0.0),
          limits: {lower: null, upper: null, velocity: 10.0, effort: 1.0},
          defaultValue: 0.0
        };
    var robot:AssemblyDefinition = {
      schemaVersion: AssemblyDefinitionCodec.VERSION,
      id: "robot",
      lengthUnit: "mm",
      definitions: [{
        id: "body",
        connectors: [{name: "pin", frame: frame}]
      }],
      occurrences: [for (id in [
        "chassis",
        "left",
        "right",
        "mast"
      ]) {
        id: id, definition: "body", initialPose: frame
      }],
      joints: [
        wheel("wheel_l", "left", AssemblyJointType.Continuous),
        wheel("wheel_r", "right", AssemblyJointType.Continuous),
        wheel("lift", "mast", AssemblyJointType.Prismatic)
      ]
    };
    var base:materia.project.SceneArtifact.SceneArtifactMobileBase = {
      leftWheel: "wheel_l",
      rightWheel: "wheel_r",
      wheelRadius: 0.075,
      trackWidth: 0.3,
      maxLinearSpeed: 0.8,
      maxAngularSpeed: 2.0,
      maxLinearAcceleration: 0.5,
      maxAngularAcceleration: 1.5,
      footprintLength: 0.6,
      footprintWidth: 0.44
    };
    var data:materia.project.SceneArtifact.SceneArtifactData = {
      lengthUnit: "mm",
      metresPerUnit: 0.001,
      parts: [{
        id: "body",
        name: "body",
        red: 0.5,
        green: 0.5,
        blue: 0.5,
        vertexCount: 4,
        indexCount: 12,
        vertices: vertices,
        normals: normals,
        indices: indices,
        faceRanges: []
      }],
      assemblyDefinition: robot,
      mobileBase: base
    };
    var restored = SceneArtifact.decode(SceneArtifact.encode(data)).mobileBase;
    if (restored == null) throw "mobile base round trip lost the base";
    check(restored.leftWheel == "wheel_l" && restored.rightWheel == "wheel_r" && restored.wheelRadius == 0.075
      && restored.trackWidth == 0.3 && restored.maxAngularAcceleration == 1.5 && restored.footprintWidth == 0.44,
      "mobile base round trip");
    robot.occurrences.push({id: "battery", definition: "body", initialPose: frame});
    robot.occurrences.push({id: "charger", definition: "body", initialPose: frame});
    var energy:materia.project.SceneArtifact.SceneArtifactMobileEnergy = {
      initialChargeFraction: 1.0,
      batteryOccurrence: "battery",
      nominalVolts: 48,
      capacityWh: 25000,
      fullVoltage: 54.6,
      emptyVoltage: 40,
      cutoffVoltage: 42,
      internalResistanceOhms: 0.02,
      maxDischargeCurrentA: 250,
      maxChargePowerW: 5000,
      chargeEfficiency: 0.95,
      inverterContinuousWatts: 10000,
      inverterEfficiency: 0.92,
      armSupplyEfficiency: 0.95,
      driveSupplyEfficiency: 0.95,
      computerSupplyEfficiency: 0.95,
      armDriveEfficiency: 0.72,
      driveMotorEfficiency: 0.68,
      driveGearEfficiency: 0.9,
      computerLoadWatts: 120,
      chargerOccurrence: "charger",
      chargerPowerWatts: 3000,
      dockPose: {x: -3.35, y: 0, yaw: Math.PI / 2},
      dockPositionToleranceMeters: 0.015,
      dockHeadingToleranceRadians: 0.02
    };
    function withEnergy(e:materia.project.SceneArtifact.SceneArtifactMobileEnergy, ?batteryOccurrence:String,
        ?dockPositionToleranceMeters:Float,
        ?dockHeadingToleranceRadians:Float):materia.project.SceneArtifact.SceneArtifactMobileEnergy return {
          initialChargeFraction: e.initialChargeFraction,
          batteryOccurrence: batteryOccurrence ?? e.batteryOccurrence,
          nominalVolts: e.nominalVolts,
          capacityWh: e.capacityWh,
          fullVoltage: e.fullVoltage,
          emptyVoltage: e.emptyVoltage,
          cutoffVoltage: e.cutoffVoltage,
          internalResistanceOhms: e.internalResistanceOhms,
          maxDischargeCurrentA: e.maxDischargeCurrentA,
          maxChargePowerW: e.maxChargePowerW,
          chargeEfficiency: e.chargeEfficiency,
          inverterContinuousWatts: e.inverterContinuousWatts,
          inverterEfficiency: e.inverterEfficiency,
          armSupplyEfficiency: e.armSupplyEfficiency,
          driveSupplyEfficiency: e.driveSupplyEfficiency,
          computerSupplyEfficiency: e.computerSupplyEfficiency,
          armDriveEfficiency: e.armDriveEfficiency,
          driveMotorEfficiency: e.driveMotorEfficiency,
          driveGearEfficiency: e.driveGearEfficiency,
          computerLoadWatts: e.computerLoadWatts,
          chargerOccurrence: e.chargerOccurrence,
          chargerPowerWatts: e.chargerPowerWatts,
          dockPose: e.dockPose,
          dockPositionToleranceMeters: dockPositionToleranceMeters ?? e.dockPositionToleranceMeters,
          dockHeadingToleranceRadians: dockHeadingToleranceRadians ?? e.dockHeadingToleranceRadians
        };
    function withBase(b:SceneArtifactMobileBase, ?rightWheel:String, ?trackWidth:Float,
        ?footprintWidth:Float, clearFootprintW:Bool = false, ?robotId:String, clearRobot:Bool = false,
        ?origin:SceneArtifactFloorPose,
        ?e:materia.project.SceneArtifact.SceneArtifactMobileEnergy):SceneArtifactMobileBase return {
          leftWheel: b.leftWheel,
          rightWheel: rightWheel ?? b.rightWheel,
          wheelRadius: b.wheelRadius,
          trackWidth: trackWidth ?? b.trackWidth,
          maxLinearSpeed: b.maxLinearSpeed,
          maxAngularSpeed: b.maxAngularSpeed,
          maxLinearAcceleration: b.maxLinearAcceleration,
          maxAngularAcceleration: b.maxAngularAcceleration,
          footprintLength: b.footprintLength,
          footprintWidth: clearFootprintW ? null : (footprintWidth ?? b.footprintWidth),
          robot: clearRobot ? null : (robotId ?? b.robot),
          origin: origin ?? b.origin,
          energy: e ?? b.energy
        };
    function withStep(s:SceneArtifactMissionStep, ?kind:String, ?yaw:Float, clearYaw:Bool = false,
        ?toolYaw:Float, clearToolYaw:Bool = false, ?toolRotation:Array<Float>, clearRot:Bool = false,
        ?approachAxis:Array<Float>, clearAxis:Bool = false, ?tool:String, clearTool:Bool = false,
        ?configuration:SceneArtifactArmConfiguration, clearConfig:Bool = false,
        ?joints:Array<SceneArtifactJointTarget>,
        ?pose:SceneArtifactFloorPose):SceneArtifactMissionStep return {
          kind: kind ?? s.kind,
          pose: pose ?? s.pose,
          at: s.at,
          yaw: clearYaw ? null : (yaw ?? s.yaw),
          toolYaw: clearToolYaw ? null : (toolYaw ?? s.toolYaw),
          toolRotation: clearRot ? null : (toolRotation ?? s.toolRotation),
          approachAxis: clearAxis ? null : (approachAxis ?? s.approachAxis),
          tool: clearTool ? null : (tool ?? s.tool),
          configuration: clearConfig ? null : (configuration ?? s.configuration),
          joints: joints ?? s.joints,
          waitFor: s.waitFor,
          signal: s.signal,
          weld: s.weld,
          screw: s.screw,
          contactWork: s.contactWork,
          targetToolId: s.targetToolId,
          timeoutSeconds: s.timeoutSeconds
        };
    function withSuctionTool(t:SceneArtifactRobotTool, ?connector:String,
        ?s:materia.project.SceneArtifactSuction):SceneArtifactRobotTool return {
          kind: t.kind,
          members: t.members,
          suction: s ?? t.suction,
          contact: {occurrence: t.contact.occurrence, connector: connector ?? t.contact.connector},
          suctionContacts: t.suctionContacts,
          channel: t.channel,
          sensor: t.sensor
        };
    function withSuction(s:materia.project.SceneArtifactSuction, ?sealedVacuumKpa:Float,
        ?graspThresholdKpa:Float,
        ?pickupPressDepthMetres:Float):materia.project.SceneArtifactSuction return {
          sealedVacuumKpa: sealedVacuumKpa ?? s.sealedVacuumKpa,
          graspThresholdKpa: graspThresholdKpa ?? s.graspThresholdKpa,
          pickupPressDepthMetres: pickupPressDepthMetres ?? s.pickupPressDepthMetres
        };
    var energyBase = withBase(base, null, null, null, false, null, false, null, energy);
    var energyData = withData(data, null, null, null, false, null, null, null, false, energyBase);
    var energyRestored = SceneArtifact.decode(SceneArtifact.encode(energyData)).mobileBase;
    if (energyRestored == null || energyRestored.energy == null) throw "mobile battery profile round trip lost data";
    check(energyRestored.energy.batteryOccurrence == "battery"
      && energyRestored.energy.chargerOccurrence == "charger" && energyRestored.energy.capacityWh == 25000
      && energyRestored.energy.inverterContinuousWatts == 10000 && energyRestored.energy.inverterEfficiency == 0.92
      && energyRestored.energy.dockPose.yaw == Math.PI / 2 && energyRestored.energy.dockPositionToleranceMeters == 0.015
      && energyRestored.energy.dockHeadingToleranceRadians == 0.02 && energyRestored.energy.initialChargeFraction == 1,
      "mobile battery, conversion and CAD dock profile round trip");
    rejects(() -> SceneArtifact.encode(withData(data, null, null, null, false, null, null, null, false,
      withBase(energyBase, null, null, null, false, null, false, null, withEnergy(energy, "missing")))),
      "mobile energy profile with no battery occurrence");
    rejects(() -> SceneArtifact.encode(withData(data, null, null, null, false, null, null, null, false,
      withBase(energyBase, null, null, null, false, null, false, null, withEnergy(energy, null, 0)))),
      "mobile energy profile with no physical dock alignment tolerance");
    rejects(() -> SceneArtifact.encode(withData(data, null, null, null, false, null, null, null, false,
      withBase(energyBase, null, null, null, false, null, false, null, withEnergy(energy, null, null, Math.PI / 2)))),
      "mobile energy profile with unbounded dock heading tolerance");
    rejects(() -> SceneArtifact.encode(withData(data, null, null, null, false, null, null, null, false,
      withBase(energyBase, "lift"))), "mobile base wheel on a sliding joint");
    rejects(() -> SceneArtifact.encode(withData(data, null, null, null, false, null, null, null, false,
      withBase(energyBase, "wheel_l"))), "mobile base with one wheel twice");
    rejects(() -> SceneArtifact.encode(withData(data, null, null, null, false, null, null, null, false,
      withBase(energyBase, "missing"))), "mobile base wheel outside the assembly");
    rejects(() -> SceneArtifact.encode(withData(data, null, null, null, false, null, null, null, false,
      withBase(energyBase, null, 0))), "mobile base without a track");
    rejects(() -> SceneArtifact.encode(withData(data, null, null, null, false, null, null, null, false,
      withBase(energyBase, null, null, null, true))), "mobile base footprint with one side");
    // A robot in a scene of its own: its subtree, where it stands, and where it drives.
    rejects(() -> SceneArtifact.encode(withData(data, null, null, null, false, null, null, null, false,
      withBase(energyBase, null, null, null, false, "missing"))), "mobile base robot subtree without occurrences");
    var placedBase = withBase(energyBase, null, null, null, false, null, true, {x: 1.0, y: -0.5, yaw: 0.25});
    var placedData = withData(data, null, null, null, false, null, null, null, false, placedBase);
    var jointTargets = [{joint: "lift", position: 0.02}];
    var jointStep:materia.project.SceneArtifact.SceneArtifactMissionStep = {
      kind: "moveJoints",
      at: {occurrence: "mast", connector: "pin"},
      joints: jointTargets
    };
    var prediction:materia.project.SceneArtifact.SceneArtifactMission = {
      steps: [jointStep],
      expectedDurationSeconds: 12.5
    };
    var timedMissions = SceneArtifact.decode(SceneArtifact.encode(withData(placedData, null, null, null, false, null,
      null, null, false, null, false, [prediction]))).missions;
    var timedMission = timedMissions == null ? null : timedMissions[0];
    check(timedMission != null && timedMission.expectedDurationSeconds == 12.5,
      "mission prediction survives artifact round trip");
    for (invalid in [0.0, -1.0, Math.NaN, Math.POSITIVE_INFINITY]) {
      rejects(() -> SceneArtifact.encode(withData(placedData, null, null, null, false, null, null, null, false, null,
        false, [{steps: [jointStep], expectedDurationSeconds: invalid}])),
        "mission rejects an invalid duration prediction");
    }
    var jointBackMissions = SceneArtifact.decode(SceneArtifact.encode(withData(placedData, null, null, null, false,
      null, null, null, false, null, false, [{steps: [jointStep]}]))).missions;
    var jointBack = jointBackMissions == null ? null : jointBackMissions[0];
    var jointBackJoints = jointBack == null ? null : jointBack.steps[0].joints;
    check(jointBackJoints != null
      && jointBackJoints[0].position == 0.02 && jointBackJoints[0].joint == "lift",
      "absolute joint mission round trip in metres");
    var pinnedStep = withStep(jointStep, null, null, false, null, false, null, false, null, false, null, false,
      {shoulder: "front", elbow: "up", wrist: "no-flip", turns: [0, 0, 0, 0, 0, 2]});
    var pinnedMissions = SceneArtifact.decode(SceneArtifact.encode(withData(placedData, null, null, null, false, null,
      null, null, false, null, false, [{steps: [pinnedStep]}]))).missions;
    var pinnedMission = pinnedMissions == null ? null : pinnedMissions[0];
    if (pinnedMission == null || pinnedMission.steps[0].configuration == null) throw "Mission configuration was lost";
    var restoredPin:materia.project.SceneArtifact.SceneArtifactArmConfiguration =
      pinnedMission.steps[0].configuration ?? throw new Exception("Missing restored pin");
    var restoredTurns:Array<Int> = restoredPin.turns ?? throw new Exception("Missing restored turns");
    check(restoredTurns[5] == 2, "mission configuration and physical turns round trip");
    rejects(() -> SceneArtifact.encode(withData(placedData, null, null, null, false, null, null, null, false, null,
      false, [{steps: [withStep(jointStep, null, null, false, null, false, null, false, null, false, null, false,
      {shoulder: "front", elbow: "up", wrist: "no-flip", turns: [0]})]}])),
      "mission rejects malformed configuration turns");
    rejects(() -> SceneArtifact.encode(withData(placedData, null, null, null, false, null, null, null, false, null,
      false, [{steps: [withStep(jointStep, null, null, false, null, false, null, false, null, false, null, false,
      {shoulder: "left", elbow: "up", wrist: "no-flip"})]}])),
      "mission rejects an unknown shoulder configuration");
    rejects(() -> SceneArtifact.encode(withData(placedData, null, null, null, false, null, null, null, false, null,
      false, [{steps: [withStep(jointStep, null, null, false, null, false, null, false, null, false, null, false,
      null, false, [{joint: "lift", position: 0.02}, {joint: "lift", position: 0.03}])]}])),
      "joint mission repeats a joint");
    rejects(() -> SceneArtifact.encode(withData(placedData, null, null, null, false, null, null, null, false, null,
      false, [{steps: [withStep(jointStep, null, null, false, null, false, null, false, null, false, null, false,
      null, false, [{joint: "missing", position: 0.02}])]}])), "joint mission names an unknown joint");
    rejects(() -> SceneArtifact.encode(withData(placedData, null, null, null, false, null, null, null, false, null,
      false, [{steps: [withStep(jointStep, null, null, false, null, false, null, false, null, false, null, false,
      null, false, [{joint: "lift", position: Math.NaN}])]}])), "joint mission targets a nonfinite position");
    var limitedRobot = withDef(robot, null, null, null, null, null,
      [
        robot.joints[0],
        robot.joints[1],
        withJoint(robot.joints[2], null, null, null, null, null, withLimits(robot.joints[2].limits, null, 10.0))
      ]);
    rejects(() -> SceneArtifact.encode(withData(placedData, null, null, limitedRobot, false, null, null, null, false,
      null, false, [{steps: [jointStep]}])), "joint mission respects millimetre mechanical limits");
    var mission:materia.project.SceneArtifact.SceneArtifactMission = {
      loop: true,
      steps: [{kind: "goTo", pose: {x: 2.0, y: 1.0, yaw: Math.PI}}, {kind: "goTo", pose: {x: 0.0, y: 0.0, yaw: 0.0}}]
    };
    var missionData = withData(placedData, null, null, null, false, null, null, null, false, null, false, [mission]);
    var decoded = SceneArtifact.decode(SceneArtifact.encode(missionData));
    var placed = decoded.mobileBase, decodedMissions = decoded.missions;
    var restoredMission = decodedMissions == null ? null : decodedMissions[0];
    if (placed == null
      || placed.origin == null || restoredMission == null) throw "mobile base mission round trip lost data";
    var firstPose:materia.project.SceneArtifact.SceneArtifactFloorPose = restoredMission.steps[0].pose
      ?? throw new Exception("Missing first pose");
    var origin:materia.project.SceneArtifact.SceneArtifactFloorPose = placed.origin
      ?? throw new Exception("Missing origin");
    check(origin.yaw == 0.25 && restoredMission.steps.length == 2
      && restoredMission.steps[0].kind == "goTo" && firstPose.yaw == Math.PI && restoredMission.loop == true,
      "mobile base origin and mission round trip");
    rejects(() -> SceneArtifact.encode(withData(placedData, null, null, null, false, null, null, null, false, null,
      false, [{loop: true, steps: [mission.steps[0], {kind: "goTo", pose: {x: 0.0, y: Math.NaN, yaw: 0.0}}]}])),
      "mission pose that is not finite");
    rejects(() -> SceneArtifact.encode(withData(placedData, null, null, null, false, null, null, null, false, null,
      false, [{loop: true, steps: [mission.steps[0], {kind: "fly", pose: {x: 0.0, y: 0.0, yaw: 0.0}}]}])),
      "mission step of an unknown kind");
    // Picking and placing name connectors of occurrences, and the tool that holds.
    var pickStep:SceneArtifactMissionStep = {
      kind: "pick", at: {occurrence: "mast", connector: "pin"}, yaw: 0.3, toolYaw: Math.PI / 2
    };
    var pickMission:SceneArtifactMission = {loop: true, steps: [mission.steps[0], mission.steps[1], pickStep]};
    rejects(() -> SceneArtifact.encode(withData(placedData, null, null, null, false, null, null, null, false, null,
      false, [pickMission])), "picking mission without a suction tool");
    var baseSuctionTool:materia.project.SceneArtifact.SceneArtifactRobotTool = {
      kind: "suction",
      members: ["chassis"],
      suction: SuctionModels.standard(),
      contact: {occurrence: "chassis", connector: "pin"},
      suctionContacts: [{occurrence: "chassis", connector: "pin"}],
      channel: "tool/cup.enable",
      sensor: "tool/sensor.pressureSignal"
    };
    var pickData = withData(placedData, null, null, null, false, null, null, null, false, null, false,
      [pickMission], false, [baseSuctionTool]);
    var picked = SceneArtifact.decode(SceneArtifact.encode(pickData));
    var pickedMissions = picked.missions;
    var picking = pickedMissions == null ? null : pickedMissions[0], tools = picked.robotTools;
    if (picking == null || tools == null || picking.steps[2].at == null) throw "picking mission round trip lost data";
    var pickAt:materia.project.SceneArtifact.SceneArtifactPlace = picking.steps[2].at
      ?? throw new Exception("Missing pick place");
    check(pickAt.occurrence == "mast" && picking.steps[2].yaw == 0.3
      && picking.steps[2].toolYaw == Math.PI / 2 && tools.length == 1 && tools[0].channel == "tool/cup.enable"
      && tools[0].contact.connector == "pin" && tools[0].sensor == "tool/sensor.pressureSignal",
      "picking mission and tool round trip");
    var baseSuction = baseSuctionTool.suction;
    if (baseSuction == null) throw "suction fixture lost its ideal pressure model";
    var model = withSuction(baseSuction, 60.0, null, 0.0);
    var orientedTool = withSuctionTool(baseSuctionTool, null, model);
    var orientedStep = withStep(pickStep, null, null, true, null, true, [1.0, 0.0, 0.0, 0.0], false,
      [0.0, 0.0, -1.0]);
    var orientedData = withData(pickData, null, null, null, false, null, null, null, false, null, false,
      [{loop: true, steps: [mission.steps[0], mission.steps[1], orientedStep]}], false, [orientedTool]);
    var oriented = SceneArtifact.decode(SceneArtifact.encode(orientedData));
    var orientedMissions = oriented.missions, orientedTools = oriented.robotTools;
    if (orientedMissions == null || orientedTools == null || orientedTools[0].suction == null)
      throw "oriented handling round trip lost its model";
    var orientedRot = orientedMissions[0].steps[2].toolRotation;
    var orientedAxis = orientedMissions[0].steps[2].approachAxis;
    var orientedSuction = orientedTools[0].suction;
    check(orientedRot != null && orientedRot[0] == 1.0 && orientedAxis != null && orientedAxis[2] == -1.0
      && orientedSuction != null && orientedSuction.sealedVacuumKpa == 60.0
      && orientedSuction.pickupPressDepthMetres == 0.0,
      "oriented handling retains its explicit seal model and approach");
    rejects(() -> SceneArtifact.encode(withData(orientedData, null, null, null, false, null, null, null, false, null,
      false, [{loop: true, steps: [mission.steps[0], mission.steps[1], withStep(orientedStep, null, null, false,
      0.0)]}])), "quaternion handling cannot also override yaw");
    rejects(() -> SceneArtifact.encode(withData(orientedData, null, null, null, false, null, null, null, false, null,
      false, [{
        loop: true,
        steps: [
          mission.steps[0],
          mission.steps[1],
          withStep(orientedStep, null, null, false,
            null, false, [0.0, 0.0, 0.0, 2.0])
        ]
      }])), "handling quaternion must be unit length");
    rejects(() -> SceneArtifact.encode(withData(orientedData, null, null, null, false, null, null, null, false, null,
      false, [{
        loop: true,
        steps: [
          mission.steps[0],
          mission.steps[1],
          withStep(orientedStep, null, null, false,
            null, false, null, false, [0.0, 0.0, 0.0])
        ]
      }])), "handling approach must be unit length");
    rejects(() -> SceneArtifact.encode(withData(orientedData, null, null, null, false, null, null, null, false, null,
      false, null, false, [withSuctionTool(orientedTool, null, withSuction(model, null, 60.0))])),
      "grasp threshold must be below sealed pressure");
    rejects(() -> SceneArtifact.encode(withData(orientedData, null, null, null, false, null, null, null, false, null,
      false, null, false, [withSuctionTool(orientedTool, null, withSuction(model, null, null, -0.001))])),
      "pickup penetration cannot be negative");
    var secondCup:SceneArtifactRobotTool = {
      kind: "suction",
      members: ["mast"],
      suction: SuctionModels.standard(),
      contact: {occurrence: "mast", connector: "pin"},
      suctionContacts: [{occurrence: "mast", connector: "pin"}],
      channel: "tool/cup2.enable"
    };
    var selectedData = withData(pickData, null, null, null, false, null, null, null, false, null, false,
      [{
        loop: true,
        steps: [
          mission.steps[0],
          mission.steps[1],
          withStep(pickStep, null, null, false, null, false,
            null, false, null, false, "tool/cup2.enable")
        ]
      }], false, [
        baseSuctionTool,
        secondCup
      ]);
    var selectedMissions = SceneArtifact.decode(SceneArtifact.encode(selectedData)).missions;
    var selectedTool = selectedMissions == null ? null : selectedMissions[0];
    check(selectedTool != null && selectedTool.steps[2].tool == "tool/cup2.enable",
      "handling mission can select one of multiple physical tools");
    rejects(() -> SceneArtifact.encode(withData(selectedData, null, null, null, false, null, null, null, false, null,
      false, [pickMission])), "multi-tool handling step must select a tool");
    rejects(() -> SceneArtifact.encode(withData(pickData, null, null, null, false, null, null, null, false, null,
      false, [{loop: true, steps: [mission.steps[0], mission.steps[1],
      withStep(pickStep, null, null, false, Math.NaN)]}])), "handling mission has a finite tool yaw");
    rejects(() -> SceneArtifact.encode(withData(pickData, null, null, null, false, null, null, null, false, null,
      false, [{loop: true, steps: [mission.steps[0], withStep(mission.steps[1], null, null, false, 0.0),
      pickStep]}])), "non-handling mission cannot set a tool yaw");
    rejects(() -> SceneArtifact.encode(withData(pickData, null, null, null, false, null, null, null, false, null,
      false, [{
        loop: true,
        steps: [
          mission.steps[0],
          mission.steps[1],
          pickStep,
          {kind: "place", at: {occurrence: "mast", connector: "seat"}}
        ]
      }])),
      "placing on a connector the occurrence lacks");
    rejects(() -> SceneArtifact.encode(withData(pickData, null, null, null, false, null, null, null, false, null,
      false, null, false, [withSuctionTool(baseSuctionTool, "nowhere")])),
      "suction tool touching with a missing connector");
    rejects(() -> SceneArtifact.encode(withData(pickData, null, null, null, false, null, null, null, false, null,
      false, null, false, [
        baseSuctionTool,
        {
          kind: "suction",
          members: ["mast"],
          suction: SuctionModels.standard(),
          contact: {occurrence: "mast", connector: "pin"},
          suctionContacts: [{occurrence: "mast", connector: "pin"}],
          channel: "tool/cup.enable"
        }
      ])), "two tools on one channel");
    // Sensors name the connector they scan from.
    var lidarSensor:materia.project.SceneArtifact.SceneArtifactRobotSensor = {
      kind: "lidar",
      id: "chassis/scanner",
      mount: {occurrence: "chassis", connector: "pin"},
      updateRate: 10.0,
      lidar: {rayCount: 64, maxRange: 6.0}
    };
    var sensedData = withData(missionData, null, null, null, false, null, null, null, false, null, false, null,
      false, null, true, [lidarSensor]);
    var sensed = SceneArtifact.decode(SceneArtifact.encode(sensedData)).robotSensors;
    if (sensed == null || sensed.length != 1) throw "robot sensor round trip lost data";
    var sensedLidar = sensed[0].lidar;
    check(sensed[0].id == "chassis/scanner" && sensed[0].mount.connector == "pin"
      && sensedLidar != null && sensedLidar.rayCount == 64 && sensedLidar.maxRange == 6.0
      && sensed[0].updateRate == 10.0 && sensed[0].camera == null,
      "robot sensor round trip");
    rejects(() -> SceneArtifact.encode(withData(sensedData, null, null, null, false, null, null, null, false, null,
      false, null, false, null, false, [{
        kind: lidarSensor.kind,
        id: lidarSensor.id,
        mount: {occurrence: "chassis", connector: "nowhere"},
        updateRate: lidarSensor.updateRate,
        lidar: lidarSensor.lidar
      }])), "sensor mounted on a missing connector");
    rejects(() -> SceneArtifact.encode(withData(sensedData, null, null, null, false, null, null, null, false, null,
      false, null, false, null, false, [{
        kind: lidarSensor.kind,
        id: lidarSensor.id,
        mount: lidarSensor.mount,
        updateRate: lidarSensor.updateRate,
        lidar: {rayCount: 361, maxRange: 6.0}
      }])), "sensor with more rays than a runtime reports");
    rejects(() -> SceneArtifact.encode(withData(sensedData, null, null, null, false, null, null, null, false, null,
      false, null, false, null, false, [lidarSensor, lidarSensor])), "two sensors with one id");
    // A camera carries its pinhole model, and only a camera does.
    var cameraModel:materia.project.SceneArtifact.SceneArtifactCameraModel = {
      width: 640,
      height: 480,
      fx: 600,
      fy: 600,
      cx: 319.5,
      cy: 239.5,
      nearPlane: 0.05,
      farPlane: 2.0,
      imageNoise: 0.01,
      depthNoiseConstant: 0.0005,
      depthNoiseQuadratic: 0.001,
      depthQuantization: 0.0001
    };
    var camSensor:SceneArtifactRobotSensor = {
      kind: "camera",
      id: "chassis/camera",
      mount: {occurrence: "chassis", connector: "pin"},
      updateRate: 5.0,
      camera: cameraModel
    };
    var seen = SceneArtifact.decode(SceneArtifact.encode(withData(sensedData, null, null, null, false, null, null,
      null, false, null, false, null, false, null, false, [lidarSensor, camSensor]))).robotSensors;
    var seenCamera = seen == null || seen.length != 2 ? null : seen[1].camera;
    check(seen != null && seenCamera != null && seenCamera.fx == 600 && seenCamera.cy == 239.5
      && seenCamera.depthNoiseQuadratic == 0.001 && seen[1].lidar == null,
      "camera sensor round trip");
    rejects(() -> SceneArtifact.encode(withData(sensedData, null, null, null, false, null, null, null, false, null,
      false, null, false, null, false, [
        lidarSensor,
        {
          kind: camSensor.kind,
          id: camSensor.id,
          mount: camSensor.mount,
          updateRate: camSensor.updateRate,
          camera: cameraModel,
          lidar: {rayCount: 64, maxRange: 6.0}
        }
      ])), "camera carrying a lidar model");
    rejects(() -> SceneArtifact.encode(withData(sensedData, null, null, null, false, null, null, null, false, null,
      false, null, false, null, false, [
        lidarSensor,
        {
          kind: camSensor.kind,
          id: camSensor.id,
          mount: camSensor.mount,
          updateRate: camSensor.updateRate,
          camera: {
            width: 640,
            height: 480,
            fx: 0,
            fy: 600,
            cx: 319.5,
            cy: 239.5,
            nearPlane: 0.05,
            farPlane: 2.0,
            imageNoise: 0,
            depthNoiseConstant: 0,
            depthNoiseQuadratic: 0,
            depthQuantization: 0
          }
        }
      ])), "camera without a focal length");
    var laser:materia.project.SceneArtifact.SceneArtifactLaser = {
      width: 256,
      height: 64,
      fovY: 0.6,
      nearMeters: 0.02,
      farMeters: 0.3,
      sheetNormal: [0, 0, 1],
      sheetOffsetMeters: 0,
      transverseAxis: [0, -1, 0],
      maxSurfaceStepMeters: 0.01,
      deliveryLatencySeconds: 0.02
    };
    function withLaser(l:SceneArtifactLaser, ?width:Int, ?sheetNormal:Array<Float>,
        ?transverseAxis:Array<Float>, ?deliveryLatencySeconds:Float,
        ?extraLidar:SceneArtifactLidarModel):SceneArtifactData
      return withData(sensedData, null, null, null, false, null, null, null, false, null, false, null, false, null,
        false, [
          lidarSensor,
          {
            kind: "laser",
            id: "chassis/profiler",
            mount: {occurrence: "chassis", connector: "pin"},
            updateRate: 50,
            lidar: extraLidar,
            laser: {
              width: width ?? l.width,
              height: l.height,
              fovY: l.fovY,
              nearMeters: l.nearMeters,
              farMeters: l.farMeters,
              sheetNormal: sheetNormal ?? l.sheetNormal,
              sheetOffsetMeters: l.sheetOffsetMeters,
              transverseAxis: transverseAxis ?? l.transverseAxis,
              maxSurfaceStepMeters: l.maxSurfaceStepMeters,
              deliveryLatencySeconds: deliveryLatencySeconds ?? l.deliveryLatencySeconds
            }
          }
        ]);
    var restoredSensors = SceneArtifact.decode(SceneArtifact.encode(withLaser(laser))).robotSensors;
    var restoredLaser = restoredSensors == null || restoredSensors.length != 2 ? null : restoredSensors[1].laser;
    check(restoredSensors != null && restoredSensors[1].kind == "laser" && restoredSensors[1].lidar == null
      && restoredLaser != null && restoredLaser.width == 256 && restoredLaser.height == 64
      && restoredLaser.sheetNormal[2] == 1 && restoredLaser.transverseAxis[1] == -1
      && restoredLaser.deliveryLatencySeconds == 0.02,
      "CAD laser mounting and metric calibration round trip");
    rejects(() -> SceneArtifact.encode(withLaser(laser, 1)), "Laser with invalid depth dimensions");
    rejects(() -> SceneArtifact.encode(withLaser(laser, null, [0.1, 0, 1])), "Laser sheet with a nonunit normal");
    rejects(() -> SceneArtifact.encode(withLaser(laser, null, null, [0, 0, 1])),
      "Laser transverse axis outside its sheet");
    rejects(() -> SceneArtifact.encode(withLaser(laser, null, null, null, null, {rayCount: 64, maxRange: 6.0})),
      "Sensor carrying two kind payloads");
    rejects(() -> SceneArtifact.encode(withLaser(laser, null, null, null, -0.01)),
      "Laser delivery preceding capture");
    // A robot zone's field is the union of its boxes, each a centre and three positive half extents.
    function zoneData(boxes:Null<Array<Float>>):SceneArtifactData
      return withData(sensedData, null, null, withDef(robot, null, null, null, null, null, null, null, null, null,
        [{id: "chassis/zone", kind: "robot_zone", occurrence: "chassis", connector: "pin", zoneBoxes: boxes}]));
    var zoneDefinition =
      SceneArtifact.decode(SceneArtifact.encode(zoneData([0, 0, 0, 10, 20, 30, 50, 0, 5, 5, 5, 5]))).assemblyDefinition;
    var zoneSensors = zoneDefinition == null ? null : zoneDefinition.sensors;
    var zoneBoxes = zoneSensors == null || zoneSensors.length != 1 ? null : zoneSensors[0].zoneBoxes;
    check(zoneBoxes != null && zoneBoxes.length == 12 && zoneBoxes[6] == 50 && zoneBoxes[11] == 5,
      "robot zone round trip keeps every box");
    rejects(() -> SceneArtifact.encode(zoneData([0, 0, 0, 10, 20])), "robot zone box of fewer than six numbers");
    rejects(() -> SceneArtifact.encode(zoneData([0, 0, 0, 10, -20, 30])),
      "robot zone box with a negative half extent");
    rejects(() -> SceneArtifact.encode(zoneData(null)), "robot zone without boxes");
    rejects(() -> SceneArtifact.encode(withData(sensedData, null, null, withDef(robot, null, null, null, null, null,
      null, null, null, null, [{
        id: "chassis/presence",
        kind: "presence",
        occurrence: "chassis",
        connector: "pin",
        range: 0.02,
        zoneBoxes: [0, 0, 0, 1, 1, 1]
      }]))), "presence sensor with zone boxes");
    var presenceData = withData(sensedData, null, null, withDef(robot, null, null, null, null, null, null, null, null,
      null, [{id: "chassis/presence", kind: "presence", occurrence: "chassis", connector: "pin", range: 0.02}]),
      false, null, null, null, false, null, false, [{
        controllerId: "robotController",
        steps: [{kind: "waitFor", waitFor: {name: "chassis/presence", value: true, timeout: 1.0}}]
      }], false, null, false, null, false, null, [{
        id: "robotController",
        kind: CabinetKind.Robot,
        joints: ["wheel_l", "wheel_r", "lift"],
        sensors: ["chassis/presence"],
        channels: [],
        analogChannels: []
      }], false, []);
    var localSensorMissions = SceneArtifact.decode(SceneArtifact.encode(presenceData)).missions;
    var localSensorMission = localSensorMissions == null ? null : localSensorMissions[0];
    var localSensorWaitName = "";
    if (localSensorMission != null && localSensorMission.steps.length > 0) {
      var localSensorWait = localSensorMission.steps[0].waitFor;
      if (localSensorWait != null) localSensorWaitName = localSensorWait.name;
    }
    check(localSensorWaitName == "chassis/presence", "robot mission can wait on a locally owned field sensor");
    var unownedInput = refusal(() -> SceneArtifact.encode(withData(presenceData, null, null, null, false, null, null,
      null, false, null, false, [{
        controllerId: "robotController",
        steps: [{kind: "waitFor", waitFor: {name: "unowned/presence", value: true, timeout: 1.0}}]
      }])));
    check(unownedInput.indexOf("reads no input signal or sensor") >= 0,
      "robot mission cannot wait on an input owned by no signal or sensor");
    rejects(() -> SceneArtifact.encode(withData(missionData, null, null, null, false, null, null, null, false, null,
      true)), "driving mission without a mobile base");
    rejects(() -> SceneArtifact.encode(withData(placedData, null, null, null, true)),
      "mobile base without its robot");
  }

  /** Each robot controller runs its own program with its own tools; programs meet only through wired signals. */
  static function perControllerPrograms():Void {
    var assembly = definition();
    var frame = AssemblyFrames.identity();
    for (id in ["arm2", "toolA", "toolB", "fixture"]) assembly.occurrences.push({
      id: id,
      definition: "body",
      initialPose: frame
    });
    assembly.joints.push({
      id: "hinge2",
      type: AssemblyJointType.Revolute,
      role: AssemblyJointRole.Tree,
      parent: "base",
      parentConnector: "pin",
      child: "arm2",
      childConnector: "pin",
      axis: new AssemblyVector(0.0, 0.0, 1.0),
      limits: {lower: -1.0, upper: 1.0, velocity: null, effort: null},
      defaultValue: 0.0
    });
    for (mount in [["arm", "toolA"], ["arm2", "toolB"]]) assembly.joints.push({
      id: mount[1] + "-mount",
      type: AssemblyJointType.Fixed,
      role: AssemblyJointRole.Tree,
      parent: mount[0],
      parentConnector: "pin",
      child: mount[1],
      childConnector: "pin",
      axis: new AssemblyVector(0.0, 0.0, 1.0),
      limits: {lower: null, upper: null, velocity: null, effort: null},
      defaultValue: 0.0
    });
    var programTools:Array<materia.project.SceneArtifact.SceneArtifactRobotTool> = [
      {
        kind: "suction",
        members: ["toolA"],
        suction: SuctionModels.standard(),
        contact: {occurrence: "toolA", connector: "pin"},
        suctionContacts: [{occurrence: "toolA", connector: "pin"}],
        channel: "grip-a"
      },
      {
        kind: "suction",
        members: ["toolB"],
        suction: SuctionModels.standard(),
        contact: {occurrence: "toolB", connector: "pin"},
        suctionContacts: [{occurrence: "toolB", connector: "pin"}],
        channel: "grip-b"
      }
    ];
    var data = withData(sceneData(), null, [withPart(sceneData().parts[0], "body")], assembly, false, null, null, null,
      false, null, false, null, false, programTools, false, null, false, null, [
        {
          id: "handler",
          kind: CabinetKind.Robot,
          joints: ["hinge"],
          sensors: [],
          channels: ["placed"],
          analogChannels: []
        },
        {id: "driver", kind: CabinetKind.Robot, joints: ["hinge2"], sensors: [], channels: [], analogChannels: []}
      ], false, [{
        name: "placed",
        analog: false,
        from: {controller: "handler", port: "placed"},
        to: {controller: "driver", port: "placed"}
      }]);
    materia.project.SceneArtifact.assignToolControllers(data);
    check(programTools[0].controller == "handler" && programTools[1].controller == "driver",
      "Each tool belongs to the controller whose arm carries it");
    var handling:materia.project.SceneArtifact.SceneArtifactMission = {
      controllerId: "handler",
      steps: [
        {kind: "pick", at: {occurrence: "fixture", connector: "pin"}},
        {kind: "signal", signal: {name: "placed", value: true}}
      ]
    };
    var driving:materia.project.SceneArtifact.SceneArtifactMission = {
      controllerId: "driver",
      steps: [
        {kind: "waitFor", waitFor: {name: "placed", value: true, timeout: 30}},
        {kind: "pick", at: {occurrence: "fixture", connector: "pin"}}
      ]
    };
    var pairData = withData(data, null, null, null, false, null, null, null, false, null, false,
      [handling, driving]);
    var back = SceneArtifact.decode(SceneArtifact.encode(pairData));
    var backTools = back.robotTools;
    check(back.missions != null && back.missions.length == 2 && back.missions[0].controllerId == "handler"
      && back.missions[1].controllerId == "driver" && backTools != null && backTools[1].controller == "driver",
      "Two robot controllers keep their own programs and tools through the wire");
    rejects(() -> SceneArtifact.encode(withData(pairData, null, null, null, false, null, null, null, false, null,
      false, [
        handling,
        {
          controllerId: "driver",
          steps: [driving.steps[0],
            {kind: "pick", at: {occurrence: "fixture", connector: "pin"}, tool: "grip-a"}]
        }
      ])), "A program cannot use another controller's tool");
    rejects(() -> SceneArtifact.encode(withData(pairData, null, null, null, false, null, null, null, false, null,
      false, [
        handling,
        {controllerId: "handler", steps: [{kind: "pick", at: {occurrence: "fixture", connector: "pin"}}]}
      ])), "A controller runs one program");
    var badToolB:SceneArtifactRobotTool = {
      kind: programTools[1].kind,
      controller: "handler",
      members: programTools[1].members,
      suction: programTools[1].suction,
      contact: programTools[1].contact,
      suctionContacts: programTools[1].suctionContacts,
      channel: programTools[1].channel
    };
    rejects(() -> SceneArtifact.encode(withData(pairData, null, null, null, false, null, null, null, false, null,
      false, null, false, [programTools[0], badToolB])), "A tool cannot name a controller that does not carry it");
    var bareTools:Array<SceneArtifactRobotTool> = [for (t in programTools) {
      kind: t.kind,
      members: t.members,
      suction: t.suction,
      contact: t.contact,
      suctionContacts: t.suctionContacts,
      channel: t.channel
    }];
    rejects(() -> SceneArtifact.encode(withData(pairData, null, null, null, false, null, null, null, false, null,
      false, [{steps: handling.steps.slice(0, 1)}, {steps: driving.steps.slice(1)}], false, bareTools, false, null,
      false, null, null, true, null, true)), "Without controllers the scene's one robot runs one program");
  }

  static function toolChangerMission():Void {
    var baseData = sceneData();
    var baseAssembly = definition();
    var frame = AssemblyFrames.identity();
    var occs = baseAssembly.occurrences.copy();
    var joints = baseAssembly.joints.copy();
    for (id in ["master", "toolA", "toolB", "dockA", "dockB"]) occs.push({
      id: id,
      definition: "body",
      initialPose: frame
    });
    // The changer master is fixed on the arm; changeable tools ride it.
    joints.push({
      id: "master-mount",
      type: AssemblyJointType.Fixed,
      role: AssemblyJointRole.Tree,
      parent: "arm",
      parentConnector: "pin",
      child: "master",
      childConnector: "pin",
      axis: new AssemblyVector(0.0, 0.0, 1.0),
      limits: {lower: null, upper: null, velocity: null, effort: null},
      defaultValue: 0.0
    });
    var assembly = withDef(baseAssembly, null, null, null, null, occs, joints, null, null, null, [
      {id: "changer/locked", kind: "presence", occurrence: "master", connector: "pin", range: 0.01},
      {id: "changer/id0", kind: "presence", occurrence: "master", connector: "pin", range: 0.01},
      {id: "changer/id1", kind: "presence", occurrence: "master", connector: "pin", range: 0.01}
    ]);
    var data = withData(baseData, null, [withPart(baseData.parts[0], "body")], assembly, false, null, null, null,
      false, null, false, null, false, [
        {
          kind: "suction",
          controller: "robotController",
          members: ["toolA"],
          suction: SuctionModels.standard(),
          contact: {occurrence: "toolA", connector: "pin"},
          suctionContacts: [{occurrence: "toolA", connector: "pin"}],
          channel: "grip-a"
        },
        {
          kind: "suction",
          controller: "robotController",
          members: ["toolB"],
          suction: SuctionModels.standard(),
          contact: {occurrence: "toolB", connector: "pin"},
          suctionContacts: [{occurrence: "toolB", connector: "pin"}],
          channel: "grip-b"
        }
      ], false, null, false, null, [{
        id: "robotController",
        kind: CabinetKind.Robot,
        joints: ["hinge"],
        sensors: ["changer/locked", "changer/id0", "changer/id1"],
        channels: ["changer.lock"],
        analogChannels: []
      }], false, [{
        name: "changer.lock",
        analog: false,
        from: {controller: "robotController", port: "lock"},
        to: {controller: "robotController", port: "lock-command"}
      }]);
    var changer:materia.project.SceneArtifact.SceneArtifactToolChanger = {
      master: {occurrence: "master", connector: "pin"},
      lockOutput: "changer.lock",
      lockedInput: "changer/locked",
      identityInputs: ["changer/id0", "changer/id1"],
      initialToolId: "gripper",
      maximumObservationAgeSeconds: 0.1,
      tools: [
        {
          id: "gripper",
          channel: "grip-a",
          occurrence: "toolA",
          connector: "pin",
          dock: {occurrence: "dockA", connector: "pin"},
          identityCode: 1
        },
        {
          id: "cup",
          channel: "grip-b",
          occurrence: "toolB",
          connector: "pin",
          dock: {occurrence: "dockB", connector: "pin"},
          identityCode: 2
        }
      ]
    };
    var mission:materia.project.SceneArtifact.SceneArtifactMission = {
      controllerId: "robotController",
      toolChanger: changer,
      steps: [
        {kind: "pick", at: {occurrence: "arm", connector: "pin"}},
        {kind: "changeTool", targetToolId: "cup", timeoutSeconds: 30},
        {kind: "pick", at: {occurrence: "arm", connector: "pin"}}
      ]
    };
    var restoredMissions = SceneArtifact.decode(SceneArtifact.encode(withData(data, null, null, null, false, null,
      null, null, false, null, false, [mission]))).missions;
    var restored = restoredMissions == null ? null : restoredMissions[0];
    check(restored != null && restored.toolChanger != null && restored.steps.length == 3
      && restored.steps[1].kind == "changeTool" && restored.steps[1].targetToolId == "cup",
      "CAD tool changer validates and round trips an explicit handling-tool exchange");

    assembly.occurrences.push({id: "toolB/tip", definition: "body", initialPose: frame});
    assembly.joints.push({
      id: "parked-tool",
      type: AssemblyJointType.Fixed,
      role: AssemblyJointRole.Tree,
      parent: "dockB",
      parentConnector: "pin",
      child: "toolB",
      childConnector: "pin",
      axis: new AssemblyVector(0.0, 0.0, 1.0),
      limits: {lower: null, upper: null, velocity: null, effort: null},
      defaultValue: 0.0
    });
    assembly.joints.push({
      id: "tool-tip",
      type: AssemblyJointType.Fixed,
      role: AssemblyJointRole.Tree,
      parent: "toolB",
      parentConnector: "pin",
      child: "toolB/tip",
      childConnector: "pin",
      axis: new AssemblyVector(0.0, 0.0, 1.0),
      limits: {lower: null, upper: null, velocity: null, effort: null},
      defaultValue: 0.0
    });
    var tools = data.robotTools;
    if (tools == null) throw "Expected robot tools";
    var nestedTools:Array<SceneArtifactRobotTool> = [
      tools[0],
      {
        kind: tools[1].kind,
        controller: tools[1].controller,
        members: tools[1].members.concat(["toolB/tip"]),
        suction: tools[1].suction,
        contact: {occurrence: "toolB/tip", connector: "pin"},
        suctionContacts: tools[1].suctionContacts,
        channel: tools[1].channel
      }
    ];
    var nestedData = withData(data, null, null, null, false, null, null, null, false, null, false, [mission], false,
      nestedTools);
    SceneArtifact.assignToolControllers(nestedData);
    var decodedTools = SceneArtifact.decode(SceneArtifact.encode(nestedData)).robotTools;
    check(nestedTools[1].controller == "robotController" && decodedTools != null
      && decodedTools[1].contact.occurrence == "toolB/tip",
      "A parked tool's nested TCP belongs to the changer arm, not the dock's kinematic tree");

    function changerWith(target:String, ?stepTool:String, ?id1:Int,
        ?sigs:Array<SceneArtifactCellSignal>):SceneArtifactData {
      var ch:SceneArtifactToolChanger = {
        master: changer.master,
        lockOutput: changer.lockOutput,
        lockedInput: changer.lockedInput,
        identityInputs: changer.identityInputs,
        initialToolId: changer.initialToolId,
        maximumObservationAgeSeconds: changer.maximumObservationAgeSeconds,
        tools: [
          changer.tools[0],
          {
            id: changer.tools[1].id,
            channel: changer.tools[1].channel,
            occurrence: changer.tools[1].occurrence,
            connector: changer.tools[1].connector,
            dock: changer.tools[1].dock,
            identityCode: id1 ?? changer.tools[1].identityCode
          }
        ]
      };
      return withData(nestedData, null, null, null, false, null, null, null, false, null, false, [{
        controllerId: "robotController",
        toolChanger: ch,
        steps: [
          mission.steps[0],
          {kind: "changeTool", targetToolId: target, timeoutSeconds: 30},
          {kind: "pick", at: {occurrence: "arm", connector: "pin"}, tool: stepTool}
        ]
      }], false, null, false, null, false, null, null, false, sigs);
    }
    rejects(() -> SceneArtifact.encode(changerWith("cup", "grip-a")),
      "handling step cannot select a parked physical tool channel");
    rejects(() -> SceneArtifact.encode(changerWith("gripper")),
      "tool changer cannot exchange to its already-mounted identity");
    rejects(() -> SceneArtifact.encode(changerWith("cup", null, 1)), "tool changer identity codes are unique");
    rejects(() -> SceneArtifact.encode(changerWith("cup", null, null, [])),
      "tool changer lock command must be wired from the robot controller");
  }

  /** A torch tool carries its welder with it, and names only what the assembly has. */
  static function torchTool():Void {
    var vertices = Bytes.alloc(96), normals = Bytes.alloc(96), indices = Bytes.alloc(48);
    vertices.setDouble(24, 1);
    vertices.setDouble(56, 1);
    vertices.setDouble(88, 1);
    var corners = [0, 2, 1, 0, 1, 3, 0, 3, 2, 1, 2, 3];
    for (i in 0...corners.length) indices.setInt32(i * 4, corners[i]);
    var frame = AssemblyFrames.identity();
    var cell:AssemblyDefinition = {
      schemaVersion: AssemblyDefinitionCodec.VERSION,
      id: "cell",
      lengthUnit: "mm",
      definitions: [{
        id: "body",
        connectors: [{name: "tcp", frame: frame}]
      }],
      occurrences: [for (id in [
        "torch",
        "plate",
        "upright"
      ]) {
        id: id, definition: "body", initialPose: frame
      }],
      joints: []
    };
    function welder():materia.project.SceneArtifact.SceneArtifactTorch return {
      wireSpeedChannel: "tool/torch.wire_speed",
      voltageChannel: "tool/torch.voltage",
      groundedWork: ["plate", "upright"],
      maxCurrentA: 350.0,
      efficiency: 0.88,
      wireDiameterMm: 1.2,
      stickoutMm: 15.0,
      maxWireSpeedMPerMin: 20.0,
      depositionEfficiency: 0.95
    };
    function torch():materia.project.SceneArtifact.SceneArtifactRobotTool return {
      kind: "torch",
      members: ["torch"],
      contact: {occurrence: "torch", connector: "tcp"},
      channel: "tool/torch.arc",
      sensor: "tool/torch.weld",
      torch: welder()
    };
    var data:materia.project.SceneArtifact.SceneArtifactData = {
      lengthUnit: "mm",
      metresPerUnit: 0.001,
      parts: [{
        id: "body",
        name: "body",
        red: 0.5,
        green: 0.5,
        blue: 0.5,
        vertexCount: 4,
        indexCount: 12,
        vertices: vertices,
        normals: normals,
        indices: indices,
        faceRanges: []
      }],
      assemblyDefinition: cell,
      robotTools: [torch()]
    };
    var restored = SceneArtifact.decode(SceneArtifact.encode(data)).robotTools;
    if (restored == null
      || restored.length != 1 || restored[0].torch == null) throw "torch tool round trip lost the tool";
    var back:materia.project.SceneArtifact.SceneArtifactTorch = restored[0].torch
      ?? throw new Exception("Missing restored record");
    check(restored[0].kind == "torch" && restored[0].channel == "tool/torch.arc"
      && restored[0].sensor == "tool/torch.weld"
      && restored[0].contact.connector == "tcp" && back.wireSpeedChannel == "tool/torch.wire_speed"
      && back.voltageChannel == "tool/torch.voltage" && back.groundedWork.join(",") == "plate,upright"
      && back.maxCurrentA == 350.0 && back.efficiency == 0.88 && back.wireDiameterMm == 1.2 && back.stickoutMm == 15.0,
      "torch tool round trip");
    // A suction tool beside it keeps working, and the torch's channels may not collide with it.
    var bothData = withData(data, null, null, null, false, null, null, null, false, null, false, null, false, [
      torch(),
      {
        kind: "suction",
        members: ["plate"],
        suction: SuctionModels.standard(),
        contact: {occurrence: "plate", connector: "tcp"},
        suctionContacts: [{occurrence: "plate", connector: "tcp"}],
        channel: "cup.enable"
      }
    ]);
    var both = SceneArtifact.decode(SceneArtifact.encode(bothData)).robotTools;
    check(both != null && both.length == 2, "torch beside a suction tool");
    function withTorchTool(t:SceneArtifactRobotTool, ?kind:String, ?sensor:String, clearSensor:Bool = false,
        ?connector:String, ?w:SceneArtifactTorch, clearTorch:Bool = false):SceneArtifactRobotTool return {
          kind: kind ?? t.kind,
          members: t.members,
          contact: {occurrence: t.contact.occurrence, connector: connector ?? t.contact.connector},
          channel: t.channel,
          sensor: clearSensor ? null : (sensor ?? t.sensor),
          torch: clearTorch ? null : (w ?? t.torch)
        };
    function withWelder(w:SceneArtifactTorch, ?wireSpeedChannel:String, ?voltageChannel:String,
        ?groundedWork:Array<String>, ?maxCurrentA:Float, ?efficiency:Float, ?wireDiameterMm:Float,
        ?stickoutMm:Float, ?maxWireSpeedMPerMin:Float, ?depositionEfficiency:Float):SceneArtifactTorch return {
          wireSpeedChannel: wireSpeedChannel ?? w.wireSpeedChannel,
          voltageChannel: voltageChannel ?? w.voltageChannel,
          groundedWork: groundedWork ?? w.groundedWork,
          maxCurrentA: maxCurrentA ?? w.maxCurrentA,
          efficiency: efficiency ?? w.efficiency,
          wireDiameterMm: wireDiameterMm ?? w.wireDiameterMm,
          stickoutMm: stickoutMm ?? w.stickoutMm,
          maxWireSpeedMPerMin: maxWireSpeedMPerMin ?? w.maxWireSpeedMPerMin,
          depositionEfficiency: depositionEfficiency ?? w.depositionEfficiency
        };
    function bad(tool:SceneArtifactRobotTool, message:String):Void
      rejects(() -> SceneArtifact.encode(withData(data, null, null, null, false, null, null, null, false, null, false,
        null, false, [tool])), message);
    var bt = torch(), bw = welder();
    bad(withTorchTool(bt, null, null, false, null, null, true), "torch without its welder");
    bad(withTorchTool(bt, null, null, true), "torch without its weld sensor");
    bad(withTorchTool(bt, null, null, false, "nowhere"), "torch whose wire tip is no connector");
    bad(withTorchTool(bt, null, null, false, null, withWelder(bw, null, null, [])), "torch with no grounded work");
    bad(withTorchTool(bt, null, null, false, null, withWelder(bw, null, null, ["plate", "ghost"])),
      "torch grounded on an occurrence the assembly lacks");
    bad(withTorchTool(bt, null, null, false, null, withWelder(bw, null, null, ["plate", "plate"])),
      "torch grounded on one occurrence twice");
    bad(withTorchTool(bt, null, null, false, null, withWelder(bw, null, "tool/torch.arc")),
      "torch whose voltage shares the arc channel");
    bad(withTorchTool(bt, null, null, false, null, withWelder(bw, "")), "torch with an unnamed wire speed channel");
    bad(withTorchTool(bt, null, null, false, null, withWelder(bw, null, null, null, 0)),
      "torch with no supply rating");
    bad(withTorchTool(bt, null, null, false, null, withWelder(bw, null, null, null, null, 1.2)),
      "torch with a supply that gives more than it takes");
    bad(withTorchTool(bt, null, null, false, null, withWelder(bw, null, null, null, null, null, Math.NaN)),
      "torch with a wire that is not a number");
    bad(withTorchTool(bt, null, null, false, null, withWelder(bw, null, null, null, null, null, null, 0)),
      "torch with no stickout");
    bad(withTorchTool(bt, null, null, false, null, withWelder(bw, null, null, null, null, null, null, null, null, 1.5)),
      "torch whose wire deposits more than it melts");
    bad(withTorchTool(bt, null, null, false, null, withWelder(bw, null, null, null, null, null, null, null, 0)),
      "torch whose feeder cannot feed");
    bad(withTorchTool(bt, "plasma"), "tool of an unknown kind");
    var secondTorch:SceneArtifactRobotTool = {
      kind: bt.kind,
      members: bt.members,
      contact: bt.contact,
      channel: "tool/other.arc",
      sensor: bt.sensor,
      torch: {
        wireSpeedChannel: "w2",
        voltageChannel: "v2",
        groundedWork: ["plate"],
        maxCurrentA: 350.0,
        efficiency: 0.88,
        wireDiameterMm: 1.2,
        stickoutMm: 15.0,
        maxWireSpeedMPerMin: 20.0,
        depositionEfficiency: 0.95
      }
    };
    rejects(() -> SceneArtifact.encode(withData(data, null, null, null, false, null, null, null, false, null, false,
      null, false, [torch(), secondTorch])), "a second torch");
    rejects(() -> SceneArtifact.encode(withData(data, null, null, null, false, null, null, null, false, null, false,
      null, false, [{
        kind: "suction",
        members: ["plate"],
        suction: SuctionModels.standard(),
        contact: {occurrence: "plate", connector: "tcp"},
        suctionContacts: [{occurrence: "plate", connector: "tcp"}],
        channel: "cup.enable",
        torch: welder()
      }])), "a suction tool with a welder");
    ContactWorkTests.run(data, torch());
    weldMission(data, torch);
  }

  /**
   * A `weld` step is a path of line segments, each naming the seam of two occurrences it lies along, relative to the
   * workpiece's reference member; it carries its process, and needs the robot's torch.
   */
  static function weldMission(data:materia.project.SceneArtifact.SceneArtifactData,
      torch:Void->materia.project.SceneArtifact.SceneArtifactRobotTool):Void {
    // Wires pointing down into the corner from the open side: 30 degrees off the plate's normal toward the upright (or the
    // second upright, whose face looks along -X).
    var intoY = [0.96593, 0.0, 0.0, -0.25882];
    var intoX = [0.0, 0.96593, 0.0, 0.25882];
    function segment(seam:String,
        faces:Array<materia.project.SceneArtifact.SceneArtifactWeldFace>,
        from:Array<Float>,
        to:Array<Float>,
        normals:Array<Array<Float>>,
        rotation:Array<Float>):materia.project.SceneArtifact.SceneArtifactWeldSegment return {
          kind: "line",
          seam: seam,
          faces: faces,
          joint: "fillet",
          start: {position: from, rotation: rotation},
          stop: {position: to, rotation: rotation},
          normals: normals
        };
    function line():materia.project.SceneArtifact.SceneArtifactWeldSegment return segment("plate:f3|upright:f7",
      [{member: "plate", face: "f3"}, {member: "upright", face: "f7"}],
      [0.0, 0.0, 0.01],
      [0.18, 0.0, 0.01],
      [[0.0, 0.0, 1.0], [0.0, -1.0, 0.0]],
      intoY);
    function second():materia.project.SceneArtifact.SceneArtifactWeldSegment return segment("plate:f3|plate:f9",
      [{member: "plate", face: "f3"}, {member: "plate", face: "f9"}],
      [0.18, 0.0, 0.01],
      [0.18, 0.06, 0.01],
      [[0.0, 0.0, 1.0], [-1.0, 0.0, 0.0]],
      intoX);
    function seam():materia.project.SceneArtifact.SceneArtifactWeld return {
      frame: "plate",
      metal: "plate",
      path: [line()],
      legSize: 0.005,
      passes: [{
        name: "single",
        offset: [0.0, 0.0],
        interpassDwell: 0.0,
        process: {
          wireSpeed: 8.0,
          voltage: 24.0,
          travelSpeed: 0.01,
          approach: 0.05,
          startDwell: 0.2,
          craterDwell: 0.3,
          burnback: 0.1
        }
      }]
    };
    function mission(weld:materia.project.SceneArtifact.SceneArtifactWeld):materia.project.SceneArtifact
      .SceneArtifactMission return {steps: [{
        kind: "weld",
        weld: weld
      }]};
    var baseData = withData(data, null, null, null, false, null, null, null, false, null, false, null, false,
      [torch()]);
    var backMissions = SceneArtifact.decode(SceneArtifact.encode(withData(baseData, null, null, null, false, null,
      null, null, false, null, false, [mission(seam())]))).missions;
    var back = backMissions == null ? null : backMissions[0];
    if (back == null
      || back.steps.length != 1 || back.steps[0].weld == null) throw "weld mission round trip lost the weld";
    var weld:materia.project.SceneArtifact.SceneArtifactWeld = back.steps[0].weld
      ?? throw new Exception("Missing weld");
    check(weld.frame == "plate" && weld.path.length == 1 && weld.path[0].seam == "plate:f3|upright:f7"
      && weld.path[0].joint == "fillet" && weld.path[0].faces[0].member == "plate" && weld.path[0].faces[1].face == "f7"
      && weld.path[0].kind == "line" && weld.metal == "plate" && weld.path[0].stop.position[0] == 0.18
      && weld.path[0].normals[1][1] == -1.0 && weld.legSize == 0.005 && weld.passes[0].process.wireSpeed == 8.0
      && weld.passes[0].process.travelSpeed == 0.01 && weld.passes[0].process.startDwell == 0.2
      && weld.passes[0].process.craterDwell == 0.3 && weld.passes[0].process.burnback == 0.1,
      "weld mission round trip including both dwells");
    function withWeld(w:SceneArtifactWeld, ?frame:String, ?metal:String, ?path:Array<SceneArtifactWeldSegment>,
        ?legSize:Float, ?passes:Array<SceneArtifactWeldPass>, ?trackingSensor:String):SceneArtifactWeld return {
          frame: frame ?? w.frame,
          metal: metal ?? w.metal,
          path: path ?? w.path,
          legSize: legSize ?? w.legSize,
          passes: passes ?? w.passes,
          trackingSensor: trackingSensor ?? w.trackingSensor
        };
    function withSeg(g:SceneArtifactWeldSegment, ?kind:String, ?faces:Array<SceneArtifactWeldFace>, ?joint:String,
        ?start:SceneArtifactTorchPose, ?stop:SceneArtifactTorchPose,
        ?normals:Array<Array<Float>>):SceneArtifactWeldSegment return {
          kind: kind ?? g.kind,
          seam: g.seam,
          faces: faces ?? g.faces,
          joint: joint ?? g.joint,
          start: start ?? g.start,
          stop: stop ?? g.stop,
          normals: normals ?? g.normals
        };
    function withPass(p:SceneArtifactWeldPass, ?offset:Array<Float>, ?interpassDwell:Float,
        ?process:SceneArtifactWeldProcess, ?weave:SceneArtifactWeldWeave):SceneArtifactWeldPass return {
          name: p.name,
          offset: offset ?? p.offset,
          interpassDwell: interpassDwell ?? p.interpassDwell,
          process: process ?? p.process,
          weave: weave ?? p.weave
        };
    function withProc(p:SceneArtifactWeldProcess, ?wireSpeed:Float, ?travelSpeed:Float, ?approach:Float,
        ?craterDwell:Float, ?burnback:Float):SceneArtifactWeldProcess return {
          wireSpeed: wireSpeed ?? p.wireSpeed,
          voltage: p.voltage,
          travelSpeed: travelSpeed ?? p.travelSpeed,
          approach: approach ?? p.approach,
          startDwell: p.startDwell,
          craterDwell: craterDwell ?? p.craterDwell,
          burnback: burnback ?? p.burnback
        };
    var tracked = withWeld(seam(), null, null, null, null, null, "torch/profiler");
    rejects(() -> SceneArtifact.encode(withData(baseData, null, null, null, false, null, null, null, false, null,
      false, [mission(tracked)])), "Tracked weld without its CAD laser sensor");
    var laserData = withData(baseData, null, null, null, false, null, null, null, false, null, false, null, false,
      null, false, [{
        kind: "laser",
        id: "torch/profiler",
        mount: {occurrence: "torch", connector: "tcp"},
        updateRate: 50.0,
        laser: {
          width: 256,
          height: 64,
          fovY: 0.4,
          nearMeters: 0.02,
          farMeters: 0.25,
          sheetNormal: [0.0, 0.0, 1.0],
          sheetOffsetMeters: 0.0,
          transverseAxis: [0.0, -1.0, 0.0],
          maxSurfaceStepMeters: 0.01,
          deliveryLatencySeconds: 0.02
        }
      }]);
    var trackedMissions = SceneArtifact.decode(SceneArtifact.encode(withData(laserData, null, null, null, false, null,
      null, null, false, null, false, [mission(tracked)]))).missions;
    var trackedBack = trackedMissions == null ? null : trackedMissions[0];
    if (trackedBack == null) throw "Tracked mission was lost";
    var restoredTracked:materia.project.SceneArtifact.SceneArtifactWeld = trackedBack.steps[0].weld
      ?? throw new Exception("Missing tracked weld");
    check(restoredTracked.trackingSensor == "torch/profiler", "Tracked weld keeps its CAD sensor binding");
    rejects(() -> SceneArtifact.encode(withData(laserData, null, null, null, false, null, null, null, false, null,
      false, [mission(withWeld(tracked, null, null, null, null, null, "missing"))])),
      "Tracked weld bound to an unknown sensor");
    var stowMissions = SceneArtifact.decode(SceneArtifact.encode(withData(baseData, null, null, null, false, null,
      null, null, false, null, false, [{steps: [{kind: "weld", weld: seam()}, {kind: "stow"}]}]))).missions;
    var stowBack = stowMissions == null ? null : stowMissions[0];
    check(stowBack != null && stowBack.steps.length == 2 && stowBack.steps[1].kind == "stow",
      "welding stow mission round trip");
    // A chained seam is one weld of several segments, each with its own faces.
    var chain = withWeld(seam(), null, null, [line(), second()]);
    var chainMissions = SceneArtifact.decode(SceneArtifact.encode(withData(baseData, null, null, null, false, null,
      null, null, false, null, false, [mission(chain)]))).missions;
    var chainBack = chainMissions == null ? null : chainMissions[0];
    if (chainBack == null) throw "chained weld round trip lost the mission";
    var chained:materia.project.SceneArtifact.SceneArtifactWeld = chainBack.steps[0].weld
      ?? throw new Exception("Missing chained weld");
    check(chained.path.length == 2 && chained.path[1].normals[1][0] == -1.0 && chained.path[1].stop.position[1] == 0.06,
      "a chained weld keeps its segments");
    // A weld without a path is rejected.
    var legacy =
      '{"seam":"plate:f3|upright:f7","joint":"fillet","metal":"plate","start":{"position":[0,0,0.01],"rotation":[0.96593,0,0,-0.25882]},'
      + '"stop":{"position":[0.18,0,0.01],"rotation":[0.96593,0,0,-0.25882]},"normals":[[0,0,1],[0,-1,0]],"legSize":0.005,'
      + '"process":{"wireSpeed":8,"voltage":24,"travelSpeed":0.01,"approach":0.05,"startDwell":0.2,"craterDwell":0.3,"burnback":0.1}}';
    rejects(() -> {
      std.wire.JsonWire
        .decode<materia.project.SceneArtifact.SceneArtifactMission>('{"version":1,"value":[["1:steps",[{"version":1,"value":[["1:kind","weld"],["7:weld",'
        + legacy + ']]}]]]}')
        .unwrap();
    }, "a weld without a path");
    var bw = seam(), bg = bw.path[0], bp = bw.passes[0], bpr = bp.process;
    function bad(candidateWeld:SceneArtifactWeld, message:String):Void
      rejects(() -> SceneArtifact.encode(withData(baseData, null, null, null, false, null, null, null, false, null,
        false, [mission(candidateWeld)])), message);
    bad(withWeld(bw, null, null, [withSeg(bg, null, [{member: "plate", face: "f3"}])]),
      "weld of a seam with one face");
    bad(withWeld(bw, null, null, [withSeg(bg, null, [{member: "ghost", face: bg.faces[0].face}, bg.faces[1]])]),
      "weld of a seam on an occurrence the assembly lacks");
    bad(withWeld(bw, null, null, [withSeg(bg, null, null, "butt")]), "weld of a joint that is not deposited");
    bad(withWeld(bw, null, null, [withSeg(bg, "arc")]), "weld of a segment that is not a line");
    bad(withWeld(bw, null, "ghost"), "weld metal on an occurrence the assembly lacks");
    bad(withWeld(bw, "ghost"), "weld placed by an occurrence the assembly lacks");
    bad(withWeld(bw, null, null, []), "weld of no path");
    bad(withWeld(bw, null, null, [withSeg(bg, null, null, null, null,
      {position: [0.0, 0.0, 0.01], rotation: bg.stop.rotation})]), "weld of a seam with no length");
    bad(withWeld(bw, null, null, [withSeg(bg, null, null, null,
      {position: bg.start.position, rotation: [0.0, 0.0, 0.0, 2.0]})]),
      "weld whose rotation is not a unit quaternion");
    bad(withWeld(bw, null, null, [withSeg(bg, null, null, null, null, null, [[0.0, 0.0, 1.0]])]),
      "weld with one face normal");
    bad(withWeld(bw, null, null, [withSeg(bg, null, null, null, null, null, [[0.0, 0.0, 2.0], bg.normals[1]])]),
      "weld with a face normal that is not a unit vector");
    bad(withWeld(bw, null, null, [withSeg(bg, null, null, null, null, null, [[0.0, 0.0, 1.0], [0.0, 0.0, -1.0]])]),
      "weld between parallel faces");
    bad(withWeld(bw, null, null, [withSeg(bg, null, null, null, null, null, [[0.0, 0.0, 1.0], [0.0, 0.0, 1.0]])]),
      "weld between the same face twice");
    bad(withWeld(bw, null, null, [withSeg(bg, null, null, null,
      {position: bg.start.position, rotation: [0.0, 0.0, 0.0, 1.0]},
      {position: bg.stop.position, rotation: [0.0, 0.0, 0.0, 1.0]})]), "weld whose wire points out of the corner");
    bad(withWeld(bw, null, null, [
      line(),
      segment("plate:f3|plate:f9",
        [{member: "plate", face: "f3"}, {member: "plate", face: "f9"}],
        [0.5, 0.0, 0.01],
        [0.5, 0.06, 0.01],
        [[0.0, 0.0, 1.0], [-1.0, 0.0, 0.0]],
        intoX)
    ]), "a path whose segments do not join");
    bad(withWeld(bw, null, null, null, 0.0), "weld with no leg");
    bad(withWeld(bw, null, null, null, null, []), "weld with no passes");
    bad(withWeld(bw, null, null, null, null, [withPass(bp, [0.0])]), "pass with one face offset");
    bad(withWeld(bw, null, null, null, null, [withPass(bp, [-0.001, 0.0])]), "pass inside a face");
    bad(withWeld(bw, null, null, null, null, [withPass(bp, null, Math.NaN)]), "nonfinite interpass dwell");
    bad(withWeld(bw, null, null, null, null, [withPass(bp, null, null, null,
      {pattern: "unknown", amplitude: 0.001, cyclesPerMetre: 100, edgeDwell: 0.05})]), "unknown weave pattern");
    bad(withWeld(bw, null, null, null, null, [withPass(bp, null, null, null,
      {pattern: "sine", amplitude: 0.001, cyclesPerMetre: 100, edgeDwell: 1.0})]),
      "edge dwells consume the weave period");
    var multipass = withWeld(bw, null, null, null, null, bw.passes.concat([{
      name: "cap",
      offset: [0.002, 0.003],
      interpassDwell: 0.5,
      process: bp.process,
      weave: {pattern: "triangle", amplitude: 0.001, cyclesPerMetre: 100, edgeDwell: 0.05}
    }]));
    var passesMissions = SceneArtifact.decode(SceneArtifact.encode(withData(baseData, null, null, null, false, null,
      null, null, false, null, false, [mission(multipass)]))).missions;
    var passesBack = passesMissions == null ? null : passesMissions[0];
    if (passesBack == null || passesBack.steps[0].weld == null) throw "multi-pass weld lost";
    var restored:materia.project.SceneArtifact.SceneArtifactWeld = passesBack.steps[0].weld
      ?? throw new Exception("Missing restored weld");
    var cap = restored.passes[1];
    check(restored.passes.length == 2 && cap.name == "cap" && cap.offset[1] == 0.003 && cap.interpassDwell == 0.5
      && cap.weave != null && cap.weave.pattern == "triangle" && cap.weave.cyclesPerMetre == 100,
      "pass schedule round trip");

    bad(withWeld(bw, null, null, null, null, [withPass(bp, null, null, withProc(bpr, 0.0))]),
      "weld with no wire speed");
    bad(withWeld(bw, null, null, null, null, [withPass(bp, null, null, withProc(bpr, 25.0))]),
      "weld that asks the feeder for more wire than it can feed");
    bad(withWeld(bw, null, null, null, null, [withPass(bp, null, null, withProc(bpr, null, Math.NaN))]),
      "weld that travels at no number");
    bad(withWeld(bw, null, null, null, null, [withPass(bp, null, null, withProc(bpr, null, null, 0.0))]),
      "weld with no approach");
    bad(withWeld(bw, null, null, null, null, [withPass(bp, null, null, withProc(bpr, null, null, null, -1.0))]),
      "weld with a negative crater dwell");
    bad(withWeld(bw, null, null, null, null, [withPass(bp, null, null, withProc(bpr, null, null, null, null, 0.0))]),
      "weld with no burnback");
    // The robot's arm carries one tool: a mission cannot both pick and weld.
    rejects(() -> SceneArtifact.encode(withData(baseData, null, null, null, false, null, null, null, false, null,
      false, [{steps: [{kind: "weld", weld: seam()}, {kind: "pick", at: {occurrence: "plate", connector: "tcp"}}]}],
      false, [
        torch(),
        {
          kind: "suction",
          members: ["upright"],
          suction: SuctionModels.standard(),
          contact: {occurrence: "upright", connector: "tcp"},
          suctionContacts: [{occurrence: "upright", connector: "tcp"}],
          channel: "cup.enable"
        }
      ])), "a mission that picks and welds");
    rejects(() -> SceneArtifact.encode(withData(baseData, null, null, null, false, null, null, null, false, null,
      false, [mission(seam())], false, null, true)), "weld mission without a torch");
  }

  /** A machining job travels with its machine and names only what the scene has. */
  static function machining():Void {
    var vertices = Bytes.alloc(96), normals = Bytes.alloc(96), indices = Bytes.alloc(48);
    vertices.setDouble(24, 1);
    vertices.setDouble(56, 1);
    vertices.setDouble(88, 1);
    var corners = [0, 2, 1, 0, 1, 3, 0, 3, 2, 1, 2, 3];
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
    var frame = AssemblyFrames.identity();
    function slide(id:String, parent:String, child:String):materia.assembly.AssemblyDefinition.KinematicJoint return {
      id: id,
      type: AssemblyJointType.Prismatic,
      role: AssemblyJointRole.Tree,
      parent: parent,
      parentConnector: "pin",
      child: child,
      childConnector: "pin",
      axis: new AssemblyVector(0.0, 0.0, 1.0),
      limits: {lower: -1.0, upper: 1.0, velocity: null, effort: null},
      defaultValue: 0.0
    };
    var machine:AssemblyDefinition = {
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
    var job:materia.project.SceneArtifact.SceneArtifactMachining = {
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
    var data:materia.project.SceneArtifact.SceneArtifactData = {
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
    var restored = SceneArtifact.decode(SceneArtifact.encode(data)).machining;
    if (restored == null) throw "machining job round trip lost the job";
    var restoredSacrificial = restored.sacrificial;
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
    var wiring = restored.controller;
    check(wiring != null && wiring.stepTickHz == 40000, "machining controller round trip");
    check(materia.project.CanonicalJson.write(restored.controller).indexOf("microsteps") < 0,
      "machining jobs do not save driver microstepping");
    rejects(() -> SceneArtifact.encode(jobScene(withJob(job, null, false, null, null, null, null, null, false,
      {stepTickHz: 0}))), "machining controller with no step rate");
    var bare = SceneArtifact.decode(SceneArtifact.encode(jobScene(withJob(job, null, false, null, null, null, null,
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
    var workOffsets = [{number: 55, offset: [0.2, 0.3, 0.4]}];
    var machiningTargets:Array<SceneArtifactMachiningTarget> = [{
      id: "door-1",
      part: "finished",
      stock: "bed",
      position: [0.1, 0.2, 0.0],
      angle: 1.5707963267948966
    }];
    var sheetJob = withJob(job, null, false, null, null, null, null, null, true, null, false, null, workOffsets,
      0.001, machiningTargets);
    var sheet:materia.project.SceneArtifact.SceneArtifactMachining =
      SceneArtifact.decode(SceneArtifact.encode(jobScene(sheetJob))).machining
      ?? throw new Exception("Missing sheet machining");
    var sheetOffsets = sheet.workOffsets;
    var sheetTargets = sheet.targets;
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
    var program = Bytes.alloc(20000000);
    for (i in 0...program.length) program.set(i, i % 10 == 9 ? 10 : 32);
    var sha = materia.project.SceneArtifactProgram.digest(program);
    var sidecarJob = withJob(sheetJob, null, true, null, null, null, null, null, false, null, false, null, null,
      0.0005, null, "programs/cabinet.nc", sha);
    var packet = SceneArtifact.encode(jobScene(sidecarJob));
    check(packet.length < 100000, "large program is outside the metadata section");
    sheet = SceneArtifact.decode(packet).machining ?? throw new Exception("Missing sidecar machining");
    check(materia.project.SceneArtifactProgram.resolve(sheet, p -> program).length == 20000000,
      "20 MB program loads by checked sidecar");
    rejects(() -> materia.project.SceneArtifactProgram.resolve(sheet, p -> Bytes.ofString("changed")),
      "changed program digest");
    rejects(() -> materia.project.SceneArtifactProgram.resolve(sheet), "missing program reader");
    rejects(() -> SceneArtifact.encode(jobScene(withJob(sidecarJob, null, false, null, null, null, null, null, false,
      null, false, null, null, null, null, "../cabinet.nc"))), "program path traversal");
    rejects(() -> SceneArtifact.encode(jobScene(withJob(sidecarJob, "M2"))), "ambiguous program source");
    rejects(() -> SceneArtifact.encode(jobScene(sheetJob, true)), "machining job without its machine");
  }


  /** A print job travels with its printer: its axes, extruder and heaters name only what the assembly has. */
  static function printing():Void {
    var vertices = Bytes.alloc(96), normals = Bytes.alloc(96), indices = Bytes.alloc(48);
    vertices.setDouble(24, 1);
    vertices.setDouble(56, 1);
    vertices.setDouble(88, 1);
    var corners = [0, 2, 1, 0, 1, 3, 0, 3, 2, 1, 2, 3];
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
    var frame = AssemblyFrames.identity();
    function joint(id:String,
        type:AssemblyJointType, parent:String, child:String):materia.assembly.AssemblyDefinition.KinematicJoint return {
          id: id,
          type: type,
          role: AssemblyJointRole.Tree,
          parent: parent,
          parentConnector: "pin",
          child: child,
          childConnector: "pin",
          axis: new AssemblyVector(0.0, 0.0, 1.0),
          limits: {lower: -1.0, upper: 1.0, velocity: null, effort: null},
          defaultValue: 0.0
        };
    var printer:AssemblyDefinition = {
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
      var made:materia.project.SceneArtifact.SceneArtifactHeater = {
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
    var job:materia.project.SceneArtifact.SceneArtifactPrinting = {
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
    var data:materia.project.SceneArtifact.SceneArtifactData = {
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
    var hotend = heater("hotend", 0, "sensor", "fan.part");
    var restored = SceneArtifact.decode(SceneArtifact.encode(data)).printing;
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
    var shaped = SceneArtifact.decode(SceneArtifact.encode(printScene(withPrint(job, null, null, null, null, null, [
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

  static function bodies():Void {
    var frame = AssemblyFrames.identity();
    function joint(id:String, type:AssemblyJointType,
        parent:String, child:String,
        ?role:AssemblyJointRole):materia.assembly.AssemblyDefinition.KinematicJoint return {
          id: id,
          type: type,
          role: role == null ? AssemblyJointRole.Tree : role,
          parent: parent,
          parentConnector: "pin",
          child: child,
          childConnector: "pin",
          axis: new AssemblyVector(0.0, 0.0, 1.0),
          limits: {lower: null, upper: null, velocity: null, effort: null},
          defaultValue: 0.0
        };
    var chain:AssemblyDefinition = {
      schemaVersion: AssemblyDefinitionCodec.VERSION,
      id: "chain",
      lengthUnit: "mm",
      definitions: [{
        id: "body",
        connectors: [{name: "pin", frame: frame}]
      }],
      occurrences: [for (id in [
        "tip",
        "base",
        "plate",
        "arm",
        "spare"
      ]) {
        id: id, definition: "body", initialPose: frame
      }],
      // Listed out of order on purpose: a body's root need not be its first occurrence.
      joints: [
        joint("tip-seat", AssemblyJointType.Fixed, "arm", "tip"),
        joint("plate-seat", AssemblyJointType.Fixed, "base", "plate"),
        joint("hinge", AssemblyJointType.Revolute, "plate", "arm"),
        joint("loop", AssemblyJointType.Revolute, "tip", "base", AssemblyJointRole.Closure)
      ]
    };
    var found = AssemblyBodies.of(chain);
    check(found.length == 3, "fixed joints merge occurrences into bodies");
    var byId = new Map<String, materia.assembly.AssemblyBodies.AssemblyBody>();
    for (body in found) byId.set(body.id, body);
    function named(id:String):materia.assembly.AssemblyBodies.AssemblyBody {
      var body = byId.get(id);
      if (body == null) throw 'missing body "$id"';
      return body;
    }
    check(named("base").occurrences.join(",") == "base,plate" && named("base").parent == null,
      "a body lists its root first and has no parent when nothing carries it");
    check(named("arm").occurrences.join(",") == "arm,tip" && named("arm").parent == "base"
      && named("arm").joint == "hinge" && named("arm").jointType == AssemblyJointType.Revolute,
      "a moving joint separates bodies and names the parent");
    check(named("spare").occurrences.join(",") == "spare" && named("spare").parent == null,
      "an unjoined occurrence is a body of its own");
    check(found[0].id == "arm", "bodies follow the order their first occurrence appears");
    check(AssemblyBodies.displayName("upperArm") == "Upper arm", "camel case words");
    check(AssemblyBodies.displayName("joint1") == "Joint 1", "trailing digits");
    check(AssemblyBodies.displayName("joint12") == "Joint 12", "multi-digit numbers stay together");
    check(AssemblyBodies.displayName("tool/suctionCup") == "Tool › Suction cup", "path segments");
    check(AssemblyBodies.displayName("rack-frame_2") == "Rack frame 2", "separators");
    check(AssemblyBodies.displayName("ARM") == "Arm", "capitals in a row stay one word");
    var roleIds = ["machine/rightHanger1", "machine/railYLeft", "machine/enclosure-seat00-bolt2"];
    var roles = AssemblyBodies.occurrenceLabels(roleIds);
    check(roles.get(roleIds[0]) == "Right hanger 1", "role omits the occurrence path");
    check(roles.get(roleIds[1]) == "Rail Y left", "role splits axis words");
    check(roles.get(roleIds[2]) == "Enclosure seat 00 bolt 2", "role retains local indices");
    check(AssemblyBodies.displayName("XYZDrive") == "Xyz drive", "acronym before a word");
    check(AssemblyBodies.displayName("rail--z_left") == "Rail Z left", "axis words and repeated separators");
    var duplicates = AssemblyBodies.occurrenceLabels(["left/bolt", "right/bolt"]);
    check(duplicates.get("left/bolt") == "Bolt (1)" && duplicates.get("right/bolt") == "Bolt (2)",
      "duplicate sibling roles use short suffixes");
    var normalized = AssemblyBodies.occurrenceLabels(["group/rail-left", "group/railLeft"]);
    check(normalized.get("group/rail-left") == "Rail left (1)"
      && normalized.get("group/railLeft") == "Rail left (2)", "normalized sibling spellings remain distinct");
    var reordered = AssemblyBodies.occurrenceLabels(["right/bolt", "left/bolt"]);
    check(duplicates.get("left/bolt") == reordered.get("left/bolt"), "suffixes do not depend on traversal order");
  }

  static function main():Void {
    PresentationTests.run();
    assertions += LaunchPathsTests.run();
    assertions += DrawingProjectionTests.run();
    assertions += CanonicalJsonTests.run(sceneData());
    assertions += CommandTests.run(sceneData());
    SceneScrewTests.run();
    SceneScrewFeederTests.run();
    SceneBlowFeedTests.run();
    near(LengthUnit.metresPerUnit("mm"), 0.001, "millimetres");
    near(LengthUnit.metresPerUnit("in"), 0.0254, "inches");
    check(LengthUnit.fromScale(0.01) == "cm", "scale to centimetres");
    rejects(() -> LengthUnit.metresPerUnit("feet"), "unsupported unit");
    assembly();
    hydraulic();
    homingDependencies();
    frames();
    sourceLinks();
    scene();
    screwEntrySearchProfile();
    machineMetadata();
    machining();
    printing();
    assertions += SceneWireCuttingTests.run();
    mobileBase();
    toolChangerMission();
    perControllerPrograms();
    torchTool();
    bodies();
    check(MaterialLibrary.require("steel-c45").physical.density == 7850, "steel density");
    check(MaterialLibrary.fromSpec("steel C45") == "steel-c45", "material lookup");
    check(MaterialLibrary.require("steel-c45").physical.conductive == true
      && !MaterialLibrary.isInsulator(MaterialLibrary.require("steel-c45")), "steel conducts");
    check(MaterialLibrary.require("copper").physical.density == 8960
      && MaterialLibrary.require("copper").physical.conductive == true, "copper conducts");
    check(MaterialLibrary.require("neutral").physical.conductive == null
      && !MaterialLibrary.isInsulator(MaterialLibrary.require("neutral")),
      "unspecified material counts as conducting");
    for (id in ["phenolic", "ptfe", "eps", "xps", "rubber"]) {
      var mat = MaterialLibrary.require(id);
      check(mat.physical.conductive == false && MaterialLibrary.isInsulator(mat), '$id is an insulator');
    }
    check(MaterialLibrary.require("eps").physical.density == 20
      && MaterialLibrary.require("xps").physical.density == 35,
      "EPS and XPS nominal foam densities");
    check(MaterialLibrary.fromSpec("EPS") == "eps" && MaterialLibrary.fromSpec("XPS") == "xps"
      && MaterialLibrary.fromSpec("phenolic laminate") == "phenolic" && MaterialLibrary.fromSpec("PTFE") == "ptfe",
      "foam and insulator spec lookups");
    var foamEncoded = JsonWire.encode([MaterialLibrary.require("eps"), MaterialLibrary.require("copper")]);
    var foamDecoded:Array<MaterialDef> = switch JsonWire.decode<Array<MaterialDef>>(foamEncoded) {
      case Ok(value): value;
      case Err(error): throw new WireFailure(error);
    };
    check(foamDecoded.length == 2 && foamDecoded[0].physical.conductive == false
      && foamDecoded[1].physical.conductive == true, "material conductive flag survives typed wire round trip");
    // Verify typed Result<SceneArtifactData, SceneArtifactError> decode seams.
    var validBytes = SceneArtifact.encode(sceneData());
    switch SceneArtifact.tryDecode(validBytes) {
      case Ok(decoded): check(decoded.parts.length == 1, "tryDecode returns Ok for valid v52 artifact");
      case Err(error): check(false, 'tryDecode failed on valid artifact: $error');
    }
    switch SceneArtifact.tryDecodeView(validBytes) {
      case Ok(decoded): check(decoded.parts.length == 1, "tryDecodeView returns Ok for valid v52 artifact");
      case Err(error): check(false, 'tryDecodeView failed on valid artifact: $error');
    }
    switch SceneArtifact.tryDecode(std.bytes.Bytes.ofString("BAD!")) {
      case Err(InvalidHeader(_)): check(true, "tryDecode reports InvalidHeader on bad magic");
      case other: check(false, 'expected InvalidHeader, got $other');
    }
    var badVersion = std.bytes.Bytes.alloc(validBytes.length);
    badVersion.blit(0, validBytes, 0, validBytes.length);
    badVersion.setInt32(4, SceneArtifact.VERSION - 1);
    switch SceneArtifact.tryDecode(badVersion) {
      case Err(UnsupportedVersion(found, expected)):
        check(found == SceneArtifact.VERSION - 1 && expected == SceneArtifact.VERSION,
          "tryDecode reports UnsupportedVersion with found and expected");
      case other: check(false, 'expected UnsupportedVersion, got $other');
    }
    var truncated = std.bytes.Bytes.alloc(12);
    truncated.blit(0, validBytes, 0, 12);
    switch SceneArtifact.tryDecode(truncated) {
      case Err(InvalidHeader(_) | MalformedData(_)):
        check(true, "tryDecode rejects truncated artifact without throwing");
      case other: check(false, 'expected truncation error, got $other');
    }
    // Home switch limitOnceReferenced validation, codec round trip, and flattening.
    var switchFrame = AssemblyFrames.identity();
    var switchAssembly:AssemblyDefinition = {
      schemaVersion: AssemblyDefinitionCodec.VERSION,
      id: "home-limit-test",
      lengthUnit: "mm",
      definitions: [{id: "part", connectors: [{name: "a", frame: switchFrame}, {name: "b", frame: switchFrame}]}],
      occurrences: [
        {id: "base", definition: "part", initialPose: switchFrame},
        {id: "carriage", definition: "part", initialPose: switchFrame}
      ],
      joints: [{
        id: "x",
        type: Prismatic,
        role: Tree,
        parent: "base",
        child: "carriage",
        parentConnector: "a",
        childConnector: "a",
        axis: new AssemblyVector(1, 0, 0),
        limits: {lower: 0, upper: 100, velocity: null, effort: null},
        defaultValue: 0
      }],
      switches: [{
        id: "x-home",
        joint: "x",
        part: "base",
        connector: "b",
        trigger: "carriage",
        triggerConnector: "b",
        role: "home",
        side: -1,
        trip: 0.0,
        hysteresis: 0.5,
        repeatability: 0.05,
        seed: 7,
        limitOnceReferenced: true
      }]
    };
    var decodedSwitchAssembly = AssemblyDefinitionCodec.decode(AssemblyDefinitionCodec.encode(switchAssembly));
    var decodedSwitches = decodedSwitchAssembly.switches;
    check(decodedSwitches != null && decodedSwitches.length == 1 && decodedSwitches[0].limitOnceReferenced == true,
      "limitOnceReferenced survives AssemblyDefinitionCodec round trip");
    var flatSwitchAssembly = AssemblyDefinitionFlattener.flatten(decodedSwitchAssembly);
    var flatSwitches = flatSwitchAssembly.switches;
    check(flatSwitches != null && flatSwitches.length == 1 && flatSwitches[0].limitOnceReferenced == true,
      "limitOnceReferenced survives AssemblyDefinitionFlattener");
    var badSwitchAssembly = AssemblyDefinitionCodec.decode(AssemblyDefinitionCodec.encode(switchAssembly));
    var badSwitches = badSwitchAssembly.switches;
    if (badSwitches != null) {
      var sw0 = badSwitches[0];
      badSwitchAssembly = withDef(badSwitchAssembly, null, null, null, null, null, null, null, null, null, null,
        false, [{
          id: sw0.id,
          joint: sw0.joint,
          part: sw0.part,
          connector: sw0.connector,
          trigger: sw0.trigger,
          triggerConnector: sw0.triggerConnector,
          role: "limit",
          side: sw0.side,
          trip: sw0.trip,
          hysteresis: sw0.hysteresis,
          repeatability: sw0.repeatability,
          seed: sw0.seed,
          driveJoint: sw0.driveJoint,
          homeAfter: sw0.homeAfter,
          limitOnceReferenced: sw0.limitOnceReferenced
        }]);
    }
    rejects(() -> AssemblyDefinitionCodec.validate(badSwitchAssembly),
      "non-home switch cannot declare limitOnceReferenced");
    rejects(() -> MaterialLibrary.require("unknown"), "unknown material");
    var custom:MaterialDef = {
      id: "custom-bronze",
      name: "Custom bronze",
      visual: {baseColor: [0.5, 0.3, 0.2], metallic: 0.7, roughness: 0.4},
      physical: {density: 8700.0, spec: "custom bronze", friction: 0.35}
    };
    function withCustom(?machining:materia.project.MaterialDef.MaterialMachining,
        ?mechanical:materia.project.MaterialDef.MaterialMechanical,
        ?sheet:materia.project.MaterialDef.MaterialSheet):MaterialDef return {
          id: custom.id,
          name: custom.name,
          visual: custom.visual,
          physical: custom.physical,
          machining: machining,
          mechanical: mechanical,
          sheet: sheet
        };
    MaterialLibrary.validateCustom([custom]);
    check(true, "valid custom material");
    rejects(() -> MaterialLibrary.validateCustom([custom, custom]), "duplicate custom material");
    var machined = MaterialLibrary.require("aluminium").machining;
    check(machined != null && machined.specificCuttingForce == 800, "6061 carries its assumed specific cutting force");
    rejects(() -> MaterialLibrary.validateCustom([withCustom({specificCuttingForce: -1})]),
      "negative specific cutting force");
    var sheetGrades = MaterialLibrary.sheetMaterials();
    check(sheetGrades.length == 2, "specific sheet grades have development defaults");
    check(MaterialLibrary.require("painted").mechanical == null, "visual steel does not infer a structural grade");
    var steel = MaterialLibrary.require("mild-steel");
    MaterialLibrary.validateSheetProperties(steel);
    var mechanical = steel.mechanical;
    if (mechanical == null) throw "missing steel properties";
    near(mechanical.uts, 400, "plan material A UTS in MPa");
    near(mechanical.youngs, 205000, "plan material A modulus in MPa");
    var aluminium = MaterialLibrary.require("aluminium-5052-h32");
    var aluminiumMechanical = aluminium.mechanical;
    if (aluminiumMechanical == null) throw "missing aluminium properties";
    near(aluminiumMechanical.yield, 193, "plan material B yield in MPa");
    var encoded = JsonWire.encode(sheetGrades);
    var decoded:Array<MaterialDef> = switch JsonWire.decode<Array<MaterialDef>>(encoded) {
      case Ok(value): value;
      case Err(error): throw new WireFailure(error);
    };
    check(decoded.length == 2, "typed material array round trip");
    var decodedSheet = decoded[0].sheet;
    if (decodedSheet == null) throw "missing decoded sheet defaults";
    near(decodedSheet.kFactorTable[1].k, 0.38, "typed sheet defaults round trip");
    check(decodedSheet.grain, "rolling-direction requirement round trip");
    rejectsSheet(() -> MaterialLibrary.validateCustom([withCustom(null, {uts: 200, yield: 300, youngs: 70000})]),
      "sheet.invalid-mechanical-data");
    rejectsSheet(() -> MaterialLibrary.validateCustom([withCustom(null, null, {
      kFactorTable: [{ratio: 1, k: 0.4}, {ratio: 1, k: 0.4}],
      defaultRadiusRatio: 1,
      minRadiusRatio: 0.5,
      grain: false
    })]), "sheet.invalid-k-table");
    rejectsSheet(() -> MaterialLibrary.validateCustom([withCustom(null, null, {
      kFactorTable: [{ratio: 0, k: 0.6}],
      defaultRadiusRatio: 1,
      minRadiusRatio: 0.5,
      grain: false
    })]), "sheet.invalid-k-table");
    rejects(() -> MaterialLibrary.validateCustom([withCustom(null, null, {
      kFactorTable: [{ratio: 0, k: 0.4}],
      defaultRadiusRatio: 1,
      minRadiusRatio: 2,
      grain: false
    })]), "default radius below minimum rejected");
    check(Appearances.same(Appearances.neutral(), null), "default appearance");
    check(Appearances.preset("rubber") != null, "appearance preset");
    HardwareWireTests.run();
    AssemblyHxdTests.run();
    AssemblyDefinitionCodecResultTests.run();
    println('ProjectKit tests passed ($assertions assertions)');
  }
}
