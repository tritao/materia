import materia.project.SceneArtifact;
import std.crypto.Sha256;

/** Exercise cache integrity and code invalidation with real resolved scene data. */
class TendingReachSetupChecks {
  static var assertions = 0;
  static function require(value:Bool, message:String):Void {
    assertions++;
    if (!value) throw message;
  }
  static function digest(bytes:std.bytes.Bytes):String return std.encoding.Base64.encode(Sha256.digest(bytes));

  public static function run():Void {
    final inputs = TendingReachInputs(null);
    require(TendingReachLayout.fingerprint(TendingCyclePlan.bearingBlocks(),
      inputs) == TendingReachLayout.decode(TendingReachCertificate.JSON).fingerprint,
      "direct scenes preserve the exact original fingerprint");
    final physical = materia.cadbridge.AssemblyPhysicalPartView.fromSceneArtifact(inputs.millScene);
    require(physical.parts.length == inputs.millScene.parts.length,
      "direct preview data resolves material properties without decoding");
    final root = "manufacturing/machine/tests/machine-tending/build/setup-check-"
      + '${Math.random()}'.removePrefix("0.");
    final path = root + "/nested/mill.scene";
    final code = root + "/code";
    var builds = 0;
    function build():materia.project.SceneArtifact.SceneArtifactData {
      builds++;
      return inputs.millScene;
    }
    final cold = @:privateAccess TendingGeometryCache.artifact(path, build);
    require(builds == 1 && std.fs.Files.metadata(path).isOk(), "cold artifact is built and stored");
    final warm = @:privateAccess TendingGeometryCache.artifact(path, build);
    require(builds == 1 && digest(cold.bytes) == digest(warm.bytes),
      "warm artifact skips construction and preserves exact bytes");
    require(digest(SceneArtifact.encode(warm.data)) == digest(cold.bytes),
      "cached decode preserves the canonical artifact");
    std.fs.Files.writeText(path, "truncated").unwrap();
    var repaired = @:privateAccess TendingGeometryCache.artifact(path, build);
    require(builds == 2 && digest(repaired.bytes) == digest(cold.bytes), "truncated cache rebuilds from source");
    final corrupt = std.fs.Files.read(path).unwrap();
    corrupt.set(40, corrupt.get(40) ^ 1);
    std.fs.Files.write(path, corrupt).unwrap();
    repaired = @:privateAccess TendingGeometryCache.artifact(path, build);
    require(builds == 3 && digest(repaired.bytes) == digest(cold.bytes),
      "same-length corrupted cache rebuilds from source");
    final bypass = @:privateAccess TendingGeometryCache.artifact(null, build);
    require(builds == 4 && digest(bypass.bytes) == digest(cold.bytes), "disabled cache builds directly");
    std.fs.Files.writeText(code, "aaaa").unwrap();
    final first = @:privateAccess TendingGeometryCache.contentKey([code]);
    require(first == (@:privateAccess TendingGeometryCache.contentKey([code])),
      "unchanged code keeps its cache identity");
    std.fs.Files.writeText(code, "bbbb").unwrap();
    require(first != (@:privateAccess TendingGeometryCache.contentKey([code])),
      "same-length code changes invalidate the cache");
    final unavailable = @:privateAccess TendingGeometryCache.artifact(code + "/mill.scene", build);
    require(builds == 5 && digest(unavailable.bytes) == digest(cold.bytes)
      && std.fs.Files.readText(code).unwrap() == "bbbb",
      "unwritable cache storage falls back without damaging the blocking file");
    std.fs.Files.delete(path).unwrap();
    std.fs.Files.delete(code).unwrap();
    std.fs.Files.delete(root + "/nested").unwrap();
    std.fs.Files.delete(root).unwrap();
    println('Tending setup checks passed ($assertions assertions)');
  }
}
