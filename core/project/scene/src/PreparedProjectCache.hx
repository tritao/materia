package materia.project.scene;

import std.bytes.Bytes;
import std.crypto.Sha256;
import std.text.StringBuilder;
/** Disposable derived data. Never stores native handles or replaces the source artifact. */
class PreparedProjectCache {
  static inline final VERSION:String = "materia-prepared-scene/2:centered:float32:hull-thickness=0.0005m";
  final context:Null<PreparedSceneCaches.PreparedSceneCacheContext>;
  final key:String;

  public function new(artifactHash:String, ?context:PreparedSceneCaches.PreparedSceneCacheContext) {
    this.context = context;
    key = context
      == null ? "" : hex(Sha256.digest(Bytes.ofString(VERSION + ":" + context.buildIdentity + ":" + artifactHash)));
  }

  public function read(parts:Array<materia.project.SceneArtifact.SceneArtifactPart>):Null<Array<PreparedProjectPart>> {
    if (context == null) return null;
    try {
      final bytes = context.store.read(key);
      if (bytes == null) return null;
      return PreparedSceneCodec.decode(bytes, parts);
    } catch (error:Exception) {
      println("Materia project: rebuilding prepared cache: " + '$error');
      // Corruption is a cache miss; a successful preparation atomically replaces it.
      return null;
    }
  }

  public function write(parts:Array<PreparedProjectPart>):Void {
    if (context == null) return;
    try {
      context.store.write(key, PreparedSceneCodec.encode(parts));
    } catch (error:Exception) {
      println("Materia project: could not write prepared cache: " + error.message);
    }
  }

  public static function hex(bytes:Bytes):String {
    final digits = "0123456789abcdef".utf8Bytes();
    final result = StringBuilder();
    for (i in 0...bytes.length) {
      final value = bytes.get(i);
      result.appendChar(digits.get(value >>> 4));
      result.appendChar(digits.get(value & 15));
    }
    return result.toString();
  }
}
