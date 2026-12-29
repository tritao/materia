package app.project;

import app.headless.ProjectSourceLoader;
import materia.project.scene.DocumentSet;
import materia.project.scene.PreparedProjectCache;
#if wasm
import app.core.project.BrowserFileStorage;
import app.core.project.BrowserFileStorage.BrowserOpenedFile;
import haxeon.platform.resource.Resource;
import nativekit.ffi.NativeKit;
import nativekit.ffi.NativeKitTypes;
import std.bytes.Bytes;
import std.fs.MemoryFileSystem;
import std.fs.MemoryFileSystem.MemoryFileSystemObserver;

/** Adapter exposing `BrowserFiles` through `app-core`'s `BrowserFileStorage` contract. */
internal class BrowserFilesStorage implements BrowserFileStorage {
  public function new() {}

  public function pathFor(name:Null<String>):String return BrowserFiles.pathFor(name);

  public function link(path:String, uri:String):Void BrowserFiles.link(path, uri);

  public function storeAll(files:Array<BrowserOpenedFile>):Array<String> return BrowserFiles.storeAll(files);
}

/**
 * Keeps the browser editor's files across page loads. Haxeon's Wasm filesystem lives in module memory, so `start`
 * fills it from what the page stored (MateriaWebFiles, in the origin private file system) before the editor reads
 * settings or documents, then mirrors every change back. Scenes, settings, recent files and the workspace layout
 * all persist without their code knowing.
 *
 * Files the user picks or saves through the browser's chooser live in /files. A save target is linked to its path,
 * and each write there is also written to the user's file: every write for a retained file handle (the File System
 * Access API), and only the next one for a download, which would otherwise start one per save.
 */
internal class BrowserFiles implements MemoryFileSystemObserver {
  static inline final DIRECTORY = "/files";
  /** Save targets by the path linked to them. */
  @:processWide("the save targets of the one page, which runs on one thread")
  static final links:Map<String, String> = [];

  /** Where a chosen file named `name` lives: its file name only, in the chooser's directory. */
  public static function pathFor(name:Null<String>):String {
    var file = name == null ? "" : name.split("/").join("_").split("\\").join("_");
    if (file == "" || file == "." || file == "..") file = "Untitled.materia";
    return DIRECTORY + "/" + file;
  }

  /** Creates the directory `path` and those above it that are missing. */
  static function createDirectories(path:String):Void {
    if (path == "" || path == "/" || MemoryFileSystem.isDirectory(path)) return;
    createDirectories(({var _p = std.fs.Path.of(path).parent();
    _p == null ? "" : _p.toString();
    }));
    MemoryFileSystem.createDirectory(path);
  }

  /** Keeps a picked file's content at `path`. */
  public static function store(path:String, content:Bytes):Void {
    createDirectories(({var _p = std.fs.Path.of(path).parent();
    _p == null ? "" : _p.toString();
    }));
    MemoryFileSystem.saveBytes(path, content);
  }

  /** Storage bridge passed to `SceneFileDialogs` on Wasm targets. */
  public static function storage():BrowserFileStorage return BrowserFilesStorage();

  /**
   * Keeps files that were opened together, each under its folders, and returns the ones that no other one uses, the one
   * to open first.
   */
  public static function storeAll(files:Array<BrowserOpenedFile>):Array<String> {
    final set = DocumentSet();
    for (file in files) {
      if (ProjectSourceLoader.isPrebuilt(file.path)) {
        set.add(storeArtifact(std.fs.Path.of(file.path).name(), file.content), null);
        continue;
      }
      final names = file.path.split("/").filter(name -> name != "" && name != "." && name != "..");
      final path = DIRECTORY + "/" + names.join("/");
      store(path, file.content);
      set.add(path, file.content.toString());
    }
    return set.tops();
  }

  /** Immutable, content-addressed imports keep cancelling a replacement from overwriting the old source. */
  public static function storeArtifact(name:Null<String>, content:Bytes):String {
    var file = std.fs.Path.of(pathFor(name)).name();
    var path = DIRECTORY + "/artifacts/" + PreparedProjectCache.hex(std.crypto.Sha256.digest(content)) + "/" + file;
    if (!MemoryFileSystem.exists(path)) store(path, content);
    return path;
  }

  /** Sends later writes to `path` to the chooser's save target `uri` as well. */
  public static function link(path:String, uri:String):Void {
    createDirectories(DIRECTORY);
    links.set(MemoryFileSystem.normalize(path), uri);
  }

  public static function start():Void {
    var count = MateriaWebFiles.materia_files_restore_count();
    for (index in 0...count) {
      var path = MateriaWebFiles.materia_files_restore_path(index);
      if (path.status < 0) continue;
      var name = path.data.toString();
      if (path.status == 0) {
        createDirectories(name);
        continue;
      }
      var content = MateriaWebFiles.materia_files_restore_content(index);
      if (content.status != 0) continue;
      var separator = name.lastIndexOf("/");
      if (separator > 0) createDirectories(name.substr(0, separator));
      MemoryFileSystem.saveBytes(name, content.data);
    }
    MateriaWebFiles.materia_files_restore_done();
    MemoryFileSystem.observer = BrowserFiles();
  }

  function new() {}

  public function directoryCreated(path:String):Void MateriaWebFiles.materia_files_directory_created(path);

  public function fileWritten(path:String, content:Bytes):Void {
    MateriaWebFiles.materia_files_file_written(path, content);
    export(path, content);
  }

  public function removed(path:String):Void MateriaWebFiles.materia_files_removed(path);

  public function renamed(path:String, newPath:String):Void {
    MateriaWebFiles.materia_files_renamed(path, newPath);
    if (links.exists(newPath) && !MemoryFileSystem.isDirectory(newPath)) {
      export(newPath,
        MemoryFileSystem.getBytes(newPath));
    }
  }

  /** Writes `content` to the save target linked to `path`, if any. Failures go to the browser console. */
  static function export(path:String, content:Bytes):Void {
    var uri = links.get(path);
    if (uri == null) return;
    if (uri.startsWith("nativekit-download://")) links.remove(path);
    var resource = Resource(uri, null, null, ResourceFlags.Writable).nativeValue();
    var opened = NativeKit.nk_resource_open(resource,
      ResourceOpenFlags.Write | ResourceOpenFlags.Create | ResourceOpenFlags.Truncate);
    if (opened.status != Result.Ok) {
      trace('Could not write ${path.substr(path.lastIndexOf("/") + 1)} to the chosen file: ${opened.status}');
      return;
    }
    var stream = opened.out_stream;
    var written = NativeKit.nk_resource_write(stream.borrow(), content);
    if (written.status != Result.Ok || std.Int64.toInt(written.out_written) != content.length)
      trace('Could not write ${path.substr(path.lastIndexOf("/") + 1)} to the chosen file: ${written.status}');
    // Committing hands the bytes to the file handle or starts the download; closing alone would only flush to a
    // file handle. NativeKit reports the outcome asynchronously.
    var committed = NativeKit.nk_resource_commit(stream.borrow());
    if (committed.status != Result.Ok)
      trace('Could not save ${path.substr(path.lastIndexOf("/") + 1)} to the chosen file: ${committed.status}');
    stream.close();
  }
}
#end
