package simkit.blueprint.ui;

import app.core.ui.SceneSurface;
import nativekit.scene.GeometryData;
import projectkit.scene.SceneObjectData;
import simkit.blueprint.BlueprintSimulationBridge;

/** Projects compiled ADR-006 `BlueprintAssemblySession` occurrences into live `EditorScene` meshes. */
class BlueprintScene {
  public static inline final OBJECT_PREFIX = "blueprint:";
  public static inline final VARIANT_PREFIX = "blueprint-variant:";
  public static inline final UNRESOLVED_PREFIX = "blueprint-unresolved:";

  public static function objectId(occurrenceId:String):String return OBJECT_PREFIX + occurrenceId;
  public static function variantKey(variantId:String):String return VARIANT_PREFIX + variantId;
  public static function unresolvedKey(occurrenceId:String):String return UNRESOLVED_PREFIX + occurrenceId;

  /** Map a scene/tree selection key or raw occurrence/variant ID to an inspectable blueprint target ID. */
  public static function targetId(session:BlueprintAssemblySession, selected:Null<String>):Null<String> {
    if (selected == null || selected == "" || selected == "scene") return null;
    final candidate = if (selected.startsWith(OBJECT_PREFIX)) selected.removePrefix(OBJECT_PREFIX)
      else if (selected.startsWith(VARIANT_PREFIX)) selected.removePrefix(VARIANT_PREFIX)
      else if (selected.startsWith(UNRESOLVED_PREFIX)) selected.removePrefix(UNRESOLVED_PREFIX)
      else selected;
    if (session.occurrence(candidate) != null || session.unresolvedOccurrence(candidate) != null
      || session.variant(candidate) != null) {
      return candidate;
    }
    return null;
  }

  /**
   * Build `SceneObjectData` records and local-frame tessellated `GeometryData` meshes for every compiled
   * occurrence, positioned and oriented by each occurrence's `BlueprintPose`.
   */
  public static function prepare(session:BlueprintAssemblySession, generation:Int):{
    records:Array<SceneObjectData>,
    meshes:Map<String, GeometryData>
  } {
    final prepared = BlueprintSimulationBridge.prepare(session, generation);
    return {records: prepared.records, meshes: prepared.meshes};
  }

  /**
   * Synchronize `BlueprintIntegrityOverlay` clash (red) and floating-mate (amber) tint & outline
   * states onto `scene`, clearing all highlights cleanly when the overlay is inactive or clean.
   */
  public static function applyIntegrityHighlights(scene:SceneSurface, overlay:BlueprintIntegrityOverlay):Void {
    if (!overlay.enabled || !overlay.active) {
      clearIntegrityHighlights(scene);
      return;
    }
    final sceneIds = overlay.highlightedSceneIds();
    scene.setDiagnosticHighlights(overlay.diagnosticHighlightMap());
    scene.highlightObjects(sceneIds.length == 0 ? null : sceneIds);
  }

  /** Clear all integrity diagnostic tints and outline emphasis from `scene`. */
  public static function clearIntegrityHighlights(scene:SceneSurface):Void {
    if (scene.diagnosticHighlights != null) scene.setDiagnosticHighlights(null);
    if (scene.highlightedObjects != null) scene.highlightObjects(null);
  }
}
