import materia.assembly.AssemblyDefinition;
import materia.assembly.AssemblyDefinition.AssemblyCylinderDrive;
import materia.assembly.AssemblyDefinition.AssemblyJointRole;
import materia.assembly.AssemblyDefinition.AssemblyJointType;
import materia.assembly.AssemblyDefinition.AssemblyStateRecord;
import materia.assembly.AssemblyDefinitionCodec;
import materia.assembly.AssemblyFrames;
import materia.assembly.AssemblyJointStop;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.material.sheetmetal.SheetDiagnosis;
import materia.project.Appearance.Appearances;
import materia.project.CabinetKind;
import materia.project.SceneArtifact;
import std.bytes.Bytes;

/** Checks, record-editing helpers and fixtures shared by the ProjectKit suites. */
class ProjectKitTestSupport {
  public static var assertions = 0;

  public static function check(value:Bool, message:String):Void {
    assertions++;
    if (!value) throw message;
  }

  public static function near(actual:Float, expected:Float,
      message:String):Void check(Math.abs(actual - expected) < 1e-8,
    message);

  public static function rejects(action:() -> Void, message:String):Void {
    var threw = false;
    try action() catch (_:Exception) threw = true;
    check(threw, message);
  }

  public static function rejectsSheet(action:() -> Void, code:String):Void {
    try {
      action();
    } catch (failure:SheetDiagnosis) {
      check(failure.code == code, "shared named sheet-material diagnosis");
      return;
    }
    throw 'Expected sheet material diagnosis $code';
  }

  /** The message of the error `action` throws, or empty when it does not throw. */
  public static function refusal(action:() -> Void):String {
    try action() catch (error:Exception) return '$error';
    return "";
  }

  public static function withData(d:SceneArtifactData, patch:SceneDataPatch):SceneArtifactData return {
    sheets: patch.sheets ?? d.sheets,
    lengthUnit: d.lengthUnit,
    metresPerUnit: d.metresPerUnit,
    parts: patch.parts ?? d.parts,
    assemblyDefinition: patch.clearDef == true ? null : (patch.assemblyDefinition ?? d.assemblyDefinition),
    assemblyState: patch.assemblyState ?? d.assemblyState,
    presentation: patch.presentation ?? d.presentation,
    recipeDocument: d.recipeDocument,
    recipeDiagnostics: d.recipeDiagnostics,
    machining: patch.clearMachining == true ? null : (patch.machining ?? d.machining),
    mobileBase: patch.clearBase == true ? null : (patch.mobileBase ?? d.mobileBase),
    missions: patch.clearMissions == true ? null : (patch.missions ?? d.missions),
    robotTools: patch.clearTools == true ? null : (patch.robotTools ?? d.robotTools),
    robotSensors: patch.clearSensors == true ? null : (patch.robotSensors ?? d.robotSensors),
    machineMotion: patch.machineMotion ?? d.machineMotion,
    controllers: patch.clearControllers == true ? null : (patch.controllers ?? d.controllers),
    signals: patch.clearSignals == true ? null : (patch.signals ?? d.signals),
    project: patch.clearProject == true ? null : (patch.project ?? d.project),
    printing: patch.printing ?? d.printing,
    wireCutting: d.wireCutting
  };

  public static function withPart(p:SceneArtifactPart, ?id:String, ?faceRanges:Array<SceneArtifactFaceRange>,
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

  public static function withDef(d:AssemblyDefinition, patch:AssemblyDefPatch):AssemblyDefinition return {
    schemaVersion: patch.schemaVersion ?? d.schemaVersion,
    id: patch.id ?? d.id,
    lengthUnit: patch.lengthUnit ?? d.lengthUnit,
    definitions: patch.definitions ?? d.definitions,
    occurrences: patch.occurrences ?? d.occurrences,
    joints: patch.joints ?? d.joints,
    couplings: patch.couplings ?? d.couplings,
    assemblies: patch.assemblies ?? d.assemblies,
    exposedConnectors: d.exposedConnectors,
    mates: d.mates,
    actuators: patch.actuators ?? d.actuators,
    encoders: d.encoders,
    elasticNetworks: d.elasticNetworks,
    sensors: patch.clearSensors == true ? null : (patch.sensors ?? d.sensors),
    switches: patch.switches ?? d.switches
  };

  public static function withJoint(j:KinematicJoint, patch:JointPatch):KinematicJoint return {
    id: patch.id ?? j.id,
    type: patch.type ?? j.type,
    role: patch.role ?? j.role,
    parent: j.parent,
    parentConnector: j.parentConnector,
    child: patch.child ?? j.child,
    childConnector: j.childConnector,
    axis: patch.axis ?? j.axis,
    limits: patch.limits ?? j.limits,
    defaultValue: j.defaultValue,
    driven: patch.driven ?? j.driven,
    passive: patch.passive ?? j.passive,
    closureTolerance: j.closureTolerance,
    stop: patch.stop ?? j.stop,
    biasForce: j.biasForce,
    includePath: j.includePath
  };

  public static function withLimits(l:AssemblyJointLimits, ?lower:Float, ?upper:Float,
      clearUpper:Bool = false,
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

  public static function withOcc(o:AssemblyComponentOccurrence, ?id:String,
      ?visible:Bool):AssemblyComponentOccurrence return {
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

  public static function withMotion(m:SceneArtifactMachineMotion,
      patch:MachineMotionPatch):SceneArtifactMachineMotion return {
        belts: m.belts,
        program: patch.clearProgram == true ? null : (patch.program ?? m.program),
        virtualDevice: patch.virtualDevice ?? m.virtualDevice,
        contacts: patch.contacts ?? m.contacts,
        digitalProgram: patch.clearDigital == true ? null : (patch.digitalProgram ?? m.digitalProgram),
        pressBrake: patch.pressBrake ?? m.pressBrake,
        hobbing: m.hobbing,
        enclosureGuard: m.enclosureGuard,
        cableChains: m.cableChains,
        printedPatterns: m.printedPatterns
      };

  public static function withFrame(f:AssemblyFrame, ?x:Float, ?y:Float, ?z:Float,
      ?qw:Float):AssemblyFrame return AssemblyFrame(x ?? f.x, y ?? f.y, z ?? f.z,
    f.qx, f.qy, f.qz, qw ?? f.qw);

  public static function definition():AssemblyDefinition {
    final frame = AssemblyFrames.identity();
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
        axis: AssemblyVector(0.0, 0.0, 1.0),
        limits: {lower: -1.0, upper: 1.0, velocity: null, effort: null},
        defaultValue: 0.0
      }]
    };
  }

  public static function sceneData():materia.project.SceneArtifact.SceneArtifactData {
    final vertices = Bytes.alloc(96);
    final normals = Bytes.alloc(96);
    final indices = Bytes.alloc(48);
    vertices.setDouble(24, 1);
    vertices.setDouble(56, 1);
    vertices.setDouble(88, 1);
    final corners = [0, 2, 1, 0, 1, 3, 0, 3, 2, 1, 2, 3];
    for (i in 0...corners.length) indices.setInt32(i * 4, corners[i]);
    final data:materia.project.SceneArtifact.SceneArtifactData = {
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
}

/** Optional field overrides for `ProjectKitTestSupport.withData`. */
typedef SceneDataPatch = {
  ?sheets:Array<materia.project.SceneArtifactSheet>,
  ?parts:Array<SceneArtifactPart>,
  ?assemblyDefinition:AssemblyDefinition,
  ?clearDef:Bool,
  ?assemblyState:AssemblyStateRecord,
  ?presentation:materia.presentation.AssemblyPresentation,
  ?machining:SceneArtifactMachining,
  ?clearMachining:Bool,
  ?mobileBase:SceneArtifactMobileBase,
  ?clearBase:Bool,
  ?missions:Array<SceneArtifactMission>,
  ?clearMissions:Bool,
  ?robotTools:Array<SceneArtifactRobotTool>,
  ?clearTools:Bool,
  ?robotSensors:Array<SceneArtifactRobotSensor>,
  ?clearSensors:Bool,
  ?machineMotion:SceneArtifactMachineMotion,
  ?controllers:Array<SceneArtifactCellController>,
  ?clearControllers:Bool,
  ?signals:Array<SceneArtifactCellSignal>,
  ?clearSignals:Bool,
  ?project:SceneArtifactProject,
  ?clearProject:Bool,
  ?printing:SceneArtifactPrinting
}

/** Optional field overrides for `ProjectKitTestSupport.withDef`. */
typedef AssemblyDefPatch = {
  ?schemaVersion:Int,
  ?id:String,
  ?lengthUnit:String,
  ?definitions:Array<AssemblyComponentDefinition>,
  ?occurrences:Array<AssemblyComponentOccurrence>,
  ?joints:Array<KinematicJoint>,
  ?couplings:Array<AssemblyJointCoupling>,
  ?assemblies:Array<AssemblySubdefinition>,
  ?actuators:Array<AssemblyActuator>,
  ?sensors:Array<AssemblySensor>,
  ?clearSensors:Bool,
  ?switches:Array<AssemblySwitch>
}

/** Optional field overrides for `ProjectKitTestSupport.withJoint`. */
typedef JointPatch = {
  ?id:String,
  ?type:AssemblyJointType,
  ?role:AssemblyJointRole,
  ?child:String,
  ?axis:AssemblyVector,
  ?limits:AssemblyJointLimits,
  ?driven:Bool,
  ?passive:Bool,
  ?stop:AssemblyJointStop
}

/** Optional field overrides for `ProjectKitTestSupport.withMotion`. */
typedef MachineMotionPatch = {
  ?program:SceneArtifactAxisProgram,
  ?clearProgram:Bool,
  ?virtualDevice:Bool,
  ?contacts:Array<SceneArtifactHullContact>,
  ?digitalProgram:SceneArtifactDigitalProgram,
  ?clearDigital:Bool,
  ?pressBrake:SceneArtifactPressBrake
}
