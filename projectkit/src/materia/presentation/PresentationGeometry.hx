package materia.presentation;


import materia.assembly.AssemblyDefinitionCodec;
import materia.project.SceneArtifact.SceneArtifactData;
import std.bytes.Bytes;
import std.bytes.BytesBuffer;
import std.text.StringBuilder;

/** A producer and viewer share this fingerprint; presentation records are deliberately excluded. */
class PresentationGeometry {
  public static function fingerprint(artifact:SceneArtifactData):String {
    var bytes = new BytesBuffer();
    function chunk(value:Bytes):Void {
      bytes.addInt32(value.length);
      bytes.add(value);
    }
    chunk(Bytes.ofString(Std.string(artifact.metresPerUnit)));
    var definition = artifact.assemblyDefinition;
    chunk(Bytes.ofString(definition == null
      ? "" : materia.project.CanonicalJson.encode(haxe.Json.parse(AssemblyDefinitionCodec.encode(definition)))));
    var parts = artifact.parts.copy();
    parts.sort((a, b) -> Reflect.compare(a.id, b.id));
    for (part in parts) {
      chunk(Bytes.ofString(part.id));
      chunk(part.vertices);
      chunk(part.indices);
    }
    var digest = std.crypto.Sha256.digest(bytes.getBytes()), hex = new StringBuilder();
    for (index in 0...digest.length) hex.append(StringTools.hex(digest.get(index), 2).toLowerCase());
    return hex.toString();
  }
}
