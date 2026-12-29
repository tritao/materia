package materia.project.presentation;

import materia.assembly.AssemblyDefinitionCodec;
import materia.project.SceneArtifact.SceneArtifactData;
import std.bytes.Bytes;
import std.bytes.BytesBuffer;
import std.text.StringBuilder;

/** A producer and viewer share this fingerprint; presentation records are deliberately excluded. */
class PresentationGeometry {
  public static function fingerprint(artifact:SceneArtifactData):String {
    final bytes = BytesBuffer();
    function chunk(value:Bytes):Void {
      bytes.addInt32(value.length);
      bytes.add(value);
    }
    chunk(Bytes.ofString('${artifact.metresPerUnit}'));
    final definition = artifact.assemblyDefinition;
    chunk(Bytes.ofString(definition == null
      ? "" : materia.project.CanonicalJson.encodeText(AssemblyDefinitionCodec.encode(definition))));
    final parts = artifact.parts.copy();
    parts.sort((a, b) -> std.Comparison.compare(a.id, b.id));
    for (part in parts) {
      chunk(Bytes.ofString(part.id));
      chunk(part.vertices);
      chunk(part.indices);
    }
    final digest = std.crypto.Sha256.digest(bytes.getBytes());
    final hex = StringBuilder();
    for (index in 0...digest.length) hex.append(std.text.Format.hex(digest.get(index), 2));
    return hex.toString();
  }
}
