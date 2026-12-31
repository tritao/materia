package materia.sim.runtime;

import materia.assembly.AssemblyDefinition;
import materia.assembly.AssemblyDefinition.AssemblyStateRecord;
import materia.assembly.AssemblyPhysical.AssemblyPhysicalData;
import materia.component.extensions.DocumentKindContribution.AttachedDocumentRecord;
import materia.material.MaterialDef;
import materia.process.session.SessionBuildContext;
import materia.process.session.SessionBuildContext.SessionAssemblyPlacement;
import materia.process.session.SessionBuildContext.SessionPlanarFace;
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
import materia.scene.PerspectiveCamera.PerspectiveRay;
import materia.scene.SceneSnapshot;
import materia.scene.SceneView;
import materia.scene.Transform;
import materia.spatial.ConvexHullVertices.CollisionHullResult;
import std.collections.ReadonlyArray;

/** The scene a simulation is built from, images through its sensors and publishes runtime geometry to. */
interface SimulationSceneHost extends SessionRuntimeGeometry {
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
  public function partCollisionBounds(id:String):Null<{center:Array<Float>, halfExtents:Array<Float>}>;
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
  /** Measured planar faces of a part definition, or null when none were saved. */
  public function assemblyPlanarFaces(definitionId:String):Null<Array<SessionPlanarFace>>;
  /** The assembly posed at `record`, or as designed without one. */
  public function assemblyPlacement(definition:AssemblyDefinition,
      record:Null<AssemblyStateRecord>):SessionAssemblyPlacement;
  public function assemblySceneId(occurrenceId:String):String;
  /** Preview centre in assembly CAD units. */
  public function assemblyPreviewCenter(definitionId:String):Null<Array<Float>>;

  public function domains():ReadonlyArray<SimulationDomainContributor> return [];

  /** The project as session members see it. */
  public function sessionBuildContext():SessionBuildContext return ProjectSessionBuildContext(this);
  /** The process providers active for this project. */
  public function sessionProviders():Array<SessionProvider>;
}
