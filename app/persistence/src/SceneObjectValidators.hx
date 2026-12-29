package app.persistence;

import materia.cad.scene.SketchDraftCodec;
import materia.project.scene.SceneObjectValidator;
import std.collections.ReadonlyArray;
import std.json.Json;
import std.json.JsonField;
import std.json.JsonObject;
import std.json.JsonValue;

/**
 * Built-in `SceneObjectValidator` set used by `SceneCodec` when callers do not supply custom validators.
 * Mirrors `app.headless.SceneArtifactValidators`: each vertical/object family owns its own decode,
 * foreign-object guard, and encode hooks rather than branching inside `SceneCodec`.
 */
class SceneObjectValidators {
  public static inline final RECTANGLE_KIND:String = "rectangle";
  public static inline final STOCK_SIMULATION_KIND:String = "stock-simulation";
  public static inline final STOCK_SOURCE_EXTENSION_KEY:String = "materia.stock.source";
  public static inline final HUMAN_WORKER_KIND:String = "human-worker";
  public static inline final HUMAN_WORKER_EXTENSION_KEY:String = "materia.human.worker";
  public static inline final CAD_PREVIEW_KIND:String = "cad-preview";
  public static inline final EXTRUSION_LIBRARY_KIND:String = "cad-extrusion-library";

  static inline final SKETCH_DRAFT_COUNT_KEY:String = "cad.sketchDraft";
  static inline final MAX_CAD_GRAPH_BYTES:Int = 10000000;
  static inline final MAX_SKETCH_DRAFT_BYTES:Int = 10000000;
  static inline final MAX_MESH_SNAPSHOT_BYTES:Int = 50000000;

  /** The built-in scene object validators in default registration order. */
  public static function defaults():Array<SceneObjectValidator> return [
    rectangle(),
    cadParts(),
    cadPreview(),
    cadExtrusionLibrary(),
    stockSimulation(),
    humanWorker()
  ];

  /** The built-in validators followed by any additional domain/plugin validators. */
  public static function withExtra(extra:ReadonlyArray<SceneObjectValidator>):Array<SceneObjectValidator> {
    final result = defaults();
    for (validator in extra) result.push(validator);
    return result;
  }

  /** Core editor primitive rectangle. */
  public static function rectangle():SceneObjectValidator return {kinds: [RECTANGLE_KIND]};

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

  /** Stock simulation object, including legacy `"job_path"` migration into `extensions["materia.stock.source"]`. */
  public static function stockSimulation():SceneObjectValidator return {kinds: [STOCK_SIMULATION_KIND],
    decode: (raw, record, _context) -> {
      final legacyJobPath = SceneCodec.optionalText(raw, "job_path");
      if (legacyJobPath != null) {
        if (legacyJobPath.trim() == "" || SceneCodec.containsNul(legacyJobPath)) {
          throw "Invalid stock simulation job path";
        }
        if (record.extension(STOCK_SOURCE_EXTENSION_KEY) == null) {
          record.setExtension(STOCK_SOURCE_EXTENSION_KEY, legacyJobPath);
        }
      }
      final stockSource = record.extension(STOCK_SOURCE_EXTENSION_KEY);
      if (stockSource != null && stockSource.trim() == "") {
        throw "Invalid stock simulation source";
      }
    },
      rejectForeign: (raw, record, _context) -> {
    final legacyJobPath = SceneCodec.optionalText(raw, "job_path");
    if (legacyJobPath != null) {
      throw "Invalid stock simulation job path";
    }
    if (record.extension(STOCK_SOURCE_EXTENSION_KEY) != null) {
      throw "Invalid stock simulation source";
    }
  }
  };

  /** Authored human worker object: migrates legacy `"worker"` JSON into `extensions["materia.human.worker"]`, validates payload, and normalizes floor/yaw/physics constraints. */
  public static function humanWorker():SceneObjectValidator return {kinds: [HUMAN_WORKER_KIND],
    decode: (raw, record, _context) -> {
      final legacyField = raw.field("worker");
      if (legacyField != null && !legacyField.match(JsonValue.Null)) {
        final encodedLegacy = encodeValidatedWorker(legacyField.asObject());
        if (record.extension(HUMAN_WORKER_EXTENSION_KEY) == null) {
          record.setExtension(HUMAN_WORKER_EXTENSION_KEY, encodedLegacy);
        }
      }
      final workerExt = record.extension(HUMAN_WORKER_EXTENSION_KEY);
      if (workerExt == null) throw "Missing scene field: worker";
      final parsed = switch Json.parse(workerExt) {
        case Ok(value): value;
        case Err(error): throw 'Invalid worker data JSON: $error';
      };
      encodeValidatedWorker(parsed.asObject());
      record.z = 0.0;
      record.collisionEnabled = false;
      record.dynamicBody = false;
      record.rotation = workerYawRotation(record.rotation);
    },
      rejectForeign: (raw, record, _context) -> {
    final workerField = raw.field("worker");
    if ((workerField != null && !workerField.match(JsonValue.Null))
      || record.extension(HUMAN_WORKER_EXTENSION_KEY) != null) {
      throw "Worker data belongs only to human-worker objects";
    }
  }
  };

  static function encodeValidatedWorker(source:Null<JsonObject>):String {
    if (source == null) throw "Worker data must be an object";
    final zonesRaw = SceneCodec.field(source, "zones").asList();
    if (zonesRaw == null) throw "Worker zones must be an array";
    final zones:Array<JsonValue> = [];
    for (zoneValue in zonesRaw) {
      final zone = zoneValue.asText();
      if (zone == null || zone == "") throw "Worker zone needs an object ID";
      zones.push(JsonValue.Text(zone));
    }
    return Json.print(JsonValue.Object(JsonObject.of([
      JsonField("asset", JsonValue.Text(SceneCodec.stringField(source, "asset"))),
      JsonField("job", JsonValue.Text(SceneCodec.stringField(source, "job"))),
      JsonField("zones", JsonValue.List(zones))
    ])));
  }

  static function workerYawRotation(rotation:Null<Array<Float>>):Null<Array<Float>> {
    if (rotation == null) return null;
    final yaw = Math.atan2(2 * (rotation[3] * rotation[2] + rotation[0] * rotation[1]),
      1 - 2 * (rotation[1] * rotation[1] + rotation[2] * rotation[2]));
    return [0.0, 0.0, Math.sin(yaw * 0.5), Math.cos(yaw * 0.5)];
  }
}
