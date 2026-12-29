package materia.sim.blueprint.ui;

import app.core.ui.SceneSurface;
import materia.project.scene.SceneObjectData;
import materia.sim.blueprint.BlueprintSimulationBridge;
import nativekit.scene.GeometryData;

/** Projects compiled ADR-006 `BlueprintAssemblySession` occurrences into live `EditorScene` meshes. */
class BlueprintScene {
  public static inline final OBJECT_PREFIX = "blueprint:";
  public static inline final VARIANT_PREFIX = "blueprint-variant:";
  public static inline final UNRESOLVED_PREFIX = "blueprint-unresolved:";
  /** Diagnostic highlight kind that `ScenePresentation` draws with the translucent view material. */
  static inline final GHOST = "ghost";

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

  /** Show what the session highlights now: ghosts around a part edited in context, or else integrity findings. */
  public static function applySessionHighlights(scene:SceneSurface, session:BlueprintAssemblySession):Void {
    final edited = session.inContextEdit.occurrenceId;
    if (edited != null) applyInContextGhostHighlights(scene, session, edited);
    else applyIntegrityHighlights(scene, session.integrityOverlay);
  }

  /** Draw every resolved occurrence but `activeOccurrenceId` as a translucent ghost. */
  public static function applyInContextGhostHighlights(scene:SceneSurface, session:BlueprintAssemblySession,
      activeOccurrenceId:String):Void {
    final ghosts = [
      for (occ in session.evaluated()?.resolved ?? []) if (occ.id != activeOccurrenceId) objectId(occ.id) => GHOST
    ];
    scene.setDiagnosticHighlights(ghosts);
    scene.highlightObjects(null);
  }

  /** Remove the ghosts, bringing back integrity highlights when they are enabled. */
  public static function clearInContextGhostHighlights(scene:SceneSurface, session:BlueprintAssemblySession):Void
    applyIntegrityHighlights(scene, session.integrityOverlay);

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
