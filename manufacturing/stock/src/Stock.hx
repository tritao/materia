package materia.stock;

import StockKitNative;
import materia.spatial.Vec3;
import materia.stock.StockExposure.StockExposureInterval;
import materia.stock.StockExposure.StockExposureLimit;
import materia.stock.StockMaterialBoxes.StockMaterialBox;
import materia.stock.internal.NativeTool;
import materia.toolpath.geometry.PathGeometry;
import materia.toolpath.tool.Tool;

private typedef MeshTileWindow = {
  tileX:Int,
  tileY:Int,
  tilesWide:Int,
  tilesHigh:Int
}

private typedef MeshColorOptions = {
  ?palette:Array<Int>,
  ?original:Int,
  ?rayColors:Array<Int>,
  ?deviation:StockColoring
}

/**
  In-process stock on a `StockLattice`, held by StockKit core: a grid of rays
  along Z, and along X and Y too when the lattice is tri-dexel. Each ray keeps
  sorted material intervals whose ends record the outward normal and the move
  that made them. Every cut updates every grid; volumes, per-move removal and
  contact, tiles and previews use the Z grid.

  Only the cutting zone of each tool removes material; its shank and holder
  are swept too, and their overlap with the stock is reported per move. Moves
  cut in order; a Wire motion uses its own radius and ignores the tool profile
  and bands. Every cut move is kept in `history` and its index there is
  the source recorded on the surfaces it made.
 **/
class Stock implements std.Disposable {
  /** Source of surfaces no move has touched. */
  public static inline final ORIGINAL = -1;

  /** The Z grid. */
  public final grid:StockGrid;
  public final history:Array<CutMove> = [];
  final tools:Array<NativeTool> = [];
  var disposed = false;

  function new(public final lattice:StockLattice, final owner:Ownedsk_stock_handle) {
    this.grid = lattice.grid(Z);
  }

  /** Stock with no material, to build up with `add`. */
  public static function empty(lattice:StockLattice):Stock {
    final created = StockKitNative.sk_stock_create_empty(nativeLattice(lattice));
    check(created.status, "stock.empty");
    return Stock(lattice, created.out_stock);
  }

  /** A solid box; rays on its sides count as inside. */
  public static function box(lattice:StockLattice,
      minX:Float,
      minY:Float,
      minZ:Float,
      maxX:Float,
      maxY:Float,
      maxZ:Float):Stock {
    final box = new sk_box();
    box.set_struct_size(sk_box.byteSize());
    box.set_min(0, minX);
    box.set_min(1, minY);
    box.set_min(2, minZ);
    box.set_max(0, maxX);
    box.set_max(1, maxY);
    box.set_max(2, maxZ);
    final created = StockKitNative.sk_stock_create_box(nativeLattice(lattice), box);
    check(created.status, "stock.box");
    return Stock(lattice, created.out_stock);
  }

  /**
    Stock from a closed triangle mesh with outward, counter-clockwise faces:
    `positions` holds xyz triples and `indices` vertex triples. A ray through
    a shared edge or vertex is counted exactly once.
   **/
  public static function fromTriangles(lattice:StockLattice, positions:Array<Float>, indices:Array<Int>):Stock {
    final created = StockKitNative.sk_stock_create_mesh(nativeLattice(lattice), positions, indices);
    check(created.status, "stock.fromTriangles");
    return Stock(lattice, created.out_stock);
  }

  /**
    Threads the core cuts with: 0 (the default) means one per hardware
    thread. The result is bit-identical for any count.
   **/
  public function setThreads(threads:Int):Void {
    alive();
    if (threads < 0) throw "stock thread count cannot be negative";
    check(StockKitNative.sk_stock_set_threads(owner.borrow(), threads), "stock.setThreads");
  }

  /**
    Removes each move's cutting sweep in order and measures the stock its
    shank and holder overlap afterwards. A wire uses its own radius and has
    no shank or holder contact.
   **/
  public function cut(moves:Array<CutMove>):CutReport {
    alive();
    final outcomes:Array<MoveOutcome> = [];
    var changedRays = std.Int64.ofInt(0);
    var start = 0;
    while (start < moves.length) {
      // One native call per run of moves with the same tool.
      var end = start + 1;
      while (end < moves.length && moves[end].tool == moves[start].tool) end++;
      final first = history.length;
      final native = [for (index in start...end) nativeMove(moves[index], first + index - start)];
      final result = StockKitNative.sk_stock_cut(owner.borrow(), toolFor(moves[start].tool).borrow(), native);
      check(result.status, "stock.cut");
      changedRays = std.Int64.add(changedRays, result.out_summary.get_rays_changed());
      for (index in start...end) {
        final outcome = result.out_results[index - start];
        history.push(moves[index]);
        outcomes.push(MoveOutcome(first + index - start,
          moves[index],
          outcome.get_removed(),
          outcome.get_contact(StockKitNativeConstants.SK_ZONE_SHANK),
          outcome.get_contact(StockKitNativeConstants.SK_ZONE_HOLDER)));
      }
      start = end;
    }
    return CutReport(outcomes, changedRays);
  }

  /**
    Adds the material each move's cutting zone sweeps, in order: the stock becomes its union with it, from empty
    stock if need be. The surfaces a move makes face out of what it swept and record its index in `history` as
    their source. Returns the volume each move added (cubic metres, measured on the Z grid). A bead of filament is
    such a move: the tool is the bead's cross-section revolved about the nozzle's axis.
   **/
  public function add(moves:Array<CutMove>):Array<Float> {
    alive();
    final volumes:Array<Float> = [];
    var start = 0;
    while (start < moves.length) {
      var end = start + 1;
      while (end < moves.length && moves[end].tool == moves[start].tool) end++;
      final first = history.length;
      final native = [for (index in start...end) nativeMove(moves[index], first + index - start)];
      final result = StockKitNative.sk_stock_add(owner.borrow(), toolFor(moves[start].tool).borrow(), native);
      check(result.status, "stock.add");
      for (index in start...end) {
        history.push(moves[index]);
        volumes.push(result.out_added[index - start]);
      }
      start = end;
    }
    return volumes;
  }

  /**
    Bounded rectangular enclosure of remaining Z-column material. Every
    axial gap retains at least half its width; transverse holes stay empty.
   **/
  public function materialBoxes(axialExpansion:Float = 0,
      maxBoxes:Int = 1024, maxWork:Int = 10000000):StockMaterialBoxes {
    alive();
    if (!Math.isFinite(axialExpansion) || axialExpansion < 0 || maxBoxes < 1 || maxWork < 1)
      throw "Stock material boxes need finite nonnegative expansion and positive limits";
    final read = StockKitNative.sk_stock_material_boxes(owner.borrow(), axialExpansion, maxBoxes, maxWork);
    check(read.status, "stock.materialBoxes");
    return {
      boxes: [for (box in read.out_boxes) StockMaterialBox(min: Vec3(box.get_min(0), box.get_min(1),
        box.get_min(2)),
        max: Vec3(box.get_max(0), box.get_max(1), box.get_max(2)))],
      axialMargin: read.out_axial_margin,
      gridMargin: read.out_grid_margin,
      work: read.out_work
    };
  }

  /**
    Bounded 8-vertex vertical convex prism enclosure of remaining Z-column
    material. Flat patches produce exact axis-aligned boxes; sloped surfaces
    coalesce into tilted planar prisms while preserving all holes and gaps.
   **/
  public function materialPrisms(axialExpansion:Float = 0,
      maxPrisms:Int = 1024, maxWork:Int = 10000000):StockMaterialPrisms {
    alive();
    if (!Math.isFinite(axialExpansion) || axialExpansion < 0 || maxPrisms < 1 || maxWork < 1)
      throw "Stock material prisms need finite nonnegative expansion and positive limits";
    final read = StockKitNative.sk_stock_material_prisms(owner.borrow(), axialExpansion, maxPrisms, maxWork);
    check(read.status, "stock.materialPrisms");
    return {
      prisms: [for (prism in read.out_prisms) {
        minX: prism.get_min_x(),
        maxX: prism.get_max_x(),
        minY: prism.get_min_y(),
        maxY: prism.get_max_y(),
        loZ: [prism.get_lo_z(0), prism.get_lo_z(1), prism.get_lo_z(2), prism.get_lo_z(3)],
        hiZ: [prism.get_hi_z(0), prism.get_hi_z(1), prism.get_hi_z(2), prism.get_hi_z(3)]
      }],
      axialMargin: read.out_axial_margin,
      gridMargin: read.out_grid_margin,
      work: read.out_work
    };
  }

  /**
    Read-only inertial properties of actual represented material. Density is
    positive mass per cubic stock unit; enclosing hulls never supply mass.
   **/
  public function massProperties(density:Float):StockMassProperties {
    alive();
    if (!Math.isFinite(density) || density <= 0) throw "Stock mass needs positive finite density";
    final read = StockKitNative.sk_stock_mass_properties(owner.borrow(), density);
    check(read.status, "stock.massProperties");
    final value = read.out_properties;
    return StockMassProperties(volume: value.get_volume(),
      mass: value.get_mass(),
      center: Vec3(value.get_center(0), value.get_center(1), value.get_center(2)),
      inertia: [for (i in 0...9) value.get_inertia(i)]);
  }

  /**
    Connected material intervals on a tri-dexel lattice. A sub-spacing gap
    blocks connectivity. Features missed by perpendicular rays may split.
   **/
  public function components():Array<StockPiece> {
    alive();
    final result = StockKitNative.sk_stock_components(owner.borrow());
    check(result.status, "stock.components");
    return [for (piece in result.out_components) StockPiece(piece.get_id(),
      piece.get_volume(),
      Vec3(piece.get_min(0), piece.get_min(1), piece.get_min(2)),
      Vec3(piece.get_max(0), piece.get_max(1), piece.get_max(2)))];
  }

  /**
    Raw component IDs grouped by proved short material paths, along the axes
    or straight from a small fragment, through the original source, outside
    all wire cuts and discarded interval columns.
    Unproved links stay separate; a zero-volume group still has no certified
    physical mass. Read-only, snapshot-aware, bounded; unsupported after
    milling/additive edits. IDs expire whenever stock changes.
   **/
  public function componentGroups(maxWork:Int = 10000000):Array<Array<Int>> {
    alive();
    if (maxWork < 0) throw "stock grouping needs a nonnegative work budget";
    final result = StockKitNative.sk_stock_component_groups(owner.borrow(), maxWork);
    check(result.status, "stock.componentGroups");
    final groups:Array<Array<Int>> = [];
    final byRoot:Map<Int, Array<Int>> = Map();
    for (id in 0...result.out_groups.length) {
      final root = result.out_groups[id];
      var group = byRoot.get(root);
      if (group == null) {
        group = [];
        byRoot.set(root, group);
        groups.push(group);
      }
      group.push(id);
    }
    return groups;
  }

  /**
    Certify a closed axis-aligned path inside retained material. False is
    inconclusive, not a certificate of empty space. Shares componentGroups'
    source/history, discard masks, numerical margins and budget rules.
   **/
  public function certifiesMaterialSegment(axis:StockAxis,
      point:Vec3, end:Float, maxWork:Int = 10000000):Bool {
    alive();
    if (maxWork < 0) throw "stock segment needs a point and a nonnegative budget";
    final result = StockKitNative.sk_stock_material_segment(owner.borrow(),
      nativeAxis(axis),
      point.x,
      point.y,
      point.z,
      end,
      maxWork);
    check(result.status, "stock.certifiesMaterialSegment");
    return result.out_proved != 0;
  }

  /**
    Removes other pieces. Choose an interior fixture anchor at least one
    spacing clear of faces; ambiguous and empty anchors are refused.
    Returns discarded volume. History and surface provenance are preserved.
   **/
  public function retainPoint(point:Vec3):Float {
    alive();
    final result = StockKitNative.sk_stock_retain_point(owner.borrow(), point.x, point.y, point.z);
    check(result.status, "stock.retainPoint");
    return result.out_removed;
  }

  /**
    Keep a queried piece. Restore a snapshot before each call to export
    separate offcut meshes; IDs last only while stock is unchanged.
   **/
  public function retainComponent(id:Int):Float {
    alive();
    final result = StockKitNative.sk_stock_retain_component(owner.borrow(), id);
    check(result.status, "stock.retainComponent");
    return result.out_removed;
  }

  /**
    Keep the union of raw components without discarding zero-volume fringes.
    This selects intervals; a separate proof is needed to call the union one
    physical piece. Duplicates are allowed; an empty list clears all material.
    IDs must come from this stock before any mutation. Returns discarded Z volume.
   **/
  public function retainComponents(ids:Array<Int>):Float {
    alive();
    for (id in ids) {
      if (id < 0) throw "stock component IDs must be nonnegative";
    }
    final result = StockKitNative.sk_stock_retain_components(owner.borrow(), ids);
    check(result.status, "stock.retainComponents");
    return result.out_removed;
  }

  /**
    Compares this stock with `target` ray by ray along `axis` (Z by default);
    `target` must use the same lattice, for example
    `CadStock.fromMesh(stock.lattice, part.shape.tessellate(...))` (stockkit-cad).
   **/
  public function compare(target:Stock, ?axis:StockAxis):StockComparison {
    alive();
    target.alive();
    final along = gridAlong(axis);
    final leftover:Array<Float> = [];
    final gouge:Array<Float> = [];
    final largestLeftover:Array<Float> = [];
    final largestGouge:Array<Float> = [];
    final gougeSource:Array<Int> = [];
    final native = nativeAxis(along.axis);
    var rows = along.countU > 0 ? Math.floor(65536 / along.countU) : along.countV;
    if (rows < 1) rows = 1;
    var j0 = 0;
    while (j0 < along.countV) {
      var nj = along.countV - j0;
      if (nj > rows) nj = rows;
      final result = StockKitNative.sk_stock_compare_packed(owner.borrow(),
        target.owner.borrow(),
        native,
        0,
        j0,
        along.countU,
        nj);
      check(result.status, "stock.compare");
      final bytes = result.output;
      final count = along.countU * nj;
      for (index in 0...count) {
        final offset = index * 36;
        leftover.push(bytes.getDouble(offset));
        gouge.push(bytes.getDouble(offset + 8));
        largestLeftover.push(bytes.getDouble(offset + 16));
        largestGouge.push(bytes.getDouble(offset + 24));
        final source = bytes.getInt32(offset + 32);
        gougeSource.push((source == StockKitNativeConstants.SK_SOURCE_NONE
          || source == StockKitNativeConstants.SK_SOURCE_STOCK) ? -1 : source);
      }
      j0 += nj;
    }
    return StockComparison(along, leftover, gouge, largestLeftover, largestGouge, gougeSource);
  }

  /**
    The stock compared with `target` along every grid of its lattice, X, Y
    then Z (only Z unless tri-dexel). Walls gouged sideways show on the X
    and Y grids; each grid estimates the same volumes on its own.
   **/
  public function compareAll(target:Stock):Array<StockComparison> return [for (axis in [
    StockAxis.X,
    StockAxis.Y,
    StockAxis.Z
  ]) if (lattice.has(axis)) compare(target,
    axis)];

  /**
    Captures the stock and, unless `withHistory` is false, its history; see
    `StockSnapshot`. The history costs a copy as long as it, so leave it out
    where the moves are not needed, as for colouring by deviation.
   **/
  public function snapshot(?withHistory:Bool = true):StockSnapshot {
    alive();
    final created = StockKitNative.sk_stock_snapshot(owner.borrow());
    check(created.status, "stock.snapshot");
    return StockSnapshot(lattice, withHistory ? history.copy() : [], created.out_snapshot);
  }

  /** Returns the stock and its history to `snapshot`, which must share its lattice. */
  public function restore(snapshot:StockSnapshot):Void {
    alive();
    check(StockKitNative.sk_stock_restore(owner.borrow(), snapshot.borrow()), "stock.restore");
    history.truncate(0);
    for (move in snapshot.history) history.push(move);
  }

  /** Z-grid tiles across (x) and down (y); tile (tx, ty) holds rays from (tx, ty) times the tile size. */
  public function tilesX():Int return info().get_grids(2).get_tiles(0);

  public function tilesY():Int return info().get_grids(2).get_tiles(1);

  /** Each Z-grid tile's revision, row by row; it changes whenever the tile's rays change. */
  public function tileRevisions():Array<Int64> {
    alive();
    final count = tilesX() * tilesY();
    final result = StockKitNative.sk_stock_read_revisions(owner.borrow(), StockKitNativeConstants.SK_AXIS_Z, count);
    check(result.status, "stock.revisions");
    return result.out_revisions;
  }

  /**
    A column mesh of `tilesWide` by `tilesHigh` Z tiles from tile (tileX,
    tileY): each Z ray drawn as a square column spacing wide with exact
    depths. With `merge`, equal faces along rows are joined (not with
    `rayColors`); `bottoms` closes the columns. Colours come from `rayColors`
    (one 0xRRGGBBAA per ray of the Z grid) if given, else from `palette`
    indexed by source with `original` for untouched stock.
   **/
  public function mesh(tileX:Int,
      tileY:Int,
      tilesWide:Int,
      tilesHigh:Int,
      merge:Bool,
      bottoms:Bool,
      ?coloring:{?palette:Array<Int>, ?original:Int, ?rayColors:Array<Int>}):StockMesh {
    final flags = (merge
      ? StockKitNativeConstants.SK_MESH_MERGE : 0) | (bottoms ? StockKitNativeConstants.SK_MESH_BOTTOMS : 0);
    return meshWith(flags, {
      tileX: tileX,
      tileY: tileY,
      tilesWide: tilesWide,
      tilesHigh: tilesHigh
    }, {
      palette: coloring?.palette,
      original: coloring?.original ?? -1,
      rayColors: coloring?.rayColors
    });
  }

  /**
    A closed surface over `tilesWide` by `tilesHigh` Z tiles from tile (tileX,
    tileY), dual-contoured from all three grids: walls and floors at the
    rays' exact crossings with their normals and sources, sharp edges and
    corners kept, features thinner than a spacing possibly lost. Needs a
    tri-dexel lattice. `BySource` colours each surface by its move (pass
    `palette`, one colour per history entry, to reuse one already built);
    `ByDeviation` colours each surface by the gouge or leftover its own ray
    finds there against the target, so walls cut too deep show as well as
    floors. Without `coloring` the mesh is white.
   **/
  public function contour(tileX:Int,
      tileY:Int,
      tilesWide:Int,
      tilesHigh:Int,
      ?coloring:StockColoring,
      ?palette:Array<Int>):StockMesh {
    if (!lattice.triDexel) throw "stock.contour needs a tri-dexel lattice";
    final tiles:MeshTileWindow = {
      tileX: tileX,
      tileY: tileY,
      tilesWide: tilesWide,
      tilesHigh: tilesHigh
    };
    return switch coloring {
      case null:
        meshWith(StockKitNativeConstants.SK_MESH_CONTOUR, tiles);
      case BySource(color, original):
        meshWith(StockKitNativeConstants.SK_MESH_CONTOUR, tiles, {
          palette: palette ?? [for (move in history) color(move)],
          original: original
        });
      case ByDeviation(target, _, _, _, _):
        target.alive();
        meshWith(StockKitNativeConstants.SK_MESH_CONTOUR, tiles, {deviation: coloring});
    };
  }

  /**
    Mesh each connected piece separately so dual contouring resolves both
    sides of a sub-cell kerf. The unsplit stock can have equal node signs
    across that gap. Uses a private snapshot clone; leaves this stock and
    its preview revisions unchanged. Meshes own their streams.
   **/
  public function contourComponents(?coloring:StockColoring):Array<{piece:StockPiece, mesh:StockMesh}> {
    alive();
    final pieces = components();
    final saved = snapshot();
    final copy = Stock.empty(lattice);
    defer {
      copy.dispose();
      saved.dispose();
    }
    final result:Array<{piece:StockPiece, mesh:StockMesh}> = [];
    for (piece in pieces) {
      copy.restore(saved);
      copy.retainComponent(piece.id);
      result.push({piece: piece, mesh: copy.contour(0, 0, copy.tilesX(), copy.tilesY(), coloring)});
    }
    return result;
  }

  function meshWith(flags:Int, tiles:MeshTileWindow, ?colorOptions:MeshColorOptions):StockMesh {
    alive();
    final created = StockKitNative.sk_stock_mesh(owner.borrow(),
      tiles.tileX,
      tiles.tileY,
      tiles.tilesWide,
      tiles.tilesHigh,
      flags);
    check(created.status, "stock.mesh");
    final native = created.out_mesh;
    defer native.close();
    final handle = native.borrow();
    final deviation = colorOptions?.deviation;
    if (deviation is ByDeviation(target, tolerance, onTarget, leftover, gouge)) {
      check(StockKitNative.sk_mesh_color_by_deviation(handle,
        target.owner.borrow(),
        tolerance,
        onTarget,
        leftover,
        gouge),
        "mesh.colorByDeviation");
    }
    final rayColors = colorOptions?.rayColors;
    final palette = colorOptions?.palette;
    final original = colorOptions?.original ?? 0;
    if (rayColors != null) {
      check(StockKitNative.sk_mesh_color_by_ray(handle, StockKitNativeConstants.SK_AXIS_Z,
        rayColors),
        "mesh.colorByRay");
    }
    else if (palette != null) {
      check(StockKitNative.sk_mesh_color_by_source(handle, palette, original, original),
        "mesh.colorBySource");
    }
    final info = StockKitNative.sk_mesh_get_info(handle);
    check(info.status, "mesh.info");
    final positions = StockKitNative.sk_mesh_copy_positions(handle);
    final normals = StockKitNative.sk_mesh_copy_normals(handle);
    final indices = StockKitNative.sk_mesh_copy_indices(handle);
    final colors = StockKitNative.sk_mesh_copy_colors(handle);
    final sources = StockKitNative.sk_mesh_copy_triangle_sources(handle);
    for (status in [positions.status, normals.status, indices.status, colors.status, sources.status]) {
      check(status,
        "mesh.copy");
    }
    final result = StockMesh(info.out_info.get_vertex_count(),
      info.out_info.get_triangle_count(),
      positions.output,
      normals.output,
      indices.output,
      colors.output,
      sources.output);
    return result;
  }

  /**
    Remaining material within radius of a segment, as axial fraction
    intervals. Read-only; uses the dominant grid's square-column model and
    reports its transverse resolution in gridMargin. Optional pending wire
    cuts are subtracted for this query only; stock and history stay unchanged.
   **/
  public function segmentExposure(a:Vec3,
      b:Vec3, radius:Float = 0, maxWork:Int = 100000, ?pending:Array<CutMove>):StockExposure {
    alive();
    if (!Math.isFinite(radius) || radius < 0 || maxWork < 1)
      throw "Stock exposure needs a finite segment, nonnegative radius and positive work budget";
    for (value in [a.x, a.y, a.z, b.x, b.y, b.z]) {
      if (!Math.isFinite(value)) throw "Stock exposure endpoints must be finite";
    }
    final length = a.distanceTo(b);
    if (!Math.isFinite(length) || length <= 0) throw "Stock exposure needs a finite nonzero segment";
    final moves:Array<sk_move> = [];
    if (pending != null) {
      if (pending.length > maxWork) throw StockExposureLimit();
      for (move in pending) {
        switch move.motion {
          case Wire(_):
            moves.push(nativeMove(move, 0));
          case _:
            throw "Pending exposure accepts only wire sweeps";
        }
      }
    }
    final read = StockKitNative.sk_stock_segment_exposure_after_wire(owner.borrow(),
      moves,
      a.x,
      a.y,
      a.z,
      b.x,
      b.y,
      b.z,
      radius,
      maxWork);
    if (read.status == StockKitNativeConstants.SK_ERROR_LIMIT) throw StockExposureLimit();
    check(read.status, "stock.segmentExposure");
    final axis = switch read.out_axis {
      case 0:
        StockAxis.X;
      case 1:
        StockAxis.Y;
      case 2:
        StockAxis.Z;
      case _:
        throw "Invalid stock exposure axis";
    };
    final intervals:Array<StockExposureInterval> = [for (span in read.out_intervals) {
      from: span.get___hxi_field_from(),
      to: span.get___hxi_field_to()
    }];
    var covered = 0.0;
    for (span in intervals) covered += span.to - span.from;
    return {
      axis: axis,
      gridMargin: read.out_grid_margin,
      intervals: intervals,
      coveredLength: covered * length,
      work: read.out_work
    };
  }

  /** The intervals along ray (i, j) of the grid along `axis` (Z by default), in increasing order. */
  public function ray(i:Int, j:Int, ?axis:StockAxis):Array<StockInterval> return rays(i, j, 1, 1, axis)[0];

  /** Intervals of every ray in a block of the grid along `axis` (Z by default), i fastest. */
  public function rays(i0:Int, j0:Int, ni:Int, nj:Int, ?axis:StockAxis):Array<Array<StockInterval>> {
    alive();
    final along = gridAlong(axis);
    if (i0 < 0 || j0 < 0 || ni < 0
      || nj < 0 || i0 + ni > along.countU || j0 + nj > along.countV) {
      throw "stock ray block is outside the grid";
    }
    final read = StockKitNative.sk_stock_read_rays(owner.borrow(), nativeAxis(along.axis), i0, j0, ni, nj, ni * nj);
    check(read.status, "stock.readRays");
    final result:Array<Array<StockInterval>> = [];
    var at = 0;
    for (count in read.out_counts) {
      result.push([for (k in 0...count) interval(read.out_intervals[at + k])]);
      at += count;
    }
    return result;
  }

  /** Material volume as the grid along `axis` (Z by default) measures it: interval lengths times spacing squared. */
  public function volume(?axis:StockAxis):Float return info().get_grids(nativeAxis(gridAlong(axis).axis)).get_volume();

  /** Intervals over every grid. */
  public function intervalCount():Float {
    var total = 0.0;
    final stockInfo = info();
    for (axis in 0...3) total += std.Int64.toFloat(stockInfo.get_grids(axis).get_interval_count());
    return total;
  }

  /** Rays whose sweep the core evaluated over every cut so far. */
  public function raysTested():Float return std.Int64.toFloat(info().get_rays_tested());

  /** Bytes the core holds for this stock. */
  public function bytes():Float return std.Int64.toFloat(info().get_bytes());

  public function dispose():Void {
    if (disposed) return;
    disposed = true;
    for (tool in tools) tool.dispose();
    owner.close();
  }

  /**
    The material one move of `tool` would sweep along the ray through (u, v)
    on `axis` (see `StockAxis`), for checking the core against references.
    Uses the tool's cutting zone, as `cut` does.
   **/
  public static function sweep(tool:Tool,
      geometry:PathGeometry, axis:StockAxis, u:Float, v:Float):Array<StockInterval> {
    return sweepMotion(tool, Path(geometry), axis, u, v);
  }

  /** Ray query for any cut motion, including a thickened wire piece. */
  public static function sweepMotion(tool:Tool,
      motion:CutMotion, axis:StockAxis, u:Float, v:Float):Array<StockInterval> {
    final cutting = NativeTool(tool);
    defer cutting.dispose();
    final move = nativeMove(CutMove(tool, motion, Cut, 0, materia.toolpath.path.Provenance(1, 1, 0)), 0);
    final read = StockKitNative.sk_sweep_ray(cutting.borrow(), move, nativeAxis(axis), u, v);
    check(read.status, "sweep");
    final result = [for (native in read.out_intervals) interval(native)];
    return result;
  }

  function toolFor(tool:Tool):NativeTool {
    for (known in tools) {
      if (known.tool == tool) return known;
    }
    final created = NativeTool(tool);
    tools.push(created);
    return created;
  }

  function info():sk_stock_info {
    alive();
    final result = StockKitNative.sk_stock_get_info(owner.borrow());
    check(result.status, "stock.info");
    return result.out_info;
  }

  function alive():Void {
    if (disposed) throw "stock has been disposed";
  }

  function gridAlong(axis:Null<StockAxis>):StockGrid {
    if (axis == null) return grid;
    return lattice.grid(axis);
  }

  static function nativeAxis(axis:StockAxis):Int return switch axis {
    case X:
      StockKitNativeConstants.SK_AXIS_X;
    case Y:
      StockKitNativeConstants.SK_AXIS_Y;
    case Z:
      StockKitNativeConstants.SK_AXIS_Z;
  };

  static function nativeLattice(lattice:StockLattice):sk_lattice {
    final native = new sk_lattice();
    native.set_struct_size(sk_lattice.byteSize());
    native.set_axes(lattice.triDexel ? StockKitNativeConstants.SK_AXES_ALL : StockKitNativeConstants.SK_AXES_Z);
    native.set_origin(0, lattice.originX);
    native.set_origin(1, lattice.originY);
    native.set_origin(2, lattice.originZ);
    native.set_spacing(lattice.spacing);
    native.set_count(0, lattice.countX);
    native.set_count(1, lattice.countY);
    native.set_count(2, lattice.countZ);
    native.set_tile_size(0);
    return native;
  }

  static function nativeMove(move:CutMove, source:Int):sk_move {
    final native = new sk_move();
    native.set_struct_size(sk_move.byteSize());
    native.set_source(source);
    native.set_flags(move.rapid ? StockKitNativeConstants.SK_MOVE_RAPID : 0);
    final geometry = switch move.motion {
      case Wire(wire):
        native.set_kind(StockKitNativeConstants.SK_MOVE_WIRE);
        final a = [wire.startA.x, wire.startA.y, wire.startA.z];
        final b = [wire.startB.x, wire.startB.y, wire.startB.z];
        final c = [wire.endA.x, wire.endA.y, wire.endA.z];
        final d = [wire.endB.x, wire.endB.y, wire.endB.z];
        for (k in 0...3) {
          native.set_start(k, a[k]);
          native.set_start_b(k, b[k]);
          native.set_end(k, c[k]);
          native.set_end_b(k, d[k]);
        }
        native.set_wire_radius(wire.radius);
        native.set_wire_tolerance(wire.tolerance);
        return native;
      case Path(g):
        g;
      case Framed(g, frame):
        native.set_flags(native.get_flags() | StockKitNativeConstants.SK_MOVE_FRAMED);
        final rotation = frame.rotation();
        for (k in 0...9) native.set_rotation(k, rotation[k]);
        native.set_translation(0, frame.origin.x);
        native.set_translation(1, frame.origin.y);
        native.set_translation(2, frame.origin.z);
        g;
    };
    switch geometry {
      case Ruled(_, _):
        throw "Ruled station paths need wire-frame projection and swept slabs; use CutMotion.Wire";
      case Line(start, end):
        native.set_kind(StockKitNativeConstants.SK_MOVE_LINE);
        native.set_start(0, start.x);
        native.set_start(1, start.y);
        native.set_start(2, start.z);
        native.set_end(0, end.x);
        native.set_end(1, end.y);
        native.set_end(2, end.z);
      case Arc(center, radius, startAngle, sweepAngle):
        arc(native, center, radius, startAngle, sweepAngle, 0.0);
      case Circular(center, radius, startAngle, sweepAngle, XY, rise):
        arc(native, center, radius, startAngle, sweepAngle, rise);
      case Circular(_, _, _, _, _, _):
        throw "stock cuts support XY arcs and helices only; XZ and YZ arcs need tilted sweeps";
    }
    return native;
  }

  static function arc(native:sk_move,
      center:Vec3,
      radius:Float,
      startAngle:Float,
      sweepAngle:Float,
      rise:Float):Void {
    native.set_kind(StockKitNativeConstants.SK_MOVE_ARC);
    native.set_center(0, center.x);
    native.set_center(1, center.y);
    native.set_center(2, center.z);
    native.set_radius(radius);
    native.set_start_angle(startAngle);
    native.set_sweep(sweepAngle);
    native.set_rise(rise);
  }

  static function interval(native:sk_interval):StockInterval {
    return StockInterval(native.get_lo(),
      native.get_hi(),
      source(native.get_lo_source()),
      source(native.get_hi_source()),
      [for (k in 0...3) native.get_lo_normal(k)],
      [for (k in 0...3) native.get_hi_normal(k)]);
  }

  static function source(native:Int):Int return native == StockKitNativeConstants.SK_SOURCE_STOCK ? ORIGINAL : native;

  static function check(status:Int, operation:String):Void {
    if (status != StockKitNativeConstants.SK_OK) throw '$operation failed with StockKit error $status';
  }
}
