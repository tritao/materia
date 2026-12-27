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
    } else {
      directory = null;
    }
  }

  static function runtimeDirectory():Null<String> {
    if (std.process.Environment.operatingSystem() != Linux
      || std.process.Environment.arguments().contains("--no-geometry-cache")) {
      return null;
    }
    try {
      final program = std.process.Environment.programPath().toString();
      if (!program.endsWith(".hl") || !std.fs.Files.metadata(program).isOk()) throw 'No stable bytecode file: $program';
      final canonicalProgram = switch std.fs.Files.canonical(program) {
        case Ok(p): p.toString();
        case Err(e): throw 'Cannot canonicalize bytecode file "$program": $e';
      };
      final canonicalExec = switch std.fs.Files.canonical(std.process.Environment.executablePath().toString()) {
        case Ok(p): p.toString();
        case Err(e): throw 'Cannot canonicalize executable path: $e';
      };
      final paths = [canonicalProgram, canonicalExec];
      // Some supported runtimes treat procfs's reported zero size as an empty
      // file. Resolve "self" in this process before the streaming reader starts.
      final mapsPath = switch std.fs.Files.canonical("/proc/self/maps") {
        case Ok(p): p.toString();
        case Err(e): throw 'Cannot resolve /proc/self/maps: $e';
      };
      if (mapsPath.contains("/proc/self/")) throw "Cannot resolve process identity";
      final reader = switch std.process.Command("cat").arg(mapsPath).output() {
        case Ok(o): o;
        case Err(e): throw 'Cannot read loaded native libraries: $e';
      };
      if (!reader.succeeded()) throw "Cannot read loaded native libraries";
      final maps = reader.stdoutText();
      for (line in maps.split("\n")) {
        final start = line.find("/");
        if (start == null) continue;
        final path = line.slice(start);
        if (!path.contains(".so") && !path.contains(".hdll") && !line.contains(" r-x")) continue;
        if (!std.fs.Files.metadata(path).isOk()) throw 'Mapped library is unavailable: $path';
        if (!paths.contains(path)) paths.push(path);
      }
      if (paths.length <= 2) throw "Cannot discover loaded native libraries";
      paths.sort((a, b) -> std.Comparison.compare(a, b));
      // Native hashing avoids copying hundreds of megabytes through the VM.
      final key = contentKey(paths);
      var root = std.process.Environment.variable("XDG_CACHE_HOME");
      if (root == null || root == "") {
        final home = std.process.Environment.variable("HOME");
        if (home == null || home == "") return null;
        root = home + "/.cache";
      }
      return root + "/materia/tending-geometry-v1/" + key;
    } catch (error:Exception) {
      println('Reach geometry: disk cache unavailable ($error)');
      return null;
    }
  }

  static function contentKey(paths:Array<String>):String {
    final hash = std.process.Command("sha256sum").args(paths).output().unwrap();
    final identity = hash.stdoutText();
    if (!hash.succeeded() || identity.split("\n").length != paths.length + 1) throw "Cannot hash loaded code";
    return Sha256.digest(Bytes.ofString(identity)).toHex();
  }

  static function ensureDirectory(path:String):Void {
    if (std.fs.Files.metadata(path).isOk()) return;
    final parent = ({final _p = std.fs.Path.of(path).parent();
    _p?.toString() ?? "";
    });
    if (parent != "" && parent != path) ensureDirectory(parent);
    std.fs.Files.createDirectory(path).unwrap();
    if (!std.fs.Files.metadata(path).isOk()) throw "Cannot create geometry cache directory";
  }

  public function scene(name:String, build:() -> SceneArtifactData):{data:SceneArtifactData, bytes:Bytes} {
    final path = directory == null ? null : directory + "/" + name + ".scene";
    return artifact(path, build);
  }

  static function artifact(path:Null<String>,
      build:() -> SceneArtifactData):{data:SceneArtifactData, bytes:Bytes} {
    if (path != null && std.fs.Files.metadata(path).isOk()) {
      try {
        final packed = switch std.fs.Files.read(path) {
          case Ok(bytes): bytes;
          case Err(e): throw 'Cannot read cached scene: $e';
        };
        if (packed.length < 32 || packed.length > SceneArtifact.MAX_BYTES + 32) throw "Invalid cached scene length";
        final bytes = packed.sub(32, packed.length - 32), digest = Sha256.digest(bytes);
        for (i in 0...32) {
          if (packed.get(i) != digest.get(i)) throw "Cached scene digest mismatch";
        }
        final data = SceneArtifact.decode(bytes);
        println('Reach geometry: reused ${std.fs.Path.of(path).name()}');
        return {data: data, bytes: bytes};
      } catch (_:Exception) {
        // Corrupt/truncated cache entries are disposable; regenerate from source.
      }
    }
    final data = build(), bytes = SceneArtifact.encode(data);
    if (path != null) {
      try {
        ensureDirectory(({final _p = std.fs.Path.of(path).parent();
        _p?.toString() ?? "";
        }));
        final packed = Bytes.alloc(32 + bytes.length), digest = Sha256.digest(bytes);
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
