package app.headless;

import materia.assembly.AssemblyDefinition;
import materia.assembly.AssemblyDefinition.AssemblyStateRecord;
import materia.assembly.AssemblyPhysical.AssemblyPhysicalData;
import materia.project.PatternTexture;
import materia.project.RobotMotionTrack;
import materia.project.scene.SceneObjectData;
import materia.scene.GeometryData;

/** A generated project's scene and data, without the compiled model type of the composition that made it. */
class GeneratedScene {
  public var extensions:Null<Array<materia.project.SceneArtifactExtension>> = null;
  public var sourceMap:Null<materia.project.SceneSourceMap> = null;
  public var navigation:Null<Array<materia.project.SceneSourceMap.SceneNavigation>> = null;
  /** The recorded steps of parts a viewer can roll back; the part's scene object keeps its static geometry otherwise. */
  public var histories:Null<Array<materia.project.SceneArtifact.SceneArtifactHistory>> = null;
  public var projectVariant:Null<String> = null;
  public var presentationGeometryFingerprint:Null<String> = null;
  public var presentation:Null<materia.presentation.AssemblyPresentation> = null;
  /** Source part numbers keyed by scene object id; independent of editable role labels. */
  public var partNumbers:Null<Map<String, String>> = null;
  public var objects:Array<SceneObjectData> = [];
  public var geometryBySnapshot:Map<String, GeometryData> = Map();
  /** Textures of the parts that carry printed patterns, by their geometry keys. */
  public var patternTexturesBySnapshot:Null<Map<String, PatternTexture>> = null;
  public var assemblyDefinition:Null<AssemblyDefinition> = null;
  public var assemblyState:Null<AssemblyStateRecord> = null;
  public var localCentersByDefinition:Map<String, Array<Float>> = Map();
  /** What each definition's faces offer a mate (`GeometricConnectors.describeFaces`), when the project wrote it. */
  public var faceDescriptorsByDefinition:Null<Map<String, String>> = null;
  public var metresPerUnit:Float = 1.0;
  public var physical:AssemblyPhysicalData = {metresPerUnit: 1.0, parts: []};
  public var recipeDocument:Null<String> = null;
  public var recipeDiagnostics:Null<Array<String>> = null;
  /** Joint motion the project ships with, applied to its own assembly in simulation. */
  public var robotMotions:Null<Array<RobotMotionTrack>> = null;
  /** The assembly is a wheeled robot driving on the floor, when the generator says so. */
  public var mobileBase:Null<materia.project.SceneArtifact.SceneArtifactMobileBase> = null;
  /** Work the assembly's robot does on its own, when the generator ships some. */
  public var missions:Null<Array<materia.project.SceneArtifact.SceneArtifactMission>> = null;
  /** The tools the assembly's robot works with, as its parts declare them. */
  public var robotTools:Null<Array<materia.project.SceneArtifact.SceneArtifactRobotTool>> = null;
  /** The sensors on the assembly's robot, as its parts declare them. */
  public var robotSensors:Null<Array<materia.project.SceneArtifact.SceneArtifactRobotSensor>> = null;
  public var machineMotion:Null<materia.project.SceneArtifact.SceneArtifactMachineMotion> = null;
  /** Independently clocked control domains derived from assembly signal wiring. */
  public var controllers:Null<Array<materia.project.SceneArtifact.SceneArtifactCellController>> = null;
  /** Digital wires between cabinet terminals. */
  public var signals:Null<Array<materia.project.SceneArtifact.SceneArtifactCellSignal>> = null;
  /** Opaque domain-decoded process jobs attached by registered artifact-job decoders. */
  public var processJobs:Map<String, Any> = Map();

  public function new() {}

  /** The compiled assembly model for an assembly host that understands it, or null. */
  public function compiledModel():Null<Any> return null;
}

/** A generated scene with its composition's compiled model. */
class GeneratedAssemblyScene<Model> extends GeneratedScene {
  /** Immutable topology and compiled kinematics reused when installing or reconfiguring the scene. */
  public var assemblyModel:Null<Model> = null;

  public function new() super();

  override public function compiledModel():Null<Any> return assemblyModel;
}
