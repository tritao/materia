package app.blueprint;

import app.simulation.PrintedPatternTextures;
import app.simulation.PrintedPatternTextures.PatternTexture;
import materia.assembly.AssemblyDefinition;
import materia.assembly.AssemblyDefinition.AssemblyStateRecord;
import materia.assembly.AssemblyPhysical.AssemblyPhysicalData;
import nativekit.scene.GeometryData;
import processkit.foam.WireCutJob;
import processkit.session.RobotMotionTrack;
import projectkit.scene.SceneObjectData;
import toolpathkit.motion.CncJob;

class GeneratedAssemblyScene {
  public var sheets:Null<Array<materia.project.SceneArtifactSheet>> = null;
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
  public var geometryBySnapshot:Map<String, GeometryData> = new Map();
  /** Textures of the parts that carry printed patterns, by their geometry keys. */
  public var patternTexturesBySnapshot:Null<Map<String, PatternTexture>> = null;
  public var assemblyDefinition:Null<AssemblyDefinition> = null;
  public var assemblyState:Null<AssemblyStateRecord> = null;
  /** Immutable topology and compiled kinematics reused when installing or reconfiguring the scene. */
  public var assemblyModel:Null<cadkit.modeling.CompiledAssembly> = null;
  public var localCentersByDefinition:Map<String, Array<Float>> = new Map();
  /** What each definition's faces offer a mate (`GeometricConnectors.describeFaces`), when the project wrote it. */
  public var faceDescriptorsByDefinition:Null<Map<String, String>> = null;
  public var metresPerUnit:Float = 1.0;
  public var physical:AssemblyPhysicalData = {metresPerUnit: 1.0, parts: []};
  public var recipeDocument:Null<String> = null;
  public var recipeDiagnostics:Null<Array<String>> = null;
  /** Joint motion the project ships with, applied to its own assembly in simulation. */
  public var robotMotions:Null<Array<RobotMotionTrack>> = null;
  /** The machining job the project's generator made for its machine, if any. */
  public var cncJob:Null<CncJob> = null;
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
  /** The wire-cutting job the project's generator made for its hot-wire cutter, if any. */
  public var wireJob:Null<WireCutJob> = null;
  /** The print job the project's generator made for its printer, if any. */
  public var printJob:Null<materia.project.SceneArtifact.SceneArtifactPrinting> = null;

  public function new() {}
}
