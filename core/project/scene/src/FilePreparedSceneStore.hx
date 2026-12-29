package materia.project.scene;

import materia.project.AtomicWrite;
import materia.project.FileAccess;
import std.bytes.Bytes;

/** Desktop filesystem or browser virtual filesystem mirrored to OPFS by BrowserFiles. */
class FilePreparedSceneStore implements PreparedSceneStore {
  final directory:String;
  public function new(directory:String) this.directory = directory;
  function path(key:String):String {
    final bytes = key.utf8Bytes();
    if (bytes.length != 64) throw "Invalid prepared cache key";
    for (index in 0...bytes.length) {
      final code = bytes.get(index);
      if (!((code >= 48 && code <= 57) || (code >= 97 && code <= 102))) throw "Invalid prepared cache key";
    }
    return directory + "/" + key + ".mtrp";
  }
  public function read(key:String):Null<Bytes> {
    final file = path(key);
    final metadata = switch std.fs.Files.metadata(file) {
      case Ok(m): m;
      case Err(_): null;
    };
    if (metadata == null) return null;
    if (metadata.size.toFloat() > 150000000) throw "Prepared cache is too large";
    return FileAccess.read(file);
  }
  public function write(key:String, bytes:Bytes):Void {
    FileAccess.createDirectory(directory);
    AtomicWrite.bytes(path(key), bytes);
  }
}
