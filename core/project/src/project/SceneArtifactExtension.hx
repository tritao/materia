package materia.project;

import materia.project.SceneArtifact.SceneArtifactData;
import std.bytes.Bytes;

/**
 * One vertical-owned record carried by a scene artifact, a mission step or a press binding. The project core stores the
 * payload without reading it; the package that owns `id` encodes, decodes and validates it.
 */
@:wire typedef SceneArtifactExtension = {
  @:id(1) var id:String;
  @:id(2) var payload:Bytes;
}

/**
 * An extension owner's check of the records it owns, given an artifact whose header the project core has already
 * validated. It does nothing for an artifact without its records and throws for an invalid one. The artifact codec runs
 * none of these: whoever loads an artifact passes the validators of the owners it serves.
 */
typedef SceneArtifactExtensionValidator = (artifact:SceneArtifactData) -> Void;

/** Identity rules and lookup shared by every extension owner. */
class SceneArtifactExtensions {
  public static function find(extensions:Null<Array<SceneArtifactExtension>>, id:String):Null<Bytes> {
    if (extensions == null) return null;
    for (entry in extensions) {
      if (entry.id == id) return entry.payload;
    }
    return null;
  }

  public static function validateWith(artifact:SceneArtifactData,
      validators:Null<Array<SceneArtifactExtensionValidator>>):Void {
    if (validators == null) return;
    for (validator in validators) validator(artifact);
  }

  public static function validate(extensions:Null<Array<SceneArtifactExtension>>, owner:String):Void {
    if (extensions == null) return;
    final seen = Map<String, Bool>();
    for (entry in extensions) {
      if (entry == null || entry.id == null || entry.id == "" || seen.exists(entry.id) || entry.payload == null)
        throw '$owner has a missing or repeated extension';
      seen.set(entry.id, true);
    }
  }
}
