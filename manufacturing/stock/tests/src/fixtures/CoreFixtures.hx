package fixtures;

import materia.cad.modeling.Part;
import materia.cam.CamContour;
import materia.cam.CamJob;
import materia.spatial.Vec3;
import materia.stock.CutMove;
import materia.stock.CutMoves;
import materia.stock.Stock;
import materia.stock.StockAxis;
import materia.stock.StockLattice;
import materia.stock.StockPreview;
import materia.stock.StockPreviewUpdate;
import materia.stock.StockPreviewWorker;
import materia.stock.StockTimeline;
import materia.toolpath.geometry.PathGeometry;
import materia.toolpath.path.Provenance;
import materia.toolpath.tool.CutterProfile;
import materia.toolpath.tool.Tool;
import oracle.ExactOracle;

/**
  StockKit core through its Haxe API: moves the exact oracle refuses (ramps,
  helices, CamKit's ramped pocket entry) against the sampled reference, stock
  from CadKit meshes, and provenance. Oracle-backed comparisons run inside
  `OracleFixtures` and `ChainFixtures`, which already hold exact stock.
 **/
class CoreFixtures {
  static inline final STOCK_X = 0.04;
  static inline final STOCK_Y = 0.02;
  static inline final STOCK_Z = 0.01;
  static inline final SAMPLES = 1500;

  public static function run():Void {
    ramps();
    helices();
    horizontalLevel();
    rampedPocket();
    meshStock();
    provenance();
    collisions();
    targetComparison();
    timelineAndPreview();
  }

  /** Scrubbing a CamKit pocket matches cutting afresh, and the preview follows it. */
  static function timelineAndPreview():Void {
    final contour = CamContour([
      Vec3(0.01, 0.005, 0),
      Vec3(0.03, 0.005, 0),
      Vec3(0.03, 0.015, 0),
      Vec3(0.01, 0.015, 0)
    ]);
    final tool = Tool.shaped(2, 0.0, CutterProfile.flat(0.002, 0.02));
    final program = CamJob(0.005,
      12000, Vec3(0, 0, 0.005)).pocket(contour, tool, -0.004, 0.01, 0.0015, 0.002).finish();
    final moves = CutMoves.fromProgram(program);
    Assert.check(moves.length > 20, "pocket has enough moves to scrub");
    final lattice = StockLattice({
      originX: 0,
      originY: 0,
      originZ: -STOCK_Z + 0.0002,
      spacing: 0.0004,
      countX: 101,
      countY: 51,
      countZ: 25
    });
    function fresh(count:Int):Stock {
      final stock = Stock.box(lattice, 0, 0, -STOCK_Z, STOCK_X, STOCK_Y, 0);
      stock.cut(moves.slice(0, count));
      return stock;
    }
    // Every grid must scrub back, not only the Z grid the preview reads.
    function same(a:Stock, b:Stock):Bool {
      for (axis in [StockAxis.X, StockAxis.Z]) {
        final grid = lattice.grid(axis);
        final x = a.rays(0, 0, grid.countU, grid.countV, axis);
        final y = b.rays(0, 0, grid.countU, grid.countV, axis);
        for (k in 0...x.length) {
          if (x[k].length != y[k].length) return false;
          for (n in 0...x[k].length) {
            if (x[k][n].lo != y[k][n].lo
              || x[k][n].hi != y[k][n].hi || x[k][n].hiSource != y[k][n].hiSource) {
              return false;
            }
          }
        }
      }
      return true;
    }
    final timeline = StockTimeline(Stock.box(lattice, 0, 0, -STOCK_Z, STOCK_X, STOCK_Y, 0), moves, 7);
    final stock = timeline.stock;
    Assert.check(timeline.position == moves.length && stock.history.length == moves.length,
      "timeline starts at the program's end");
    final opColor = (move:CutMove) -> 0x10000000 * (move.opIndex % 7) + 0x80FF;
    final preview = StockPreview(stock, BySource(opColor, 0xC0C0C0FF), 2);
    final all = preview.update();
    Assert.check(all.length == preview.chunksX * preview.chunksY, "first update meshes every chunk");
    Assert.check(preview.update().length == 0, "an unchanged stock rebuilds nothing");
    for (target in [moves.length - 3, 5, 0, 13, moves.length - 1, 13, 14]) {
      timeline.seek(target);
      final reference = fresh(target);
      Assert.check(same(stock, reference), 'seeking to move $target matches cutting afresh');
      Assert.check(stock.history.length == target, 'history is truncated to move $target');
      reference.dispose();
    }
    final before = preview.update().length;
    timeline.seek(15);
    final changed = preview.update();
    Assert.check(changed.length > 0 && changed.length < preview.chunksX * preview.chunksY,
      'one move rebuilds only the chunks it touched (${changed.length} of ${preview.chunksX * preview.chunksY}, $before before)');
    // Picking a cut surface leads back to its move and source line.
    var picked:Null<CutMove> = null;
    for (chunk in 0...preview.meshes.length) {
      final mesh = preview.meshes[chunk];
      if (mesh == null) continue;
      for (triangle in 0...mesh.triangleCount) {
        if (mesh.sourceAt(triangle) >= 0) {
          picked = preview.pick(chunk, triangle);
          break;
        }
      }
      if (picked != null) break;
    }
    Assert.check(picked != null && moves.contains(picked) && picked.provenance != null,
      "a picked cut surface names its move and source span");
    // Surfaces are coloured by their move's operation.
    final mesh = preview.meshes[changed[0]];
    if (mesh == null) throw "rebuilt chunk has a mesh";
    var coloured = true;
    for (triangle in 0...mesh.triangleCount) {
      final vertex = mesh.indices.getInt32(12 * triangle);
      final rgba = (mesh.colors.get(4 * vertex) << 24) | (mesh.colors.get(4 * vertex + 1)
        << 16) | (mesh.colors.get(4 * vertex + 2) << 8) | mesh.colors.get(4 * vertex + 3);
      final source = mesh.sourceAt(triangle);
      final expected = source < 0 ? 0xC0C0C0FF : opColor(stock.history[source]);
      if (rgba != expected) coloured = false;
    }
    Assert.check(coloured, "preview colours surfaces by operation");
    // A worker contours the same meshes on its own thread, from snapshots, rebuilding only what changed.
    final worker = StockPreviewWorker(stock, BySource(opColor, 0xC0C0C0FF), 2);
    function sameMeshes(update:StockPreviewUpdate):Bool {
      for (k in 0...update.chunks.length) {
        final a = update.meshes[k];
        final b = preview.meshes[update.chunks[k]];
        if (b == null || a.triangleCount != b.triangleCount || a.vertexCount != b.vertexCount
          || a.positions.compare(b.positions) != 0 || a.colors.compare(b.colors) != 0) {
          return false;
        }
      }
      return true;
    }
    Assert.check(worker.refresh() && !worker.refresh(), "a worker runs one refresh at a time");
    worker.wait();
    final first = worker.take();
    Assert.check(first.length == 1 && first[0].chunks.length == preview.chunksX * preview.chunksY
      && sameMeshes(first[0]),
      "the worker's first refresh meshes every chunk as the preview does");
    timeline.seek(moves.length - 1);
    final expected = preview.update();
    Assert.check(worker.refresh(), "an idle worker starts the next refresh");
    worker.wait();
    final second = worker.take();
    Assert.check(second.length == 1 && second[0].chunks.join(",") == expected.join(",") && sameMeshes(second[0]),
      'the worker rebuilds only the chunks that changed (${second.length == 1 ? second[0].chunks.length : -1} of ${expected.length})');
    worker.dispose();
    timeline.dispose();
    stock.dispose();
  }

  /** A pocket deeper than the flutes: the shank rubs, and the holder too once it is low enough. */
  static function collisions():Void {
    final contour = CamContour([
      Vec3(0.01, 0.005, 0),
      Vec3(0.03, 0.005, 0),
      Vec3(0.03, 0.015, 0),
      Vec3(0.01, 0.015, 0)
    ]);
    // 3 mm of flutes on a 6 mm shank, then a 20 mm holder 10 mm above the tip.
    final profile = CutterProfile.flat(0.004, 0.003).withShank(0.004, 0.007).withHolder(0.02, 0.03);
    final tool = Tool.shaped(3, 0.0, profile);
    final program = CamJob(0.02,
      12000, Vec3(0, 0, 0.02)).pocket(contour, tool, -0.008, 0.01, 0.003, 0.004).finish();
    final moves = CutMoves.fromProgram(program);
    final lattice = StockLattice.covering(0, 0, -STOCK_Z, STOCK_X, STOCK_Y, 0, 0.0005);
    final stock = Stock.box(lattice, 0, 0, -STOCK_Z, STOCK_X, STOCK_Y, 0);
    final report = stock.cut(moves);
    // Steps of 4 mm with 3 mm flutes leave 1 mm above the flutes at each
    // level for the shank to rub; the holder, 10 mm up, stays above the
    // stock even at 8 mm down.
    final rubbing = report.collisions();
    Assert.check(rubbing.length > 0, "a pocket deeper than the flutes rubs the shank");
    for (outcome in rubbing) {
      Assert.check(outcome.holderContact == 0, "the holder stays clear of an 8 mm pocket");
      Assert.check(lowest(outcome.move) < -0.003 - 1e-9, "only moves deeper than the flutes rub");
    }
    final totals = report.byOperation();
    var removedTotal = 0.0;
    var rubbed = 0.0;
    for (op in totals) {
      removedTotal += op.removed;
      rubbed += op.shankContact;
    }
    Assert.near(removedTotal, report.removedVolume(), "operation totals add up to the cut", 1e-15);
    Assert.check(rubbed > 0, "operation totals carry the shank contact");
    // Cut 2 mm deeper with a short holder reach: now the holder hits.
    final short = Tool.shaped(4, 0.0, CutterProfile.flat(0.004, 0.003).withHolder(0.02, 0.03));
    final deeper = [for (move in CutMoves.fromProgram(CamJob(0.02, 12000, Vec3(0, 0, 0.02)).pocket(contour,
      short,
      -0.006,
      0.01,
      0.003,
      0.002).finish())) move];
    final fresh = Stock.box(lattice, 0, 0, -STOCK_Z, STOCK_X, STOCK_Y, 0);
    final hits = [for (outcome in fresh.cut(deeper).moves) if (outcome.holderContact > 0) outcome];
    Assert.check(hits.length > 0, "a holder 3 mm above the tip hits a 6 mm pocket");
    fresh.dispose();
    stock.dispose();
  }

  /** A CamKit pocket compared with the finished part, then with a deliberate dip below the floor. */
  static function targetComparison():Void {
    final contour = CamContour([
      Vec3(0.01, 0.005, 0),
      Vec3(0.03, 0.005, 0),
      Vec3(0.03, 0.015, 0),
      Vec3(0.01, 0.015, 0)
    ]);
    final tool = Tool.shaped(2, 0.0, CutterProfile.flat(0.002, 0.02));
    final program = CamJob(0.005,
      12000, Vec3(0, 0, 0.005)).pocket(contour, tool, -0.002, 0.01, 0.0015, 0.002).finish();
    final moves = CutMoves.fromProgram(program);
    final blank = Part.box(STOCK_X, STOCK_Y, STOCK_Z, Min, Min, Max);
    final pocketTool = Part.box(0.02, 0.01, 0.003, Min, Min, Min);
    final pocket = pocketTool.translated(materia.cad.modeling.Vector(0.01, 0.005, -0.002));
    final part = blank.subtract(pocket);
    final mesh = part.shape.tessellate(1e-6, 0.1);
    for (p in [blank, pocketTool, pocket, part]) p.close();
    // Rays off the pocket's round coordinates.
    final lattice = StockLattice({
      originX: 0.00013,
      originY: 0.00017,
      originZ: -STOCK_Z + 0.00019,
      spacing: 0.0005,
      countX: 80,
      countY: 40,
      countZ: 20
    });
    final target = materia.stock.cad.CadStock.fromMesh(lattice, mesh);
    final stock = Stock.box(lattice, 0, 0, -STOCK_Z, STOCK_X, STOCK_Y, 0);
    stock.cut(moves);
    final comparison = stock.compare(target);
    Assert.near(comparison.gougeVolume(), 0, "CamKit's pocket does not gouge its part", 1e-15);
    // A round tool leaves a fillet of its radius in each inside corner.
    final r = 0.001;
    Assert.near(comparison.leftoverVolume(),
      (4 - Math.PI) * r * r * 0.002,
      "leftover is the corner fillets",
      0.25 * (4 - Math.PI) * r * r * 0.002);
    Assert.near(comparison.thickestLeftover(), 0.002, "corner leftover is the pocket's full depth", 1e-12);
    // A stray move 0.1 mm below the floor gouges, and is named.
    final span = Provenance(99, 1, 0);
    final stray = CutMove(tool,
      Path(Line(Vec3(0.015, 0.008, -0.0021), Vec3(0.025, 0.008, -0.0021))),
      Cut,
      99,
      span);
    stock.cut([stray]);
    final gouged = stock.compare(target);
    Assert.near(gouged.deepestGouge(), 0.0001, "the dip is 0.1 mm deep", 1e-12);
    final culprits = gouged.gougingMoves(1e-6);
    Assert.check(culprits.length == 1 && stock.history[culprits[0]] == stray,
      "the gouge is attributed to the stray move");
    // A pass 0.1 mm into the pocket's -y wall, between Z rays: only the Y
    // grid sees it, and a contoured mesh coloured by deviation marks the wall.
    final sideways = CutMove(tool,
      Path(Line(Vec3(0.015, 0.0059, -0.001), Vec3(0.025, 0.0059, -0.001))),
      Cut,
      100,
      span);
    stock.cut([sideways]);
    Assert.near(stock.compare(target).deepestGouge(), 0.0001, "Z rays still see only the dip", 1e-12);
    final along = stock.compareAll(target);
    Assert.check(along.length == 3 && along[1].grid.axis == Y, "tri-dexel stock compares along X, Y and Z");
    Assert.near(along[1].deepestGouge(), 0.0001, "Y rays see the wall 0.1 mm too far", 1e-9);
    final wallCulprits = along[1].gougingMoves(1e-6);
    Assert.check(wallCulprits.length == 1 && stock.history[wallCulprits[0]] == sideways,
      "the wall gouge is attributed to the sideways pass");
    final gougeColor = 0xFF0000FF;
    final surface = stock.contour(0,
      0,
      stock.tilesX(),
      stock.tilesY(),
      ByDeviation(target, 0.00005, 0x00FF00FF, 0xFFFF00FF, gougeColor));
    var wall = 0;
    var floor = 0;
    for (v in 0...surface.vertexCount) {
      final red = surface.colors.get(4 * v) == 0xFF && surface.colors.get(4 * v + 1) == 0;
      if (!red) continue;
      if (Math.abs(surface.normals.getFloat(12 * v + 4)) > 0.99) wall++;
      if (surface.normals.getFloat(12 * v + 8) > 0.99) floor++;
    }
    Assert.check(wall > 0, 'the gouged wall is coloured ($wall vertices)');
    Assert.check(floor > 0, 'the dip in the floor is coloured ($floor vertices)');
    target.dispose();
    stock.dispose();
  }

  static function lowest(move:CutMove):Float return switch move.motion {
    case Path(Ruled(_, _)):
      throw "Point stock fixtures need projected wire slabs";
    case Path(Line(start, end)):
      Math.min(start.z, end.z);
    case Path(Arc(center, _, _, _)):
      center.z;
    case Path(Circular(center, _, _, _, _, rise)):
      center.z + Math.min(0, rise);
    case Framed(_, _):
      throw "core fixtures cut along +Z only";
    case Wire(wire):
      Math.min(Math.min(wire.startA.z, wire.startB.z), Math.min(wire.endA.z, wire.endB.z)) - wire.radius;
  };

  static function ramps():Void {
    final r = 0.003;
    final ramp:PathGeometry = Line(Vec3(0.008, 0.007, 0.001), Vec3(0.032, 0.013, -0.004));
    for (tool in [
      {name: "flat", profile: CutterProfile.flat(2 * r, 0.02)},
      {name: "ball", profile: CutterProfile.ball(2 * r, 0.02)},
      {name: "bull-nose", profile: CutterProfile.bullNose(2 * r, 0.001, 0.02)},
      {name: "V-bit", profile: CutterProfile.vee(2 * r, Math.PI / 2, 0.02)},
      {name: "tapered ball", profile: CutterProfile.taperedBall(0.002, 10 * Math.PI / 180, 2 * r, 0.02)}
    ]) {
      sampled(tool.profile,
        [ramp],
        '${tool.name} ramp');
    }
    // A ramp whose floor rises: the tool climbs out of the stock.
    sampled(CutterProfile.ball(2 * r, 0.02),
      [Line(Vec3(0.03, 0.012, -0.005), Vec3(0.012, 0.008, 0.002))],
      "ball climbing ramp");
  }

  static function helices():Void {
    final r = 0.003;
    function helix(radius:Float, turns:Float):PathGeometry return Circular(Vec3(0.02, 0.01, 0.001),
      radius,
      0.3,
      -2 * Math.PI * turns,
      XY,
      -0.004);
    sampled(CutterProfile.flat(2 * r, 0.02), [helix(0.002, 2)], "flat helix inside its radius");
    sampled(CutterProfile.ball(2 * r, 0.02), [helix(0.004, 1.5)], "ball helix wider than its radius");
    sampled(CutterProfile.bullNose(2 * r, 0.001, 0.02), [helix(0.0025, 3)], "bull-nose helix");
  }

  /**
    CamKit's pocket at a depth its ramp fits: the entry moves in XY and Z
    together, which the OCCT oracle cannot build.
   **/
  static function rampedPocket():Void {
    final contour = CamContour([
      Vec3(0.01, 0.005, 0),
      Vec3(0.03, 0.005, 0),
      Vec3(0.03, 0.015, 0),
      Vec3(0.01, 0.015, 0)
    ]);
    final tool = Tool.shaped(2, 0.0, CutterProfile.flat(0.002, 0.02));
    final program = CamJob(0.005,
      12000, Vec3(0, 0, 0.005)).pocket(contour, tool, -0.001, 0.01, 0.0015, 0.002).finish();
    final moves = CutMoves.fromProgram(program);
    var ramped = false;
    for (move in moves) {
      if (move.motion is Path(Line(start, end))) {
        if (start.z != end.z && (start.x != end.x || start.y != end.y)) ramped = true;
      }
    }
    Assert.check(ramped, "CamKit ramps into this pocket");
    CoreComparison.againstSampled(moves,
      {minX: 0, minY: 0, minZ: -STOCK_Z, maxX: STOCK_X, maxY: STOCK_Y, maxZ: 0},
      SAMPLES,
      "ramped CAM pocket");
  }

  /** Stock cast from CadKit tessellations matches the analytic solids. */
  static function meshStock():Void {
    final lattice = StockLattice({
      originX: -0.0198,
      originY: -0.0098,
      originZ: -0.00018,
      spacing: 0.0004,
      countX: 100,
      countY: 50,
      countZ: 32
    });
    final grid = lattice.grid(Z);
    final part = Part.box(0.03, 0.015, 0.01, Center, Center, Min);
    final mesh = part.shape.tessellate(1e-5, 0.1);
    part.close();
    final fromMesh = materia.stock.cad.CadStock.fromMesh(lattice, mesh);
    final box = Stock.box(lattice, -0.015, -0.0075, 0, 0.015, 0.0075, 0.01);
    Assert.near(fromMesh.intervalCount(), box.intervalCount(), "box mesh covers the box's rays", 0);
    Assert.near(fromMesh.volume(), box.volume(), "box mesh volume matches the box", 1e-15);
    final inside = fromMesh.ray(40, 20);
    Assert.check(inside.length == 1 && inside[0].lo == 0
      && inside[0].hi == 0.01 && inside[0].hiNormal[2] == 1 && inside[0].loSource == Stock.ORIGINAL,
      "box mesh ray keeps exact faces, normals and source");
    fromMesh.dispose();
    box.dispose();

    // A cylinder: rays inside the tessellated circle span its full height.
    final radius = 0.008;
    final cylinder = Part.cylinder(radius, 0.012);
    final cylinderMesh = cylinder.shape.tessellate(1e-6, 0.05);
    cylinder.close();
    final stock = materia.stock.cad.CadStock.fromMesh(lattice, cylinderMesh);
    final rays = stock.rays(0, 0, grid.countU, grid.countV);
    var wrong = 0;
    for (j in 0...grid.countV) {
      for (i in 0...grid.countU) {
        final d = Math.sqrt(grid.u(i) * grid.u(i) + grid.v(j) * grid.v(j));
        final ray = rays[j * grid.countU + i];
        // Chords of the tessellation lie at most the deflection inside the circle.
        if (d < radius - 2e-6) {
          if (ray.length != 1 || ray[0].lo != 0 || ray[0].hi != 0.012) wrong++;
        } else if (d > radius) {
          if (ray.length != 0) wrong++;
        }
      }
    }
    Assert.check(wrong == 0, 'cylinder mesh rays ($wrong wrong)');
    stock.dispose();
  }

  /** Surfaces remember the move that made them, and rapids through stock are reported. */
  static function provenance():Void {
    final tool = Tool.shaped(1, 0.0, CutterProfile.flat(0.006, 0.02));
    final span = Provenance(1, 1, 0);
    final moves = [
      CutMove(tool, Path(Line(Vec3(0.01, 0.01, -0.002), Vec3(0.03, 0.01, -0.002))), Cut, 0, span),
      CutMove(tool, Path(Line(Vec3(0.02, 0.002, -0.001), Vec3(0.02, 0.018, -0.001))), Rapid, 1, span)
    ];
    final lattice = StockLattice({
      originX: 0,
      originY: 0,
      originZ: -STOCK_Z + 0.00025,
      spacing: 0.0005,
      countX: 81,
      countY: 41,
      countZ: 20
    });
    final stock = Stock.box(lattice, 0, 0, -STOCK_Z, STOCK_X, STOCK_Y, 0);
    final report = stock.cut(moves);
    final removed = report.removed();
    Assert.check(removed.length == 2 && removed[0] > 0 && removed[1] > 0, "both moves remove material");
    final rapids = report.rapidContacts();
    Assert.check(rapids.length == 1 && rapids[0].source == 1 && rapids[0].move == moves[1],
      "the rapid through stock is reported");
    final floor = stock.ray(40, 20); // (0.02, 0.01): the slot, then the rapid above it
    Assert.check(floor.length == 1
      && floor[0].hi == -0.002 && floor[0].hiSource == 0 && stock.history[floor[0].hiSource] == moves[0],
      "slot floor points back at its move");
    final crossing = stock.ray(40, 8); // (0.02, 0.004): only the rapid
    Assert.check(crossing.length == 1 && crossing[0].hi == -0.001 && crossing[0].hiSource == 1,
      "rapid's cut points back at the rapid");
    final untouched = stock.ray(2, 2);
    Assert.check(untouched[0].hiSource == Stock.ORIGINAL, "untouched stock keeps its original surface");
    // The same moves on one thread give the same stock.
    final single = Stock.box(lattice, 0, 0, -STOCK_Z, STOCK_X, STOCK_Y, 0);
    single.setThreads(1);
    final again = single.cut(moves).removed();
    Assert.check(again[0] == removed[0] && again[1] == removed[1], "one thread removes the same volumes");
    Assert.check(single.volume() == stock.volume(), "one thread leaves the same stock");
    single.dispose();
    // Cutting again appends to the history.
    stock.cut([moves[0]]);
    Assert.check(stock.history.length == 3, "history grows with every cut");
    stock.dispose();
  }

  /** Cuts `geometry` and checks the stock, then sweeps each move along X and Y rays. */
  static function sampled(profile:CutterProfile, geometry:Array<PathGeometry>, label:String):Void {
    CoreComparison.againstSampled(ExactOracle.pathMoves(profile, geometry),
      {minX: 0, minY: 0, minZ: -STOCK_Z, maxX: STOCK_X, maxY: STOCK_Y, maxZ: 0},
      SAMPLES,
      label);
    horizontal(profile, geometry, label);
  }

  static function horizontal(profile:CutterProfile,
      geometry:Array<PathGeometry>, label:String):Void for (g in geometry) CoreComparison.sweepAgainstSampled(profile,
    g,
    {minX: 0, minY: 0, minZ: -STOCK_Z, maxX: STOCK_X, maxY: STOCK_Y, maxZ: 0.004},
    SAMPLES,
    '$label (horizontal rays)');

  /**
    Level lines, arcs and plunges along X and Y rays. Once X and Y grids exist
    these are checked exactly against the OCCT oracle too.
   **/
  static function horizontalLevel():Void {
    final r = 0.003;
    final moves:Array<PathGeometry> = [
      Line(Vec3(0.008, 0.006, -0.004), Vec3(0.033, 0.013, -0.004)),
      Circular(Vec3(0.02, 0.01, -0.003), 0.006, 0.4, 3.9, XY, 0),
      Circular(Vec3(0.02, 0.01, -0.003), 0.002, -1.0, -2 * Math.PI, XY, 0),
      Line(Vec3(0.02, 0.011, 0.001), Vec3(0.02, 0.011, -0.006))
    ];
    for (tool in [
      {name: "flat", profile: CutterProfile.flat(2 * r, 0.02)},
      {name: "ball", profile: CutterProfile.ball(2 * r, 0.02)},
      {name: "bull-nose", profile: CutterProfile.bullNose(2 * r, 0.001, 0.02)},
      {name: "V-bit", profile: CutterProfile.vee(2 * r, 60 * Math.PI / 180, 0.02)}
    ]) {
      horizontal(tool.profile,
        moves,
        '${tool.name} level moves');
    }
  }
}
