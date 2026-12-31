package app.chrome;

import app.core.workbench.EditorPluginBundle.ThumbnailMeshProvider;
import app.viewport.EditorPerspectiveViewport;
#if !wasm
import app.viewport.ViewportBackground;
import haxeon.image.ImageTypes.PixelFormat;
import haxeon.image.Images;
import haxeon.ui.Color;
#end
import haxeon.ui.Image;
import haxeon.ui.Image.ImageFilter;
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
  @:unobservable final images:Map<String, Null<Image>> = Map();
  /** The picture file of each document path asked for. */
  @:unobservable final files:Map<String, String> = Map();
  /** Replaced pictures a view may still draw, until the view that asks for the new one replaces it. */
  @:unobservable final replaced:Map<String, Image> = Map();
  /** Whether `load()` queues missing thumbnails for background headless PBR generation (native only). */
  @:unobservable public var autoGenerate:Bool = true;
  /** Paths already queued or attempted for headless generation in this session. */
  @:unobservable final attempted:Map<String, Bool> = Map();
  /** Background mesh extractor + headless GPU thumbnail renderer for unopened documents. */
  @:unobservable final thumbnailer:HeadlessDocumentThumbnailer = HeadlessDocumentThumbnailer();
  /** Changes with each saved picture, so a view that loaded one builds again. */
  var revision:Int = 0;

  /** `directory` overrides the cache directory; `workspacePath` places the pictures when the system names none. */
  public function new(workspacePath:String, ?directory:String) {
    this.directory = directory ?? defaultDirectory(workspacePath);
  }

  /** Register a domain-specific mesh provider (e.g. `.assembly.hxon`, building `.hxon`, `.site.hxon`). */
  public function registerMeshProvider(provider:ThumbnailMeshProvider):Void {
    thumbnailer.registerProvider(provider);
  }

  /** Register a wake callback invoked when background mesh extraction finishes so the UI tick polls promptly. */
  public function setWakeCallback(callback:Null<() -> Void>):Void {
    thumbnailer.setWakeCallback(callback);
  }

  /**
   * Configures an optional provider supplying the live desktop window's GPU renderer ID so
   * thumbnails render on the host GPU rather than conflicting with `Renderer.createHeadless()`.
   */
  public function setBorrowedRendererIdProvider(provider:Null<() -> Int>):Void {
    thumbnailer.setBorrowedRendererIdProvider(provider);
  }

  /** Stop background thumbnail generation cleanly on shutdown. */
  public function close():Void {
    thumbnailer.close();
  }

  static function defaultDirectory(workspacePath:String):Null<String> {
    #if wasm
    return null;
    #else
    final cache = std.process.Environment.cacheDirectory();
    if (cache != null) return cache.join("Materia/thumbnails").toString();
    final beside = Path.of(workspacePath).parent();
    return beside?.join("thumbnails")?.toString() ?? "thumbnails";
    #end
  }

  /** The file that holds the picture of the document at `path`, the same for every path that names the document. */
  public function fileFor(path:String):Null<String> {
    final root = directory;
    if (root == null || path == "") return null;
    final known = files.get(path);
    if (known != null) return known;
    final canonical = switch Files.canonical(path) {
      case Ok(resolved): resolved.toString();
      case Err(_): null;
    };
    final named = canonical ?? path;
    final file = Path.of(root).join(Sha256.digest(Bytes.ofString(named)).toHex() + ".png").toString();
    // A document that does not exist yet can resolve to another path once it does.
    if (canonical != null) files.set(path, file);
    return file;
  }

  /**
   * Saves what `viewport` shows as the picture of the document at `path`, and returns whether it did. Without a view that
   * has drawn on a GPU, or with nothing in view, it leaves any earlier picture alone. Throws when capture or writing fails.
   */
  public function captureAndSave(path:String, viewport:Null<EditorPerspectiveViewport>):Bool {
    #if wasm
    return false;
    #else
    final root = directory;
    final file = fileFor(path);
    if (root == null || file == null || viewport == null || !viewport.hasRenderedImage()) return false;
    final frame = viewport.captureFrame(WIDTH * OVERSAMPLING, HEIGHT * OVERSAMPLING);
    final pixels = flatten(frame, WIDTH, HEIGHT, OVERSAMPLING, ViewportBackground.top(), ViewportBackground.bottom());
    if (pixels == null) return false;
    FileAccess.createDirectory(root);
    final encoded = switch Images.encodePng(pixels, WIDTH, HEIGHT, PixelFormat.Rgba8) {
      case Ok(bytes): bytes;
      case Err(error): throw Exception('Could not encode thumbnail PNG: ${error.describe()}');
    };
    FileAccess.writeAtomic(file, encoded);
    final old = images.get(file);
    if (old != null) replaced.set(file, old);
    images.remove(file);
    revision++;
    return true;
    #end
  }

  /**
   * Synchronously generates and saves a headless PBR thumbnail for the unopened document at `path`
   * using `HeadlessSceneRenderer` (with automatic CPU fallback). Returns whether a PNG was written.
   */
  public function generateAndSave(path:String):Bool {
    final root = directory;
    final file = fileFor(path);
    if (root == null || file == null) return false;
    final items = thumbnailer.extractNow(path);
    if (items == null || items.length == 0) return false;
    final png = thumbnailer.renderPng(items, WIDTH, HEIGHT);
    if (png == null) return false;
    return writeThumbnailBytes(root, file, png);
  }

  /**
   * Renders up to `maxPerTick` completed background mesh bundles on the UI thread into cached PNGs,
   * returning how many thumbnails were written (each increments `revision` so Start page cards refresh).
   */
  public function poll(maxPerTick:Int = 1):Int {
    final root = directory;
    if (root == null || !thumbnailer.isRendererReady()) return 0;
    var written = 0;
    for (ready in thumbnailer.takeReady(maxPerTick)) {
      final png = try thumbnailer.renderPng(ready.items, WIDTH, HEIGHT) catch (_:Exception) null;
      if (png != null && writeThumbnailBytes(root, ready.file, png)) written++;
    }
    return written;
  }

  function writeThumbnailBytes(root:String, file:String, encoded:Bytes):Bool {
    FileAccess.createDirectory(root);
    FileAccess.writeAtomic(file, encoded);
    final old = images.get(file);
    if (old != null) replaced.set(file, old);
    images.remove(file);
    revision++;
    return true;
  }

  /**
   * Whether `sourcePath` is strictly newer on disk than the cached thumbnail at `thumbFile`. Returns `false` when
   * either file's metadata cannot be read or when the thumbnail is at least as new.
   */
  public function isStale(sourcePath:String, thumbFile:String):Bool {
    final source = switch Files.metadata(sourcePath) {
      case Ok(meta): meta.modified;
      case Err(_): return false;
    };
    final thumb = switch Files.metadata(thumbFile) {
      case Ok(meta): meta.modified;
      case Err(_): return false;
    };
    return source > thumb;
  }

  /**
   * Invalidates the cached thumbnail for `path` so the next `load()` can regenerate it. Keeps any currently loaded
   * image alive in `replaced` until the next `load()` swaps it out, and bumps `revision` so observing views rebuild.
   */
  public function invalidate(path:String):Void {
    final file = fileFor(path);
    if (file == null) return;
    attempted.remove(file);
    final old = images.get(file);
    if (old != null) replaced.set(file, old);
    images.remove(file);
    revision++;
  }

  /** The picture of the document at `path`; null without one, or without a renderer to hold it. */
  public function load(path:String, generateIfMissing:Bool = true):Null<Image> {
    // Read for its dependency: the calling view builds again after the next capture.
    final _ = revision;
    final file = fileFor(path);
    if (file == null) return null;
    if (images.exists(file)) {
      if (generateIfMissing && autoGenerate && !attempted.exists(file) && isStale(path, file)) {
        attempted.set(file, true);
        thumbnailer.enqueue(path, file);
      }
      return images.get(file);
    }
    var image:Null<Image> = null;
    if (Files.metadata(file).isOk()) {
      try image = Image.loadFile(file, ImageFilter.Linear) catch (_:Exception) {
        // Unreadable or corrupt cached thumbnail falls back to no image.
      }
      if (generateIfMissing && autoGenerate && !attempted.exists(file) && isStale(path, file)) {
        attempted.set(file, true);
        thumbnailer.enqueue(path, file);
      }
    } else if (generateIfMissing && autoGenerate && !attempted.exists(file)) {
      attempted.set(file, true);
      thumbnailer.enqueue(path, file);
    }
    images.set(file, image);
    final old = replaced.get(file);
    if (old != null) {
      replaced.remove(file);
      old.dispose();
    }
    return image;
  }

  #if !wasm
  /**
   * Averages each `scale` x `scale` block of `frame`, premultiplied RGBA8, into one opaque pixel over a vertical gradient
   * from `top` to `bottom`. Null when the frame is entirely transparent.
   */
  static function flatten(frame:Bytes, width:Int, height:Int, scale:Int, top:Color, bottom:Color):Null<Bytes> {
    final result = Bytes.alloc(width * height * 4);
    final samples = scale * scale;
    var covered = false;
    final upper = [top.red, top.green, top.blue];
    final lower = [bottom.red, bottom.green, bottom.blue];
    final sums = [0, 0, 0, 0];
    for (y in 0...height) {
      final down = (y + 0.5) / height;
      for (x in 0...width) {
        for (channel in 0...4) sums[channel] = 0;
        for (row in 0...scale) {
          for (column in 0...scale) {
            final at = ((y * scale + row) * width * scale + x * scale + column) * 4;
            for (channel in 0...4) sums[channel] += frame.get(at + channel);
          }
        }
        if (sums[3] > 0) covered = true;
        final clear = 1.0 - sums[3] / (255.0 * samples);
        final out = (y * width + x) * 4;
        for (channel in 0...3) {
          final behind = (upper[channel] + (lower[channel] - upper[channel]) * down) * 255.0;
          result.set(out + channel, Math.min(255.0, sums[channel] / samples + behind * clear + 0.5).toInt());
        }
        result.set(out + 3, 255);
      }
    }
    return covered ? result : null;
  }
  #end
}
