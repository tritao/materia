package app.scene;

import CadKit;
import app.core.editor.viewport.ViewportSectionState;
import app.scene.EditorScene.EditorSceneObject;
import app.scene.EditorSceneRenderBridge.SceneBridge;
import materia.cad.Shape;
import materia.cad.ui.CosmeticThreadPresentation;
import materia.cad.ui.CosmeticThreadPresentation.CosmeticThreadHost;
import materia.cad.ui.CosmeticThreadPresentation.CosmeticThreadItem;
import materia.cad.ui.SourceFacePresentation;
import materia.cad.ui.SourceFacePresentation.SourceFaceHost;
import materia.cad.ui.SourceFacePresentation.SourceFaceTarget;
import materia.project.Appearance;
import materia.project.Appearance.Appearances;
import materia.project.LiveDisplay.LiveInputs;
import materia.sim.runtime.RuntimePresentationSnapshot.SimulationPoseVisual;
import nativekit.scene.ChangeSet;
import nativekit.scene.Geometry;
import nativekit.scene.GeometryData;
import nativekit.scene.Material;
import nativekit.scene.MaterialData;
import nativekit.scene.NodeId;
import nativekit.scene.Scene;
import nativekit.scene.SceneSnapshot;
import nativekit.scene.SceneView;
import nativekit.scene.SelectionSet;
import nativekit.scene.SpatialIndex;
import nativekit.scene.Transform;

/** Optional dynamic poses, hover highlight, collision pairs, and thread visibility for `configureRenderView`. */
typedef RenderViewOptions = {
  ?poses:Array<SimulationPoseVisual>,
  ?hoveredId:String,
  ?hoveredFaceIndex:Int,
  ?collisions:Array<app.core.ui.SceneCollisionPair>,
  ?cosmeticThreads:Bool
}

/** SceneKit resources, renderer changes, and hover presentation state. */
class ScenePresentation {
  public final sourceFaces:SourceFacePresentation = SourceFacePresentation();
  public final threads:CosmeticThreadPresentation = CosmeticThreadPresentation();
  public var bridge:SceneBridge;
  public var snapshot:SceneSnapshot;
  public var spatial:SpatialIndex;
  public var presentationStale:Bool = false;
  public var fullReconciliationCount:Int = 0;
  public var spatialFullRebuildCount:Int = 0;
  public var pendingRenderChanges:Null<ChangeSet> = null;
  public var renderNeedsRefresh:Bool = false;
  public var selectionMaterial:Material;
  public var translucentViewMaterial:Material;
  public var hoverMaterial:Material;
  /** RGB swatches only; the renderer retains every surface's authored material. */
  public var collidingMaterial:Material;
  public var nearMaterial:Material;
  public final faceHoverNodes:Map<String, NodeId> = Map();
  public final faceHoverGeometries:Map<String, Geometry> = Map();
  public final faceHoverIndexes:Map<String, Int> = Map();

  // Scratch transforms are copied into each SceneView, never published by reference.
  final poseTransformScratch:Array<Transform> = [];
  final poseValuesScratch:Array<Array<Float>> = [];

  public function new() {
    bridge = SceneBridge();
    translucentViewMaterial = bridge.scene.createMaterial();
    selectionMaterial = bridge.scene.createMaterial();
    hoverMaterial = bridge.scene.createMaterial();
    collidingMaterial = bridge.scene.createMaterial();
    nearMaterial = bridge.scene.createMaterial();
    snapshot = bridge.scene.snapshot();
    spatial = SpatialIndex.create(snapshot);
  }

  public function queueRenderChanges(changes:ChangeSet):Void {
    if (renderNeedsRefresh) {
      changes.dispose();
      return;
    }
    if (pendingRenderChanges != null) {
      pendingRenderChanges.dispose();
      pendingRenderChanges = null;
      changes.dispose();
      renderNeedsRefresh = true;
    } else {
      pendingRenderChanges = changes;
    }
  }

  public function requireRenderRefresh():Void {
    pendingRenderChanges?.dispose();
    pendingRenderChanges = null;
    renderNeedsRefresh = true;
  }

  /** Transfers the one pending change set to the viewport; null requests a refresh. */
  public function takeRenderChanges():Null<ChangeSet> {
    if (renderNeedsRefresh) {
      renderNeedsRefresh = false;
      return null;
    }
    final changes = pendingRenderChanges;
    pendingRenderChanges = null;
    return changes;
  }

  /** Derived presentation caches may lag a committed edit and retry on the next access/frame. */
  public function refreshIfStale(owner:EditorScene):Void {
    if (presentationStale) rebuild(owner);
    if (presentationStale) throw "Scene presentation is unavailable until its derived caches rebuild";
  }

  public function rebuild(owner:EditorScene, ?updatedNodes:Array<NodeId>):Void {
    var next:Null<SceneSnapshot> = null;
    var nextSpatial:Null<SpatialIndex> = null;
    try {
      owner.failIfInjected("publish.snapshot");
      next = owner.scene.snapshot();
      owner.failIfInjected("publish.spatial-index");
      if (!spatial.updateNodes(next, updatedNodes ?? [])) {
        nextSpatial = SpatialIndex.create(next);
        spatialFullRebuildCount = spatialFullRebuildCount + 1;
      }
    } catch (error:Exception) {
      if (nextSpatial != null) {
        try nextSpatial.dispose() catch (cleanupError:Exception) {
          _ = std.io.Stdio.stderr()
            .writeText('ScenePresentation: failed to dispose spatial index: ${cleanupError.message}\n');
        }
      }
      if (next != null) {
        try next.dispose() catch (cleanupError:Exception) {
          _ =
            std.io.Stdio.stderr().writeText('ScenePresentation: failed to dispose snapshot: ${cleanupError.message}\n');
        }
      }
      _ = std.io.Stdio.stderr().writeText('ScenePresentation: rebuild deferred after failure: ${error.message}\n');
      presentationStale = true;
      return;
    }
    final previousSnapshot = snapshot;
    final previousSpatial = spatial;
    snapshot = next;
    if (nextSpatial != null) spatial = nextSpatial;
    presentationStale = false;
    if (nextSpatial != null) {
      try previousSpatial.dispose() catch (_:Exception) {}
    }
    try previousSnapshot.dispose() catch (_:Exception) {}
  }

  /** Ensures a hidden child node contains exactly one CAD or preview face for hover rendering. */
  public function ensureFaceHover(owner:EditorScene, id:String, faceIndex:Int):Void {
    final item = owner.object(id);
    if (item == null || !owner.isFaceHoverKind(item.kind) || faceIndex < 0) return;
    if (faceHoverIndexes.get(id) == faceIndex && faceHoverNodes.exists(id)) return;

    final geometryData = faceHoverGeometry(owner, id, item, faceIndex);
    if (geometryData == null) return;
    var geometry = faceHoverGeometries.get(id);
    if (geometry == null) {
      geometry = owner.scene.createGeometry();
      owner.scene.setGeometryData(geometry, geometryData);
      final transaction = owner.scene.beginTransaction();
      defer transaction.dispose();
      final node = transaction.createNode();
      transaction.setName(node, "Hover face " + (faceIndex + 1));
      transaction.setVisibility(node, false);
      transaction.setParent(node, owner.runtimeFor(id).node);
      transaction.setGeometry(node, geometry);
      transaction.setMaterial(node, owner.runtimeFor(id).material);
      transaction.setTransform(node, Transform.identity());
      transaction.commit();
      faceHoverNodes.set(id, node);
      faceHoverGeometries.set(id, geometry);
    } else {
      owner.scene.setGeometryData(geometry, geometryData);
    }
    faceHoverIndexes.set(id, faceIndex);
    owner.publish();
  }

  /** Common face-hover geometry boundary for live CAD and serialized preview objects. */
  function faceHoverGeometry(owner:EditorScene, id:String, item:EditorSceneObject, faceIndex:Int):Null<GeometryData> {
    if (owner.isCadKind(item.kind)) {
      final session = owner.cad.cadSessions.get(id);
      if (session == null) return null;
      final output = session.document.outputFeatureOrNull();
      final currentShape = output?.currentShape();
      if (currentShape == null) return null;
      final face:Shape = currentShape.subshape(CadKit.ShapeKind.Face, faceIndex);
      defer face.close();
      return session.model.geometryFor(face, true);
    }
    if (item.kind == "cad-preview"
      && item.meshSnapshot != null) {
      return owner.previewGeometry(item.meshSnapshot).subelementGeometry(faceIndex);
    }
    return null;
  }

  /** See `EditorScene.prepareFrame`. */
  public function prepareFrame(owner:EditorScene, cosmeticThreads:Bool):Void {
    if (cosmeticThreads) threads.ensure(EditorCosmeticThreadHost(owner));
    sourceFaces.prepare(EditorSourceFaceHost(owner, threads));
  }

  public function ensureCadDetails(owner:EditorScene):Void
    threads.ensure(EditorCosmeticThreadHost(owner));

  public function advanceLiveDisplays(owner:EditorScene, nowMs:Int, controls:LiveInputs):Bool
    return threads.advance(EditorCosmeticThreadHost(owner), nowMs, controls);

  public function releaseThread(owner:EditorScene, id:String):Void
    threads.release(EditorCosmeticThreadHost(owner), id);

  public function disposeCadOverlays(owner:EditorScene):Void {
    sourceFaces.dispose(EditorSourceFaceHost(owner, threads));
    threads.dispose(EditorCosmeticThreadHost(owner));
  }

  public function configureRenderView(owner:EditorScene,
      view:SceneView,
      viewProjection:Transform,
      ?options:RenderViewOptions):SceneView {
    final poses = options?.poses;
    var hoveredId = options?.hoveredId;
    var hoveredFaceIndex = options?.hoveredFaceIndex ?? -1;
    final collisions = options?.collisions;
    final cosmeticThreads = options?.cosmeticThreads ?? true;
    view.setViewProjection(viewProjection);
    final section = ViewportSectionState.existing(owner);
    view.clearClipPlanes();
    final plane = section?.clipPlaneEquation();
    if (plane != null) view.addClipPlane(plane.nx, plane.ny, plane.nz, plane.d);
    if (section != null && section.xrayEnabled) {
      final translucent = owner.translucentViewMaterial();
      for (item in owner.objects) {
        final runtime = bridge.runtime(item.id);
        if (runtime == null || section.xrayExcludeIds.contains(item.id)) continue;
        view.setMaterial(runtime.node, translucent);
        for (node in owner.runtimeNodesForSource(item.id)) view.setMaterial(node, translucent);
        for (node in owner.runtimePartNodes(item.id)) view.setMaterial(node, translucent);
      }
    }
    view.clearDiagnosticTints();
    final diagnosticHighlights = owner.diagnosticHighlights;
    if (diagnosticHighlights != null) {
      for (id => kind in diagnosticHighlights) {
        final runtime = bridge.runtime(id);
        if (runtime == null) continue;
        if (kind == "ghost") {
          final translucent = owner.translucentViewMaterial();
          view.setMaterial(runtime.node, translucent);
          for (node in owner.runtimeNodesForSource(id)) view.setMaterial(node, translucent);
        } else {
          final highlight = kind == "clash" ? collidingMaterial : nearMaterial;
          view.setDiagnosticTint(runtime.node, highlight);
          for (node in owner.runtimeNodesForSource(id)) view.setDiagnosticTint(node, highlight);
        }
      }
    }
    if (collisions != null) {
      // Red for objects in a colliding pair, amber for objects only near; the selection and the hovered
      // object keep their own highlight.
      final colliding = Map<String, Bool>();
      for (pair in collisions) {
        if (pair.colliding()) {
          colliding.set(pair.a, true);
          colliding.set(pair.b, true);
        } else {
          if (!colliding.exists(pair.a)) colliding.set(pair.a, false);
          if (!colliding.exists(pair.b)) colliding.set(pair.b, false);
        }
      }
      for (id => isColliding in colliding) {
        final runtime = bridge.runtime(id);
        if (runtime != null) {
          final highlight = isColliding ? collidingMaterial : nearMaterial;
          view.setDiagnosticTint(runtime.node, highlight);
          for (node in owner.runtimeNodesForSource(id)) view.setDiagnosticTint(node, highlight);
        }
      }
    }
    final selectedObjects = owner.selectionObjects;
    final selectedIds = selectedObjects == null ? [owner.selectedId] : selectedObjects();
    final selection = SelectionSet();
    final selectedKeys:Map<String, Bool> = [];
    for (id in selectedIds) selectedKeys.set(id, true);
    final emphasized = owner.highlightedObjects;
    if (emphasized != null) {
      for (id in emphasized) selectedKeys.set(id, true);
    }
    for (selected in owner.objects) {
      if (!selectedKeys.exists(selected.id)) continue;
      if (owner.cad.part?.focusedStep != null || owner.partEdgeSegments != null) continue;
      final customHighlight = owner.renderContributors.highlightNodesFor(owner, selected.id);
      final selectedMaterial = selectionMaterial;
      if (customHighlight == null) {
        selection.add(owner.runtimeFor(selected.id).node, selectedMaterial);
        for (node in owner.runtimeNodesForSource(selected.id)) selection.add(node, selectedMaterial);
      } else {
        for (node in customHighlight) selection.add(node, selectedMaterial);
      }
    }
    final sourceFaceHost = EditorSourceFaceHost(owner, threads);
    for (node in sourceFaces.texturedNodes(sourceFaceHost, cosmeticThreads)) selection.add(node, selectionMaterial);
    view.applySelection(selection, selectionMaterial);
    sourceFaces.apply(sourceFaceHost, view, cosmeticThreads);
    final highlightMaterial = hoverMaterial;
    // A hidden object shows no hover: its face overlay is forced visible in this view, so it would float where the object was.
    if (hoveredId != null && !owner.isVisible(hoveredId)) {
      hoveredId = null;
      hoveredFaceIndex = -1;
    }
    final faceHoverNode = (hoveredId == null
      || hoveredFaceIndex == null || hoveredFaceIndex < 0) ? null : faceHoverNodes.get(hoveredId);
    var faceHoverShown = faceHoverNode != null && hoveredId != null
      && faceHoverIndexes.get(hoveredId) == hoveredFaceIndex;
    // A face drawn with a texture (a thread, a knurl, a scale) is highlighted through its own overlay, so the pattern stays on it;
    // a plain highlight face drawn over it would hide the texture.
    final detailed:Null<NodeId> = (hoveredId == null
      || hoveredFaceIndex == null || hoveredFaceIndex < 0 || !cosmeticThreads) ? null : threads.faceNode(hoveredId,
      hoveredFaceIndex);
    if (detailed != null) {
      faceHoverShown = false;
      view.applyHoverNodes([detailed], highlightMaterial);
    } else if (faceHoverShown && faceHoverNode != null) {
      // The face node is hidden in the scene and shown only in this presentation view.
      view.setVisibility(faceHoverNode, true);
      view.applyHover(faceHoverNode, highlightMaterial);
    } else {
      final hovered = hoveredId == null ? null : owner.object(hoveredId);
      final hoveredCustom = hovered == null ? null : owner.renderContributors.highlightNodesFor(owner, hovered.id);
      if (hoveredCustom != null) view.applyHoverNodes(hoveredCustom, highlightMaterial);
      else if (hovered == null) view.applyHover(null, highlightMaterial);
      else view.applyHoverNodes([owner.runtimeFor(hovered.id).node].concat(owner.runtimeNodesForSource(hovered.id)),
        highlightMaterial);
    }
    threads.show(EditorCosmeticThreadHost(owner), view, cosmeticThreads);
    if (poses != null) {
      final poseNodes:Array<NodeId> = [];
      final poseTransforms:Array<Transform> = [];
      var poseIndex = 0;
      for (pose in poses) {
        final runtime = bridge.runtime(pose.id);
        if (runtime != null) {
          poseNodes.push(runtime.node);
          if (poseIndex == poseTransformScratch.length) {
            poseTransformScratch.push(Transform.identity());
            poseValuesScratch.push([Math.NaN, Math.NaN, Math.NaN, Math.NaN, Math.NaN, Math.NaN, Math.NaN]);
          }
          final previous = poseValuesScratch[poseIndex];
          var changed = previous.length == 0;
          for (axis in 0...3) {
            if (previous[axis] != pose.position[axis]) changed = true;
          }
          for (axis in 0...4) {
            if (previous[axis + 3] != pose.rotation[axis]) changed = true;
          }
          final transform = poseTransformScratch[poseIndex++];
          if (changed) {
            EditorScene.poseTransform(pose.position, pose.rotation, transform);
            for (axis in 0...3) previous[axis] = pose.position[axis];
            for (axis in 0...4) previous[axis + 3] = pose.rotation[axis];
          }
          poseTransforms.push(transform);
          // Native view overrides are per-node, so cached child meshes need the
          // live parent pose composed with their local display transform too.
          for (node in owner.runtimePartNodes(pose.id)) {
            final child = owner.renderSnapshot().findNode(node);
            if (child != null) {
              poseNodes.push(node);
              poseTransforms.push(transform.multiplied(child.localTransform()));
            }
          }
          for (entry in sourceFaces.entries) {
            if (entry.id == pose.id) {
              poseNodes.push(entry.node);
              poseTransforms.push(transform);
            }
          }
          for (node in threads.nodesFor(pose.id)) {
            poseNodes.push(node);
            poseTransforms.push(transform);
          }
          // The face overlay is a child of its object with an identity transform, but a pose
          // override moves only its own node, so the overlay needs the object's pose as well.
          if (faceHoverShown && faceHoverNode != null && pose.id == hoveredId) {
            poseNodes.push(faceHoverNode);
            poseTransforms.push(poseTransforms[poseTransforms.length - 1]);
          }
        }
      }
      view.replacePoses(poseNodes, poseTransforms);
    }
    return view;
  }

  /**
   * A view of the scene as it physically is for a sensor: the presentation's live poses and nothing of the editor's
   * selection, hover or collision highlights.
   */
  public function configureSensorView(view:SceneView, poses:Array<SimulationPoseVisual>):SceneView {
    final poseNodes:Array<NodeId> = [];
    final poseTransforms:Array<Transform> = [];
    for (pose in poses) {
      final runtime = bridge.runtime(pose.id);
      if (runtime == null) continue;
      poseNodes.push(runtime.node);
      poseTransforms.push(EditorScene.poseTransform(pose.position, pose.rotation));
    }
    view.replacePoses(poseNodes, poseTransforms);
    return view;
  }

  public static function materialFor(red:Float,
      green:Float, blue:Float, appearance:Null<Appearance>, kind:String = ""):MaterialData {
    final finish = appearance ?? Appearances.neutral();
    final result = MaterialData.opaque(red, green, blue).setMetallic(finish.metallic).setRoughness(finish.roughness);
    final material = materia.material.MaterialLibrary.get(finish.finish);
    if (material != null && material.visual.alpha != null) {
      final alpha:Float = material.visual.alpha;
      result.setOpacity(alpha).setOpaque(alpha >= 1.0);
    }
    if (kind == "human-worker") result.setOpacity(0.0).setOpaque(false);
    return result;
  }

}

private class EditorCosmeticThreadHost implements CosmeticThreadHost {
  public function new(final owner:EditorScene) {}

  @:borrowed public function scene():Scene return owner.scene;

  public function contentRevision():Int return owner.contentRevision;

  public function items():Array<CosmeticThreadItem> {
    final result:Array<CosmeticThreadItem> = [];
    for (item in owner.items()) {
      var source:Null<GeometryData> = null;
      if (owner.isCadKind(item.kind)) {
        final session = owner.cad.cadSessions.get(item.id);
        if (session != null) source = session.geometry();
      } else if (item.kind == "cad-preview" && item.meshSnapshot != null) {
        source = owner.previewGeometry(item.meshSnapshot);
      }
      final entry = CosmeticThreadPresentation.itemIfDetailed({
        id: item.id,
        red: item.red,
        green: item.green,
        blue: item.blue,
        appearance: item.appearance,
        kind: item.kind,
        geometry: source,
        parentNode: owner.runtimeFor(item.id).node
      });
      if (entry != null) result.push(entry);
    }
    return result;
  }

  public function materialFor(item:CosmeticThreadItem):MaterialData
    return ScenePresentation.materialFor(item.red, item.green, item.blue, item.appearance, item.kind);

  public function isVisible(id:String):Bool return owner.isVisible(id);

  public function mapNode(node:NodeId, id:String):Void owner.bridge.mapNode(node, id);

  public function unmapNode(node:NodeId):Void owner.bridge.unmapNode(node);

  public function publishContent():Void owner.publish(null, false);

  public function publishRuntimeNodes(nodes:Array<NodeId>):Void owner.publishRuntimeNodes(nodes);
}

private class EditorSourceFaceHost implements SourceFaceHost {
  public function new(final owner:EditorScene, final threads:CosmeticThreadPresentation) {}

  @:borrowed public function scene():Scene return owner.scene;

  public function selectionMaterial():Material return owner.presentation.selectionMaterial;

  public function targets():Array<SourceFaceTarget> {
    final selected = owner.sourceSelection;
    final project = owner.cad.part;
    final result:Array<SourceFaceTarget> = [];
    if (project != null) {
      final focus = project.focusedStep;
      if (focus != null) result.push({id: project.objectId, label: focus.id, faces: project.highlightedFaces});
    } else if (selected != null) {
      for (feature in selected()) {
        result.push({
          id: "project:" + feature.occurrence,
          label: feature.id,
          faces: feature.whole ? [-1] : feature.faces
        });
      }
    }
    return result;
  }

  public function meshSnapshot(id:String):Null<String> return owner.object(id)?.meshSnapshot;

  public function previewMeshSnapshot(id:String):Null<String> {
    final item = owner.object(id);
    return item == null || item.kind != "cad-preview" ? null : item.meshSnapshot;
  }

  public function previewFaceGeometry(snapshot:String, face:Int):Null<GeometryData>
    return owner.previewGeometry(snapshot).subelementGeometry(face);

  public function runtimeGeometry(id:String):Geometry return owner.runtimeFor(id).geometry;

  public function worldTransform(id:String):Transform return owner.info(id).worldTransform();

  public function isVisible(id:String):Bool return owner.isVisible(id);

  public function cosmeticFaceNode(id:String, face:Int):Null<NodeId> return threads.faceNode(id, face);

  public function publish():Void owner.publish();
}
