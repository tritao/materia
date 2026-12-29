import materia.assembly.AssemblyFrames as F;
import materia.cad.modeling.Part;
import materia.cad.modeling.Vector;
import materia.machine.assembly.PosedParts;
import materia.spatial.Vec3;
import materia.stock.CutFrame;
import materia.stock.CutMoves;
import materia.stock.Stock;
import materia.stock.StockAxis;
import materia.stock.StockLattice;

/** A precision bore as measured on the cut stock: its size and centre at each measured depth (part frame, mm). */
typedef BoreMeasure = {
  feature:String,
  nominal:Float,
  diameters:Array<Float>,
  centres:Array<{along:Float, x:Float, y:Float}>
};

/**
  DT9b: both housing programs cut on one bar, then the cut compared with the finished housing and the precision bores
  inspected against the drawing (DRILL_TAP_PLAN.md DT9).

  The stock lives in the part frame. Each program's moves are its work coordinates turned into the part by the index
  the A axis holds (`DrillTapHousingProgram.workFrame` inverted), so Op 1 and Op 2 cut the same stock. Between them the
  bar ends go, as parting takes them. Op 1 is compared with the in-process part and the bar ends, Op 2
  with the finished housing.
  Bores are measured from the stock's own rays across them: wall crossings at several depths, a least-squares circle
  at each depth, diameter and centre.
 **/
class DrillTapHousingCut {
  /** Ray spacing, mm. */
  static inline final SPACING:Float = 0.25;
  /** What the finished housing may carry over its drawing, cm³: the drum–stem junction's blend (0.12 cm³ today). */
  static inline final LEFTOVER_CM3:Float = 0.2;
  /** Leftover the drawing tolerates anywhere, mm: the tab blends' and the junction's ±0.1. */
  static inline final TOLERANCE:Float = 0.1;
  /** A thousandth of a cubic millimetre: grazing, not a rapid or holder in the stock (as `MachiningStock`). */
  static inline final CONTACT_VOLUME:Float = 1e-12;

  static var assertions = 0;

  static function check(ok:Bool, label:String):Void {
    assertions++;
    if (!ok) throw label;
  }

  static function round(v:Float, digits:Int = 4):Float {
    final scale = Math.pow(10, digits);
    return Math.fround(v * scale) / scale;
  }

  /** The part frame's place of `setup`'s work coordinates at the index the A joint `position` gives, metres. */
  static function turn(l:DrillTapLayout, setup:String, position:Float):CutFrame {
    final degrees = (360 - position * 180 / Math.PI) % 360;
    final toPart = F.inverse(DrillTapHousingProgram.workFrame(l, setup, degrees));
    function axis(x:Float, y:Float, z:Float):Vec3 {
      final v = F.transformVector(toPart, x, y, z);
      return Vec3(v.x, v.y, v.z);
    }
    final o = F.transformPoint(toPart, 0, 0, 0);
    return CutFrame(Vec3(o.x / 1000, o.y / 1000, o.z / 1000), axis(1, 0, 0), axis(0, 1, 0), axis(0, 0, 1));
  }

  /** The bar ends past the parting planes, held by the chuck and the tailstock (part frame). */
  static function barEnds():Array<Part> {
    final reach = ReferenceHousing.partingReach();
    final half = ReferenceHousing.BAR / 2;
    final len = ReferenceHousing.GRIP + ReferenceHousing.PARTING;
    final c = ReferenceHousing.BAR_CENTRE;
    return [for (side in [1, -1])
      materia.machine.component.PartRecordings.evaluate(b -> b.boxBetween(side > 0 ? reach : -reach - len,
      side > 0 ? reach + len : -reach, c.y - half, c.y + half, c.z - half, c.z + half))];
  }

  /**
    Takes away everything past the parting planes, as parting the housing from the bar ends does: a cutter wider than
    the bar, its axis along each end, its tip on the plane. Returns the volume removed, cubic metres.
   **/
  static function transfer(stock:Stock):Float {
    final reach = ReferenceHousing.partingReach() / 1000;
    final c = ReferenceHousing.BAR_CENTRE;
    final wide = materia.toolpath.tool.Tool(99, 0.4, 0.4);
    final span = materia.toolpath.path.Provenance.cam(0, "transfer");
    final moves = [for (side in [1.0, -1.0]) {
      // The cutter's axis along the end, outwards: frame x = y × z.
      final frame = CutFrame(Vec3(side * reach, c.y / 1000, c.z / 1000), Vec3(0, side, 0),
        Vec3(0, 0, 1),
        Vec3(side, 0, 0));
      materia.stock.CutMove(wide, Framed(Line(Vec3(0, 0, 0), Vec3(0, 0, 0.001)), frame), Cut, 0, span);
    }];
    return stock.cut(moves).removedVolume();
  }

  /**
    How far the leftover stands off the part, mm, and where (part frame, mm): at every grid node in leftover, the nearest
    part surface along X, Y or Z, the least of the three. The part lies at most that far from the node, so the largest
    is a bound on the deepest step from above, within the ray spacing. Nodes `allowed` (an edge state) are left out.
   **/
  static function deepestStep(stock:Stock, goal:Stock, lattice:StockLattice, allowed:(Vector) -> Bool, ?dump:String):{
    depth:Float,
    at:Vector
  } {
    final rows = std.text.StringBuilder();
    var deepest = {depth: 0.0, at: Vector(0, 0, 0)};
    final gx = lattice.grid(X), gy = lattice.grid(Y), gz = lattice.grid(Z);
    final alongX = goal.rays(0, 0, gx.countU, gx.countV, X), alongY = goal.rays(0, 0, gy.countU, gy.countV, Y);
    final alongZ = goal.rays(0, 0, gz.countU, gz.countV, Z), cut = stock.rays(0, 0, gz.countU, gz.countV, Z);
    function reach(ray:Array<materia.stock.StockInterval>, c:Float):Float {
      var best = Math.POSITIVE_INFINITY;
      for (p in ray) best = Math.min(best, if (c < p.lo) p.lo - c else if (c > p.hi) c - p.hi else 0.0);
      return best;
    }
    for (j in 0...gz.countV) {
      for (i in 0...gz.countU) {
        final r = j * gz.countU + i;
        for (iv in cut[r]) {
          final k0 = Math.ceil((iv.lo - lattice.originZ) / lattice.spacing),
            k1 = Math.floor((iv.hi - lattice.originZ) / lattice.spacing);
          for (k in k0...k1 + 1) {
            final z = lattice.z(k), along = reach(alongZ[r], z);
            if (along == 0 || (dump == null && along <= deepest.depth / 1000)) continue;
            final d = Math.min(along,
              Math.min(reach(alongX[k * gx.countU + j], lattice.x(i)), reach(alongY[k * gy.countU + i], lattice.y(j))));
            if (dump != null
              && d > 1e-4) {
              rows.append('${lattice.x(i) * 1000} ${lattice.y(j) * 1000} ${z * 1000} ${d * 1000}\n');
            }
            final at = Vector(lattice.x(i) * 1000, lattice.y(j) * 1000, z * 1000);
            if (d * 1000 > deepest.depth && !allowed(at)) deepest = {depth: d * 1000, at: at};
          }
        }
      }
    }
    if (dump != null) std.fs.Files.writeText(dump, rows.toString()).unwrap();
    return deepest;
  }

  /** Each grid's rays as text, a row per ray with material: u v (its place) and the material's total length, metres. */
  static function dumpRays(stock:Stock, lattice:StockLattice, path:String):Void {
    for (axis in [StockAxis.X, StockAxis.Y, StockAxis.Z]) {
      final grid = lattice.grid(axis);
      final out = std.text.StringBuilder();
      final rows = stock.rays(0, 0, grid.countU, grid.countV, axis);
      for (j in 0...grid.countV) {
        for (i in 0...grid.countU) {
          var length = 0.0;
          for (iv in rows[j * grid.countU + i]) length += iv.hi - iv.lo;
          if (length > 0) out.append('${grid.originU + i * grid.spacing} ${grid.originV + j * grid.spacing} $length\n');
        }
      }
      std.fs.Files.writeText('$path-$axis.txt', out.toString()).unwrap();
    }
  }

  static function meshStock(lattice:StockLattice, part:Part):Stock {
    // Millimetres to the stock's metres.
    final mesh = part.shape.tessellate(1e-3, 0.05);
    final positions = [for (k in 0...mesh.vertexCount * 3) mesh.vertices.getDouble(8 * k) / 1000];
    return Stock.fromTriangles(lattice, positions, [for (k in 0...mesh.indexCount) mesh.indices.getInt32(4 * k)]);
  }

  public static function main():Void {
    final l = DrillTapLayout();
    final plan = DrillTapProcessPlan.plan(l);
    final tips:Array<DrillTapHousingProgram.HoleTip> = [];
    final programs = [for (setup in ["op1", "op2"]) DrillTapHousingProgram.build(l, plan.ops, setup,
      plan.roughingCm3PerMin, tips)];
    final bar = ReferenceHousing.stock();
    final box = PosedParts.boxOf(bar);
    final s = SPACING / 1000;
    final lattice = StockLattice.covering(box.minX / 1000, box.minY / 1000, box.minZ / 1000, box.maxX / 1000,
      box.maxY / 1000, box.maxZ / 1000, s);
    final stock = Stock.box(lattice, box.minX / 1000, box.minY / 1000, box.minZ / 1000, box.maxX / 1000,
      box.maxY / 1000,
      box.maxZ / 1000);
    final initial = stock.volume();
    final rows:Array<{
      setup:String,
      moves:Int,
      removedCm3:Float,
      rapidContacts:Int,
      holderContacts:Int,
      leftoverCm3:Float,
      deepestStepMm:Float,
      gougeMm3:Float,
      deepestGougeMm:Float
    }> = [];
    for (p in programs) {
      if (p.setup == "op2") {
        // The transfer: the cell parts the housing from the bar ends and takes them away.
        final away = transfer(stock);
        println('Transfer: the bar ends leave with ${round(away * 1e6, 1)} cm³');
      }
      final origin = Vec3(p.workOffset[0] / 1000, p.workOffset[1] / 1000, p.workOffset[2] / 1000);
      final moves = CutMoves.fromProgram(p.program, origin, (joint, position) -> {
        check(joint == DrillTapHousingProgram.A_JOINT, '${p.setup} indexes only the A axis');
        return turn(l, p.setup, position);
      });
      final started = std.time.Clock.unixTime();
      final report = stock.cut(moves);
      final rapid = report.rapidContacts(CONTACT_VOLUME);
      final holder = report.collisions(CONTACT_VOLUME);
      final removed = report.removedVolume() * 1e9;
      println('${p.setup}: ${moves.length} moves cut ${round(removed / 1000, 1)} cm³ in ${round(std.time.Clock.unixTime() - started, 1)} s; '
        + '${rapid.length} rapids and ${holder.length} holders touched the stock');
      for (o in rapid.concat(holder).slice(0, 4)) {
        var from = "";
        var to = "";
        if (p.program.ops[o.move.opIndex] is Move(_, g, _, _, _)) {
          function mm(q:Vec3):String return '(${round(q.x * 1000, 2)}, ${round(q.y * 1000, 2)}, ${round(q.z * 1000, 2)})';
          from = mm(materia.toolpath.geometry.GeometryTools.pointAt(g, 0));
          to = mm(materia.toolpath.geometry.GeometryTools.pointAt(g,
            materia.toolpath.geometry.GeometryTools.length(g)));
        }
        println('  ${o.move.kind} at op ${o.move.opIndex} (${o.move.provenance.featureRef}) $from to $to work mm: '
          + 'cut ${round(o.removed * 1e9, 3)} mm³, holder ${round(o.holderContact * 1e9, 3)} mm³');
      }
      check(rapid.length == 0, '${p.setup}: no rapid cuts stock');
      check(holder.length == 0, '${p.setup}: no shank or holder meets the stock');
      // Op 1 against the in-process part and the bar ends; Op 2 against the finished housing.
      var goalPart:Part;
      if (p.setup == "op1") {
        final pieces = [l.inProcessPart()].concat(barEnds());
        goalPart = Part.fuseAll(pieces);
        for (piece in pieces) piece.close();
      } else {
        goalPart = l.housing.geometry();
      }
      final goal = meshStock(lattice, goalPart);
      goalPart.close();
      var worst = {gouge: 0.0, leftoverVolume: 0.0, gougeVolume: 0.0};
      for (c in stock.compareAll(goal)) {
        worst = {
          gouge: Math.max(worst.gouge, c.deepestGouge() * 1000),
          leftoverVolume: Math.max(worst.leftoverVolume, c.leftoverVolume() * 1e9),
          gougeVolume: Math.max(worst.gougeVolume, c.gougeVolume() * 1e9)
        };
      }
      final dump = std.process.Environment.variable("DT_HEIGHTS");
      if (dump != null) {
        dumpRays(stock, lattice, '$dump-${p.setup}');
        dumpRays(goal, lattice, '$dump-${p.setup}-target');
      }
      // The finished housing may carry the junction's blend: within the edge state of the crease, and a node's spacing.
      final blend = ReferenceHousing.JUNCTION_BLEND + SPACING;
      final step = deepestStep(stock, goal, lattice,
        p.setup == "op1" ? (_ -> false) : (at -> ReferenceHousing.creaseDistance(at) <= blend),
        dump == null ? null : '$dump-${p.setup}-steps.txt');
      goal.dispose();
      println('  against ${p.setup == "op1" ? "the in-process part" : "the finished housing"}: leftover ${round(worst.leftoverVolume / 1000, 2)} cm³ '
        + '(${round(step.depth, 3)} mm deep${p.setup == "op1" ? "" : " outside the junction blend"} at ${round(step.at.x, 1)}, ${round(step.at.y, 1)}, ${round(step.at.z, 1)}), gouge ${round(worst.gougeVolume, 3)} mm³ (deepest ${round(worst.gouge, 4)} mm)');
      check(worst.gouge < SPACING / 10, '${p.setup} does not cut into the part: deepest gouge ${worst.gouge} mm');
      // What 3+1 waterline steps leave at the drum-stem junction, and Op 1's corners round the tabs that Op 2 takes.
      check(worst.leftoverVolume / 1000 < (p.setup == "op1" ? 15 : LEFTOVER_CM3),
        '${p.setup} leaves ${worst.leftoverVolume / 1000} cm³');
      if (p.setup == "op2") {
        check(step.depth <= TOLERANCE,
          'the housing is within ${TOLERANCE} mm outside the junction blend: ${step.depth} mm at ${step.at}');
      }
      rows.push({
        setup: p.setup,
        moves: moves.length,
        removedCm3: removed / 1000,
        rapidContacts: rapid.length,
        holderContacts: holder.length,
        leftoverCm3: worst.leftoverVolume / 1000,
        deepestStepMm: step.depth,
        gougeMm3: worst.gougeVolume,
        deepestGougeMm: worst.gouge
      });
    }
    println('Removed ${round((initial - stock.volume()) * 1e6, 1)} cm³ of the ${round(initial * 1e6, 1)} cm³ bar');

    final bores = inspect(stock, lattice, l.housing);
    for (b in bores) {
      var spread = 0.0;
      for (d in b.diameters) spread = Math.max(spread, Math.abs(d - b.nominal));
      println('${b.feature}: Ø${b.nominal} measured ${[for (d in b.diameters) round(d, 4)].join(", ")} at ${b.centres.length} depths');
      check(spread < 0.005, '${b.feature} is cut to size: ${spread} mm off');
    }
    // Coaxiality to datum A, the gear register's axis: twice the largest radial offset of a bore centre from it.
    final datum = bores.filter(b -> b.feature == "gear-register")[0];
    var ax = 0.0;
    var ay = 0.0;
    for (c in datum.centres) {
      ax += c.x / datum.centres.length;
      ay += c.y / datum.centres.length;
    }
    final coaxial:Array<{feature:String, coaxiality:Float}> = [];
    for (b in bores) {
      if (b.feature == "stator-bore" || b.feature == "rotor-bearing-seat") {
        var worstOffset = 0.0;
        for (c in b.centres) {
          worstOffset = Math.max(worstOffset,
            Math.sqrt(Math.pow(c.x - ax, 2) + Math.pow(c.y - ay, 2)));
        }
        println('${b.feature}: coaxial to A within Ø${round(2 * worstOffset, 5)} (drawing Ø0.01)');
        check(2 * worstOffset <= 0.01, '${b.feature} coaxiality');
        coaxial.push({feature: b.feature, coaxiality: 2 * worstOffset});
      }
    }
    final dir = std.process.Environment.variable("MATERIA_ROOT")
      + "/manufacturing/machine/tests/bench-mill/build/drill-tap";
    std.fs.Files.createDirectory(dir).unwrap();
    std.fs.Files.writeText('$dir/housing-cut.json',
      std.json.Json.print(materia.cad.parametric.DocumentCodec.toJsonValue({
        status: "DT9b cut of both programs on one bar, headless",
        spacingMm: SPACING,
        programs: rows,
        bores: bores,
        coaxiality: coaxial
      }), "  ")).unwrap();
    bar.close();
    stock.dispose();
    println('Drill-tap housing cut: $assertions assertions');
  }

  /**
    The precision bores from the stock's rays: at depths inside each bore, the rays crossing it near its axis give wall
    points, and a least-squares circle through them its diameter and centre.
   **/
  static function inspect(stock:Stock, lattice:StockLattice, housing:ReferenceHousing):Array<BoreMeasure> {
    final out:Array<BoreMeasure> = [];
    for (f in housing.features) {
      if (f.kind == "precision-bore") {
        final radius = f.diameter() / 2;
        final depth = f.depth();
        final n = f.approach;
        // The bore runs into the part along -n from its entry; measure 1 mm in from each end and between.
        final front = n.z > 0.5;
        final measures:Array<Float> = [for (k in 0...3) 1 + (depth - 2) * k / 2];
        final diameters:Array<Float> = [];
        final centres:Array<{along:Float, x:Float, y:Float}> = [];
        for (m in measures) {
          final at = f.entry.subtract(n.scale(m));
          // Front bores: rays along X and Y at height z; the socket: rays along X and Z at depth y.
          final axisCoord = front ? at.z : at.y;
          final k = Math.round((axisCoord / 1000 - (front ? lattice.originZ : lattice.originY)) / lattice.spacing);
          final level = (front ? lattice.originZ : lattice.originY) + k * lattice.spacing;
          final points:Array<{u:Float, v:Float}> = [];
          // u, v: the two coordinates across the bore (front: x, y; socket: x, z).
          final cu = at.x / 1000;
          final cv = (front ? at.y : at.z) / 1000;
          for (offset in [-0.6, -0.3, 0.0, 0.3, 0.6]) {
            // Rays along u at v = cv + offset r, and along v at u = cu + offset r.
            for (along in [0, 1]) {
              final fixed = (along == 0 ? cv : cu) + offset * radius / 1000;
              final axis:StockAxis = if (along == 0) X else if (front) Y else Z;
              final ray = rayAt(stock, lattice, axis, front, fixed, level);
              if (ray == null) continue;
              final centre = along == 0 ? cu : cv;
              var gapLo = Math.NEGATIVE_INFINITY;
              var gapHi = Math.POSITIVE_INFINITY;
              for (iv in ray.intervals) {
                if (iv.hi <= centre) gapLo = Math.max(gapLo, iv.hi);
                if (iv.lo >= centre) gapHi = Math.min(gapHi, iv.lo);
              }
              if (!Math.isFinite(gapLo) || !Math.isFinite(gapHi)) continue;
              for (wall in [gapLo, gapHi])
                points.push(along == 0 ? {u: wall * 1000, v: ray.fixed * 1000} : {u: ray.fixed * 1000, v: wall * 1000});
            }
          }
          if (points.length < 6) throw '${f.id}: too few wall points at $m mm';
          final circle = fit(points);
          diameters.push(2 * circle.r);
          centres.push({along: level * 1000, x: circle.cu, y: circle.cv});
        }
        out.push({feature: f.id, nominal: 2 * radius, diameters: diameters, centres: centres});
      }
    }
    return out;
  }

  /** The ray along `axis` nearest the line at `fixed` across it and `level` along the bore axis; its fixed coordinate. */
  static function rayAt(stock:Stock, lattice:StockLattice, axis:StockAxis, front:Bool, fixed:Float, level:Float):Null<{
    intervals:Array<materia.stock.StockInterval>,
    fixed:Float
  }> {
    final grid = lattice.grid(axis);
    // Front bores: X rays through (y = fixed, z = level), Y rays through (x = fixed, z = level).
    // The socket: X rays through (y = level, z = fixed), Z rays through (x = fixed, y = level).
    var u:Float, v:Float;
    switch axis {
      case X:
        u = front ? fixed : level;
        v = front ? level : fixed;
      case Y:
        u = fixed;
        v = level;
      case Z:
        u = fixed;
        v = level;
    }
    final i = Math.round((u - grid.originU) / grid.spacing), j = Math.round((v - grid.originV) / grid.spacing);
    if (i < 0 || j < 0 || i >= grid.countU || j >= grid.countV) return null;
    final actual = grid.originU + i * grid.spacing, other = grid.originV + j * grid.spacing;
    final across = switch axis {
      case X: front ? actual : other;
      case _: actual;
    };
    return {intervals: stock.ray(i, j, axis), fixed: across};
  }

  /** Least-squares (Kåsa) circle through `points`. */
  static function fit(points:Array<{u:Float, v:Float}>):{cu:Float, cv:Float, r:Float} {
    // Solve for a, b, c in u² + v² = a u + b v + c.
    final m = [[0.0, 0.0, 0.0], [0.0, 0.0, 0.0], [0.0, 0.0, 0.0]], rhs = [0.0, 0.0, 0.0];
    for (p in points) {
      final row = [p.u, p.v, 1.0], value = p.u * p.u + p.v * p.v;
      for (a in 0...3) {
        for (b in 0...3) m[a][b] += row[a] * row[b];
        rhs[a] += row[a] * value;
      }
    }
    // Gaussian elimination with partial pivoting.
    for (col in 0...3) {
      var pivot = col;
      for (r in col + 1...3) {
        if (Math.abs(m[r][col]) > Math.abs(m[pivot][col])) pivot = r;
      }
      final tmp = m[col];
      m[col] = m[pivot];
      m[pivot] = tmp;
      final t = rhs[col];
      rhs[col] = rhs[pivot];
      rhs[pivot] = t;
      for (r in col + 1...3) {
        final factor = m[r][col] / m[col][col];
        for (c in col...3) m[r][c] -= factor * m[col][c];
        rhs[r] -= factor * rhs[col];
      }
    }
    final x = [0.0, 0.0, 0.0];
    var i = 2;
    while (i >= 0) {
      var sum = rhs[i];
      for (c in i + 1...3) sum -= m[i][c] * x[c];
      x[i] = sum / m[i][i];
      i--;
    }
    final cu = x[0] / 2, cv = x[1] / 2;
    return {cu: cu, cv: cv, r: Math.sqrt(x[2] + cu * cu + cv * cv)};
  }
}
