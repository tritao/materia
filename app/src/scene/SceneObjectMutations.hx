package app.scene;

import app.core.project.SceneAssemblyDrag;
import app.scene.EditorScene.EditorSceneObject;
import app.scene.EditorSceneRenderBridge.EditorSceneRuntimeObject;
import haxeon.ui.editing.EditHistory.EditOperation;
import haxeon.ui.properties.PropertyDescriptor;
import materia.cad.ui.CadDocumentSession;
import materia.cad.ui.CadRenderContributor;
import materia.cad.ui.SceneCadAdapter;
import materia.project.Appearance;
import materia.project.PatternTexture;
import materia.project.scene.ProjectSceneId;
import materia.project.scene.SceneObjectData;
import materia.scene.ChangeSet;
import materia.scene.Geometry;
import materia.scene.GeometryData;
import materia.scene.Material;
import materia.scene.MaterialData;
import materia.scene.NodeId;
import materia.scene.Transform;
import materia.sim.blueprint.ui.ViewportPresentation;

/** Generic object creation, transforms, appearance, and generated refreshes for `EditorScene`. */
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
    if (s.isCadKind(kind)) {
      session = CadRenderContributor.createCadSession(s.objectKinds, storedCadGraph, width, height, depth, kind);
      if (storedCadGraph == null) storedCadGraph = session.encode();
      geometryData = session.geometry();
    } else if (s.objectKinds.require(kind).hasGeneratedGeometry()) {
      if (meshSnapshot == null) throw "CAD preview object has no mesh snapshot";
      geometryData = s.previewGeometry(meshSnapshot);
    } else {
      geometryData = SceneRuntimeGeometry.plainGeometry(s, id, kind, width, height, depth, data.extensions);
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
        if (session != null) SceneCadAdapter.of(s).cadSessions.set(id, session);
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
      if (s.objectKinds.require(item.type).hasGeneratedGeometry()
        && item.meshSnapshot != null) {
        geometryIndex = previewGeometryIndexes.get(item.meshSnapshot);
      }
      if (geometryIndex == null && s.isCadKind(item.type)) {
        session = CadRenderContributor.createCadSession(s.objectKinds, storedCadGraph, item.width, item.height,
          item.depth, item.type);
        if (storedCadGraph == null) storedCadGraph = session.encode();
        geometryIndex = geometryData.length;
        geometryData.push(session.geometry());
        SceneCadAdapter.of(s).cadSessions.set(item.id, session);
      } else if (geometryIndex == null && s.objectKinds.require(item.type).hasGeneratedGeometry()) {
        final meshSnapshot = item.meshSnapshot;
        if (meshSnapshot == null) throw "CAD preview object has no mesh snapshot";
        geometryIndex = geometryData.length;
        geometryData.push(s.previewGeometry(meshSnapshot));
        previewGeometryIndexes.set(meshSnapshot, geometryIndex);
      } else if (geometryIndex == null) {
        final key = EditorSceneRenderBridge.boxKey(s.objectKinds, item.type, item.width, item.height, item.depth);
        if (key != null) geometryIndex = boxGeometryIndexes.get(key);
        if (geometryIndex == null) {
          geometryIndex = geometryData.length;
          geometryData.push(SceneRuntimeGeometry.plainGeometry(s, item.id, item.type, item.width, item.height,
            item.depth, item.extensions));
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
    final geometries = EditorSceneRenderBridge.createGeometryBatch(s, geometryData);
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
    SceneCadAdapter.existing(s)?.clearSelectedCadFace();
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
    if (s.isCadKind(target.kind)) {
      final cad = SceneCadAdapter.of(s);
      final before = cad.requireCadSession(id).model.sceneDimensions();
      if (before.width == width && before.height == height && before.depth == chosenDepth) return;
      cad.applyCadEdit(id,
        "Edit CAD dimensions",
        session -> session.model.setSceneDimensions(width, height, chosenDepth),
        session -> session.model.setSceneDimensions(before.width, before.height, before.depth));
      return;
    }
    if (s.objectKinds.require(target.kind).isPrimitive()) {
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

  public static function addSceneRecord(s:EditorScene, label:String, record:SceneObjectData):Bool {
    final data = s.records();
    data.push(record);
    return s.model.changeObjects(s, label, data, record.id);
  }

  public static function configureComponentFinishes(s:EditorScene, baseline:Array<SceneObjectData>):Void {
    s.componentFinishes.clear();
    for (item in baseline) s.componentFinishes.set(item.id, item);
    s.selection.changed(s);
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

  public static function deleteSelected(owner:EditorScene):Bool {
    if (SceneCadAdapter.existing(owner)?.part != null) return false;
    if (owner.extrusion.extrusionPlacement.dependents(owner.selectedId).length > 0) {
      throw "Detach mounted accessories before deleting their profile";
    }
    return owner.model.deleteSelected(owner);
  }

  public static function configureAssemblyOccurrences(owner:EditorScene,
      occurrenceIds:Array<String>,
      propertyProvider:Null<(String) -> Array<PropertyDescriptor>>,
      ?dragProvider:(String, Array<Float>) -> Null<SceneAssemblyDrag>):Void {
    owner.assemblyDragProvider = dragProvider;
    owner.kinematicOccurrences.clear();
    if (occurrenceIds != null) {
      for (id in occurrenceIds) {
        if (id == null || id == "") throw "Assembly occurrence IDs must be non-empty";
        final sceneId = ViewportPresentation.isAssemblyObject(id) ? id : ProjectSceneId.of(id);
        owner.kinematicOccurrences.set(sceneId, true);
      }
    }
    owner.assemblyPropertyProvider = propertyProvider;
    owner.selection.changed(owner);
  }

  public static function beginAssemblyDrag(owner:EditorScene, id:String,
      worldPoint:Array<Float>):Null<SceneAssemblyDrag> {
    final dragProvider = owner.assemblyDragProvider;
    return (dragProvider == null || !owner.kinematicOccurrences.exists(id)) ? null : dragProvider(id, worldPoint);
  }
}
