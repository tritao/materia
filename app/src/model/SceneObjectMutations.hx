package app.model;

import app.core.editor.ObjectKindRegistry;
import app.editor.viewport.SceneVisibility;
import app.ui.EditorScene;
import app.ui.EditorScene.EditorSceneObject;
import app.ui.EditorSceneCadSupport;
import app.ui.EditorSceneRenderBridge;
import app.ui.EditorSceneRenderBridge.EditorSceneRuntimeObject;
import cadkit.scene.CadModelDimensions;
import cadkit.scene.CadPlateModel;
import cadkit.ui.CadDocumentSession;
import cadkit.ui.CadImportedModel;
import haxeon.ui.editing.EditHistory.EditOperation;
import humankit.sim.WorkerVisual;
import humankit.ui.HumanWorkerKind;
import humankit.ui.HumanWorkerKind.WorkerVisualStore;
import machinekit.ui.CadExtrusionModel;
import machinekit.ui.ExtrusionObjectKind;
import materia.project.Appearance;
import nativekit.scene.ChangeSet;
import nativekit.scene.Geometry;
import nativekit.scene.GeometryData;
import nativekit.scene.Material;
import nativekit.scene.MaterialData;
import nativekit.scene.NodeId;
import nativekit.scene.Transform;
import processkit.session.PrintedPatternTextures;
import processkit.session.PrintedPatternTextures.PatternTexture;
import projectkit.scene.SceneObjectData;
import projectkit.scene.WorkerObjectData;
import spatialkit.Millimetres;

/** Object creation, imports, extrusion mounting, transforms, appearance, worker visuals, and generated refreshes for `EditorScene`. */
class SceneObjectMutations {
  public static function addObject(s:EditorScene, data:SceneObjectData):Void {
    final id = data.id;
    final label = data.label;
    final x = data.x;
    final y = data.y;
    final z = data.z;
    final width = data.width;
    final height = data.height;
    final depth = data.depth;
    final red = data.red;
    final green = data.green;
    final blue = data.blue;
    final visible = data.visible;
    final kind = data.type == "" ? "rectangle" : data.type;
    final meshSnapshot = data.meshSnapshot;
    var phaseStarted = EditorSceneRenderBridge.profileLoadStart(s);
    final geometry = s.scene.createGeometry();
    EditorSceneRenderBridge.profileLoadEnd(s, "geometryHandle", phaseStarted);
    var session:Null<CadDocumentSession> = null;
    var storedCadGraph = data.cadGraph;
    var geometryData:GeometryData;
    phaseStarted = EditorSceneRenderBridge.profileLoadStart(s);
    if (EditorScene.isCadKind(kind)) {
      session = EditorSceneCadSupport.createCadSession(storedCadGraph, width, height, depth, kind);
      if (storedCadGraph == null) storedCadGraph = session.encode();
      geometryData = session.geometry();
    } else if (ObjectKindRegistry.require(kind).hasGeneratedGeometry()) {
      if (meshSnapshot == null) throw "CAD preview object has no mesh snapshot";
      geometryData = s.previewGeometry(meshSnapshot);
    } else {
      geometryData = SceneRuntimeGeometry.plainGeometry(s, id, kind, width, height, depth);
    }
    EditorSceneRenderBridge.profileLoadEnd(s, "geometryData", phaseStarted);
    try {
      phaseStarted = EditorSceneRenderBridge.profileLoadStart(s);
      s.setGeometryData(geometry, geometryData);
      EditorSceneRenderBridge.profileLoadEnd(s, "geometryPublication", phaseStarted);
      phaseStarted = EditorSceneRenderBridge.profileLoadStart(s);
      final material = s.scene.createMaterial();
      s.scene.setMaterialData(material, MaterialData.opaque(red, green, blue).setRoughness(0.65));
      EditorSceneRenderBridge.profileLoadEnd(s, "materialSetup", phaseStarted);
      phaseStarted = EditorSceneRenderBridge.profileLoadStart(s);
      final transaction = s.scene.beginTransaction();
      try {
        final node = transaction.createNode();
        transaction.setName(node, label);
        transaction.setVisibility(node, visible);
        transaction.setGeometry(node, geometry);
        transaction.setMaterial(node, material);
        transaction.setTransform(node, Transform.identity().translated(x, y, z));
        EditorSceneRenderBridge.profileLoadEnd(s, "transactionPrepare", phaseStarted);
        phaseStarted = EditorSceneRenderBridge.profileLoadStart(s);
        transaction.commit();
        EditorSceneRenderBridge.profileLoadEnd(s, "transactionCommit", phaseStarted);
        phaseStarted = EditorSceneRenderBridge.profileLoadStart(s);
        s.bridge.attach(id, node, geometry, material);
        if (data.type == "") data.type = kind;
        s.appendObject(EditorSceneObject(data, storedCadGraph));
        if (session != null) s.cadSessions.set(id, session);
        EditorSceneRenderBridge.profileLoadEnd(s, "applicationBookkeeping", phaseStarted);
      } catch (error:Exception) {
        transaction.dispose();
        throw error;
      }
    } catch (error:Exception) {
      session?.close();
      throw error;
    }
  }

  /** Builds loaded resources in bulk, then publishes all loaded nodes in one transaction. */
  public static function addObjects(s:EditorScene, data:Array<SceneObjectData>):Void {
    if (data.length == 0) return;
    final geometryData:Array<GeometryData> = [];
    final geometryIndexes:Array<Int> = [];
    final previewGeometryIndexes:Map<String, Int> = Map();
    final boxGeometryIndexes:Map<String, Int> = Map();
    final materialData:Array<MaterialData> = [];
    final candidates:Array<EditorSceneObject> = [];
    var preparationStarted = EditorSceneRenderBridge.profileLoadStart(s);
    for (item in data) {
      var session:Null<CadDocumentSession> = null;
      var storedCadGraph = item.cadGraph;
      var geometryIndex:Null<Int> = null;
      if (ObjectKindRegistry.require(item.type).hasGeneratedGeometry()
        && item.meshSnapshot != null) {
        geometryIndex = previewGeometryIndexes.get(item.meshSnapshot);
      }
      if (geometryIndex == null && EditorScene.isCadKind(item.type)) {
        session = EditorSceneCadSupport.createCadSession(storedCadGraph, item.width, item.height, item.depth,
          item.type);
        if (storedCadGraph == null) storedCadGraph = session.encode();
        geometryIndex = geometryData.length;
        geometryData.push(session.geometry());
        s.cadSessions.set(item.id, session);
      } else if (geometryIndex == null && ObjectKindRegistry.require(item.type).hasGeneratedGeometry()) {
        final meshSnapshot = item.meshSnapshot;
        if (meshSnapshot == null) throw "CAD preview object has no mesh snapshot";
        geometryIndex = geometryData.length;
        geometryData.push(s.previewGeometry(meshSnapshot));
        previewGeometryIndexes.set(meshSnapshot, geometryIndex);
      } else if (geometryIndex == null) {
        final key = EditorSceneRenderBridge.boxKey(item.type, item.width, item.height, item.depth);
        if (key != null) geometryIndex = boxGeometryIndexes.get(key);
        if (geometryIndex == null) {
          geometryIndex = geometryData.length;
          geometryData.push(SceneRuntimeGeometry.plainGeometry(s, item.id, item.type, item.width, item.height,
            item.depth));
          if (key != null) boxGeometryIndexes.set(key, geometryIndex);
        }
      }
      if (geometryIndex == null) throw 'No geometry resource was prepared for "${item.id}"';
      geometryIndexes.push(geometryIndex);
      materialData.push(s.recordMaterial(item.red,
        item.green,
        item.blue,
        item.appearance,
        item.type,
        item.meshSnapshot));
      candidates.push(EditorSceneObject(item, storedCadGraph));
    }
    EditorSceneRenderBridge.profileLoadEnd(s, "geometryData", preparationStarted);

    final geometryStarted = EditorSceneRenderBridge.profileLoadStart(s);
    final geometries = EditorSceneCadSupport.createGeometryBatch(s, geometryData);
    EditorSceneRenderBridge.profileLoadEnd(s, "geometryBatchCreatePublish", geometryStarted);
    final materialStarted = EditorSceneRenderBridge.profileLoadStart(s);
    final materials = s.scene.createMaterialBatch(materialData);
    EditorSceneRenderBridge.profileLoadEnd(s, "materialBatchCreatePublish", materialStarted);

    final transaction = s.scene.beginTransaction();
    final nodes:Array<NodeId> = [];
    preparationStarted = EditorSceneRenderBridge.profileLoadStart(s);
    try {
      for (index in 0...data.length) {
        final item = data[index];
        final node = transaction.createNode();
        transaction.setName(node, item.label);
        transaction.setVisibility(node, SceneVisibility.shown(item.visible, item.hiddenBy));
        transaction.setGeometry(node, geometries[geometryIndexes[index]]);
        transaction.setMaterial(node, materials[index]);
        transaction.setTransform(node, EditorSceneRenderBridge.objectTransform(item.x, item.y, item.z, item.rotation));
        nodes.push(node);
      }
      EditorSceneRenderBridge.profileLoadEnd(s, "transactionPrepare", preparationStarted);
      final commitStarted = EditorSceneRenderBridge.profileLoadStart(s);
      transaction.commit();
      EditorSceneRenderBridge.profileLoadEnd(s, "transactionCommit", commitStarted);
    } catch (error:Exception) {
      transaction.dispose();
      throw error;
    }

    final bookkeepingStarted = EditorSceneRenderBridge.profileLoadStart(s);
    for (index in 0...data.length) {
      final item = data[index];
      s.bridge.attach(item.id, nodes[index], geometries[geometryIndexes[index]], materials[index]);
      s.appendObject(candidates[index]);
    }
    EditorSceneRenderBridge.profileLoadEnd(s, "applicationBookkeeping", bookkeepingStarted);
  }

  /** Replaces the authored worker payload in one undoable scene edit. */
  public static function setWorkerData(s:EditorScene, id:String, worker:WorkerObjectData):Bool {
    final item = s.requiredObject(id);
    if (item.kind != "human-worker") throw 'Scene object "$id" is not a worker';
    final before = s.records();
    final after = s.records();
    final previousWorker = item.worker;
    final bounds:Null<Array<Float>> = (previousWorker == null
      || previousWorker.asset != worker.asset) ? HumanWorkerKind.boundsFor(worker.asset) : null;
    for (record in after) {
      if (record.id == id) {
        record.worker = worker;
        if (bounds != null) {
          record.width = bounds[3] - bounds[0];
          record.height = bounds[4] - bounds[1];
          record.depth = bounds[5] - bounds[2];
        }
      }
    }
    return s.document.apply(EditOperation("Edit worker",
      () -> s.replaceObjects(after, id),
      () -> s.replaceObjects(before, id),
      null,
      null,
      null,
      384 + worker.job.byteLength() + worker.asset.byteLength()));
  }

  /** Sets an authored worker's only editable rotation, about the floor normal. */
  public static function setWorkerYaw(s:EditorScene, id:String, yaw:Float):Bool {
    if (!Math.isFinite(yaw)) throw "Worker yaw must be finite";
    final item = s.requiredObject(id);
    if (item.kind != "human-worker") throw 'Scene object "$id" is not a worker';
    final before = s.records();
    final after = s.records();
    final rotation = [0.0, 0.0, Math.sin(yaw * 0.5), Math.cos(yaw * 0.5)];
    for (record in after) {
      if (record.id == id) {
        record.rotation = rotation;
        record.z = 0.0;
      }
    }
    return s.document.apply(EditOperation("Rotate worker",
      () -> s.replaceObjects(after, id),
      () -> s.replaceObjects(before, id),
      null,
      null,
      null,
      256));
  }

  public static function setWorkerVisualsVisible(s:EditorScene, visible:Bool):Void {
    final store = s.extensions.get(WorkerVisualStore.SCENE_KEY);
    if (store == null || store.visuals.iterator().hasNext() == false) return;
    final transaction = s.scene.beginTransaction();
    defer transaction.dispose();
    for (visual in store.visuals) transaction.setVisibility(visual.character.root, visible);
    transaction.commit();
    s.publishRuntimeNodes([]);
  }

  /** Keeps each worker's idle mesh attached to its authored scene node. */
  public static function syncWorkerVisuals(s:EditorScene):Void {
    final active:Map<String, Bool> = Map();
    var hasWorkers = false;
    for (item in s.objects) {
      if (item.kind == "human-worker" && item.worker != null) {
        hasWorkers = true;
        break;
      }
    }
    final existingStore = s.extensions.get(WorkerVisualStore.SCENE_KEY);
    if (!hasWorkers && existingStore == null) return;
    final store = existingStore ?? s.extensions.getOrCreate(WorkerVisualStore.SCENE_KEY,
      () -> WorkerVisualStore(visual -> visual.dispose(s.scene, false)));
    final visuals = store.visuals;
    final failedAssets = store.failedAssets;
    for (item in s.objects) {
      final worker = item.worker;
      if (item.kind != "human-worker" || worker == null) continue;
      active.set(item.id, true);
      final existing = visuals.get(item.id);
      if (failedAssets.get(item.id) == worker.asset) continue;
      failedAssets.remove(item.id);
      if (existing != null && existing.assetPath == worker.asset) {
        for (node in existing.nodes()) s.bridge.mapNode(node, item.id);
        continue;
      }
      if (existing != null) {
        for (node in existing.nodes()) s.bridge.unmapNode(node);
        existing.dispose(s.scene, true);
        visuals.remove(item.id);
      }
      try {
        final visual = WorkerVisual(s.scene, s.runtimeFor(item.id).node, worker.asset);
        visuals.set(item.id, visual);
        for (node in visual.nodes()) s.bridge.mapNode(node, item.id);
      } catch (error:Exception) {
        // A missing asset leaves the authored worker and its selection proxy editable.
        failedAssets.set(item.id, worker.asset);
        println('materia: worker ${item.id} preview failed: $error');
      }
    }
    final staleVisuals = [for (id in visuals.keys()) if (!active.exists(id)) id];
    for (id in staleVisuals) {
      final old = visuals.get(id);
      if (old != null) {
        for (node in old.nodes()) s.bridge.unmapNode(node);
        old.dispose(s.scene, false);
      }
      visuals.remove(id);
      failedAssets.remove(id);
    }
    final staleFailed = [for (id in failedAssets.keys()) if (!active.exists(id)) id];
    for (id in staleFailed) failedAssets.remove(id);
  }

  public static function importStep(s:EditorScene, path:String, ?supplierId:String):Bool {
    if (!s.canCreate()) return false;
    final supplier = supplierId == null ? null : machinekit.catalog.MotedisCatalog.product(supplierId);
    final model = CadImportedModel.create(path);
    var graph:String;
    var dimensions:CadModelDimensions;
    {
      defer model.close();
      if (supplier != null) CadExtrusionModel.writeSupplierProduct(model, supplier);
      graph = model.encode();
      dimensions = model.sceneDimensions();
    }
    final data = s.records();
    final id = s.model.allocateId(s, "step");
    final fileName = std.fs.Path.of(path).name();
    final pair = fileName.splitOnceLast(".");
    final sourceName = if (supplier != null) supplier.name else if (pair == null
      || pair.before == "") fileName else pair.before;
    data.push(SceneObjectData {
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
    return s.model.changeObjects(s, "Import STEP", data, id);
  }

  /** Insert a library part through the same membership edit used by authored CAD. */
  public static function insertExtrusion(s:EditorScene,
      partId:String,
      length:Float,
      ?slotMate:machinekit.extrusion.ExtrusionMount.ExtrusionSlotMate):Bool {
    if (!s.canCreate()) return false;
    final component = machinekit.extrusion.ExtrusionLibrary.component(partId, length);
    var pose = materia.assembly.AssemblyFrames.identity();
    if (slotMate != null) {
      final accessory = component as? machinekit.extrusion.ExtrusionAccessory
        ?? throw Exception("Choose an accessory to mount");
      pose = s.extrusionPlacement.frame(accessory, slotMate);
    }
    final model = CadExtrusionModel.create(partId, length);
    var graph:String;
    var dimensions:CadModelDimensions;
    {
      defer model.close();
      if (slotMate != null) model.setSlotMate(slotMate);
      graph = model.encode();
      dimensions = model.sceneDimensions();
    }
    final data = s.records();
    final id = s.model.allocateId(s, "extrusion");
    data.push(SceneObjectData {
      id,
      label = component.designation,
      type = ExtrusionObjectKind.KIND,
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
    return s.model.changeObjects(s, "Insert extrusion library part", data, id);
  }

  public static function importSupplierHardware(s:EditorScene, path:String, productId:String):Bool {
    if (!s.canCreate()) return false;
    final imported = CadExtrusionModel.createSupplierHardware(path, productId);
    var graph:String;
    var dimensions:CadModelDimensions;
    {
      defer imported.close();
      graph = imported.encode();
      dimensions = imported.sceneDimensions();
    }
    final data = s.records();
    final id = s.model.allocateId(s, "supplier-hardware");
    data.push(SceneObjectData {
      id,
      label = machinekit.catalog.MotedisCatalog.product(productId).name,
      type = ExtrusionObjectKind.KIND,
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
    return s.model.changeObjects(s, "Import verified supplier hardware", data, id);
  }

  public static function mountExtrusion(s:EditorScene, id:String,
      after:machinekit.extrusion.ExtrusionMount.ExtrusionSlotMate):Bool {
    final model = s.extrusionPlacement.model(id);
    if (model == null) throw "Select an extrusion accessory";
    final accessory = model.component() as? machinekit.extrusion.ExtrusionAccessory
      ?? throw Exception("Select an accessory");
    s.extrusionPlacement.frame(accessory, after);
    final before = model.slotMate();
    return s.applyCadEdit(id, "Mount extrusion accessory", session -> {
      final target = session.model as? CadExtrusionModel ?? throw Exception("Expected CadExtrusionModel");
      target.setSlotMate(after);
    }, session -> {
      final target = session.model as? CadExtrusionModel ?? throw Exception("Expected CadExtrusionModel");
      target.setSlotMate(before);
    });
  }

  public static function setExtrusionLength(s:EditorScene, id:String, value:Float):Void {
    if (s.requiredObject(id).kind != ExtrusionObjectKind.KIND) throw "Select a library extrusion";
    final model = s.requireCadSession(id).model as? CadExtrusionModel
      ?? throw Exception('Expected CadExtrusionModel for "$id"');
    final previous = model.length();
    if (previous == null) throw "This accessory has no cut length";
    final previousLength = previous;
    if (previousLength == value) return;
    if (!Math.isFinite(value) || value <= 0) throw "Cut length must be finite and positive";
    s.extrusionPlacement.validateLength(id, value);
    s.applyCadEdit(id, "Change extrusion length", session -> {
      s.extrusionPlacement.validateLength(id, value);
      final target = session.model as? CadExtrusionModel ?? throw Exception("Expected CadExtrusionModel");
      target.setLength(value);
    }, session -> {
      final target = session.model as? CadExtrusionModel ?? throw Exception("Expected CadExtrusionModel");
      target.setLength(previousLength);
    });
  }

  public static function setExtrusionSlotDistance(s:EditorScene, id:String, distance:Float):Void {
    final model = s.extrusionPlacement.model(id);
    if (model == null) throw "Select a mounted accessory";
    final before = model.slotMate();
    if (before == null) throw "This accessory is not mounted";
    if (before.end != null) throw "End caps follow the selected cut end";
    final after:machinekit.extrusion.ExtrusionMount.ExtrusionSlotMate = {
      parent: before.parent,
      face: before.face,
      slot: before.slot,
      distance: distance
    };
    final accessory = model.component() as? machinekit.extrusion.ExtrusionAccessory
      ?? throw Exception("Select an accessory");
    s.extrusionPlacement.frame(accessory, after);
    s.applyCadEdit(id, "Move accessory along slot", session -> {
      final target = session.model as? CadExtrusionModel ?? throw Exception("Expected CadExtrusionModel");
      target.setSlotMate(after);
    }, session -> {
      final target = session.model as? CadExtrusionModel ?? throw Exception("Expected CadExtrusionModel");
      target.setSlotMate(before);
    });
  }

  public static function detachExtrusion(s:EditorScene, id:String):Bool {
    final model = s.extrusionPlacement.model(id);
    if (model == null) return false;
    final before = model.slotMate();
    if (before == null) return false;
    return s.applyCadEdit(id, "Detach extrusion accessory", session -> {
      final target = session.model as? CadExtrusionModel ?? throw Exception("Expected CadExtrusionModel");
      target.setSlotMate(null);
      if (id == s.selectedId) s.selection.changed(s);
    }, session -> {
      final target = session.model as? CadExtrusionModel ?? throw Exception("Expected CadExtrusionModel");
      target.setSlotMate(before);
      if (id == s.selectedId) s.selection.changed(s);
    });
  }

  public static function replaceGeneratedGeometry(s:EditorScene,
      data:Array<SceneObjectData>, geometry:Map<String, GeometryData>):Void {
    final previous = s.generatedGeometry.copy();
    s.generatedGeometry.clear();
    try refreshGenerated(s, data, geometry, null, false) catch (error:Exception) {
      s.generatedGeometry.clear();
      for (key => mesh in previous) s.generatedGeometry.set(key, mesh);
      throw error;
    }
  }

  public static function replacePartGeometry(s:EditorScene,
      item:SceneObjectData, meshes:Map<String, GeometryData>):Void {
    final old = s.generatedGeometry.copy();
    s.generatedGeometry.clear();
    try refreshGenerated(s, [item], meshes) catch (failure:Exception) {
      s.generatedGeometry.clear();
      for (key => mesh in old) s.generatedGeometry.set(key, mesh);
      throw failure;
    }
    s.clearSelectedCadFace();
  }

  public static function refreshGenerated(s:EditorScene,
      data:Array<SceneObjectData>,
      geometry:Map<String, GeometryData>,
      ?textures:Map<String, PatternTexture>,
      selectFirst:Bool = true):Void {
    for (key => value in geometry) s.generatedGeometry.set(key, value);
    if (textures != null) {
      for (key => value in textures) {
        s.generatedTextures.set(key, value);
        s.sceneTextures.remove(key);
      }
    }
    reconcileRecords(s, data, selectFirst);
  }

  /** Replaces the records. If the selected one is gone, `selectFirst` selects the first record, otherwise the scene. */
  public static function reconcileRecords(s:EditorScene, data:Array<SceneObjectData>, selectFirst:Bool = true):Void {
    var nextSelection = s.selectedId;
    if (nextSelection != "scene") {
      var exists = false;
      for (record in data) {
        if (record.id == nextSelection) {
          exists = true;
          break;
        }
      }
      if (!exists) nextSelection = selectFirst && data.length > 0 ? data[0].id : "scene";
    }
    s.replaceObjects(data, nextSelection);
  }

  public static function setName(s:EditorScene, id:String, label:String):Void {
    s.model.validateLabel(label);
    final item = s.object(id);
    if (item == null) throw "Unknown scene object: " + id;
    final transaction = s.scene.beginTransaction();
    var changes:Null<ChangeSet> = null;
    try {
      transaction.setName(s.runtimeFor(id).node, label);
      changes = transaction.commitWithChanges();
    } catch (error:Exception) {
      transaction.dispose();
      throw error;
    }
    s.model.rename(item, label);
    s.publish(null, false, changes);
  }

  /** Apply a full FK result as one native scene transaction. Positions are geometry-centre poses. */
  public static function setAssemblyOccurrenceTransforms(s:EditorScene,
      transforms:Array<{
        id:String,
        x:Float,
        y:Float,
        z:Float,
        rotation:Array<Float>
      }>):Void {
    if (transforms == null) throw "Assembly transforms are required";
    final updates:Array<{
      item:EditorSceneObject,
      runtime:EditorSceneRuntimeObject,
      x:Float,
      y:Float,
      z:Float,
      rotation:Array<Float>
    }> = [];
    final seen = Map<String, Bool>();
    for (value in transforms) {
      if (value == null || !s.kinematicOccurrences.exists(value.id) || seen.exists(value.id)
        || !EditorSceneRenderBridge.finiteCoordinate(value.x) || !EditorSceneRenderBridge.finiteCoordinate(value.y)
        || !EditorSceneRenderBridge.finiteCoordinate(value.z)
        || value.rotation == null || value.rotation.length != 4) {
        throw "Assembly occurrence transform is invalid";
      }
      var norm = 0.0;
      for (component in value.rotation) {
        if (!Math.isFinite(component)) throw "Assembly occurrence rotation must be finite";
        norm += component * component;
      }
      if (Math.abs(norm - 1.0) > 1e-4) throw "Assembly occurrence rotation must be normalized";
      final item = s.object(value.id);
      final runtime = s.bridge.runtime(value.id);
      seen.set(value.id, true);
      if (item == null) continue;
      if (runtime == null) throw 'Assembly occurrence has no runtime node "${value.id}"';
      updates.push({item: item, runtime: runtime, x: value.x, y: value.y, z: value.z, rotation: value.rotation.copy()});
    }
    if (updates.length == 0) return;
    final changed:Array<{
      item:EditorSceneObject,
      runtime:EditorSceneRuntimeObject,
      x:Float,
      y:Float,
      z:Float,
      rotation:Array<Float>
    }> = [];
    for (update in updates) {
      if (update.item.x != update.x
        || update.item.y != update.y || update.item.z != update.z
        || !EditorSceneRenderBridge.sameRotation(update.item.rotation,
        update.rotation)) {
        changed.push(update);
      }
    }
    if (changed.length == 0) return;
    final transaction = s.scene.beginTransaction();
    var changes:Null<ChangeSet> = null;
    try {
      for (update in changed) {
        transaction.setTransform(update.runtime.node,
          EditorSceneRenderBridge.objectTransform(update.x, update.y, update.z, update.rotation));
      }
      changes = transaction.commitWithChanges();
    } catch (error:Exception) {
      transaction.dispose();
      throw error;
    }
    final updatedNodes:Array<NodeId> = [];
    for (update in changed) {
      update.item.x = update.x;
      update.item.y = update.y;
      update.item.z = update.z;
      update.item.rotation = update.rotation;
      updatedNodes.push(update.runtime.node);
    }
    s.publish(updatedNodes, true, changes, true);
  }

  public static function setPosition(s:EditorScene, id:String, axis:Int, value:Float):Void {
    if (axis < 0 || axis > 1 || !value.isFinite()
      || Math.abs(value) > 1000000) {
      throw "Position requires a finite X or Y coordinate";
    }
    final item = s.requiredObject(id);
    setPositionXY(s, id, axis == 0 ? value : item.x, axis == 1 ? value : item.y);
  }

  /** Updates both planar coordinates atomically; used for live viewport previews. */
  public static function setPositionXY(s:EditorScene, id:String, x:Float, y:Float):Void {
    if (!EditorSceneRenderBridge.finiteCoordinate(x) || !EditorSceneRenderBridge.finiteCoordinate(y))
      throw "Position requires finite X and Y coordinates";
    if (!s.canMoveObject(id)) throw "Assembly occurrence positions are driven by their joints";
    final item = s.object(id);
    if (item == null) throw "Unknown scene object: " + id;
    final runtime = s.runtimeFor(id);
    final current = EditorSceneRenderBridge.objectTransform(x, y, item.z, item.rotation);
    final transaction = s.scene.beginTransaction();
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
    s.publish([runtime.node], item.collisionEnabled, changes);
  }

  /** Records a move whose final position has already been applied as a drag preview. */
  public static function recordMove(s:EditorScene,
      id:String, fromX:Float, fromY:Float, toX:Float, toY:Float):Bool {
    if (!EditorSceneRenderBridge.finiteCoordinate(fromX) || !EditorSceneRenderBridge.finiteCoordinate(fromY)
      || !EditorSceneRenderBridge.finiteCoordinate(toX) || !EditorSceneRenderBridge.finiteCoordinate(toY)) {
      throw "Move requires finite planar coordinates";
    }
    if (s.object(id) == null) throw "Unknown scene object: " + id;
    if (!s.canMoveObject(id)) return false;
    if (fromX == toX && fromY == toY) return false;
    final recorded = s.document.record(EditOperation("Move object",
      () -> setPositionXY(s, id, toX, toY),
      () -> setPositionXY(s, id, fromX, fromY)));
    if (recorded) s.noteSemanticAction("drag.commit", {id: id, from: [fromX, fromY], to: [toX, toY]});
    return recorded;
  }

  public static function nudgeSelected(s:EditorScene, deltaX:Float, deltaY:Float):Bool {
    final item = s.object(s.selectedId);
    if (item == null || !EditorSceneRenderBridge.finiteCoordinate(deltaX)
      || !EditorSceneRenderBridge.finiteCoordinate(deltaY)
      || (deltaX == 0.0 && deltaY == 0.0) || !s.canMoveObject(s.selectedId)) {
      return false;
    }
    final fromX = item.x;
    final fromY = item.y;
    final toX = Math.max(-1000000.0, Math.min(1000000.0, fromX + deltaX));
    final toY = Math.max(-1000000.0, Math.min(1000000.0, fromY + deltaY));
    if (fromX == toX && fromY == toY) return false;
    final itemId = item.id;
    return s.document.apply(EditOperation("Nudge object",
      () -> setPositionXY(s, itemId, toX, toY),
      () -> setPositionXY(s, itemId, fromX, fromY)));
  }

  public static function setVisible(s:EditorScene, id:String, visible:Bool):Void {
    final item = s.object(id);
    if (item == null) throw "Unknown scene object: " + id;
    final transaction = s.scene.beginTransaction();
    var changes:Null<ChangeSet> = null;
    try {
      transaction.setVisibility(s.runtimeFor(id).node, SceneVisibility.shown(visible, item.hiddenBy));
      changes = transaction.commitWithChanges();
    } catch (error:Exception) {
      transaction.dispose();
      throw error;
    }
    item.visible = visible;
    s.publish(null, false, changes);
  }

  public static function setDimensions(s:EditorScene, id:String, width:Float, height:Float, ?depth:Float):Void {
    final chosenDepth = depth ?? s.requiredObject(id).depth;
    if (!EditorSceneRenderBridge.validDimension(width) || !EditorSceneRenderBridge.validDimension(height)
      || !EditorSceneRenderBridge.validDimension(chosenDepth)) {
      throw "Rectangle dimensions must be finite and positive";
    }
    final target = s.object(id);
    if (target == null) throw "Unknown scene object: " + id;
    if (EditorScene.isCadKind(target.kind)) {
      final before = s.requireCadSession(id).model.sceneDimensions();
      if (before.width == width && before.height == height && before.depth == chosenDepth) return;
      s.applyCadEdit(id,
        "Edit CAD dimensions",
        session -> session.model.setSceneDimensions(width, height, chosenDepth),
        session -> session.model.setSceneDimensions(before.width, before.height, before.depth));
      return;
    }
    if (ObjectKindRegistry.require(target.kind).isPrimitive()) {
      if (target.width == width && target.height == height && target.depth == chosenDepth) return;
      final runtime = s.runtimeFor(id);
      var geometry:Null<Geometry> = null;
      final transaction = s.scene.beginTransaction();
      var changes:Null<ChangeSet> = null;
      try {
        geometry = s.scene.createGeometry();
        s.setGeometryData(geometry, EditorSceneRenderBridge.boxGeometry(width, height, chosenDepth));
        transaction.setGeometry(runtime.node, geometry);
        s.failIfInjected("prepare.existing-geometry");
        s.failIfInjected("prepare.existing-object");
        changes = transaction.commitWithChanges();
      } catch (error:Exception) {
        transaction.dispose();
        geometry?.dispose();
        throw error;
      }
      s.bridge.attach(id, runtime.node, geometry, runtime.material);
      target.width = width;
      target.height = height;
      target.depth = chosenDepth;
      s.publish([runtime.node], target.collisionEnabled, changes);
      EditorSceneRenderBridge.releaseGeometry(s, runtime.geometry);
      return;
    }
    final data = s.records();
    for (item in data) {
      if (item.id == id) {
        item.width = width;
        item.height = height;
        item.depth = chosenDepth;
      }
    }
    s.replaceObjects(data, s.selectedId);
  }

  public static function setCadParameter(s:EditorScene, id:String, name:String, value:Float):Void {
    if (!EditorSceneRenderBridge.validDimension(value) && name != CadPlateModel.HOLE_X
      && name != CadPlateModel.HOLE_Y) {
      throw "CAD dimensions must be finite and positive";
    }
    if ((name == CadPlateModel.HOLE_X
      || name == CadPlateModel.HOLE_Y) && !EditorSceneRenderBridge.finiteCoordinate(value)) {
      throw "Hole position must be finite";
    }
    final target = s.requiredObject(id);
    if (target.kind != "cad-plate") throw "Object is not a CAD plate";
    final values = EditorSceneCadSupport.cadPlateModel(s, id).parameters();
    final before:Float = switch (name) {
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
    final next = [{name: name, value: value}];
    final previous = [{name: name, value: before}];
    s.applyCadEdit(id, "Edit CAD parameter", session -> {
      final model = session.model as? CadPlateModel ?? throw Exception("Expected CadPlateModel");
      model.setMetreValues(next);
    }, session -> {
      final model = session.model as? CadPlateModel ?? throw Exception("Expected CadPlateModel");
      model.setMetreValues(previous);
    });
  }

  public static function setColour(s:EditorScene, id:String, red:Float, green:Float, blue:Float):Void {
    if (!EditorSceneRenderBridge.validColour(red)
      || !EditorSceneRenderBridge.validColour(green) || !EditorSceneRenderBridge.validColour(blue)) {
      throw "Rectangle colour channels must be finite values from 0 to 1";
    }
    final item = s.requiredObject(id);
    setObjectAppearance(s, item, red, green, blue, item.appearance);
  }

  public static function setFinish(s:EditorScene, id:String, finish:Appearance):Void {
    if (finish == null || finish.finish == null || finish.finish.trim() == ""
      || !EditorSceneRenderBridge.validColour(finish.metallic)
      || !EditorSceneRenderBridge.validColour(finish.roughness)) {
      throw "Invalid surface finish";
    }
    final item = s.requiredObject(id);
    setObjectAppearance(s, item, item.red, item.green, item.blue, finish);
  }

  public static function resetComponentFinish(s:EditorScene, id:String):Void {
    final source = s.componentFinishes.get(id);
    if (source == null) throw "Object has no component finish: " + id;
    setObjectAppearance(s, s.requiredObject(id), source.red, source.green, source.blue, source.appearance);
  }

  public static function setObjectAppearance(s:EditorScene,
      item:EditorSceneObject,
      red:Float, green:Float, blue:Float, finish:Null<Appearance>):Void {
    if (item.red == red && item.green == green && item.blue == blue
      && EditorSceneRenderBridge.sameFinish(item.appearance, finish)) {
      return;
    }
    final runtime = s.runtimeFor(item.id);
    var material:Null<Material> = null;
    final transaction = s.scene.beginTransaction();
    var changes:Null<ChangeSet> = null;
    try {
      material = s.scene.createMaterial();
      s.scene.setMaterialData(material, s.recordMaterial(red, green, blue, finish, item.kind, item.meshSnapshot));
      transaction.setMaterial(runtime.node, material);
      s.failIfInjected("prepare.existing-material");
      changes = transaction.commitWithChanges();
    } catch (error:Exception) {
      transaction.dispose();
      material?.dispose();
      throw error;
    }
    s.bridge.attach(item.id, runtime.node, runtime.geometry, material);
    item.red = red;
    item.green = green;
    item.blue = blue;
    item.appearance = finish;
    s.publish(null, false, changes);
    runtime.material.dispose();
  }
}
