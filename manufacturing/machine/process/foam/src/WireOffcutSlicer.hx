package materia.machine.process.foam;

import materia.machine.process.foam.WireCuttingStock.WireStock;
import materia.machine.process.foam.WireOffcutHull.HullRecord;
import materia.machine.process.foam.WireOffcutPhysics.WireMaterialBody;
import materia.sim.SimInertialProperties;
import materia.sim.SimObjectConfiguration;
import materia.sim.SimShape;
import std.collections.ReadonlyArray;
import materia.stock.StockAxis;
import materia.stock.StockMaterialPrisms;
import materia.stock.StockMaterialPrisms.StockMaterialPrism;

/**
 * Slices cut stock into collision prisms, compacts them into certified-disjoint hulls,
 * and derives each offcut's mass, inertia and body configuration.
 */
internal class WireOffcutSlicer {
  /**
   * Raw double-precision vertex payload for one authored collision shape.
   * This resource limit does not change the enclosure's geometric bound.
   */
  static inline final MAX_BODY_VERTEX_BYTES = 16 * 1024 * 1024;
  static inline final TARGET_BODY_PRISMS = 512;
  static inline final COARSE_UNSPLIT_PRISM_LIMIT = 256;
  /**
   * MuJoCo rejects dynamic bodies whose smallest principal inertia eigenvalue
   * falls below `mjEPS` (1e-14). A sliver below this threshold cannot become
   * an independent dynamic body; `carryLight` keeps it with a piece that can.
   */
  static inline final MIN_DYNAMIC_PRINCIPAL_INERTIA = 1e-13;

  static function minPrincipalInertia(inertia:Array<Float>):Float {
    final a00 = inertia[0];
    final a01 = inertia[1];
    final a02 = inertia[2];
    final a11 = inertia[4];
    final a12 = inertia[5];
    final a22 = inertia[8];
    final m = [[a00, a01, a02], [a01, a11, a12], [a02, a12, a22]];
    for (_ in 0...12) {
      var p = 0;
      var q = 1;
      var best = Math.abs(m[0][1]);
      if (Math.abs(m[0][2]) > best) {
        p = 0;
        q = 2;
        best = Math.abs(m[0][2]);
      }
      if (Math.abs(m[1][2]) > best) {
        p = 1;
        q = 2;
        best = Math.abs(m[1][2]);
      }
      if (!(best > 0)) break;
      final app = m[p][p];
      final aqq = m[q][q];
      final apq = m[p][q];
      final tau = (aqq - app) / (2.0 * apq);
      final t = tau >= 0 ? 1.0 / (tau + Math.sqrt(1.0 + tau * tau)) : -1.0 / (-tau + Math.sqrt(1.0 + tau * tau));
      final c = 1.0 / Math.sqrt(1.0 + t * t);
      final s = t * c;
      m[p][p] = app - t * apq;
      m[q][q] = aqq + t * apq;
      m[p][q] = 0.0;
      m[q][p] = 0.0;
      final r = 3 - p - q;
      final arp = m[r][p];
      final arq = m[r][q];
      final nrp = c * arp - s * arq;
      final nrq = s * arp + c * arq;
      m[r][p] = nrp;
      m[p][r] = nrp;
      m[r][q] = nrq;
      m[q][r] = nrq;
    }
    return Math.min(m[0][0], Math.min(m[1][1], m[2][2]));
  }

  static function representableInPhysics(piece:WireStock):Bool {
    final mass = piece.stock.massProperties(piece.density);
    return Math.isFinite(mass.mass) && mass.mass > 1e-12
      && minPrincipalInertia(mass.inertia) >= MIN_DYNAMIC_PRINCIPAL_INERTIA;
  }

  /**
   * Partition of detached pieces into those MuJoCo can simulate. Closing
   * kerfs leave slivers too light for a body of their own. No later cut need
   * ever reach one, so it must not hold back the release of the real pieces:
   * it rides with the heaviest, whose mass and inertia it changes least.
   */
  public static function carryLight(parts:ReadonlyArray<WireStock>):Array<Array<Int>> {
    final heavy:Array<Int> = [];
    final light:Array<Int> = [];
    var carrier = -1;
    var most = 0.0;
    for (i in 0...parts.length) {
      if (!representableInPhysics(parts[i])) {
        light.push(i);
        continue;
      }
      final volume = parts[i].stock.volume();
      if (carrier < 0 || volume > most) {
        carrier = i;
        most = volume;
      }
      heavy.push(i);
    }
    if (heavy.length < 2) return [[for (i in 0...parts.length) i]];
    return [for (i in heavy) i == carrier ? [i].concat(light) : [i]];
  }

  public static function extractPrisms(piece:WireStock, ?expansion:Float):Array<StockMaterialPrism> {
    final material = piece.stock;
    final maxPrisms = (MAX_BODY_VERTEX_BYTES / (8 * 3 * 8)).toInt();
    final workBudget = WireCuttingStock.materialWork(material);
    if (expansion != null) {
      return material.materialPrisms(expansion, maxPrisms, workBudget).prisms;
    }
    var attempt = material.lattice.spacing / 4;
    final softMax = material.lattice.spacing * 2;
    final hardMax = material.lattice.spacing * 16;
    var built:Null<StockMaterialPrisms> = null;
    while (attempt <= softMax && built == null) {
      try built = material.materialPrisms(attempt, TARGET_BODY_PRISMS, workBudget)
      catch (_:Exception) attempt *= 2;
    }
    if (built == null) {
      attempt = material.lattice.spacing;
      while (built == null) {
        try built = material.materialPrisms(attempt, maxPrisms, workBudget)
        catch (error:Exception) {
          if (attempt * 2 > hardMax) throw error;
          attempt *= 2;
        }
      }
    }
    return built.prisms;
  }

  public static function configurationFromHulls(piece:WireStock, previous:SimObjectConfiguration,
      hulls:Array<Array<Float>>):SimObjectConfiguration {
    final mass = piece.stock.massProperties(piece.density);
    if (!(mass.mass > 0)) throw "Wire material with no represented volume cannot become a physical body";
    return previous.freeBody(SimShape.compoundConvex(hulls), mass.mass,
      SimInertialProperties([mass.center.x, mass.center.y, mass.center.z], mass.inertia));
  }

  public static function configuration(cutting:WireCuttingStock, piece:WireStock, previous:SimObjectConfiguration,
      ?expansion:Float,
      allowCoarse:Bool = false):SimObjectConfiguration {
    final material = piece.stock;
    final mass = material.massProperties(piece.density);
    if (!(mass.mass > 0)) throw "Wire material with no represented volume cannot become a physical body";
    final workBudget = WireCuttingStock.materialWork(material);
    if (allowCoarse && expansion == null) {
      final gridCells = material.lattice.countX * 1.0 * material.lattice.countY;
      if (gridCells <= 100000) {
        var exact:Null<StockMaterialPrisms> = null;
        try exact = material.materialPrisms(material.lattice.spacing / 4, COARSE_UNSPLIT_PRISM_LIMIT, workBudget)
        catch (_:Exception) {
          // Over the prism or work budget: the coarser body below stands in.
        }
        if (exact != null) {
          return previous.freeBody(SimShape.compoundConvex(buildPrismHulls(exact.prisms)), mass.mass,
            SimInertialProperties([mass.center.x, mass.center.y, mass.center.z], mass.inertia));
        }
      }
      var bounds = cutting.lastMaterialBounds;
      if (bounds == null) {
        var x0 = Math.POSITIVE_INFINITY;
        var x1 = Math.NEGATIVE_INFINITY;
        var y0 = Math.POSITIVE_INFINITY;
        var y1 = Math.NEGATIVE_INFINITY;
        var z0 = Math.POSITIVE_INFINITY;
        var z1 = Math.NEGATIVE_INFINITY;
        for (component in material.components()) {
          if (!(component.volume > 0)) continue;
          if (component.min.x < x0) x0 = component.min.x;
          if (component.max.x > x1) x1 = component.max.x;
          if (component.min.y < y0) y0 = component.min.y;
          if (component.max.y > y1) y1 = component.max.y;
          if (component.min.z < z0) z0 = component.min.z;
          if (component.max.z > z1) z1 = component.max.z;
        }
        final half = material.lattice.spacing * 0.5;
        if (x1 >= x0 && y1 >= y0 && z1 > z0) bounds = [x0 - half, x1 + half, y0 - half, y1 + half, z0, z1];
      }
      if (bounds != null) {
        final minX = bounds[0];
        final maxX = bounds[1];
        final minY = bounds[2];
        final maxY = bounds[3];
        final z0 = bounds[4];
        final z1 = bounds[5];
        final hull = [
          minX, minY, z0, maxX, minY, z0, minX, maxY, z0, maxX, maxY, z0,
          minX, minY, z1, maxX, minY, z1, minX, maxY, z1, maxX, maxY, z1
        ];
        return previous.freeBody(SimShape.compoundConvex([hull]), mass.mass,
          SimInertialProperties([mass.center.x, mass.center.y, mass.center.z], mass.inertia));
      }
    }
    final prisms = extractPrisms(piece, expansion);
    return previous.freeBody(SimShape.compoundConvex(buildPrismHulls(prisms)), mass.mass,
      SimInertialProperties([mass.center.x, mass.center.y, mass.center.z], mass.inertia));
  }

  static inline final COMPACTION_CLEARANCE = 1e-5;

  static function prismToVerts(p:StockMaterialPrism):Array<Float> {
    return [
      p.minX, p.minY, p.loZ[0], p.maxX, p.minY, p.loZ[1], p.minX, p.maxY, p.loZ[2], p.maxX, p.maxY, p.loZ[3],
      p.minX, p.minY, p.hiZ[0], p.maxX, p.minY, p.hiZ[1], p.minX, p.maxY, p.hiZ[2], p.maxX, p.maxY, p.hiZ[3]
    ];
  }

  /**
   * Top-down 3D convex-hull compaction of a piece's certified prisms against
   * all sibling pieces. Every emitted hull strictly encloses its input prism
   * subset (either an axis-aligned box or an exact 3D convex hull) and is
   * certified disjoint from every sibling hull by at least `margin`.
   */
  static function compactCluster(cluster:Array<HullRecord>, others:Array<HullRecord>,
      prefixMaxX:Array<Float>, margin:Float, out:Array<HullRecord>):Void {
    if (cluster.length == 0) return;
    if (cluster.length == 1) {
      out.push(cluster[0]);
      return;
    }
    final flat = WireOffcutHull.encloseFlatHull(cluster);
    var blocker = WireOffcutHull.firstOverlapping(flat, others, prefixMaxX, margin);
    if (blocker == null) {
      out.push(flat);
      return;
    }
    final hull = WireOffcutHull.quickhull3D(cluster);
    if (hull != null) {
      final hullBlocker = WireOffcutHull.firstOverlapping(hull, others, prefixMaxX, margin);
      if (hullBlocker == null) {
        out.push(hull);
        return;
      }
      blocker = hullBlocker;
    }
    // 1. Check for a clean horizontal Z-gap (e.g. lower vs upper waste slabs).
    final byZ = cluster.copy();
    byZ.sort((u, v) -> std.Comparison.compare(u.minZ, v.minZ));
    var runMaxZ = byZ[0].maxZ;
    var splitIdx = -1;
    for (k in 1...byZ.length) {
      if (byZ[k].minZ > runMaxZ + 1e-9) {
        splitIdx = k;
        break;
      }
      if (byZ[k].maxZ > runMaxZ) runMaxZ = byZ[k].maxZ;
    }
    if (splitIdx > 0) {
      compactCluster(byZ.slice(0, splitIdx), others, prefixMaxX, margin, out);
      compactCluster(byZ.slice(splitIdx), others, prefixMaxX, margin, out);
      return;
    }
    // 2. If the cluster wraps both below and above the colliding sibling hull,
    // separate full-height side-wall columns (spanning flat.minZ..flat.maxZ)
    // from upper-cap and lower-base slabs in one step so diagonal/swept walls
    // never bridge across upper or lower arch cavities.
    if (blocker.minZ > flat.minZ + 1e-4 && blocker.maxZ < flat.maxZ - 1e-4) {
      final bz = 0.5 * (blocker.minZ + blocker.maxZ);
      final full:Array<HullRecord> = [];
      final low:Array<HullRecord> = [];
      final high:Array<HullRecord> = [];
      for (r in cluster) {
        final touchesBottom = r.minZ <= flat.minZ + 1e-4;
        final touchesTop = r.maxZ >= flat.maxZ - 1e-4;
        if (touchesBottom && touchesTop) {
          full.push(r);
        } else if (touchesBottom && !touchesTop) {
          low.push(r);
        } else if (touchesTop && !touchesBottom) {
          high.push(r);
        } else if (0.5 * (r.minZ + r.maxZ) < bz) {
          low.push(r);
        } else {
          high.push(r);
        }
      }
      final nonEmpty = (full.length > 0 ? 1 : 0) + (low.length > 0 ? 1 : 0) + (high.length > 0 ? 1 : 0);
      if (nonEmpty >= 2) {
        if (full.length > 0) compactCluster(full, others, prefixMaxX, margin, out);
        if (low.length > 0) compactCluster(low, others, prefixMaxX, margin, out);
        if (high.length > 0) compactCluster(high, others, prefixMaxX, margin, out);
        return;
      }
    }
    // 2b. If the cluster wraps both left and right of the colliding sibling
    // hull (e.g. front and rear walls around a cavity), split at its X center.
    if (blocker.minX > flat.minX + 1e-4 && blocker.maxX < flat.maxX - 1e-4) {
      final bx = 0.5 * (blocker.minX + blocker.maxX);
      final leftX:Array<HullRecord> = [];
      final rightX:Array<HullRecord> = [];
      for (r in cluster) {
        if (0.5 * (r.minX + r.maxX) < bx) leftX.push(r) else rightX.push(r);
      }
      if (leftX.length > 0 && rightX.length > 0) {
        compactCluster(leftX, others, prefixMaxX, margin, out);
        compactCluster(rightX, others, prefixMaxX, margin, out);
        return;
      }
    }
    // 3. Estimate the dominant surface-curvature direction in (X, Y) using a
    // 4x4 finite-difference structure tensor of the face facing `blocker`
    // (plus individual prism slopes). For ruled/extruded hot-wire surfaces,
    // the principal eigenvector aligns perpendicular to the swept wire so
    // curved cross-sections refine into long spanwise wedges instead of
    // square confetti along the straight wire axis.
    final dx = flat.maxX - flat.minX;
    final dy = flat.maxY - flat.minY;
    final dz = flat.maxZ - flat.minZ;
    var splitDirX = 0.0;
    var splitDirY = 0.0;
    var useXYDir = false;
    if (dx > 1e-6 && dy > 1e-6 && (dx >= dz || dy >= dz)) {
      final aboveBlocker = (flat.minZ + flat.maxZ) > (blocker.minZ + blocker.maxZ);
      var sxx = 0.0;
      var sxy = 0.0;
      var syy = 0.0;
      // 4x4 grid finite differences (captures symmetric crests and flat-prism stairs).
      final gSum = [for (_ in 0...16) 0.0];
      final gCnt = [for (_ in 0...16) 0];
      final invDx = 4.0 / dx;
      final invDy = 4.0 / dy;
      for (r in cluster) {
        final cx = 0.5 * (r.minX + r.maxX);
        final cy = 0.5 * (r.minY + r.maxY);
        var ix = Math.floor((cx - flat.minX) * invDx);
        var iy = Math.floor((cy - flat.minY) * invDy);
        if (ix < 0) ix = 0 else if (ix > 3) ix = 3;
        if (iy < 0) iy = 0 else if (iy > 3) iy = 3;
        final cell = iy * 4 + ix;
        gSum[cell] += aboveBlocker ? r.minZ : r.maxZ;
        gCnt[cell]++;
        if (r.verts.length == 24) {
          final v = r.verts;
          final rx = r.maxX - r.minX;
          final ry = r.maxY - r.minY;
          if (rx > 1e-7 && ry > 1e-7) {
            final base = aboveBlocker ? 0 : 12;
            final z00 = v[base + 2];
            final z10 = v[base + 5];
            final z01 = v[base + 8];
            final z11 = v[base + 11];
            final gx = 0.5 * ((z10 - z00) + (z11 - z01)) / rx;
            final gy = 0.5 * ((z01 - z00) + (z11 - z10)) / ry;
            final w = rx * ry;
            sxx += w * gx * gx;
            sxy += w * gx * gy;
            syy += w * gy * gy;
          }
        }
      }
      final cellDx = dx * 0.25;
      final cellDy = dy * 0.25;
      final cellArea = cellDx * cellDy;
      for (iy in 0...4) {
        for (ix in 0...4) {
          final c0 = iy * 4 + ix;
          if (gCnt[c0] == 0) continue;
          final z0 = gSum[c0] / gCnt[c0];
          var gx = 0.0;
          var gy = 0.0;
          var hasX = false;
          var hasY = false;
          if (ix + 1 < 4 && gCnt[c0 + 1] > 0) {
            gx = (gSum[c0 + 1] / gCnt[c0 + 1] - z0) / cellDx;
            hasX = true;
          }
          if (iy + 1 < 4 && gCnt[c0 + 4] > 0) {
            gy = (gSum[c0 + 4] / gCnt[c0 + 4] - z0) / cellDy;
            hasY = true;
          }
          if (hasX || hasY) {
            sxx += cellArea * gx * gx;
            sxy += cellArea * gx * gy;
            syy += cellArea * gy * gy;
          }
        }
      }
      if (sxx + syy > 1e-12) {
        final theta = 0.5 * Math.atan2(2.0 * sxy, sxx - syy);
        final gx = Math.cos(theta);
        final gy = Math.sin(theta);
        final tx = -gy;
        final ty = gx;
        var minG = Math.POSITIVE_INFINITY;
        var maxG = Math.NEGATIVE_INFINITY;
        var minT = Math.POSITIVE_INFINITY;
        var maxT = Math.NEGATIVE_INFINITY;
        for (r in cluster) {
          final cx = 0.5 * (r.minX + r.maxX);
          final cy = 0.5 * (r.minY + r.maxY);
          final pg = cx * gx + cy * gy;
          final pt = cx * tx + cy * ty;
          if (pg < minG) minG = pg;
          if (pg > maxG) maxG = pg;
          if (pt < minT) minT = pt;
          if (pt > maxT) maxT = pt;
        }
        final spanG = maxG - minG;
        final spanT = maxT - minT;
        final splitAlongT = (spanT > 0.08 && spanT > 12.0 * spanG)
          || (spanG < 0.002 && spanT > 4.0 * spanG);
        splitDirX = splitAlongT ? tx : gx;
        splitDirY = splitAlongT ? ty : gy;
        useXYDir = (splitAlongT ? spanT : spanG) > 1e-7;
      }
    }
    var left:Array<HullRecord> = [];
    var right:Array<HullRecord> = [];
    if (useXYDir) {
      var minP = Math.POSITIVE_INFINITY;
      var maxP = Math.NEGATIVE_INFINITY;
      for (r in cluster) {
        final p = 0.5 * (r.minX + r.maxX) * splitDirX + 0.5 * (r.minY + r.maxY) * splitDirY;
        if (p < minP) minP = p;
        if (p > maxP) maxP = p;
      }
      final midP = 0.5 * (minP + maxP);
      for (r in cluster) {
        final p = 0.5 * (r.minX + r.maxX) * splitDirX + 0.5 * (r.minY + r.maxY) * splitDirY;
        if (p < midP) left.push(r) else right.push(r);
      }
      if (left.length == 0 || right.length == 0) {
        final sorted = cluster.copy();
        sorted.sort((u, v) -> {
          final a = (u.minX + u.maxX) * splitDirX + (u.minY + u.maxY) * splitDirY;
          final b = (v.minX + v.maxX) * splitDirX + (v.minY + v.maxY) * splitDirY;
          return if (a < b) -1 else if (a > b) 1 else 0;
        });
        final mid = sorted.length >> 1;
        left = sorted.slice(0, mid);
        right = sorted.slice(mid);
      }
    } else if (dx >= dy && dx >= dz) {
      final midX = flat.minX + flat.maxX;
      for (r in cluster) {
        if (r.minX + r.maxX < midX) left.push(r) else right.push(r);
      }
      if (left.length == 0 || right.length == 0) {
        final sorted = cluster.copy();
        sorted.sort((u, v) -> {
          final a = u.minX + u.maxX, b = v.minX + v.maxX;
          return if (a < b) -1 else if (a > b) 1 else 0;
        });
        final mid = sorted.length >> 1;
        left = sorted.slice(0, mid);
        right = sorted.slice(mid);
      }
    } else if (dy >= dz) {
      final midY = flat.minY + flat.maxY;
      for (r in cluster) {
        if (r.minY + r.maxY < midY) left.push(r) else right.push(r);
      }
      if (left.length == 0 || right.length == 0) {
        final sorted = cluster.copy();
        sorted.sort((u, v) -> {
          final a = u.minY + u.maxY, b = v.minY + v.maxY;
          return if (a < b) -1 else if (a > b) 1 else 0;
        });
        final mid = sorted.length >> 1;
        left = sorted.slice(0, mid);
        right = sorted.slice(mid);
      }
    } else {
      final midZ = flat.minZ + flat.maxZ;
      for (r in cluster) {
        if (r.minZ + r.maxZ < midZ) left.push(r) else right.push(r);
      }
      if (left.length == 0 || right.length == 0) {
        final sorted = cluster.copy();
        sorted.sort((u, v) -> {
          final a = u.minZ + u.maxZ, b = v.minZ + v.maxZ;
          return if (a < b) -1 else if (a > b) 1 else 0;
        });
        final mid = sorted.length >> 1;
        left = sorted.slice(0, mid);
        right = sorted.slice(mid);
      }
    }
    compactCluster(left, others, prefixMaxX, margin, out);
    compactCluster(right, others, prefixMaxX, margin, out);
  }

  static function factorBaseSlab(prisms:Array<StockMaterialPrism>):{
    base:Null<HullRecord>,
    rest:Array<HullRecord>
  } {
    final hulls = buildPrismHulls(prisms);
    if (hulls.length == prisms.length + 1) {
      return {
        base: WireOffcutHull.hullFromVerts(hulls[0]),
        rest: [for (i in 1...hulls.length) WireOffcutHull.hullFromVerts(hulls[i])]
      };
    }
    return {
      base: null,
      rest: [for (v in hulls) WireOffcutHull.hullFromVerts(v)]
    };
  }

  static function compactSeparatedHulls(partPrisms:Array<Array<StockMaterialPrism>>,
      spacing:Float):Array<Array<HullRecord>> {
    final factored = [for (list in partPrisms) factorBaseSlab(list)];
    final current = [for (f in factored) {
      final arr:Array<HullRecord> = [];
      final base = f.base;
      if (base != null) arr.push(base);
      for (r in f.rest) arr.push(r);
      arr;
    }];
    // Compact smaller (typically convex part) pieces first so larger concave
    // waste pieces compact rapidly against a small set of sibling hulls.
    final order = [for (i in 0...current.length) i];
    order.sort((a, b) -> current[a].length - current[b].length);
    for (step in 0...order.length) {
      final p = order[step];
      if (current[p].length <= 64) continue;
      final others:Array<HullRecord> = [];
      for (q in 0...current.length) {
        if (q != p) {
          for (r in current[q]) others.push(r);
        }
      }
      others.sort((u, v) -> std.Comparison.compare(u.minX, v.minX));
      final prefixMaxX:Array<Float> = [];
      var runMax = Math.NEGATIVE_INFINITY;
      for (r in others) {
        if (r.maxX > runMax) runMax = r.maxX;
        prefixMaxX.push(runMax);
      }
      final margin = step + 1 < order.length
        ? Math.max(COMPACTION_CLEARANCE, Math.min(0.00025, spacing * 0.5))
        : COMPACTION_CLEARANCE;
      final compacted:Array<HullRecord> = [];
      final base = factored[p].base;
      if (base != null) compacted.push(base);
      compactCluster(factored[p].rest, others, prefixMaxX, margin, compacted);
      current[p] = compacted;
    }
    return current;
  }

  public static function compactAgainstOthers(targetPrisms:Array<StockMaterialPrism>,
      otherBodies:Array<WireMaterialBody>, targetPiece:WireStock):Array<Array<Float>> {
    final factored = factorBaseSlab(targetPrisms);
    final base = factored.base;
    final total = factored.rest.length + (base != null ? 1 : 0);
    if (total <= TARGET_BODY_PRISMS) {
      final raw:Array<Array<Float>> = [];
      if (base != null) raw.push(base.verts);
      for (r in factored.rest) raw.push(r.verts);
      return raw;
    }
    final others:Array<HullRecord> = [];
    for (other in otherBodies) {
      final list = other.hulls;
      if (list == null) continue;
      final otherBody = other.piece.bodyPose();
      for (verts in list) {
        final mapped:Array<Float> = [];
        var i = 0;
        while (i < verts.length) {
          final rotated = materia.process.session.AssemblyRobot.rotate(otherBody.rotation,
            [verts[i], verts[i + 1], verts[i + 2]]);
          final world = [
            otherBody.position[0] + rotated[0],
            otherBody.position[1] + rotated[1],
            otherBody.position[2] + rotated[2]
          ];
          final inTarget = targetPiece.local(world);
          mapped.push(inTarget.x);
          mapped.push(inTarget.y);
          mapped.push(inTarget.z);
          i += 3;
        }
        others.push(WireOffcutHull.hullFromVerts(mapped));
      }
    }
    others.sort((u, v) -> std.Comparison.compare(u.minX, v.minX));
    final prefixMaxX:Array<Float> = [];
    var runMax = Math.NEGATIVE_INFINITY;
    for (r in others) {
      if (r.maxX > runMax) runMax = r.maxX;
      prefixMaxX.push(runMax);
    }
    final compacted:Array<HullRecord> = [];
    if (base != null) compacted.push(base);
    compactCluster(factored.rest, others, prefixMaxX, COMPACTION_CLEARANCE, compacted);
    return [for (r in compacted) r.verts];
  }

  /**
   * Convert enclosing prisms into 8-vertex convex hulls. When many prisms
   * share a complete, hole-free flat bottom slab (e.g. foam stock resting on
   * the cutter table), factor that flat base into one single axis-aligned box
   * so table support produces 4 coplanar box contacts rather than thousands of
   * independent tilted-prism mesh contacts.
   */
  static function buildPrismHulls(prisms:Array<StockMaterialPrism>):Array<Array<Float>> {
    inline function prismVerts(minX:Float, maxX:Float, minY:Float, maxY:Float,
        lo0:Float, lo1:Float, lo2:Float, lo3:Float,
        hi0:Float, hi1:Float, hi2:Float, hi3:Float):Array<Float> {
      return [
        minX, minY, lo0, maxX, minY, lo1, minX, maxY, lo2, maxX, maxY, lo3,
        minX, minY, hi0, maxX, minY, hi1, minX, maxY, hi2, maxX, maxY, hi3
      ];
    }
    var minZ = Math.POSITIVE_INFINITY;
    for (p in prisms) {
      for (z in p.loZ) {
        if (z < minZ) minZ = z;
      }
    }
    var baseCount = 0;
    var x0 = Math.POSITIVE_INFINITY;
    var x1 = Math.NEGATIVE_INFINITY;
    var y0 = Math.POSITIVE_INFINITY;
    var y1 = Math.NEGATIVE_INFINITY;
    var capZ = Math.POSITIVE_INFINITY;
    var area = 0.0;
    for (p in prisms) {
      if (p.loZ[0] == minZ && p.loZ[1] == minZ && p.loZ[2] == minZ && p.loZ[3] == minZ) {
        baseCount++;
        if (p.minX < x0) x0 = p.minX;
        if (p.maxX > x1) x1 = p.maxX;
        if (p.minY < y0) y0 = p.minY;
        if (p.maxY > y1) y1 = p.maxY;
        for (z in p.hiZ) {
          if (z < capZ) capZ = z;
        }
        area += (p.maxX - p.minX) * (p.maxY - p.minY);
      }
    }
    final fullArea = (x1 - x0) * (y1 - y0);
    final splitZ = capZ - Math.min(1e-3, (capZ - minZ) * 0.5);
    var canFactor = baseCount > 4 && splitZ - minZ > 1e-5 && capZ - splitZ > 1e-5
      && fullArea > 0 && Math.abs(area - fullArea) <= fullArea * 1e-9;
    if (canFactor) {
      for (p in prisms) {
        final isBase = p.loZ[0] == minZ && p.loZ[1] == minZ && p.loZ[2] == minZ && p.loZ[3] == minZ;
        if (!isBase) {
          for (z in p.loZ) {
            if (z < splitZ) {
              canFactor = false;
              break;
            }
          }
          if (!canFactor) break;
        }
      }
    }
    final hulls:Array<Array<Float>> = [];
    if (canFactor) {
      hulls.push(prismVerts(x0, x1, y0, y1, minZ, minZ, minZ, minZ, splitZ, splitZ, splitZ, splitZ));
    }
    for (p in prisms) {
      final isBase = canFactor && p.loZ[0] == minZ && p.loZ[1] == minZ && p.loZ[2] == minZ && p.loZ[3] == minZ;
      if (isBase) {
        hulls.push(prismVerts(p.minX, p.maxX, p.minY, p.maxY,
          splitZ, splitZ, splitZ, splitZ, p.hiZ[0], p.hiZ[1], p.hiZ[2], p.hiZ[3]));
      } else {
        hulls.push(prismVerts(p.minX, p.maxX, p.minY, p.maxY,
          p.loZ[0], p.loZ[1], p.loZ[2], p.loZ[3], p.hiZ[0], p.hiZ[1], p.hiZ[2], p.hiZ[3]));
      }
    }
    return hulls;
  }

  /**
   * Candidates still share a material frame. Certify their actual compound
   * convex hulls, rather than an enclosing hull that bridges the kerf.
   */
  public static function separationGroups(descriptions:Array<SimObjectConfiguration>):Array<Array<Int>> {
    final partHulls = [for (description in descriptions) {
      final vertices = description.shape.convexVertices();
      var offset = 0;
      [for (count in description.shape.convexPieceCounts()) {
        final verts = vertices.slice(offset, offset + count);
        offset += count;
        WireOffcutHull.hullFromVerts(verts);
      }];
    }];
    return WireOffcutHull.hullSeparationGroups(partHulls);
  }

  public static function separated(descriptions:Array<SimObjectConfiguration>):Bool
    return separationGroups(descriptions).length == descriptions.length;

  /**
   * Root identity follows the component containing most target material.
   * Without a target, the largest component gives a deterministic identity.
   */
  public static function primary(parts:ReadonlyArray<WireStock>):Int {
    var best = 0;
    var bestScore = Math.NEGATIVE_INFINITY;
    for (i in 0...parts.length) {
      final material = parts[i].stock;
      var score = material.volume();
      final reference = parts[i].target;
      if (reference != null) score -= material.compare(reference, StockAxis.Z).leftoverVolume();
      if (score > bestScore) {
        best = i;
        bestScore = score;
      }
    }
    return best;
  }

  public static function separatedHullsForSplit(parts:ReadonlyArray<WireStock>):{
    hulls:Array<Array<Array<Float>>>,
    groups:Array<Array<Int>>
  } {
    var partPrisms = [for (part in parts) extractPrisms(part)];
    var partHulls = [for (prisms in partPrisms) [for (p in prisms) WireOffcutHull.hullFromVerts(prismToVerts(p))]];
    var groups = WireOffcutHull.hullSeparationGroups(partHulls);
    if (groups.length != parts.length) {
      for (scale in [2.0, 1.5, 1.0, 0.5, 0.25, 0.0]) {
        try {
          final refined = [for (part in parts) extractPrisms(part, part.stock.lattice.spacing * scale)];
          final refinedHulls =
            [for (prisms in refined) [for (p in prisms) WireOffcutHull.hullFromVerts(prismToVerts(p))]];
          final refinedGroups = WireOffcutHull.hullSeparationGroups(refinedHulls);
          partPrisms = refined;
          partHulls = refinedHulls;
          groups = refinedGroups;
          if (groups.length == parts.length) break;
        } catch (_:Exception) {
          // This scale cannot be divided into prisms; the next one is tried.
        }
      }
    }
    if (groups.length == parts.length) {
      final spacing = parts[0].stock.lattice.spacing;
      partHulls = compactSeparatedHulls(partPrisms, spacing);
      groups = WireOffcutHull.hullSeparationGroups(partHulls);
    }
    return {
      hulls: [for (list in partHulls) [for (r in list) r.verts]],
      groups: groups
    };
  }
}
