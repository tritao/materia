package materia.project.scene;

import std.collections.ReadonlyArray;
import std.json.JsonField;
import std.json.JsonObject;

/**
 * Per-document decode state shared across `SceneObjectValidator` hooks while decoding one scene file.
 * Lets validators enforce cross-object invariants (such as at most one active sketch draft per scene)
 * without mutable static state.
 */
class SceneDecodeContext {
  final counts:Map<String, Int> = Map();

  public function new() {}

  /** Increments and returns the count recorded under `key` for the current document decode. */
  public function increment(key:String):Int {
    final next = (counts.get(key) ?? 0) + 1;
    counts.set(key, next);
    return next;
  }

  /** Returns the current count recorded under `key` for the current document decode. */
  public function count(key:String):Int return counts.get(key) ?? 0;
}

/**
 * Pluggable persistence contract for one or more scene object kinds (`SceneObjectData.type`).
 *
 * Mirrors `SceneArtifactExtensionValidator`: `SceneCodec` owns core scene structure and delegates
 * kind-specific JSON decoding, normalization, foreign-object guards, and encoding to the registered
 * validators instead of hardcoding a vertical switchboard.
 */
typedef SceneObjectValidator = {
  /** Scene object `type` strings owned by this validator (e.g. `["stock-simulation"]`). */
  kinds:ReadonlyArray<String>,

  /**
   * Optional hook run during `SceneCodec.decode` for objects whose `type` is in `kinds`, after core
   * fields are populated on `record`. May parse legacy/kind-specific fields from `raw`, normalize
   * fields on `record`, and throw on invalid payloads.
   */
  ?decode:(raw:JsonObject, record:SceneObjectData, context:SceneDecodeContext) -> Void,

  /**
   * Optional guard run during `SceneCodec.decode` for objects whose `type` is NOT in `kinds`.
   * Lets a domain reject its exclusive fields or extensions when attached to foreign object kinds.
   */
  ?rejectForeign:(raw:JsonObject, record:SceneObjectData, context:SceneDecodeContext) -> Void,

  /**
   * Optional hook run during `SceneCodec.encodeObject` for objects whose `type` is in `kinds` to
   * append kind-specific top-level JSON fields onto `fields`.
   */
  ?encode:(record:SceneObjectData, fields:Array<JsonField>) -> Void
}
