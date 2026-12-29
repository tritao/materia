package app.scene;

import app.scene.EditorScene.EditorSceneObject;
import app.scene.SelectionReference.PickedFace;
import materia.cad.ui.CadSketchPicking;
import materia.cad.ui.SceneCadAdapter;
import materia.scene.PerspectiveCamera.PerspectiveRay;
import materia.scene.PickResult;
import materia.scene.SceneView;

/** Generic ray picking, hover, selection, and face/edge dispatch for `EditorScene`. */
class ScenePickingAndSketch {
  /**
   * World point (metres) where a ray first meets any displayed surface, selectable
   * or not (generated children, presentation-only nodes), or null on a miss.
   */
  public static function surfaceHitRayWithView(s:EditorScene, view:SceneView,
      ray:PerspectiveRay):Null<Array<Float>> {
    s.refreshPresentationIfStale();
    final hit = s.presentation.spatial.pickRayWithView(view, ray.originX, ray.originY, ray.originZ, ray.directionX,
      ray.directionY, ray.directionZ);
    final x = hit.worldX();
    final y = hit.worldY();
    final z = hit.worldZ();
    if (hit.node().stableValue() == 0 || !Math.isFinite(x) || !Math.isFinite(y) || !Math.isFinite(z)) return null;
    return [x, y, z];
  }

  /** As `pickRayWithView`, with the world point that was hit (metres). */
  public static function pickHitRayWithView(s:EditorScene, view:SceneView, ray:PerspectiveRay,
      edgeAngularTolerance:Float = 0):{
        edge:Bool,
        face:Int,
        id:String,
        x:Float,
        y:Float,
        z:Float
      } {
    s.refreshPresentationIfStale();
    final hit = castPickRayWithView(s, view, ray, edgeAngularTolerance);
    final edge = hit.subelement() >= 0 && (hit.subelement() & 0x40000000) != 0;
    return {
      edge: edge,
      face: edge ? -1 : hit.subelement(),
      id: idForHit(s, hit),
      x: hit.worldX(),
      y: hit.worldY(),
      z: hit.worldZ()
    };
  }

  public static function selectRayWithView(s:EditorScene, view:SceneView, ray:PerspectiveRay,
      edgeAngularTolerance:Float = 0.0, toggle:Bool = false):String {
    s.refreshPresentationIfStale();
    return selectHit(s, castPickRayWithView(s, view, ray, edgeAngularTolerance), toggle);
  }

  /** `pickRayWithView` that also selects what it hit and records the picked face (the read-only viewport's click). */
  public static function selectPickedRayWithView(s:EditorScene, view:SceneView, ray:PerspectiveRay,
      edgeAngularTolerance:Float = 0.0):String {
    s.refreshPresentationIfStale();
    final hit = castPickRayWithView(s, view, ray, edgeAngularTolerance);
    final id = idForHit(s, hit);
    s.select(id);
    final previous = s.selection.pickedFace;
    final overlay = s.renderContributors.overlayFaceFor(hit.node());
    s.selection.pickedFace = pickedFaceOf(s, id, s.object(id), hit, overlay >= 0 ? overlay : hit.subelement());
    final focused = syncPartPick(s, id);
    if (focused || !samePickedFace(previous, s.selection.pickedFace)) s.selection.changed(s);
    return id;
  }

  public static function pickRayWithView(s:EditorScene, view:SceneView, ray:PerspectiveRay,
      edgeAngularTolerance:Float = 0.0):String {
    s.refreshPresentationIfStale();
    return idForHit(s, castPickRayWithView(s, view, ray, edgeAngularTolerance));
  }

  static function castPickRayWithView(s:EditorScene, view:SceneView, ray:PerspectiveRay,
      edgeAngularTolerance:Float):PickResult {
    if (edgeAngularTolerance > 0.0) {
      return s.presentation.spatial.pickRayWithViewEdges(view, {
        originX: ray.originX,
        originY: ray.originY,
        originZ: ray.originZ,
        directionX: ray.directionX,
        directionY: ray.directionY,
        directionZ: ray.directionZ
      }, edgeAngularTolerance);
    }
    return s.presentation.spatial.pickRayWithView(view, ray.originX, ray.originY, ray.originZ, ray.directionX,
      ray.directionY, ray.directionZ);
  }

  public static function selectAtXY(s:EditorScene, x:Float, y:Float):String {
    s.refreshPresentationIfStale();
    return selectHit(s, s.presentation.spatial.pickRay(x, y, 1000001.0, 0.0, 0.0, -1.0));
  }

  public static function selectAtRay(s:EditorScene, originX:Float, originY:Float, originZ:Float,
      directionX:Float, directionY:Float, directionZ:Float):String {
    s.refreshPresentationIfStale();
    return selectHit(s, s.presentation.spatial.pickRay(originX, originY, originZ, directionX, directionY, directionZ));
  }

  public static function showPartEdges(s:EditorScene, id:String, indices:Array<Int>):Void {
    s.select(id);
    final cad = SceneCadAdapter.of(s);
    CadSketchPicking.clearSelectedCadFace(cad);
    final snapshot = s.object(id)?.meshSnapshot;
    final mesh = snapshot == null ? null : s.generatedGeometry.get(snapshot);
    CadSketchPicking.setPartEdgesFromGeometry(cad, mesh, indices);
    s.selection.changed(s);
  }

  public static function selectHit(s:EditorScene, hit:PickResult, toggle:Bool = false):String {
    final prior = s.partEdgeIndices;
    final previousFace = s.selectedCadFaceIndex;
    final previousEdge = s.selectedCadEdgeIndex;
    final id = idForHit(s, hit);
    final cad = SceneCadAdapter.of(s);
    // A missed toggle must leave the current edge set intact.
    if ((cad.part?.pickingEdges == true || (toggle && prior.length > 0))
      && (id != s.selectedId || hit.subelement() < 0 || (hit.subelement() & 0x40000000) == 0)) {
      return s.selectedId;
    }
    // Keep a selected feature-tree row while picking a replacement face on the same part.
    if (id != s.selectedId || (cad.activeSketchEdit != null && s.selectedFeatureKey != null)) s.select(id);
    CadSketchPicking.clearSelectedCadFace(cad);
    final item = s.object(id);
    var subelement = hit.subelement();
    final sourceFace = s.renderContributors.overlayFaceFor(hit.node());
    if (sourceFace >= 0) subelement = sourceFace;
    if (item != null) s.renderContributors.notifyObjectPicked(s, id, subelement);
    if (item != null && (s.isCadKind(item.kind)
      || s.objectKinds.require(item.kind).hasGeneratedGeometry()) && (subelement & 0x40000000) != 0) {
      s.selection.selectedCadEdgeIndex = (subelement & 0x3fffffff) - 1;
      final snapshot = item.meshSnapshot;
      final project = cad.part;
      if (project != null && id == project.objectId && (!project.editingFeature || project.pickingReference
        || project.pickingEdges) && !project.rolledBack && snapshot != null) {
        final mesh = s.generatedGeometry.get(snapshot);
        final index = s.selectedCadEdgeIndex;
        final next = (toggle || project.pickingEdges) && !project.pickingReference ? prior.copy() : [];
        if (!next.remove(index)) next.push(index);
        CadSketchPicking.setPartEdgesFromGeometry(cad, mesh, next);
      }
    } else if (item != null && s.isCadKind(item.kind) && subelement >= 0) {
      CadSketchPicking.selectCadFaceHit(cad, id, hit.subelement(), hit.worldX() - item.x, hit.worldY() - item.y);
    }
    if (item != null && item.kind == "cad-preview" && subelement >= 0
      && (subelement & 0x40000000) == 0 && CadSketchPicking.hasSourcePreviewOccurrence(cad, id)) {
      s.selection.selectedCadFaceIndex = subelement;
    }
    final previousPicked = s.selection.pickedFace;
    s.selection.pickedFace = pickedFaceOf(s, id, item, hit, subelement);
    final focused = syncPartPick(s, id);
    if (focused || prior.length != s.partEdgeIndices.length || previousFace != s.selectedCadFaceIndex
      || previousEdge != s.selectedCadEdgeIndex
      || !samePickedFace(previousPicked, s.selection.pickedFace)) {
      s.selection.changed(s);
    }
    return id;
  }

  /**
   * The face a click landed on, for the status bar: the hit's face index (a CAD-document part's own index when it has
   * one) with the hit point in the part's frame and, for a CAD part, the face's persistent name. Null for a click on
   * nothing, an edge, or a stock mesh.
   */
  static function pickedFaceOf(s:EditorScene, id:String, item:Null<EditorSceneObject>, hit:PickResult,
      subelement:Int):Null<PickedFace> {
    if (item == null || id == "scene" || subelement < 0 || (subelement & 0x40000000) != 0
      || s.renderContributors.suppressesPickedFace(s, id)) {
      return null;
    }
    final index = s.isCadKind(item.kind) ? s.selectedCadFaceIndex : subelement;
    if (index < 0) return null;
    var point:Null<Array<Float>> = null;
    try {
      final node = s.info(id).worldTransform();
      point = SelectionReference.localPointMm([for (i in 0...16) node.element(i)], hit.worldX(), hit.worldY(),
        hit.worldZ());
    } catch (_:Exception) {
      // Leave the local hit point null when the node transform is unavailable.
    }
    final cad = SceneCadAdapter.existing(s);
    var name:Null<String> = cad == null ? null : CadSketchPicking.cadFaceName(cad, id, index);
    final project = cad?.part;
    if (project != null && id == project.objectId) name = project.faceName(index);
    return PickedFace(index, point, name);
  }

  static function syncPartPick(s:EditorScene, id:String):Bool {
    final project = SceneCadAdapter.existing(s)?.part;
    if (project == null) return false;
    return project.focusPickedFace(id == project.objectId ? (s.pickedFace?.index ?? -1) : -1);
  }

  static function samePickedFace(a:Null<PickedFace>, b:Null<PickedFace>):Bool return a?.same(b) ?? b == null;

  static function idForHit(s:EditorScene, hit:PickResult):String {
    var id = s.bridge.idForNode(hit.node());
    if (id == null) id = s.renderContributors.overlayObjectFor(hit.node());
    return id ?? "scene";
  }

  /** Orthographic world-space picking against the same published geometry. */
  public static function pick(s:EditorScene, x:Float, y:Float):String {
    s.refreshPresentationIfStale();
    final hit = s.presentation.spatial.pickRay(x, y, 1000001.0, 0.0, 0.0, -1.0);
    return idForHit(s, hit);
  }

  /** Pick the object and CAD face used by the viewport hover presentation. */
  public static function hoverHit(s:EditorScene, x:Float, y:Float):{id:String, faceIndex:Int} {
    return hoverHitRay(s, x, y, 1000001.0, 0.0, 0.0, -1.0);
  }

  /** Perspective variant of hoverHit, using the same presented geometry. */
  public static function hoverHitRay(s:EditorScene, originX:Float, originY:Float, originZ:Float,
      directionX:Float, directionY:Float, directionZ:Float):{
        id:String,
        faceIndex:Int
      } {
    s.refreshPresentationIfStale();
    return resolveHover(s, s.presentation.spatial.pickRay(originX, originY, originZ, directionX, directionY,
      directionZ));
  }

  /**
   * Hover hit against a presentation view. Use this while a simulation poses the scene: the plain
   * variant tests the authored placement, so the cursor would meet geometry that is no longer there.
   */
  public static function hoverHitRayWithView(s:EditorScene, view:SceneView,
      ray:PerspectiveRay):{
        id:String,
        faceIndex:Int
      } {
    s.refreshPresentationIfStale();
    return resolveHover(s, s.presentation.spatial.pickRayWithView(view, ray.originX, ray.originY, ray.originZ,
      ray.directionX, ray.directionY, ray.directionZ));
  }

  static function resolveHover(s:EditorScene, hit:PickResult):{id:String, faceIndex:Int} {
    final id = idForHit(s, hit);
    var faceIndex = -1;
    final item = s.object(id);
    final subelement = hit.subelement();
    if (item != null && s.isFaceHoverKind(item.kind) && (subelement & 0x40000000) == 0
      && subelement >= 0) {
      faceIndex = subelement;
      s.ensureFaceHoverPresentation(id, faceIndex);
    }
    return {id: id, faceIndex: faceIndex};
  }

  public static function pickRay(s:EditorScene, originX:Float, originY:Float, originZ:Float,
      directionX:Float, directionY:Float, directionZ:Float):String {
    s.refreshPresentationIfStale();
    final hit = s.presentation.spatial.pickRay(originX, originY, originZ, directionX, directionY, directionZ);
    return idForHit(s, hit);
  }
}
