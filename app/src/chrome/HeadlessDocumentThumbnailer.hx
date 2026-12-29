package app.chrome;

import materia.cad.parametric.DocumentHxon;
import materia.image.SceneArtifactShadedItems;
import materia.image.ShadedMeshRenderer;
import materia.image.ShadedMeshRenderer.ShadedMeshItem;
import materia.image.ShadedMeshRenderer.ShadedRenderOptions;
import materia.material.MaterialLibrary;
import materia.project.SceneArtifact;
import materia.project.authoring.ProjectReader;
#if !wasm
import materia.scene.HeadlessSceneRenderer;
#end
import std.bytes.Bytes;
import std.fs.Files;
import std.fs.Path;
#if !wasm
import std.thread.Guarded;
import std.thread.Thread;
#end

/** Optional domain-specific provider turning an unopened document path into shaded meshes. */
typedef ThumbnailMeshProvider = (path:String) -> Null<Array<ShadedMeshItem>>;

/** Ready mesh bundle produced on the background worker and awaiting main-thread GPU rendering. */
typedef ReadyThumbnailMeshes = {
  final path:String;
  final file:String;
  final items:Array<ShadedMeshItem>;
}

#if !wasm
private class ThumbnailWorkerState {
  public final pending:Array<{path:String, file:String}> = [];
  public final ready:Array<ReadyThumbnailMeshes> = [];
  public var running:Bool = false;
  public var closed:Bool = false;

  public function new() {}
}
#end

/**
 * Extracts shaded mesh bundles for unopened Materia documents (`.mtrg`, `.part.hxon`, `.project.hxon`,
 * and any pluggable domain kinds like `.assembly.hxon`, building `.hxon`, `.site.hxon`) on a single
 * serial background worker thread, then renders them into PNG bytes on the main thread via
 * `HeadlessSceneRenderer` (with automatic CPU fallback).
 */
class HeadlessDocumentThumbnailer {
  static inline final LINEAR_DEFLECTION_MM:Float = 0.4;
  static inline final ANGULAR_DEFLECTION_RAD:Float = 0.6;
  static inline final MAX_ARTIFACT_BYTES:Float = 150000000.0;

  final providers:Array<ThumbnailMeshProvider> = [];
  var wakeCallback:Null<() -> Void> = null;
  #if !wasm
  final state = Guarded(ThumbnailWorkerState());
  final renderer = HeadlessSceneRenderer();
  #end

  public function new() {}

  public function registerProvider(provider:ThumbnailMeshProvider):Void {
    providers.push(provider);
  }

  public function setWakeCallback(callback:Null<() -> Void>):Void {
    wakeCallback = callback;
  }

  /** Queue `path` -> `file` for background mesh extraction (no-op on Wasm or after `close()`). */
  public function enqueue(path:String, file:String):Void {
    #if !wasm
    final shouldStart = state.with(s -> {
      if (s.closed) return false;
      s.pending.push({path: path, file: file});
      if (s.running) return false;
      s.running = true;
      return true;
    });
    if (!shouldStart) return;
    final providerSnapshot = providers.copy();
    final wake = wakeCallback;
    Thread.spawn("ThumbnailWorker", () -> {
      while (true) {
        final next = state.with(s -> {
          if (s.closed || s.pending.length == 0) {
            s.running = false;
            return null;
          }
          return s.pending.shift();
        });
        if (next == null) break;
        final items = try extractMeshes(next.path, providerSnapshot, 0) catch (_:Exception) null;
        if (items != null && items.length > 0) {
          final pushed = state.with(s -> {
            if (s.closed) return false;
            s.ready.push({path: next.path, file: next.file, items: items});
            return true;
          });
          if (pushed && wake != null) wake();
        }
      }
    });
    #end
  }

  /** Pop up to `limit` completed mesh bundles ready for main-thread headless GPU rendering. */
  public function takeReady(limit:Int = 1):Array<ReadyThumbnailMeshes> {
    #if wasm
    return [];
    #else
    return state.with(s -> {
      final out:Array<ReadyThumbnailMeshes> = [];
      while (out.length < limit && s.ready.length > 0) {
        final item = s.ready.shift();
        if (item != null) out.push(item);
      }
      return out;
    });
    #end
  }

  /** Synchronously extract meshes for `path` (used by `DocumentThumbnails.generateAndSave`). */
  public function extractNow(path:String):Null<Array<ShadedMeshItem>> {
    return try extractMeshes(path, providers, 0) catch (_:Exception) null;
  }

  /** Render `items` into a studio PBR thumbnail PNG using `HeadlessSceneRenderer` (with CPU fallback). */
  public function renderPng(items:Array<ShadedMeshItem>, width:Int, height:Int):Null<Bytes> {
    final opts:ShadedRenderOptions = {
      width: width,
      height: height,
      views: ["iso"],
      perspective: true,
      showEdges: true,
      showAxes: false,
      showLabels: false,
      background: "light",
      backend: "auto"
    };
    #if wasm
    return switch ShadedMeshRenderer.renderPng(items, opts) {
      case Ok(res): res.png;
      case Err(_): null;
    };
    #else
    return switch ShadedMeshRenderer.renderWithBackend(items, opts, renderer) {
      case Ok(res): res.png;
      case Err(_): null;
    };
    #end
  }

  /** Stop queuing new work, discard pending thumbnail jobs, and release the headless GPU renderer. */
  public function close():Void {
    #if !wasm
    state.withVoid(s -> {
      s.closed = true;
      s.pending.truncate(0);
      s.ready.truncate(0);
    });
    renderer.dispose();
    #end
  }

  static function extractMeshes(path:String, extraProviders:Array<ThumbnailMeshProvider>,
      depth:Int):Null<Array<ShadedMeshItem>> {
    if (depth > 2 || path == "") return null;
    final meta = switch Files.metadata(path) {
      case Ok(m) if (!m.isDirectory() && m.size.toFloat() <= MAX_ARTIFACT_BYTES): m;
      default: return null;
    };
    final _ = meta;
    final lower = path.toLowerCase();

    if (lower.endsWith(".mtrg")) {
      final bytes = switch Files.read(path) {
        case Ok(b): b;
        case Err(_): return null;
      };
      return switch SceneArtifact.tryDecode(bytes) {
        case Ok(data):
          final items = SceneArtifactShadedItems.fromSceneArtifact(data);
          items.length > 0 ? items : null;
        case Err(_): null;
      };
    }

    if (lower.endsWith(".part.hxon")) {
      return extractPartMeshes(path);
    }

    if (lower.endsWith(".project.hxon")) {
      final source = switch Files.readText(path) {
        case Ok(text): text;
        case Err(_): return null;
      };
      final model = switch ProjectReader.parse(path, source) {
        case Ok(m): m;
        case Err(_): return null;
      };
      return switch model.content {
        case Documents(_, _):
          switch model.resolveVariant(null) {
            case Ok(resolved):
              final rootRel = resolved.root.source;
              final rootPath = if (Path.of(rootRel).isAbsolute()) {
                rootRel;
              } else {
                final parent = Path.of(path).parent();
                parent == null ? rootRel : parent.join(rootRel).toString();
              };
              extractMeshes(rootPath, extraProviders, depth + 1);
            case Err(_): null;
          }
        case Generator(_): null;
      };
    }

    for (provider in extraProviders) {
      final items = try provider(path) catch (_:Exception) null;
      if (items != null && items.length > 0) return items;
    }
    return null;
  }

  static function extractPartMeshes(path:String):Null<Array<ShadedMeshItem>> {
    final source = switch Files.readText(path) {
      case Ok(text): text;
      case Err(_): return null;
    };
    final loaded = switch DocumentHxon.parse(source) {
      case Ok(res): res;
      case Err(_): return null;
    };
    final doc = loaded.document;
    defer doc.close();
    final shape = doc.outputFeatureOrNull()?.currentShape();
    if (shape == null) return null;
    final mesh = shape.tessellate(LINEAR_DEFLECTION_MM, ANGULAR_DEFLECTION_RAD);
    if (mesh.vertexCount <= 0 || mesh.indexCount < 3) return null;
    var r = 0.62;
    var g = 0.68;
    var b = 0.76;
    var metallic = 0.55;
    var roughness = 0.38;
    final mat = MaterialLibrary.resolve("aluminum-6061-t6");
    if (mat != null && mat.visual.baseColor.length >= 3) {
      r = mat.visual.baseColor[0];
      g = mat.visual.baseColor[1];
      b = mat.visual.baseColor[2];
      metallic = mat.visual.metallic;
      roughness = mat.visual.roughness;
    }
    return [
      {
        label: Path.of(path).name(),
        vertices: mesh.vertices,
        normals: mesh.normals,
        indices: mesh.indices,
        edgeSegments: mesh.edgeSegments,
        vertexCount: mesh.vertexCount,
        indexCount: mesh.indexCount,
        r: r,
        g: g,
        b: b,
        metallic: metallic,
        roughness: roughness
      }
    ];
  }
}
