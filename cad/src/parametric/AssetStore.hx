package materia.cad.parametric;

import materia.cad.Shape;
import materia.cad.ir.FeatureGraphProgram.FeatureGraphImportedMesh;
import materia.cad.ir.PartFeatureSemantics;
import std.collections.ReadonlyArray;
import std.crypto.Sha256;
import std.fs.Files;
import std.fs.Path;
import std.thread.Guarded;

/** Resolver callback mapping `(assetRef, expectedSha256, format)` to a local file path. */
typedef AssetPathResolver = (asset:String, sha256:String, format:String) -> Result<String, String>;

/**
 * Explicit, thread-safe, content-addressed store for external geometry assets (`STEP`, `BREP`, `STL`).
 *
 * Replaces global mutable resolver state with explicit ordered resolvers (explicit maps/callbacks,
 * project-relative directories, local cache directories, supplier libraries) and provides:
 * - Deterministic SHA-256 verification before import,
 * - Thread-safe OCCT `Shape` caching (returning owned `cloneShape()` copies; disposed on `close()`),
 * - Thread-safe `sha256`-keyed pre-tessellated watertight `FeatureGraphImportedMesh` caching for
 *   60fps Manifold fast-preview evaluation.
 */
class AssetStore implements std.Disposable {
  final resolvers:Array<AssetPathResolver>;
  final shapeCache:Guarded<Map<String, Shape>>;
  final meshCache:Guarded<Map<String, FeatureGraphImportedMesh>>;
  var closed:Bool = false;

  public function new(?resolvers:Array<AssetPathResolver>, final allowDirectPath:Bool = true) {
    this.resolvers = resolvers != null ? resolvers.copy() : [];
    this.shapeCache = Guarded(Map());
    this.meshCache = Guarded(Map());
  }

  /** Empty store that resolves only existing direct file paths (unless `allowDirectPath = false`). */
  public static function empty(allowDirectPath:Bool = true):AssetStore return AssetStore([], allowDirectPath);

  /** Store backed by an explicit map of `assetRef` or `sha256` -> local file path. */
  public static function fromMap(entries:Map<String, String>, allowDirectPath:Bool = true):AssetStore {
    final snapshot = Map<String, String>();
    for (k => v in entries) snapshot.set(k, v);
    return AssetStore([(asset, sha, _fmt) -> {
      final byAsset = snapshot.get(asset);
      if (byAsset != null) return Ok(byAsset);
      final bySha = snapshot.get(sha);
      if (bySha != null) return Ok(bySha);
      return Err('asset "$asset" ($sha) not in map');
    }], allowDirectPath);
  }

  /** Store backed by a single explicit `(asset) -> Result<String, String>` callback. */
  public static function fromPathResolver(resolve:(String) -> Result<String, String>,
      allowDirectPath:Bool = true):AssetStore {
    return AssetStore([(asset, _sha, _fmt) -> resolve(asset)], allowDirectPath);
  }

  /** Store backed by a single explicit `(asset, sha256, format) -> Result<String, String>` callback. */
  public static function fromResolver(resolve:AssetPathResolver, allowDirectPath:Bool = true):AssetStore {
    return AssetStore([resolve], allowDirectPath);
  }

  /** Store resolving relative asset paths and `<sha256>.<ext>` cache files inside `baseDir`. */
  public static function fromDirectory(baseDir:String, allowDirectPath:Bool = true):AssetStore {
    return AssetStore([directoryResolver(baseDir)], allowDirectPath);
  }

  /** Store resolving relative asset paths and `<sha256>.<ext>` cache files across ordered `dirs`. */
  public static function fromDirectories(dirs:ReadonlyArray<String>, allowDirectPath:Bool = true):AssetStore {
    return AssetStore([for (dir in dirs) directoryResolver(dir)], allowDirectPath);
  }

  /** Return a new store appending `resolver` after this store's resolvers (independent caches). */
  public function withResolver(resolver:AssetPathResolver):AssetStore {
    final next = resolvers.copy();
    next.push(resolver);
    return AssetStore(next, allowDirectPath);
  }

  /** Return a new store appending directory lookup in `baseDir` (relative paths + `<sha256>.<ext>`). */
  public function withDirectory(baseDir:String):AssetStore return withResolver(directoryResolver(baseDir));

  /** Return a new store appending supplier library `<rootDir>/cad/assets/<sha256>.<ext>` lookup. */
  public function withSupplierLibrary(libraryName:String, rootDir:String):AssetStore {
    final expectedName = libraryName.trim();
    return withResolver((asset, sha, fmt) -> {
      if (asset != expectedName) return Err('not library "$expectedName"');
      final ext = formatExtension(fmt);
      final candidate = Path.of(rootDir).join("cad").join("assets").join('$sha.$ext').toString();
      if (isReadableFile(candidate)) return Ok(candidate);
      return Err('supplier library "$expectedName" missing $candidate');
    });
  }

  /** Pre-register a watertight mesh for `sha256` (optionally scoped to `solidIndex >= 0`). */
  public function registerMesh(sha256:String, mesh:FeatureGraphImportedMesh, solidIndex:Int = -1):Void {
    final key = meshKey(sha256.trim().toLowerCase(), solidIndex);
    meshCache.with(cache -> cache.set(key, mesh));
  }

  /** Look up a previously cached or registered mesh without triggering OCCT import. */
  public function cachedMesh(sha256:String, solidIndex:Int = -1):Null<FeatureGraphImportedMesh> {
    final sha = sha256.trim().toLowerCase();
    return meshCache.with(cache -> cache.get(meshKey(sha, solidIndex)));
  }

  /** Resolve `(asset, sha256, format)` across ordered resolvers into a readable local file path. */
  public function resolvePath(asset:String, sha256:String, format:String = "step"):Result<String, String> {
    final trimmedAsset = asset.trim();
    if (trimmedAsset == "") return Err("Asset reference must not be empty");
    final expectedSha = sha256.trim().toLowerCase();
    final normFmt = try PartFeatureSemantics.normalizeImportFormat(format);

    var lastErr:Null<String> = null;
    for (resolver in resolvers) {
      switch resolver(trimmedAsset, expectedSha, normFmt) {
        case Ok(candidate) if (candidate.trim() != ""):
          if (isReadableFile(candidate)) return Ok(candidate);
          lastErr = 'resolved path "$candidate" does not exist';
        case Ok(_):
          lastErr = 'resolver returned empty path for "$trimmedAsset"';
        case Err(reason):
          lastErr = reason;
      }
    }

    if (allowDirectPath && isReadableFile(trimmedAsset)) {
      return Ok(trimmedAsset);
    }
    return Err('Cannot locate asset "$trimmedAsset" ($expectedSha)'
      + (lastErr != null ? ': $lastErr' : ""));
  }

  /**
   * Resolve, verify exact SHA-256 digest, import (`STEP`/`BREP`/`STL`), cache the verified base
   * OCCT `Shape` by `(sha256, format)`, and return a fresh caller-owned `Shape.cloneShape()`.
   */
  public function loadShape(asset:String, sha256:String, format:String = "step"):Result<Shape, String> {
    if (closed) return Err("AssetStore is closed");
    final expectedSha = sha256.trim().toLowerCase();
    if (!PartFeatureSemantics.isHexSha256(expectedSha)) {
      return Err('Invalid SHA-256 digest "$sha256" for asset "$asset"');
    }
    final normFmt = try PartFeatureSemantics.normalizeImportFormat(format);
    final cacheKey = '$expectedSha|$normFmt';

    final existing = shapeCache.with(cache -> {
      final hit = cache.get(cacheKey);
      hit != null && !hit.isClosed() ? hit.cloneShape() : null;
    });
    if (existing != null) return Ok(existing);

    final resolvedPath = try resolvePath(asset, expectedSha, normFmt);
    final bytes = switch Files.read(resolvedPath) {
      case Ok(b): b;
      case Err(error): return Err('Asset "$asset" could not be read at "$resolvedPath": $error');
    };
    final actualSha = Sha256.digest(bytes).toHex().toLowerCase();
    if (actualSha != expectedSha) {
      return Err('Asset "$asset" SHA-256 mismatch: expected $expectedSha, got $actualSha');
    }

    final imported = switch normFmt {
      case "step":
        switch Shape.tryImportStep(resolvedPath) {
          case Ok(s): s;
          case Err(e): return Err('Failed to import STEP asset "$resolvedPath": ${e.message}');
        };
      case "brep":
        switch Shape.tryImportBrep(resolvedPath) {
          case Ok(s): s;
          case Err(e): return Err('Failed to import BREP asset "$resolvedPath": ${e.message}');
        };
      case "stl":
        switch Shape.tryImportStl(resolvedPath) {
          case Ok(s): s;
          case Err(e): return Err('Failed to import STL asset "$resolvedPath": ${e.message}');
        };
      default:
        return Err('Unsupported asset format "$format"');
    };

    if (imported.subshapeCount(CadKit.ShapeKind.Solid) == 0
      || CadKit.shapeValidChecked(imported.borrowHandle()) == 0) {
      imported.close();
      return Err('Asset "$asset" ($expectedSha) contains no valid solid');
    }

    final ownedClone = shapeCache.with(cache -> {
      if (closed) {
        return imported;
      }
      final raceHit = cache.get(cacheKey);
      if (raceHit != null && !raceHit.isClosed()) {
        imported.close();
        return raceHit.cloneShape();
      }
      cache.set(cacheKey, imported);
      return imported.cloneShape();
    });
    return Ok(ownedClone);
  }

  /**
   * Load or return a `sha256`-cached watertight indexed triangle mesh for Manifold fast-preview
   * (`CAD_FEATURE_OP_IMPORT_MESH`). On cache miss, imports once via OCCT, selects `solidIndex`
   * when `>= 0`, tessellates into flat `xyz` + `indices`, caches by `(sha256, solidIndex)`, and
   * releases all temporary OCCT handles deterministically.
   */
  public function loadTessellatedMesh(asset:String, sha256:String, format:String = "step",
      solidIndex:Int = -1, linearDeflection:Float = 0.2,
      angularDeflection:Float = 0.5):Result<FeatureGraphImportedMesh, String> {
    if (closed) return Err("AssetStore is closed");
    final expectedSha = sha256.trim().toLowerCase();
    final key = meshKey(expectedSha, solidIndex);
    final hit = meshCache.with(cache -> cache.get(key));
    if (hit != null) return Ok(hit);

    final whole = try loadShape(asset, expectedSha, format);
    defer whole.close();

    final target:Shape = if (solidIndex >= 0) {
      final count = whole.subshapeCount(CadKit.ShapeKind.Solid);
      if (solidIndex >= count) {
        return Err('Asset "$asset" ($expectedSha) has $count solid(s); requested solid index $solidIndex is out of range');
      }
      whole.subshape(CadKit.ShapeKind.Solid, solidIndex);
    } else {
      whole.cloneShape();
    };
    defer target.close();

    final mesh = target.tessellate(linearDeflection, angularDeflection);
    final buffers = try PreparedManifoldGraph.extractMeshBuffers(mesh);
    final importedMesh = FeatureGraphImportedMesh(expectedSha, buffers.xyz, buffers.indices);
    meshCache.with(cache -> cache.set(key, importedMesh));
    return Ok(importedMesh);
  }

  /** Close all cached OCCT shape handles (idempotent). */
  public function close():Void {
    if (closed) return;
    closed = true;
    shapeCache.with(cache -> {
      for (shape in cache) {
        if (!shape.isClosed()) shape.close();
      }
      cache.clear();
    });
    meshCache.with(cache -> cache.clear());
  }

  public function dispose():Void close();

  static function meshKey(sha256:String, solidIndex:Int):String
    return solidIndex >= 0 ? '$sha256#$solidIndex' : sha256;

  static function formatExtension(normFmt:String):String return switch normFmt {
    case "brep": "brep";
    case "stl": "stl";
    default: "step";
  };

  static function directoryResolver(baseDir:String):AssetPathResolver {
    return (asset, sha, fmt) -> {
      final direct = Path.of(baseDir).join(asset).toString();
      if (isReadableFile(direct)) return Ok(direct);
      final ext = formatExtension(fmt);
      final bySha = Path.of(baseDir).join('$sha.$ext').toString();
      if (isReadableFile(bySha)) return Ok(bySha);
      return Err('not found in "$baseDir"');
    };
  }

  static function isReadableFile(path:String):Bool {
    return switch Files.metadata(path) {
      case Ok(meta): meta.isFile();
      case Err(_): false;
    };
  }
}
