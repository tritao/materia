package app.ui;

import app.core.editor.ObjectKindRegistry;
import app.core.ui.SceneCollisionPair;
import app.core.ui.SceneSurface;
import app.core.ui.SceneSurface.SceneItemView;
import app.core.workbench.ExtensionSlots.ExtensionMap;
import app.editor.ScenePropertyProvider;
import app.editor.SelectionReference.PickedFace;
import app.editor.viewport.ScenePresentation;
import app.model.SceneCadFeatures;
import app.model.SceneModel;
import app.model.SceneObjectMutations;
import app.model.ScenePickingAndSketch;
import app.model.SceneReconciler;
import app.model.SceneReferenceRepair;
import app.model.SceneReferenceRepair.PendingReferenceChoice;
import app.model.SceneRuntimeGeometry;
import app.model.SelectionModel;
import app.project.SceneAssemblyDrag;
import app.simulation.ApplicationSimulation.SimulationPoseVisual;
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
import cadkit.sketch.ConstrainedSketch;
import cadkit.sketch.SolvedSketch;
import cadkit.ui.CadDocumentSession;
import cadkit.ui.CadObjectKindProvider;
import cadkit.ui.CadSketchEditSession;
import cadkit.ui.HxonPartProject;
import cadkit.ui.HxonPartProject.CadPartSceneSurface;
import cadkit.ui.MechanicalDrawingSession.DrawingPartInput;
import cadkit.ui.SheetBendOverlayLayer.SheetFlatOverlayData;
import cadkit.ui.SketchEditController;
import haxeon.ui.core.Command.CommandContext;
import haxeon.ui.editing.EditHistory.EditOperation;
import haxeon.ui.editing.EditorDocument;
import haxeon.ui.properties.PropertyDescriptor;
import humankit.sim.WorkerVisual;
import humankit.ui.HumanWorkerKind;
import humankit.ui.HumanWorkerKind.WorkerSceneSurface;
import machinekit.process.cnc.StockSimulationSession;
import machinekit.ui.ExtrusionPlacement;
import machinekit.ui.ExtrusionPlacement.ExtrusionPoseUpdate;
import machinekit.ui.ExtrusionPlacement.ExtrusionSceneSurface;
import machinekit.ui.ExtrusionPlacement.ExtrusionTarget;
import machinekit.ui.StockSimulationKind.StockSimulationSceneSurface;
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
import nativekit.scene.PerspectiveCamera.PerspectiveRay;
import nativekit.scene.PickResult;
import nativekit.scene.Scene;
import nativekit.scene.SceneNode;
import nativekit.scene.SceneSnapshot;
import nativekit.scene.SceneView;
import nativekit.scene.SpatialIndex;
import nativekit.scene.TextureData;
import nativekit.scene.Transform;
import processkit.session.PrintedPatternTextures.PatternTexture;
import projectkit.scene.ProjectSceneId;
import projectkit.scene.SceneObjectData;
import projectkit.scene.WorkerObjectData;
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

class EditorScene implements CadPartSceneSurface implements ExtrusionSceneSurface implements StockSimulationSceneSurface implements WorkerSceneSurface implements Observable implements processkit.session.SessionRuntimeGeometry implements humankit.sim.WorkforceScene implements std.Disposable {
  public function attachPart(value:HxonPartProject):Void part = value;

  public function activePart():Null<HxonPartProject> return part;

  public function selectionRevisionValue():Int return selectionRevision;

  public function visualRevisionValue():Int return visualRevision;

  public function activeSheetFlatOverlay():Null<SheetFlatOverlayData> {
    final overlay = SceneCadFeatures.activeSheetFlatOverlay(this);
    return overlay == null ? null : {item: overlay.item, flat: overlay.flat};
  }

  public function canRepairSelectedSketchSupportFace():Bool
    return SceneReferenceRepair.canRepairSelectedSketchSupportFace(this);

  public function repairSelectedSketchSupportFace():Bool
    return SceneReferenceRepair.repairSelectedSketchSupportFace(this);

  public function pickedFaceInfo():Null<{index:Int, pointMm:Null<Array<Float>>}> {
    final face = selection.pickedFace;
    return face == null ? null : {index: face.index, pointMm: face.pointMm};
  }

  public function partEdgeSelection():Array<Int> return partEdgeIndices;

  public function sketchControllerRef():SketchEditController return sketchController;
  public function partCollisionBounds(id:String):Null<{center:Array<Float>, halfExtents:Array<Float>}> {
    if (!isCadPart(id)) return null;
    final bounds = cadSession(id)?.collisionBounds;
    return bounds == null ? null : {
      center: [bounds.center.x, bounds.center.y, bounds.center.z],
      halfExtents: [bounds.halfExtents.x, bounds.halfExtents.y, bounds.halfExtents.z]
    };
  }

  public function workerData(id:String):Null<WorkerObjectData> {
    final item = object(id);
    return item != null && item.kind == HumanWorkerKind.KIND ? item.worker : null;
  }

  public function workerRotation(id:String):Null<Array<Float>> return object(id)?.rotation;

  public function workerVisual(id:String):Null<WorkerVisual> return workerVisuals.get(id);

  public function commonProperties(id:String, prefix:String,
      kindProperties:Array<PropertyDescriptor>):Array<PropertyDescriptor>
    return ScenePropertyProvider.common(this, id, prefix, kindProperties);
  public function drawingPartKey():Null<String> {
    final openPart = part;
    if (openPart == null) return null;
    final doc = openPart.current.partDocument;
    if (doc == null) return null;
    final label = doc.part.header.labels.length > 0 ? doc.part.header.labels[0] : (doc.part.header.id ?? "Part");
    final id = doc.part.header.id ?? label;
    return "hxon:" + openPart.revision + ":" + id;
  }

  public function drawingPartExtract():Result<Null<DrawingPartInput>, String> {
    final openPart = part;
    if (openPart == null) return Ok(null);
    final doc = openPart.current.partDocument;
    if (doc == null) return Err("Open part has no evaluated CAD geometry");
    final shape = doc.result();
    final label = doc.part.header.labels.length > 0 ? doc.part.header.labels[0] : (doc.part.header.id ?? "Part");
    final id = doc.part.header.id ?? label;
    final sheetMat = cadkit.sheetmetal.SheetHxon.sheetFeature(doc)?.sheet()?.material?.id ?? "";
    return Ok({
      key: "hxon:" + openPart.revision + ":" + id,
      id: id,
      label: label,
      shape: shape,
      metresPerUnit: doc.document.metresPerUnit,
      material: sheetMat
    });
  }

  public function drawingSelectedCadKey():Null<String> {
    final selected = object(selectedId);
    if (selected == null || !isCadPart(selected.id)) return null;
    final cad = cadSession(selected.id);
    return cad.document.outputFeatureOrNull()?.currentShape() != null
      ? "cad:" + selected.id + ":" + cad.revision : null;
  }

  public function drawingSelectedCadExtract():Null<DrawingPartInput> {
    final selected = object(selectedId);
    if (selected == null || !isCadPart(selected.id)) return null;
    final cad = cadSession(selected.id);
    final shape = cad.document.outputFeatureOrNull()?.currentShape();
    if (shape == null) return null;
    return {
      key: "cad:" + selected.id + ":" + cad.revision,
      id: selected.id,
      label: selected.label,
      shape: shape,
      metresPerUnit: cad.document.metresPerUnit,
      material: ""
    };
  }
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
  public final extensions = ExtensionMap();
  public final document:EditorDocument;
  /** A projected view keeps placements in its source and visibility local to this view. */
  public final viewOnly:Bool;
  internal var pendingChoice:Null<PendingReferenceChoice> = null;
  public final insertionPreview = app.recipe.InsertionPresentation();
  internal final presentation:ScenePresentation;
  @:allow(tests.SceneAtomicityTests) internal var bridge:SceneBridge {
    get return presentation.bridge;
    set(value) return presentation.bridge = value;
  }
  internal var scene:Scene {
    get return bridge.scene;
  }
  internal final model:SceneModel;
  internal final workerVisuals:Map<String, WorkerVisual> = Map();
  internal final failedWorkerVisualAssets:Map<String, String> = Map();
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
  final objectIndex:Map<String, EditorSceneObject> = Map();
  var objectMembershipRevision:Int = 0;
  internal function appendObject(item:EditorSceneObject):Void {
    model.objects.push(item);
    objectIndex.set(item.id, item);
    objectMembershipRevision++;
  }
  internal var cadSessions:Map<String, CadDocumentSession>;
  /** Derived per-object simulations; rebuilt from the record's block size when it changes. */
  internal final stockSimulations:Map<String, StockSimulationSession> = Map();
  /** Geometry given to objects by setRuntimeGeometry, which the scene owns. */
  internal final ownedRuntimeGeometry:Map<String, Geometry> = Map();
  /** Each object's own geometry while runtime geometry stands in for it. */
  internal final runtimeOriginalGeometry:Map<String, Geometry> = Map();
  /** Child nodes showing parts of objects' runtime geometry, by object then part. */
  internal final runtimeParts:Map<String, RuntimeGeometryParts> = Map();
  public private(set) var part:Null<HxonPartProject>;
  /** Independently transformed runtime visuals, indexed on the UI for picking/highlights. */
  final runtimeSources:Map<String, {node:NodeId, source:String}> = Map();
  internal final generatedGeometry:Map<String, GeometryData>;
  /** Printed-pattern textures by geometry key, and the scene textures made from them. */
  internal final generatedTextures:Map<String, PatternTexture>;
  internal final sceneTextures:Map<String, nativekit.scene.Texture> = Map();
  public private(set) var cadEdgeMode:CadEdgeMode = Feature;
  @:allow(tests.DepthCapture) final cadDisplayGeometry:Map<String, {geometry:Geometry, data:CadGeometryData}> = [];

  internal function setGeometryData(geometry:Geometry, data:GeometryData):Void {
    final cad = prepareCadDisplayGeometry(data);
    scene.setGeometryData(geometry, data);
    trackCadDisplayGeometry(geometry, cad);
  }

  /** Apply display state before publishing either a single resource or a batch. */
  function prepareCadDisplayGeometry(data:GeometryData):Null<CadGeometryData> {
    final cad = data as? CadGeometryData;
    cad?.setEdgeMode(cadEdgeMode);
    return cad;
  }

  internal function createGeometryBatch(data:Array<GeometryData>):Array<Geometry> {
    final cad = [for (item in data) prepareCadDisplayGeometry(item)];
    final geometries = scene.createGeometryBatch(data);
    for (index in 0...geometries.length) trackCadDisplayGeometry(geometries[index], cad[index]);
    return geometries;
  }

  function trackCadDisplayGeometry(geometry:Geometry, cad:Null<CadGeometryData>):Void {
    // Generation-bearing resource IDs distinguish disposed handles and shared CAD geometry.
    final key = geometryKey(geometry);
    if (cad != null) cadDisplayGeometry.set(key, {geometry: geometry, data: cad});
    else cadDisplayGeometry.remove(key);
  }

  public function setCadEdgeMode(mode:CadEdgeMode):Void {
    if (cadEdgeMode == mode) return;
    cadEdgeMode = mode;
    final disposedKeys:Array<String> = [];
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

  internal final kinematicOccurrences:Map<String, Bool> = Map();
  internal final componentFinishes:Map<String, SceneObjectData> = Map();
  /** Generated source identity; rebuilt from the artifact rather than persisted as a label override. */
  public var partNumbers:Map<String, String> = Map();

  public function objectDetail(id:String):String {
    final number = partNumbers.get(id);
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
  internal final selection = SelectionModel();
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
  public final histories:cadkit.ui.PartHistories = cadkit.ui.PartHistories();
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
    final phases = loadProfilePhases;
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
    app.workbench.BuiltinWorkbenches.ensureFactoriesInstalled();
    this.viewOnly = viewOnly;
    this.loadProfilePhases = loadProfilePhases;
    this.generatedGeometry = generatedGeometry ?? Map();
    this.generatedTextures = generatedTextures ?? Map();
    nextRevision++;
    revision = nextRevision;
    nextVisualRevision++;
    visualRevision = nextVisualRevision;
    nextEnvironmentRevision++;
    environmentRevision = nextEnvironmentRevision;
    document = sharedDocument ?? EditorDocument("scene");
    model = SceneModel();
    presentation = ScenePresentation();
    sketchController = SketchEditController(() -> refreshSelectionRevision());
    cadSessions = Map();
    extrusionPlacementValue = ExtrusionPlacement(this);
    objects = [];
    try {
      if (data == null) {
        addObject(SceneObjectData {
          id = "box",
          label = "Blue box",
          type = "rectangle",
          x = -1.5,
          y = 0.0,
          z = 0.0,
          width = 1.6,
          height = 1.2,
          depth = 0.1,
          red = 0.22,
          green = 0.52,
          blue = 0.85,
          visible = true,
          collisionEnabled = true,
          dynamicBody = false,
          mass = 1.0
        });
        addObject(SceneObjectData {
          id = "tower",
          label = "Orange tower",
          type = "rectangle",
          x = 1.1,
          y = 0.0,
          z = 0.1,
          width = 1.2,
          height = 1.8,
          depth = 0.2,
          red = 0.92,
          green = 0.48,
          blue = 0.22,
          visible = true,
          collisionEnabled = true,
          dynamicBody = false,
          mass = 1.0
        });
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
      final nextSnapshot = scene.snapshot();
      profileLoadEnd("snapshot", phaseStarted);
      phaseStarted = profileLoadStart();
      var nextSpatial:SpatialIndex;
      try nextSpatial = SpatialIndex.create(nextSnapshot) catch (error:Exception) {
        nextSnapshot.dispose();
        throw error;
      }
      final previousSpatial = spatial;
      final previousSnapshot = snapshot;
      snapshot = nextSnapshot;
      spatial = nextSpatial;
      previousSpatial.dispose();
      previousSnapshot.dispose();
      profileLoadEnd("spatialIndex", phaseStarted);
      if (extrusionPlacement.refresh()) publish();
    } catch (error:Exception) {
      for (session in cadSessions) session.close();
      cadSessions = Map();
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
    final material = ScenePresentation.materialFor(red, green, blue, appearance, kind);
    final printed = meshSnapshot == null ? null : generatedTextures.get(meshSnapshot);
    if (meshSnapshot == null || printed == null) return material;
    var texture = sceneTextures.get(meshSnapshot);
    if (texture == null) {
      final image = scene.createImage();
      scene.setImageData(image,
        ImageData(printed.width, printed.height, NativeKitScene.NksceneImageFormat.R8).setPixels(printed.pixels));
      texture = scene.createTexture();
      scene.setTextureData(texture, TextureData(image));
      sceneTextures.set(meshSnapshot, texture);
    }
    return MaterialData.opaque(1.0, 1.0, 1.0).setRoughness(0.8).setBaseColorTexture(texture);
  }

  internal function previewGeometry(snapshot:String):GeometryData {
    final generated = generatedGeometry.get(snapshot);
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
      final runtime = entries.get(candidate.id);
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
    final result:Map<String, Geometry> = Map();
    for (item in objects) {
      final key = boxKey(item.kind, item.width, item.height, item.depth);
      if (key == null || ownedRuntimeGeometry.exists(item.id)) continue;
      final runtime = bridge.runtime(item.id);
      if (runtime != null && !runtime.geometry.isDisposed()) result.set(key, runtime.geometry);
    }
    return result;
  }

  internal static function geometryKey(geometry:Geometry):String return std.Int64.toStr(geometry.id().get_value());

  /** The `geometryKey`s of what objects show, or get back when their runtime geometry is cleared. */
  internal function geometriesInUse():Map<String, Bool> {
    final result:Map<String, Bool> = Map();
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

  function addObject(data:SceneObjectData):Void SceneObjectMutations.addObject(this, data);

  /** Builds loaded resources in bulk, then publishes all loaded nodes in one transaction. */
  function addObjects(data:Array<SceneObjectData>):Void SceneObjectMutations.addObjects(this, data);

  var extrusionPlacementValue:Null<ExtrusionPlacement> = null;
  public var extrusionPlacement:ExtrusionPlacement {
    get {
      var current = extrusionPlacementValue;
      if (current == null) {
        current = ExtrusionPlacement(this);
        extrusionPlacementValue = current;
      }
      return current;
    }
  }
  public var extrusionTargetProvider:Null<(String) -> Null<ExtrusionTarget>> = null;

  public function extrusionPlacementRef():ExtrusionPlacement return extrusionPlacement;

  public function cadModelFor(id:String):Null<cadkit.scene.CadSessionModel> return cadSessions.get(id)?.model;

  public function externalExtrusionTarget(id:String):Null<ExtrusionTarget> {
    final provider = extrusionTargetProvider;
    return provider == null ? null : provider(id);
  }

  public function applyExtrusionPoses(updates:Array<ExtrusionPoseUpdate>):Void {
    final transaction = scene.beginTransaction();
    try {
      for (update in updates) {
        transaction.setTransform(runtimeFor(update.id).node,
          objectTransform(update.x, update.y, update.z, update.rotation));
      }
      queueRenderChanges(transaction.commitWithChanges());
    } catch (failure:Exception) {
      transaction.dispose();
      throw failure;
    }
    for (update in updates) {
      final item = requiredObject(update.id);
      item.x = update.x;
      item.y = update.y;
      item.z = update.z;
      item.rotation = update.rotation;
    }
  }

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
    final item = object(selectedId);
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
  public function sketchOverlay(deflection:Float):Array<cadkit.ui.SketchOverlayCurve>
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

  public function sketchProjectionTool():Null<cadkit.ui.ProjectGeometryTool> return sketchController.projectionTool();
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
  public final sheetAuthoring = cadkit.ui.SheetMetalAuthoring();

  public function canCreateExtrusion():Bool return SceneCadFeatures.canCreateExtrusion(this);

  /** Add a default Z extrusion from the selected solved sketch. */
  public function createExtrusion():Bool return SceneCadFeatures.createExtrusion(this);

  public function setExtrusionDepth(id:String, featureId:Int, depth:Float):Void SceneCadFeatures.setExtrusionDepth(this,
    id, featureId, depth);

  public function canCreatePocket():Bool return SceneCadFeatures.canCreatePocket(this);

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
    final key = selectedFeatureKey;
    if (selectedId != id || key == null) return null;
    final pair = key.splitOnce(":feature:");
    if (pair == null || pair.before != id) return null;
    final index = (switch Int.parse(pair.after.trim()) {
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
    final item = object(id);
    return item != null && isCadKind(item.kind);
  }

  /** Whether the object has a body to collide or simulate: a CAD part only once it has a solid. */
  public function hasCollisionBody(id:String):Bool {
    return !isCadPart(id) || cadSession(id).collisionBounds != null;
  }

  public function hasCadOutput(id:String):Bool {
    final item = object(id);
    if (item == null || !isCadKind(item.kind)) return false;
    final output = requireCadSession(id).document.outputFeatureOrNull();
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
    return document.apply(EditOperation(label,
      () -> runCadEdit(id, offeringChoice(id, label, redo, undo), undo),
      () -> runCadEdit(id, undo, redo)));
  }

  /** `redo`, which on failure keeps a pending choice when it made a reference newly ambiguous (TN7). */
  function offeringChoice(id:String,
      label:String, redo:(CadDocumentSession) -> Void,
      undo:(CadDocumentSession) -> Void):(CadDocumentSession) -> Void return SceneReferenceRepair.offeringChoice(this,
    id,
    label, redo, undo);

  /** Set any feature's named parameter (`slot.x`, `block.x`) as one undoable edit. */
  public function setCadFeatureParameter(id:String, featureId:Int, parameter:String,
      value:Float):Void SceneCadFeatures.setCadFeatureParameter(this, id, featureId, parameter, value);

  function runCadEdit(id:String, edit:(CadDocumentSession) -> Void, rollback:(CadDocumentSession) -> Void):Void
    ScenePickingAndSketch.runCadEdit(this, id, edit, rollback);

  internal function syncCadSession(id:String):Void ScenePickingAndSketch.syncCadSession(this, id);

  /** Refine preview meshes after they have had one frame to reach the viewport. */
  public function advanceCadMeshRefinement():Bool return ScenePickingAndSketch.advanceCadMeshRefinement(this);

  /** Timeline focus is not a face pick. Discard any previous sketch attachment target. */
  public function partFocusChanged():Void {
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

  public function replacePartGeometry(item:SceneObjectData, meshes:Map<String, GeometryData>):Void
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

  public function sceneItems():Array<SceneItemView> return [for (o in objects) o];

  /** Marks generated occurrences as pose-driven and supplies their joint properties. */
  public function configureAssemblyOccurrences(occurrenceIds:Array<String>,
      propertyProvider:Null<(String) -> Array<PropertyDescriptor>>,
      ?dragProvider:(String, Array<Float>) -> Null<SceneAssemblyDrag>):Void {
    assemblyDragProvider = dragProvider;
    kinematicOccurrences.clear();
    if (occurrenceIds != null) {
      for (id in occurrenceIds) {
        if (id == null || id == "") throw "Assembly occurrence IDs must be non-empty";
        final sceneId = app.editor.viewport.ViewportPresentation.isAssemblyObject(id) ? id : ProjectSceneId.of(id);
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
    PerspectiveRay(originX, originY, originZ, directionX, directionY, directionZ));

  /** As `pickRayWithView`, with the world point that was hit (metres). */
  public function pickHitRayWithView(view:SceneView,
      ray:PerspectiveRay, edgeAngularTolerance:Float = 0):{
        edge:Bool,
        face:Int,
        id:String,
        x:Float,
        y:Float,
        z:Float
      } return ScenePickingAndSketch.pickHitRayWithView(this, view, ray, edgeAngularTolerance);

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

  public function sceneObject(id:String):Null<SceneItemView> return object(id);

  @:allow(tests.DepthCapture) internal function runtimeFor(id:String):EditorSceneRuntimeObject {
    final value = bridge.runtime(id);
    if (value == null) throw "Missing runtime scene node: " + id;
    return value;
  }

  public function info(id:String):SceneNode {
    refreshPresentationIfStale();
    final item = object(id);
    if (item == null) throw "Unknown scene object: " + id;
    final value = snapshot.findNode(runtimeFor(id).node);
    if (value == null) throw "Missing scene node: " + id;
    return value;
  }

  /** Creating thread and detail nodes publishes a new snapshot. Do this before
      the first tracked viewport paint for generated CAD scenes. */
  public function prepareCadDetails():Void presentation.threads.ensure(this);

  var liveDisplayClock:Float = -1;

  public function hasLiveDisplays():Bool return presentation.threads.hasLiveDisplays();

  /** Lets the displays on the scene's models draw their next picture; true when any changed and the view needs a frame. */
  public function advanceLiveDisplays(controls:machinekit.ui.LiveControls):Bool {
    final now = std.time.Clock.unixTime();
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
    {
      poses: poses,
      hoveredId: hoveredId,
      hoveredFaceIndex: hoveredFaceIndex,
      collisions: collisions,
      cosmeticThreads: cosmeticThreads
    });

  /** A sensor's view: the presentation's live poses, without any editor highlight. */
  public function configureSensorView(view:SceneView, poses:Array<SimulationPoseVisual>):SceneView
    return presentation.configureSensorView(view, poses);

  public function selectRayWithView(view:SceneView,
      ray:PerspectiveRay,
      edgeAngularTolerance:Float = 0.0, toggle:Bool = false):String return ScenePickingAndSketch.selectRayWithView(this,
    view,
    ray,
    edgeAngularTolerance,
    toggle);

  /** `pickRayWithView` that also selects what it hit and records the picked face (the read-only viewport's click). */
  public function selectPickedRayWithView(view:SceneView,
      ray:PerspectiveRay,
      edgeAngularTolerance:Float = 0.0):String return ScenePickingAndSketch.selectPickedRayWithView(this,
    view,
    ray,
    edgeAngularTolerance);

  public function pickRayWithView(view:SceneView,
      ray:PerspectiveRay,
      edgeAngularTolerance:Float = 0.0):String return ScenePickingAndSketch.pickRayWithView(this,
    view,
    ray,
    edgeAngularTolerance);

  internal static function poseTransform(position:Array<Float>, rotation:Array<Float>, ?target:Transform):Transform {
    if (position == null
      || position.length != 3 || rotation == null || rotation.length != 4) {
      throw "Invalid presentation pose";
    }
    final rigid = Transform3.fromArrays(position, rotation);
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
    final key = selectedFeatureKey;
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

  public function showPartEdges(id:String, indices:Array<Int>):Void ScenePickingAndSketch.showPartEdges(this, id,
    indices);

  function selectHit(hit:PickResult, toggle:Bool = false):String
    return ScenePickingAndSketch.selectHit(this, hit, toggle);

  /** The face recorded by the last click on the selected part, or null. */
  public var pickedFace:Null<PickedFace> {
    get return selection.pickedFace;
  }

  public function context():CommandContext {
    return CommandContext(document,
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
    PerspectiveRay(originX, originY, originZ, directionX, directionY, directionZ));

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
    final observer = onSemanticAction;
    if (observer != null) observer(action, data);
  }

  public function nudgeSelected(deltaX:Float, deltaY:Float):Bool
    return SceneObjectMutations.nudgeSelected(this, deltaX, deltaY);

  internal static inline function finiteCoordinate(value:Float):Bool return value.isFinite()
    && Math.abs(value) <= 1000000;

  public function isVisible(id:String):Bool {
    final item = object(id);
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
    final visual = workerVisuals.get(id);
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
    final key = SceneBridge.nodeKey(node);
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
    final injector = failureInjection;
    if (injector != null) injector(point);
  }

  public function properties():Array<PropertyDescriptor> return ScenePropertyProvider.build(this);

  internal function requiredObject(id:String):EditorSceneObject {
    final item = object(id);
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
    final channels:Array<Float> = [];
    for (offset in [1, 3, 5]) {
      for (index in 0...2) {
        final code = bytes.get(offset + index);
        if (!((code >= 48 && code <= 57) || (code >= 65 && code <= 70) || (code >= 97 && code <= 102))) return null;
      }
      final pair = value.slice(bytes.textIndex(offset), bytes.textIndex(offset + 2));
      final parsed:Null<Int> = switch Int.parse(pair, 16) {
        case Ok(v): v;
        case Err(_): null;
      };
      if (parsed == null) return null;
      channels.push(parsed / 255.0);
    }
    return channels;
  }

  public function records():Array<SceneObjectData> return model.records();

  /** Save boundary: serialize each live authored CAD document only when requested. */
  public function recordsForSave():Array<SceneObjectData> {
    final result = records();
    for (record in result) {
      if (isCadKind(record.type)) record.cadGraph = currentCadGraph(record.id);
    }
    final draft = activeSketchEdit;
    if (draft != null) {
      final featureIndex = sketchDraftFeatureIndex(draft);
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
    final present = activeSketchEdit != null;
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
    extensions.dispose();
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
    final changes = pendingRenderChanges;
    changes?.dispose();
    pendingRenderChanges = null;
    closeCadSketch();
    final face = selectedCadFace;
    if (face != null) {
      face.close();
      selection.selectedCadFace = null;
    }
    for (session in cadSessions) session.close();
    cadSessions = Map();
    spatial.dispose();
    snapshot.dispose();
    bridge.dispose();
  }

  internal function createCadSession(graph:Null<String>,
      width:Float, height:Float, depth:Float, kind:String = "cad-plate"):CadDocumentSession {
    final provider = ObjectKindRegistry.require(kind);
    final result = provider is CadObjectKindProvider
      ? provider.createCadSession(graph, width, height, depth) : null;
    if (result == null) throw "Object kind has no CAD session: " + kind;
    return result;
  }

  internal function cadPlateModel(id:String):CadPlateModel
    return requireCadSession(id).model as? CadPlateModel
      ?? throw Exception('Expected CadPlateModel for "$id"');

  internal function cadBracketModel(id:String):CadBracketModel
    return requireCadSession(id).model as? CadBracketModel
      ?? throw Exception('Expected CadBracketModel for "$id"');

  internal static function isCadKind(kind:String):Bool {
    final provider = ObjectKindRegistry.find(kind);
    return provider != null && provider.isCad();
  }

  internal static function isFaceHoverKind(kind:String):Bool {
    final provider = ObjectKindRegistry.find(kind);
    return provider != null && provider.supportsFaceHover();
  }

  internal function requireCadSession(id:String):CadDocumentSession {
    final result = cadSessions.get(id);
    if (result == null) throw "CAD document session is unavailable for: " + id;
    return result;
  }

}

class EditorSceneObject implements SceneItemView implements Observable {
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
  public var x:Float;
  public var y:Float;
  public var z:Float;
  public var visible:Bool;
  public var appearance:Null<Appearance>;
  public var materialId:Null<String>;
  public var cadGraph:Null<String>;
  public var meshSnapshot:Null<String>;
  public var worker:Null<WorkerObjectData>;
  public var rotation:Null<Array<Float>>;
  public var hiddenBy:Array<String>;
  public function new(data:SceneObjectData, ?cadGraphOverride:String) {
    id = data.id;
    label = data.label;
    kind = data.type;
    width = data.width;
    height = data.height;
    depth = data.depth;
    collisionEnabled = data.collisionEnabled;
    dynamicBody = data.dynamicBody;
    mass = data.mass;
    red = data.red;
    green = data.green;
    blue = data.blue;
    cadGraph = cadGraphOverride ?? data.cadGraph;
    x = data.x;
    y = data.y;
    z = data.z;
    visible = data.visible;
    meshSnapshot = data.meshSnapshot;
    rotation = data.rotation;
    appearance = data.appearance;
    materialId = data.materialId;
    hiddenBy = app.editor.viewport.SceneVisibility.masks(data.hiddenBy);
    worker = data.worker;
  }
}

/** Runtime-only resources associated with one document object. */
class SceneBridge implements std.Disposable {
  public final scene:Scene;
  var objects:Map<String, EditorSceneRuntimeObject> = Map();
  var nodeEntries:Map<String, String> = Map();

  public function new() scene = Scene.create();

  public function mapNode(node:NodeId, id:String):Void nodeEntries.set(nodeKey(node), id);
  public function unmapNode(node:NodeId):Void nodeEntries.remove(nodeKey(node));

  public function attach(id:String, node:NodeId, geometry:Geometry, material:Material):Void {
    objects.set(id, EditorSceneRuntimeObject(node, geometry, material));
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
    final value = objects.get(id);
    if (value != null) nodeEntries.remove(nodeKey(value.node));
    objects.remove(id);
  }

  public function dispose():Void scene.dispose();
}

/** The child nodes showing an object's runtime geometry in parts, by part index. */
class RuntimeGeometryParts {
  public final count:Int;
  public final nodes:Map<Int, NodeId> = Map();
  public final geometries:Map<Int, Geometry> = Map();
  public final transforms:Map<Int, Array<Float>> = Map();

  public function new(count:Int) this.count = count;

  /** Unmaps the part nodes, which are destroyed or going, and disposes their geometry. */
  public function release(bridge:SceneBridge):Void {
    for (node in nodes) bridge.unmapNode(node);
    for (geometry in geometries) geometry.dispose();
  }
}

class EditorSceneRuntimeObject {
  public function new(public final node:NodeId, public final geometry:Geometry, public final material:Material) {}
}
