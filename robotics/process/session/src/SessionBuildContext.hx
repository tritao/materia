package materia.process.session;

import materia.assembly.AssemblyDefinition;
import materia.assembly.AssemblyPhysical.AssemblyPhysicalData;
import materia.project.RobotMotionTrack;
import materia.project.SceneArtifact.SceneArtifactCellController;
import materia.project.SceneArtifact.SceneArtifactCellSignal;
import materia.project.SceneArtifact.SceneArtifactMachineMotion;
import materia.project.SceneArtifact.SceneArtifactMission;
import materia.project.SceneArtifact.SceneArtifactMobileBase;
import materia.project.SceneArtifact.SceneArtifactRobotSensor;
import materia.project.SceneArtifact.SceneArtifactRobotTool;
import materia.project.SceneArtifactExtension;

/** A measured planar face in its part's CAD frame and units. */
typedef SessionPlanarFace = {
  origin:{x:Float, y:Float, z:Float},
  normal:{x:Float, y:Float, z:Float}
};

/**
 * What a session member reads from the project it simulates: the generated assembly, its physical
 * data and saved placement, the document's process settings and the scene objects it presents on.
 * The application implements it over its document session; members never see the editor.
 */
interface SessionBuildContext {
  /** The project's generated assembly, or null when the scene has none. */
  function assemblyDefinition():Null<AssemblyDefinition>;

  /** The assembly's physical parts, or null when they are unavailable. */
  function physical():Null<AssemblyPhysicalData>;

  /** The saved placement of the assembly, or null without one; each call starts from the saved state. */
  function placement():Null<SessionAssemblyPlacement>;

  /** Metres per assembly CAD unit. */
  function assemblyUnitMetres():Float;

  /** Preview centre of a part definition in assembly CAD units, or null. */
  function assemblyPreviewCenter(definitionId:String):Null<Array<Float>>;

  /** Measured planar faces of a part definition, or null when none were saved. */
  function assemblyPlanarFaces(definitionId:String):Null<Array<SessionPlanarFace>>;

  function robotSensors():Array<SceneArtifactRobotSensor>;
  function robotTools():Array<SceneArtifactRobotTool>;
  /** The project's records owned by vertical packages. */
  function artifactExtensions():Array<SceneArtifactExtension>;
  function mobileBase():Null<SceneArtifactMobileBase>;
  function machineMotion():Null<SceneArtifactMachineMotion>;
  function signals():Array<SceneArtifactCellSignal>;
  /** The cell's authored robot controllers; empty for an assembly with one implicit controller. */
  function controllers():Array<SceneArtifactCellController>;
  /** The document's robot motion tracks. */
  function robotMotions():Array<RobotMotionTrack>;
  /** One program per robot controller, or null when the project ships none. */
  function missions():Null<Array<SceneArtifactMission>>;

  /** The hobbing scenario the document selected, or null for the configured one. */
  function hobbingScenario():Null<String>;

  /** Whether the scene has object `id`. */
  function hasSceneObject(id:String):Bool;

  /** Scene object id corresponding to assembly occurrence `occurrenceId`. */
  function assemblySceneId(occurrenceId:String):String;

  /** The rotation (xyzw) of scene object `id`, or null when it has none or is absent. */
  function sceneObjectRotation(id:String):Null<Array<Float>>;

  /** The scene's runtime geometry. */
  function runtimeGeometry():SessionRuntimeGeometry;
}
