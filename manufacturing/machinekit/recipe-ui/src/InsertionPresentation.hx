package machinekit.recipe.ui;

import machinekit.assembly.InterferenceCheck.InterferenceReport;
import machinekit.recipe.ui.RecipeHostSurface.RecipeSceneSurface;
import nativekit.scene.Geometry;
import nativekit.scene.Material;
import nativekit.scene.MaterialData;
import nativekit.scene.NodeId;
import nativekit.scene.SceneView;

/** Display-only translucent solid of a pending linked part. It adds no object, mass or pick target. */
class InsertionPresentation {
  /** Hidden in the scene and shown only by `apply`. */
  public private(set) var node:Null<NodeId> = null;

  var shown:Null<PartInsertion> = null;
  var geometry:Null<Geometry> = null;
  var material:Null<Material> = null;
  public function new() {}

  /** Match the scene resources to `draft`. Pose changes of the same draft need no scene edit. */
  public function prepare(owner:RecipeSceneSurface, draft:Null<PartInsertion>):Void {
    if (draft == shown) return;
    var changed = release(owner);
    if (draft != null) {
      try create(owner, draft) catch (error:Exception) {
        // The old node is already gone, so it must not stay in the published snapshot.
        if (changed) owner.publishDisplayNodes();
        throw error;
      }
      changed = true;
    }
    if (changed) owner.publishDisplayNodes();
  }

  /** Show the prepared node at the draft's current pose in this view only. */
  public function apply(view:SceneView, draft:PartInsertion):Void {
    final current = node;
    if (current == null || draft != shown) return;
    view.setPose(current, draft.transform());
    view.setVisibility(current, true);
  }

  /**
   * Tint both sides of every interfering pair red in this view only. Call on a view fresh from `configureRenderView`,
   * which clears earlier tints. A colliding ghost stays translucent.
   */
  public function highlight(owner:RecipeSceneSurface, view:SceneView, report:InterferenceReport,
      draft:Null<PartInsertion>):Void {
    final paths = Map<String, Bool>();
    for (pair in report.interfering) {
      paths.set(pair.a, true);
      paths.set(pair.b, true);
    }
    final tint = owner.collidingMaterial();
    // Selection tints would mask the diagnostic on the part being dragged.
    for (path in paths.keys()) {
      if (draft != null && path == draft.id) {
        final ghost = node;
        if (draft == shown && ghost != null) view.setDiagnosticTint(ghost, tint);
        continue;
      }
      final id = RecipeScene.objectId(path);
      if (id == owner.selectedId) view.clearSelectionOverrides();
      final shape = owner.objectNode(id);
      if (shape == null) continue;
      view.setDiagnosticTint(shape, tint);
      for (part in owner.runtimeNodesForSource(id)) view.setDiagnosticTint(part, tint);
    }
  }

  /** For scene disposal: release without publishing. */
  public function dispose(owner:RecipeSceneSurface):Void {
    release(owner);
  }

  function create(owner:RecipeSceneSurface, draft:PartInsertion):Void {
    final scene = owner.runtimeContentScene();
    final nextGeometry = scene.createGeometry();
    var nextMaterial:Null<Material> = null;
    try {
      scene.setGeometryData(nextGeometry, draft.geometry);
      final made = scene.createMaterial();
      nextMaterial = made;
      scene.setMaterialData(made,
        MaterialData.opaque(1.0, 0.55, 0.12).setOpacity(0.45).setOpaque(false).setRoughness(0.6));
      final edit = scene.beginTransaction();
      defer edit.dispose();
      final created = edit.createNode();
      edit.setName(created, "Insertion preview " + draft.label);
      edit.setVisibility(created, false);
      edit.setGeometry(created, nextGeometry);
      edit.setMaterial(created, made);
      edit.setTransform(created, draft.transform());
      edit.commit();
      node = created;
      geometry = nextGeometry;
      material = made;
      shown = draft;
    } catch (error:Exception) {
      nextMaterial?.dispose();
      nextGeometry.dispose();
      throw error;
    }
  }

  /** Returns whether a node was destroyed. */
  function release(owner:RecipeSceneSurface):Bool {
    final current = node;
    if (current == null) return false;
    final edit = owner.runtimeContentScene().beginTransaction();
    defer edit.dispose();
    edit.destroyNode(current);
    edit.commit();
    node = null;
    shown = null;
    geometry?.dispose();
    geometry = null;
    material?.dispose();
    material = null;
    return true;
  }
}
