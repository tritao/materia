package materia.sim.runtime;

import materia.assembly.AssemblyDefinition;
import materia.assembly.AssemblyDefinition.AssemblyStateRecord;
import materia.assembly.AssemblyPhysical.AssemblyPhysicalData;
import materia.cad.modeling.AssemblyState;
import materia.component.extensions.DocumentKindContribution.AttachedDocumentRecord;
import materia.component.extensions.ExtensionCapability;
import materia.human.sim.WorkerSceneTargets.WorkerTargetBounds;
import materia.human.sim.WorkforceScene;
import materia.material.MaterialDef;
import materia.process.foam.WireCutJob;
import materia.process.session.SessionBuildContext;
import materia.process.session.SessionProvider;
import materia.process.session.SessionRuntimeGeometry;
import materia.project.RobotMotionTrack;
import materia.project.SceneArtifact.SceneArtifactCellController;
import materia.project.SceneArtifact.SceneArtifactCellSignal;
import materia.project.SceneArtifact.SceneArtifactMachineMotion;
import materia.project.SceneArtifact.SceneArtifactMission;
import materia.project.SceneArtifact.SceneArtifactMobileBase;
import materia.project.SceneArtifact.SceneArtifactRobotSensor;
import materia.project.SceneArtifact.SceneArtifactRobotTool;
import materia.project.SceneArtifactExtension;
import materia.project.scene.SceneObjectData;
import materia.robot.model.RobotModel;
import materia.robot.profile.RobotProfile;
import materia.scene.PerspectiveCamera.PerspectiveRay;
import materia.scene.SceneSnapshot;
import materia.scene.SceneView;
import materia.scene.Transform;
import materia.sim.runtime.RuntimePresentationSnapshot.SimulationPoseVisual;
import materia.spatial.ConvexHullVertices.CollisionHullResult;
import materia.toolpath.motion.CncJob;
import materia.toolpath.printing.ScenePrinting.SceneArtifactPrinting;

/** Pre-resolved robot configuration passed into a simulation rebuild. */
typedef PreparedRobotModel = {
  var id:String;
  var model:RobotModel;
  var profile:RobotProfile;
  var position:Array<Float>;
  var rotation:Array<Float>;
}

/** The robots configured beside the project's own assembly, and the document revision they were read at. */
interface SimulationRobotSource {
  public function robotModels():Array<PreparedRobotModel>;
  public function documentRevision():Int;
}

/** The scene a simulation is built from, images through its sensors and publishes runtime geometry to. */
interface SimulationSceneHost extends SessionRuntimeGeometry, WorkforceScene, WorkerTargetBounds {
  /** Changes only when simulation-consumed scene content changes. */
  public var environmentRevision:Int {
    get;
  }

  public function records():Array<SceneObjectData>;
  public function hasObject(id:String):Bool;
  public function objectRotation(id:String):Null<Array<Float>>;
  public function objectFlags(id:String):Null<{final dynamicBody:Bool, final collisionEnabled:Bool}>;
  public function isCadPart(id:String):Bool;
  /** Whether the object has a body to simulate: a CAD part only once it has a solid. */
  public function hasCollisionBody(id:String):Bool;
  /** Convex hull of CAD part `id`, in metres. */
  public function cadCollisionHull(id:String):CollisionHullResult;
  public function setWorkerVisualsVisible(visible:Bool):Void;

  public function prepareFrame(cosmeticThreads:Bool = true):Void;
  public function renderSnapshot():SceneSnapshot;
  /** A view of the scene through `viewProjection` with `poses` in place of the authored ones. */
  public function configurePosedView(view:SceneView, viewProjection:Transform,
      poses:Array<SimulationPoseVisual>):SceneView;
  /** A view of the scene as it physically is for a sensor, without any presentation highlights. */
  public function configureSensorView(view:SceneView, poses:Array<SimulationPoseVisual>):SceneView;
  public function pickRayWithView(view:SceneView, ray:PerspectiveRay, edgeAngularTolerance:Float = 0.0):String;
}

/** Runtime capability carrier exposing a `CncJob` to `SimulationProjectHost`. */
interface CncJobCarrier extends ExtensionCapability {
  public function cncJobValue():CncJob;
}

/** Runtime capability carrier exposing a `SceneArtifactPrinting` job to `SimulationProjectHost`. */
interface PrintJobCarrier extends ExtensionCapability {
  public function printJobValue():SceneArtifactPrinting;
}

/** Runtime capability carrier exposing a `WireCutJob` to `SimulationProjectHost`. */
interface WireCutJobCarrier extends ExtensionCapability {
  public function wireCutJobValue():WireCutJob;
}

/** The project a simulation runs: its assembly, machine data, jobs and process providers. */
interface SimulationProjectHost {
  public var projectAssemblyDefinition:Null<AssemblyDefinition> {
    get;
  }
  public var projectAssemblyState:Null<AssemblyStateRecord> {
    get;
  }
  public var projectPhysical:Null<AssemblyPhysicalData> {
    get;
  }
  public var customMaterials:Array<MaterialDef> {
    get;
  }
  public var robotMotions:Array<RobotMotionTrack> {
    get;
  }
  public var mobileBase:Null<SceneArtifactMobileBase> {
    get;
  }
  public var missions:Null<Array<SceneArtifactMission>> {
    get;
  }
  public var robotTools:Array<SceneArtifactRobotTool> {
    get;
  }
  public var robotSensors:Array<SceneArtifactRobotSensor> {
    get;
  }
  public var machineMotion:Null<SceneArtifactMachineMotion> {
    get;
  }
  public var controllers:Array<SceneArtifactCellController> {
    get;
  }
  public var artifactExtensions:Array<SceneArtifactExtension> {
    get;
  }
  public var signals:Array<SceneArtifactCellSignal> {
    get;
  }
  public var hobbingScenario:Null<String> {
    get;
    set;
  }
  public function attachedContributorRecords():Array<AttachedDocumentRecord>;

  public function simulationScene():SimulationSceneHost;
  public function assemblyUnitMetres():Float;
  public function assemblyFaceDescriptorsFor(definitionId:String):Null<String>;
  public function assemblyStateAt(definition:AssemblyDefinition, record:Null<AssemblyStateRecord>):AssemblyState;
  public function assemblySceneId(occurrenceId:String):String;
  /** Preview centre in assembly CAD units. */
  public function assemblyPreviewCenter(definitionId:String):Null<Array<Float>>;

  public function cncJob():Null<CncJob> {
    for (record in attachedContributorRecords()) {
      final carrier = record.payload as? CncJobCarrier;
      if (carrier != null) return carrier.cncJobValue();
    }
    return null;
  }

  public function printJob():Null<SceneArtifactPrinting> {
    for (record in attachedContributorRecords()) {
      final carrier = record.payload as? PrintJobCarrier;
      if (carrier != null) return carrier.printJobValue();
    }
    return null;
  }

  public function wireCutJob():Null<WireCutJob> {
    for (record in attachedContributorRecords()) {
      final carrier = record.payload as? WireCutJobCarrier;
      if (carrier != null) return carrier.wireCutJobValue();
    }
    return null;
  }

  /** The project as session members see it. */
  public function sessionBuildContext():SessionBuildContext return ProjectSessionBuildContext(this);
  /** The process providers active for this project. */
  public function sessionProviders():Array<SessionProvider>;
}
