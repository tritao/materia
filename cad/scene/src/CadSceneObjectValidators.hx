package materia.cad.scene;

import materia.project.scene.SceneObjectValidator;

/**
 * Persistence validators for CAD scene object kinds (`cad-part`, `cad-plate`, `cad-bracket`,
 * `cad-step`, `cad-preview`, and `cad-extrusion-library`), including active sketch-draft ownership.
 */
class CadSceneObjectValidators {
  public static inline final CAD_PREVIEW_KIND:String = "cad-preview";
  public static inline final EXTRUSION_LIBRARY_KIND:String = "cad-extrusion-library";

  static inline final SKETCH_DRAFT_COUNT_KEY:String = "cad.sketchDraft";
  static inline final MAX_CAD_GRAPH_BYTES:Int = 10000000;
  static inline final MAX_SKETCH_DRAFT_BYTES:Int = 10000000;
  static inline final MAX_MESH_SNAPSHOT_BYTES:Int = 50000000;

  /** All CAD scene object validators in default registration order. */
  public static function all():Array<SceneObjectValidator> return [
    cadParts(),
    cadPreview(),
    cadExtrusionLibrary()
  ];

  /** Parametric CAD part kinds and active sketch draft validation. */
  public static function cadParts():SceneObjectValidator return {kinds: [
    "cad-plate",
    "cad-bracket",
    "cad-step",
    "cad-part"
  ],
    decode: (_raw, record, context) -> {
      final cadGraph = record.cadGraph;
      if (cadGraph != null && cadGraph.byteLength() > MAX_CAD_GRAPH_BYTES) {
        throw "CAD feature graph is too large";
      }
      final sketchDraft = record.sketchDraft;
      if (sketchDraft != null) {
        if (context.increment(SKETCH_DRAFT_COUNT_KEY) > 1) {
          throw "Scene documents can contain only one active sketch draft";
        }
        if (sketchDraft.byteLength() > MAX_SKETCH_DRAFT_BYTES) {
          throw "Invalid sketch draft owner";
        }
        final draft = SketchDraftCodec.decode(sketchDraft);
        if (draft.featureIndex < 0 && record.type != "cad-part") {
          throw "new sketch drafts require a generic CAD part";
        }
      }
    },
      rejectForeign: (_raw, record, context) -> {
    if (record.sketchDraft != null) {
      if (context.increment(SKETCH_DRAFT_COUNT_KEY) > 1) {
        throw "Scene documents can contain only one active sketch draft";
      }
      throw "Invalid sketch draft owner";
    }
  }
  };

  /** Mesh-snapshot CAD preview object. */
  public static function cadPreview():SceneObjectValidator return {kinds: [CAD_PREVIEW_KIND],
    decode: (_raw, record, _context) -> {
      final meshSnapshot = record.meshSnapshot;
      if (meshSnapshot == null || meshSnapshot.byteLength() > MAX_MESH_SNAPSHOT_BYTES) {
        throw "CAD preview object requires a bounded mesh snapshot";
      }
    },
      rejectForeign: (_raw, record, _context) -> {
    if (record.meshSnapshot != null) {
      throw "Mesh snapshots are only valid on CAD preview objects";
    }
  }
  };

  /** Extrusion library recipe object. */
  public static function cadExtrusionLibrary():SceneObjectValidator return {kinds: [EXTRUSION_LIBRARY_KIND],
    decode: (_raw, record, _context) -> {
      final cadGraph = record.cadGraph;
      if (cadGraph == null) {
        throw "Library part requires a recipe graph";
      }
      if (cadGraph.byteLength() > MAX_CAD_GRAPH_BYTES) {
        throw "CAD feature graph is too large";
      }
    }
  };
}
