package app;

import cadkit.parametric.DocumentCodec;
import materia.project.FileAccess;
import std.Observable;
import std.collections.ReadonlyArray;
import std.collections.ReadonlyMap;
import std.json.JsonObject;
import std.json.JsonValue;

import haxeon.ui.Path;

import haxeon.ui.widgets.controls.Select;


import CadKit;
import app.ApplicationSimulation.SimulationPoseVisual;
import app.CadBracketModel;
import app.CadPlateModel.CadPlateHoleEdit;
import app.CadPlateModel.CadPlateParameters;
import app.SketchDraftCodec.SketchDraftRecord;
import app.editor.HumanWorkerKind;
import app.editor.ObjectKindRegistry;
import app.editor.ScenePresentation;
import app.editor.ScenePropertyProvider;
import app.editor.SelectionReference;
import app.editor.SelectionReference.PickedFace;
import app.editor.SketchEditController;
import app.editor.WorkerVisual;
import app.model.SceneModel;
import app.model.SceneModel.SceneRecordChange;
import app.model.SceneReconciler;
import app.model.SelectionModel;
import cadkit.Shape;
import cadkit.drawing.Drawing2D;
import cadkit.drawing.Dxf;
import cadkit.drawing.Svg;
import cadkit.modeling.Plane;
import cadkit.modeling.Vector;
import cadkit.parametric.Feature;
import cadkit.parametric.ReferenceState;
import cadkit.parametric.SelectionRecipe;
import cadkit.parametric.TopologyFingerprint;
import cadkit.parametric.TopologyReference;
import cadkit.parametric.TopologyResolver;
import cadkit.parametric.features.ConstrainedSketchFeature;
import cadkit.parametric.features.ExtrudeFeature;
import cadkit.parametric.features.FilletFeature;
import cadkit.parametric.features.PocketFeature;
import cadkit.sheetmetal.FlatBend;
import cadkit.sheetmetal.FlatPattern;
import cadkit.sheetmetal.SheetBaseFeature;
import cadkit.sheetmetal.SheetEdgeFlangeFeature;
import cadkit.sheetmetal.SheetFeature;
import cadkit.sheetmetal.SheetMaterial;
import cadkit.sketch.ConstrainedSketch;
import cadkit.sketch.SketchConstraint;
import cadkit.sketch.SketchPoint;
import cadkit.sketch.SolvedSketch;
import haxeon.ui.core.Command.CommandContext;
import haxeon.ui.editing.EditHistory.EditOperation;
import haxeon.ui.editing.EditorDocument;
import haxeon.ui.properties.PropertyDescriptor;
import haxeon.ui.properties.PropertyDescriptor.PropertyDescriptorOptions;
import haxeon.ui.properties.PropertyValue;
import materia.project.Appearance;
import materia.project.Appearance.Appearances;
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
import nativekit.scene.Transaction;
import nativekit.scene.Transform;
import nativekit.scene.TransformUpdate;
import spatialkit.Degrees;
import spatialkit.Millimetres;
import spatialkit.Radians;
import spatialkit.Transform3;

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

/**
  An edit that stopped because it made a reference ambiguous (a face it split, an element it repeated), kept so the
  user can say which element the reference means and apply the edit with that choice (plans/TOPOLOGICAL_NAMING.md, TN7).
*/
class PendingReferenceChoice {
  public final id:String;
  public final label:String;
  public final redo:CadDocumentSession->Void;
  public final undo:CadDocumentSession->Void;
  public final featureId:Int;
  public final referenceIndex:Int;
  public final before:TopologyFingerprint;
  public final candidates:ReadonlyArray<TopologyFingerprint>;
  public final message:String;

  public function new(id:String,
      label:String,
      redo:CadDocumentSession->Void,
      undo:CadDocumentSession->Void,
      featureId:Int,
      referenceIndex:Int,
      before:TopologyFingerprint,
      candidates:ReadonlyArray<TopologyFingerprint>,
      message:String) {
    this.id = id;
    this.label = label;
    this.redo = redo;
    this.undo = undo;
    this.featureId = featureId;
    this.referenceIndex = referenceIndex;
    this.before = before;
    this.candidates = candidates;
    this.message = message;
  }
}

class EditorScene implements Observable implements processkit.session.SessionRuntimeGeometry implements humankit.sim
  .WorkforceScene implements std.Disposable {
  static function sameFinish(left:Null<Appearance>, right:Null<Appearance>):Bool {
    return Appearances.same(left, right);
  }
  /** Opt-in constructor phase timings used by the headless architecture profile. */
  var loadProfilePhases:Null<Map<String, Float>>;
  /** Test-only synchronous fault injection for scene edit publication boundaries. */
  @:allow(tests.SceneAtomicityTests) var failureInjection:Null<String->Void> = null;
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
  var pendingChoice:Null<PendingReferenceChoice> = null;
  final presentation:ScenePresentation;
  @:allow(tests.SceneAtomicityTests) var bridge:SceneBridge {
    get return presentation.bridge;
    set(value) return presentation.bridge = value;
  }
  var scene:Scene {
    get return bridge.scene;
  }
  final model:SceneModel;
  final workerVisuals:Map<String, WorkerVisual> = new Map();
  final failedWorkerVisualAssets:Map<String, String> = new Map();
  var objects:Array<EditorSceneObject> {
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
  function appendObject(item:EditorSceneObject):Void {
    model.objects.push(item);
    objectIndex.set(item.id, item);
    objectMembershipRevision++;
  }
  var cadSessions:Map<String, CadDocumentSession>;
  /** Derived per-object simulations; rebuilt from the record's block size when it changes. */
  final stockSimulations:Map<String, StockSimulationSession> = new Map();
  /** Geometry given to objects by setRuntimeGeometry, which the scene owns. */
  final ownedRuntimeGeometry:Map<String, Geometry> = new Map();
  /** Each object's own geometry while runtime geometry stands in for it. */
  final runtimeOriginalGeometry:Map<String, Geometry> = new Map();
  /** Child nodes showing parts of objects' runtime geometry, by object then part. */
  final runtimeParts:Map<String, RuntimeGeometryParts> = new Map();
  @:allow(app.HxonPartProject) public private(set) var part:Null<HxonPartProject>;
  /** Independently transformed runtime visuals, indexed on the UI for picking/highlights. */
  final runtimeSources:Map<String, {node:NodeId, source:String}> = new Map();
  final generatedGeometry:Map<String, GeometryData>;
  /** Printed-pattern textures by geometry key, and the scene textures made from them. */
  final generatedTextures:Map<String, PrintedPatternTextures.PatternTexture>;
  final sceneTextures:Map<String, nativekit.scene.Texture> = new Map();
  public private(set) var cadEdgeMode:CadEdgeMode = Feature;
  @:allow(tests.DepthCapture) final cadDisplayGeometry:Map<String, {geometry:Geometry, data:CadGeometryData}> = [];

  function setGeometryData(geometry:Geometry, data:GeometryData):Void {
    var cad = prepareCadDisplayGeometry(data);
    scene.setGeometryData(geometry, data);
    trackCadDisplayGeometry(geometry, cad);
  }

  /** Apply display state before publishing either a single resource or a batch. */
  function prepareCadDisplayGeometry(data:GeometryData):Null<CadGeometryData> {
    var cad:Null<CadGeometryData> = (data is CadGeometryData) ? cast(data, CadGeometryData) : null;
    if (cad != null) cad.setEdgeMode(cadEdgeMode);
    return cad;
  }

  function createGeometryBatch(data:Array<GeometryData>):Array<Geometry> {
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

  final kinematicOccurrences:Map<String, Bool> = new Map();
  final componentFinishes:Map<String, SceneObjectData> = new Map();
  /** Generated source identity; rebuilt from the artifact rather than persisted as a label override. */
  public var partNumbers:Map<String, String> = new Map();

  public function objectDetail(id:String):String {
    var number = partNumbers.get(id);
    return number == null ? id : number + " · " + id.substr(8);
  }
  var assemblyPropertyProvider:Null<String->Array<PropertyDescriptor>> = null;
  var assemblyDragProvider:Null<(String, Array<Float>) -> Null<SceneAssemblyDrag>> = null;
  /** Optional editor-owned semantic action sink. */
  public var onSemanticAction:Null<String->Any->Void> = null;
  var nextObjectId:Int {
    get return model.nextObjectId;
    set(value) return model.nextObjectId = value;
  }
  var snapshot:SceneSnapshot {
    get return presentation.snapshot;
    set(value) return presentation.snapshot = value;
  }
  var spatial:SpatialIndex {
    get return presentation.spatial;
    set(value) return presentation.spatial = value;
  }
  var presentationStale:Bool {
    get return presentation.presentationStale;
    set(value) return presentation.presentationStale = value;
  }
  var fullReconciliationCount:Int {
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
  var selectionMaterial:Material {
    get return presentation.selectionMaterial;
    set(value) return presentation.selectionMaterial = value;
  }
  var hoverMaterial:Material {
    get return presentation.hoverMaterial;
    set(value) return presentation.hoverMaterial = value;
  }
  var faceHoverNodes:Map<String, NodeId> {
    get return presentation.faceHoverNodes;
  }
  var faceHoverGeometries:Map<String, Geometry> {
    get return presentation.faceHoverGeometries;
  }
  var faceHoverIndexes:Map<String, Int> {
    get return presentation.faceHoverIndexes;
  }
  final selection = new SelectionModel();
  public var selectedId:String {
    get return selection.selectedId;
  }
  public var selectedCadFaceIndex:Int {
    get return selection.selectedCadFaceIndex;
  }
  public private(set) var partEdgeIndices:Array<Int> = [];
  public private(set) var partEdgeSegments:Null<Array<Array<Float>>>;
  public var selectedCadEdgeIndex:Int {
    get return selection.selectedCadEdgeIndex;
  }
  public var selectedCadFaceX:Float {
    get return selection.selectedCadFaceX;
  }
  public var selectedCadFaceY:Float {
    get return selection.selectedCadFaceY;
  }
  var selectedCadFaceFingerprint:Null<TopologyFingerprint> {
    get return selection.selectedCadFaceFingerprint;
  }
  @:borrowed var selectedCadFace:Null<Shape> {
    get return selection.selectedCadFace;
  }
  @:allow(app.editor.InspectorPanel) var selectedFeatureKey:Null<String> {
    get return selection.selectedFeatureKey;
  }
  @:allow(app.HxonPartProject) final sketchController:SketchEditController;
  var activeSketchEdit:Null<CadSketchEditSession>;
  var activeSketchObjectId:Null<String>;
  var sketchPointDrag:Null<String>;
  var savedSketchDraftRevision:Int = 0;
  var savedSketchDraftPresent:Bool = false;
  var sketchDraftRevision:Int {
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
  public var onSelectionChanged:Null<Void->Void> = null;
  /** Told why a part refused to apply its sketch draft. */
  public var onSketchRefused:Null<String->Void> = null;
  /** Optional hierarchy selection, including members of a selected assembly group. */
  public var sourceMap:Null<materia.project.SceneSourceMap> = null;
  /** Recorded histories of generated parts; rolling one back swaps that part's geometry and step rows. */
  public final histories:app.editor.PartHistories = new app.editor.PartHistories();
  public var sourceSelection:Null<Void->Array<materia.project.SceneSourceMap.SceneSourceFeature>> = null;
  public var selectionObjects:Null<Void->Array<String>> = null;

  /** Temporary viewport emphasis without changing the editable selection. */
  public private(set) var highlightedObjects:Null<Array<String>>;
  public function highlightObjects(ids:Null<Array<String>>):Void {
    highlightedObjects = ids;
    markVisualChanged();
  }
  var disposed:Bool = false;

  function profileLoadStart():Float return loadProfilePhases == null ? -1.0 : std.time.Clock.unixTime();

  function profileLoadEnd(phase:String, started:Float):Void {
    if (started < 0.0 || loadProfilePhases == null) return;
    var previous:Null<Float> = loadProfilePhases.get(phase);
    if (previous == null) previous = 0.0;
    loadProfilePhases.set(phase, previous + std.time.Clock.unixTime() - started);
  }

  function loadProfileSummary():JsonValue {
    var phases = loadProfilePhases;
    if (phases == null) return JsonValue.Object(JsonObject.of([]));
    return DocumentCodec.toJsonValue({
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
      ?generatedTextures:Map<String, PrintedPatternTextures.PatternTexture>, viewOnly:Bool = false) {
    this.viewOnly = viewOnly;
    this.loadProfilePhases = loadProfilePhases;
    this.generatedGeometry = generatedGeometry == null ? new Map() : generatedGeometry;
    this.generatedTextures = generatedTextures == null ? new Map() : generatedTextures;
    nextRevision++;
    revision = nextRevision;
    nextVisualRevision++;
    visualRevision = nextVisualRevision;
    nextEnvironmentRevision++;
    environmentRevision = nextEnvironmentRevision;
    document = sharedDocument == null ? new EditorDocument("scene") : sharedDocument;
    model = new SceneModel();
    presentation = new ScenePresentation();
    sketchController = new SketchEditController(() -> refreshSelectionRevision());
    cadSessions = new Map();
    extrusionPlacementValue = new app.editor.ExtrusionPlacement(this);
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
        for (item in data) if (item.sketchDraft != null) {
          if (savedDraft != null) throw "scene contains more than one active sketch draft";
          savedDraft = item;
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

  function previewGeometry(snapshot:String):GeometryData {
    var generated = generatedGeometry.get(snapshot);
    if (generated != null) return generated;
    if (snapshot.startsWith("materia.artifact-part/1:"))
      throw "Generated preview geometry is missing from its project source";
    throw "This scene stores CAD preview geometry in a format that is no longer supported";
  }

  function sharedPreviewGeometry(snapshot:Null<String>,
      entries:Map<String, EditorSceneRuntimeObject>,
      first:Array<EditorSceneObject>,
      second:Array<EditorSceneObject>,
      ?excludeId:String):Null<Geometry> {
    if (snapshot == null) return null;
    for (candidate in first.concat(second)) {
      if (candidate.id == excludeId || !ObjectKindRegistry.require(candidate.kind).hasGeneratedGeometry()
        || candidate.meshSnapshot != snapshot) continue;
      var runtime = entries.get(candidate.id);
      if (runtime != null && !runtime.geometry.isDisposed()) return runtime.geometry;
    }
    return null;
  }

  /**
   * What identifies the mesh of a plain box, to the micrometre; null for kinds whose mesh is not only their size.
   * Each mesh takes several of the limited number of GPU buffers, so a building's many equal panels share one.
   */
  static function boxKey(kind:String, width:Float, height:Float, depth:Float):Null<String> {
    if (!ObjectKindRegistry.require(kind).isPrimitive()) return null;
    return [for (size in [width, height, depth]) Math.round(size * 1.0e6)].join("/");
  }

  /** The meshes of the boxes in the scene by `boxKey`, without those showing runtime geometry instead. */
  function sharedBoxGeometry():Map<String, Geometry> {
    var result:Map<String, Geometry> = new Map();
    for (item in objects) {
      var key = boxKey(item.kind, item.width, item.height, item.depth);
      if (key == null || ownedRuntimeGeometry.exists(item.id)) continue;
      var runtime = bridge.runtime(item.id);
      if (runtime != null && !runtime.geometry.isDisposed()) result.set(key, runtime.geometry);
    }
    return result;
  }

  static function geometryKey(geometry:Geometry):String return std.Int64.toStr(geometry.id().get_value());

  /** The `geometryKey`s of what objects show, or get back when their runtime geometry is cleared. */
  function geometriesInUse():Map<String, Bool> {
    var result:Map<String, Bool> = new Map();
    for (runtime in bridge.entries()) if (!runtime.geometry.isDisposed()) result.set(geometryKey(runtime.geometry),
      true);
    for (original in runtimeOriginalGeometry) if (!original.isDisposed()) result.set(geometryKey(original), true);
    return result;
  }

  /** Disposes `geometry` unless an object still needs it: boxes of one size and generated parts share theirs. */
  function releaseGeometry(geometry:Geometry):Void {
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
      ?meshSnapshot:String):Void {
    var phaseStarted = profileLoadStart();
    var geometry = scene.createGeometry();
    profileLoadEnd("geometryHandle", phaseStarted);
    var session:Null<CadDocumentSession> = null;
    var storedCadGraph = cadGraph;
    var geometryData:GeometryData;
    phaseStarted = profileLoadStart();
    if (isCadKind(kind)) {
      session = createCadSession(storedCadGraph, width, height, depth, kind);
      if (storedCadGraph == null) storedCadGraph = session.encode();
      geometryData = session.geometry();
    } else if (ObjectKindRegistry.require(kind).hasGeneratedGeometry()) {
      if (meshSnapshot == null) throw "CAD preview object has no mesh snapshot";
      geometryData = previewGeometry(meshSnapshot);
    } else {
      geometryData = plainGeometry(id, kind, width, height, depth);
    }
    profileLoadEnd("geometryData", phaseStarted);
    try {
      phaseStarted = profileLoadStart();
      setGeometryData(geometry, geometryData);
      profileLoadEnd("geometryPublication", phaseStarted);
      phaseStarted = profileLoadStart();
      var material = scene.createMaterial();
      scene.setMaterialData(material, MaterialData.opaque(red, green, blue).setRoughness(0.65));
      profileLoadEnd("materialSetup", phaseStarted);
      phaseStarted = profileLoadStart();
      var transaction = scene.beginTransaction();
      try {
        var node = transaction.createNode();
        transaction.setName(node, label);
        transaction.setVisibility(node, visible);
        transaction.setGeometry(node, geometry);
        transaction.setMaterial(node, material);
        transaction.setTransform(node, Transform.identity().translated(x, y, z));
        profileLoadEnd("transactionPrepare", phaseStarted);
        phaseStarted = profileLoadStart();
        transaction.commit();
        profileLoadEnd("transactionCommit", phaseStarted);
        phaseStarted = profileLoadStart();
        bridge.attach(id, node, geometry, material);
        appendObject(new EditorSceneObject(id,
          label,
          kind,
          width,
          height,
          depth,
          collisionEnabled,
          dynamicBody,
          mass,
          red,
          green,
          blue,
          storedCadGraph,
          x,
          y,
          z,
          visible,
          meshSnapshot));
        if (session != null) cadSessions.set(id, session);
        profileLoadEnd("applicationBookkeeping", phaseStarted);
      } catch (error:Exception) {
        transaction.dispose();
        throw error;
      }
    } catch (error:Exception) {
      if (session != null) session.close();
      throw error;
    }
  }

  /** Builds loaded resources in bulk, then publishes all loaded nodes in one transaction. */
  function addObjects(data:Array<SceneObjectData>):Void {
    if (data.length == 0) return;
    var geometryData:Array<GeometryData> = [];
    var geometryIndexes:Array<Int> = [];
    var previewGeometryIndexes:Map<String, Int> = new Map();
    var boxGeometryIndexes:Map<String, Int> = new Map();
    var materialData:Array<MaterialData> = [];
    var candidates:Array<EditorSceneObject> = [];
    var preparationStarted = profileLoadStart();
    for (item in data) {
      var session:Null<CadDocumentSession> = null;
      var storedCadGraph = item.cadGraph;
      var geometryIndex:Null<Int> = null;
      if (ObjectKindRegistry.require(item.type).hasGeneratedGeometry()
        && item.meshSnapshot != null) geometryIndex = previewGeometryIndexes.get(item.meshSnapshot);
      if (geometryIndex == null && isCadKind(item.type)) {
        session = createCadSession(storedCadGraph, item.width, item.height, item.depth, item.type);
        if (storedCadGraph == null) storedCadGraph = session.encode();
        geometryIndex = geometryData.length;
        geometryData.push(session.geometry());
        cadSessions.set(item.id, session);
      } else if (geometryIndex == null && ObjectKindRegistry.require(item.type).hasGeneratedGeometry()) {
        var meshSnapshot = item.meshSnapshot;
        if (meshSnapshot == null) throw "CAD preview object has no mesh snapshot";
        geometryIndex = geometryData.length;
        geometryData.push(previewGeometry(meshSnapshot));
        previewGeometryIndexes.set(meshSnapshot, geometryIndex);
      } else if (geometryIndex == null) {
        var key = boxKey(item.type, item.width, item.height, item.depth);
        if (key != null) geometryIndex = boxGeometryIndexes.get(key);
        if (geometryIndex == null) {
          geometryIndex = geometryData.length;
          geometryData.push(plainGeometry(item.id, item.type, item.width, item.height, item.depth));
          if (key != null) boxGeometryIndexes.set(key, geometryIndex);
        }
      }
      if (geometryIndex == null) throw 'No geometry resource was prepared for "${item.id}"';
      geometryIndexes.push(geometryIndex);
      materialData.push(recordMaterial(item.red, item.green, item.blue, item.appearance, item.type, item.meshSnapshot));
      candidates.push(new EditorSceneObject(item.id,
        item.label,
        item.type,
        item.width,
        item.height,
        item.depth,
        item.collisionEnabled,
        item.dynamicBody,
        item.mass,
        item.red,
        item.green,
        item.blue,
        storedCadGraph,
        item.x,
        item.y,
        item.z,
        item.visible,
        item.meshSnapshot,
        item.rotation,
        item.appearance,
        item.materialId,
        item.hiddenBy));
      candidates[candidates.length - 1].worker = item.worker;
    }
    profileLoadEnd("geometryData", preparationStarted);

    var geometryStarted = profileLoadStart();
    var geometries = createGeometryBatch(geometryData);
    profileLoadEnd("geometryBatchCreatePublish", geometryStarted);
    var materialStarted = profileLoadStart();
    var materials = scene.createMaterialBatch(materialData);
    profileLoadEnd("materialBatchCreatePublish", materialStarted);

    var transaction = scene.beginTransaction();
    var nodes:Array<NodeId> = [];
    preparationStarted = profileLoadStart();
    try {
      for (index in 0...data.length) {
        var item = data[index];
        var node = transaction.createNode();
        transaction.setName(node, item.label);
        transaction.setVisibility(node, app.editor.SceneVisibility.shown(item.visible, item.hiddenBy));
        transaction.setGeometry(node, geometries[geometryIndexes[index]]);
        transaction.setMaterial(node, materials[index]);
        transaction.setTransform(node, objectTransform(item.x, item.y, item.z, item.rotation));
        nodes.push(node);
      }
      profileLoadEnd("transactionPrepare", preparationStarted);
      var commitStarted = profileLoadStart();
      transaction.commit();
      profileLoadEnd("transactionCommit", commitStarted);
    } catch (error:Exception) {
      transaction.dispose();
      throw error;
    }

    var bookkeepingStarted = profileLoadStart();
    for (index in 0...data.length) {
      var item = data[index];
      bridge.attach(item.id, nodes[index], geometries[geometryIndexes[index]], materials[index]);
      appendObject(candidates[index]);
    }
    profileLoadEnd("applicationBookkeeping", bookkeepingStarted);
  }

  var extrusionPlacementValue:Null<app.editor.ExtrusionPlacement> = null;
  public var extrusionPlacement:app.editor.ExtrusionPlacement {
    get {
      var current = extrusionPlacementValue;
      if (current == null) {
        current = new app.editor.ExtrusionPlacement(this);
        extrusionPlacementValue = current;
      }
      return current;
    }
  }
  public var extrusionTargetProvider:Null<String->Null<app.editor.ExtrusionPlacement.ExtrusionTarget>> = null;

  public function canCreate():Bool return part == null && objects.length < 10000;

  function allocateId(prefix:String = "rectangle"):String return model.allocateId(this, prefix);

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
  public function setWorkerData(id:String, worker:WorkerObjectData):Bool {
    var item = requiredObject(id);
    if (item.kind != "human-worker") throw 'Scene object "$id" is not a worker';
    var before = records();
    var after = records();
    var previousWorker = item.worker;
    var bounds:Null<Array<Float>> = previousWorker == null
      || previousWorker.asset != worker.asset ? HumanWorkerKind.boundsFor(worker.asset) : null;
    for (record in after) if (record.id == id) {
      record.worker = worker;
      if (bounds != null) {
        record.width = bounds[3] - bounds[0];
        record.height = bounds[4] - bounds[1];
        record.depth = bounds[5] - bounds[2];
      }
    }
    return document.apply(new EditOperation("Edit worker",
      () -> replaceObjects(after, id),
      () -> replaceObjects(before, id),
      null,
      null,
      null,
      384 + worker.job.length * 2 + worker.asset.length * 2));
  }

  /** Sets an authored worker's only editable rotation, about the floor normal. */
  public function setWorkerYaw(id:String, yaw:Float):Bool {
    if (!Math.isFinite(yaw)) throw "Worker yaw must be finite";
    var item = requiredObject(id);
    if (item.kind != "human-worker") throw 'Scene object "$id" is not a worker';
    var before = records();
    var after = records();
    var rotation = [0.0, 0.0, Math.sin(yaw * 0.5), Math.cos(yaw * 0.5)];
    for (record in after) if (record.id == id) {
      record.rotation = rotation;
      record.z = 0.0;
    }
    return document.apply(new EditOperation("Rotate worker",
      () -> replaceObjects(after, id),
      () -> replaceObjects(before, id),
      null,
      null,
      null,
      256));
  }

  public function createCadPart():Bool return model.createDefault(this, "cad-part", "part", "Create CAD part");

  public function canCreateSketch():Bool {
    var item = object(selectedId);
    return item != null && ObjectKindRegistry.require(item.kind).supportsSketchEdit() && activeSketchEdit == null;
  }

  /** Start a blank sketch draft without adding an unevaluated feature to the document. */
  public function createSketch():Bool {
    if (!canCreateSketch()) return false;
    var id = selectedId;
    var session = requireCadSession(id);
    clearSelectedCadFace();
    selection.selectedFeatureKey = null;
    var plane = Plane.XY();
    openCadSketch(id, session.beginNewSketchEdit(plane, "mm"), plane);
    refreshSelectionRevision();
    return true;
  }

  // ---- Sketch tools (the headless editor of cadkit.sketch.edit behind the viewport) ----

  /** The editor of the active sketch draft: tools, selection and the draft's undo history; null outside sketch edit. */
  @:borrowed public function sketchEditor():Null<cadkit.sketch.edit.SketchEditor> return sketchController.editor();

  /** Where the active sketch is in the scene (see `SketchSpace`), or null outside sketch edit. */
  public function sketchSpace():Null<cadkit.sketch.edit.SketchSpace> return sketchController.space();

  /** The draft's curves as display polylines within `deflection` sketch units, with how each is drawn. */
  public function sketchOverlay(deflection:Float):Array<app.editor.SketchOverlayCurve>
    return sketchController.overlay(deflection);

  /** Starts typing over a dimension's value on the canvas; keys then go to it (see `SketchEditor.beginDimensionEdit`). */
  public function sketchBeginDimensionEdit(id:String):Bool {
    final project = part;
    return project == null ? sketchController.beginDimensionEdit(id) : project.beginDimension(id);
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

  public function sketchProjectionTool():Null<app.editor.ProjectGeometryTool> return sketchController.projectionTool();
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

  /**
   * Starts dragging sketch point `pointId` of the active draft (plan C5.3); false when there is no draft or no
   * such point. `dragSketchDraftPoint` previews, `endSketchDraftPointDrag` keeps the result or restores the draft.
   */
  public function beginSketchDraftPointDrag(pointId:String):Bool {
    var draft = activeSketchEdit;
    if (draft == null) return false;
    for (point in draft.sketch.snapshot().points()) if (point.id == pointId) {
      sketchPointDrag = pointId;
      return true;
    }
    return false;
  }

  /** Pulls the dragged sketch point towards (x, y) on the sketch plane, as far as the draft's constraints allow. */
  public function dragSketchDraftPoint(x:Float, y:Float):Bool {
    var draft = activeSketchEdit, pointId = sketchPointDrag;
    if (draft == null || pointId == null || !Math.isFinite(x) || !Math.isFinite(y)) return false;
    var moved = draft.sketch.dragPreview([pointId => [x, y]]);
    sketchController.changed();
    return moved;
  }

  /** Ends a sketch point drag: `keep` makes the dragged shape the draft's, otherwise the draft is restored. */
  public function endSketchDraftPointDrag(keep:Bool):Void {
    var draft = activeSketchEdit;
    if (sketchPointDrag == null) return;
    sketchPointDrag = null;
    if (draft != null) {
      if (keep) draft.sketch.commitDrag();
      else draft.sketch.cancelDrag();
    }
    sketchController.changed();
  }

  /** The draft point nearest (x, y) on the sketch plane within `radius`, from the current solution; null if none. */
  public function sketchDraftPointNear(x:Float, y:Float, radius:Float):Null<String> {
    var sketch = sketchController.snapshot();
    if (sketch == null) return null;
    var solution = sketchController.solution();
    var best:Null<String> = null, bestDistance = radius;
    for (point in sketch.points()) {
      var at = [point.x, point.y];
      if (solution != null) try at = solution.point(point.id) catch (_:Exception) {
        // A point the solution does not hold is picked where the sketch has it.
      }
      var d = Math.sqrt((at[0] - x) * (at[0] - x) + (at[1] - y) * (at[1] - y));
      if (d <= bestDistance) {
        best = point.id;
        bestDistance = d;
      }
    }
    return best;
  }

  public function addSketchDraftRectangleBetween(startX:Float,
      startY:Float, endX:Float, endY:Float):Bool return sketchController.addRectangleBetween(startX, startY, endX,
    endY);

  public function canClearSketchDraft():Bool return sketchController.canClearDraft();

  public function clearSketchDraft():Bool return sketchController.clearDraft();

  public function canCreateFaceSketch():Bool {
    if (part != null) return part?.rolledBack == false && part?.editingFeature == false
      && part?.flatFacePicked == true;
    var face = selectedCadFace;
    if (activeSketchEdit != null || face == null || selectedCadFaceIndex < 0) return false;
    var item = object(selectedId);
    if (item == null || !ObjectKindRegistry.require(item.kind).supportsSketchEdit()) return false;
    var output = requireCadSession(selectedId).document.outputFeatureOrNull();
    var shape = output == null ? null : output.currentShape();
    return face.surfaceKind() == CadKit.SurfaceKind.Plane
      && shape != null && shape.subshapeCount(CadKit.ShapeKind.Solid) > 0;
  }

  /** Create a face-attached sketch using the exact face selected in the viewport. */
  public function createFaceSketch():Bool {
    if (!canCreateFaceSketch()) return false;
    final project = part;
    if (project != null) return project.beginFaceSketch(pickedFace?.index ?? -1);
    var face = selectedCadFace;
    if (face == null) return false;
    var id = selectedId;
    var session = requireCadSession(id);
    var support = session.document.outputFeatureOrNull();
    if (support == null) return false;
    var supportShape = support.currentShape();
    if (supportShape == null) return false;
    var normal = Vector.fromNative(face.faceNormal()).normalized();
    var xDirection = cadkit.sketch.FaceWorkplane.xForNormal(normal);
    var fallback = cadkit.sketch.FaceWorkplane.selectionForFace(supportShape, face, normal);
    var feature = new ConstrainedSketchFeature(SketchEditController.starterSketch(6),
      support,
      fallback,
      xDirection,
      0,
      false,
      face);
    if (!addCadFeature(id, "Create face sketch", feature, false)) return false;
    var featureIndex = selectCadFeature(id, feature);
    clearSelectedCadFace();
    openCadSketch(id, session.beginSketchEdit(featureIndex), feature.workplane());
    refreshSelectionRevision();
    return true;
  }

  /** A sheet base uses an explicitly chosen stock and development rule. */
  public final sheetAuthoring = new app.editor.SheetMetalAuthoring();

  public function createSheetBase(stock:SheetMaterial):Bool {
    if (!canCreateExtrusion()) return false;
    var source = selectedCadFeature(selectedId) as? ConstrainedSketchFeature;
    if (source == null) return false;
    var feature = new SheetBaseFeature(source, stock);
    if (!addCadFeature(selectedId, "Create sheet base", feature)) return false;
    selectCadFeature(selectedId, feature);
    refreshSelectionRevision();
    return true;
  }

  public function selectedSheetFeature():Null<SheetFeature> {
    if (object(selectedId) == null || !isCadKind(requiredObject(selectedId).kind)) return null;
    var feature = selectedCadFeature(selectedId) as? SheetFeature;
    return feature != null && feature.active ? feature : null;
  }

  public function canCreateSheetFlange():Bool {
    return activeSketchEdit == null
      && selectedCadFace != null && selectedSheetFeature() != null && !requireCadSession(selectedId).sheetFlatView;
  }

  /** Persist the picked wall-side face; graph validation refuses unsuitable faces. */
  public function createSheetFlange(length:Millimetres, angle:Radians, radius:Millimetres):Bool {
    if (!canCreateSheetFlange()) return false;
    var source = selectedSheetFeature();
    var face = selectedCadFace;
    if (source == null || face == null) return false;
    var edge = cadkit.sheetmetal.SheetEdgeReference.fromFace(source.sheet(), face);
    var feature = new SheetEdgeFlangeFeature(source, [edge], length.value, angle.value, radius.value);
    if (!addCadFeature(selectedId, "Create sheet flange", feature)) return false;
    selectCadFeature(selectedId, feature);
    clearSelectedCadFace();
    refreshSelectionRevision();
    return true;
  }

  public function selectedSheetFlatPattern():FlatPattern {
    var feature = selectedSheetFeature();
    if (feature == null) throw "Select a sheet feature";
    return requireCadSession(selectedId).sheetFlatPattern(feature);
  }

  public function setSelectedSheetFlatView(flat:Bool):Void {
    if (selectedSheetFeature() == null) throw "Select a sheet feature";
    requireCadSession(selectedId).setSheetFlatView(flat);
    clearSelectedCadFace();
    syncCadSession(selectedId);
    refreshSelectionRevision();
  }

  /** Inspector descriptors read the current feature on every edit and use document history. */
  public function appendSheetProperties(result:Array<PropertyDescriptor>, id:String, prefix:String):Void {
    var selected = selectedCadFeature(id);
    var base = selected as? SheetBaseFeature;
    var flange = selected as? SheetEdgeFlangeFeature;
    var fields:Array<{name:String, label:String, unit:String}> = [];
    if (base != null) fields.push({name: "sheet.thickness", label: "Sheet thickness", unit: "mm"});
    if (flange != null) {
      fields.push({name: "sheet.length", label: "Flange length", unit: "mm"});
      fields.push({name: "sheet.angle", label: "Bend angle", unit: "deg"});
      if (!flange.useMaterialRadius) fields.push({name: "sheet.radius", label: "Inner bend radius", unit: "mm"});
      for (field in [
        {name: "offset", label: "Flange offset"},
        {name: "gap1", label: "Start gap"},
        {name: "gap2", label: "End gap"},
        {name: "extend1", label: "Start extension"},
        {name: "extend2", label: "End extension"}
      ]) fields.push({
        name: "sheet." + field.name,
        label: field.label,
        unit: "mm"
      });
    }
    if (selected == null || !selected.active) return;
    var featureId = selected.id.toInt();
    var sheet = selected as? SheetFeature;
    if (sheet != null) {
      var viewSettings = new PropertyDescriptorOptions {category = "Sheet metal", recordHistory = false};
      result.push(new PropertyDescriptor(prefix + "sheet.flat-view", "Flat pattern",
        PropertyType.Bool, () -> PropertyValue.Bool(requireCadSession(id).sheetFlatView), (_,
        value) -> {
          var flat = switch value {
            case Bool(v):
              v;
            default:
              throw "Flat pattern requires a boolean";
          };
          requireCadSession(id).setSheetFlatView(flat);
          clearSelectedCadFace();
          syncCadSession(id);
          refreshSelectionRevision();
        }, viewSettings));
    }
    for (field in fields) {
      var entry = field;
      var isDegrees = entry.unit == "deg";
      var settings = new PropertyDescriptorOptions {category = "Sheet metal", unit = entry.unit, recordHistory = false};
      result.push(new PropertyDescriptor(prefix + entry.name, entry.label, PropertyType.Float, () -> {
        var current = requireCadSession(id).document.featureById(featureId);
        if (current == null) throw "The sheet feature is no longer available";
        var raw = current.parameter(entry.name).value;
        return PropertyValue.Float(isDegrees ? Radians.of(raw).toDegrees().value : raw);
      }, (_, value) -> {
        var number:Float = switch value {
          case Float(v):
            v;
          case Int(v):
            v;
          default:
            throw "A sheet dimension requires a number";
        };
        setCadFeatureParameter(id,
          featureId,
          entry.name,
          isDegrees ? Degrees.of(number).toRadians().value : number);
      }, settings));
    }
  }

  public function selectedSheetBends():ReadonlyArray<FlatBend> {
    return selectedSheetFlatPattern().bends();
  }

  /** Export current developed geometry without changing the document or its history. */
  public function exportSelectedSheet(path:String, svg:Bool = false):Void {
    var drawing = Drawing2D.of(selectedSheetFlatPattern());
    FileAccess.writeText(path, svg ? Svg.write(drawing) : Dxf.write(drawing));
  }

  public function canCreateExtrusion():Bool {
    if (activeSketchEdit != null) return false;
    var item = object(selectedId);
    if (item == null || !ObjectKindRegistry.require(item.kind).supportsSketchEdit()) return false;
    var feature = selectedCadFeature(selectedId);
    return feature != null && feature.active && feature.currentShape() != null && (feature is ConstrainedSketchFeature);
  }

  /** Add a default Z extrusion from the selected solved sketch. */
  public function createExtrusion():Bool {
    if (!canCreateExtrusion()) return false;
    var id = selectedId;
    var source = selectedCadFeature(id);
    if (source == null) return false;
    var feature = ExtrudeFeature.along(source, 10, Vector.Z());
    if (!addCadFeature(id, "Create extrusion", feature)) return false;
    selectCadFeature(id, feature);
    refreshSelectionRevision();
    return true;
  }

  public function setExtrusionDepth(id:String, featureId:Int, depth:Float):Void {
    var session = requireCadSession(id);
    var candidate = session.document.featureById(featureId);
    if (candidate == null || !(candidate is ExtrudeFeature)) throw "selected extrusion is no longer available";
    var feature = cast(candidate, ExtrudeFeature);
    if (feature.amount == null) throw "extrusion has no editable depth parameter";
    var previous = feature.amount.value;
    if (depth == previous) return;
    if (!Math.isFinite(depth) || depth <= 0) throw "Extrusion depth must be finite and positive";
    applyCadEdit(id, "Edit extrusion depth", owner -> {
      var live = owner.document.featureById(featureId) ?? throw "selected extrusion is no longer available";
      var current = cast(live, ExtrudeFeature);
      if (current.amount == null) throw "extrusion has no editable depth parameter";
      current.amount.set(depth);
      owner.document.recompute();
    }, owner -> {
      var live = owner.document.featureById(featureId) ?? throw "selected extrusion is no longer available";
      var current = cast(live, ExtrudeFeature);
      if (current.amount == null) throw "extrusion has no editable depth parameter";
      current.amount.set(previous);
      owner.document.recompute();
    });
  }

  public function canCreatePocket():Bool {
    if (activeSketchEdit != null) return false;
    var item = object(selectedId);
    if (item == null || !ObjectKindRegistry.require(item.kind).supportsSketchEdit()) return false;
    var feature = selectedCadFeature(selectedId);
    return feature != null && feature.active && (feature is ConstrainedSketchFeature) && (cast(feature,
      ConstrainedSketchFeature)).supportFaceReference != null && feature.currentShape() != null;
  }

  /**
    The selected CAD feature's references that need a look: broken ones (ambiguous, lost, or made by a deleted feature),
    with the elements an ambiguous one could mean, and ones found again only by their shape.
  */
  public function selectedReferenceIssues():Array<CadReferenceIssue> {
    var issues:Array<CadReferenceIssue> = [];
    var feature = activeSketchEdit != null ? null : selectedCadFeature(selectedId);
    if (feature == null) return issues;
    for (index in 0...feature.topologyReferenceCount()) {
      var reference = feature.topologyReferenceAt(index);
      var what = referenceLabel(feature, reference, index);
      var candidates = [for (candidate in reference.candidates()) candidateText(selectedId, candidate)];
      var message:Null<String> = null;
      var broken = true;
      if (reference.state == ReferenceState.Ambiguous) message = candidates.length
        > 0 ? '$what now matches ${candidates.length} elements (it was split or repeated). Choose the one it means.'
        : '$what is ambiguous. Select a replacement.';
      else if (reference.state
        == ReferenceState.Unresolved) message = '$what is no longer in the model. Select a replacement.';
      else if (reference.state
        == ReferenceState.Deleted) message = '$what was made by a feature that is gone. Select a replacement.';
      else if (reference.isResolved()
        && reference.resolvedBy() == cadkit.parametric.TopologyResolution.ResolutionMethod.Geometry) {
        message = '$what was found again by its shape only. Check it is still the one you meant.';
        broken = false;
      }
      if (message != null) issues.push({
        index: index,
        message: message,
        candidates: candidates,
        broken: broken,
        kind: reference.kind == CadKit.ShapeKind.Edge ? "edge" : "face",
        pickable: broken && pickedReplacement(index) != null
      });
    }
    return issues;
  }

  function referenceLabel(feature:Feature, reference:TopologyReference, index:Int):String {
    if ((feature is ConstrainedSketchFeature) && (cast(feature,
      ConstrainedSketchFeature)).supportFaceReference == reference) return "The sketch's support face";
    var kind = reference.kind
      == CadKit.ShapeKind.Edge ? "edge" : reference.kind == CadKit.ShapeKind.Face ? "face" : "vertex";
    return feature.topologyReferenceCount() == 1 ? 'The selected $kind' : 'Selected $kind ${index + 1}';
  }

  /** Point the selected feature's reference `referenceIndex` at its candidate `candidateIndex`, as one undoable edit. */
  public function repairSelectedReference(referenceIndex:Int, candidateIndex:Int):Bool {
    var feature = selectedCadFeature(selectedId);
    if (feature == null || activeSketchEdit != null
      || referenceIndex < 0 || referenceIndex >= feature.topologyReferenceCount()) return false;
    var candidates = feature.topologyReferenceAt(referenceIndex).candidates();
    if (candidateIndex < 0 || candidateIndex >= candidates.length) return false;
    return applyReferenceRepair(referenceIndex, candidates[candidateIndex]);
  }

  /** Point the selected feature's reference `referenceIndex` at the face or edge picked in the viewport (TN9). */
  public function repairSelectedReferenceWithPick(referenceIndex:Int):Bool {
    var replacement = pickedReplacement(referenceIndex);
    return replacement != null && applyReferenceRepair(referenceIndex, replacement);
  }

  /**
    The picked face or edge as a replacement for reference `referenceIndex`, named as its producer names it: the pick
    is on the part's output, the reference may point into an earlier feature. Null when the pick is the wrong kind or
    is not on the producer.
  */
  function pickedReplacement(referenceIndex:Int):Null<TopologyFingerprint> {
    var feature = activeSketchEdit != null ? null : selectedCadFeature(selectedId);
    if (feature == null || referenceIndex < 0 || referenceIndex >= feature.topologyReferenceCount()) return null;
    var reference = feature.topologyReferenceAt(referenceIndex);
    var picked:Null<TopologyFingerprint> = null;
    if (reference.kind == CadKit.ShapeKind.Face) picked = selectedCadFaceFingerprint;
    else if (reference.kind == CadKit.ShapeKind.Edge && selectedCadEdgeIndex >= 0) {
      var output = requireCadSession(selectedId).document.outputFeatureOrNull();
      var shape = output == null ? null : output.currentShape();
      if (shape != null && selectedCadEdgeIndex < shape.subshapeCount(CadKit.ShapeKind.Edge)) {
        var edge = shape.subshape(CadKit.ShapeKind.Edge, selectedCadEdgeIndex);
        picked = TopologyFingerprint.capture(edge);
        edge.close();
      }
    }
    var producer = reference.remapTargetFeature().currentShape();
    if (picked == null || producer == null) return null;
    var resolution = TopologyResolver.resolve(producer, picked, reference.kind);
    if (resolution.state != ReferenceState.Resolved) return null;
    var element = producer.subshape(reference.kind, resolution.index);
    var replacement = TopologyFingerprint.capture(element);
    element.close();
    return replacement;
  }

  /** Retarget the selected feature's reference `referenceIndex` to `replacement`, as one undoable edit. */
  function applyReferenceRepair(referenceIndex:Int, replacement:TopologyFingerprint):Bool {
    var id = selectedId;
    var feature = selectedCadFeature(id);
    if (feature == null) return false;
    var reference = feature.topologyReferenceAt(referenceIndex);
    var beforeFingerprint = reference.fingerprintData();
    var beforeState = reference.state;
    var featureId = feature.id.toInt();
    function referenceIn(owner:CadDocumentSession):TopologyReference {
      var current = owner.document.featureById(featureId);
      if (current == null
        || referenceIndex >= current.topologyReferenceCount()) throw "the repaired feature is no longer available";
      return current.topologyReferenceAt(referenceIndex);
    }
    return applyCadEdit(id, "Repair reference", owner -> {
      referenceIn(owner).retarget(replacement);
      owner.document.recompute();
    }, owner -> {
      // Undo restores the broken identity and leaves the prior result visible, like the support-face repair.
      cadkit.parametric.TopologyReferenceChange.apply(referenceIn(owner), beforeFingerprint, beforeState);
    });
  }

  /** A candidate for people: its name in words, then where it is ("box 2 › top (piece) · planar face at …"). */
  function candidateText(id:String,
      candidate:TopologyFingerprint):String return candidate.name == null ? candidate.describe() : elementLabel(id,
    candidate.name) + " \u00B7 " + candidate.describe();

  /** A topological name in words, its feature tags shown as the features: a named step by its label, others as "box 1 › top". */
  public function elementLabel(id:String, name:String):String {
    var text = cadkit.ElementNames.label(name);
    var item = object(id);
    if (item == null || !isCadKind(item.kind)) return text;
    var document = requireCadSession(id).document;
    var counts:Map<String, Int> = [];
    for (index in 0...document.featureCount()) {
      var feature = document.featureAt(index);
      var type = feature.serializationType();
      var seen:Null<Int> = counts.get(type);
      var ordinal:Int = seen == null ? 1 : seen + 1;
      counts.set(type, ordinal);
      var shown = feature.name != "" && feature.label != "" ? feature.label : type + " " + ordinal;
      text = text.replace(cadkit.parametric.Document.tagOf(feature) + " \u203A ", shown + " \u203A ");
    }
    return text;
  }

  /** The picked face or edge of the selected part in words, or null when nothing is picked. */
  public function selectedElementLabel():Null<String> {
    var item = object(selectedId);
    if (item == null || !isCadKind(item.kind)) return null;
    var output = requireCadSession(selectedId).document.outputFeatureOrNull();
    var shape = output == null ? null : output.currentShape();
    if (shape == null) return null;
    if (selectedCadEdgeIndex >= 0
      && selectedCadEdgeIndex < shape.subshapeCount(CadKit.ShapeKind.Edge)) return elementLabel(selectedId,
      shape.elementName(CadKit.ShapeKind.Edge, selectedCadEdgeIndex));
    if (selectedCadFaceIndex >= 0
      && selectedCadFaceIndex < shape.subshapeCount(CadKit.ShapeKind.Face)) return elementLabel(selectedId,
      shape.elementName(CadKit.ShapeKind.Face, selectedCadFaceIndex));
    return null;
  }

  /** Describe a broken support-face identity on the selected sketch feature. */
  public function selectedSketchSupportStatus():Null<String> {
    var candidate = selectedCadFeature(selectedId);
    if (candidate == null || !(candidate is ConstrainedSketchFeature)) return null;
    var sketch = cast(candidate, ConstrainedSketchFeature);
    var reference:Null<TopologyReference> = sketch.supportFaceReference;
    if (reference == null) return null;
    return switch (reference.state) {
      case ReferenceState.Deleted:
        "Sketch support face was deleted. Select a replacement planar face.";
      case ReferenceState.Ambiguous:
        "Sketch support face is ambiguous. Select a replacement planar face.";
      case ReferenceState.Unresolved:
        "Sketch support face is unresolved. Select a replacement planar face.";
      case ReferenceState.Resolved, ReferenceState.Remapped, ReferenceState.Closed:
        null;
    };
  }

  public function canRepairSelectedSketchSupportFace():Bool {
    var face = selectedCadFace;
    if (activeSketchEdit != null
      || face == null || face.surfaceKind() != CadKit.SurfaceKind.Plane) return false;
    var candidate = selectedCadFeature(selectedId);
    if (candidate == null || !(candidate is ConstrainedSketchFeature)) return false;
    var sketch = cast(candidate, ConstrainedSketchFeature);
    var reference:Null<TopologyReference> = sketch.supportFaceReference;
    if (reference == null || (reference.state != ReferenceState.Deleted
      && reference.state != ReferenceState.Ambiguous && reference.state != ReferenceState.Unresolved)) return false;
    var fingerprint = selectedCadFaceFingerprint;
    if (fingerprint == null) return false;
    var replacement:Null<Shape> = null;
    var resolved = false;
    try {
      replacement = sketch.resolveSupportFace(fingerprint);
      resolved = true;
    } catch (_:Exception) {
      // The picked face does not resolve, so it cannot replace the support.
    }
    if (replacement != null) replacement.close();
    return resolved;
  }

  /** Rebind the selected sketch to the explicitly picked support face. */
  public function repairSelectedSketchSupportFace():Bool {
    if (!canRepairSelectedSketchSupportFace()) return false;
    var id = selectedId;
    var candidate = selectedCadFeature(id);
    if (candidate == null) return false;
    var sketch = cast(candidate, ConstrainedSketchFeature);
    var replacement:Null<TopologyFingerprint> = selectedCadFaceFingerprint;
    if (replacement == null) return false;
    final replacementFace = replacement;
    var reference:Null<TopologyReference> = sketch.supportFaceReference;
    if (reference == null) return false;
    var beforeFingerprint = reference.fingerprintData();
    var beforeState = reference.state;
    var featureId = sketch.id.toInt();
    return applyCadEdit(id, "Repair sketch support face", owner -> {
      var current = owner.document.featureById(featureId);
      if (current == null
        || !(current is ConstrainedSketchFeature)) throw "selected constrained sketch is no longer available";
      var currentSketch = cast(current, ConstrainedSketchFeature);
      currentSketch.repairSupportFace(replacementFace);
      owner.document.recompute();
    }, owner -> {
      var current = owner.document.featureById(featureId);
      if (current == null
        || !(current is ConstrainedSketchFeature)) throw "selected constrained sketch is no longer available";
      var currentSketch = cast(current, ConstrainedSketchFeature);
      // Undo may restore an unresolved authored reference. Keep the prior published
      // result visible and leave recomputation to an explicit repair or later edit.
      currentSketch.restoreSupportFaceReference(beforeFingerprint, beforeState);
    });
  }

  /** Cut the selected face-supported sketch through its source solid. */
  public function createPocket():Bool {
    if (!canCreatePocket()) return false;
    var id = selectedId;
    var candidate = selectedCadFeature(id);
    if (candidate == null) return false;
    var sketch = cast(candidate, ConstrainedSketchFeature);
    var support = sketch.support;
    if (support == null) return false;
    var pocket = PocketFeature.throughAll(support, sketch);
    if (!addCadFeature(id, "Create pocket", pocket)) return false;
    selectCadFeature(id, pocket);
    refreshSelectionRevision();
    return true;
  }

  public function canCreateVerticalFillet():Bool {
    if (activeSketchEdit != null) return false;
    var item = object(selectedId);
    if (item == null || !ObjectKindRegistry.require(item.kind).supportsSketchEdit()) return false;
    var output = requireCadSession(selectedId).document.outputFeatureOrNull();
    var shape = output == null ? null : output.currentShape();
    return shape != null && shape.subshapeCount(CadKit.ShapeKind.Solid) > 0 && verticalEdgeCount(shape) > 0;
  }

  /** Fillet every straight edge parallel to world Z, preserving that query in the feature. */
  public function createVerticalFillet(radius:Float = 0.5):Bool {
    if (!canCreateVerticalFillet()) return false;
    if (!Math.isFinite(radius) || radius <= 0) throw "Fillet radius must be finite and positive";
    var session = requireCadSession(selectedId);
    var source = session.document.outputFeatureOrNull();
    var sourceShape = source == null ? null : source.currentShape();
    if (source == null || sourceShape == null) return false;
    var count = verticalEdgeCount(sourceShape);
    if (count == 0) return false;
    var query = new SelectionRecipe("edge", "line", Vector.Z(), "all", Vector.Z(), count);
    var feature = new FilletFeature(source, radius, null, null, query);
    var id = selectedId;
    if (!addCadFeature(id, "Fillet vertical edges", feature)) return false;
    selectCadFeature(id, feature);
    refreshSelectionRevision();
    return true;
  }

  public function setFilletRadius(id:String, featureId:Int, radius:Float):Void {
    var session = requireCadSession(id);
    var candidate = session.document.featureById(featureId);
    if (candidate == null || !(candidate is FilletFeature)) throw "selected fillet is no longer available";
    var feature = cast(candidate, FilletFeature);
    var previous = feature.radius.value;
    if (radius == previous) return;
    if (!Math.isFinite(radius) || radius <= 0) throw "Fillet radius must be finite and positive";
    applyCadEdit(id, "Edit fillet radius", owner -> {
      var live = owner.document.featureById(featureId) ?? throw "selected fillet is no longer available";
      var current = cast(live, FilletFeature);
      current.radius.set(radius);
      owner.document.recompute();
    }, owner -> {
      var live = owner.document.featureById(featureId) ?? throw "selected fillet is no longer available";
      var current = cast(live, FilletFeature);
      current.radius.set(previous);
      owner.document.recompute();
    });
  }

  function verticalEdgeCount(shape:Shape):Int {
    var count = 0;
    for (index in 0...shape.subshapeCount(CadKit.ShapeKind.Edge)) {
      var edge = shape.subshape(CadKit.ShapeKind.Edge, index);
      defer edge.close();
      if (edge.curveKind() == CadKit.CurveKind.Line) {
        var direction = Vector.fromNative(edge.tangentAt()).normalized();
        if (1.0 - Math.abs(direction.dot(Vector.Z())) <= 0.000001) count++;
      }
    }
    return count;
  }

  function addCadFeature(id:String, label:String, feature:Feature, publishAsOutput:Bool = true):Bool {
    var session = requireCadSession(id);
    var previousOutput = session.document.outputFeatureOrNull();
    return applyCadEdit(id, label, owner -> {
      var transaction = owner.document.beginTransaction();
      try {
        if (feature.document == null) {
          _ = owner.document.add(feature);
          owner.document.trackFeatureCreation(feature);
        } else {
          owner.document.setFeatureActive(feature, true);
        }
        if (publishAsOutput) owner.document.setOutputTracked(feature);
        owner.document.recompute();
        transaction.commit();
      } catch (error:Exception) {
        transaction.cancel();
        throw error;
      }
    }, owner -> {
      var transaction = owner.document.beginTransaction();
      try {
        owner.document.setFeatureActive(feature, false);
        owner.document.setOutputTracked(previousOutput);
        owner.document.recompute();
        transaction.commit();
      } catch (error:Exception) {
        transaction.cancel();
        throw error;
      }
    });
  }

  @:borrowed function selectedCadFeature(id:String):Null<Feature> {
    var key = selectedFeatureKey;
    if (selectedId != id || key == null) return null;
    var marker = key.indexOf(":feature:");
    if (marker < 0 || key.substr(0, marker) != id) return null;
    var index = (switch Int.parse(key.substr(marker + 9).trim()) {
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

  function selectCadFeature(id:String, feature:Feature):Int {
    var session = requireCadSession(id);
    for (index in 0...session.document.featureCount()) {
      if (session.document.featureAt(index) != feature) continue;
      selection.selectedFeatureKey = id + ":feature:" + index;
      return index;
    }
    throw "created CAD feature is missing from its document";
  }

  public function importStep(path:String, ?supplierId:String):Bool {
    if (!canCreate()) return false;
    var supplier = supplierId == null ? null : machinekit.catalog.MotedisCatalog.product(supplierId);
    var model = CadImportedModel.create(path);
    var graph:String;
    var dimensions:CadModelDimensions;
    {
      defer model.close();
      if (supplier != null) model.setSupplierProduct(supplier);
      graph = model.encode();
      dimensions = model.sceneDimensions();
    }
    var data = records();
    var id = allocateId("step");
    var fileName = std.fs.Path.of(path).name();
    var extension = fileName.lastIndexOf(".");
    var sourceName = supplier != null ? supplier.name : extension <= 0 ? fileName : fileName.substr(0, extension);
    data.push(new SceneObjectData {
      id,
      label = sourceName,
      type = "cad-step",
      x = 0.0,
      y = 0.0,
      z = 0.0,
      width = dimensions.width,
      height = dimensions.height,
      depth = dimensions.depth,
      collisionEnabled = false,
      dynamicBody = false,
      mass = 1.0,
      red = 0.72,
      green = 0.74,
      blue = 0.78,
      visible = true,
      cadGraph = graph
    });
    return changeObjects("Import STEP", data, id);
  }

  /** Insert a library part through the same membership edit used by authored CAD. */
  public function insertExtrusion(partId:String,
      length:Float,
      ?slotMate:machinekit.extrusion.ExtrusionMount.ExtrusionSlotMate):Bool {
    if (!canCreate()) return false;
    var component = machinekit.extrusion.ExtrusionLibrary.component(partId, length);
    var pose = materia.assembly.AssemblyFrames.identity();
    if (slotMate != null) {
      if (!(component is machinekit.extrusion.ExtrusionAccessory)) throw "Choose an accessory to mount";
      pose = extrusionPlacement.frame(cast(component, machinekit.extrusion.ExtrusionAccessory), slotMate);
    }
    var model = CadExtrusionModel.create(partId, length);
    var graph:String;
    var dimensions:CadModelDimensions;
    {
      defer model.close();
      if (slotMate != null) model.setSlotMate(slotMate);
      graph = model.encode();
      dimensions = model.sceneDimensions();
    }
    var data = records(), id = allocateId("extrusion");
    data.push(new SceneObjectData {
      id,
      label = component.designation,
      type = app.editor.ExtrusionObjectKind.KIND,
      x = Millimetres.of(pose.x).toMetres().value,
      y = Millimetres.of(pose.y).toMetres().value,
      z = Millimetres.of(pose.z).toMetres().value,
      rotation = [pose.qx, pose.qy, pose.qz, pose.qw],
      width = dimensions.width,
      height = dimensions.height,
      depth = dimensions.depth,
      collisionEnabled = false,
      dynamicBody = false,
      mass = 1.0,
      red = 0.68,
      green = 0.71,
      blue = 0.76,
      visible = true,
      cadGraph = graph
    });
    return changeObjects("Insert extrusion library part", data, id);
  }

  public function importSupplierHardware(path:String, productId:String):Bool {
    if (!canCreate()) return false;
    var imported = CadExtrusionModel.createSupplierHardware(path, productId);
    var graph:String, dimensions:CadModelDimensions;
    {
      defer imported.close();
      graph = imported.encode();
      dimensions = imported.sceneDimensions();
    }
    var data = records(), id = allocateId("supplier-hardware");
    data.push(new SceneObjectData {
      id,
      label = machinekit.catalog.MotedisCatalog.product(productId).name,
      type = app.editor.ExtrusionObjectKind.KIND,
      x = 0.0,
      y = 0.0,
      z = 0.0,
      width = dimensions.width,
      height = dimensions.height,
      depth = dimensions.depth,
      collisionEnabled = false,
      dynamicBody = false,
      mass = 1.0,
      red = 0.68,
      green = 0.71,
      blue = 0.76,
      visible = true,
      cadGraph = graph
    });
    return changeObjects("Import verified supplier hardware", data, id);
  }

  public function mountExtrusion(id:String, after:machinekit.extrusion.ExtrusionMount.ExtrusionSlotMate):Bool {
    var model = extrusionPlacement.model(id);
    if (model == null) throw "Select an extrusion accessory";
    var part = model.component();
    if (!(part is machinekit.extrusion.ExtrusionAccessory)) throw "Select an accessory";
    extrusionPlacement.frame(cast(part, machinekit.extrusion.ExtrusionAccessory), after);
    var before = model.slotMate();
    return applyCadEdit(id, "Mount extrusion accessory", session -> {
      var target = cast(session.model, CadExtrusionModel);
      target.setSlotMate(after);
    }, session -> {
      var target = cast(session.model, CadExtrusionModel);
      target.setSlotMate(before);
    });
  }

  public function setExtrusionLength(id:String, value:Float):Void {
    if (requiredObject(id).kind != app.editor.ExtrusionObjectKind.KIND) throw "Select a library extrusion";
    var model = cast(requireCadSession(id).model, CadExtrusionModel);
    var previous = model.length();
    if (previous == null) throw "This accessory has no cut length";
    final previousLength = previous;
    if (previousLength == value) return;
    if (!Math.isFinite(value) || value <= 0) throw "Cut length must be finite and positive";
    extrusionPlacement.validateLength(id, value);
    applyCadEdit(id, "Change extrusion length", session -> {
      extrusionPlacement.validateLength(id, value);
      var target = cast(session.model, CadExtrusionModel);
      target.setLength(value);
    }, session -> {
      var target = cast(session.model, CadExtrusionModel);
      target.setLength(previousLength);
    });
  }

  public function exportSelectedCad(path:String):Void {
    var item = requiredObject(selectedId);
    if (!isCadKind(item.kind)) throw "Select a CAD part to export";
    requireCadSession(item.id).model.exportStep(path);
  }

  public function setBracketHoleRadius(id:String, value:Float):Void {
    if (requiredObject(id).kind != "cad-bracket") throw "Object is not a CAD bracket";
    var model = cadBracketModel(id), before = model.holeRadius();
    if (before == value) return;
    applyCadEdit(id, "Edit bracket hole radius", session -> {
      var target = cast(session.model, CadBracketModel);
      target.setHoleRadius(value);
    }, session -> {
      var target = cast(session.model, CadBracketModel);
      target.setHoleRadius(before);
    });
  }

  public function setBracketWallThickness(id:String, value:Float):Void {
    if (requiredObject(id).kind != "cad-bracket") throw "Object is not a CAD bracket";
    var model = cadBracketModel(id), before = model.wallThickness(), beforeHoleRadius = model.holeRadius();
    if (before == value) return;
    applyCadEdit(id, "Edit bracket wall thickness", session -> {
      var target = cast(session.model, CadBracketModel);
      target.setWallThickness(value);
    }, session -> {
      var target = cast(session.model, CadBracketModel);
      target.setWallThickness(before);
      target.setHoleRadius(beforeHoleRadius);
    });
  }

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

  public function canAddHoleOnSelectedFace():Bool {
    var item = object(selectedId);
    return item != null && item.kind == "cad-plate" && selectedCadFaceIndex >= 0;
  }

  public function addHoleOnSelectedFace(diameter:Float = 0.008):Bool {
    if (!canAddHoleOnSelectedFace()) return false;
    var id = selectedId, faceIndex = selectedCadFaceIndex, x = selectedCadFaceX, y = selectedCadFaceY;
    var edit:Null<CadPlateHoleEdit> = null;
    return applyCadEdit(id, "Add through hole", session -> {
      var model = cast(session.model, CadPlateModel);
      var currentEdit = edit;
      if (currentEdit == null) edit = model.addThroughHole(faceIndex, x, y, diameter);
      else model.setHoleEditActive(currentEdit, true);
    }, session -> {
      var currentEdit = edit;
      if (currentEdit == null) throw "CAD hole edit was not created";
      var model = cast(session.model, CadPlateModel);
      model.setHoleEditActive(currentEdit, false);
    });
  }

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

  public function setExtrusionSlotDistance(id:String, distance:Float):Void {
    var model = extrusionPlacement.model(id);
    if (model == null) throw "Select a mounted accessory";
    var before = model.slotMate();
    if (before == null) throw "This accessory is not mounted";
    if (before.end != null) throw "End caps follow the selected cut end";
    var after:machinekit.extrusion.ExtrusionMount.ExtrusionSlotMate = {
      parent: before.parent,
      face: before.face,
      slot: before.slot,
      distance: distance
    };
    var part = model.component();
    if (!(part is machinekit.extrusion.ExtrusionAccessory)) throw "Select an accessory";
    extrusionPlacement.frame(cast(part, machinekit.extrusion.ExtrusionAccessory), after);
    applyCadEdit(id, "Move accessory along slot", session -> {
      var target = cast(session.model, CadExtrusionModel);
      target.setSlotMate(after);
    }, session -> {
      var target = cast(session.model, CadExtrusionModel);
      target.setSlotMate(before);
    });
  }

  public function detachExtrusion(id:String):Bool {
    var model = extrusionPlacement.model(id);
    if (model == null) return false;
    var before = model.slotMate();
    if (before == null) return false;
    return applyCadEdit(id, "Detach extrusion accessory", session -> {
      var target = cast(session.model, CadExtrusionModel);
      target.setSlotMate(null);
      if (id == selectedId) selection.changed(this);
    }, session -> {
      var target = cast(session.model, CadExtrusionModel);
      target.setSlotMate(before);
      if (id == selectedId) selection.changed(this);
    });
  }

  function changeObjects(label:String, after:Array<SceneObjectData>,
      selection:String):Bool return model.changeObjects(this,
    label,
    after,
    selection);

  function applyCadEdit(id:String,
      label:String, redo:CadDocumentSession->Void, undo:CadDocumentSession->Void):Bool {
    pendingChoice = null;
    return document.apply(new EditOperation(label,
      () -> runCadEdit(id, offeringChoice(id, label, redo, undo), undo),
      () -> runCadEdit(id, undo, redo)));
  }

  /** `redo`, which on failure keeps a pending choice when it made a reference newly ambiguous (TN7). */
  function offeringChoice(id:String,
      label:String, redo:CadDocumentSession->Void, undo:CadDocumentSession->Void):CadDocumentSession->Void {
        return (owner:CadDocumentSession) -> {
          var brokenBefore = owner.document.brokenReferences();
          try {
            redo(owner);
          } catch (error:Exception) {
            for (reference in owner.document.brokenReferences()) {
              if (reference.state != ReferenceState.Ambiguous
                || reference.candidates().length == 0 || brokenBefore.indexOf(reference) >= 0) continue;
              var feature = reference.feature;
              var index = -1;
              for (candidate in 0...feature.topologyReferenceCount()) if (feature.topologyReferenceAt(candidate)
                == reference) index = candidate;
              var what = referenceLabel(feature, reference, index);
              pendingChoice = new PendingReferenceChoice(id,
                label,
                redo,
                undo,
                feature.id.toInt(),
                index,
                reference.fingerprintData(),
                reference.candidates(),
                '$label makes ${what.charAt(0).toLowerCase() + what.substr(1)} match ${reference.candidates().length} elements. Choose the one it means.');
              break;
            }
            throw error;
          }
        };
      }

  /** The edit waiting for the user to say which element a reference means, as a message and candidate descriptions. */
  public function pendingReferenceChoice():Null<{message:String, candidates:Array<String>}> {
    var choice = pendingChoice;
    if (choice == null) return null;
    return {
      message: choice.message,
      candidates: [for (candidate in choice.candidates) candidateText(choice.id, candidate)]
    };
  }

  /** Apply the pending edit with its reference pointed at candidate `candidate`, as one undoable edit. */
  public function resolvePendingReferenceChoice(candidate:Int):Bool {
    var choice = pendingChoice;
    if (choice == null || candidate < 0 || candidate >= choice.candidates.length) return false;
    final activeChoice = choice;
    pendingChoice = null;
    var replacement = activeChoice.candidates[candidate];
    function referenceIn(owner:CadDocumentSession):TopologyReference {
      var feature = owner.document.featureById(activeChoice.featureId);
      if (feature == null || activeChoice.referenceIndex < 0
        || activeChoice.referenceIndex >= feature.topologyReferenceCount())
        throw "the edited feature is no longer available";
      return feature.topologyReferenceAt(activeChoice.referenceIndex);
    }
    // Clear what the failed attempt left behind, then apply the edit, retargeting the reference where it is ambiguous.
    try requireCadSession(activeChoice.id).perform(activeChoice.undo) catch (_:Exception) {
      // The undo sets the old values before it recomputes; a recompute that fails here runs again in the edit below.
    }
    return applyCadEdit(activeChoice.id, activeChoice.label, owner -> {
      try {
        activeChoice.redo(owner);
      } catch (error:Exception) {
        var reference = referenceIn(owner);
        if (reference.state != ReferenceState.Ambiguous) throw error;
        reference.retarget(replacement);
        owner.document.recompute();
      }
    }, owner -> {
      activeChoice.undo(owner);
      cadkit.parametric.TopologyReferenceChange.apply(referenceIn(owner), activeChoice.before, ReferenceState.Remapped);
    });
  }

  /** Drop the pending choice, putting back what the failed edit left behind. */
  public function cancelPendingReferenceChoice():Void {
    var choice = pendingChoice;
    pendingChoice = null;
    if (choice == null) return;
    try {
      requireCadSession(choice.id).perform(choice.undo);
      syncCadSession(choice.id);
    } catch (_:Exception) {
      // The failed edit was already reported; cancelling only puts back what can be put back.
    }
  }

  /** Set any feature's named parameter (`slot.x`, `block.x`) as one undoable edit. */
  public function setCadFeatureParameter(id:String, featureId:Int, parameter:String, value:Float):Void {
    var session = requireCadSession(id);
    var feature = session.document.featureById(featureId);
    if (feature == null) throw "the feature is no longer available";
    var previous = feature.parameter(parameter).value;
    if (value == previous) return;
    if (!Math.isFinite(value)) throw "Feature parameters must be finite";
    applyCadEdit(id, "Edit " + parameter, owner -> {
      var current = owner.document.featureById(featureId);
      if (current == null) throw "the feature is no longer available";
      current.parameter(parameter).set(value);
      owner.document.recompute();
    }, owner -> {
      var current = owner.document.featureById(featureId);
      if (current == null) throw "the feature is no longer available";
      current.parameter(parameter).set(previous);
      owner.document.recompute();
    });
  }

  function runCadEdit(id:String, edit:CadDocumentSession->Void, rollback:CadDocumentSession->Void):Void {
    final session = requireCadSession(id);
    session.perform(edit);
    try syncCadSession(id) catch (error:Exception) {
      try {
        session.perform(rollback);
        syncCadSession(id);
      } catch (_:Exception) {
        // `error` is what is reported.
      }
      throw error;
    }
  }
  function applyConstrainedSketchSnapshot(session:CadDocumentSession, featureId:Int, sketch:ConstrainedSketch):Void {
    var candidate = session.document.featureById(featureId);
    if (candidate == null
      || !(candidate is ConstrainedSketchFeature)) throw "constrained sketch feature is no longer available";
    var feature = cast(candidate, ConstrainedSketchFeature);
    feature.replaceSketch(sketch);
    session.document.recompute();
  }

  function syncCadSession(id:String):Void {
    var item = requiredObject(id);
    var session = requireCadSession(id);
    faceHoverIndexes.remove(id);
    setGeometryData(runtimeFor(id).geometry, session.geometry());
    var values = session.model.sceneDimensions();
    // Scene persistence requires strictly positive authored dimensions, while a
    // valid CAD result can be planar or have kernel-scale numerical thickness.
    item.width = Math.max(Math.abs(values.width), 0.000001);
    item.height = Math.max(Math.abs(values.height), 0.000001);
    item.depth = Math.max(Math.abs(values.depth), 0.000001);
    var fingerprint = selectedCadFaceFingerprint;
    if (id == selectedId && fingerprint != null) {
      var priorIndex = selectedCadFaceIndex;
      var index = -1;
      try index = remapSelectedCadFace(session,
        selectedCadFace, fingerprint) catch (_:Exception) clearSelectedCadFace();
      if (index < 0) clearSelectedCadFace();
      if (priorIndex != index) {
        selection.changed(this);
      }
    }
    publish();
  }

  /** Refine preview meshes after they have had one frame to reach the viewport. */
  public function advanceCadMeshRefinement():Bool {
    var requestFrame = false;
    var refined:Array<String> = [];
    for (id in cadSessions.keys()) {
      var session = cadSessions.get(id);
      if (session == null || !session.needsGeometryRefinement()) continue;
      if (session.requestRefinementFrame()) {
        requestFrame = true;
      } else if (session.refinePublishedGeometry()) {
        refined.push(id);
      }
    }
    for (id in refined) syncCadSession(id);
    return requestFrame;
  }

  /** Find the selected face again after a recompute: by its topological name, then its geometry (TopologyResolver). */
  function remapSelectedCadFace(session:CadDocumentSession,
      priorFace:Null<Shape>, fingerprint:TopologyFingerprint):Int {
    if (priorFace == null) return -1;
    var output = session.document.outputFeatureOrNull();
    var resultShape = output == null ? null : output.currentShape();
    if (resultShape == null) return -1;
    var index = -1;
    var resolution = TopologyResolver.resolve(resultShape, fingerprint, CadKit.ShapeKind.Face, priorFace);
    if (resolution.state == ReferenceState.Resolved) index = resolution.index;
    if (index < 0) return -1;
    var currentFace = resultShape.subshape(CadKit.ShapeKind.Face, index);
    try {
      var currentFingerprint = session.model.faceFingerprint(index);
      var previousFace = selectedCadFace;
      if (previousFace != null) previousFace.close();
      selection.selectedCadFace = currentFace;
      selection.selectedCadFaceIndex = index;
      selection.selectedCadFaceFingerprint = currentFingerprint;
      session.selectedTopology = currentFingerprint;
      return index;
    } catch (error:Exception) {
      currentFace.close();
      throw error;
    }
  }

  function installSelectedCadFace(session:CadDocumentSession, face:Shape, index:Int, x:Float, y:Float):Void {
    try {
      var fingerprint = session.model.faceFingerprint(index);
      var previousFace = selectedCadFace;
      if (previousFace != null) previousFace.close();
      selection.selectedCadFace = face;
      selection.selectedCadFaceIndex = index;
      selection.selectedCadFaceFingerprint = fingerprint;
      selection.selectedCadFaceX = x;
      selection.selectedCadFaceY = y;
      session.selectedTopology = fingerprint;
    } catch (error:Exception) {
      face.close();
      throw error;
    }
  }

  /** Timeline focus is not a face pick. Discard any previous sketch attachment target. */
  @:allow(app.HxonPartProject) function partFocusChanged():Void {
    final project = part;
    if (project == null) return;
    if (select(project.focusedStep == null ? "scene" : project.objectId)) return;
    clearSelectedCadFace();
    refreshSelectionRevision();
  }

  function clearSelectedCadFace():Void {
    partEdgeIndices = [];
    partEdgeSegments = null;
    selection.selectedCadEdgeIndex = -1;
    var session = cadSessions.get(selectedId);
    if (session != null) session.selectedTopology = null;
    var previousFace = selectedCadFace;
    if (previousFace != null) previousFace.close();
    selection.selectedCadFace = null;
    selection.selectedCadFaceIndex = -1;
    selection.selectedCadFaceFingerprint = null;
    selection.selectedCadFaceX = 0.0;
    selection.selectedCadFaceY = 0.0;
    selection.pickedFace = null;
  }

  function refreshSelectionRevision():Void {
    selection.changed(this);
  }

  function markVisualChanged():Void {
    nextVisualRevision++;
    visualRevision = nextVisualRevision;
  }

  /**
   * Replaces a building's records and meshes, preserving stable nodes. A selected element that is gone leaves nothing
   * selected: the plan follows the selection, so any other element could bring another level to it.
   */
  public function replaceGeneratedGeometry(data:Array<SceneObjectData>, geometry:Map<String, GeometryData>):Void {
    final previous = generatedGeometry.copy();
    generatedGeometry.clear();
    try refreshGenerated(data, geometry, null, false) catch (error:Exception) {
      generatedGeometry.clear();
      for (key => mesh in previous) generatedGeometry.set(key, mesh);
      throw error;
    }
  }

  @:allow(app.HxonPartProject)
  function replacePartGeometry(item:SceneObjectData, meshes:Map<String, GeometryData>):Void {
    final old = generatedGeometry.copy();
    generatedGeometry.clear();
    try refreshGenerated([item], meshes) catch (failure:Exception) {
      generatedGeometry.clear();
      for (key => mesh in old) generatedGeometry.set(key, mesh);
      throw failure;
    }
    clearSelectedCadFace();
  }

  public function refreshGenerated(data:Array<SceneObjectData>,
      geometry:Map<String, GeometryData>,
      ?textures:Map<String, PrintedPatternTextures.PatternTexture>,
      selectFirst:Bool = true):Void {
    for (key in geometry.keys()) generatedGeometry.set(key, geometry.get(key));
    if (textures != null) for (key in textures.keys()) {
      generatedTextures.set(key, textures.get(key));
      sceneTextures.remove(key);
    }
    reconcileRecords(data, selectFirst);
  }

  /** Replaces the records. If the selected one is gone, `selectFirst` selects the first record, otherwise the scene. */
  public function reconcileRecords(data:Array<SceneObjectData>, selectFirst:Bool = true):Void {
    var nextSelection = selectedId;
    if (nextSelection != "scene") {
      var exists = false;
      for (record in data) if (record.id == nextSelection) {
        exists = true;
        break;
      }
      if (!exists) nextSelection = selectFirst && data.length > 0 ? data[0].id : "scene";
    }
    replaceObjects(data, nextSelection);
  }

  function replaceObjects(data:Array<SceneObjectData>, selection:String):Void SceneReconciler.replace(this,
    data,
    selection);

  public function setName(id:String, label:String):Void {
    model.validateLabel(label);
    var item = object(id);
    if (item == null) throw "Unknown scene object: " + id;
    var transaction = scene.beginTransaction();
    var changes:Null<ChangeSet> = null;
    try {
      transaction.setName(runtimeFor(id).node, label);
      changes = transaction.commitWithChanges();
    } catch (error:Exception) {
      transaction.dispose();
      throw error;
    }
    model.rename(item, label);
    publish(null, false, changes);
  }

  /** The scene's objects in document order: a view, which later edits change. */
  public function items():ReadonlyArray<EditorSceneObject> return objects;

  /** Marks generated occurrences as pose-driven and supplies their joint properties. */
  public function configureAssemblyOccurrences(occurrenceIds:Array<String>,
      propertyProvider:Null<String->Array<PropertyDescriptor>>,
      ?dragProvider:(String, Array<Float>) -> Null<SceneAssemblyDrag>):Void {
    assemblyDragProvider = dragProvider;
    kinematicOccurrences.clear();
    if (occurrenceIds != null) for (id in occurrenceIds) {
      if (id == null || id.length == 0) throw "Assembly occurrence IDs must be non-empty";
      var sceneId = id.startsWith("project:") ? id : "project:" + id;
      kinematicOccurrences.set(sceneId, true);
    }
    assemblyPropertyProvider = propertyProvider;
    selection.changed(this);
  }

  /**
   * Starts an IK drag of a joint-driven occurrence from `worldPoint` (metres), or null when the
   * occurrence cannot be dragged (not joint-driven, or no movable joint above it).
   */
  public function beginAssemblyDrag(id:String,
      worldPoint:Array<Float>):Null<SceneAssemblyDrag> return assemblyDragProvider == null
    || !kinematicOccurrences.exists(id) ? null : assemblyDragProvider(id,
    worldPoint);

  /**
   * World point (metres) where a ray first meets any displayed surface, selectable
   * or not (generated children, presentation-only nodes), or null on a miss.
   */
  public function surfaceHitRayWithView(view:SceneView,
      originX:Float,
      originY:Float,
      originZ:Float,
      directionX:Float,
      directionY:Float,
      directionZ:Float):Null<Array<Float>> {
    refreshPresentationIfStale();
    var hit = spatial.pickRayWithView(view, originX, originY, originZ, directionX, directionY, directionZ);
    var x = hit.worldX(), y = hit.worldY(), z = hit.worldZ();
    if (hit.node().stableValue() == 0 || !Math.isFinite(x) || !Math.isFinite(y) || !Math.isFinite(z)) return null;
    return [x, y, z];
  }

  /** As `pickRayWithView`, with the world point that was hit (metres). */
  public function pickHitRayWithView(view:SceneView,
      originX:Float,
      originY:Float,
      originZ:Float,
      directionX:Float,
      directionY:Float,
      directionZ:Float):{
        id:String,
        x:Float,
        y:Float,
        z:Float
      } {
    refreshPresentationIfStale();
    var hit = spatial.pickRayWithView(view, originX, originY, originZ, directionX, directionY, directionZ);
    return {id: idForHit(hit), x: hit.worldX(), y: hit.worldY(), z: hit.worldZ()};
  }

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
  }>):Void {
    if (transforms == null) throw "Assembly transforms are required";
    var updates:Array<{
      item:EditorSceneObject,
      runtime:EditorSceneRuntimeObject,
      x:Float,
      y:Float,
      z:Float,
      rotation:Array<Float>
    }> = [];
    var seen = new Map<String, Bool>();
    for (value in transforms) {
      if (value == null || !kinematicOccurrences.exists(value.id) || seen.exists(value.id)
        || !finiteCoordinate(value.x) || !finiteCoordinate(value.y) || !finiteCoordinate(value.z)
        || value.rotation == null || value.rotation.length != 4) throw "Assembly occurrence transform is invalid";
      var norm = 0.0;
      for (component in value.rotation) {
        if (!Math.isFinite(component)) throw "Assembly occurrence rotation must be finite";
        norm += component * component;
      }
      if (Math.abs(norm - 1.0) > 1e-4) throw "Assembly occurrence rotation must be normalized";
      var item = object(value.id);
      var runtime = bridge.runtime(value.id);
      seen.set(value.id, true);
      if (item == null) continue;
      if (runtime == null) throw 'Assembly occurrence has no runtime node "${value.id}"';
      updates.push({item: item, runtime: runtime, x: value.x, y: value.y, z: value.z, rotation: value.rotation.copy()});
    }
    if (updates.length == 0) return;
    var changed:Array<{
      item:EditorSceneObject,
      runtime:EditorSceneRuntimeObject,
      x:Float,
      y:Float,
      z:Float,
      rotation:Array<Float>
    }> = [];
    for (update in updates) if (update.item.x != update.x
      || update.item.y != update.y || update.item.z != update.z || !sameRotation(update.item.rotation,
      update.rotation)) changed.push(update);
    if (changed.length == 0) return;
    var transaction = scene.beginTransaction();
    var changes:Null<ChangeSet> = null;
    try {
      for (update in changed) transaction.setTransform(update.runtime.node,
        objectTransform(update.x, update.y, update.z, update.rotation));
      changes = transaction.commitWithChanges();
    } catch (error:Exception) {
      transaction.dispose();
      throw error;
    }
    var updatedNodes:Array<NodeId> = [];
    for (update in changed) {
      update.item.x = update.x;
      update.item.y = update.y;
      update.item.z = update.z;
      update.item.rotation = update.rotation;
      updatedNodes.push(update.runtime.node);
    }
    publish(updatedNodes, true, changes, true);
  }

  public function object(id:String):Null<EditorSceneObject> {
    if (id == null) return null;
    // Subscribe callers to membership revisions without tracking per-object fields.
    _ = objectMembershipRevision;
    return objectIndex.get(id);
  }

  @:allow(tests.DepthCapture) function runtimeFor(id:String):EditorSceneRuntimeObject {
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
  public function advanceLiveDisplays(controls:app.editor.LiveControls):Bool {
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
      ?hoveredFaceIndex:Int = -1,
      ?collisions:Array<SceneCollision.SceneCollisionPair>,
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
      edgeAngularTolerance:Float = 0.0, toggle:Bool = false):String {
    refreshPresentationIfStale();
    return selectHit(edgeAngularTolerance > 0.0 ? spatial.pickRayWithViewEdges(view,
      originX,
      originY,
      originZ,
      directionX,
      directionY,
      directionZ,
      edgeAngularTolerance) : spatial.pickRayWithView(view,
      originX,
      originY,
      originZ,
      directionX,
      directionY,
      directionZ), toggle);
  }

  /** `pickRayWithView` that also selects what it hit and records the picked face (the read-only viewport's click). */
  public function selectPickedRayWithView(view:SceneView,
      originX:Float,
      originY:Float,
      originZ:Float,
      directionX:Float,
      directionY:Float,
      directionZ:Float,
      edgeAngularTolerance:Float = 0.0):String {
    refreshPresentationIfStale();
    var hit = edgeAngularTolerance > 0.0 ? spatial.pickRayWithViewEdges(view, originX, originY, originZ, directionX,
      directionY,
      directionZ, edgeAngularTolerance) : spatial.pickRayWithView(view, originX, originY, originZ, directionX,
      directionY, directionZ);
    var id = idForHit(hit);
    select(id);
    var previous = selection.pickedFace;
    final overlay = presentation.sourceFaces.face(hit.node());
    selection.pickedFace = pickedFaceOf(id, object(id), hit, overlay >= 0 ? overlay : hit.subelement());
    final focused = syncPartPick(id);
    if (focused || !samePickedFace(previous, selection.pickedFace)) selection.changed(this);
    return id;
  }

  public function pickRayWithView(view:SceneView,
      originX:Float,
      originY:Float,
      originZ:Float,
      directionX:Float,
      directionY:Float,
      directionZ:Float,
      edgeAngularTolerance:Float = 0.0):String {
    refreshPresentationIfStale();
    return idForHit(edgeAngularTolerance > 0.0 ? spatial.pickRayWithViewEdges(view,
      originX,
      originY,
      originZ,
      directionX,
      directionY,
      directionZ,
      edgeAngularTolerance) : spatial.pickRayWithView(view,
      originX,
      originY,
      originZ,
      directionX,
      directionY,
      directionZ));
  }

  static function poseTransform(position:Array<Float>, rotation:Array<Float>, ?target:Transform):Transform {
    if (position == null
      || position.length != 3 || rotation == null || rotation.length != 4) throw "Invalid presentation pose";
    var rigid = Transform3.fromArrays(position, rotation);
    return target == null ? Transform.fromRigidTransform(rigid) : target.setRigidTransform(rigid);
  }

  static function objectTransform(x:Float,
      y:Float, z:Float, rotation:Null<Array<Float>>):Transform return rotation == null
    ? Transform.identity().translated(x,
    y,
    z) : poseTransform([
      x,
      y,
      z
    ],
    rotation);

  static function sameRotation(left:Null<Array<Float>>, right:Null<Array<Float>>):Bool {
    if (left == null || right == null) return left == right;
    if (left.length != 4 || right.length != 4) return false;
    for (index in 0...4) if (left[index] != right[index]) return false;
    return true;
  }

  public function select(id:String):Bool return selection.select(this, id);

  public function treeSelectionKey():String {
    var key = selectedFeatureKey;
    return key == null ? selectedId : key;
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

  public function cadFeatureNames(id:String):Array<String> {
    var item = object(id);
    if (item == null || !isCadKind(item.kind)) return [];
    return requireCadSession(id).model.featureNames();
  }

  public function cadFeatureCount(id:String):Int {
    var item = object(id);
    return item == null || !isCadKind(item.kind) ? 0 : requireCadSession(id).document.featureCount();
  }

  /** A tree row's text: the feature's label (or its type), led by its group; suppressed and rolled-back steps say so. */
  public function cadFeatureNameAt(id:String, index:Int):String {
    var item = object(id);
    if (item == null || !isCadKind(item.kind)) return "Feature";
    var document = requireCadSession(id).document;
    var feature = document.featureAt(index);
    var name = feature.label != "" ? feature.label : feature.serializationType();
    if (feature.group != "") name = feature.group + " · " + name;
    if (!feature.active) return "Inactive · " + name;
    return document.rollbackIndex >= 0 && index > document.rollbackIndex ? "Rolled back · " + name : name;
  }

  /** The history row selected in the tree for CAD object `id`, or -1. */
  function selectedCadFeatureIndex(id:String):Int {
    var key = selectedFeatureKey;
    if (selectedId != id || key == null) return -1;
    var marker = key.indexOf(":feature:");
    if (marker < 0 || key.substr(0, marker) != id) return -1;
    var index = (switch Int.parse(key.substr(marker + 9).trim()) {
      case Ok(v): (v:Null<Int>);
      case Err(_): null;
    });
    var count = requireCadSession(id).document.featureCount();
    return index == null || index < 0 || index >= count ? -1 : index;
  }

  /** A generated part's step, from its source id (`occurrence#featureId`): the scene object and the document feature. */
  function historyStep(sourceId:String):Null<{object:String, occurrence:String, featureId:Int}> {
    var map = sourceMap;
    if (map == null) return null;
    for (feature in map.features) {
      if (feature.id != sourceId) continue;
      var objectId = "project:" + feature.occurrence, hash = sourceId.lastIndexOf("#");
      var featureId = hash < 0 ? null : (switch Int.parse(sourceId.substr(hash + 1).trim()) {
        case Ok(v): (v:Null<Int>);
        case Err(_): null;
      });
      if (featureId == null || !histories.has(objectId) || object(objectId) == null) return null;
      return {object: objectId, occurrence: feature.occurrence, featureId: featureId};
    }
    return null;
  }

  /** Whether the generated part owning step `sourceId` can be shown as it stood after that step. */
  public function canRollBackToStep(sourceId:String):Bool {
    var step = historyStep(sourceId);
    if (step == null) return false;
    var index = histories.featureIndex(step.object, step.featureId);
    return index >= 0 && index != histories.shownIndex(step.object);
  }

  /** Show the part as it stood after step `sourceId`. View state: no undo entry, nothing saved. */
  public function rollBackToStep(sourceId:String):Bool {
    var step = historyStep(sourceId);
    if (step == null || !canRollBackToStep(sourceId)) return false;
    histories.session(step.object).rollTo(histories.featureIndex(step.object, step.featureId));
    showHistory(step.object, step.occurrence);
    return true;
  }

  /** Whether the generated part behind scene object `objectId` is rolled back. */
  public function isHistoryRolledBack(objectId:String):Bool return histories.has(objectId)
    && histories.session(objectId).document.rollbackIndex >= 0;

  public function rollHistoryForward(objectId:String):Bool {
    if (!isHistoryRolledBack(objectId)) return false;
    histories.session(objectId).rollTo(-1);
    showHistory(objectId, objectId.substr("project:".length));
    return true;
  }

  function showHistory(objectId:String, occurrence:String):Void {
    var session = histories.session(objectId);
    faceHoverIndexes.remove(objectId);
    setGeometryData(runtimeFor(objectId).geometry, session.geometry());
    if (selectedId == objectId) clearSelectedCadFace();
    var map = sourceMap;
    if (map != null) histories.restyleSteps(objectId, occurrence, map);
    publish();
  }

  /** A history row other than the one the view already ends at is selected. */
  public function canRollBackToSelectedFeature():Bool {
    var item = object(selectedId);
    if (item == null || item.kind != "cad-part" || activeSketchEdit != null) return false;
    var index = selectedCadFeatureIndex(selectedId);
    if (index < 0) return false;
    var document = requireCadSession(selectedId).document;
    return index != (document.rollbackIndex < 0 ? document.featureCount() - 1 : document.rollbackIndex);
  }

  /** Show the part as it stood after the selected feature. View state: it adds nothing to undo history and is not saved. */
  public function rollBackToSelectedFeature():Bool {
    if (!canRollBackToSelectedFeature()) return false;
    var id = selectedId;
    requireCadSession(id).rollTo(selectedCadFeatureIndex(id));
    syncCadSession(id);
    return true;
  }

  public function canRollForward():Bool {
    var item = object(selectedId);
    return item != null && item.kind == "cad-part"
      && activeSketchEdit == null && requireCadSession(selectedId).document.rollbackIndex >= 0;
  }

  public function rollForward():Bool {
    if (!canRollForward()) return false;
    var id = selectedId;
    requireCadSession(id).rollTo(-1);
    syncCadSession(id);
    return true;
  }

  public function canBeginSelectedSketchEdit():Bool {
    var key = selectedFeatureKey;
    if (activeSketchEdit != null || key == null) return false;
    var marker = key.indexOf(":feature:");
    if (marker < 0) return false;
    var index = (switch Int.parse(key.substr(marker + 9).trim()) {
      case Ok(v): (v:Null<Int>);
      case Err(_): null;
    });
    if (index == null) return false;
    try {
      var feature = requireCadSession(selectedId).document.featureAt(index);
      return feature.active && (feature is ConstrainedSketchFeature);
    } catch (_:Exception) {
      return false;
    }
  }

  public function beginSelectedSketchEdit():Bool {
    if (!canBeginSelectedSketchEdit()) return false;
    var key = selectedFeatureKey;
    if (key == null) return false;
    var marker = key.indexOf(":feature:");
    if (marker < 0) return false;
    var index = (switch Int.parse(key.substr(marker + 9).trim()) {
      case Ok(v): (v:Null<Int>);
      case Err(_): null;
    });
    if (index == null) return false;
    final draft = requireCadSession(selectedId).beginSketchEdit(index);
    var feature = draft.feature ?? throw "Sketch draft has no constrained sketch feature";
    openCadSketch(selectedId, draft, feature.workplane());
    refreshSelectionRevision();
    return true;
  }

  function openCadSketch(id:String, session:CadSketchEditSession, plane:Plane):Void {
    final units = session.draft.editor.peek().units;
    sketchController.open(session.draft, () -> {
      final item = object(id);
      var rotation:Null<Array<Float>> = item == null ? null : item.rotation;
      if (rotation != null && rotation.length != 4) rotation = null;
      return new cadkit.sketch.edit.SketchSpace(plane, units,
        item == null ? null : new Vector(item.x, item.y, item.z), rotation);
    });
    activeSketchEdit = session;
    activeSketchObjectId = id;
  }

  function closeCadSketch():Void {
    sketchController.close();
    activeSketchEdit = null;
    activeSketchObjectId = null;
    sketchPointDrag = null;
  }

  public function hasActiveSketchEdit():Bool return sketchController.editor() != null;

  public function sketchSupportsCommand(name:String, argument:String = ""):Bool
    return sketchController.supportsCommand(name, argument);

  public function sketchSupportsTool(name:String):Bool return sketchController.supportsTool(name);

  public function sketchRemoval():Null<cadkit.sketch.edit.ContourRemoval> return sketchController.removal();

  function restoreSketchDraft(owner:SceneObjectData):Void {
    var encoded = owner.sketchDraft;
    if (encoded == null) return;
    var restored:SketchDraftRecord = SketchDraftCodec.decode(encoded);
    var session = requireCadSession(owner.id);
    if (restored.featureIndex < 0) {
      if (!ObjectKindRegistry.require(owner.type).supportsSketchEdit())
        throw "new sketch drafts require a generic CAD part";
      openCadSketch(owner.id, session.beginNewSketchEdit(restored.sketch.plane, restored.sketch.units, restored.sketch),
        restored.sketch.plane);
      selection.selectedFeatureKey = null;
    } else {
      if (restored.featureIndex >= session.document.featureCount()) throw "sketch draft references a missing feature";
      var feature = session.document.featureAt(restored.featureIndex);
      if (!(feature is ConstrainedSketchFeature)
        || !feature.active) throw "sketch draft must reference an active constrained sketch feature";
      var sketchFeature = cast(feature, ConstrainedSketchFeature);
      openCadSketch(owner.id, session.beginSketchEdit(restored.featureIndex, restored.sketch),
        sketchFeature.workplane());
      selection.selectedFeatureKey = owner.id + ":feature:" + restored.featureIndex;
    }
    selection.selectedId = owner.id;
    savedSketchDraftRevision = sketchDraftRevision;
    savedSketchDraftPresent = true;
    refreshSelectionRevision();
  }

  function sketchDraftFeatureIndex(draft:CadSketchEditSession):Int {
    if (draft.feature == null) return -1;
    var ownerId = activeSketchObjectId;
    if (ownerId == null) throw "sketch draft has no owning CAD object";
    var session = requireCadSession(ownerId);
    for (index in 0...session.document.featureCount()) if (session.document.featureAt(index)
      == draft.feature) return index;
    throw "sketch draft feature is no longer in its document";
  }

  public function sketchDraftPlane():Null<Plane> return sketchController.plane();

  public function sketchDraftSnapshot():Null<ConstrainedSketch> return sketchController.snapshot();

  public function sketchDraftSolution():Null<SolvedSketch> return sketchController.solution();

  public function canApplySelectedSketchEdit():Bool {
    if (part != null) return part?.editingSketch == true && sketchEditingDimension() == null && sketchRemoval() == null;
    return sketchController.canApply();
  }

  public function sketchEditSummary():Null<String> return sketchController.summary();

  public function cancelSelectedSketchEdit():Bool {
    final project = part;
    if (project != null && project.editingSketch) {
      project.cancelSketch();
      return true;
    }
    if (activeSketchEdit == null) return false;
    closeCadSketch();
    refreshSelectionRevision();
    return true;
  }

  public function applySelectedSketchEdit():Bool {
    final project = part;
    if (project != null) return switch project.applySketch() {
      case Ok(_): true;
      case Err(_): false;
    };
    var draft = activeSketchEdit;
    if (draft == null) return false;
    var id = activeSketchObjectId;
    if (id == null || object(id) == null) throw "sketch draft owner is no longer in the scene";
    final ownerId = id;
    if (!canApplySelectedSketchEdit()) throw "sketch draft needs a solved, closed profile before it can be applied";

    var existingFeature = draft.feature;
    if (existingFeature == null) {
      var feature = new ConstrainedSketchFeature(draft.sketch.snapshot());
      if (!addCadFeature(ownerId, "Create constrained sketch", feature)) return false;
      selectCadFeature(ownerId, feature);
      closeCadSketch();
      refreshSelectionRevision();
      return true;
    }

    var beforeSketch = existingFeature.sketch();
    var afterSketch = draft.sketch.snapshot();
    var featureId = existingFeature.id.toInt();
    var operation = new EditOperation("Edit constrained sketch", () -> {
      runCadEdit(ownerId,
        session -> applyConstrainedSketchSnapshot(session, featureId, afterSketch),
        session -> applyConstrainedSketchSnapshot(session, featureId, beforeSketch));
    }, () -> {
      runCadEdit(ownerId,
        session -> applyConstrainedSketchSnapshot(session, featureId, beforeSketch),
        session -> applyConstrainedSketchSnapshot(session, featureId, afterSketch));
    });
    document.apply(operation);
    closeCadSketch();
    refreshSelectionRevision();
    return true;
  }

  public function selectAtXY(x:Float, y:Float):String {
    refreshPresentationIfStale();
    return selectHit(spatial.pickRay(x, y, 1000001.0, 0.0, 0.0, -1.0));
  }

  public function selectAtRay(originX:Float,
      originY:Float,
      originZ:Float,
      directionX:Float,
      directionY:Float,
      directionZ:Float):String {
    refreshPresentationIfStale();
    return selectHit(spatial.pickRay(originX, originY, originZ, directionX, directionY, directionZ));
  }

  @:allow(app.HxonPartProject)
  function showPartEdges(id:String, indices:Array<Int>):Void {
    select(id);
    clearSelectedCadFace();
    final snapshot = object(id)?.meshSnapshot;
    final mesh = snapshot == null ? null : generatedGeometry.get(snapshot);
    if (mesh is CadGeometryData) setPartEdges(cast(mesh, CadGeometryData), indices);
    selection.changed(this);
  }

  function setPartEdges(cad:CadGeometryData, indices:Array<Int>):Void {
    partEdgeIndices = indices.copy();
    selection.selectedCadEdgeIndex = indices.length == 0 ? -1 : indices[indices.length - 1];
    partEdgeSegments = indices.length == 0
      ? null : [for (index in indices) for (segment in cad.edgeSegments(index)) segment];
  }

  function selectHit(hit:PickResult, toggle:Bool = false):String {
    final prior = partEdgeIndices;
    var previousFace = selectedCadFaceIndex;
    var previousEdge = selectedCadEdgeIndex;
    var id = idForHit(hit);
    // A missed toggle must leave the current edge set intact.
    if ((part?.pickingEdges == true || (toggle && prior.length > 0))
      && (id != selectedId || hit.subelement() < 0 || (hit.subelement() & 0x40000000) == 0)) return selectedId;
    // Keep a selected feature-tree row while picking a replacement face on the same part.
    if (id != selectedId || (activeSketchEdit != null && selectedFeatureKey != null)) select(id);
    clearSelectedCadFace();
    var item = object(id);
    var subelement = hit.subelement();
    var sourceFace = presentation.sourceFaces.face(hit.node());
    if (sourceFace >= 0) subelement = sourceFace;
    // Stock meshes have no subelement ranges: the hit reports its triangle plus one.
    if (item != null && item.kind == StockSimulationSession.KIND
      && subelement > 0 && (subelement & 0x40000000) == 0) stockSimulation(id).pick(subelement - 1);
    if (item != null && (isCadKind(item.kind)
      || ObjectKindRegistry.require(item.kind).hasGeneratedGeometry()) && (subelement & 0x40000000) != 0) {
      selection.selectedCadEdgeIndex = (subelement & 0x3fffffff) - 1;
      final snapshot = item.meshSnapshot;
      final project = part;
      if (project != null && id == project.objectId && (!project.editingFeature || project.pickingReference
        || project.pickingEdges) && !project.rolledBack && snapshot != null) {
        final mesh = generatedGeometry.get(snapshot);
        if (mesh is CadGeometryData) {
          final cad = cast(mesh, CadGeometryData);
          final index = selectedCadEdgeIndex;
          final next = (toggle || project.pickingEdges) && !project.pickingReference ? prior.copy() : [];
          if (!next.remove(index)) next.push(index);
          setPartEdges(cad, next);
        }
      }
    } else if (item != null && isCadKind(item.kind) && subelement >= 0) {
      var session = requireCadSession(id);
      try {
        var index = hit.subelement();
        var output = session.document.outputFeatureOrNull();
        var shape = output == null ? null : output.currentShape();
        if (shape == null) throw "CAD output has no evaluated faces";
        var face = shape.subshape(CadKit.ShapeKind.Face, index);
        installSelectedCadFace(session, face, index, hit.worldX() - item.x, hit.worldY() - item.y);
      } catch (_:Exception) {
        clearSelectedCadFace();
      }
    }
    var sources = sourceMap;
    if (item != null && item.kind == "cad-preview" && sources != null && subelement >= 0
      && (subelement & 0x40000000) == 0 && sources.features.filter(feature -> "project:" + feature.occurrence
      == id).length > 0) selection.selectedCadFaceIndex = subelement;
    var previousPicked = selection.pickedFace;
    selection.pickedFace = pickedFaceOf(id, item, hit, subelement);
    final focused = syncPartPick(id);
    if (focused || prior.length != partEdgeIndices.length || previousFace != selectedCadFaceIndex
      || previousEdge != selectedCadEdgeIndex
      || !samePickedFace(previousPicked, selection.pickedFace)) selection.changed(this);
    return id;
  }

  /**
   * The face a click landed on, for the status bar: the hit's face index (a CAD-document part's own index when it has one) with the
   * hit point in the part's frame and, for a CAD part, the face's persistent name. Null for a click on nothing, an edge, or a stock mesh.
   */
  function pickedFaceOf(id:String, item:Null<EditorSceneObject>, hit:PickResult, subelement:Int):Null<PickedFace> {
    if (item == null || id == "scene" || subelement < 0 || (subelement & 0x40000000) != 0
      || item.kind == StockSimulationSession.KIND) return null;
    var index = isCadKind(item.kind) ? selectedCadFaceIndex : subelement;
    if (index < 0) return null;
    var point:Null<Array<Float>> = null;
    try {
      var node = info(id).worldTransform();
      point = SelectionReference.localPointMm([for (i in 0...16) node.element(i)], hit.worldX(), hit.worldY(),
        hit.worldZ());
    } catch (_:Exception) {
      // Leave the local hit point null when the node transform is unavailable.
    }
    var name:Null<String> = null;
    if (isCadKind(item.kind)) try {
      var output = requireCadSession(id).document.outputFeatureOrNull();
      var shape = output == null ? null : output.currentShape();
      if (shape != null
        && index < shape.subshapeCount(CadKit.ShapeKind.Face)) name = shape.elementName(CadKit.ShapeKind.Face, index);
    } catch (_:Exception) {
      // Leave the face name null when the CAD output shape is unavailable.
    }
    final project = part;
    if (project != null && id == project.objectId) name = project.faceName(index);
    return new PickedFace(index, point, name);
  }

  function syncPartPick(id:String):Bool {
    final project = part;
    if (project == null) return false;
    return project.focusPickedFace(id == project.objectId ? (pickedFace?.index ?? -1) : -1);
  }

  static function samePickedFace(a:Null<PickedFace>, b:Null<PickedFace>):Bool return a == null ? b == null : a.same(b);

  /** The face recorded by the last click on the selected part, or null. */
  public var pickedFace:Null<PickedFace> {
    get return selection.pickedFace;
  }

  function idForHit(hit:PickResult):String {
    var id = bridge.idForNode(hit.node());
    if (id == null) id = presentation.sourceFaces.owner(hit.node());
    return id == null ? "scene" : id;
  }

  public function context():CommandContext {
    return new CommandContext(document,
      selectedId == "scene" ? [] : [selectedId],
      "scene-viewport",
      null,
      "scene-editor");
  }

  /** Orthographic world-space picking against the same published geometry. */
  public function pick(x:Float, y:Float):String {
    refreshPresentationIfStale();
    var hit = spatial.pickRay(x, y, 1000001.0, 0.0, 0.0, -1.0);
    return idForHit(hit);
  }

  /** Pick the object and CAD face used by the viewport hover presentation. */
  public function hoverHit(x:Float, y:Float):{id:String, faceIndex:Int} {
    return hoverHitRay(x, y, 1000001.0, 0.0, 0.0, -1.0);
  }

  /** Perspective variant of hoverHit, using the same presented geometry. */
  public function hoverHitRay(originX:Float,
      originY:Float,
      originZ:Float,
      directionX:Float,
      directionY:Float,
      directionZ:Float):{
        id:String,
        faceIndex:Int
      } {
    refreshPresentationIfStale();
    return resolveHover(spatial.pickRay(originX, originY, originZ, directionX, directionY, directionZ));
  }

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
      } {
    refreshPresentationIfStale();
    return resolveHover(spatial.pickRayWithView(view, originX, originY, originZ, directionX, directionY, directionZ));
  }

  function resolveHover(hit:PickResult):{id:String, faceIndex:Int} {
    var id = idForHit(hit);
    var faceIndex = -1;
    var item = object(id);
    var subelement = hit.subelement();
    if (item != null && isFaceHoverKind(item.kind) && (subelement & 0x40000000) == 0 && subelement >= 0) {
      faceIndex = subelement;
      ensureFaceHoverPresentation(id, faceIndex);
    }
    return {id: id, faceIndex: faceIndex};
  }

  function ensureFaceHoverPresentation(id:String, faceIndex:Int):Void presentation.ensureFaceHover(this, id, faceIndex);

  public function pickRay(originX:Float,
      originY:Float,
      originZ:Float,
      directionX:Float,
      directionY:Float,
      directionZ:Float):String {
    refreshPresentationIfStale();
    var hit = spatial.pickRay(originX, originY, originZ, directionX, directionY, directionZ);
    return idForHit(hit);
  }

  public function setPosition(id:String, axis:Int, value:Float):Void {
    if (axis < 0 || axis > 1 || value != value
      || value - value != 0.0 || Math.abs(value) > 1000000) throw "Position requires a finite X or Y coordinate";
    var item = requiredObject(id);
    setPositionXY(id, axis == 0 ? value : item.x, axis == 1 ? value : item.y);
  }

  /** Updates both planar coordinates atomically; used for live viewport previews. */
  public function setPositionXY(id:String, x:Float, y:Float):Void {
    if (!finiteCoordinate(x) || !finiteCoordinate(y)) throw "Position requires finite X and Y coordinates";
    if (!canMoveObject(id)) throw "Assembly occurrence positions are driven by their joints";
    var item = object(id);
    if (item == null) throw "Unknown scene object: " + id;
    var runtime = runtimeFor(id);
    var current = objectTransform(x, y, item.z, item.rotation);
    var transaction = scene.beginTransaction();
    var changes:Null<ChangeSet> = null;
    try {
      transaction.setTransform(runtime.node, current);
      changes = transaction.commitWithChanges();
    } catch (error:Exception) {
      transaction.dispose();
      throw error;
    }
    item.x = x;
    item.y = y;
    publish([runtime.node], item.collisionEnabled, changes);
  }

  /** Records a move whose final position has already been applied as a drag preview. */
  public function recordMove(id:String, fromX:Float, fromY:Float, toX:Float, toY:Float):Bool {
    if (!finiteCoordinate(fromX) || !finiteCoordinate(fromY)
      || !finiteCoordinate(toX) || !finiteCoordinate(toY)) throw "Move requires finite planar coordinates";
    if (object(id) == null) throw "Unknown scene object: " + id;
    if (!canMoveObject(id)) return false;
    if (fromX == toX && fromY == toY) return false;
    var recorded = document.record(new EditOperation("Move object",
      () -> setPositionXY(id, toX, toY),
      () -> setPositionXY(id, fromX, fromY)));
    if (recorded) noteSemanticAction("drag.commit", {id: id, from: [fromX, fromY], to: [toX, toY]});
    return recorded;
  }

  public function noteSemanticAction(action:String, data:Any):Void {
    var observer = onSemanticAction;
    if (observer != null) observer(action, data);
  }

  public function nudgeSelected(deltaX:Float, deltaY:Float):Bool {
    var item = object(selectedId);
    if (item == null || !finiteCoordinate(deltaX) || !finiteCoordinate(deltaY)
      || (deltaX == 0.0 && deltaY == 0.0) || !canMoveObject(selectedId)) return false;
    var fromX = item.x;
    var fromY = item.y;
    var toX = Math.max(-1000000.0, Math.min(1000000.0, fromX + deltaX));
    var toY = Math.max(-1000000.0, Math.min(1000000.0, fromY + deltaY));
    if (fromX == toX && fromY == toY) return false;
    final itemId = item.id;
    return document.apply(new EditOperation("Nudge object",
      () -> setPositionXY(itemId, toX, toY),
      () -> setPositionXY(itemId, fromX, fromY)));
  }

  static inline function finiteCoordinate(value:Float):Bool return value == value
    && value - value == 0.0 && Math.abs(value) <= 1000000;

  public function isVisible(id:String):Bool {
    var item = object(id);
    return item != null && app.editor.SceneVisibility.shown(item.visible, item.hiddenBy);
  }

  public function setVisible(id:String, visible:Bool):Void {
    var item = object(id);
    if (item == null) throw "Unknown scene object: " + id;
    var transaction = scene.beginTransaction();
    var changes:Null<ChangeSet> = null;
    try {
      transaction.setVisibility(runtimeFor(id).node, app.editor.SceneVisibility.shown(visible, item.hiddenBy));
      changes = transaction.commitWithChanges();
    } catch (error:Exception) {
      transaction.dispose();
      throw error;
    }
    item.visible = visible;
    publish(null, false, changes);
  }

  public function setDimensions(id:String, width:Float, height:Float, ?depth:Float):Void {
    var chosenDepth = depth == null ? requiredObject(id).depth : depth;
    if (!validDimension(width) || !validDimension(height)
      || !validDimension(chosenDepth)) throw "Rectangle dimensions must be finite and positive";
    var target = object(id);
    if (target == null) throw "Unknown scene object: " + id;
    if (isCadKind(target.kind)) {
      var before = requireCadSession(id).model.sceneDimensions();
      if (before.width == width && before.height == height && before.depth == chosenDepth) return;
      applyCadEdit(id,
        "Edit CAD dimensions",
        session -> session.model.setSceneDimensions(width, height, chosenDepth),
        session -> session.model.setSceneDimensions(before.width, before.height, before.depth));
      return;
    }
    if (ObjectKindRegistry.require(target.kind).isPrimitive()) {
      if (target.width == width && target.height == height && target.depth == chosenDepth) return;
      var runtime = runtimeFor(id);
      var geometry:Null<Geometry> = null;
      var transaction = scene.beginTransaction();
      var changes:Null<ChangeSet> = null;
      try {
        geometry = scene.createGeometry();
        setGeometryData(geometry, boxGeometry(width, height, chosenDepth));
        transaction.setGeometry(runtime.node, geometry);
        failIfInjected("prepare.existing-geometry");
        failIfInjected("prepare.existing-object");
        changes = transaction.commitWithChanges();
      } catch (error:Exception) {
        transaction.dispose();
        if (geometry != null) geometry.dispose();
        throw error;
      }
      bridge.attach(id, runtime.node, geometry, runtime.material);
      target.width = width;
      target.height = height;
      target.depth = chosenDepth;
      publish([runtime.node], target.collisionEnabled, changes);
      releaseGeometry(runtime.geometry);
      return;
    }
    var data = records();
    for (item in data) if (item.id == id) {
      item.width = width;
      item.height = height;
      item.depth = chosenDepth;
    }
    replaceObjects(data, selectedId);
  }

  public function setCadParameter(id:String, name:String, value:Float):Void {
    if (!validDimension(value) && name != CadPlateModel.HOLE_X
      && name != CadPlateModel.HOLE_Y) throw "CAD dimensions must be finite and positive";
    if ((name == CadPlateModel.HOLE_X
      || name == CadPlateModel.HOLE_Y) && !finiteCoordinate(value)) throw "Hole position must be finite";
    var target = requiredObject(id);
    if (target.kind != "cad-plate") throw "Object is not a CAD plate";
    var values = cadPlateModel(id).parameters();
    var before:Float = switch (name) {
      case CadPlateModel.WIDTH:
        values.width;
      case CadPlateModel.HEIGHT:
        values.height;
      case CadPlateModel.THICKNESS:
        values.thickness;
      case CadPlateModel.HOLE_DIAMETER:
        values.holeDiameter;
      case CadPlateModel.HOLE_X:
        values.holeX;
      case CadPlateModel.HOLE_Y:
        values.holeY;
      default:
        throw "Unknown CAD parameter";
    };
    var next = [{name: name, value: value}];
    var previous = [{name: name, value: before}];
    applyCadEdit(id, "Edit CAD parameter", session -> {
      var model = cast(session.model, CadPlateModel);
      model.setMetreValues(next);
    }, session -> {
      var model = cast(session.model, CadPlateModel);
      model.setMetreValues(previous);
    });
  }

  public function setColour(id:String, red:Float, green:Float, blue:Float):Void {
    if (!validColour(red)
      || !validColour(green) || !validColour(blue)) throw "Rectangle colour channels must be finite values from 0 to 1";
    var item = requiredObject(id);
    setObjectAppearance(item, red, green, blue, item.appearance);
  }

  public function setFinish(id:String, finish:Appearance):Void {
    if (finish == null || finish.finish == null || finish.finish.trim().length == 0
      || !validColour(finish.metallic) || !validColour(finish.roughness)) throw "Invalid surface finish";
    var item = requiredObject(id);
    setObjectAppearance(item, item.red, item.green, item.blue, finish);
  }

  /** Generated source appearance for a project occurrence; remains stable across authored edits. */
  public function configureComponentFinishes(baseline:Array<SceneObjectData>):Void {
    componentFinishes.clear();
    for (item in baseline) componentFinishes.set(item.id, item);
    selection.changed(this);
  }

  public function resetComponentFinish(id:String):Void {
    var source = componentFinishes.get(id);
    if (source == null) throw "Object has no component finish: " + id;
    setObjectAppearance(requiredObject(id), source.red, source.green, source.blue, source.appearance);
  }

  function setObjectAppearance(item:EditorSceneObject,
      red:Float, green:Float, blue:Float, finish:Null<Appearance>):Void {
    if (item.red == red && item.green == green && item.blue == blue && sameFinish(item.appearance, finish)) return;
    var runtime = runtimeFor(item.id);
    var material:Null<Material> = null;
    var transaction = scene.beginTransaction();
    var changes:Null<ChangeSet> = null;
    try {
      material = scene.createMaterial();
      scene.setMaterialData(material, recordMaterial(red, green, blue, finish, item.kind, item.meshSnapshot));
      transaction.setMaterial(runtime.node, material);
      failIfInjected("prepare.existing-material");
      changes = transaction.commitWithChanges();
    } catch (error:Exception) {
      transaction.dispose();
      if (material != null) material.dispose();
      throw error;
    }
    bridge.attach(item.id, runtime.node, runtime.geometry, material);
    item.red = red;
    item.green = green;
    item.blue = blue;
    item.appearance = finish;
    publish(null, false, changes);
    runtime.material.dispose();
  }

  function publish(?updatedNodes:Array<NodeId>, ?physicsChanged:Bool = true, ?changes:Null<ChangeSet>,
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
    return visual == null ? [] : visual.nodes();
  }

  public function setWorkerVisualsVisible(visible:Bool):Void {
    if (workerVisuals.iterator().hasNext() == false) return;
    var transaction = scene.beginTransaction();
    defer transaction.dispose();
    for (visual in workerVisuals) transaction.setVisibility(visual.character.root, visible);
    transaction.commit();
    publishRuntimeNodes([]);
  }

  /** Keeps each worker's idle mesh attached to its authored scene node. */
  public function syncWorkerVisuals():Void {
    var active:Map<String, Bool> = new Map();
    for (item in objects) {
      var worker = item.worker;
      if (item.kind != "human-worker" || worker == null) continue;
      active.set(item.id, true);
      var existing = workerVisuals.get(item.id);
      if (failedWorkerVisualAssets.get(item.id) == worker.asset) continue;
      failedWorkerVisualAssets.remove(item.id);
      if (existing != null && existing.assetPath == worker.asset) {
        for (node in existing.nodes()) bridge.mapNode(node, item.id);
        continue;
      }
      if (existing != null) {
        for (node in existing.nodes()) bridge.unmapNode(node);
        existing.dispose(scene, true);
        workerVisuals.remove(item.id);
      }
      try {
        var visual = new WorkerVisual(scene, runtimeFor(item.id).node, worker.asset);
        workerVisuals.set(item.id, visual);
        for (node in visual.nodes()) bridge.mapNode(node, item.id);
      } catch (error:Exception) {
        // A missing asset leaves the authored worker and its selection proxy editable.
        failedWorkerVisualAssets.set(item.id, worker.asset);
        println('materia: worker ${item.id} preview failed: $error');
      }
    }
    for (id in workerVisuals.keys()) if (!active.exists(id)) {
      var old = workerVisuals.get(id);
      if (old != null) {
        for (node in old.nodes()) bridge.unmapNode(node);
        old.dispose(scene, false);
      }
      workerVisuals.remove(id);
      failedWorkerVisualAssets.remove(id);
    }
    for (id in failedWorkerVisualAssets.keys()) if (!active.exists(id)) failedWorkerVisualAssets.remove(id);
  }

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
  public function publishRuntimeNodes(nodes:Array<NodeId>, ?changes:Null<ChangeSet>):Void {
    if (changes == null) requireRenderRefresh();
    else queueRenderChanges(changes);
    markVisualChanged();
    rebuildPresentation(nodes);
  }

  function queueRenderChanges(changes:ChangeSet):Void presentation.queueRenderChanges(changes);

  function requireRenderRefresh():Void presentation.requireRenderRefresh();

  public function takeRenderChanges():Null<ChangeSet> return presentation.takeRenderChanges();

  function refreshPresentationIfStale():Void presentation.refreshIfStale(this);

  function rebuildPresentation(?updatedNodes:Array<NodeId>):Void presentation.rebuild(this, updatedNodes);

  function failIfInjected(point:String):Void {
    var injector = failureInjection;
    if (injector != null) injector(point);
  }

  public function properties():Array<PropertyDescriptor> return ScenePropertyProvider.build(this);

  function appendSketchDraftProperties(result:Array<PropertyDescriptor>,
      draft:CadSketchEditSession, prefix:String):Void {
    var authored = draft.sketch.snapshot();
    for (point in authored.points()) {
      var pointId = point.id;
      result.push(sketchDraftNumberProperty(prefix + "sketch-point-" + pointId + "-x",
        "Point " + pointId + " X", authored.units,
        false, () -> sketchPoint(pointId).x, value -> editSketchDraft(sketch -> {
          var current = sketchPoint(pointId);
          sketch.replacePoint(new SketchPoint(pointId, value, current.y));
        })));
      result.push(sketchDraftNumberProperty(prefix + "sketch-point-" + pointId + "-y",
        "Point " + pointId + " Y", authored.units,
        false, () -> sketchPoint(pointId).y, value -> editSketchDraft(sketch -> {
          var current = sketchPoint(pointId);
          sketch.replacePoint(new SketchPoint(pointId, current.x, value));
        })));
    }
    for (constraint in authored.constraints()) {
      if (!SketchConstraint.isDimension(constraint.kind)) continue;
      var constraintId = constraint.id;
      var unit = constraint.kind == "angle" ? "rad" : authored.units;
      var positive = constraint.kind != "angle";
      if (constraint.reference) {
        // A reference dimension shows what the solved sketch measures; it cannot be edited.
        result.push(sketchDraftNumberProperty(prefix + "sketch-dimension-" + constraintId,
          "Reference " + constraintId,
          unit,
          false,
          () -> measuredDimension(constraintId),
          null));
      } else {
        result.push(sketchDraftNumberProperty(prefix + "sketch-dimension-" + constraintId,
          "Dimension " + constraintId,
          unit,
          positive,
          () -> sketchConstraint(constraintId).value,
          value -> editSketchDraft(sketch -> sketch.replaceConstraint(sketchConstraint(constraintId)
          .withValue(value)))));
      }
      result.push(sketchReferenceProperty(prefix + "sketch-dimension-" + constraintId + "-reference", constraintId));
    }
  }

  /** A reference dimension's measured value in the draft's solution (its stored value until it has one). */
  function measuredDimension(constraintId:String):Float {
    var solution = sketchController.solution();
    if (solution != null) try return solution.measured(constraintId) catch (_:Exception) {
      // The solution has no measurement for it yet: the stored value stands.
    }
    return sketchConstraint(constraintId).value;
  }

  /**
   * Whether a dimension is a reference (measured) one. Made driving again, it takes its measured value, so the
   * sketch does not jump.
   */
  function sketchReferenceProperty(key:String, constraintId:String):PropertyDescriptor {
    var options = new PropertyDescriptorOptions {category = "Sketch draft", recordHistory = false};
    return new PropertyDescriptor(key, "Reference " + constraintId + " (measured)",
      PropertyType.Bool, () -> PropertyValue.Bool(sketchConstraint(constraintId).reference), (_,
      value) -> switch (value) {
        case PropertyValue.Bool(reference):
          var current = sketchConstraint(constraintId);
          if (current.reference == reference) return;
          var measured = reference ? current.value : measuredDimension(constraintId);
          editSketchDraft(sketch -> sketch.replaceConstraint(current.withValue(measured)
            .asReference(reference)));
        default:
          throw "A reference setting must be boolean";
      }, options);
  }

  /** A sketch draft number; without `write` it is read-only. */
  function sketchDraftNumberProperty(key:String,
      label:String,
      unit:String,
      positive:Bool,
      read:Void->Float,
      write:Null<Float->Void>):PropertyDescriptor {
    var options = new PropertyDescriptorOptions {category = "Sketch draft", recordHistory = false, readOnly = write
      == null, unit, minimum = positive ? 0.000001 : null, step = 0.1, validator = (_, value) -> {
        var number:Null<Float> = switch (value) {
          case PropertyValue.Float(next):
            next;
          case PropertyValue.Int(next):
            next;
          default:
            null;
        };
        return number == null || !Math.isFinite(number)
          || (positive && number <= 0)
          ? (positive ? "Value must be finite and positive" : "Value must be finite") : null;
      }
    };
    var descriptor = new PropertyDescriptor(key,
      label, PropertyType.Float, () -> PropertyValue.Float(read()), (_,
      value) -> {
        var number:Float = switch (value) {
          case PropertyValue.Float(next):
            next;
          case PropertyValue.Int(next):
            next;
          default:
            throw "Sketch values must be numeric";
        };
        if (!Math.isFinite(number)
          || (positive && number <= 0)) throw (positive
          ? "Value must be finite and positive" : "Value must be finite");
        var apply = write;
        if (apply == null) throw "This value is measured, not edited";
        apply(number);
      }, options);
    return descriptor;
  }

  function sketchPoint(id:String):SketchPoint {
    var draft = activeSketchEdit;
    if (draft == null) throw "Sketch draft is no longer active";
    for (point in draft.sketch.snapshot().points()) if (point.id == id) return point;
    throw "Sketch draft point no longer exists: " + id;
  }

  function sketchConstraint(id:String):SketchConstraint {
    var draft = activeSketchEdit;
    if (draft == null) throw "Sketch draft is no longer active";
    for (constraint in draft.sketch.snapshot().constraints()) if (constraint.id == id) return constraint;
    throw "Sketch draft constraint no longer exists: " + id;
  }

  function editSketchDraft(change:ConstrainedSketch->Void):Void sketchController.edit(change);

  function dimensionProperty(id:String, axis:Int, prefix:String):PropertyDescriptor {
    var settings = new PropertyDescriptorOptions {category = "Geometry",
      recordHistory = !isCadKind(requiredObject(id).kind), unit = "m", minimum = 0.000001, maximum = 1000000.0,
      step = 0.1, validator = (_, value) -> {
        var number:Null<Float> = switch (value) {
          case PropertyValue.Float(next):
            next;
          case PropertyValue.Int(next):
            next;
          default:
            null;
        };
        return number == null || !validDimension(number) ? "Dimension must be finite and positive" : null;
      }
    };
    var key = ["width", "height", "depth"][axis], label = ["Width", "Height", "Depth"][axis];
    return new PropertyDescriptor(prefix + key, label, PropertyType.Float, () -> {
      var item = requiredObject(id);
      return PropertyValue.Float(axis == 0 ? item.width : axis == 1 ? item.height : item.depth);
    }, (_, value) -> {
      var item = requiredObject(id);
      var number:Float = switch (value) {
        case PropertyValue.Float(next):
          next;
        case PropertyValue.Int(next):
          next;
        default:
          throw "Dimension requires a number";
      };
      setDimensions(id,
        axis == 0 ? number : item.width,
        axis == 1 ? number : item.height,
        axis == 2 ? number : item.depth);
    }, settings);
  }

  function cadProperty(id:String, name:String, label:String, signed:Bool, prefix:String):PropertyDescriptor {
    var options = new PropertyDescriptorOptions {recordHistory = false, category = "Geometry", unit = "m", step = 0.001,
      minimum = signed ? -1000000.0 : 0.000001, maximum = 1000000.0, validator = (_, value) -> {
        var number:Null<Float> = switch value {
          case Float(v):
            v;
          case Int(v):
            v;
          default:
            null;
        };
        if (number == null || !Math.isFinite(number) || (!signed
          && number <= 0)) return signed ? "Position must be finite" : "Dimension must be finite and positive";
        return null;
      }
    };
    return new PropertyDescriptor(prefix + name, label, PropertyType.Float, () -> {
      var values = cadPlateModel(id).parameters();
      return PropertyValue.Float(name == CadPlateModel.HOLE_DIAMETER
        ? values.holeDiameter : name == CadPlateModel.HOLE_X ? values.holeX : values.holeY);
    }, (_, value) -> {
      var number:Float = switch value {
        case Float(v):
          v;
        case Int(v):
          v;
        default:
          throw label + " requires a number";
      };
      setCadParameter(id, name, number);
    }, options);
  }

  function bracketProperty(id:String,
      key:String,
      label:String,
      read:CadBracketModel->Float,
      write:Float->Void,
      prefix:String):PropertyDescriptor {
    var options = new PropertyDescriptorOptions {recordHistory = false, category = "Geometry", unit = "m", step = 0.001,
      minimum = 0.000001, maximum = 1000000.0, validator = (_, value) -> {
        var number:Null<Float> = switch value {
          case Float(v):
            v;
          case Int(v):
            v;
          default:
            null;
        };
        return number == null || !Math.isFinite(number) || number <= 0 ? "Dimension must be finite and positive" : null;
      }
    };
    return new PropertyDescriptor(prefix + key, label, PropertyType.Float, () -> {
      return PropertyValue.Float(read(cadBracketModel(id)));
    }, (_, value) -> {
      var number:Float = switch value {
        case Float(v):
          v;
        case Int(v):
          v;
        default:
          throw label + " requires a number";
      };
      write(number);
    }, options);
  }

  function extrusionDepthProperty(id:String, featureId:Int, prefix:String):PropertyDescriptor {
    var options = new PropertyDescriptorOptions {recordHistory = false, category = "Feature", unit = "mm",
      minimum = 0.000001, maximum = 1000000.0, step = 1.0, validator = (_, value) -> {
        var number:Null<Float> = switch (value) {
          case PropertyValue.Float(next):
            next;
          case PropertyValue.Int(next):
            next;
          default:
            null;
        };
        return number == null
          || !Math.isFinite(number) || number <= 0 ? "Extrusion depth must be finite and positive" : null;
      }
    };
    return new PropertyDescriptor(prefix + "extrusion-depth", "Extrusion depth", PropertyType.Float, () -> {
      var candidate = requireCadSession(id).document.featureById(featureId);
      if (candidate == null || !(candidate is ExtrudeFeature)) throw "selected extrusion is no longer available";
      var extrusion = cast(candidate, ExtrudeFeature);
      if (extrusion.amount == null) throw "extrusion has no editable depth parameter";
      return PropertyValue.Float(extrusion.amount.value);
    }, (_, value) -> {
      var depth:Float = switch (value) {
        case PropertyValue.Float(next):
          next;
        case PropertyValue.Int(next):
          next;
        default:
          throw "Extrusion depth requires a number";
      };
      setExtrusionDepth(id, featureId, depth);
    }, options);
  }

  function filletRadiusProperty(id:String, featureId:Int, prefix:String):PropertyDescriptor {
    var options = new PropertyDescriptorOptions {recordHistory = false, category = "Feature", unit = "mm",
      minimum = 0.000001, maximum = 1000000.0, step = 0.5, validator = (_, value) -> {
        var number:Null<Float> = switch (value) {
          case PropertyValue.Float(next):
            next;
          case PropertyValue.Int(next):
            next;
          default:
            null;
        };
        return number == null
          || !Math.isFinite(number) || number <= 0 ? "Fillet radius must be finite and positive" : null;
      }
    };
    return new PropertyDescriptor(prefix + "fillet-radius", "Fillet radius", PropertyType.Float, () -> {
      var candidate = requireCadSession(id).document.featureById(featureId);
      if (candidate == null || !(candidate is FilletFeature)) throw "selected fillet is no longer available";
      var fillet = cast(candidate, FilletFeature);
      return PropertyValue.Float(fillet.radius.value);
    }, (_, value) -> {
      var radius:Float = switch (value) {
        case PropertyValue.Float(next):
          next;
        case PropertyValue.Int(next):
          next;
        default:
          throw "Fillet radius requires a number";
      };
      setFilletRadius(id, featureId, radius);
    }, options);
  }

  function boolProperty(id:String,
      key:String,
      label:String,
      read:EditorSceneObject->Bool,
      category:String,
      prefix:String):PropertyDescriptor {
    var options = new PropertyDescriptorOptions();
    options.category = category;
    return new PropertyDescriptor(prefix + key,
      label, PropertyType.Bool, () -> PropertyValue.Bool(read(requiredObject(id))), (_,
      value) -> switch value {
        case Bool(next):
          var data = records();
          for (item in data) if (item.id == id) {
            if (key == "collision") item.collisionEnabled = next;
            else item.dynamicBody = next;
          }
          replaceObjects(data, selectedId);
        default:
          throw label + " requires a boolean";
      }, options);
  }
  function numberProperty(id:String,
      key:String,
      label:String,
      read:EditorSceneObject->Float,
      min:Float,
      max:Float,
      unit:String,
      category:String,
      prefix:String):PropertyDescriptor {
    var options = new PropertyDescriptorOptions {
      category,
      minimum = min,
      maximum = max,
      unit,
      step = 0.1
    };
    return new PropertyDescriptor(prefix + key,
      label, PropertyType.Float, () -> PropertyValue.Float(read(requiredObject(id))), (_,
      value) -> {
        var next:Float = switch value {
          case Float(v):
            v;
          case Int(v):
            v;
          default:
            throw label + " requires a number";
        };
        if (!Math.isFinite(next) || next < min || next > max) throw label + " is out of range";
        var data = records();
        for (item in data) if (item.id == id) item.mass = next;
        replaceObjects(data, selectedId);
      }, options);
  }

  @:allow(app.EditorPerspectiveViewport) function requiredObject(id:String):EditorSceneObject {
    var item = object(id);
    if (item == null) throw "Unknown scene object: " + id;
    return item;
  }

  static function boxGeometry(width:Float, height:Float, depth:Float):GeometryData {
    return GeometryData.box(width, height, depth);
  }

  /** Geometry of kinds without CAD or generated sources: a stock simulation's stock, else a box. */
  function plainGeometry(id:String, kind:String, width:Float,
      height:Float, depth:Float):GeometryData return kind == StockSimulationSession.KIND ? stockSimulationFor(id,
    width,
    height,
    depth).geometry() : boxGeometry(width,
    height,
    depth);

  function stockSimulationFor(id:String, width:Float, height:Float, depth:Float):StockSimulationSession {
    var existing = stockSimulations.get(id);
    if (existing != null
      && existing.width == width && existing.height == height && existing.depth == depth) return existing;
    var created = new StockSimulationSession(width, height, depth);
    if (existing != null) existing.dispose();
    stockSimulations.set(id, created);
    return created;
  }

  /** The simulation of stock-simulation object `id`. */
  @:borrowed public function stockSimulation(id:String):StockSimulationSession {
    var item = requiredObject(id);
    if (item.kind != StockSimulationSession.KIND) throw 'Scene object "$id" is not a stock simulation';
    return stockSimulationFor(id, item.width, item.height, item.depth);
  }

  /** Shows the stock after the first `position` moves of its program. View state: not undoable. */
  public function setStockSimulationPosition(id:String, position:Int):Void {
    var session = stockSimulation(id);
    if (position == session.position()) return;
    session.seek(position);
    refreshStockSimulation(id, session);
  }

  public function setStockSimulationColouring(id:String, mode:String):Void {
    var session = stockSimulation(id);
    if (mode == session.colorBy) return;
    session.setColorBy(mode);
    refreshStockSimulation(id, session);
  }

  function refreshStockSimulation(id:String, session:StockSimulationSession):Void {
    var runtime = runtimeFor(id);
    setGeometryData(runtime.geometry, session.geometry());
    publish([runtime.node], false);
  }

  /**
    Shows `data` as object `id`'s geometry, such as stock a simulated machine is cutting. View
    state: not undoable and not saved. The first call gives the object a geometry of its own, since
    generated parts can share theirs; later calls update it in place.
  **/
  public function setRuntimeGeometry(id:String, data:GeometryData):Void {
    updateRuntimeGeometry(id, data);
  }

  /** Publishes related display geometry updates with one snapshot and spatial-index refresh. */
  public function setRuntimeGeometries(changed:Map<String, GeometryData>):Void {
    var updated:Array<NodeId> = [];
    try {
      for (id => data in changed) updateRuntimeGeometry(id, data, updated);
    } catch (error:Exception) {
      // Keep derived caches consistent with any geometry already accepted by SceneKit.
      if (updated.length > 0) publishRuntimeNodes(updated);
      throw error;
    }
    if (updated.length > 0) publishRuntimeNodes(updated);
  }

  function updateRuntimeGeometry(id:String, data:GeometryData, ?updated:Array<NodeId>):Void {
    var runtime = runtimeFor(id);
    var owned = ownedRuntimeGeometry.get(id);
    if (owned != null && owned == runtime.geometry) {
      setGeometryData(owned, data);
      if (updated == null) publishRuntimeNodes([runtime.node]);
      else updated.push(runtime.node);
      return;
    }
    var geometry:Null<Geometry> = null;
    var transaction = scene.beginTransaction();
    var changes:Null<ChangeSet> = null;
    try {
      geometry = scene.createGeometry();
      setGeometryData(geometry, data);
      transaction.setGeometry(runtime.node, geometry);
      changes = transaction.commitWithChanges();
    } catch (error:Exception) {
      transaction.dispose();
      if (geometry != null) geometry.dispose();
      throw error;
    }
    if (!runtimeOriginalGeometry.exists(id)) runtimeOriginalGeometry.set(id, runtime.geometry);
    bridge.attach(id, runtime.node, geometry, runtime.material);
    ownedRuntimeGeometry.set(id, geometry);
    if (updated == null) publishRuntimeNodes([runtime.node], changes);
    else {
      if (changes != null) changes.dispose();
      updated.push(runtime.node);
    }
  }

  /** Gives object `id` its own geometry back, ending `setRuntimeGeometry` and `setRuntimeGeometryParts`. */
  public function clearRuntimeGeometry(id:String):Void {
    var owned = ownedRuntimeGeometry.get(id), original = runtimeOriginalGeometry.get(id);
    var parts = runtimeParts.get(id);
    if (owned == null && parts == null) return;
    var runtime = runtimeFor(id);
    var transaction = scene.beginTransaction();
    var changes:Null<ChangeSet> = null;
    try {
      if (parts != null) for (node in parts.nodes) transaction.destroyNode(node);
      if (original != null) transaction.setGeometry(runtime.node, original);
      changes = transaction.commitWithChanges();
    } catch (error:Exception) {
      transaction.dispose();
      throw error;
    }
    if (parts != null) parts.release(bridge);
    if (original != null) bridge.attach(id, runtime.node, original, runtime.material);
    if (owned != null) owned.dispose();
    ownedRuntimeGeometry.remove(id);
    runtimeOriginalGeometry.remove(id);
    runtimeParts.remove(id);
    publishRuntimeNodes([runtime.node], changes);
  }

  /** The part nodes of object `id`'s runtime geometry, which go with it when it is removed. */
  public function runtimePartNodes(id:String):Array<NodeId> {
    var parts = runtimeParts.get(id);
    return parts == null ? [] : [for (index in 0...parts.count) if (parts.nodes.exists(index)) parts.nodes.get(index)];
  }

  /**
    Forgets runtime geometry of objects the reconciler removed or gave new geometry: their part
    nodes and owned geometry went with that change; what is left unused is released.
  **/
  public function pruneRuntimeGeometry():Void {
    var ids:Map<String, Bool> = new Map();
    for (id in ownedRuntimeGeometry.keys()) ids.set(id, true);
    for (id in runtimeParts.keys()) ids.set(id, true);
    for (id in ids.keys()) {
      var runtime = bridge.runtime(id);
      var owned = ownedRuntimeGeometry.get(id);
      var gone = true;
      if (runtime != null && object(id) != null) {
        if (owned == null || runtime.geometry == owned) continue;
        gone = false;
      }
      var parts = runtimeParts.get(id);
      if (parts != null) {
        // A removed object's parts went in the reconciler's transaction; a replaced one's go now.
        if (!gone) {
          var transaction = scene.beginTransaction();
          try {
            for (node in parts.nodes) transaction.destroyNode(node);
            queueRenderChanges(transaction.commitWithChanges());
          } catch (error:Exception) {
            transaction.dispose();
            throw error;
          }
        }
        parts.release(bridge);
      }
      var original = runtimeOriginalGeometry.get(id);
      ownedRuntimeGeometry.remove(id);
      runtimeOriginalGeometry.remove(id);
      runtimeParts.remove(id);
      if (original != null) releaseGeometry(original);
    }
  }

  /**
    Shows object `id` as `count` parts, such as the chunks of stock a simulated machine is cutting:
    the parts in `changed` (part index to geometry) are replaced and the rest kept, so only what
    changed is uploaded. Each part is a child node in the object's frame that picks as the object,
    whose own geometry is hidden meanwhile. View state, like `setRuntimeGeometry`.
  **/
  public function setRuntimeGeometryParts(id:String, count:Int, changed:Map<Int, GeometryData>):Void {
    var runtime = runtimeFor(id);
    var existing = runtimeParts.get(id);
    if (existing != null && existing.count != count) {
      releaseRuntimeParts(id);
      existing = null;
    }
    var parts = existing == null ? new RuntimeGeometryParts(count) : existing;
    if (existing == null) {
      // The parts show the object, so its own geometry is hidden behind an empty one.
      setRuntimeGeometry(id, new GeometryData());
      runtimeParts.set(id, parts);
    }
    var updated:Array<NodeId> = [];
    var created:Array<{index:Int, node:NodeId, geometry:Geometry}> = [];
    var transaction:Null<Transaction> = null;
    try {
      for (index in changed.keys()) {
        if (index < 0 || index >= count) throw 'Runtime geometry part $index of $count';
        var data = changed.get(index);
        if (data == null) continue;
        var existingNode = parts.nodes.get(index);
        var existingGeometry = parts.geometries.get(index);
        if (existingNode != null && existingGeometry != null) {
          setGeometryData(existingGeometry, data);
          updated.push(existingNode);
          continue;
        }
        var open = transaction == null ? scene.beginTransaction() : transaction;
        transaction = open;
        var geometry = scene.createGeometry();
        created.push({index: index, node: open.createNode(), geometry: geometry});
        setGeometryData(geometry, data);
        var node = created[created.length - 1].node;
        open.setName(node, '$id part $index');
        open.setParent(node, runtime.node);
        open.setGeometry(node, geometry);
        open.setMaterial(node, runtime.material);
      }
    } catch (error:Exception) {
      if (transaction != null) transaction.dispose();
      for (part in created) part.geometry.dispose();
      throw error;
    }
    var changes:Null<ChangeSet> = transaction == null ? null : transaction.commitWithChanges();
    for (part in created) {
      parts.nodes.set(part.index, part.node);
      parts.geometries.set(part.index, part.geometry);
      bridge.mapNode(part.node, id);
      updated.push(part.node);
    }
    publishRuntimeNodes(updated, changes);
  }

  /** Move/scale cached display geometry without replacing its mesh or authored/physics pose. */
  public function setRuntimeGeometryPartTransform(id:String, index:Int, transform:Transform):Void
    setRuntimeGeometryPartTransforms([id => [index => transform]]);

  /** Moves parts of several objects, by object id and part index, with one snapshot and spatial-index refresh. */
  public function setRuntimeGeometryPartTransforms(changed:Map<String, Map<Int, Transform>>):Void {
    var updates:Array<TransformUpdate> = [], moved:Array<NodeId> = [];
    var accepted:Array<{parts:RuntimeGeometryParts, index:Int, values:Array<Float>}> = [];
    for (id => transforms in changed) {
      var parts = runtimeParts.get(id);
      for (index => transform in transforms) {
        var node = parts == null ? null : parts.nodes.get(index);
        if (parts == null || node == null) throw 'Runtime geometry part absent: $id/$index';
        var values = [for (i in 0...16) transform.element(i)], previous = parts.transforms.get(index);
        var same = previous != null;
        if (previous != null) for (i in 0...16) if (values[i] != previous[i]) {
          same = false;
          break;
        }
        if (same) continue;
        updates.push(new TransformUpdate(node, transform));
        moved.push(node);
        accepted.push({parts: parts, index: index, values: values});
      }
    }
    if (updates.length == 0) return;
    var transaction = scene.beginTransaction(), changes:Null<ChangeSet> = null;
    try {
      transaction.setTransforms(updates);
      changes = transaction.commitWithChanges();
    } catch (error:Exception) {
      transaction.dispose();
      throw error;
    }
    for (part in accepted) part.parts.transforms.set(part.index, part.values);
    publishRuntimeNodes(moved, changes);
  }

  function releaseRuntimeParts(id:String):Void {
    var parts = runtimeParts.get(id);
    if (parts == null) return;
    runtimeParts.remove(id);
    var transaction = scene.beginTransaction();
    defer transaction.dispose();
    for (node in parts.nodes) {
      bridge.unmapNode(node);
      transaction.destroyNode(node);
    }
    transaction.commit();
    for (geometry in parts.geometries) geometry.dispose();
  }

  /** Releases simulations whose objects are gone or are no longer simulations. */
  function pruneStockSimulations():Void {
    for (id in [for (key in stockSimulations.keys()) key]) {
      var item = object(id);
      if (item == null || item.kind != StockSimulationSession.KIND) {
        var session = stockSimulations.get(id);
        if (session != null) session.dispose();
        stockSimulations.remove(id);
      }
    }
  }

  static inline function validDimension(value:Float):Bool return value == value
    && value - value == 0.0 && value >= 0.000001 && value <= 1000000.0;

  static inline function validColour(value:Float):Bool return value == value
    && value - value == 0.0 && value >= 0.0 && value <= 1.0;

  static function encodeColour(red:Float, green:Float,
      blue:Float):String return ("#" + std.text.Format.hex(Math.round(red * 255),
    2) + std.text.Format.hex(Math.round(green * 255),
    2) + std.text.Format.hex(Math.round(blue * 255),
    2)).toUpperCase();

  static function decodeColour(value:String):Null<Array<Float>> {
    if (value == null || value.length != 7 || value.charAt(0) != "#") return null;
    var channels:Array<Float> = [];
    for (offset in [1, 3, 5]) {
      var pair = value.substr(offset, 2);
      for (index in 0...2) {
        var code = pair.charCodeAt(index);
        if (!((code >= 48 && code <= 57) || (code >= 65 && code <= 70) || (code >= 97 && code <= 102))) return null;
      }
      var parsed:Null<Int> = switch Int.parse(pair, 16) {
        case Ok(v): v;
        case Err(_): null;
      };
      if (parsed == null) return null;
      channels.push(parsed / 255.0);
    }
    return channels;
  }

  function positionProperty(id:String, axis:Int, prefix:String):PropertyDescriptor {
    var settings = new PropertyDescriptorOptions {category = "Transform", unit = "m", step = 0.1};
    return new PropertyDescriptor(prefix + (axis == 0 ? "position-x" : "position-y"),
      axis == 0 ? "Position X" : "Position Y", PropertyType.Float,
      () -> PropertyValue.Float(axis == 0 ? requiredObject(id).x : requiredObject(id).y), (_,
      value) -> {
        switch (value) {
          case PropertyValue.Float(next):
            setPosition(id, axis, next);
          case PropertyValue.Int(next):
            setPosition(id, axis, next);
          default:
            throw "Position requires a number";
        }
      }, settings);
  }

  public function records():Array<SceneObjectData> return model.records();

  /** Save boundary: serialize each live authored CAD document only when requested. */
  public function recordsForSave():Array<SceneObjectData> {
    var result = records();
    for (record in result) if (isCadKind(record.type)) record.cadGraph = currentCadGraph(record.id);
    var draft = activeSketchEdit;
    if (draft != null) {
      var featureIndex = sketchDraftFeatureIndex(draft);
      var foundOwner = false;
      for (record in result) if (record.id == activeSketchObjectId) {
        record.sketchDraft = SketchDraftCodec.encode(draft.sketch.snapshot(), featureIndex);
        foundOwner = true;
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
    return DocumentCodec.toJsonValue({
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
    presentation.sourceFaces.dispose(this);
    presentation.threads.dispose(this);
    for (visual in workerVisuals) visual.dispose(scene, false);
    workerVisuals.clear();
    for (session in stockSimulations) session.dispose();
    for (geometry in ownedRuntimeGeometry) geometry.dispose();
    ownedRuntimeGeometry.clear();
    for (parts in runtimeParts) for (geometry in parts.geometries) geometry.dispose();
    runtimeParts.clear();
    stockSimulations.clear();
    var changes = pendingRenderChanges;
    if (changes != null) changes.dispose();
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

  function createCadSession(graph:Null<String>,
      width:Float, height:Float, depth:Float, kind:String = "cad-plate"):CadDocumentSession {
    var result = ObjectKindRegistry.require(kind).createCadSession(graph, width, height, depth);
    if (result == null) throw "Object kind has no CAD session: " + kind;
    return result;
  }

  function cadPlateModel(id:String):CadPlateModel return cast(requireCadSession(id).model, CadPlateModel);

  function cadBracketModel(id:String):CadBracketModel return cast(requireCadSession(id).model, CadBracketModel);

  static function isCadKind(kind:String):Bool {
    var provider = ObjectKindRegistry.find(kind);
    return provider != null && provider.isCad();
  }

  static function isFaceHoverKind(kind:String):Bool {
    var provider = ObjectKindRegistry.find(kind);
    return provider != null && provider.supportsFaceHover();
  }

  function requireCadSession(id:String):CadDocumentSession {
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
    this.hiddenBy = app.editor.SceneVisibility.masks(hiddenBy);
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
