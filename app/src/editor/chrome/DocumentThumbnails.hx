package app.editor.chrome;

import app.ui.EditorPerspectiveViewport;
import app.ui.ViewportBackground;
import haxeon.ui.Color;
import haxeon.ui.Image;
import haxeon.ui.Image.ImageFilter;
import materia.image.Png;
import materia.project.FileAccess;
import std.Observable;
import std.bytes.Bytes;
import std.crypto.Sha256;
import std.fs.Files;
import std.fs.Path;

/**
 * Pictures of the user's documents, taken from the 3D view when they are saved and shown on the Start page. They are
 * kept in the user's cache directory under a hash of the document's path, never beside the document, and are safe to
 * delete.
 */
class DocumentThumbnails implements Observable {
  /** Twice the picture area of a Start page card, so it stays sharp on a dense display. */
  public static inline final WIDTH:Int = 480;
  public static inline final HEIGHT:Int = 164;

  /** The view is rendered this many times larger and averaged down, which keeps thin edges smooth. */
  static inline final OVERSAMPLING:Int = 2;

  /** Where the pictures are kept; null where there is nowhere to keep them, and then nothing is saved or loaded. */
  public final directory:Null<String>;

  /** Pictures by file; null records one that is missing or unreadable, so the disk is asked once. */
  @:unobservable final images:Map<String, Null<Image>> = new Map();
  /** The picture file of each document path asked for. */
  @:unobservable final files:Map<String, String> = new Map();
  /** Replaced pictures a view may still draw, until the view that asks for the new one replaces it. */
  @:unobservable final replaced:Map<String, Image> = new Map();
  /** Changes with each saved picture, so a view that loaded one builds again. */
  var revision:Int = 0;

  /** `directory` overrides the cache directory; `workspacePath` places the pictures when the system names none. */
  public function new(workspacePath:String, ?directory:String) {
    this.directory = directory ?? defaultDirectory(workspacePath);
  }

  static function defaultDirectory(workspacePath:String):Null<String> {
    #if wasm
    return null;
    #else
    var cache = std.process.Environment.cacheDirectory();
    if (cache != null) return cache.join("Materia/thumbnails").toString();
    var beside = Path.of(workspacePath).parent();
    return beside?.join("thumbnails")?.toString() ?? "thumbnails";
    #end
  }

  /** The file that holds the picture of the document at `path`, the same for every path that names the document. */
  public function fileFor(path:String):Null<String> {
    var root = directory;
    if (root == null || path == "") return null;
    var known = files.get(path);
    if (known != null) return known;
    var canonical = switch Files.canonical(path) {
      case Ok(resolved): resolved.toString();
      case Err(_): null;
    };
    var named = canonical ?? path;
    var file = Path.of(root).join(Sha256.digest(Bytes.ofString(named)).toHex() + ".png").toString();
    // A document that does not exist yet can resolve to another path once it does.
    if (canonical != null) files.set(path, file);
    return file;
  }

  /**
   * Saves what `viewport` shows as the picture of the document at `path`, and returns whether it did. Without a view that
   * has drawn on a GPU, or with nothing in view, it leaves any earlier picture alone. Throws when capture or writing fails.
   */
  public function captureAndSave(path:String, viewport:Null<EditorPerspectiveViewport>):Bool {
    var root = directory, file = fileFor(path);
    if (root == null || file == null || viewport == null || !viewport.hasRenderedImage()) return false;
    var frame = viewport.captureFrame(WIDTH * OVERSAMPLING, HEIGHT * OVERSAMPLING);
    var pixels = flatten(frame, WIDTH, HEIGHT, OVERSAMPLING, ViewportBackground.top(), ViewportBackground.bottom());
    if (pixels == null) return false;
    FileAccess.createDirectory(root);
    FileAccess.writeAtomic(file, Png.rgba(WIDTH, HEIGHT, pixels));
    var old = images.get(file);
    if (old != null) replaced.set(file, old);
    images.remove(file);
    revision++;
    return true;
  }

  /** The picture of the document at `path`; null without one, or without a renderer to hold it. */
  public function load(path:String):Null<Image> {
    // Read for its dependency: the calling view builds again after the next capture.
    var _ = revision;
    var file = fileFor(path);
    if (file == null) return null;
    if (images.exists(file)) return images.get(file);
    var image:Null<Image> = null;
    if (Files.metadata(file).isOk()) {
      try image = Image.loadFile(file, ImageFilter.Linear) catch (_:Exception) {
        // Unreadable or corrupt cached thumbnail falls back to no image.
      }
    }
    images.set(file, image);
    var old = replaced.get(file);
    if (old != null) {
      replaced.remove(file);
      old.dispose();
    }
    return image;
  }

  /**
   * Averages each `scale` x `scale` block of `frame`, premultiplied RGBA8, into one opaque pixel over a vertical gradient
   * from `top` to `bottom`. Null when the frame is entirely transparent.
   */
  static function flatten(frame:Bytes, width:Int, height:Int, scale:Int, top:Color, bottom:Color):Null<Bytes> {
    var result = Bytes.alloc(width * height * 4), samples = scale * scale, covered = false;
    var upper = [top.red, top.green, top.blue], lower = [bottom.red, bottom.green, bottom.blue];
    var sums = [0, 0, 0, 0];
    for (y in 0...height) {
      var down = (y + 0.5) / height;
      for (x in 0...width) {
        for (channel in 0...4) sums[channel] = 0;
        for (row in 0...scale) {
          for (column in 0...scale) {
            var at = ((y * scale + row) * width * scale + x * scale + column) * 4;
            for (channel in 0...4) sums[channel] += frame.get(at + channel);
          }
        }
        if (sums[3] > 0) covered = true;
        var clear = 1.0 - sums[3] / (255.0 * samples), out = (y * width + x) * 4;
        for (channel in 0...3) {
          var behind = (upper[channel] + (lower[channel] - upper[channel]) * down) * 255.0;
          result.set(out + channel, Math.min(255.0, sums[channel] / samples + behind * clear + 0.5).toInt());
        }
        result.set(out + 3, 255);
      }
    }
    return covered ? result : null;
  }
}
