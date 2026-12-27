package bimkit.geometry;

import archkit.OpeningBlueprint;
import bimkit.core.Building;
import bimkit.core.Opening;
import bimkit.core.PadFooting;
import bimkit.core.PolygonRoom.PolygonPart;
import bimkit.core.Roof;
import bimkit.core.RoofTrim;
import bimkit.core.Slab;
import bimkit.core.Stair;
import bimkit.core.Storey;
import bimkit.core.StripFoundation;
import bimkit.core.Wall;
import bimkit.core.WallHead;
import cadkit.Geometry;
import cadkit.Mesh;
import cadkit.modeling.Vector;
import cadkit.parametric.BlueprintCompiler;
import cadkit.parametric.BlueprintCompiler.FastPreviewMesh;
import cadkit.parametric.CompiledBlueprintCache;
import cadkit.parametric.Document;
import componentkit.Blueprint;
import componentkit.BlueprintHash;
import std.collections.ReadonlyArray;
import std.expression.Value;

private typedef HostedOpeningPlacement = {
  final wallDepth:Float;
  final ox:Float;
  final oy:Float;
  final oz:Float;
  final xDir:Vector;
  final contentKey:String;
}

private typedef HostedOpeningContext = {
  final circularSegments:Int;
  final includeOpeningParts:Bool;
  final cache:Null<FastPreviewCache>;
  final blueprintCache:Null<CompiledBlueprintCache>;
  final buildOrCache:(String, String, () -> Result<MeshExecOutput, String>,
    ? () -> Null<{ox:Float, oy:Float, oz:Float, sx:Float, sy:Float, sz:Float}>,
    ? () -> Result<MeshExecOutput, String>) -> Void;
  final openingParts:Map<String, Map<String, PreviewMeshEntry>>;
}

/** Geometry backend that produced a `PreviewMeshEntry`. */
enum PreviewBackend {
  Manifold;
  AnalyticBox;
  OcctFallback;
}

/** World-space triangle mesh and summary for one AEC element in fast-preview mode. */
struct PreviewMeshEntry {
  public final id:String;
  public final mesh:Mesh;
  public final bounds:CadKit.Bounds;
  public final volume:Float;
  public final triangleCount:Int;
  public final watertight:Bool;
  public final backend:PreviewBackend;
  public final contentKey:String;
}

/** Build summary statistics for a `FastPreviewModel` snapshot. */
struct FastPreviewStats {
  public final totalEntries:Int;
  public final manifoldEntries:Int;
  public final analyticBoxEntries:Int;
  public final occtFallbackEntries:Int;
  public final cacheHits:Int;
  public final totalTriangles:Int;
}

/**
 * Reusable pure-Haxe cache for Manifold fast-preview meshes across interactive drag frames.
 *
 * Stores only Haxe-owned `PreviewMeshEntry` and `FastPreviewMesh` snapshots (`std.bytes.Bytes`
 * buffers) with zero lingering native CadKit handles.
 */
class FastPreviewCache {
  final elements = Map<String, PreviewMeshEntry>();
  final openingBuckets = Map<String, Map<String, PreviewMeshEntry>>();
  final blueprints:Map<String, FastPreviewMesh>;
  final ownsBlueprints:Bool;

  public private(set) var hits:Int = 0;
  public private(set) var misses:Int = 0;

  public function new(?sharedBlueprints:Map<String, FastPreviewMesh>) {
    this.ownsBlueprints = sharedBlueprints == null;
    this.blueprints = sharedBlueprints ?? Map<String, FastPreviewMesh>();
  }

  /** Create a sibling cache with isolated element IDs that shares this cache's content-hashed blueprint meshes. */
  public function withSharedBlueprints():FastPreviewCache return FastPreviewCache(blueprints);

  public function size():Int {
    var count = 0;
    for (_ in elements.keys()) count++;
    return count;
  }

  public function blueprintCacheSize():Int {
    var count = 0;
    for (_ in blueprints.keys()) count++;
    return count;
  }

  public function resetStats():Void {
    hits = 0;
    misses = 0;
  }

  public function clear():Void {
    elements.clear();
    openingBuckets.clear();
    if (ownsBlueprints) blueprints.clear();
  }

  /** Retain only cached element entries whose IDs are in `activeIds`. Returns evicted count. */
  public function retainIds(activeIds:Map<String, Bool>):Int {
    final stale:Array<String> = [];
    for (id in elements.keys()) {
      if (!activeIds.exists(id)) stale.push(id);
    }
    for (id in stale) {
      elements.remove(id);
      openingBuckets.remove(id);
    }
    return stale.length;
  }

  internal function getElement(id:String, contentKey:String):Null<PreviewMeshEntry> {
    final cached = elements.get(id);
    if (cached != null && cached.contentKey == contentKey) {
      hits++;
      return cached;
    }
    misses++;
    return null;
  }

  internal function putElement(entry:PreviewMeshEntry):Void {
    elements.set(entry.id, entry);
  }

  internal function getOpeningBuckets(id:String, contentKey:String):Null<Map<String, PreviewMeshEntry>> {
    final cached = openingBuckets.get(id);
    if (cached == null) return null;
    for (part in cached) {
      if (part.contentKey == contentKey) return cached;
      return null;
    }
    return null;
  }

  internal function putOpeningBuckets(id:String, buckets:Map<String, PreviewMeshEntry>):Void {
    openingBuckets.set(id, buckets);
  }

  internal function getBlueprint(key:String):Null<FastPreviewMesh> {
    final cached = blueprints.get(key);
    if (cached != null) {
      hits++;
      return cached;
    }
    misses++;
    return null;
  }

  internal function putBlueprint(key:String, preview:FastPreviewMesh):Void {
    blueprints.set(key, preview);
  }
}

private typedef MeshExecOutput = {
  final mesh:Mesh;
  final bounds:CadKit.Bounds;
  final volume:Float;
  final triangleCount:Int;
  final watertight:Bool;
}

private typedef Point2D = {
  final x:Float;
  final y:Float;
}

/** Flat POD command-buffer builder targeting CadKit's Manifold FeatureGraph C ABI. */
private class ManifoldGraphBuilder {
  static inline final OP_BOX = 1;
  static inline final OP_CYLINDER = 2;
  static inline final OP_FUSE = 4;
  static inline final OP_CUT = 5;
  static inline final OP_COMMON = 6;
  static inline final OP_TRANSLATE = 7;
  static inline final OP_TRANSFORM = 8;
  static inline final OP_EXTRUDE = 12;
  static inline final NO_INPUT = -1;

  public final ops:Array<CadKit.FeatureOp> = [];
  public final profileXy:Array<Float> = [];
  public final profileLoopCounts:Array<Int> = [];

  public function new() {}

  function pushOp(opcode:Int, target:Int = NO_INPUT, tool:Int = NO_INPUT):CadKit.FeatureOp {
    final op = CadKit.FeatureOp();
    op.set_opcode(opcode);
    op.set_flags(0);
    op.set_target(target);
    op.set_tool(tool);
    ops.push(op);
    return op;
  }

  public function box(ox:Float, oy:Float, oz:Float, sx:Float, sy:Float, sz:Float):Int {
    final idx = ops.length;
    final op = pushOp(OP_BOX);
    op.set_a(Geometry.vec3(ox, oy, oz));
    op.set_b(Geometry.vec3(sx, sy, sz));
    return idx;
  }

  public function cylinder(origin:{x:Float, y:Float, z:Float}, axis:{x:Float, y:Float, z:Float},
      fromVal:Float, toVal:Float, radius:Float):Int {
    final idx = ops.length;
    final op = pushOp(OP_CYLINDER);
    op.set_a(Geometry.vec3(origin.x, origin.y, origin.z));
    op.set_b(Geometry.vec3(axis.x, axis.y, axis.z));
    op.set_p0(fromVal);
    op.set_p1(toVal);
    op.set_p2(radius);
    return idx;
  }

  public function fuse(first:Int, second:Int):Int {
    final idx = ops.length;
    _ = pushOp(OP_FUSE, first, second);
    return idx;
  }

  public function cut(first:Int, second:Int):Int {
    final idx = ops.length;
    _ = pushOp(OP_CUT, first, second);
    return idx;
  }

  public function common(first:Int, second:Int):Int {
    final idx = ops.length;
    _ = pushOp(OP_COMMON, first, second);
    return idx;
  }

  public function translate(source:Int, dx:Float, dy:Float, dz:Float):Int {
    final idx = ops.length;
    final op = pushOp(OP_TRANSLATE, source);
    op.set_a(Geometry.vec3(dx, dy, dz));
    return idx;
  }

  public function transform(source:Int, ox:Float, oy:Float, oz:Float, xDir:Vector, zDir:Vector):Int {
    final idx = ops.length;
    final op = pushOp(OP_TRANSFORM, source);
    op.set_a(Geometry.vec3(ox, oy, oz));
    op.set_b(Geometry.vec3(xDir.x, xDir.y, xDir.z));
    op.set_c(Geometry.vec3(zDir.x, zDir.y, zDir.z));
    return idx;
  }

  public function extrude(ox:Float, oy:Float, oz:Float, xDir:Vector, zDir:Vector,
      height:Float, rawLoop:Array<Point2D>):Int {
    final loop = cleanLoop2D(rawLoop);
    if (loop == null || !Math.isFinite(height) || Math.abs(height) <= 1e-9) return -1;
    final loopOffset = profileLoopCounts.length;
    for (p in loop) {
      profileXy.push(p.x);
      profileXy.push(p.y);
    }
    profileLoopCounts.push(loop.length);
    final idx = ops.length;
    final op = pushOp(OP_EXTRUDE);
    op.set_a(Geometry.vec3(ox, oy, oz));
    op.set_b(Geometry.vec3(xDir.x, xDir.y, xDir.z));
    op.set_c(Geometry.vec3(zDir.x, zDir.y, zDir.z));
    op.set_p0(height);
    op.set_profileLoopOffset(loopOffset);
    op.set_profileLoopCount(1);
    return idx;
  }

  /**
   * Lower a vertical extrusion (`(0, 0, dz)`) of a 3D planar polygon (horizontal or sloped)
   * matching `Materialize.verticalPanel`.
   */
  public function verticalPanel(points:Array<Vector>, dz:Float):Int {
    if (points.length < 3 || !Math.isFinite(dz) || Math.abs(dz) <= 1e-9) return -1;
    var minZ = points[0].z;
    var maxZ = points[0].z;
    for (p in points) {
      if (p.z < minZ) minZ = p.z;
      if (p.z > maxZ) maxZ = p.z;
    }
    final xyLoop = [for (p in points) {x: p.x, y: p.y}];
    if (maxZ - minZ <= 1e-6) {
      return extrude(0.0, 0.0, minZ, Vector.X(), Vector.Z(), dz, xyLoop);
    }

    // Sloped planar polygon: compute plane normal with n.z > 0 via Newell's method.
    var nx = 0.0;
    var ny = 0.0;
    var nz = 0.0;
    for (i in 0...points.length) {
      final a = points[i];
      final b = points[(i + 1) % points.length];
      nx += (a.y - b.y) * (a.z + b.z);
      ny += (a.z - b.z) * (a.x + b.x);
      nz += (a.x - b.x) * (a.y + b.y);
    }
    final len = Math.sqrt(nx * nx + ny * ny + nz * nz);
    if (!Math.isFinite(len) || len <= 1e-12) return -1;
    nx /= len;
    ny /= len;
    nz /= len;
    if (nz < 0.0) {
      nx = -nx;
      ny = -ny;
      nz = -nz;
    }
    if (nz <= 1e-6) return -1;

    final p0 = points[0];
    var maxRadius = 0.0;
    for (p in points) {
      final dx = p.x - p0.x;
      final dy = p.y - p0.y;
      final ddz = p.z - p0.z;
      final r = Math.sqrt(dx * dx + dy * dy + ddz * ddz);
      if (r > maxRadius) maxRadius = r;
    }

    final zLo = Math.min(minZ, minZ + dz) - 10.0;
    final zHi = Math.max(maxZ, maxZ + dz) + 10.0;
    final prism = extrude(0.0, 0.0, zLo, Vector.X(), Vector.Z(), zHi - zLo, xyLoop);
    if (prism < 0) return -1;

    final normalThickness = Math.abs(dz) * nz;
    if (normalThickness <= 1e-9) return -1;
    final span = maxRadius * 2.0 + Math.abs(dz) + 200.0;
    final slabZStart = dz >= 0.0 ? 0.0 : -normalThickness;
    final rawSlab = box(-span, -span, slabZStart, span * 2.0, span * 2.0, normalThickness);
    final normal = Vector(nx, ny, nz);
    final xAxis = canonicalPerpendicularX(normal);
    final tiltedSlab = transform(rawSlab, p0.x, p0.y, p0.z, xAxis, normal);
    return common(prism, tiltedSlab);
  }

  public function execute(outputOpIndex:Int = -1, circularSegments:Int = 0):Result<MeshExecOutput, String> {
    if (ops.length == 0) return Err("Empty Manifold feature graph");
    try {
      if (profileLoopCounts.length == 0) {
        final out = CadKit.featureGraphExecuteManifoldMeshChecked(ops, outputOpIndex, 0, circularSegments);
        defer out.out_mesh.close();
        final mesh = Mesh.fromNativeHandle(out.out_mesh.borrow());
        final summary = out.out_summary;
        return Ok({
          mesh: mesh,
          bounds: summary.get_bounds(),
          volume: summary.get_volume(),
          triangleCount: summary.get_triangleCount(),
          watertight: summary.get_watertight() != 0
        });
      }
      final profileLoops:Array<CadKit.FeatureProfileLoop> = [];
      for (count in profileLoopCounts) {
        final loop = CadKit.FeatureProfileLoop();
        loop.set_vertexCount(count);
        loop.set_reserved(0);
        loop.set_stationZ(0.0);
        profileLoops.push(loop);
      }
      final out = CadKit.featureGraphExecuteManifoldMeshWithProfilesChecked(ops, profileXy, profileLoops, [],
        outputOpIndex, 0, circularSegments);
      defer out.out_mesh.close();
      final mesh = Mesh.fromNativeHandle(out.out_mesh.borrow());
      final summary = out.out_summary;
      return Ok({
        mesh: mesh,
        bounds: summary.get_bounds(),
        volume: summary.get_volume(),
        triangleCount: summary.get_triangleCount(),
        watertight: summary.get_watertight() != 0
      });
    } catch (error:Exception) {
      return Err(error.message);
    }
  }

  public static function canonicalPerpendicularX(zDir:Vector):Vector {
    final len = Math.sqrt(zDir.x * zDir.x + zDir.y * zDir.y + zDir.z * zDir.z);
    if (len <= 1e-12) return Vector.X();
    final dzx = zDir.x / len;
    final dzy = zDir.y / len;
    final dzz = zDir.z / len;
    final helper = Math.abs(dzz) < 0.9 ? Vector.Z() : Vector.X();
    final dot = helper.x * dzx + helper.y * dzy + helper.z * dzz;
    final px = helper.x - dzx * dot;
    final py = helper.y - dzy * dot;
    final pz = helper.z - dzz * dot;
    final pLen = Math.sqrt(px * px + py * py + pz * pz);
    return pLen <= 1e-12 ? Vector.X() : Vector(px / pLen, py / pLen, pz / pLen);
  }

  public static function cleanLoop2D(points:Array<Point2D>):Null<Array<Point2D>> {
    if (points.length < 3) return null;
    final cleaned:Array<Point2D> = [];
    for (p in points) {
      if (!Math.isFinite(p.x) || !Math.isFinite(p.y)) return null;
      if (cleaned.length > 0) {
        final prev = cleaned[cleaned.length - 1];
        final dx = p.x - prev.x;
        final dy = p.y - prev.y;
        if (dx * dx + dy * dy <= 1e-12) continue;
      }
      cleaned.push(p);
    }
    while (cleaned.length > 2) {
      final first = cleaned[0];
      final last = cleaned[cleaned.length - 1];
      final dx = last.x - first.x;
      final dy = last.y - first.y;
      if (dx * dx + dy * dy <= 1e-12) cleaned.pop();
      else break;
    }
    if (cleaned.length < 3) return null;
    var twiceArea = 0.0;
    for (i in 0...cleaned.length) {
      final a = cleaned[i];
      final b = cleaned[(i + 1) % cleaned.length];
      twiceArea += a.x * b.y - b.x * a.y;
    }
    if (!Math.isFinite(twiceArea) || Math.abs(twiceArea) <= 1e-9) return null;
    return cleaned;
  }
}

/**
 * Opt-in Manifold fast-preview mesh model for `bimkit.core.Building`.
 *
 * Uses CadKit's Manifold FeatureGraph C ABI to build watertight preview meshes for walls
 * (with rectangular opening cutouts and roof heads), slabs (with threshold pockets), roofs,
 * roof trim, beams, columns, foundations, stairs, polygon parts, and eligible ADR-006
 * opening/cabinet blueprints — falling back cleanly to exact OCCT tessellation or analytic
 * bounding boxes for shapes Manifold cannot lower yet.
 *
 * Exact OCCT `LiveModel` remains the authoritative path for commit, IFC4 export, and
 * `SolidClashReview`.
 */
class FastPreviewModel {
  public static inline final PART_INFILL = "infill";
  public static inline final PART_FRAME = "frame";
  public static inline final PART_TRIM = "trim";
  public static inline final PART_THRESHOLD = "threshold";
  public static inline final PART_CASING = "casing";

  function new(public final building:Building, public final entries:Map<String, PreviewMeshEntry>,
      public final openingParts:Map<String, Map<String, PreviewMeshEntry>>, public final orderedIds:Array<String>,
      public final stats:FastPreviewStats) {}

  public function get(id:String):Null<PreviewMeshEntry> return entries.get(id);

  public function has(id:String):Bool return entries.exists(id);

  public function boundsOf(id:String):Null<CadKit.Bounds> {
    final entry = entries.get(id);
    return entry?.bounds;
  }

  /** Per-material opening bucket mesh (`infill`, `frame`, `trim`, `threshold`, `casing`), if built. */
  public function openingPart(openingId:String, partName:String):Null<PreviewMeshEntry> {
    final parts = openingParts.get(openingId);
    return parts?.get(partName);
  }

  public function all():Array<PreviewMeshEntry> return [for (id in orderedIds) entries.get(id)]
    .filter(e -> e != null)
    .map(e -> e ?? throw Exception("Unreachable null entry"));

  /**
   * Compile an eligible ADR-006 `Blueprint` (window, door, kitchen cabinet, or lowerable part)
   * directly into a Manifold `FastPreviewMesh`, with optional cache deduplication.
   */
  public static function previewBlueprint(blueprint:Blueprint, ?cache:FastPreviewCache,
      circularSegments:Int = 0):Result<FastPreviewMesh, String> {
    final key = '${BlueprintHash.digest(blueprint)}:$circularSegments';
    if (cache != null) {
      final hit = cache.getBlueprint(key);
      if (hit != null) return Ok(hit);
    }
    final compiled = try BlueprintCompiler.compileFastPreviewMesh(blueprint, circularSegments, false);
    cache?.putBlueprint(key, compiled);
    return Ok(compiled);
  }

  /**
   * Build a Manifold fast-preview model for `building` without allocating an OCCT `Document`
   * on supported geometry. Pass `cache` across interactive drag frames to skip rebuilding
   * unchanged elements, and pass `includeOpeningParts = true` when rendering per-material
   * opening sub-parts (`infill`, `frame`, `trim`, `threshold`, `casing`) in `EditorScene`.
   */
  public static function build(building:Building, ?cache:FastPreviewCache, ?fallbackLive:LiveModel,
      circularSegments:Int = 0, includeOpeningParts:Bool = false,
      ?blueprintCache:CompiledBlueprintCache):FastPreviewModel {
    final index = GeometryIndex(building);
    final entries = Map<String, PreviewMeshEntry>();
    final openingParts = Map<String, Map<String, PreviewMeshEntry>>();
    final orderedIds:Array<String> = [];
    final activeIds = Map<String, Bool>();
    final fallbackIndex = fallbackLive == null ? null : GeometryIndex(fallbackLive.building);

    var manifoldCount = 0;
    var analyticCount = 0;
    var occtFallbackCount = 0;
    var cacheHits = 0;
    var totalTriangles = 0;

    function record(entry:PreviewMeshEntry, fromCache:Bool):Void {
      entries.set(entry.id, entry);
      activeIds.set(entry.id, true);
      orderedIds.push(entry.id);
      totalTriangles += entry.triangleCount;
      if (fromCache) cacheHits++;
      switch entry.backend {
        case Manifold: manifoldCount++;
        case AnalyticBox: analyticCount++;
        case OcctFallback: occtFallbackCount++;
      }
    }

    function lookupFallback(id:String):Null<MeshExecOutput> {
      final live = fallbackLive;
      final liveIdx = fallbackIndex;
      if (live == null || liveIdx == null) return null;
      if (!index.same(liveIdx, id)) return null;
      try {
        final shape = live.element(id).shape();
        final mesh = shape.tessellate(0.5, 0.75);
        return {
          mesh: mesh,
          bounds: shape.bounds(),
          volume: shape.volume(),
          triangleCount: (mesh.indexCount / 3).toInt(),
          watertight: shape.hasSolidBoundary()
        };
      } catch (_:Exception) {
        return null;
      }
    }

    function buildOrCache(id:String, contentKey:String, buildManifold:() -> Result<MeshExecOutput, String>,
        ?analyticFallback:() -> Null<{ox:Float, oy:Float, oz:Float, sx:Float, sy:Float, sz:Float}>,
        ?occtSingleFallback:() -> Result<MeshExecOutput, String>):Void {
      final fullKey = '$contentKey:seg=$circularSegments';
      if (cache != null) {
        final cached = cache.getElement(id, fullKey);
        if (cached != null) {
          record(cached, true);
          return;
        }
      }
      if (buildManifold() is Ok(out)) {
        final entry = makeEntry(id, out, Manifold, fullKey);
        cache?.putElement(entry);
        record(entry, false);
        return;
      }
      final liveFallback = lookupFallback(id);
      if (liveFallback != null) {
        final entry = makeEntry(id, liveFallback, OcctFallback, fullKey);
        cache?.putElement(entry);
        record(entry, false);
        return;
      }
      if (occtSingleFallback != null) {
        if (occtSingleFallback() is Ok(out)) {
          final entry = makeEntry(id, out, OcctFallback, fullKey);
          cache?.putElement(entry);
          record(entry, false);
          return;
        }
      }
      if (analyticFallback != null) {
        final boxSpec = analyticFallback();
        if (boxSpec != null) {
          if (executeAnalyticBox(boxSpec.ox, boxSpec.oy, boxSpec.oz, boxSpec.sx, boxSpec.sy, boxSpec.sz) is Ok(out)) {
            final entry = makeEntry(id, out, AnalyticBox, fullKey);
            cache?.putElement(entry);
            record(entry, false);
            return;
          }
        }
      }
    }

    // 1. Foundations (pads, raft, strip)
    for (pad in building.pads) {
      buildOrCache(pad.id, pad.key(), () -> buildConcrete(pad.parts, null, circularSegments),
        () -> concreteBounds(pad.parts, null));
    }
    final raft = building.raft;
    if (raft != null) {
      buildOrCache(raft.id, raft.key(), () -> buildConcrete(raft.parts, null, circularSegments),
        () -> concreteBounds(raft.parts, null));
    }
    final strip = building.foundation;
    if (strip != null) {
      buildOrCache(strip.id, strip.key(), () -> buildConcrete(strip.boxes, strip, circularSegments),
        () -> concreteBounds(strip.boxes, strip));
    }

    // 2. Stairs
    for (s in building.stairs) {
      for (group in s.groups) {
        final id = s.spec.id + group;
        final key = 'stair:${s.shapeKey()}:$group:${s.spec.x}:${s.spec.y}:${s.bottom}';
        buildOrCache(id, key, () -> buildStair(s, group, circularSegments), null,
          () -> occtStairFallback(s, group));
      }
    }

    // 3. Roofs & Roof trim
    for (r in building.roofs) {
      final key = 'roof:${r.shapeKey()}:${r.west}:${r.south}:${r.low}';
      buildOrCache(r.spec.id, key, () -> buildRoof(r, circularSegments),
        () -> {
          ox: r.west, oy: r.south, oz: r.low,
          sx: Math.max(1.0, r.east - r.west),
          sy: Math.max(1.0, r.north - r.south),
          sz: Math.max(1.0, r.rise + r.spec.thickness)
        },
        () -> occtRoofFallback(r));
      for (part in r.trim) {
        buildOrCache(part.id, part.key(), () -> buildRoofTrim(r, part, circularSegments), null,
          () -> occtRoofTrimFallback(r, part));
      }
    }

    // 4. Beams & Columns
    for (b in building.beams) {
      final key = 'beam:${b.left}:${b.south}:${b.bottom}:${b.sizeX()}:${b.sizeY()}:${b.spec.depth}';
      buildOrCache(b.spec.id, key,
        () -> executeAnalyticBox(b.left, b.south, b.bottom, b.sizeX(), b.sizeY(), b.spec.depth));
    }
    for (c in building.columns) {
      final key = 'column:${c.left()}:${c.south()}:${c.bottom}:${c.width}:${c.depth}:${c.height}';
      buildOrCache(c.id, key,
        () -> executeAnalyticBox(c.left(), c.south(), c.bottom, c.width, c.depth, c.height));
    }

    // 5. Storeys: polygon parts, slabs, walls, and hosted blueprint openings
    final openingCtx:HostedOpeningContext = {
      circularSegments: circularSegments,
      includeOpeningParts: includeOpeningParts,
      cache: cache,
      blueprintCache: blueprintCache,
      buildOrCache: buildOrCache,
      openingParts: openingParts
    };
    for (level in building.storeys) {
      for (part in building.polygonParts(level)) {
        buildOrCache(part.id, part.key(), () -> buildPolygonPart(part, circularSegments), null,
          () -> occtPolygonPartFallback(part));
        final origin = part.point(0.0, -part.depth * 0.5);
        final xDir = Vector(part.ux(), part.uy(), 0.0);
        for (o in part.openings) {
          final ox = origin.x + part.ux() * o.along;
          final oy = origin.y + part.uy() * o.along;
          final oz = part.bottom + o.sill;
          final openKey = 'poly-open:${part.key()}:${o.id}:${o.layoutKey(part.depth)}:$ox:$oy:$oz';
          buildHostedOpening(o, {wallDepth: part.depth, ox: ox, oy: oy, oz: oz, xDir: xDir, contentKey: openKey},
            openingCtx);
        }
      }

      for (panel in level.slabs) {
        final s = panel.part;
        final key =
          'slab:${s.x}:${s.y}:${level.elevation}:${s.width}:${s.depth}:${panel.thickness}:${panel.pocketKey()}';
        buildOrCache(panel.id, key, () -> buildSlab(panel, level.elevation, circularSegments),
          () -> {
            ox: s.x * 1.0, oy: s.y * 1.0, oz: (level.elevation - panel.thickness) * 1.0,
            sx: s.width * 1.0, sy: s.depth * 1.0, sz: panel.thickness * 1.0
          });
      }

      for (w in level.walls) {
        final head = Roof.headFor(building, w);
        final wallKey = wallContentKey(w, level, head);
        buildOrCache(w.id, wallKey, () -> buildWall(w, level, head, circularSegments),
          () -> {
            ox: w.left(), oy: w.bottom(), oz: level.elevation * 1.0,
            sx: w.vertical ? w.assembly.thickness * 1.0 : w.span(),
            sy: w.vertical ? w.span() : w.assembly.thickness * 1.0,
            sz: level.clearHeight * 1.0
          });

        final xDir = w.vertical ? Vector.Y() : Vector.X();
        for (o in w.openings) {
          final along = o.along - w.startTrim;
          final ox = w.vertical ? w.right() : w.left() + along;
          final oy = w.vertical ? w.bottom() + along : w.bottom();
          final oz = (level.elevation + o.sill) * 1.0;
          final openKey =
            'open:${w.id}:$ox:$oy:$oz:${w.vertical}:${w.assembly.thickness}:${o.kind}:${o.width}:${o.height}:${o.frame()}:${o.layoutKey(w.assembly.thickness)}';
          buildHostedOpening(o, {
            wallDepth: w.assembly.thickness,
            ox: ox,
            oy: oy,
            oz: oz,
            xDir: xDir,
            contentKey: openKey
          }, openingCtx);
        }
      }
    }

    if (cache != null) _ = cache.retainIds(activeIds);

    final stats = FastPreviewStats(orderedIds.length, manifoldCount, analyticCount, occtFallbackCount,
      cacheHits, totalTriangles);
    return FastPreviewModel(building, entries, openingParts, orderedIds, stats);
  }

  static function makeEntry(id:String, out:MeshExecOutput, backend:PreviewBackend,
      contentKey:String):PreviewMeshEntry {
    return PreviewMeshEntry(id, out.mesh, out.bounds, out.volume, out.triangleCount, out.watertight,
      backend, contentKey);
  }

  static function executeAnalyticBox(ox:Float, oy:Float, oz:Float,
      sx:Float, sy:Float, sz:Float):Result<MeshExecOutput, String> {
    if (!(sx > 0.0 && sy > 0.0 && sz > 0.0)) return Err("Non-positive box size");
    final g = ManifoldGraphBuilder();
    final idx = g.box(ox, oy, oz, sx, sy, sz);
    return g.execute(idx, 0);
  }

  static function wallContentKey(w:Wall, level:Storey, head:Null<WallHead>):String {
    final parts = [
      'wall:${w.left()}:${w.bottom()}:${level.elevation}:${w.vertical}:${w.assembly.thickness}:${w.span()}:${level.clearHeight}:${head?.key ?? ""}'
    ];
    for (o in w.openings) {
      parts.push('${o.along - w.startTrim}:${o.sill}:${o.width}:${o.height}:${o.cutKey()}');
    }
    return parts.join("|");
  }

  static function buildWall(w:Wall, level:Storey, head:Null<WallHead>,
      circularSegments:Int):Result<MeshExecOutput, String> {
    final span = w.span();
    final thickness = w.assembly.thickness * 1.0;
    final height = level.clearHeight * 1.0;
    if (!(span > 0.0 && thickness > 0.0 && height > 0.0)) return Err('Invalid wall dimensions for ${w.id}');

    final g = ManifoldGraphBuilder();
    // Fast path: plain axis-aligned wall without openings or roof head.
    if (w.openings.length == 0 && head == null) {
      final sx = w.vertical ? thickness : span;
      final sy = w.vertical ? span : thickness;
      final idx = g.box(w.left(), w.bottom(), level.elevation * 1.0, sx, sy, height);
      return g.execute(idx, circularSegments);
    }

    var current = g.box(0.0, 0.0, 0.0, span, thickness, height);

    if (head != null) {
      final headOp = appendWallHead(g, w, level.elevation, head);
      if (headOp < 0) return Err('Unable to lower wall head for ${w.id}');
      current = g.fuse(current, headOp);
    }

    for (o in w.openings) {
      current = appendOpeningCut(g, current, o, o.along - w.startTrim, thickness);
    }

    final placed = if (w.vertical) {
      g.transform(current, w.right(), w.bottom(), level.elevation * 1.0, Vector.Y(), Vector.Z());
    } else {
      g.translate(current, w.left(), w.bottom(), level.elevation * 1.0);
    };
    return g.execute(placed, circularSegments);
  }

  static function appendOpeningCut(g:ManifoldGraphBuilder, wallOp:Int, o:Opening, along:Float,
      wallThickness:Float):Int {
    final gap = o.installationGap * 1.0;
    final cutBelow = o.cutBelow();
    final cutW = o.width + 2.0 * gap;
    final cutD = wallThickness + 2.0;
    final cutH = o.height + cutBelow + 2.0 * gap;
    var current = wallOp;
    if (cutW > 0.0 && cutD > 0.0 && cutH > 0.0) {
      final tool = g.box(along - gap, -1.0, o.sill - cutBelow - gap, cutW, cutD, cutH);
      current = g.cut(current, tool);
    }
    if (o.lintelHeight > 0) {
      final bearing = o.bearing() * 1.0;
      final lintelTool = g.box(along - bearing, -1.0, o.sill + o.height * 1.0, o.width + 2.0 * bearing,
        cutD, o.lintelHeight * 1.0);
      current = g.cut(current, lintelTool);
    }
    return current;
  }

  static function appendWallHead(g:ManifoldGraphBuilder, wall:Wall, elevation:Int, head:WallHead):Int {
    final patches = head.patches;
    if (patches != null) {
      final drop = patches.peak - head.base + 0.5;
      var combined = -1;
      for (face in patches.faces) {
        final pts = [for (p in face) wall.vertical
          ? Vector(p.y - wall.bottom(), wall.right() - p.x, p.z - elevation)
          : Vector(p.x - wall.left(), p.y - wall.bottom(), p.z - elevation)];
        final solid = g.verticalPanel(pts, -drop);
        if (solid < 0) return -1;
        combined = combined < 0 ? solid : g.fuse(combined, solid);
      }
      if (combined < 0) return -1;
      if (drop < head.base - elevation) return combined;
      final boundsBox = g.box(0.0, 0.0, 0.0, wall.span(), wall.assembly.thickness * 1.0,
        patches.peak - elevation + 1.0);
      return g.common(combined, boundsBox);
    }

    function sweep(path:Array<Roof.ProfilePoint>, lengthwise:Bool):Int {
      final reverse = wall.vertical && !lengthwise;
      final span = lengthwise ? wall.span() : wall.assembly.thickness * 1.0;
      final bottom = head.base - elevation - 0.5;
      final pts:Array<Point2D> = [{x: 0.0, y: bottom}, {x: span, y: bottom}];
      for (i in 0...path.length) {
        final p = path[reverse ? i : path.length - 1 - i];
        final u = p.u - path[0].u;
        pts.push({x: reverse ? span - u : u, y: p.z - elevation});
      }
      if (lengthwise) {
        // Plane.XZ() has xDir = +X, zDir = -Y; extruding along +Y means height = -thickness.
        return g.extrude(0.0, 0.0, 0.0, Vector.X(), Vector(0.0, -1.0, 0.0), -wall.assembly.thickness * 1.0, pts);
      }
      // Plane.YZ() has xDir = +Y, zDir = +X; extruding along +X means height = +span.
      return g.extrude(0.0, 0.0, 0.0, Vector.Y(), Vector.X(), wall.span(), pts);
    }

    final lengthPath = wall.vertical ? head.y : head.x;
    final depthPath = wall.vertical ? head.x : head.y;
    final depthVaries = depthPath.exists(p -> p.z != depthPath[0].z);
    final lengthVaries = lengthPath.exists(p -> p.z != lengthPath[0].z);
    if (!depthVaries) return sweep(lengthPath, true);
    if (!lengthVaries) return sweep(depthPath, false);
    final a = sweep(lengthPath, true);
    final b = sweep(depthPath, false);
    if (a < 0 || b < 0) return -1;
    return g.common(a, b);
  }

  static function buildSlab(panel:Slab, elevation:Int, circularSegments:Int):Result<MeshExecOutput, String> {
    final s = panel.part;
    final baseZ = (elevation - panel.thickness) * 1.0;
    final g = ManifoldGraphBuilder();
    var current = g.box(s.x * 1.0, s.y * 1.0, baseZ, s.width * 1.0, s.depth * 1.0, panel.thickness * 1.0);
    for (p in panel.pockets) {
      if (p.width <= 0.0 || p.depth <= 0.0 || p.drop <= 0.0) continue;
      final tool = g.box(s.x + p.x, s.y + p.y, elevation - p.drop, p.width, p.depth, p.drop + 1.0);
      current = g.cut(current, tool);
    }
    return g.execute(current, circularSegments);
  }

  static function buildConcrete(parts:Array<ConcreteBox>, strip:Null<StripFoundation>,
      circularSegments:Int):Result<MeshExecOutput, String> {
    final g = ManifoldGraphBuilder();
    if (strip != null) {
      for (pour in strip.pours) {
        final dz = strip.top - pour.base;
        final pts = [for (p in pour.path) Vector(p.x, p.y, pour.base)];
        if (g.verticalPanel(pts, dz) < 0) return Err("Failed lowering strip pour");
      }
    }
    for (p in parts) {
      final dz = p.top - p.bottom;
      if (p.path != null) {
        final pts = [for (v in p.path) Vector(v.x, v.y, p.bottom)];
        if (g.verticalPanel(pts, dz) < 0) return Err("Failed lowering polygon concrete part");
      } else {
        final sx = p.east - p.west;
        final sy = p.north - p.south;
        if (sx <= 0.0 || sy <= 0.0 || dz <= 0.0) continue;
        _ = g.box(p.west, p.south, p.bottom, sx, sy, dz);
      }
    }
    return g.execute(-1, circularSegments);
  }

  static function concreteBounds(parts:Array<ConcreteBox>,
      strip:Null<StripFoundation>):Null<{
        ox:Float,
        oy:Float,
        oz:Float,
        sx:Float,
        sy:Float,
        sz:Float
      }> {
    var minX = Math.POSITIVE_INFINITY;
    var minY = Math.POSITIVE_INFINITY;
    var minZ = Math.POSITIVE_INFINITY;
    var maxX = Math.NEGATIVE_INFINITY;
    var maxY = Math.NEGATIVE_INFINITY;
    var maxZ = Math.NEGATIVE_INFINITY;
    if (strip != null) {
      for (pour in strip.pours) {
        for (p in pour.path) {
          minX = Math.min(minX, p.x);
          maxX = Math.max(maxX, p.x);
          minY = Math.min(minY, p.y);
          maxY = Math.max(maxY, p.y);
        }
        minZ = Math.min(minZ, pour.base);
        maxZ = Math.max(maxZ, strip.top);
      }
    }
    for (p in parts) {
      minX = Math.min(minX, p.west);
      maxX = Math.max(maxX, p.east);
      minY = Math.min(minY, p.south);
      maxY = Math.max(maxY, p.north);
      minZ = Math.min(minZ, p.bottom);
      maxZ = Math.max(maxZ, p.top);
    }
    if (!Math.isFinite(minX) || maxX <= minX || maxY <= minY || maxZ <= minZ) return null;
    return {ox: minX, oy: minY, oz: minZ, sx: maxX - minX, sy: maxY - minY, sz: maxZ - minZ};
  }

  static function buildStair(s:Stair, group:String, circularSegments:Int):Result<MeshExecOutput, String> {
    final g = ManifoldGraphBuilder();
    for (p in s.pieces) {
      if (s.group(p) != group) continue;
      final depth = p.high - p.low;
      if (Math.abs(depth) <= 1e-9) continue;
      if (p.horizontal) {
        final pts = [for (v in p.path) {x: v.u, y: v.z}];
        if (g.extrude(0.0, 0.0, s.bottom + p.low, Vector.X(), Vector.Z(), depth, pts) < 0)
          return Err('Failed lowering horizontal stair piece in ${s.spec.id}');
      } else if (p.vertical) {
        final pts = [for (v in p.path) {x: v.u - s.spec.y, y: v.z}];
        if (g.extrude(p.low, s.spec.y * 1.0, s.bottom * 1.0, Vector.Y(), Vector.X(), depth, pts) < 0)
          return Err('Failed lowering vertical stair piece in ${s.spec.id}');
      } else {
        final pts = [for (v in p.path) {x: v.u - s.spec.x, y: v.z}];
        if (g.extrude(s.spec.x * 1.0, p.high, s.bottom * 1.0, Vector.X(), Vector(0.0, -1.0, 0.0), depth, pts) < 0)
          return Err('Failed lowering sloped stair piece in ${s.spec.id}');
      }
    }
    return g.execute(-1, circularSegments);
  }

  static function buildRoof(r:Roof, circularSegments:Int):Result<MeshExecOutput, String> {
    final g = ManifoldGraphBuilder();
    var solid = -1;
    if (r.panels != null || r.spec.form == "hip") {
      for (face in r.surface.faces) {
        final pts = [for (index in face) {
          final p = r.surface.vertices[index];
          Vector(p.x, p.y, p.z);
        }];
        final panel = g.verticalPanel(pts, r.spec.thickness * 1.0);
        if (panel < 0) return Err('Failed lowering roof panel for ${r.spec.id}');
        solid = solid < 0 ? panel : g.fuse(solid, panel);
      }
    } else {
      final base = r.surface.section(!r.alongX(), r.alongX() ? (r.west + r.east) * 0.5 : (r.south + r.north) * 0.5);
      final profile = Roof.band(base, 0.0, r.spec.thickness * 1.0);
      final pts = [for (p in profile) {x: p.u - r.start(), y: p.z - r.low}];
      if (r.alongX()) {
        solid = g.extrude(r.west, r.south, r.low, Vector.Y(), Vector.X(), r.east - r.west, pts);
      } else {
        solid = g.extrude(r.west, r.north, r.low, Vector.X(), Vector(0.0, -1.0, 0.0), r.north - r.south, pts);
      }
    }
    if (solid < 0) return Err('Failed lowering roof ${r.spec.id}');

    for (s in r.openings) {
      final tool = if (s.round) {
        g.cylinder({x: s.x, y: s.y, z: r.low}, {x: 0.0, y: 0.0, z: 1.0}, -1.0, r.rise + r.spec.thickness + 1.0,
          s.width * 0.5);
      } else {
        final pts = [for (p in s.polygon()) {x: p.x, y: p.y}];
        g.extrude(0.0, 0.0, r.low - 1.0, Vector.X(), Vector.Z(), r.rise + r.spec.thickness + 2.0, pts);
      };
      if (tool < 0) return Err('Failed lowering roof opening ${s.id}');
      solid = g.cut(solid, tool);
    }

    return g.execute(solid, circularSegments);
  }

  static function buildRoofTrim(r:Roof, part:RoofTrim, circularSegments:Int):Result<MeshExecOutput, String> {
    final g = ManifoldGraphBuilder();
    for (face in part.panels.faces) {
      final pts = [for (p in face) Vector(p.x, p.y, p.z)];
      if (g.verticalPanel(pts, part.height) < 0) return Err('Failed lowering roof trim panel ${part.id}');
    }
    for (s in part.sleeves) {
      final delta = (Math.abs(s.dx) * s.width + Math.abs(s.dy) * s.depth) * 0.5;
      final margin = delta == 0.0 ? 0.0 : delta + 1.0;
      function sleevePanel(w:Float, d:Float, base:Float, h:Float):Int {
        function pt(u:Float, v:Float):Vector return Vector(s.x + u, s.y + v, base + u * s.dx + v * s.dy);
        return g.verticalPanel([pt(-w, -d), pt(w, -d), pt(w, d), pt(-w, d)], h);
      }
      var solid = s.round
        ? g.cylinder({x: s.x, y: s.y, z: 0.0}, {x: 0.0, y: 0.0, z: 1.0}, s.base - margin, s.base + s.height + margin,
        s.width * 0.5)
        : sleevePanel(s.width * 0.5, s.depth * 0.5, s.base, s.height);
      if (solid < 0) return Err('Failed lowering roof sleeve ${part.id}');
      if (s.innerWidth > 0.0) {
        final bore = s.round
          ? g.cylinder({x: s.x, y: s.y, z: 0.0}, {x: 0.0, y: 0.0, z: 1.0}, s.base - margin - 1.0,
          s.base + s.height + margin + 1.0, s.innerWidth * 0.5)
          : sleevePanel(s.innerWidth * 0.5, s.innerDepth * 0.5, s.base - 1.0, s.height + 2.0);
        if (bore < 0) return Err('Failed lowering roof sleeve bore ${part.id}');
        solid = g.cut(solid, bore);
      }
      if (s.round && delta > 0.0) {
        final clip = sleevePanel(s.width * 0.5 + 1.0, s.depth * 0.5 + 1.0, s.base, s.height);
        if (clip < 0) return Err('Failed lowering roof sleeve clip ${part.id}');
        solid = g.common(solid, clip);
      }
    }
    for (w in part.wedges) {
      final lower = w.bottom.faces[0];
      final upper = w.top.faces[0];
      var span = 1.0;
      for (i in 0...lower.length) span = Math.max(span, upper[i].z - lower[i].z + 1.0);
      final a = g.verticalPanel([for (p in lower) Vector(p.x, p.y, p.z)], span);
      final b = g.verticalPanel([for (p in upper) Vector(p.x, p.y, p.z)], -span);
      if (a < 0 || b < 0) return Err('Failed lowering roof wedge ${part.id}');
      _ = g.common(a, b);
    }
    for (board in part.prisms) {
      final d = board.end - board.start;
      final pts = [for (p in board.path) {x: p.u - (board.vertical ? r.south : r.west), y: p.z - r.low}];
      final op = if (board.vertical) {
        g.extrude(board.start, r.south, r.low, Vector.Y(), Vector.X(), d, pts);
      } else {
        g.extrude(r.west, board.end, r.low, Vector.X(), Vector(0.0, -1.0, 0.0), d, pts);
      };
      if (op < 0) return Err('Failed lowering roof prism ${part.id}');
    }
    return g.execute(-1, circularSegments);
  }

  static function buildPolygonPart(part:PolygonPart, circularSegments:Int):Result<MeshExecOutput, String> {
    final g = ManifoldGraphBuilder();
    if (part.floor) {
      final pts = [for (p in part.path) Vector(p.x, p.y, part.bottom + part.rise(p.x, p.y))];
      final body = g.verticalPanel(pts, part.height);
      if (body < 0) return Err('Failed lowering polygon floor ${part.id}');
      return g.execute(body, circularSegments);
    }
    final localPts = [for (p in part.path) {x: part.along(p.x, p.y), y: part.across(p.x, p.y) + part.depth * 0.5}];
    var wallOp = g.extrude(0.0, 0.0, 0.0, Vector.X(), Vector.Z(), part.height, localPts);
    if (wallOp < 0) return Err('Failed lowering polygon wall ${part.id}');
    for (o in part.openings) {
      wallOp = appendOpeningCut(g, wallOp, o, o.along * 1.0, part.depth);
    }
    final origin = part.point(0.0, -part.depth * 0.5);
    final placed = g.transform(wallOp, origin.x, origin.y, part.bottom, Vector(part.ux(), part.uy(), 0.0),
      Vector.Z());
    return g.execute(placed, circularSegments);
  }

  static function buildHostedOpening(o:Opening, placement:HostedOpeningPlacement,
      ctx:HostedOpeningContext):Void {
    final wallDepth = placement.wallDepth;
    final ox = placement.ox;
    final oy = placement.oy;
    final oz = placement.oz;
    final xDir = placement.xDir;
    final contentKey = placement.contentKey;
    final circularSegments = ctx.circularSegments;
    final includeOpeningParts = ctx.includeOpeningParts;
    final cache = ctx.cache;
    final blueprintCache = ctx.blueprintCache;
    final buildOrCache = ctx.buildOrCache;
    final openingParts = ctx.openingParts;
    final bpResult = OpeningBlueprint.fromOpening(o, wallDepth);
    final bp = switch bpResult {
      case Ok(b): b;
      case Err(_): null;
    };

    final fallbackFn:Null<() -> Result<MeshExecOutput, String>> = if (bp != null) {
      final resolvedBp = bp;
      () -> occtBlueprintFallback(resolvedBp, ox, oy, oz, xDir, blueprintCache);
    } else {
      null;
    };
    buildOrCache(o.id, contentKey, () -> {
      final resolvedBp = bp;
      if (resolvedBp == null) return Err('Opening ${o.id} could not build blueprint');
      return buildBlueprintPlaced(resolvedBp, ox, oy, oz, xDir, circularSegments, null);
    }, () -> openingAnalyticBounds(o, wallDepth, ox, oy, oz, xDir), fallbackFn);

    if (!includeOpeningParts || bp == null) return;
    final fullKey = '$contentKey:seg=$circularSegments';
    if (cache != null) {
      final cachedBuckets = cache.getOpeningBuckets(o.id, fullKey);
      if (cachedBuckets != null) {
        openingParts.set(o.id, cachedBuckets);
        return;
      }
    }

    final features = bp.partFeatures();
    if (features == null || features.length == 0) return;

    final buckets = Map<String, PreviewMeshEntry>();
    for (bucketIdx in 0...5) {
      final bucketName = bucketNameFor(bucketIdx);
      if (buildBlueprintPlaced(bp, ox, oy, oz, xDir, circularSegments, bucketIdx) is Ok(out)) {
        buckets.set(bucketName, makeEntry('${o.id}:$bucketName', out, Manifold, fullKey));
      }
    }
    if (buckets.keys().hasNext()) {
      cache?.putOpeningBuckets(o.id, buckets);
      openingParts.set(o.id, buckets);
    }
  }

  static function openingAnalyticBounds(o:Opening, wallDepth:Float, ox:Float, oy:Float, oz:Float,
      xDir:Vector):{
        ox:Float,
        oy:Float,
        oz:Float,
        sx:Float,
        sy:Float,
        sz:Float
      } {
    final yDir = Vector.Z().cross(xDir);
    final corners = [
      {lx: 0.0, ly: 0.0},
      {lx: o.width * 1.0, ly: 0.0},
      {lx: 0.0, ly: wallDepth},
      {lx: o.width * 1.0, ly: wallDepth}
    ];
    var minX = Math.POSITIVE_INFINITY;
    var minY = Math.POSITIVE_INFINITY;
    var maxX = Math.NEGATIVE_INFINITY;
    var maxY = Math.NEGATIVE_INFINITY;
    for (c in corners) {
      final wx = ox + xDir.x * c.lx + yDir.x * c.ly;
      final wy = oy + xDir.y * c.lx + yDir.y * c.ly;
      minX = Math.min(minX, wx);
      maxX = Math.max(maxX, wx);
      minY = Math.min(minY, wy);
      maxY = Math.max(maxY, wy);
    }
    final zMin = oz - o.sillThickness;
    final zMax = oz + o.height + o.lintelHeight;
    return {
      ox: minX, oy: minY, oz: zMin,
      sx: Math.max(1.0, maxX - minX),
      sy: Math.max(1.0, maxY - minY),
      sz: Math.max(1.0, zMax - zMin)
    };
  }

  static function bucketNameFor(bucket:Int):String return switch bucket {
    case 0: PART_FRAME;
    case 1: PART_CASING;
    case 2: PART_THRESHOLD;
    case 3: PART_TRIM;
    default: PART_INFILL;
  };

  static function solidBucket(label:String):Int {
    final key = label.toLowerCase();
    if (key == "glazing" || key.startsWith("glass") || key == "leaf" || key.startsWith("leaf_")) return 4;
    if (key == "sill" || key == "sillboard" || key == "lintel") return 3;
    if (key == "threshold") return 2;
    if (key.startsWith("casing")) return 1;
    return 0;
  }

  /**
   * Lower a `FeatureGraph` blueprint directly into world coordinates via Manifold, optionally
   * selecting only the unconsumed feature roots belonging to `bucketFilter` (`0..4`).
   */
  static function buildBlueprintPlaced(blueprint:Blueprint, ox:Float, oy:Float, oz:Float,
      xDir:Vector, circularSegments:Int, bucketFilter:Null<Int>):Result<MeshExecOutput, String> {
    final features = blueprint.partFeatures();
    if (features == null) return Err('Blueprint "${blueprint.componentId}" is not a FeatureGraph');
    if (features.length == 0) return Err('Blueprint "${blueprint.componentId}" has no features');

    final g = ManifoldGraphBuilder();
    final idToOp = Map<String, Int>();
    final consumed = Map<Int, Bool>();
    final opLabels = Map<Int, String>();
    var lastOp = -1;

    for (i in 0...features.length) {
      final f = features[i];
      final kind = f.kind.trim().toLowerCase();
      final fields = f.fields;
      var opIdx = -1;

      switch kind {
        case "box", "block":
          opIdx = try appendBpBox(g, fields, f.id);
        case "cylinder":
          final rOpt = readBpLength(fields, ["radius"]);
          final dOpt = readBpLength(fields, ["diameter"]);
          final radius = rOpt ?? (if (dOpt != null) dOpt * 0.5 else null);
          if (radius == null || radius <= 0.0) return Err('Cylinder "${f.id}" missing positive radius');
          final fromVal = readBpLength(fields, ["from", "zMin"]) ?? 0.0;
          final toOpt = readBpLength(fields, ["to"]);
          final hOpt = readBpLength(fields, ["height", "length"]);
          final toVal = toOpt ?? (if (hOpt != null) fromVal + hOpt else null);
          if (toVal == null) return Err('Cylinder "${f.id}" missing height/to');
          final cx = readBpLength(fields, ["x", "ox", "origin_x"]) ?? 0.0;
          final cy = readBpLength(fields, ["y", "oy", "origin_y"]) ?? 0.0;
          final cz = readBpLength(fields, ["z", "oz", "origin_z"]) ?? 0.0;
          opIdx = g.cylinder({x: cx, y: cy, z: cz}, {x: 0.0, y: 0.0, z: 1.0}, fromVal, toVal, radius);
        case "cut", "fuse", "add", "union", "common", "intersect", "boolean":
          final opName = kind == "boolean" ? (readBpText(fields, "operation") ?? "fuse") : kind;
          final firstId = readBpText(fields, "first") ?? readBpText(fields, "target");
          final secondId = readBpText(fields, "second") ?? readBpText(fields, "tool");
          final firstIdx = firstId != null ? (idToOp.get(firstId) ?? -1) : lastOp;
          if (firstIdx < 0) return Err('Boolean "${f.id}" missing target');
          final secondIdx = if (secondId != null) {
            idToOp.get(secondId) ?? -1;
          } else {
            try appendBpBox(g, fields, f.id);
          };
          if (secondIdx < 0) return Err('Boolean "${f.id}" missing tool');
          consumed.set(firstIdx, true);
          consumed.set(secondIdx, true);
          opIdx = switch opName.toLowerCase() {
            case "fuse", "add", "union": g.fuse(firstIdx, secondIdx);
            case "cut", "subtract": g.cut(firstIdx, secondIdx);
            case "common", "intersect": g.common(firstIdx, secondIdx);
            default: return Err('Unknown boolean op "$opName"');
          };
        case "place", "translate":
          final srcId = readBpText(fields, "source") ?? readBpText(fields, "target");
          final srcIdx = srcId != null ? (idToOp.get(srcId) ?? -1) : lastOp;
          if (srcIdx < 0) return Err('Translate "${f.id}" missing source');
          final dx = readBpLength(fields, ["x", "ox", "dx"]) ?? 0.0;
          final dy = readBpLength(fields, ["y", "oy", "dy"]) ?? 0.0;
          final dz = readBpLength(fields, ["z", "oz", "dz"]) ?? 0.0;
          consumed.set(srcIdx, true);
          opIdx = g.translate(srcIdx, dx, dy, dz);
        default:
          return Err('Unsupported blueprint preview feature kind "${f.kind}"');
      }

      final label = f.id != "" ? f.id : 'part_$i';
      if (f.id != "") idToOp.set(f.id, opIdx);
      opLabels.set(opIdx, label);
      lastOp = opIdx;
    }

    final roots:Array<Int> = [];
    for (idx in 0...g.ops.length) {
      if (consumed.exists(idx)) continue;
      if (bucketFilter != null) {
        final label = opLabels.get(idx);
        if (label == null || solidBucket(label) != bucketFilter) continue;
      }
      roots.push(idx);
    }
    if (roots.length == 0) return Err("No solids in requested opening bucket");

    var combined = roots[0];
    for (i in 1...roots.length) combined = g.fuse(combined, roots[i]);

    final isIdentityRot = Math.abs(xDir.x - 1.0) <= 1e-9 && Math.abs(xDir.y) <= 1e-9 && Math.abs(xDir.z) <= 1e-9;
    final placed = isIdentityRot
      ? g.translate(combined, ox, oy, oz)
      : g.transform(combined, ox, oy, oz, xDir, Vector.Z());
    return g.execute(placed, circularSegments);
  }

  static function appendBpBox(g:ManifoldGraphBuilder, fields:Map<String, Value>, id:String):Result<Int, String> {
    final sx = readBpLength(fields, ["x", "width"]);
    final sy = readBpLength(fields, ["y", "depth"]);
    final sz = readBpLength(fields, ["z", "height", "length"]);
    if (sx == null || sy == null || sz == null || !(sx > 0.0 && sy > 0.0 && sz > 0.0))
      return Err('Box "$id" missing positive dimensions');
    final align = readBpStringList(fields, "align") ?? ["centre", "centre", "min"];
    if (align.length != 3) return Err('Box "$id" requires 3 alignment entries');
    final startX = switch align[0] {
      case "min": 0.0;
      case "centre": -sx * 0.5;
      case "max": -sx;
      default: return Err('Box "$id" unknown alignment ${align[0]}');
    };
    final startY = switch align[1] {
      case "min": 0.0;
      case "centre": -sy * 0.5;
      case "max": -sy;
      default: return Err('Box "$id" unknown alignment ${align[1]}');
    };
    final startZ = switch align[2] {
      case "min": 0.0;
      case "centre": -sz * 0.5;
      case "max": -sz;
      default: return Err('Box "$id" unknown alignment ${align[2]}');
    };
    final ox = readBpLength(fields, ["ox", "origin_x", "cx"]) ?? 0.0;
    final oy = readBpLength(fields, ["oy", "origin_y", "cy"]) ?? 0.0;
    final oz = readBpLength(fields, ["oz", "origin_z", "cz", "zMin"]) ?? 0.0;
    return Ok(g.box(startX + ox, startY + oy, startZ + oz, sx, sy, sz));
  }

  static function readBpLength(fields:Map<String, Value>, keys:Array<String>):Null<Float> {
    for (key in keys) {
      final v = fields.get(key);
      if (v == null) continue;
      switch v {
        case Number(n, dim) if (dim == "" || dim == "length"): return n;
        default:
      }
    }
    return null;
  }

  static function readBpText(fields:Map<String, Value>, key:String):Null<String> {
    final v = fields.get(key);
    if (v == null) return null;
    return switch v {
      case Text(s): s;
      default: null;
    };
  }

  static function readBpStringList(fields:Map<String, Value>, key:String):Null<Array<String>> {
    final v = fields.get(key);
    if (v == null) return null;
    return switch v {
      case List(items):
        final out:Array<String> = [];
        for (item in items) {
          switch item {
            case Text(s): out.push(s);
            default: return null;
          }
        }
        out;
      default: null;
    };
  }

  // Scoped single-element OCCT fallbacks: allocate a temporary Document, tessellate, and close immediately.

  static function occtElementFallback(buildElem:(Document,
    cadkit.parametric.Element) -> cadkit.parametric.Element):Result<MeshExecOutput, String> {
    final cad = Document(null, false);
    defer cad.close();
    try {
      final project = CadProjection.createProject(cad, "preview");
      final site = CadProjection.createSite(cad, "site", project.id);
      final building = CadProjection.createBuilding(cad, "building", site.id);
      final storey = CadProjection.createStorey(cad, "storey", building.id);
      final tx = cad.beginTransaction();
      final member = buildElem(cad, storey);
      cad.recompute();
      tx.commit();
      final shape = member.shape();
      final mesh = shape.tessellate(0.5, 0.75);
      return Ok({
        mesh: mesh,
        bounds: shape.bounds(),
        volume: shape.volume(),
        triangleCount: (mesh.indexCount / 3).toInt(),
        watertight: shape.hasSolidBoundary()
      });
    } catch (error:Exception) {
      return Err(error.message);
    }
  }

  static function occtRoofFallback(r:Roof):Result<MeshExecOutput, String>
    return occtElementFallback((cad, storey) -> Materialize.roof(cad, storey, r));

  static function occtRoofTrimFallback(r:Roof, part:RoofTrim):Result<MeshExecOutput, String>
    return occtElementFallback((cad, storey) -> Materialize.edgeBoards(cad, storey, r, part));

  static function occtStairFallback(s:Stair, group:String):Result<MeshExecOutput, String>
    return occtElementFallback((cad, storey) -> Materialize.stair(cad, storey, s, group));

  static function occtPolygonPartFallback(part:PolygonPart):Result<MeshExecOutput, String>
    return occtElementFallback((cad, storey) -> Materialize.polygonPart(cad, storey, part));

  static function occtBlueprintFallback(blueprint:Blueprint, ox:Float, oy:Float, oz:Float,
      xDir:Vector, ?blueprintCache:CompiledBlueprintCache):Result<MeshExecOutput, String> {
    final shape = if (blueprintCache != null) {
      try blueprintCache.cloneShape(blueprint);
    } else {
      final compiled = try BlueprintCompiler.compile(blueprint);
      defer compiled.close();
      compiled.part.shape.cloneShape();
    };
    defer shape.close();
    try {
      final loc = cadkit.modeling.Plane(Vector(ox, oy, oz), xDir, Vector.Z()).location();
      final placed = loc.apply(shape);
      defer placed.close();
      final mesh = placed.tessellate(0.5, 0.75);
      return Ok({
        mesh: mesh,
        bounds: placed.bounds(),
        volume: placed.volume(),
        triangleCount: (mesh.indexCount / 3).toInt(),
        watertight: placed.hasSolidBoundary()
      });
    } catch (error:Exception) {
      return Err(error.message);
    }
  }
}
