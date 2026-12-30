package app.core.project;

import app.core.project.AssemblyDocumentSurface.JointEditHandle;
import app.core.workbench.ExtensionSlots.ExtensionKey;
import materia.assembly.AssemblyDefinition;
import materia.assembly.AssemblyDefinition.AssemblyStateRecord;
import materia.project.LiveDisplay.LiveJog;
import std.collections.ReadonlyMap;

/** An assembly configuration validated by its host, ready to install after the document is replaced. */
interface PreparedAssembly {
  public function record():AssemblyStateRecord;
}

/** Everything one assembly installation replaces. */
typedef AssemblyInstallation = {
  final definition:Null<AssemblyDefinition>;
  final prepared:Null<PreparedAssembly>;
  final centers:Null<Map<String, Array<Float>>>;
  final metresPerUnit:Float;
  @:optional final dependentJointIds:Array<String>;
  @:optional final faceDescriptors:Map<String, String>;
}

/**
 * The assembly runtime, kinematics, drag preview, and occurrence properties of one document.
 * An assembly kit registers one per session in `session.extensions`; without it `NoAssemblySessionHost` answers.
 */
interface AssemblySessionHost {
  public var definition(get, never):Null<AssemblyDefinition>;
  /** The recorded configuration. */
  public var state(get, never):Null<AssemblyStateRecord>;
  /** The configuration the scene shows: a drag's preview, else the recorded one. */
  public var liveState(get, never):Null<AssemblyStateRecord>;
  public var initialState(get, never):Null<AssemblyStateRecord>;
  /** Metres in one unit of the assembly. */
  public var unitMetres(get, never):Float;

  /** Preview centres by component definition, in assembly units. */
  public function previewCenters():Null<ReadonlyMap<String, Array<Float>>>;
  public function previewCenter(definitionId:String):Null<Array<Float>>;
  public function faceDescriptorsFor(definitionId:String):Null<String>;
  /** Scene object IDs of the installed assembly's occurrences. */
  public function occurrenceIds():Map<String, Bool>;
  /** The configuration shown, or null without a runtime. */
  public function runtimeRecord():Null<AssemblyStateRecord>;

  /**
   * Validates `record` against `definition` before anything is replaced. `compiledModel` is reused when it was compiled
   * from the same definition. Null without an assembly runtime.
   */
  public function prepare(definition:AssemblyDefinition, record:Null<AssemblyStateRecord>,
      ?compiledModel:Any):Null<PreparedAssembly>;
  /** Declares the occurrences of `definition` on `scene`, which need not be installed yet. */
  public function configureScene(scene:AssemblySceneSurface, definition:Null<AssemblyDefinition>):Void;
  public function install(installation:AssemblyInstallation):Void;

  public function jointIsDependent(jointId:String):Bool;
  /** The dependent joints to save: null when they are what the definition derives. */
  public function savedDependentJoints():Null<Array<String>>;
  public function setJointCoordinate(jointId:String, value:Float):Bool;
  public function savePoseAsInitial():Bool;
  public function initialJointCoordinate(id:String, fallback:Float):Float;
  public function beginJointEdit(jointId:String):JointEditHandle;
  public function previewJoints(values:Map<String, Float>):Void;
  public function applyLiveJogs(jogs:Array<LiveJog>):Void;
  public function beginDrag(sceneId:String, worldPoint:Array<Float>):Null<SceneAssemblyDrag>;
}

/** Extension slot of a document's `AssemblySessionHost`. */
class AssemblySessionHosts {
  public static final KEY = ExtensionKey<AssemblySessionHost>("assembly.session-host",
    raw -> raw as? AssemblySessionHost);

  public static function of(session:DocumentSessionSurface):AssemblySessionHost
    return session.extensions.get(KEY) ?? NoAssemblySessionHost();
}

/** The host of a document whose extensions include no assembly kit. */
class NoAssemblySessionHost implements AssemblySessionHost {
  public function new() {}

  public var definition(get, never):Null<AssemblyDefinition>;
  public var state(get, never):Null<AssemblyStateRecord>;
  public var liveState(get, never):Null<AssemblyStateRecord>;
  public var initialState(get, never):Null<AssemblyStateRecord>;
  public var unitMetres(get, never):Float;

  function get_definition():Null<AssemblyDefinition> return null;
  function get_state():Null<AssemblyStateRecord> return null;
  function get_liveState():Null<AssemblyStateRecord> return null;
  function get_initialState():Null<AssemblyStateRecord> return null;
  function get_unitMetres():Float return 1.0;

  public function previewCenters():Null<ReadonlyMap<String, Array<Float>>> return null;
  public function previewCenter(definitionId:String):Null<Array<Float>> return null;
  public function faceDescriptorsFor(definitionId:String):Null<String> return null;
  public function occurrenceIds():Map<String, Bool> return Map<String, Bool>();
  public function runtimeRecord():Null<AssemblyStateRecord> return null;
  public function prepare(definition:AssemblyDefinition, record:Null<AssemblyStateRecord>,
      ?compiledModel:Any):Null<PreparedAssembly> return null;
  public function configureScene(scene:AssemblySceneSurface, definition:Null<AssemblyDefinition>):Void {}
  public function install(installation:AssemblyInstallation):Void {}
  public function jointIsDependent(jointId:String):Bool return false;
  public function savedDependentJoints():Null<Array<String>> return null;
  public function setJointCoordinate(jointId:String, value:Float):Bool
    throw "This project has no editable assembly state";
  public function savePoseAsInitial():Bool throw "This project has no assembly pose";
  public function initialJointCoordinate(id:String, fallback:Float):Float return fallback;
  public function beginJointEdit(jointId:String):JointEditHandle
    throw "This project has no editable assembly state";
  public function previewJoints(values:Map<String, Float>):Void throw "This project has no assembly state to show";
  public function applyLiveJogs(jogs:Array<LiveJog>):Void {}
  public function beginDrag(sceneId:String, worldPoint:Array<Float>):Null<SceneAssemblyDrag> return null;
}
