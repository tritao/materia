package materia.bim.geometry;

import materia.arch.BuildingScene.BuildingSceneBounds;
import materia.arch.BuildingSceneMesh;
import materia.arch.BuildingSceneMesh.BuildingSolid;
import materia.arch.BuildingSceneMesh.BuildingSolidPart;
import materia.arch.OpeningBlueprint;
import materia.bim.core.Building;
import materia.bim.core.Opening;
import materia.bim.core.PolygonRoom.PolygonPart;
import materia.bim.core.Roof;
import materia.bim.core.RoofTrim;
import materia.bim.core.Slab;
import materia.bim.core.Stair;
import materia.bim.core.Storey;
import materia.bim.core.Wall;
import materia.bim.core.WallHead;
import materia.bim.geometry.FastPreviewGraph.MeshExecOutput;
import materia.cad.Mesh;
import materia.cad.modeling.Vector;
import materia.cad.parametric.BlueprintCompiler;
import materia.cad.parametric.BlueprintCompiler.FastPreviewMesh;
import materia.cad.parametric.CompiledBlueprintCache;
import materia.cad.parametric.Document;
import materia.component.Blueprint;
import materia.component.BlueprintHash;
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
    ? () -> Null<BuildingSolid>,
    ? () -> Result<MeshExecOutput, String>) -> Void;
  final openingParts:Map<String, Map<String, PreviewMeshEntry>>;
}

/** Cut rectangle in wall elevation: `u` from the opening datum, `z` above the wall base. */
private typedef OpeningVoid = {
  final u0:Float;
  final u1:Float;
  final z0:Float;
  final z1:Float;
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

/**
 * Opt-in Manifold fast-preview mesh model for `materia.bim.core.Building`.
 *
 * Realizes the shared `materia.arch.BuildingSceneMesh` element solids through CadKit's Manifold
 * FeatureGraph C ABI, adding the booleans a pure-data scene omits: watertight meshes for walls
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

    function resolveMesh(id:String, buildManifold:() -> Result<MeshExecOutput, String>,
        ?analyticFallback:() -> Null<BuildingSolid>,
        ?occtSingleFallback:() -> Result<MeshExecOutput, String>):Null<{
          out:MeshExecOutput,
          backend:PreviewBackend
        }> {
      if (buildManifold() is Ok(out)) return {out: out, backend: Manifold};
      final live = lookupFallback(id);
      if (live != null) return {out: live, backend: OcctFallback};
      if (occtSingleFallback != null) {
        if (occtSingleFallback() is Ok(out)) return {out: out, backend: OcctFallback};
      }
      final box = analyticFallback == null ? null : analyticFallback();
      if (box != null) {
        if (buildSolids(id, [box], circularSegments) is Ok(out)) return {out: out, backend: AnalyticBox};
      }
      return null;
    }

    function buildOrCache(id:String, contentKey:String, buildManifold:() -> Result<MeshExecOutput, String>,
        ?analyticFallback:() -> Null<BuildingSolid>,
        ?occtSingleFallback:() -> Result<MeshExecOutput, String>):Void {
      final fullKey = '$contentKey:seg=$circularSegments';
      final cached = cache?.getElement(id, fullKey);
      if (cached != null) {
        record(cached, true);
        return;
      }
      final built = resolveMesh(id, buildManifold, analyticFallback, occtSingleFallback);
      if (built == null) return;
      final entry = makeEntry(id, built.out, built.backend, fullKey);
      cache?.putElement(entry);
      record(entry, false);
    }

    function addConcrete(id:String, key:String, parts:Array<BuildingSolidPart>):Void {
      final solids = [for (part in parts) part.solid];
      buildOrCache(id, key, () -> buildSolids(id, solids, circularSegments), () -> boundingBox(solids));
    }

    // 1. Foundations (pads, raft, strip)
    for (pad in building.pads) addConcrete(pad.id, pad.key(), BuildingSceneMesh.concreteSolids(pad.parts));
    final raft = building.raft;
    if (raft != null) addConcrete(raft.id, raft.key(), BuildingSceneMesh.concreteSolids(raft.parts));
    final strip = building.foundation;
    if (strip != null) addConcrete(strip.id, strip.key(), BuildingSceneMesh.concreteSolids(strip.boxes, strip));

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
        () -> Box(r.west, r.south, r.low, r.east.max(r.west + 1.0), r.north.max(r.south + 1.0),
        r.low + (r.rise + r.spec.thickness).max(1.0)),
        () -> occtRoofFallback(r));
      for (part in r.trim) {
        buildOrCache(part.id, part.key(), () -> buildSolids(part.id,
          [for (item in BuildingSceneMesh.roofTrimSolids(part)) item.solid], circularSegments), null,
          () -> occtRoofTrimFallback(r, part));
      }
    }

    // 4. Beams & Columns
    for (b in building.beams) {
      final key = 'beam:${b.left}:${b.south}:${b.bottom}:${b.sizeX()}:${b.sizeY()}:${b.spec.depth}';
      buildOrCache(b.spec.id, key,
        () -> buildSolids(b.spec.id, [BuildingSceneMesh.beamSolid(b)], circularSegments));
    }
    for (c in building.columns) {
      final key = 'column:${c.left()}:${c.south()}:${c.bottom}:${c.width}:${c.depth}:${c.height}';
      buildOrCache(c.id, key, () -> buildSolids(c.id, [BuildingSceneMesh.columnSolid(c)], circularSegments));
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
          () -> BuildingSceneMesh.slabSolid(panel, level.elevation));
      }

      for (w in level.walls) {
        final head = Roof.headFor(building, w);
        final wallKey = wallContentKey(w, level, head);
        buildOrCache(w.id, wallKey, () -> buildWall(w, level, head, circularSegments),
          () -> wallBody(w, level));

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

  /** Union of independent solids; fails when any of them is degenerate. */
  static function buildSolids(id:String, solids:Array<BuildingSolid>,
      circularSegments:Int):Result<MeshExecOutput, String> {
    final g = FastPreviewGraph();
    for (solid in solids) {
      if (g.solid(solid) < 0) return Err('Failed lowering a solid of $id');
    }
    return g.execute(-1, circularSegments);
  }

  /** Axis-aligned box around `solids`, or `null` when they enclose no volume. */
  static function boundingBox(solids:Array<BuildingSolid>):Null<BuildingSolid> {
    final b = BuildingSceneBounds();
    for (solid in solids) {
      final mesh = BuildingSceneMesh.triangulate(solid);
      if (mesh != null) b.includePositions(mesh.positions);
    }
    return b.initialized ? Box(b.minX, b.minY, b.minZ, b.maxX, b.maxY, b.maxZ) : null;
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

  static function wallBody(w:Wall, level:Storey):BuildingSolid {
    final base = level.elevation * 1.0;
    return BuildingSceneMesh.wallPanel(w, w.startTrim, w.length - w.endTrim, base, base + level.clearHeight);
  }

  static function buildWall(w:Wall, level:Storey, head:Null<WallHead>,
      circularSegments:Int):Result<MeshExecOutput, String> {
    final base = level.elevation * 1.0;
    final g = FastPreviewGraph();
    var current = g.solid(wallBody(w, level));
    if (current < 0) return Err('Invalid wall dimensions for ${w.id}');
    if (head != null) {
      final headOp = appendWallHead(g, w, base, head);
      if (headOp < 0) return Err('Unable to lower wall head for ${w.id}');
      current = g.fuse(current, headOp);
    }
    // Cut 1 mm past both faces so no skin remains.
    current = cutVoids(g, current, w.openings,
      v -> BuildingSceneMesh.wallPanel(w, v.u0, v.u1, base + v.z0, base + v.z1, 1.0));
    return g.execute(current, circularSegments);
  }

  /** Rough opening including installation gap and sill or threshold, plus the wider lintel bearing. */
  static function openingVoids(o:Opening):Array<OpeningVoid> {
    final gap = o.installationGap;
    final head = o.sill * 1.0 + o.height;
    final voids:Array<OpeningVoid> = [{
      u0: o.along * 1.0 - gap,
      u1: o.along * 1.0 + o.width + gap,
      z0: o.cutBase() - gap,
      z1: head + gap
    }];
    if (o.lintelHeight > 0) {
      final bearing = o.bearing();
      voids.push({
        u0: o.along * 1.0 - bearing,
        u1: o.along * 1.0 + o.width + bearing,
        z0: head,
        z1: head + o.lintelHeight
      });
    }
    return voids;
  }

  static function cutVoids(g:FastPreviewGraph, wallOp:Int, openings:Array<Opening>,
      place:(OpeningVoid) -> BuildingSolid):Int {
    var current = wallOp;
    for (o in openings) {
      for (v in openingVoids(o)) {
        final tool = g.solid(place(v));
        if (tool >= 0) current = g.cut(current, tool);
      }
    }
    return current;
  }

  static function appendWallHead(g:FastPreviewGraph, wall:Wall, elevation:Float, head:WallHead):Int {
    final patches = head.patches;
    if (patches != null) {
      // Sweep each roof facet down into the wall body so valley folds stay exact.
      final drop = patches.peak - head.base + 0.5;
      final combined = g.fused([for (face in patches.faces)
        VerticalPanel([for (p in face) {x: p.x, y: p.y, z: p.z - drop}], drop)]);
      if (combined < 0 || drop < head.base - elevation) return combined;
      return g.common(combined, g.solid(BuildingSceneMesh.wallPanel(wall, wall.startTrim, wall.length - wall.endTrim,
        elevation, patches.peak + 1.0)));
    }

    // Overlap the body by 0.5 mm so an eave never creates a zero-height end.
    function sweep(path:Array<Roof.ProfilePoint>, lengthwise:Bool):Int
      return g.solid(BuildingSceneMesh.wallHeadPrism(wall, path, lengthwise, head.base, head.base - 0.5));

    final lengthPath = wall.vertical ? head.y : head.x;
    final depthPath = wall.vertical ? head.x : head.y;
    if (!depthPath.exists(p -> p.z != depthPath[0].z)) return sweep(lengthPath, true);
    if (!lengthPath.exists(p -> p.z != lengthPath[0].z)) return sweep(depthPath, false);
    final a = sweep(lengthPath, true);
    final b = sweep(depthPath, false);
    return a < 0 || b < 0 ? -1 : g.common(a, b);
  }

  static function buildSlab(panel:Slab, elevation:Int, circularSegments:Int):Result<MeshExecOutput, String> {
    final s = panel.part;
    final g = FastPreviewGraph();
    var current = g.solid(BuildingSceneMesh.slabSolid(panel, elevation));
    if (current < 0) return Err('Invalid slab dimensions for ${panel.id}');
    for (p in panel.pockets) {
      final x = s.x + p.x;
      final y = s.y + p.y;
      if (p.drop <= 0.0) continue;
      final tool = g.solid(Box(x, y, elevation - p.drop, x + p.width, y + p.depth, elevation + 1.0));
      if (tool >= 0) current = g.cut(current, tool);
    }
    return g.execute(current, circularSegments);
  }

  static function buildStair(s:Stair, group:String, circularSegments:Int):Result<MeshExecOutput, String> {
    final pieces = s.pieces.filter(p -> s.group(p) == group && Math.abs(p.high - p.low) > 1e-9);
    return buildSolids(s.spec.id + group, [for (p in pieces) BuildingSceneMesh.stairPieceSolid(s, p)],
      circularSegments);
  }

  static function buildRoof(r:Roof, circularSegments:Int):Result<MeshExecOutput, String> {
    final g = FastPreviewGraph();
    var solid = g.fused(BuildingSceneMesh.roofSolids(r, r.spec.thickness));
    if (solid < 0) return Err('Failed lowering roof ${r.spec.id}');
    final bottom = r.low - 1.0;
    final height = r.rise + r.spec.thickness + 2.0;
    for (s in r.openings) {
      final tool = s.round
        ? g.cylinder({x: s.x, y: s.y, z: bottom}, {x: 0.0, y: 0.0, z: 1.0}, 0.0, height, s.width * 0.5)
        : g.solid(VerticalPanel([for (p in s.polygon()) {x: p.x, y: p.y, z: bottom}], height));
      if (tool < 0) return Err('Failed lowering roof opening ${s.id}');
      solid = g.cut(solid, tool);
    }
    return g.execute(solid, circularSegments);
  }

  static function buildPolygonPart(part:PolygonPart, circularSegments:Int):Result<MeshExecOutput, String> {
    final g = FastPreviewGraph();
    final body = g.solid(BuildingSceneMesh.polygonPartSolid(part));
    if (body < 0) return Err('Failed lowering polygon part ${part.id}');
    final reach = part.depth * 0.5 + 1.0;
    final cut = cutVoids(g, body, part.openings, v -> VerticalPanel([
      for (c in [part.point(v.u0, -reach), part.point(v.u1, -reach), part.point(v.u1, reach), part.point(v.u0, reach)])
        {x: c.x, y: c.y, z: part.bottom + v.z0}
    ], v.z1 - v.z0));
    return g.execute(cut, circularSegments);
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
      xDir:Vector):BuildingSolid {
    final yDir = Vector.Z().cross(xDir);
    final b = BuildingSceneBounds();
    for (u in [0.0, o.width * 1.0]) {
      for (v in [0.0, wallDepth]) b.include(ox + xDir.x * u + yDir.x * v, oy + xDir.y * u + yDir.y * v, oz);
    }
    return Box(b.minX, b.minY, oz - o.sillThickness, b.maxX.max(b.minX + 1.0), b.maxY.max(b.minY + 1.0),
      oz + o.height + o.lintelHeight);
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

    final g = FastPreviewGraph();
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

  static function appendBpBox(g:FastPreviewGraph, fields:Map<String, Value>, id:String):Result<Int, String> {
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
    materia.cad.parametric.Element) -> materia.cad.parametric.Element):Result<MeshExecOutput, String> {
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
      final loc = materia.cad.modeling.Plane(Vector(ox, oy, oz), xDir, Vector.Z()).location();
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
