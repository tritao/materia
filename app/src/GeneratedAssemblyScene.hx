package app;

import materia.assembly.AssemblyDefinition;
import materia.assembly.AssemblyDefinition.AssemblyStateRecord;
import materia.assembly.AssemblyPhysical.AssemblyPhysicalData;
import nativekit.scene.GeometryData;
import processkit.session.RobotMotionTrack;
import toolpathkit.motion.CncJob;

typedef GeneratedAssemblyScene = {
  @:optional var sheets:Array<materia.project.SceneArtifactSheet>;
  @:optional var sourceMap:materia.project.SceneSourceMap;
  @:optional var navigation:Array<materia.project.SceneSourceMap.SceneNavigation>;
  /** The recorded steps of parts a viewer can roll back; the part's scene object keeps its static geometry otherwise. */
  @:optional var histories:Array<materia.project.SceneArtifact.SceneArtifactHistory>;
  @:optional var projectVariant:String;
  @:optional var presentationGeometryFingerprint:String;
  @:optional var presentation:materia.presentation.AssemblyPresentation;
  /** Source part numbers keyed by scene object id; independent of editable role labels. */
  @:optional var partNumbers:Map<String, String>;
  var objects:Array<SceneObjectData>;
  var geometryBySnapshot:Map<String, GeometryData>;
  /** Textures of the parts that carry printed patterns, by their geometry keys. */
  @:optional var patternTexturesBySnapshot:Map<String, PrintedPatternTextures.PatternTexture>;
  var assemblyDefinition:Null<AssemblyDefinition>;
  var assemblyState:Null<AssemblyStateRecord>;
  /** Immutable topology and compiled kinematics reused when installing or reconfiguring the scene. */
  @:optional var assemblyModel:cadkit.modeling.CompiledAssembly;
  var localCentersByDefinition:Map<String, Array<Float>>;
  /** What each definition's faces offer a mate (`GeometricConnectors.describeFaces`), when the project wrote it. */
  @:optional var faceDescriptorsByDefinition:Map<String, String>;
  var metresPerUnit:Float;
  var physical:AssemblyPhysicalData;
  var recipeDocument:Null<String>;
  @:optional var recipeDiagnostics:Array<String>;
  /** Joint motion the project ships with, applied to its own assembly in simulation. */
  @:optional var robotMotions:Array<RobotMotionTrack>;
  /** The machining job the project's generator made for its machine, if any. */
  @:optional var cncJob:CncJob;
  /** The assembly is a wheeled robot driving on the floor, when the generator says so. */
  @:optional var mobileBase:materia.project.SceneArtifact.SceneArtifactMobileBase;
  /** Work the assembly's robot does on its own, when the generator ships some. */
  @:optional var missions:Array<materia.project.SceneArtifact.SceneArtifactMission>;
  /** The tools the assembly's robot works with, as its parts declare them. */
  @:optional var robotTools:Array<materia.project.SceneArtifact.SceneArtifactRobotTool>;
  /** The sensors on the assembly's robot, as its parts declare them. */
  @:optional var robotSensors:Array<materia.project.SceneArtifact.SceneArtifactRobotSensor>;
  @:optional var machineMotion:materia.project.SceneArtifact.SceneArtifactMachineMotion;
  /** Independently clocked control domains derived from assembly signal wiring. */
  @:optional var controllers:Array<materia.project.SceneArtifact.SceneArtifactCellController>;
  /** Digital wires between cabinet terminals. */
  @:optional var signals:Array<materia.project.SceneArtifact.SceneArtifactCellSignal>;
  /** The wire-cutting job the project's generator made for its hot-wire cutter, if any. */
  @:optional var wireJob:WireCutJob;
  /** The print job the project's generator made for its printer, if any. */
  @:optional var printJob:materia.project.SceneArtifact.SceneArtifactPrinting;
}
