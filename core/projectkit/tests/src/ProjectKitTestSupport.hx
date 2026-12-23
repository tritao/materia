import materia.assembly.AssemblyDefinition;
import materia.assembly.AssemblyDefinition.AssemblyCylinderDrive;
import materia.assembly.AssemblyDefinition.AssemblyJointRole;
import materia.assembly.AssemblyDefinition.AssemblyJointType;
import materia.assembly.AssemblyDefinition.AssemblyStateRecord;
import materia.assembly.AssemblyDefinitionCodec;
import materia.assembly.AssemblyFrames;
import materia.assembly.AssemblyJointStop;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.project.Appearance.Appearances;
import materia.project.CabinetKind;
import materia.project.MaterialDef;
import materia.project.SceneArtifact;
import materialkit.sheetmetal.SheetDiagnosis;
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

  public static function rejects(action:Void->Void, message:String):Void {
    var threw = false;
    try action() catch (_:Exception) threw = true;
    check(threw, message);
  }

  public static function rejectsSheet(action:Void->Void, code:String):Void {
    try {
      action();
    } catch (failure:SheetDiagnosis) {
      check(failure.code == code, "shared named sheet-material diagnosis");
      return;
    }
    throw 'Expected sheet material diagnosis $code';
  }

  /** The message of the error `action` throws, or empty when it does not throw. */
  public static function refusal(action:Void->Void):String {
    try action() catch (error:Exception) return '$error';
    return "";
  }

  public static function withData(d:SceneArtifactData,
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

  public static function withDef(d:AssemblyDefinition, ?schemaVersion:Int, ?id:String, ?lengthUnit:String,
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

  public static function withJoint(j:KinematicJoint, ?id:String, ?type:AssemblyJointType, ?role:AssemblyJointRole,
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

  public static function withLimits(l:AssemblyJointLimits, ?lower:Null<Float>, ?upper:Null<Float>,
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

  public static function withMotion(m:SceneArtifactMachineMotion, ?program:Null<SceneArtifactAxisProgram>,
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

  public static function withFrame(f:materia.assembly.AssemblyRecord.AssemblyFrame, ?x:Float, ?y:Float, ?z:Float,
      ?qw:Float):materia.assembly.AssemblyRecord.AssemblyFrame return new AssemblyFrame(x ?? f.x, y ?? f.y, z ?? f.z,
    f.qx, f.qy, f.qz, qw ?? f.qw);

  public static function definition():AssemblyDefinition {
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

  public static function sceneData():materia.project.SceneArtifact.SceneArtifactData {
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
}
