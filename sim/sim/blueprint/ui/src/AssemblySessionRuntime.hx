package materia.sim.blueprint.ui;

import app.core.project.AssemblyDocumentSurface;
import app.core.project.AssemblyDocumentSurface.JointEditHandle;
import app.core.project.AssemblyOccurrenceContributor.AssemblyOccurrenceContributors;
import app.core.project.AssemblySceneSurface;
import app.core.project.AssemblySessionHost;
import app.core.project.AssemblySessionHost.AssemblyInstallation;
import app.core.project.AssemblySessionHost.AssemblySessionHosts;
import app.core.project.AssemblySessionHost.PreparedAssembly;
import app.core.project.DocumentSessionSurface;
import app.core.project.SceneAssemblyDrag;
import app.persistence.AssemblyDependencies;
import materia.assembly.AssemblyDefinition;
import materia.assembly.AssemblyDefinition.AssemblyStateRecord;
import materia.cad.modeling.AssemblyState;
import materia.cad.modeling.CompiledAssembly;
import materia.cad.ui.CadAssemblyRuntime;
import materia.project.LiveDisplay.LiveJog;
import std.Observable;
import std.collections.ReadonlyMap;

private class PreparedAssemblyState implements PreparedAssembly {
  public function new(public final state:AssemblyState) {}

  public function record():AssemblyStateRecord return state.record();
}

/** The assembly runtime of one document, held in its extension slot and replaced with the document. */
class AssemblySessionRuntime implements CadAssemblyRuntime implements Observable {
  public var definition(get, never):Null<AssemblyDefinition>;
  public var state(get, never):Null<AssemblyStateRecord>;
  public var liveState(get, never):Null<AssemblyStateRecord>;
  public var initialState(get, never):Null<AssemblyStateRecord>;
  public var unitMetres(get, never):Float;

  /** The kinematic state shown, or null without an assembly. */
  public var runtime(default, null):Null<AssemblyState> = null;
  /** Source definition bound to the runtime; compiled models own a separate snapshot. */
  public var runtimeDefinition(default, null):Null<AssemblyDefinition> = null;
  public var centers(default, null):Null<Map<String, Array<Float>>> = null;
  public var faceDescriptors(default, null):Map<String, String> = Map();

  var sourceDefinition:Null<AssemblyDefinition> = null;
  var recordedState:Null<AssemblyStateRecord> = null;
  var metresPerUnit:Float = 1.0;
  internal var initial:Null<AssemblyStateRecord> = null;
  internal var dragPreview:Null<AssemblyStateRecord> = null;
  internal var revision:Int = 0;
  final sceneIds:Map<String, Bool> = Map();
  internal final dependentJoints:Map<String, Bool> = Map();

  public function new(final session:AssemblyDocumentSurface) {}

  /** The runtime of `session`; throws when its extensions include no assembly kit. */
  public static function of(session:DocumentSessionSurface):AssemblySessionRuntime
    return find(session) ?? throw Exception("Document session is missing AssemblySessionRuntime");

  public static function find(session:DocumentSessionSurface):Null<AssemblySessionRuntime>
    return AssemblySessionHosts.of(session) as? AssemblySessionRuntime;

  public static function sceneOf(session:DocumentSessionSurface):AssemblySceneSurface
    return session.sceneSurface as? AssemblySceneSurface
      ?? throw Exception("Scene is missing AssemblySceneSurface");

  public function stateAt(definition:AssemblyDefinition, record:Null<AssemblyStateRecord>):AssemblyState {
    final shown = runtime;
    return shown == null || runtimeDefinition != definition ? AssemblyState(definition,
      record) : AssemblyState.fromModel(shown.model, record);
  }

  public function kinematicState():Null<AssemblyState> return runtime;
  public function localCenters():Null<Map<String, Array<Float>>> return centers;
  public function faceDescriptorMap():Map<String, String> return faceDescriptors;

  function get_definition():Null<AssemblyDefinition> return sourceDefinition;
  function get_state():Null<AssemblyStateRecord> return recordedState;
  function get_liveState():Null<AssemblyStateRecord> return dragPreview ?? recordedState;
  function get_initialState():Null<AssemblyStateRecord> return initial;
  function get_unitMetres():Float return metresPerUnit;

  public function previewCenters():Null<ReadonlyMap<String, Array<Float>>> return centers;
  public function previewCenter(definitionId:String):Null<Array<Float>> return centers?.get(definitionId)?.copy();
  public function faceDescriptorsFor(definitionId:String):Null<String>
    return definitionId == null ? null : faceDescriptors.get(definitionId);
  public function occurrenceIds():Map<String, Bool> return sceneIds.copy();
  public function runtimeRecord():Null<AssemblyStateRecord> return runtime?.record();

  public function prepare(definition:AssemblyDefinition, record:Null<AssemblyStateRecord>,
      ?compiledModel:Any):Null<PreparedAssembly> {
    final model = compiledModel as? CompiledAssembly;
    return PreparedAssemblyState(model != null && model.definition == definition
      ? AssemblyState.fromModel(model, record) : AssemblyState(definition, record));
  }

  public function configureScene(scene:AssemblySceneSurface, definition:Null<AssemblyDefinition>):Void {
    session.extensions.get(AssemblyOccurrenceContributors.KEY)?.configureScene(scene);
    if (definition == null) return;
    final ids:Array<String> = [];
    for (occurrence in definition.occurrences) ids.push(session.assemblySceneId(occurrence.id));
    // The callbacks outlive this runtime when the document is replaced, so they keep only the session.
    final target = session;
    scene.configureAssemblyOccurrences(ids,
      id -> BlueprintAssemblyKinematics.occurrenceProperties(target, id),
      (id, point) -> BlueprintAssemblyKinematics.beginAssemblyDrag(target, id, point));
  }

  public function install(installation:AssemblyInstallation):Void {
    final prepared = installation.prepared as? PreparedAssemblyState;
    installState(installation.definition, prepared?.state, installation.centers, installation.metresPerUnit,
      installation.dependentJointIds, installation.faceDescriptors);
  }

  public function installState(definition:Null<AssemblyDefinition>, next:Null<AssemblyState>,
      localCenters:Null<Map<String, Array<Float>>>, unit:Float, ?dependentJointIds:Array<String>,
      ?descriptors:Map<String, String>):Void {
    sceneIds.clear();
    faceDescriptors = descriptors ?? Map();
    revision++;
    dependentJoints.clear();
    sourceDefinition = definition;
    runtime = next;
    runtimeDefinition = definition;
    centers = localCenters;
    metresPerUnit = unit;
    if (definition == null || next == null) {
      recordedState = null;
      initial = null;
      return;
    }
    // Without a saved choice, the joints the definition's driven inputs leave dependent; a saved list overrides.
    final dependencies = dependentJointIds ?? next.dependentJoints();
    AssemblyDependencies.validate(definition, dependencies);
    for (id in dependencies) dependentJoints.set(id, true);
    for (occurrence in definition.occurrences) sceneIds.set(session.assemblySceneId(occurrence.id), true);
    recordedState = next.record();
    initial = next.record();
    session.extensions.get(AssemblyOccurrenceContributors.KEY)?.assemblyInstalled(session.sceneSurface);
  }

  /** Publishes the configuration `next` as the one shown and recorded. */
  internal function adoptShown(shown:AssemblyState, source:AssemblyDefinition, record:AssemblyStateRecord):Void {
    runtime = shown;
    runtimeDefinition = source;
    recordedState = record;
    revision++;
  }

  public function jointIsDependent(jointId:String):Bool return dependentJoints.exists(jointId);

  public function savedDependentJoints():Null<Array<String>>
    return BlueprintAssemblyKinematics.savedDependentJoints(session);

  public function setJointCoordinate(jointId:String, value:Float):Bool
    return BlueprintAssemblyKinematics.setAssemblyJointCoordinate(session, jointId, value);

  public function savePoseAsInitial():Bool return BlueprintAssemblyKinematics.saveCurrentPoseAsInitial(session);

  public function initialJointCoordinate(id:String, fallback:Float):Float
    return BlueprintAssemblyKinematics.initialJointCoordinate(session, id, fallback);

  public function beginJointEdit(jointId:String):JointEditHandle
    return BlueprintAssemblyKinematics.beginAssemblyJointEdit(session, jointId);

  public function previewJoints(values:Map<String, Float>):Void
    BlueprintAssemblyKinematics.previewAssemblyJoints(session, values);

  public function applyLiveJogs(jogs:Array<LiveJog>):Void BlueprintAssemblyKinematics.applyLiveJogs(session, jogs);

  public function beginDrag(sceneId:String, worldPoint:Array<Float>):Null<SceneAssemblyDrag>
    return BlueprintAssemblyKinematics.beginAssemblyDrag(session, sceneId, worldPoint);
}
