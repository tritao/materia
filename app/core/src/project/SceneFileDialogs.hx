package app.core.project;

import haxeon.platform.resource.Resource;
import haxeon.ui.host.UiHostContext;
import nativekit.ffi.NativeKitTypes.MessageResult;
import nativekit.ffi.NativeKitWindowTypes.DialogFlags;
import nativekit.ffi.NativeKitWindowTypes.MessageButtons;
import nativekit.ffi.NativeKitWindowTypes.MessageKind;
import std.async.Outcome;
import std.bytes.Bytes;

using haxeon.platform.async.DesktopRequests;

/**
 * The native file chooser. Documents are files the editor reads and writes by path: a desktop chooser gives a local
 * path, and in the browser a picked file or save target is kept in the editor's own storage (`BrowserFileStorage`).
 */
class SceneFileDialogs implements std.Disposable {
  public final host:DesktopUiHostContext;
  final browserFiles:Null<BrowserFileStorage>;
  /** Cancels and stops observing the chooser in flight; the ticket tells a stale completion from the current one. */
  var stopPending:Null<() -> Void> = null;
  var ticket = 0;

  public function new(host:DesktopUiHostContext, ?browserFiles:BrowserFileStorage) {
    this.host = host;
    this.browserFiles = browserFiles;
  }

  /** Native Save / Don't Save / Cancel; null asks the caller to use its fallback UI. */
  public function confirmUnsaved(label:String, complete:(Null<String>) -> Void):Void {
    var options = haxeon.platform.dialog.MessageDialogOptions("Save changes to " + label + " before continuing?") {
      title = "Unsaved changes",
      kind = MessageKind.Warning,
      buttons = MessageButtons.Save | MessageButtons.DontSave | MessageButtons.Cancel
    };
    var future = host.events.requests.messageDialog(host.platformWindow, options);
    var mine = ++ticket;
    stopPending = () -> {
      future.cancel();
      future.stopObserving();
    };
    future.onComplete(outcome -> {
      if (mine != ticket) return;
      stopPending = null;
      switch (outcome) {
        case Success(Ok(answer)):
          complete(if (answer.button == MessageResult.Yes) "save" else if (answer.button == MessageResult.No) "discard"
            else "cancel");
        case Success(Err(_)): complete(null);
        case Failed(_): complete(null);
        case Cancelled | Stopped: complete("cancel");
      }
    });
  }

  public function choose(save:Bool, current:Null<String>, complete:(Null<String>, Null<String>) -> Void):Void {
    if (save && current != null && current.endsWith(".hxon") && !current.endsWith(".part.hxon")) {
      chooseResource(true, "Save building", "Untitled.hxon", current, complete);
      return;
    }
    final part = current != null && current.endsWith(".part.hxon");
    chooseResource(save, if (save)(if (part) "Save part" else "Save scene") else "Open scene, project or HXON design",
      if (save)(if (part) "Untitled.part.hxon" else "Untitled.materia") else null, current, complete, several: !save);
  }

  public function chooseProjectDestination(design:std.fs.Path, complete:(Null<String>, Null<String>) -> Void):Void {
    final folder = design.parent();
    final name = design.name();
    final base = name.endsWith(".part.hxon") ? name.removeSuffix(".part.hxon") : name.removeSuffix(".hxon");
    chooseResource(true, "Create project in the design folder or a parent folder",
      base + ".project.hxon", folder?.toString(), complete);
  }

  public function chooseExport(title:String,
      suggestedName:String, complete:(Null<String>, Null<String>) -> Void):Void chooseResource(true,
    title,
    suggestedName,
    null,
    complete);

  public function chooseImport(title:String, complete:(Null<String>, Null<String>) -> Void):Void chooseResource(false,
    title,
    null,
    null,
    complete);

  function chooseResource(save:Bool,
      title:String,
      suggestedName:Null<String>,
      current:Null<String>,
      complete:(Null<String>, Null<String>) -> Void,
      several:Bool = false):Void {
    var options = haxeon.platform.dialog.FileDialogOptions();
    options.title = title;
    if (save) {
      options.flags = DialogFlags.ConfirmOverwrite;
      if (suggestedName != null) options.suggestedName = suggestedName;
    }
    #if wasm
    // The page can read only what is picked, so a variant needs its base and overlays picked with it.
    if (several) options.flags = DialogFlags.AllowMultiple;
    #end
    if (current != null) options.initialPath = localUri(current);
    var requests = host.events.requests;
    var future = save ? requests.saveResource(host.platformWindow, options) : requests.openResource(host.platformWindow,
      options);
    var mine = ++ticket;
    stopPending = () -> {
      future.cancel();
      future.stopObserving();
    };
    future.onComplete(outcome -> {
      if (mine != ticket) return;
      stopPending = null;
      switch (outcome) {
        case Success(Err(error)):
          complete(null, "The file chooser failed: " + error.describe());
        case Failed(error):
          complete(null, "The file chooser failed: " + error.message);
        case Success(Ok(items)):
          if (items.length == 0) {
            complete(null, null);
            return;
          }
          #if wasm
          if (!items[0].uri.startsWith("file://")) {
            if (save) saveTarget(items[0], suggestedName, complete);
            else readPicked(items, [], complete);
            return;
          }
          #end
          var path:String;
          try path = localPath(items[0].uri) catch (failure:Exception) {
            complete(null, '$failure');
            return;
          }
          complete(path, null);
        case Cancelled | Stopped:
          complete(null, null);
      }
    });
  }

  #if wasm
  /** Told the other documents that were picked together with the one that opens. */
  public var alsoPicked:Null<(Array<String>) -> Void> = null;

  /**
   * A browser chooser gives a picked file (a blob: URL) or a save target (a retained file handle or a download), not
   * a path. The document becomes /files/<name> in the editor's storage: a picked file is read into it first, and a
   * save target is linked to it, so the writes the editor makes there reach the user's file.
   */
  function saveTarget(item:Resource, suggestedName:Null<String>, complete:(Null<String>, Null<String>) -> Void):Void {
    final storage = browserFiles;
    if (storage == null) {
      complete(null, "Browser file storage is unavailable");
      return;
    }
    final path = storage.pathFor(item.displayName ?? suggestedName);
    storage.link(path, item.uri);
    complete(path, null);
  }

  /** Reads the picked files after the ones in `read`, stores all of them, and gives the one that uses the others. */
  function readPicked(items:Array<Resource>, read:Array<BrowserFileStorage.BrowserOpenedFile>,
      complete:(Null<String>, Null<String>) -> Void):Void {
    final storage = browserFiles;
    if (storage == null) {
      complete(null, "Browser file storage is unavailable");
      return;
    }
    if (read.length == items.length) {
      var tops:Array<String>;
      try tops = storage.storeAll(read) catch (failure:Exception) {
        complete(null, '$failure');
        return;
      }
      final others = alsoPicked;
      if (others != null) others(tops.slice(1));
      complete(tops[0], null);
      return;
    }
    final item = items[read.length];
    final future = host.events.requests.loadResource(item);
    final mine = ++ticket;
    stopPending = () -> {
      future.cancel();
      future.stopObserving();
    };
    future.onComplete(outcome -> {
      if (mine != ticket) return;
      stopPending = null;
      switch (outcome) {
        case Success(Err(error)):
          complete(null, 'Could not read ${item.displayName ?? "the chosen file"}: ${error.describe()}');
        case Failed(error):
          complete(null, 'Could not read ${item.displayName ?? "the chosen file"}: ${error.message}');
        case Success(Ok(data)):
          final name = std.fs.Path.of(storage.pathFor(item.displayName)).name();
          readPicked(items, read.concat([BrowserFileStorage.BrowserOpenedFile(name, data)]), complete);
        case Cancelled | Stopped:
          complete(null, null);
      }
    });
  }
  #end

  public function dispose():Void {
    final stop = stopPending;
    if (stop == null) return;
    // Cancel the native dialog, then stop observing so a late completion never reaches the caller.
    ticket++;
    stopPending = null;
    stop();
  }

  /** Native resource dialogs expect an absolute file URI, including for the initial folder. */
  public static function localUri(file:std.fs.Path):Null<String> {
    if (!file.isAbsolute()) return null;
    final path = file.toString();
    final encoded = [for (part in path.split("/")) std.encoding.Url.encodeComponent(part)].join("/");
    return (path.startsWith("/") ? "file://" : "file:///") + encoded;
  }

  public static function localPath(uri:String):String {
    if (!uri.startsWith("file://")) throw "Choose a local file for this scene";
    var encoded = uri.removePrefix("file://");
    if (encoded.startsWith("localhost/")) encoded = encoded.removePrefix("localhost");
    if (!encoded.startsWith("/")) throw "Choose a local file for this scene";
    final source = Bytes.ofString(encoded);
    final output = Bytes.alloc(source.length);
    var count = 0;
    var i = 0;
    while (i < source.length) {
      var value = source.get(i++);
      if (value == 37) {
        if (i + 1 >= source.length) throw "Invalid file URI escape";
        final high = hex(source.get(i++));
        final low = hex(source.get(i++));
        if (high < 0 || low < 0) throw "Invalid file URI escape";
        value = high * 16 + low;
      }
      if (value == 0) throw "Invalid file URI";
      output.set(count++, value);
    }
    var path = output.sub(0, count).toString();
    if ((#if wasm false #else std.process.Environment.operatingSystem() == std.process.OperatingSystem.Windows #end)
      && path.startsWith("/")) {
      final afterSlash = path.indexAfter(path.startIndex());
      final afterDrive = afterSlash.isBefore(path.endIndex()) ? path.indexAfter(afterSlash) : path.endIndex();
      if (afterDrive.isBefore(path.endIndex()) && path.codePointAt(afterDrive) == ":".code)
        path = path.slice(afterSlash);
    }
    return path;
  }

  static function hex(value:Int):Int {
    if (value >= 48 && value <= 57) return value - 48;
    if (value >= 65 && value <= 70) return value - 55;
    if (value >= 97 && value <= 102) return value - 87;
    return -1;
  }
}
