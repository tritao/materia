package app.ui;

import app.cad.CadDocumentSession;
import app.cad.CadSketchEditSession;
import app.cad.HxonPartProject;
import app.editor.ObjectKindRegistry;
import app.editor.ScenePropertyProvider;
import app.editor.SelectionReference.PickedFace;
import app.editor.machine.WorkerVisual;
import app.editor.sketch.SketchEditController;
import app.editor.viewport.ScenePresentation;
import app.model.SceneCadFeatures;
import app.model.SceneModel;
import app.model.SceneObjectMutations;
import app.model.ScenePickingAndSketch;
import app.model.ScenePropertyFields;
import app.model.SceneReconciler;
import app.model.SceneReferenceRepair;
import app.model.SceneReferenceRepair.PendingReferenceChoice;
import app.model.SceneRuntimeGeometry;
import app.model.SelectionModel;
import app.project.SceneAssemblyDrag;
import app.project.SceneCollision;
import app.project.SceneCollision.SceneCollisionPair;
import app.simulation.ApplicationSimulation.SimulationPoseVisual;
import app.simulation.PrintedPatternTextures;
import app.simulation.PrintedPatternTextures.PatternTexture;
import app.simulation.StockSimulationSession;
import cadkit.Shape;
import cadkit.modeling.Plane;
import cadkit.parametric.Feature;
import cadkit.parametric.TopologyFingerprint;
import cadkit.scene.CadBracketModel;
import cadkit.scene.CadEdgeMode;
import cadkit.scene.CadGeometryData;
import cadkit.scene.CadPlateModel;
import cadkit.scene.CadPlateModel.CadPlateParameters;
import cadkit.scene.SketchDraftCodec;
import cadkit.sheetmetal.FlatBend;
import cadkit.sheetmetal.FlatPattern;
import cadkit.sheetmetal.SheetFeature;
import cadkit.sheetmetal.SheetMaterial;
import cadkit.sketch.ConstrainedSketch;
import cadkit.sketch.SolvedSketch;
import haxeon.ui.core.Command.CommandContext;
import haxeon.ui.editing.EditHistory.EditOperation;
import haxeon.ui.editing.EditorDocument;
import haxeon.ui.properties.PropertyDescriptor;
import materia.project.Appearance;
import materia.project.Appearance.Appearances;
import materia.project.CanonicalJson;
import nativekit.scene.ChangeSet;
import nativekit.scene.Geometry;
import nativekit.scene.GeometryData;
import nativekit.scene.ImageData;
import nativekit.scene.Material;
import nativekit.scene.MaterialData;
import nativekit.scene.NodeId;
import nativekit.scene.PickResult;
import nativekit.scene.Scene;
import nativekit.scene.SceneNode;
import nativekit.scene.SceneSnapshot;
import nativekit.scene.SceneView;
import nativekit.scene.SpatialIndex;
import nativekit.scene.TextureData;
import nativekit.scene.Transform;
import projectkit.scene.ProjectSceneId;
import projectkit.scene.SceneObjectData;
import projectkit.scene.WorkerObjectData;
import spatialkit.Millimetres;
import spatialkit.Radians;
import spatialkit.Transform3;
import std.Observable;
import std.collections.ReadonlyArray;
import std.collections.ReadonlyMap;
import std.json.JsonObject;
import std.json.JsonValue;

/** One scene and one document shared by the hierarchy, inspector and viewport. */
@:allow(tests.SceneAtomicityTests)
/** A topology reference of the selected CAD feature that needs a look (plans/TOPOLOGICAL_NAMING.md, TN5). */
typedef CadReferenceIssue = {
  /** The reference's index on its feature (`Feature.topologyReferenceAt`). */
  var index:Int;
  var message:String;
  /** What the reference could mean now, for `repairSelectedReference`; empty when there is nothing to choose. */
  var candidates:Array<String>;
  /** False for a warning only: the reference resolved, but by its shape alone. */
  var broken:Bool;
  /** "face" or "edge": what a replacement must be. */
  var kind:String;
  /** Whether the current face or edge pick could replace it (`repairSelectedReferenceWithPick`). */
  var pickable:Bool;
}

class EditorScene implements Observable implements processkit.session.SessionRuntimeGeometry implements humankit.sim.WorkforceScene implements std.Disposable {
  internal static function sameFinish(left:Null<Appearance>, right:Null<Appearance>):Bool {
    return Appearances.same(left, right);
  }
  /** Opt-in constructor phase timings used by the headless architecture profile. */
  var loadProfilePhases:Null<Map<String, Float>>;
  /** Test-only synchronous fault injection for scene edit publication boundaries. */
  @:allow(tests.SceneAtomicityTests) var failureInjection:Null<(String) -> Void> = null;
  // Retained UI caches survive document replacement, so revisions must too.
  @:processWide("counts across every scene, all made and edited on the editor's thread")
  static var nextRevision:Int = 0;
  @:processWide("counts across every scene, on the editor's thread")
  static var nextVisualRevision:Int = 0;
  @:processWide("counts across every scene, on the editor's thread")
  static var nextEnvironmentRevision:Int = 0;
  public final document:EditorDocument;
  /** A projected view keeps placements in its source and visibility local to this view. */
  public final viewOnly:Bool;
  internal var pendingChoice:Null<PendingReferenceChoice> = null;
  public final insertionPreview = new app.editor.cad.InsertionPresentation();
  internal final presentation:ScenePresentation;
  @:allow(tests.SceneAtomicityTests) internal var bridge:SceneBridge {
    get return presentation.bridge;
    set(value) return presentation.bridge = value;
  }
  internal var scene:Scene {
    get return bridge.scene;
  }
  internal final model:SceneModel;
  internal final workerVisuals:Map<String, WorkerVisual> = new Map();
  internal final failedWorkerVisualAssets:Map<String, String> = new Map();
  internal var objects:Array<EditorSceneObject> {
    get return model.objects;
    set(value) {
      objectIndex.clear();
      for (item in value) objectIndex.set(item.id, item);
      objectMembershipRevision++;
      return model.objects = value;
    }
  }
  // Membership is tracked separately from per-object fields, so lookup does not subscribe to every object's ID.
  final objectIndex:Map<String, EditorSceneObject> = new Map();
  var objectMembershipRevision:Int = 0;
  internal function appendObject(item:EditorSceneObject):Void {
    model.objects.push(item);
    objectIndex.set(item.id, item);
    objectMembershipRevision++;
  }
  internal var cadSessions:Map<String, CadDocumentSession>;
  /** Derived per-object simulations; rebuilt from the record's block size when it changes. */
  internal final stockSimulations:Map<String, StockSimulationSession> = new Map();
  /** Geometry given to objects by setRuntimeGeometry, which the scene owns. */
  internal final ownedRuntimeGeometry:Map<String, Geometry> = new Map();
  /** Each object's own geometry while runtime geometry stands in for it. */
  internal final runtimeOriginalGeometry:Map<String, Geometry> = new Map();
  /** Child nodes showing parts of objects' runtime geometry, by object then part. */
  internal final runtimeParts:Map<String, RuntimeGeometryParts> = new Map();
  @:allow(app.cad.HxonPartProject) public private(set) var part:Null<HxonPartProject>;
  /** Independently transformed runtime visuals, indexed on the UI for picking/highlights. */
  final runtimeSources:Map<String, {node:NodeId, source:String}> = new Map();
  internal final generatedGeometry:Map<String, GeometryData>;
  /** Printed-pattern textures by geometry key, and the scene textures made from them. */
  internal final generatedTextures:Map<String, PatternTexture>;
  internal final sceneTextures:Map<String, nativekit.scene.Texture> = new Map();
  public private(set) var cadEdgeMode:CadEdgeMode = Feature;
  @:allow(tests.DepthCapture) final cadDisplayGeometry:Map<String, {geometry:Geometry, data:CadGeometryData}> = [];

  internal function setGeometryData(geometry:Geometry, data:GeometryData):Void {
    var cad = prepareCadDisplayGeometry(data);
    scene.setGeometryData(geometry, data);
    trackCadDisplayGeometry(geometry, cad);
  }

  /** Apply display state before publishing either a single resource or a batch. */
  function prepareCadDisplayGeometry(data:GeometryData):Null<CadGeometryData> {
    var cad = data as? CadGeometryData;
    cad?.setEdgeMode(cadEdgeMode);
    return cad;
  }

  internal function createGeometryBatch(data:Array<GeometryData>):Array<Geometry> {
    var cad = [for (item in data) prepareCadDisplayGeometry(item)];
    var geometries = scene.createGeometryBatch(data);
    for (index in 0...geometries.length) trackCadDisplayGeometry(geometries[index], cad[index]);
    return geometries;
  }

  function trackCadDisplayGeometry(geometry:Geometry, cad:Null<CadGeometryData>):Void {
    // Generation-bearing resource IDs distinguish disposed handles and shared CAD geometry.
    var key = geometryKey(geometry);
    if (cad != null) cadDisplayGeometry.set(key, {geometry: geometry, data: cad});
    else cadDisplayGeometry.remove(key);
  }

  public function setCadEdgeMode(mode:CadEdgeMode):Void {
    if (cadEdgeMode == mode) return;
    cadEdgeMode = mode;
    var disposedKeys:Array<String> = [];
    for (key => entry in cadDisplayGeometry) {
      if (entry.geometry.isDisposed()) {
        disposedKeys.push(key);
        continue;
      }
      entry.data.setEdgeMode(mode);
      scene.setGeometryData(entry.geometry, entry.data);
    }
    for (key in disposedKeys) cadDisplayGeometry.remove(key);
    requireRenderRefresh();
    markVisualChanged();
    rebuildPresentation();
  }

  internal final kinematicOccurrences:Map<String, Bool> = new Map();
  internal final componentFinishes:Map<String, SceneObjectData> = new Map();
  /** Generated source identity; rebuilt from the artifact rather than persisted as a label override. */
  public var partNumbers:Map<String, String> = new Map();

  public function objectDetail(id:String):String {
    var number = partNumbers.get(id);
    return number == null ? id : number + " · " + app.editor.viewport.ViewportPresentation.occurrenceId(id);
  }
  internal var assemblyPropertyProvider:Null<(String) -> Array<PropertyDescriptor>> = null;
  var assemblyDragProvider:Null<(String, Array<Float>) -> Null<SceneAssemblyDrag>> = null;
  /** Optional editor-owned semantic action sink. */
  public var onSemanticAction:Null<(String, Any) -> Void> = null;
  var nextObjectId:Int {
    get return model.nextObjectId;
    set(value) return model.nextObjectId = value;
  }
  var snapshot:SceneSnapshot {
    get return presentation.snapshot;
    set(value) return presentation.snapshot = value;
  }
  internal var spatial:SpatialIndex {
    get return presentation.spatial;
    set(value) return presentation.spatial = value;
  }
  var presentationStale:Bool {
    get return presentation.presentationStale;
    set(value) return presentation.presentationStale = value;
  }
  internal var fullReconciliationCount:Int {
    get return presentation.fullReconciliationCount;
    set(value) return presentation.fullReconciliationCount = value;
  }
  var spatialFullRebuildCount:Int {
    get return presentation.spatialFullRebuildCount;
    set(value) return presentation.spatialFullRebuildCount = value;
  }
  var pendingRenderChanges:Null<ChangeSet> {
    get return presentation.pendingRenderChanges;
    set(value) return presentation.pendingRenderChanges =
      value;
  }
  var renderNeedsRefresh:Bool {
    get return presentation.renderNeedsRefresh;
    set(value) return presentation.renderNeedsRefresh = value;
  }
  public function presentationHighlightMaterial():Material return selectionMaterial;
  internal var selectionMaterial:Material {
    get return presentation.selectionMaterial;
    set(value) return presentation.selectionMaterial = value;
  }
  var hoverMaterial:Material {
    get return presentation.hoverMaterial;
    set(value) return presentation.hoverMaterial = value;
  }
  internal var faceHoverNodes:Map<String, NodeId> {
    get return presentation.faceHoverNodes;
  }
  internal var faceHoverGeometries:Map<String, Geometry> {
    get return presentation.faceHoverGeometries;
  }
  internal var faceHoverIndexes:Map<String, Int> {
    get return presentation.faceHoverIndexes;
  }
  internal final selection = new SelectionModel();
  public var selectedId:String {
    get return selection.selectedId;
  }
  public var selectedCadFaceIndex:Int {
    get return selection.selectedCadFaceIndex;
  }
  public private(set) var partEdgeIndices:Array<Int> = [];
  public private(set) var partEdgeSegments:Null<Array<Array<Float>>>;

  internal function setPartEdgeSelection(indices:Array<Int>, segments:Null<Array<Array<Float>>>):Void {
    partEdgeIndices = indices;
    partEdgeSegments = segments;
  }
  public var selectedCadEdgeIndex:Int {
    get return selection.selectedCadEdgeIndex;
  }
  public var selectedCadFaceX:Float {
    get return selection.selectedCadFaceX;
  }
  public var selectedCadFaceY:Float {
    get return selection.selectedCadFaceY;
  }
  internal var selectedCadFaceFingerprint:Null<TopologyFingerprint> {
    get return selection.selectedCadFaceFingerprint;
  }
  @:borrowed internal var selectedCadFace:Null<Shape> {
    get return selection.selectedCadFace;
  }
  internal var selectedFeatureKey:Null<String> {
    get return selection.selectedFeatureKey;
  }
  internal final sketchController:SketchEditController;
  internal var activeSketchEdit:Null<CadSketchEditSession>;
  internal var activeSketchObjectId:Null<String>;
  internal var sketchPointDrag:Null<String>;
  internal var savedSketchDraftRevision:Int = 0;
  internal var savedSketchDraftPresent:Bool = false;
  internal var sketchDraftRevision:Int {
    get return sketchController.sketchDraftRevision;
  }

  /** Changes to hierarchy, geometry or appearance; pose-only previews keep this stable. */
  public private(set) var contentRevision:Int = 0;
  public private(set) var revision:Int;
  public private(set) var visualRevision:Int = 0;
  /** Changes only when simulation-consumed scene content changes, not selection. */
  public private(set) var environmentRevision:Int;
  public var selectionRevision:Int {
    get return selection.revision;
  }
  public var onSelectionChanged:Null<() -> Void> = null;
  /** Told why a part refused to apply its sketch draft. */
  public var onSketchRefused:Null<(String) -> Void> = null;
  /** Optional hierarchy selection, including members of a selected assembly group. */
  public var sourceMap:Null<materia.project.SceneSourceMap> = null;
  /** Recorded histories of generated parts; rolling one back swaps that part's geometry and step rows. */
  public final histories:app.editor.cad.PartHistories = new app.editor.cad.PartHistories();
  public var sourceSelection:Null<() -> Array<materia.project.SceneSourceMap.SceneSourceFeature>> = null;
  public var selectionObjects:Null<() -> Array<String>> = null;

  /** Temporary viewport emphasis without changing the editable selection. */
  public private(set) var highlightedObjects:Null<Array<String>>;
  public function highlightObjects(ids:Null<Array<String>>):Void {
    highlightedObjects = ids;
    markVisualChanged();
  }
  /** Diagnostic tint categories per scene object ID (`"clash"` red, `"floating"` amber), without mutating document materials. */
  public private(set) var diagnosticHighlights:Null<Map<String, String>> = null;
  public function setDiagnosticHighlights(highlights:Null<Map<String, String>>):Void {
    diagnosticHighlights = highlights;
    markVisualChanged();
  }
  public function diagnosticHighlightOf(id:String):Null<String> {
    return diagnosticHighlights?.get(id);
  }
  var disposed:Bool = false;

  internal function profileLoadStart():Float return loadProfilePhases == null ? -1.0 : std.time.Clock.unixTime();

  internal function profileLoadEnd(phase:String, started:Float):Void {
    if (started < 0.0 || loadProfilePhases == null) return;
    var previous:Null<Float> = loadProfilePhases.get(phase);
    if (previous == null) previous = 0.0;
    loadProfilePhases.set(phase, previous + std.time.Clock.unixTime() - started);
  }

  function loadProfileSummary():JsonValue {
    var phases = loadProfilePhases;
    if (phases == null) return JsonValue.Object(JsonObject.of([]));
    return CanonicalJson.toJsonValue({
      geometryDataSeconds: phases.get("geometryData"),
      geometryBatchCreatePublishSeconds: phases.get("geometryBatchCreatePublish"),
      materialBatchCreatePublishSeconds: phases.get("materialBatchCreatePublish"),
      transactionPrepareSeconds: phases.get("transactionPrepare"),
      transactionCommitSeconds: phases.get("transactionCommit"),
      applicationBookkeepingSeconds: phases.get("applicationBookkeeping"),
      finalMaterialSeconds: phases.get("finalMaterial"),
      snapshotSeconds: phases.get("snapshot"),
      spatialIndexSeconds: phases.get("spatialIndex")
    });
  }

  public function new(?data:Array<SceneObjectData>,
      ?sharedDocument:EditorDocument,
      ?loadProfilePhases:Map<String, Float>,
      ?generatedGeometry:Map<String, GeometryData>,
      ?generatedTextures:Map<String, PatternTexture>, viewOnly:Bool = false) {
    this.viewOnly = viewOnly;
    this.loadProfilePhases = loadProfilePhases;
    this.generatedGeometry = generatedGeometry ?? new Map();
    this.generatedTextures = generatedTextures ?? new Map();
    nextRevision++;
    revision = nextRevision;
    nextVisualRevision++;
    visualRevision = nextVisualRevision;
    nextEnvironmentRevision++;
    environmentRevision = nextEnvironmentRevision;
    document = sharedDocument ?? new EditorDocument("scene");
    model = new SceneModel();
    presentation = new ScenePresentation();
    sketchController = new SketchEditController(() -> refreshSelectionRevision());
    cadSessions = new Map();
    extrusionPlacementValue = new app.editor.extrusion.ExtrusionPlacement(this);
    objects = [];
    try {
      if (data == null) {
        addObject("box", "Blue box", -1.5, 0.0, 0.0, 1.6, 1.2, 0.1, 0.22, 0.52, 0.85);
        addObject("tower", "Orange tower", 1.1, 0.0, 0.1, 1.2, 1.8, 0.2, 0.92, 0.48, 0.22);
      } else {
        addObjects(data);
        syncWorkerVisuals();
        selection.selectedId = data.length == 0 ? "scene" : data[0].id;
        var savedDraft:Null<SceneObjectData> = null;
        for (item in data) {
          if (item.sketchDraft != null) {
            if (savedDraft != null) throw "scene contains more than one active sketch draft";
            savedDraft = item;
          }
        }
        if (savedDraft != null) restoreSketchDraft(savedDraft);
      }
      var phaseStarted = profileLoadStart();
      scene.setMaterialData(presentation.translucentViewMaterial,
        MaterialData.opaque(0.6, 0.68, 0.75).setOpacity(0.15).setOpaque(false).setRoughness(0.6));
      scene.setMaterialData(selectionMaterial, MaterialData.opaque(1.0, 0.88, 0.35).setRoughness(0.7));
      scene.setMaterialData(hoverMaterial, MaterialData.opaque(0.45, 0.78, 1.0).setRoughness(0.55));
      scene.setMaterialData(presentation.collidingMaterial, MaterialData.opaque(0.92, 0.22, 0.2));
      scene.setMaterialData(presentation.nearMaterial, MaterialData.opaque(1.0, 0.66, 0.18));
      profileLoadEnd("finalMaterial", phaseStarted);
      phaseStarted = profileLoadStart();
      var nextSnapshot = scene.snapshot();
      profileLoadEnd("snapshot", phaseStarted);
      phaseStarted = profileLoadStart();
      var nextSpatial:SpatialIndex;
      try nextSpatial = SpatialIndex.create(nextSnapshot) catch (error:Exception) {
        nextSnapshot.dispose();
        throw error;
      }
      var previousSpatial = spatial;
      var previousSnapshot = snapshot;
      snapshot = nextSnapshot;
      spatial = nextSpatial;
      previousSpatial.dispose();
      previousSnapshot.dispose();
      profileLoadEnd("spatialIndex", phaseStarted);
      if (extrusionPlacement.refresh()) publish();
    } catch (error:Exception) {
      for (session in cadSessions) session.close();
      cadSessions = new Map();
      spatial.dispose();
      snapshot.dispose();
      bridge.dispose();
      throw error;
    }
  }

  /**
   * A record's material: its colour and finish, or, for a part that carries printed patterns, its printed texture
   * on a white base, since the texture holds the print's own black and white.
   */
  public function recordMaterial(red:Float,
      green:Float,
      blue:Float,
      appearance:Null<Appearance>,
      kind:String,
      meshSnapshot:Null<String>):MaterialData {
    var material = ScenePresentation.materialFor(red, green, blue, appearance, kind);
    var printed = meshSnapshot == null ? null : generatedTextures.get(meshSnapshot);
    if (meshSnapshot == null || printed == null) return material;
    var texture = sceneTextures.get(meshSnapshot);
    if (texture == null) {
      var image = scene.createImage();
      scene.setImageData(image,
        new ImageData(printed.width, printed.height, NativeKitScene.NksceneImageFormat.R8).setPixels(printed.pixels));
      texture = scene.createTexture();
      scene.setTextureData(texture, new TextureData(image));
      sceneTextures.set(meshSnapshot, texture);
    }
    return MaterialData.opaque(1.0, 1.0, 1.0).setRoughness(0.8).setBaseColorTexture(texture);
  }

  internal function previewGeometry(snapshot:String):GeometryData {
    var generated = generatedGeometry.get(snapshot);
    if (generated != null) return generated;
    if (snapshot.startsWith("materia.artifact-part/1:"))
      throw "Generated preview geometry is missing from its project source";
    throw "This scene stores CAD preview geometry in a format that is no longer supported";
  }

  internal function sharedPreviewGeometry(snapshot:Null<String>,
      entries:Map<String, EditorSceneRuntimeObject>,
      first:Array<EditorSceneObject>,
      second:Array<EditorSceneObject>,
      ?excludeId:String):Null<Geometry> {
    if (snapshot == null) return null;
    for (candidate in first.concat(second)) {
      if (candidate.id == excludeId || !ObjectKindRegistry.require(candidate.kind).hasGeneratedGeometry()
        || candidate.meshSnapshot != snapshot) {
        continue;
      }
      var runtime = entries.get(candidate.id);
      if (runtime != null && !runtime.geometry.isDisposed()) return runtime.geometry;
    }
    return null;
  }

  /**
   * What identifies the mesh of a plain box, to the micrometre; null for kinds whose mesh is not only their size.
   * Each mesh takes several of the limited number of GPU buffers, so a building's many equal panels share one.
   */
  internal static function boxKey(kind:String, width:Float, height:Float, depth:Float):Null<String> {
    if (!ObjectKindRegistry.require(kind).isPrimitive()) return null;
    return [for (size in [width, height, depth]) Math.round(size * 1.0e6)].join("/");
  }

  /** The meshes of the boxes in the scene by `boxKey`, without those showing runtime geometry instead. */
  internal function sharedBoxGeometry():Map<String, Geometry> {
    var result:Map<String, Geometry> = new Map();
    for (item in objects) {
      var key = boxKey(item.kind, item.width, item.height, item.depth);
      if (key == null || ownedRuntimeGeometry.exists(item.id)) continue;
      var runtime = bridge.runtime(item.id);
      if (runtime != null && !runtime.geometry.isDisposed()) result.set(key, runtime.geometry);
    }
    return result;
  }

  internal static function geometryKey(geometry:Geometry):String return std.Int64.toStr(geometry.id().get_value());

  /** The `geometryKey`s of what objects show, or get back when their runtime geometry is cleared. */
  internal function geometriesInUse():Map<String, Bool> {
    var result:Map<String, Bool> = new Map();
    for (runtime in bridge.entries()) {
      if (!runtime.geometry.isDisposed()) {
        result.set(geometryKey(runtime.geometry),
          true);
      }
    }
    for (original in runtimeOriginalGeometry) {
      if (!original.isDisposed()) result.set(geometryKey(original), true);
    }
    return result;
  }

  /** Disposes `geometry` unless an object still needs it: boxes of one size and generated parts share theirs. */
  internal function releaseGeometry(geometry:Geometry):Void {
    if (!geometry.isDisposed() && !geometriesInUse().exists(geometryKey(geometry))) geometry.dispose();
  }

  function addObject(id:String,
      label:String,
      x:Float,
      y:Float,
      z:Float,
      width:Float,
      height:Float,
      depth:Float,
      red:Float,
      green:Float,
      blue:Float,
      visible:Bool = true,
      collisionEnabled:Bool = true,
      dynamicBody:Bool = false,
      mass:Float = 1.0,
      kind:String = "rectangle",
      ?cadGraph:String,
      ?meshSnapshot:String):Void SceneObjectMutations.addObject(this,
    id,
    label,
    x,
    y,
    z,
    width,
    height,
    depth,
    red,
    green,
    blue,
    visible,
    collisionEnabled,
    dynamicBody,
    mass,
    kind,
    cadGraph,
    meshSnapshot);

  /** Builds loaded resources in bulk, then publishes all loaded nodes in one transaction. */
  function addObjects(data:Array<SceneObjectData>):Void SceneObjectMutations.addObjects(this, data);

  var extrusionPlacementValue:Null<app.editor.extrusion.ExtrusionPlacement> = null;
  public var extrusionPlacement:app.editor.extrusion.ExtrusionPlacement {
    get {
      var current = extrusionPlacementValue;
      if (current == null) {
        current = new app.editor.extrusion.ExtrusionPlacement(this);
        extrusionPlacementValue = current;
      }
      return current;
    }
  }
  public var extrusionTargetProvider:Null<(String) -> Null<app.editor.extrusion.ExtrusionPlacement.ExtrusionTarget>> =
    null;

  public function canCreate():Bool return part == null && objects.length < 10000;

  internal function allocateId(prefix:String = "rectangle"):String return model.allocateId(this, prefix);

  public function createRectangle():Bool return model.createDefault(this, "rectangle", "rectangle", "Create rectangle");

  public function createMountingPlate():Bool return model.createDefault(this,
    "cad-plate",
    "plate",
    "Create mounting plate");

  public function createBracket():Bool return model.createDefault(this, "cad-bracket", "bracket", "Create L bracket");

  public function createStockSimulation():Bool return model.createDefault(this,
    StockSimulationSession.KIND,
    "stock",
    "Create stock simulation");

  public function createWorker():Bool return model.createDefault(this, "human-worker", "worker", "Create worker");

  /** Replaces the authored worker payload in one undoable scene edit. */
  public function setWorkerData(id:String, worker:WorkerObjectData):Bool
    return SceneObjectMutations.setWorkerData(this, id, worker);

  /** Sets an authored worker's only editable rotation, about the floor normal. */
  public function setWorkerYaw(id:String, yaw:Float):Bool return SceneObjectMutations.setWorkerYaw(this, id, yaw);

  public function createCadPart():Bool return model.createDefault(this, "cad-part", "part", "Create CAD part");

  public function canCreateSketch():Bool {
    var item = object(selectedId);
    return item != null && ObjectKindRegistry.require(item.kind).supportsSketchEdit() && activeSketchEdit == null;
  }

  /** Start a blank sketch draft without adding an unevaluated feature to the document. */
  public function createSketch():Bool return ScenePickingAndSketch.createSketch(this);

  // ---- Sketch tools (the headless editor of cadkit.sketch.edit behind the viewport) ----

  /** The editor of the active sketch draft: tools, selection and the draft's undo history; null outside sketch edit. */
  @:borrowed public function sketchEditor():Null<cadkit.sketch.edit.SketchEditor> return sketchController.editor();

  /** Where the active sketch is in the scene (see `SketchSpace`), or null outside sketch edit. */
  public function sketchSpace():Null<cadkit.sketch.edit.SketchSpace> return sketchController.space();

  /** The draft's curves as display polylines within `deflection` sketch units, with how each is drawn. */
  public function sketchOverlay(deflection:Float):Array<app.editor.sketch.SketchOverlayCurve>
    return sketchController.overlay(deflection);

  /** Starts typing over a dimension's value on the canvas; keys then go to it (see `SketchEditor.beginDimensionEdit`). */
  public function sketchBeginDimensionEdit(id:String):Bool {
    final project = part;
    return project?.beginDimension(id) ?? sketchController.beginDimensionEdit(id);
  }

  public function sketchEditingDimension():Null<String> return sketchController.editingDimension();

  public function sketchDimensionText():String return sketchController.dimensionText();

  public function sketchDimensionError():String return sketchController.dimensionError();

  public function sketchHudFields():Array<cadkit.sketch.edit.HudField> return sketchController.hudFields();

  public function sketchHudFocus():Int return sketchController.hudFocus();

  public function sketchLabelOffset(id:String):Array<Float> return sketchController.labelOffset(id);

  public function sketchSetLabelOffset(id:String, x:Float, y:Float):Void sketchController.setLabelOffset(id, x,
    y);

  public function sketchSelectConstraint(id:String, additive:Bool = false):Bool
    return sketchController.selectConstraint(id, additive);

  public function sketchSelectedConstraints():ReadonlyArray<String> return sketchController.selectedConstraints();

  /** The draft's constraints laid out for display; `pixel` is sketch units per screen pixel. */
  public function sketchAnnotations(pixel:Float):Array<cadkit.sketch.edit.SketchAnnotation>
    return sketchController.annotations(pixel);

  /** A sketch command by name (see `SketchEditController.command`); `sketchMessage` says what it said. */
  public function sketchCommand(name:String, argument:String = ""):Bool
    return sketchController.command(name, argument);

  public function sketchMessage():String return sketchController.message;

  /** Sets the snapping grid of the active sketch: `metres` is the viewport grid's spacing in the scene. */
  public function sketchSetGrid(enabled:Bool, metres:Float):Void sketchController.setGrid(enabled, metres);

  public function sketchProjectionTool():Null<app.editor.sketch.ProjectGeometryTool> return sketchController.projectionTool();
  public function sketchToolName():Null<String> return sketchController.toolName();

  /** The revision the viewport watches to repaint the sketch overlay. */
  public function sketchRevision():Int return sketchDraftRevision;

  /** Changes when the active tool's preview does (not the draft): the viewport repaints for it. */
  public function sketchPreviewRevision():Int return sketchController.previewRevision;

  /** Activates a sketch tool by keymap action, e.g. "tool:line". */
  public function sketchSetTool(action:String):Bool return sketchController.setTool(action);

  /** A pointer event in sketch coordinates: phase 0 down, 1 move, 2 up; `pixel` is sketch units per screen pixel. */
  public function sketchPointer(phase:Int, x:Float, y:Float, pixel:Float, shift:Bool = false, ctrl:Bool = false,
      clicks:Int = 1):Bool return sketchController.pointer(phase, x, y, pixel, shift, ctrl, clicks);

  /** A key for the sketch scope (a tool letter, Escape, Enter, Delete, ctrl+z, ...); true when something used it. */
  public function sketchKey(name:String):Bool return sketchController.key(name);

  /**
   * A key pressed while sketching. When a double click on a dimension opened the draft, Enter also applies it and Escape
   * also closes it. Every other key goes to `sketchKey`.
   */
  public function sketchInput(name:String):Bool {
    final project = part;
    if (project == null || !project.editingOnlyDimension || (name != "Enter" && name != "Escape"))
      return sketchKey(name);
    project.finishDimension(name == "Enter");
    return true;
  }

  public function previewPattern(group:String, command:String, key:String, text:Null<String>):Void
    sketchController.previewPattern(group, command, key, text);

  public function sketchPreview():Null<cadkit.sketch.edit.SketchPreview> return sketchController.preview();

  public function sketchUndo():Bool return sketchController.undo();
  public function sketchRedo():Bool return sketchController.redo();

  public function canAddSketchDraftRectangle():Bool return sketchController.canAddRectangle();

  public function addSketchDraftRectangle():Bool return sketchController.addRectangle();

  public function beginSketchDraftPointDrag(pointId:String):Bool
    return ScenePickingAndSketch.beginSketchDraftPointDrag(this, pointId);

  /** Pulls the dragged sketch point towards (x, y) on the sketch plane, as far as the draft's constraints allow. */
  public function dragSketchDraftPoint(x:Float, y:Float):Bool
    return ScenePickingAndSketch.dragSketchDraftPoint(this, x, y);

  /** Ends a sketch point drag: `keep` makes the dragged shape the draft's, otherwise the draft is restored. */
  public function endSketchDraftPointDrag(keep:Bool):Void ScenePickingAndSketch.endSketchDraftPointDrag(this, keep);

  /** The draft point nearest (x, y) on the sketch plane within `radius`, from the current solution; null if none. */
  public function sketchDraftPointNear(x:Float, y:Float, radius:Float):Null<String>
    return ScenePickingAndSketch.sketchDraftPointNear(this, x, y, radius);

  public function addSketchDraftRectangleBetween(startX:Float,
      startY:Float, endX:Float, endY:Float):Bool return sketchController.addRectangleBetween(startX, startY, endX,
    endY);

  public function canClearSketchDraft():Bool return sketchController.canClearDraft();

  public function clearSketchDraft():Bool return sketchController.clearDraft();

  public function canCreateFaceSketch():Bool return SceneCadFeatures.canCreateFaceSketch(this);

  /** Create a face-attached sketch using the exact face selected in the viewport. */
  public function createFaceSketch():Bool return SceneCadFeatures.createFaceSketch(this);

  /** A sheet base uses an explicitly chosen stock and development rule. */
  public final sheetAuthoring = new app.editor.cad.SheetMetalAuthoring();

  public function createSheetBase(stock:SheetMaterial):Bool return SceneCadFeatures.createSheetBase(this, stock);

  public function selectedSheetFeature():Null<SheetFeature> return SceneCadFeatures.selectedSheetFeature(this);

  public function canCreateSheetFlange():Bool return SceneCadFeatures.canCreateSheetFlange(this);

  /** Persist the picked wall-side face; graph validation refuses unsuitable faces. */
  public function createSheetFlange(length:Millimetres, angle:Radians,
      radius:Millimetres):Bool return SceneCadFeatures.createSheetFlange(this, length, angle, radius);

  public function selectedSheetFlatPattern():FlatPattern return SceneCadFeatures.selectedSheetFlatPattern(this);

  public function setSelectedSheetFlatView(flat:Bool):Void SceneCadFeatures.setSelectedSheetFlatView(this, flat);

  /** Inspector descriptors read the current feature on every edit and use document history. */
  public function appendSheetProperties(result:Array<PropertyDescriptor>, id:String,
      prefix:String):Void ScenePropertyFields.appendSheetProperties(this, result, id, prefix);

  public function selectedSheetBends():ReadonlyArray<FlatBend> return SceneCadFeatures.selectedSheetBends(this);

  /** Export current developed geometry without changing the document or its history. */
  public function exportSelectedSheet(path:String, svg:Bool = false):Void SceneCadFeatures.exportSelectedSheet(this,
    path, svg);

  public function canCreateExtrusion():Bool return SceneCadFeatures.canCreateExtrusion(this);

  /** Add a default Z extrusion from the selected solved sketch. */
  public function createExtrusion():Bool return SceneCadFeatures.createExtrusion(this);

  public function setExtrusionDepth(id:String, featureId:Int, depth:Float):Void SceneCadFeatures.setExtrusionDepth(this,
    id, featureId, depth);

  public function canCreatePocket():Bool return SceneCadFeatures.canCreatePocket(this);

  /**
    The selected CAD feature's references that need a look: broken ones (ambiguous, lost, or made by a deleted feature),
    with the elements an ambiguous one could mean, and ones found again only by their shape.
   */
  public function selectedReferenceIssues():Array<CadReferenceIssue> return SceneReferenceRepair.selectedReferenceIssues(this);

  /** Point the selected feature's reference `referenceIndex` at its candidate `candidateIndex`, as one undoable edit. */
  public function repairSelectedReference(referenceIndex:Int,
      candidateIndex:Int):Bool return SceneReferenceRepair.repairSelectedReference(this, referenceIndex,
    candidateIndex);

  /** Point the selected feature's reference `referenceIndex` at the face or edge picked in the viewport (TN9). */
  public function repairSelectedReferenceWithPick(referenceIndex:Int):Bool return SceneReferenceRepair.repairSelectedReferenceWithPick(this,
    referenceIndex);

  /** A topological name in words, its feature tags shown as the features: a named step by its label, others as "box 1 › top". */
  public function elementLabel(id:String, name:String):String return SceneReferenceRepair.elementLabel(this, id, name);

  /** The picked face or edge of the selected part in words, or null when nothing is picked. */
  public function selectedElementLabel():Null<String> return SceneReferenceRepair.selectedElementLabel(this);

  /** Describe a broken support-face identity on the selected sketch feature. */
  public function selectedSketchSupportStatus():Null<String> return SceneReferenceRepair.selectedSketchSupportStatus(this);

  public function canRepairSelectedSketchSupportFace():Bool return SceneReferenceRepair.canRepairSelectedSketchSupportFace(this);

  /** Rebind the selected sketch to the explicitly picked support face. */
  public function repairSelectedSketchSupportFace():Bool return SceneReferenceRepair.repairSelectedSketchSupportFace(this);

  /** Cut the selected face-supported sketch through its source solid. */
  public function createPocket():Bool return SceneCadFeatures.createPocket(this);

  public function canCreateVerticalFillet():Bool return SceneCadFeatures.canCreateVerticalFillet(this);

  /** Fillet every straight edge parallel to world Z, preserving that query in the feature. */
  public function createVerticalFillet(radius:Float = 0.5):Bool return SceneCadFeatures.createVerticalFillet(this,
    radius);

  public function setFilletRadius(id:String, featureId:Int, radius:Float):Void SceneCadFeatures.setFilletRadius(this,
    id, featureId, radius);

  internal function addCadFeature(id:String, label:String, feature:Feature,
      publishAsOutput:Bool = true):Bool return SceneCadFeatures.addCadFeature(this, id, label, feature,
    publishAsOutput);

  @:borrowed internal function selectedCadFeature(id:String):Null<Feature> {
    var key = selectedFeatureKey;
    if (selectedId != id || key == null) return null;
    var pair = key.splitOnce(":feature:");
    if (pair == null || pair.before != id) return null;
    var index = (switch Int.parse(pair.after.trim()) {
      case Ok(v): (v:Null<Int>);
      case Err(_): null;
    });
    if (index == null) return null;
    try {
      return requireCadSession(id).document.featureAt(index);
    } catch (_:Exception) {
      return null;
    }
  }

  internal function selectCadFeature(id:String, feature:Feature):Int return SceneCadFeatures.selectCadFeature(this, id,
    feature);

  public function importStep(path:String, ?supplierId:String):Bool
    return SceneObjectMutations.importStep(this, path, supplierId);

  /** Insert a library part through the same membership edit used by authored CAD. */
  public function insertExtrusion(partId:String,
      length:Float,
      ?slotMate:machinekit.extrusion.ExtrusionMount.ExtrusionSlotMate):Bool
    return SceneObjectMutations.insertExtrusion(this, partId, length, slotMate);

  public function importSupplierHardware(path:String, productId:String):Bool
    return SceneObjectMutations.importSupplierHardware(this, path, productId);

  public function mountExtrusion(id:String, after:machinekit.extrusion.ExtrusionMount.ExtrusionSlotMate):Bool
    return SceneObjectMutations.mountExtrusion(this, id, after);

  public function setExtrusionLength(id:String, value:Float):Void
    SceneObjectMutations.setExtrusionLength(this, id, value);

  public function exportSelectedCad(path:String):Void SceneCadFeatures.exportSelectedCad(this, path);

  public function setBracketHoleRadius(id:String, value:Float):Void SceneCadFeatures.setBracketHoleRadius(this, id,
    value);

  public function setBracketWallThickness(id:String, value:Float):Void SceneCadFeatures.setBracketWallThickness(this,
    id, value);

  public function isCadPart(id:String):Bool {
    var item = object(id);
    return item != null && isCadKind(item.kind);
  }

  /** Whether the object has a body to collide or simulate: a CAD part only once it has a solid. */
  public function hasCollisionBody(id:String):Bool {
    return !isCadPart(id) || cadSession(id).collisionBounds != null;
  }

  public function hasCadOutput(id:String):Bool {
    var item = object(id);
    if (item == null || !isCadKind(item.kind)) return false;
    var output = requireCadSession(id).document.outputFeatureOrNull();
    return output != null && output.currentShape() != null;
  }

  public function canAddHoleOnSelectedFace():Bool return SceneCadFeatures.canAddHoleOnSelectedFace(this);

  public function addHoleOnSelectedFace(diameter:Float = 0.008):Bool return SceneCadFeatures.addHoleOnSelectedFace(this,
    diameter);

  public function duplicateSelected():Bool return part == null && model.duplicateSelected(this);

  public function deleteSelected():Bool {
    if (part != null) return false;
    if (extrusionPlacement.dependents(selectedId).length > 0)
      throw "Detach mounted accessories before deleting their profile";
    return model.deleteSelected(this);
  }

  public function refreshExtrusionMates():Void {
    if (extrusionPlacement.refresh()) publish();
  }

  public function setExtrusionSlotDistance(id:String, distance:Float):Void
    SceneObjectMutations.setExtrusionSlotDistance(this, id, distance);

  public function detachExtrusion(id:String):Bool return SceneObjectMutations.detachExtrusion(this, id);

  internal function changeObjects(label:String, after:Array<SceneObjectData>,
      selection:String):Bool return model.changeObjects(this,
    label,
    after,
    selection);

  internal function applyCadEdit(id:String,
      label:String, redo:(CadDocumentSession) -> Void, undo:(CadDocumentSession) -> Void):Bool {
    pendingChoice = null;
    return document.apply(new EditOperation(label,
      () -> runCadEdit(id, offeringChoice(id, label, redo, undo), undo),
      () -> runCadEdit(id, undo, redo)));
  }

  /** `redo`, which on failure keeps a pending choice when it made a reference newly ambiguous (TN7). */
  function offeringChoice(id:String,
      label:String, redo:(CadDocumentSession) -> Void,
      undo:(CadDocumentSession) -> Void):(CadDocumentSession) -> Void return SceneReferenceRepair.offeringChoice(this,
    id,
    label, redo, undo);

  /** The edit waiting for the user to say which element a reference means, as a message and candidate descriptions. */
  public function pendingReferenceChoice():Null<{message:String,
    candidates:Array<String>}> return SceneReferenceRepair.pendingReferenceChoice(this);

  /** Apply the pending edit with its reference pointed at candidate `candidate`, as one undoable edit. */
  public function resolvePendingReferenceChoice(candidate:Int):Bool return SceneReferenceRepair.resolvePendingReferenceChoice(this,
    candidate);

  /** Drop the pending choice, putting back what the failed edit left behind. */
  public function cancelPendingReferenceChoice():Void SceneReferenceRepair.cancelPendingReferenceChoice(this);

  /** Set any feature's named parameter (`slot.x`, `block.x`) as one undoable edit. */
  public function setCadFeatureParameter(id:String, featureId:Int, parameter:String,
      value:Float):Void SceneCadFeatures.setCadFeatureParameter(this, id, featureId, parameter, value);

  function runCadEdit(id:String, edit:(CadDocumentSession) -> Void, rollback:(CadDocumentSession) -> Void):Void
    ScenePickingAndSketch.runCadEdit(this, id, edit, rollback);

  internal function syncCadSession(id:String):Void ScenePickingAndSketch.syncCadSession(this, id);

  /** Refine preview meshes after they have had one frame to reach the viewport. */
  public function advanceCadMeshRefinement():Bool return ScenePickingAndSketch.advanceCadMeshRefinement(this);

  /** Timeline focus is not a face pick. Discard any previous sketch attachment target. */
  @:allow(app.cad.HxonPartProject) function partFocusChanged():Void {
    final project = part;
    if (project == null) return;
    if (select(project.focusedStep == null ? "scene" : project.objectId)) return;
    clearSelectedCadFace();
    refreshSelectionRevision();
  }

  internal function clearSelectedCadFace():Void ScenePickingAndSketch.clearSelectedCadFace(this);

  internal function refreshSelectionRevision():Void {
    selection.changed(this);
  }

  internal function markVisualChanged():Void {
    nextVisualRevision++;
    visualRevision = nextVisualRevision;
  }

  /**
   * Replaces a building's records and meshes, preserving stable nodes. A selected element that is gone leaves nothing
   * selected: the plan follows the selection, so any other element could bring another level to it.
   */
  public function replaceGeneratedGeometry(data:Array<SceneObjectData>, geometry:Map<String, GeometryData>):Void
    SceneObjectMutations.replaceGeneratedGeometry(this, data, geometry);

  @:allow(app.cad.HxonPartProject)
  function replacePartGeometry(item:SceneObjectData, meshes:Map<String, GeometryData>):Void
    SceneObjectMutations.replacePartGeometry(this, item, meshes);

  public function refreshGenerated(data:Array<SceneObjectData>,
      geometry:Map<String, GeometryData>,
      ?textures:Map<String, PatternTexture>,
      selectFirst:Bool = true):Void SceneObjectMutations.refreshGenerated(this, data, geometry, textures, selectFirst);

  /** Replaces the records. If the selected one is gone, `selectFirst` selects the first record, otherwise the scene. */
  public function reconcileRecords(data:Array<SceneObjectData>, selectFirst:Bool = true):Void
    SceneObjectMutations.reconcileRecords(this, data, selectFirst);

  internal function replaceObjects(data:Array<SceneObjectData>, selection:String):Void SceneReconciler.replace(this,
    data,
    selection);

  internal function remapSelectedCadFace(session:CadDocumentSession,
      priorFace:Null<Shape>,
      fingerprint:TopologyFingerprint):Int return ScenePickingAndSketch.remapSelectedCadFace(this,
    session,
    priorFace,
    fingerprint);

  public function setName(id:String, label:String):Void SceneObjectMutations.setName(this, id, label);

  /** The scene's objects in document order: a view, which later edits change. */
  public function items():ReadonlyArray<EditorSceneObject> return objects;

  /** Marks generated occurrences as pose-driven and supplies their joint properties. */
  public function configureAssemblyOccurrences(occurrenceIds:Array<String>,
      propertyProvider:Null<(String) -> Array<PropertyDescriptor>>,
      ?dragProvider:(String, Array<Float>) -> Null<SceneAssemblyDrag>):Void {
    assemblyDragProvider = dragProvider;
    kinematicOccurrences.clear();
    if (occurrenceIds != null) {
      for (id in occurrenceIds) {
        if (id == null || id == "") throw "Assembly occurrence IDs must be non-empty";
        var sceneId = app.editor.viewport.ViewportPresentation.isAssemblyObject(id) ? id : ProjectSceneId.of(id);
        kinematicOccurrences.set(sceneId, true);
      }
    }
    assemblyPropertyProvider = propertyProvider;
    selection.changed(this);
  }

  /**
   * Starts an IK drag of a joint-driven occurrence from `worldPoint` (metres), or null when the
   * occurrence cannot be dragged (not joint-driven, or no movable joint above it).
   */
  public function beginAssemblyDrag(id:String,
      worldPoint:Array<Float>):Null<SceneAssemblyDrag> return (assemblyDragProvider == null
    || !kinematicOccurrences.exists(id)) ? null : assemblyDragProvider(id,
    worldPoint);

  public function surfaceHitRayWithView(view:SceneView,
      originX:Float,
      originY:Float,
      originZ:Float,
      directionX:Float,
      directionY:Float,
      directionZ:Float):Null<Array<Float>> return ScenePickingAndSketch.surfaceHitRayWithView(this,
    view,
    originX,
    originY,
    originZ,
    directionX,
    directionY,
    directionZ);

  /** As `pickRayWithView`, with the world point that was hit (metres). */
  public function pickHitRayWithView(view:SceneView,
      originX:Float,
      originY:Float,
      originZ:Float,
      directionX:Float,
      directionY:Float,
      directionZ:Float, edgeAngularTolerance:Float = 0):{
        edge:Bool,
        face:Int,
        id:String,
        x:Float,
        y:Float,
        z:Float
      } return ScenePickingAndSketch.pickHitRayWithView(this,
    view,
    originX,
    originY,
    originZ,
    directionX,
    directionY,
    directionZ,
    edgeAngularTolerance);

  /** A joint owns a generated occurrence's pose; direct object moves are unavailable. */
  public function canMoveObject(id:String):Bool return !viewOnly && !id.startsWith("hxon:") && part == null
    && object(id) != null && !kinematicOccurrences.exists(id)
    && !extrusionPlacement.isMounted(id);

  /** Rebuilds selected-object descriptors after project-owned assembly settings change. */
  public function refreshAssemblyProperties():Void {
    if (assemblyPropertyProvider == null) return;
    selection.changed(this);
  }

  /** Apply a full FK result as one native scene transaction. Positions are geometry-centre poses. */
  public function setAssemblyOccurrenceTransforms(transforms:Array<{
    id:String,
    x:Float,
    y:Float,
    z:Float,
    rotation:Array<Float>
  }>):Void SceneObjectMutations.setAssemblyOccurrenceTransforms(this, transforms);

  public function object(id:String):Null<EditorSceneObject> {
    if (id == null) return null;
    // Subscribe callers to membership revisions without tracking per-object fields.
    _ = objectMembershipRevision;
    return objectIndex.get(id);
  }

  @:allow(tests.DepthCapture) internal function runtimeFor(id:String):EditorSceneRuntimeObject {
    var value = bridge.runtime(id);
    if (value == null) throw "Missing runtime scene node: " + id;
    return value;
  }

  public function info(id:String):SceneNode {
    refreshPresentationIfStale();
    var item = object(id);
    if (item == null) throw "Unknown scene object: " + id;
    var value = snapshot.findNode(runtimeFor(id).node);
    if (value == null) throw "Missing scene node: " + id;
    return value;
  }

  /** Creating thread and detail nodes publishes a new snapshot. Do this before
      the first tracked viewport paint for generated CAD scenes. */
  public function prepareCadDetails():Void presentation.threads.ensure(this);

  var liveDisplayClock:Float = -1;

  public function hasLiveDisplays():Bool return presentation.threads.hasLiveDisplays();

  /** Lets the displays on the scene's models draw their next picture; true when any changed and the view needs a frame. */
  public function advanceLiveDisplays(controls:app.editor.machine.LiveControls):Bool {
    var now = std.time.Clock.unixTime();
    if (liveDisplayClock < 0) liveDisplayClock = now;
    return presentation.threads.advance(this, ((now - liveDisplayClock) * 1000).toInt(), controls);
  }

  /** Problems with the live displays (a missing driver, one that throws) since they were last taken; each is told once. */
  public function takeLiveDisplayNotices():Array<String> return presentation.threads.takeNotices();

  /** The moves the live displays' devices asked of the model since they were last taken (see `LiveDisplaySource.takeJogs`). */
  public function takeLiveJogs():Array<materia.project.LiveDisplay.LiveJog> return presentation.threads.takeJogs();

  public function renderSnapshot():SceneSnapshot {
    refreshPresentationIfStale();
    return snapshot;
  }

  /**
   * Builds the derived nodes that the scene's current content and source selection need: cosmetic threads, surface details
   * and source face overlays. This publishes the scene, so an owner calls it before a UI frame builds; render views and
   * snapshots only read, because a paint may not write.
   */
  public function prepareFrame(cosmeticThreads:Bool = true):Void presentation.prepareFrame(this, cosmeticThreads);

  public function translucentViewMaterial():Material return presentation.translucentViewMaterial;

  public function configureRenderView(view:SceneView,
      viewProjection:Transform,
      ?poses:Array<SimulationPoseVisual>,
      ?hoveredId:String,
      hoveredFaceIndex:Int = -1,
      ?collisions:Array<SceneCollisionPair>,
      cosmeticThreads:Bool = true):SceneView return presentation.configureRenderView(this,
    view,
    viewProjection,
    poses,
    hoveredId,
    hoveredFaceIndex,
    collisions,
    cosmeticThreads);

  /** A sensor's view: the presentation's live poses, without any editor highlight. */
  public function configureSensorView(view:SceneView, poses:Array<SimulationPoseVisual>):SceneView
    return presentation.configureSensorView(view, poses);

  public function selectRayWithView(view:SceneView,
      originX:Float,
      originY:Float,
      originZ:Float,
      directionX:Float,
      directionY:Float,
      directionZ:Float,
      edgeAngularTolerance:Float = 0.0, toggle:Bool = false):String return ScenePickingAndSketch.selectRayWithView(this,
    view,
    originX,
    originY,
    originZ,
    directionX,
    directionY,
    directionZ,
    edgeAngularTolerance,
    toggle);

  /** `pickRayWithView` that also selects what it hit and records the picked face (the read-only viewport's click). */
  public function selectPickedRayWithView(view:SceneView,
      originX:Float,
      originY:Float,
      originZ:Float,
      directionX:Float,
      directionY:Float,
      directionZ:Float,
      edgeAngularTolerance:Float = 0.0):String return ScenePickingAndSketch.selectPickedRayWithView(this,
    view,
    originX,
    originY,
    originZ,
    directionX,
    directionY,
    directionZ,
    edgeAngularTolerance);

  public function pickRayWithView(view:SceneView,
      originX:Float,
      originY:Float,
      originZ:Float,
      directionX:Float,
      directionY:Float,
      directionZ:Float,
      edgeAngularTolerance:Float = 0.0):String return ScenePickingAndSketch.pickRayWithView(this,
    view,
    originX,
    originY,
    originZ,
    directionX,
    directionY,
    directionZ,
    edgeAngularTolerance);

  internal static function poseTransform(position:Array<Float>, rotation:Array<Float>, ?target:Transform):Transform {
    if (position == null
      || position.length != 3 || rotation == null || rotation.length != 4) {
      throw "Invalid presentation pose";
    }
    var rigid = Transform3.fromArrays(position, rotation);
    return target?.setRigidTransform(rigid) ?? Transform.fromRigidTransform(rigid);
  }

  internal static function objectTransform(x:Float,
      y:Float, z:Float, rotation:Null<Array<Float>>):Transform return rotation == null
    ? Transform.identity().translated(x,
    y,
    z) : poseTransform([
      x,
      y,
      z
    ],
    rotation);

  internal static function sameRotation(left:Null<Array<Float>>, right:Null<Array<Float>>):Bool {
    if (left == null || right == null) return left == right;
    if (left.length != 4 || right.length != 4) return false;
    for (index in 0...4) {
      if (left[index] != right[index]) return false;
    }
    return true;
  }

  public function select(id:String):Bool return selection.select(this, id);

  public function treeSelectionKey():String {
    var key = selectedFeatureKey;
    return key ?? selectedId;
  }

  public function selectTreeKey(key:String):Bool {
    final project = part;
    if (project != null && (key == "scene" || key == project.objectId) && project.focusPickedFace(-1)) {
      clearSelectedCadFace();
      if (!selection.selectTreeKey(this, key)) refreshSelectionRevision();
      return true;
    }
    return selection.selectTreeKey(this, key);
  }

  public function cadFeatureNames(id:String):Array<String> return ScenePickingAndSketch.cadFeatureNames(this, id);

  public function cadFeatureCount(id:String):Int return ScenePickingAndSketch.cadFeatureCount(this, id);

  /** A tree row's text: the feature's label (or its type), led by its group; suppressed and rolled-back steps say so. */
  public function cadFeatureNameAt(id:String, index:Int):String
    return ScenePickingAndSketch.cadFeatureNameAt(this, id, index);

  /** Whether the generated part owning step `sourceId` can be shown as it stood after that step. */
  public function canRollBackToStep(sourceId:String):Bool
    return ScenePickingAndSketch.canRollBackToStep(this, sourceId);

  /** Show the part as it stood after step `sourceId`. View state: no undo entry, nothing saved. */
  public function rollBackToStep(sourceId:String):Bool return ScenePickingAndSketch.rollBackToStep(this, sourceId);

  /** Whether the generated part behind scene object `objectId` is rolled back. */
  public function isHistoryRolledBack(objectId:String):Bool return histories.has(objectId)
    && histories.session(objectId).document.rollbackIndex >= 0;

  public function rollHistoryForward(objectId:String):Bool
    return ScenePickingAndSketch.rollHistoryForward(this, objectId);

  /** A history row other than the one the view already ends at is selected. */
  public function canRollBackToSelectedFeature():Bool
    return ScenePickingAndSketch.canRollBackToSelectedFeature(this);

  /** Show the part as it stood after the selected feature. View state: it adds nothing to undo history and is not saved. */
  public function rollBackToSelectedFeature():Bool return ScenePickingAndSketch.rollBackToSelectedFeature(this);

  public function canRollForward():Bool return ScenePickingAndSketch.canRollForward(this);

  public function rollForward():Bool return ScenePickingAndSketch.rollForward(this);

  public function canBeginSelectedSketchEdit():Bool return ScenePickingAndSketch.canBeginSelectedSketchEdit(this);

  public function beginSelectedSketchEdit():Bool return ScenePickingAndSketch.beginSelectedSketchEdit(this);

  internal function openCadSketch(id:String, session:CadSketchEditSession, plane:Plane):Void
    ScenePickingAndSketch.openCadSketch(this, id, session, plane);

  function closeCadSketch():Void ScenePickingAndSketch.closeCadSketch(this);

  public function hasActiveSketchEdit():Bool return sketchController.editor() != null;

  public function sketchSupportsCommand(name:String, argument:String = ""):Bool
    return sketchController.supportsCommand(name, argument);

  public function sketchSupportsTool(name:String):Bool return sketchController.supportsTool(name);

  public function sketchRemoval():Null<cadkit.sketch.edit.ContourRemoval> return sketchController.removal();

  function restoreSketchDraft(owner:SceneObjectData):Void ScenePickingAndSketch.restoreSketchDraft(this, owner);

  function sketchDraftFeatureIndex(draft:CadSketchEditSession):Int
    return ScenePickingAndSketch.sketchDraftFeatureIndex(this, draft);

  public function sketchDraftPlane():Null<Plane> return sketchController.plane();

  public function sketchDraftSnapshot():Null<ConstrainedSketch> return sketchController.snapshot();

  public function sketchDraftSolution():Null<SolvedSketch> return sketchController.solution();

  public function canApplySelectedSketchEdit():Bool {
    if (part != null) return part?.editingSketch == true && sketchEditingDimension() == null && sketchRemoval() == null;
    return sketchController.canApply();
  }

  public function sketchEditSummary():Null<String> return sketchController.summary();

  public function cancelSelectedSketchEdit():Bool return ScenePickingAndSketch.cancelSelectedSketchEdit(this);

  public function applySelectedSketchEdit():Bool return ScenePickingAndSketch.applySelectedSketchEdit(this);

  public function selectAtXY(x:Float, y:Float):String return ScenePickingAndSketch.selectAtXY(this, x, y);

  public function selectAtRay(originX:Float,
      originY:Float,
      originZ:Float,
      directionX:Float,
      directionY:Float,
      directionZ:Float):String return ScenePickingAndSketch.selectAtRay(this,
    originX,
    originY,
    originZ,
    directionX,
    directionY,
    directionZ);

  @:allow(app.cad.HxonPartProject)
  function showPartEdges(id:String, indices:Array<Int>):Void ScenePickingAndSketch.showPartEdges(this, id, indices);

  function selectHit(hit:PickResult, toggle:Bool = false):String
    return ScenePickingAndSketch.selectHit(this, hit, toggle);

  /** The face recorded by the last click on the selected part, or null. */
  public var pickedFace:Null<PickedFace> {
    get return selection.pickedFace;
  }

  public function context():CommandContext {
    return new CommandContext(document,
      selectedId == "scene" ? [] : [selectedId],
      "scene-viewport",
      null,
      "scene-editor");
  }

  /** Orthographic world-space picking against the same published geometry. */
  public function pick(x:Float, y:Float):String return ScenePickingAndSketch.pick(this, x, y);

  /** Pick the object and CAD face used by the viewport hover presentation. */
  public function hoverHit(x:Float, y:Float):{id:String, faceIndex:Int} return ScenePickingAndSketch.hoverHit(this, x,
    y);

  /** Perspective variant of hoverHit, using the same presented geometry. */
  public function hoverHitRay(originX:Float,
      originY:Float,
      originZ:Float,
      directionX:Float,
      directionY:Float,
      directionZ:Float):{
        id:String,
        faceIndex:Int
      } return ScenePickingAndSketch.hoverHitRay(this, originX, originY, originZ, directionX, directionY, directionZ);

  /**
   * Hover hit against a presentation view. Use this while a simulation poses the scene: the plain
   * variant tests the authored placement, so the cursor would meet geometry that is no longer there.
   */
  public function hoverHitRayWithView(view:SceneView,
      originX:Float,
      originY:Float,
      originZ:Float,
      directionX:Float,
      directionY:Float,
      directionZ:Float):{
        id:String,
        faceIndex:Int
      } return ScenePickingAndSketch.hoverHitRayWithView(this,
    view,
    originX,
    originY,
    originZ,
    directionX,
    directionY,
    directionZ);

  internal function ensureFaceHoverPresentation(id:String, faceIndex:Int):Void presentation.ensureFaceHover(this, id,
    faceIndex);

  public function pickRay(originX:Float,
      originY:Float,
      originZ:Float,
      directionX:Float,
      directionY:Float,
      directionZ:Float):String return ScenePickingAndSketch.pickRay(this,
    originX,
    originY,
    originZ,
    directionX,
    directionY,
    directionZ);

  public function setPosition(id:String, axis:Int, value:Float):Void
    SceneObjectMutations.setPosition(this, id, axis, value);

  /** Updates both planar coordinates atomically; used for live viewport previews. */
  public function setPositionXY(id:String, x:Float, y:Float):Void SceneObjectMutations.setPositionXY(this, id, x, y);

  /** Records a move whose final position has already been applied as a drag preview. */
  public function recordMove(id:String, fromX:Float, fromY:Float, toX:Float, toY:Float):Bool
    return SceneObjectMutations.recordMove(this, id, fromX, fromY, toX, toY);

  public function noteSemanticAction(action:String, data:Any):Void {
    var observer = onSemanticAction;
    if (observer != null) observer(action, data);
  }

  public function nudgeSelected(deltaX:Float, deltaY:Float):Bool
    return SceneObjectMutations.nudgeSelected(this, deltaX, deltaY);

  internal static inline function finiteCoordinate(value:Float):Bool return value.isFinite()
    && Math.abs(value) <= 1000000;

  public function isVisible(id:String):Bool {
    var item = object(id);
    return item != null && app.editor.viewport.SceneVisibility.shown(item.visible, item.hiddenBy);
  }

  public function setVisible(id:String, visible:Bool):Void SceneObjectMutations.setVisible(this, id, visible);

  public function setDimensions(id:String, width:Float, height:Float, ?depth:Float):Void
    SceneObjectMutations.setDimensions(this, id, width, height, depth);

  public function setCadParameter(id:String, name:String, value:Float):Void
    SceneObjectMutations.setCadParameter(this, id, name, value);

  public function setColour(id:String, red:Float, green:Float, blue:Float):Void
    SceneObjectMutations.setColour(this, id, red, green, blue);

  public function setFinish(id:String, finish:Appearance):Void SceneObjectMutations.setFinish(this, id, finish);

  /** Generated source appearance for a project occurrence; remains stable across authored edits. */
  public function configureComponentFinishes(baseline:Array<SceneObjectData>):Void {
    componentFinishes.clear();
    for (item in baseline) componentFinishes.set(item.id, item);
    selection.changed(this);
  }

  public function resetComponentFinish(id:String):Void SceneObjectMutations.resetComponentFinish(this, id);

  function setObjectAppearance(item:EditorSceneObject,
      red:Float, green:Float, blue:Float, finish:Null<Appearance>):Void
    SceneObjectMutations.setObjectAppearance(this, item, red, green, blue, finish);

  internal function publish(?updatedNodes:Array<NodeId>, physicsChanged:Bool = true, ?changes:ChangeSet,
      poseOnly:Bool = false):Void {
    if (!poseOnly) contentRevision++;
    if (changes == null) requireRenderRefresh();
    else queueRenderChanges(changes);
    if (extrusionPlacement.refresh()) updatedNodes = null;
    nextRevision++;
    revision = nextRevision;
    markVisualChanged();
    if (physicsChanged) {
      nextEnvironmentRevision++;
      environmentRevision = nextEnvironmentRevision;
    }
    rebuildPresentation(updatedNodes);
  }

  public function hasWorkerVisual(id:String):Bool return workerVisuals.exists(id);

  /** The character nodes under worker `id`, which go with it when it is removed. */
  public function workerVisualNodes(id:String):Array<NodeId> {
    var visual = workerVisuals.get(id);
    return visual?.nodes() ?? [];
  }

  public function setWorkerVisualsVisible(visible:Bool):Void
    SceneObjectMutations.setWorkerVisualsVisible(this, visible);

  /** Keeps each worker's idle mesh attached to its authored scene node. */
  public function syncWorkerVisuals():Void SceneObjectMutations.syncWorkerVisuals(this);

  /** The SceneKit scene, for runtime-only content that is not part of the document. */
  public function runtimeContentScene():Scene return scene;

  /**
   * UI-side picking identity for independently transformed runtime nodes.
   * Their creator owns the native nodes and removes these mappings on retire.
   */
  public function setRuntimeNodeSource(node:NodeId, source:Null<String>):Void {
    var key = SceneBridge.nodeKey(node);
    if (source == null) {
      bridge.unmapNode(node);
      runtimeSources.remove(key);
    } else {
      runtimeFor(source);
      bridge.mapNode(node, source);
      runtimeSources.set(key, {node: node, source: source});
    }
  }

  public function runtimeNodesForSource(source:String):Array<NodeId>
    return [for (entry in runtimeSources) if (entry.source == source) entry.node];

  /**
   * Publishes per-frame changes to runtime-only nodes, such as an animated
   * character. Document and environment revisions stay unchanged, so UI caches
   * and simulation remain valid while the viewport re-renders.
   */
  public function publishRuntimeNodes(nodes:Array<NodeId>, ?changes:ChangeSet):Void {
    if (changes == null) requireRenderRefresh();
    else queueRenderChanges(changes);
    markVisualChanged();
    rebuildPresentation(nodes);
  }

  internal function queueRenderChanges(changes:ChangeSet):Void presentation.queueRenderChanges(changes);

  function requireRenderRefresh():Void presentation.requireRenderRefresh();

  public function takeRenderChanges():Null<ChangeSet> return presentation.takeRenderChanges();

  internal function refreshPresentationIfStale():Void presentation.refreshIfStale(this);

  function rebuildPresentation(?updatedNodes:Array<NodeId>):Void presentation.rebuild(this, updatedNodes);

  internal function failIfInjected(point:String):Void {
    var injector = failureInjection;
    if (injector != null) injector(point);
  }

  public function properties():Array<PropertyDescriptor> return ScenePropertyProvider.build(this);

  internal function appendSketchDraftProperties(result:Array<PropertyDescriptor>,
      draft:CadSketchEditSession, prefix:String):Void ScenePropertyFields.appendSketchDraftProperties(this, result,
    draft, prefix);

  internal function dimensionProperty(id:String, axis:Int,
      prefix:String):PropertyDescriptor return ScenePropertyFields.dimensionProperty(this, id, axis, prefix);

  internal function cadProperty(id:String, name:String, label:String, signed:Bool,
      prefix:String):PropertyDescriptor return ScenePropertyFields.cadProperty(this, id, name, label, signed, prefix);

  internal function bracketProperty(id:String,
      key:String,
      label:String,
      read:(CadBracketModel) -> Float,
      write:(Float) -> Void,
      prefix:String):PropertyDescriptor return ScenePropertyFields.bracketProperty(this, id, key, label, read, write,
    prefix);

  internal function extrusionDepthProperty(id:String, featureId:Int,
      prefix:String):PropertyDescriptor return ScenePropertyFields.extrusionDepthProperty(this, id, featureId, prefix);

  internal function filletRadiusProperty(id:String, featureId:Int,
      prefix:String):PropertyDescriptor return ScenePropertyFields.filletRadiusProperty(this, id, featureId, prefix);

  internal function boolProperty(id:String,
      key:String,
      label:String,
      read:(EditorSceneObject) -> Bool,
      category:String,
      prefix:String):PropertyDescriptor return ScenePropertyFields.boolProperty(this, id, key, label, read, category,
    prefix);
  internal function numberProperty(id:String,
      key:String,
      label:String,
      read:(EditorSceneObject) -> Float,
      min:Float,
      max:Float,
      unit:String,
      category:String,
      prefix:String):PropertyDescriptor return ScenePropertyFields.numberProperty(this, id, key, label, read, min, max,
    unit, category, prefix);

  internal function requiredObject(id:String):EditorSceneObject {
    var item = object(id);
    if (item == null) throw "Unknown scene object: " + id;
    return item;
  }

  internal static function boxGeometry(width:Float, height:Float, depth:Float):GeometryData {
    return GeometryData.box(width, height, depth);
  }

  /** Geometry of kinds without CAD or generated sources: a stock simulation's stock, else a box. */
  internal function plainGeometry(id:String, kind:String, width:Float,
      height:Float, depth:Float):GeometryData return SceneRuntimeGeometry.plainGeometry(this, id, kind, width, height,
    depth);

  /** The simulation of stock-simulation object `id`. */
  @:borrowed public function stockSimulation(id:String):StockSimulationSession return SceneRuntimeGeometry.stockSimulation(this,
    id);

  /** Shows the stock after the first `position` moves of its program. View state: not undoable. */
  public function setStockSimulationPosition(id:String,
      position:Int):Void SceneRuntimeGeometry.setStockSimulationPosition(this, id, position);

  public function setStockSimulationColouring(id:String,
      mode:String):Void SceneRuntimeGeometry.setStockSimulationColouring(this, id, mode);

  /**
    Shows `data` as object `id`'s geometry, such as stock a simulated machine is cutting. View
    state: not undoable and not saved. The first call gives the object a geometry of its own, since
    generated parts can share theirs; later calls update it in place.
   **/
  public function setRuntimeGeometry(id:String, data:GeometryData):Void SceneRuntimeGeometry.setRuntimeGeometry(this,
    id, data);

  /** Publishes related display geometry updates with one snapshot and spatial-index refresh. */
  public function setRuntimeGeometries(changed:Map<String, GeometryData>):Void SceneRuntimeGeometry.setRuntimeGeometries(this,
    changed);

  /** Gives object `id` its own geometry back, ending `setRuntimeGeometry` and `setRuntimeGeometryParts`. */
  public function clearRuntimeGeometry(id:String):Void SceneRuntimeGeometry.clearRuntimeGeometry(this, id);

  /** The part nodes of object `id`'s runtime geometry, which go with it when it is removed. */
  public function runtimePartNodes(id:String):Array<NodeId> return SceneRuntimeGeometry.runtimePartNodes(this, id);

  /**
    Forgets runtime geometry of objects the reconciler removed or gave new geometry: their part
    nodes and owned geometry went with that change; what is left unused is released.
   **/
  public function pruneRuntimeGeometry():Void SceneRuntimeGeometry.pruneRuntimeGeometry(this);

  /**
    Shows object `id` as `count` parts, such as the chunks of stock a simulated machine is cutting:
    the parts in `changed` (part index to geometry) are replaced and the rest kept, so only what
    changed is uploaded. Each part is a child node in the object's frame that picks as the object,
    whose own geometry is hidden meanwhile. View state, like `setRuntimeGeometry`.
   **/
  public function setRuntimeGeometryParts(id:String, count:Int,
      changed:Map<Int, GeometryData>):Void SceneRuntimeGeometry.setRuntimeGeometryParts(this, id, count, changed);

  /** Move/scale cached display geometry without replacing its mesh or authored/physics pose. */
  public function setRuntimeGeometryPartTransform(id:String, index:Int,
      transform:Transform):Void SceneRuntimeGeometry.setRuntimeGeometryPartTransform(this, id, index, transform);

  /** Moves parts of several objects, by object id and part index, with one snapshot and spatial-index refresh. */
  public function setRuntimeGeometryPartTransforms(changed:Map<String, Map<Int, Transform>>):Void SceneRuntimeGeometry.setRuntimeGeometryPartTransforms(this,
    changed);

  /** Releases simulations whose objects are gone or are no longer simulations. */
  internal function pruneStockSimulations():Void SceneRuntimeGeometry.pruneStockSimulations(this);

  internal static inline function validDimension(value:Float):Bool return value.isFinite()
    && value >= 0.000001 && value <= 1000000.0;

  internal static inline function validColour(value:Float):Bool return value.isFinite()
    && value >= 0.0 && value <= 1.0;

  internal static function encodeColour(red:Float, green:Float,
      blue:Float):String return ("#" + std.text.Format.hex(Math.round(red * 255),
    2) + std.text.Format.hex(Math.round(green * 255),
    2) + std.text.Format.hex(Math.round(blue * 255),
    2)).toUpperCase();

  internal static function decodeColour(value:String):Null<Array<Float>> {
    if (value == null || !value.startsWith("#")) return null;
    final bytes = value.utf8Bytes();
    if (bytes.length != 7) return null;
    var channels:Array<Float> = [];
    for (offset in [1, 3, 5]) {
      for (index in 0...2) {
        var code = bytes.get(offset + index);
        if (!((code >= 48 && code <= 57) || (code >= 65 && code <= 70) || (code >= 97 && code <= 102))) return null;
      }
      var pair = value.slice(bytes.textIndex(offset), bytes.textIndex(offset + 2));
      var parsed:Null<Int> = switch Int.parse(pair, 16) {
        case Ok(v): v;
        case Err(_): null;
      };
      if (parsed == null) return null;
      channels.push(parsed / 255.0);
    }
    return channels;
  }

  internal function positionProperty(id:String, axis:Int,
      prefix:String):PropertyDescriptor return ScenePropertyFields.positionProperty(this, id, axis, prefix);

  public function records():Array<SceneObjectData> return model.records();

  /** Save boundary: serialize each live authored CAD document only when requested. */
  public function recordsForSave():Array<SceneObjectData> {
    var result = records();
    for (record in result) {
      if (isCadKind(record.type)) record.cadGraph = currentCadGraph(record.id);
    }
    var draft = activeSketchEdit;
    if (draft != null) {
      var featureIndex = sketchDraftFeatureIndex(draft);
      var foundOwner = false;
      for (record in result) {
        if (record.id == activeSketchObjectId) {
          record.sketchDraft = SketchDraftCodec.encode(draft.sketch.snapshot(), featureIndex);
          foundOwner = true;
        }
      }
      if (!foundOwner) throw "sketch draft owner is no longer in the scene";
    }
    return result;
  }

  public function hasUnsavedSketchDraftChanges():Bool {
    if (part?.hasDraftChanges == true) return true;
    var present = activeSketchEdit != null;
    return present != savedSketchDraftPresent || (present && sketchDraftRevision != savedSketchDraftRevision);
  }

  public function markSaved():Void {
    savedSketchDraftPresent = activeSketchEdit != null;
    savedSketchDraftRevision = sketchDraftRevision;
  }

  public function currentCadGraph(id:String):String return requireCadSession(id).encode();

  public function cadSession(id:String):CadDocumentSession return requireCadSession(id);

  public function cadParameters(id:String):CadPlateParameters return cadPlateModel(id).parameters();

  public function diagnosticState():JsonValue {
    return CanonicalJson.toJsonValue({
      objects: [for (item in objects) {
        id: item.id, label: item.label, x: item.x, y: item.y, visible: item.visible
      }],
      selectedId: selectedId,
      revision: revision,
      canUndo: document.canUndo,
      canRedo: document.canRedo,
      dirty: document.isDirty || hasUnsavedSketchDraftChanges()
    });
  }

  public function dispose():Void {
    if (disposed) return;
    disposed = true;
    cadDisplayGeometry.clear();
    histories.clear();
    insertionPreview.dispose(this);
    presentation.sourceFaces.dispose(this);
    presentation.threads.dispose(this);
    for (visual in workerVisuals) visual.dispose(scene, false);
    workerVisuals.clear();
    for (session in stockSimulations) session.dispose();
    for (geometry in ownedRuntimeGeometry) geometry.dispose();
    ownedRuntimeGeometry.clear();
    for (parts in runtimeParts) {
      for (geometry in parts.geometries) geometry.dispose();
    }
    runtimeParts.clear();
    stockSimulations.clear();
    var changes = pendingRenderChanges;
    changes?.dispose();
    pendingRenderChanges = null;
    closeCadSketch();
    var face = selectedCadFace;
    if (face != null) {
      face.close();
      selection.selectedCadFace = null;
    }
    for (session in cadSessions) session.close();
    cadSessions = new Map();
    spatial.dispose();
    snapshot.dispose();
    bridge.dispose();
  }

  internal function createCadSession(graph:Null<String>,
      width:Float, height:Float, depth:Float, kind:String = "cad-plate"):CadDocumentSession {
    var result = ObjectKindRegistry.require(kind).createCadSession(graph, width, height, depth);
    if (result == null) throw "Object kind has no CAD session: " + kind;
    return result;
  }

  internal function cadPlateModel(id:String):CadPlateModel
    return requireCadSession(id).model as? CadPlateModel
      ?? throw new Exception('Expected CadPlateModel for "$id"');

  internal function cadBracketModel(id:String):CadBracketModel
    return requireCadSession(id).model as? CadBracketModel
      ?? throw new Exception('Expected CadBracketModel for "$id"');

  internal static function isCadKind(kind:String):Bool {
    var provider = ObjectKindRegistry.find(kind);
    return provider != null && provider.isCad();
  }

  internal static function isFaceHoverKind(kind:String):Bool {
    var provider = ObjectKindRegistry.find(kind);
    return provider != null && provider.supportsFaceHover();
  }

  internal function requireCadSession(id:String):CadDocumentSession {
    var result = cadSessions.get(id);
    if (result == null) throw "CAD document session is unavailable for: " + id;
    return result;
  }

}

class EditorSceneObject implements Observable {
  public final id:String;
  public var label:String;
  public var kind:String;
  public var width:Float;
  public var height:Float;
  public var depth:Float;
  public var collisionEnabled:Bool;
  public var dynamicBody:Bool;
  public var mass:Float;
  public var red:Float;
  public var green:Float;
  public var blue:Float;
  public var appearance:Null<Appearance>;
  public var materialId:Null<String>;
  public var cadGraph:Null<String>;
  public var meshSnapshot:Null<String>;
  public var worker:Null<WorkerObjectData>;
  public var rotation:Null<Array<Float>>;
  public var x:Float;
  public var y:Float;
  public var z:Float;
  public var visible:Bool;
  public var hiddenBy:Array<String>;
  public function new(id:String,
      label:String,
      kind:String,
      width:Float,
      height:Float,
      depth:Float,
      collisionEnabled:Bool,
      dynamicBody:Bool,
      mass:Float,
      red:Float,
      green:Float,
      blue:Float,
      ?cadGraph:String,
      x:Float = 0,
      y:Float = 0,
      z:Float = 0,
      visible:Bool = true,
      ?meshSnapshot:String,
      ?rotation:Array<Float>,
      ?appearance:Appearance,
      ?materialId:String,
      ?hiddenBy:Array<String>) {
    this.id = id;
    this.label = label;
    this.kind = kind;
    this.width = width;
    this.height = height;
    this.depth = depth;
    this.collisionEnabled = collisionEnabled;
    this.dynamicBody = dynamicBody;
    this.mass = mass;
    this.red = red;
    this.green = green;
    this.blue = blue;
    this.appearance = appearance;
    this.materialId = materialId;
    this.cadGraph = cadGraph;
    this.meshSnapshot = meshSnapshot;
    this.rotation = rotation;
    this.x = x;
    this.y = y;
    this.z = z;
    this.visible = visible;
    this.hiddenBy = app.editor.viewport.SceneVisibility.masks(hiddenBy);
  }
}

/** Runtime-only resources associated with one document object. */
class SceneBridge implements std.Disposable {
  public final scene:Scene;
  var objects:Map<String, EditorSceneRuntimeObject> = new Map();
  var nodeEntries:Map<String, String> = new Map();

  public function new() scene = Scene.create();

  public function mapNode(node:NodeId, id:String):Void nodeEntries.set(nodeKey(node), id);
  public function unmapNode(node:NodeId):Void nodeEntries.remove(nodeKey(node));

  public function attach(id:String, node:NodeId, geometry:Geometry, material:Material):Void {
    objects.set(id, new EditorSceneRuntimeObject(node, geometry, material));
    nodeEntries.set(nodeKey(node), id);
  }

  public function runtime(id:String):Null<EditorSceneRuntimeObject> return objects.get(id);

  public function idForNode(node:NodeId):Null<String> return nodeEntries.get(nodeKey(node));

  public static function nodeKey(node:NodeId):String return std.Int64.toStr(node.stableValue());

  /** What each object shows, by object id. An edit works on a `copy()` of it, which `replaceEntries` puts in its place. */
  public function entries():ReadonlyMap<String, EditorSceneRuntimeObject> return objects;

  /** The object each node belongs to, by `nodeKey`. */
  public function nodeIndex():ReadonlyMap<String, String> return nodeEntries;

  public function replaceEntries(entries:Map<String, EditorSceneRuntimeObject>, nodes:Map<String, String>):Void {
    objects = entries;
    nodeEntries = nodes;
  }

  public function detach(id:String):Void {
    var value = objects.get(id);
    if (value != null) nodeEntries.remove(nodeKey(value.node));
    objects.remove(id);
  }

  public function dispose():Void scene.dispose();
}

/** The child nodes showing an object's runtime geometry in parts, by part index. */
class RuntimeGeometryParts {
  public final count:Int;
  public final nodes:Map<Int, NodeId> = new Map();
  public final geometries:Map<Int, Geometry> = new Map();
  public final transforms:Map<Int, Array<Float>> = new Map();

  public function new(count:Int) this.count = count;

  /** Unmaps the part nodes, which are destroyed or going, and disposes their geometry. */
  public function release(bridge:SceneBridge):Void {
    for (node in nodes) bridge.unmapNode(node);
    for (geometry in geometries) geometry.dispose();
  }
}

class EditorSceneRuntimeObject {
  public final node:NodeId;
  public final geometry:Geometry;
  public final material:Material;
  public function new(node:NodeId, geometry:Geometry, material:Material) {
    this.node = node;
    this.geometry = geometry;
    this.material = material;
  }
}
