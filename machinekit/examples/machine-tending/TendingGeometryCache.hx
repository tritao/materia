import materia.project.SceneArtifact;
import materia.project.SceneArtifact.SceneArtifactData;
import std.bytes.Bytes;
import std.crypto.Sha256;

/** Cache only the fixed, source-generated reference scenes, never custom cells or collision answers.
 * Keys include the actual bytecode, executable and every mapped native library's contents.
 * A new process recomputes this identity; missing platform support disables caching.
 */
class TendingGeometryCache {
  final directory:Null<String>;
  public function new(enabled:Bool) {
    if (enabled) {
      println("Reach geometry: checking loaded-code cache identity");
      directory = runtimeDirectory();
    } else directory = null;
  }

  static function runtimeDirectory():Null<String> {
    if (std.process.Environment.operatingSystem() != Linux
      || std.process.Environment.arguments().indexOf("--no-geometry-cache") >= 0) return null;
    try {
      var program = std.process.Environment.programPath().toString();
      if (!program.endsWith(".hl") || !std.fs.Files.metadata(program).isOk()) throw 'No stable bytecode file: $program';
      var canonicalProgram = switch std.fs.Files.canonical(program) {
        case Ok(p): p.toString();
        case Err(e): throw 'Cannot canonicalize bytecode file "$program": $e';
      };
      var canonicalExec = switch std.fs.Files.canonical(std.process.Environment.executablePath().toString()) {
        case Ok(p): p.toString();
        case Err(e): throw 'Cannot canonicalize executable path: $e';
      };
      var paths = [canonicalProgram, canonicalExec];
      // Some supported runtimes treat procfs's reported zero size as an empty
      // file. Resolve "self" in this process before the streaming reader starts.
      var mapsPath = switch std.fs.Files.canonical("/proc/self/maps") {
        case Ok(p): p.toString();
        case Err(e): throw 'Cannot resolve /proc/self/maps: $e';
      };
      if (mapsPath.indexOf("/proc/self/") >= 0) throw "Cannot resolve process identity";
      var reader = switch new std.process.Command("cat").arg(mapsPath).output() {
        case Ok(o): o;
        case Err(e): throw 'Cannot read loaded native libraries: $e';
      };
      if (!reader.succeeded()) throw "Cannot read loaded native libraries";
      var maps = reader.stdoutText();
      for (line in maps.split("\n")) {
        var start = line.indexOf("/");
        if (start < 0) continue;
        var path = line.substr(start);
        if (path.indexOf(".so") < 0 && path.indexOf(".hdll") < 0 && line.indexOf(" r-x") < 0) continue;
        if (!std.fs.Files.metadata(path).isOk()) throw 'Mapped library is unavailable: $path';
        if (paths.indexOf(path) < 0) paths.push(path);
      }
      if (paths.length <= 2) throw "Cannot discover loaded native libraries";
      paths.sort((a, b) -> a < b ? -1 : a > b ? 1 : 0);
      // Native hashing avoids copying hundreds of megabytes through the VM.
      var key = contentKey(paths);
      var root = std.process.Environment.variable("XDG_CACHE_HOME");
      if (root == null || root.length == 0) {
        var home = std.process.Environment.variable("HOME");
        if (home == null || home.length == 0) return null;
        root = home + "/.cache";
      }
      return root + "/materia/tending-geometry-v1/" + key;
    } catch (error:Exception) {
      println('Reach geometry: disk cache unavailable ($error)');
      return null;
    }
  }

  static function contentKey(paths:Array<String>):String {
    var hash = new std.process.Command("sha256sum").args(paths).output().unwrap();
    var identity = hash.stdoutText();
    if (!hash.succeeded() || identity.split("\n").length != paths.length + 1) throw "Cannot hash loaded code";
    return Sha256.digest(std.bytes.Bytes.ofString(identity)).toHex();
  }

  static function ensureDirectory(path:String):Void {
    if (std.fs.Files.metadata(path).isOk()) return;
    var parent = ({var _p = std.fs.Path.of(path).parent();
    _p == null ? "" : _p.toString();
    });
    if (parent.length > 0 && parent != path) ensureDirectory(parent);
    std.fs.Files.createDirectory(path).unwrap();
    if (!std.fs.Files.metadata(path).isOk()) throw "Cannot create geometry cache directory";
  }

  public function scene(name:String, build:Void->SceneArtifactData):{data:SceneArtifactData, bytes:Bytes} {
    var path = directory == null ? null : directory + "/" + name + ".scene";
    return artifact(path, build);
  }

  static function artifact(path:Null<String>,
      build:Void->SceneArtifactData):{data:SceneArtifactData, bytes:Bytes} {
    if (path != null && std.fs.Files.metadata(path).isOk()) {
      try {
        var packed = switch std.fs.Files.read(path) {
          case Ok(bytes): bytes;
          case Err(e): throw 'Cannot read cached scene: $e';
        };
        if (packed.length < 32 || packed.length > SceneArtifact.MAX_BYTES + 32) throw "Invalid cached scene length";
        var bytes = packed.sub(32, packed.length - 32), digest = Sha256.digest(bytes);
        for (i in 0...32) if (packed.get(i) != digest.get(i)) throw "Cached scene digest mismatch";
        var data = SceneArtifact.decode(bytes);
        println('Reach geometry: reused ${std.fs.Path.of(path).name()}');
        return {data: data, bytes: bytes};
      } catch (_:Exception) {
        // Corrupt/truncated cache entries are disposable; regenerate from source.
      }
    }
    var data = build(), bytes = SceneArtifact.encode(data);
    if (path != null) {
      try {
        ensureDirectory(({var _p = std.fs.Path.of(path).parent();
        _p == null ? "" : _p.toString();
        }));
        var packed = Bytes.alloc(32 + bytes.length), digest = Sha256.digest(bytes);
        packed.blit(0, digest, 0, 32);
        packed.blit(32, bytes, 0, bytes.length);
        // A partially written entry is detected by its digest by any other reader.
        switch std.fs.Files.write(path, packed) {
          case Ok(_):
          case Err(_):
            // Read-only/full cache storage must not prevent validation.
        }
      } catch (_:Exception) {
        // Read-only/full cache storage must not prevent validation.
      }
    }
    return {data: data, bytes: bytes};
  }
}
