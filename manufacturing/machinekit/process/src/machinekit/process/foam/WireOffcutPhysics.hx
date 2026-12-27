package machinekit.process.foam;

import machinekit.process.foam.WireCuttingStock.WireStock;
import machinekit.process.foam.WireCuttingStock.WireStockPose;
import machinekit.process.foam.WireCuttingStock.WireStockSplit;
import nativekit.sim.BodyState;
import nativekit.sim.SimFrame;
import nativekit.sim.SimInertialProperties;
import nativekit.sim.SimObject;
import nativekit.sim.SimObjectConfiguration;
import nativekit.sim.SimSession;
import nativekit.sim.SimShape;
import processkit.session.SimulatedTools.GripObject;
import projectkit.scene.ProjectSceneId;
import std.collections.ReadonlyArray;
import stockkit.StockAxis;
import stockkit.StockMaterialPrisms;
import stockkit.StockMaterialPrisms.StockMaterialPrism;

private class WireMaterialBody {
  public final piece:WireStock;
  public final body:SimObject;
  public final owned:Bool;
  public var configuration:SimObjectConfiguration;
  public var hulls:Null<Array<Array<Float>>>;
  public var revision:Int;

  public function new(piece:WireStock, body:SimObject, owned:Bool, configuration:SimObjectConfiguration,
      hulls:Null<Array<Array<Float>>>, revision:Int) {
    this.piece = piece;
    this.body = body;
    this.owned = owned;
    this.configuration = configuration;
    this.hulls = hulls;
    this.revision = revision;
  }
}

private typedef HullRecord = {
  final minX:Float;
  final maxX:Float;
  final minY:Float;
  final maxY:Float;
  final minZ:Float;
  final maxZ:Float;
  final verts:Array<Float>;
}

private class QuickhullFace {
  public final a:Int;
  public final b:Int;
  public final c:Int;
  public final nx:Float;
  public final ny:Float;
  public final nz:Float;
  public final d:Float;
  public var alive:Bool = true;
  public final outside:Array<Int> = [];
  public var maxDist:Float = 0.0;
  public var farthest:Int = -1;

  public function new(a:Int, b:Int, c:Int, nx:Float, ny:Float, nz:Float, d:Float) {
    this.a = a;
    this.b = b;
    this.c = c;
    this.nx = nx;
    this.ny = ny;
    this.nz = nz;
    this.d = d;
  }
}

private class WireOriginalBody {
  public final occurrence:String;
  public final body:SimObject;
  public var modified:Bool = false;

  public function new(occurrence:String, body:SimObject) {
    this.occurrence = occurrence;
    this.body = body;
  }
}

/**
 * Owner-side material/physics publication. Each published native cut batch
 * updates collision and mass; disconnected material gets independent bodies.
 * No tick runs between candidate creation, root replacement and material
 * commit. Failed preparation leaves current ownership and root identity intact.
 */
class WireOffcutPhysics {
  /**
   * Raw double-precision vertex payload for one authored collision shape.
   * This resource limit does not change the enclosure's geometric bound.
   */
  static inline final MAX_BODY_VERTEX_BYTES = 16 * 1024 * 1024;
  final cutting:WireCuttingStock;
  final session:SimSession;
  final roots:Array<WireOriginalBody> = [];
  var entries:Array<WireMaterialBody> = [];
  public private(set) var splitCount:Int = 0;
  public private(set) var reconfigurationCount:Int = 0;

  public function new(cutting:WireCuttingStock, session:SimSession, objects:Array<GripObject>) {
    this.cutting = cutting;
    this.session = session;
    for (piece in cutting.stocks) {
      var matches = [for (object in objects) if (object.id == ProjectSceneId.of(piece.occurrence)) object.object];
      if (matches.length != 1) throw 'Wire stock "${piece.occurrence}" needs one native source body';
      for (root in roots) {
        if (root.body == matches[0])
          throw "Wire material sources must have distinct native bodies";
      }
      roots.push(new WireOriginalBody(piece.occurrence, matches[0]));
    }
    bindOriginals();
  }

  function bindOriginals():Void {
    entries = [];
    for (piece in cutting.stocks) {
      var found:Null<SimObject> = null;
      for (root in roots) {
        if (root.occurrence == piece.occurrence) found = root.body;
      }
      if (found == null) throw "Wire reset lost a native source body";
      entries.push(new WireMaterialBody(piece, found, false, found.initialConfiguration, null, -1));
    }
  }

  /** Owner only, or inspect after its playback thread stops. */
  public function bodies():Array<{piece:WireStock, body:SimObject}>
    return [for (entry in entries) {piece: entry.piece, body: entry.body}];

  function record(piece:WireStock):WireMaterialBody {
    for (entry in entries) {
      if (entry.piece == piece) return entry;
    }
    throw "Wire material has no published native body";
  }

  /** Follow actual bodies before observing the next measured wire slab. */
  public function syncPoses():Void {
    // Between owner ticks no body can advance. Direct owner-side observation
    // avoids copying the whole machine frame for every wire observation.
    for (entry in entries) {
      var pose = session.objectPose(entry.body);
      entry.piece.setBodyPose([pose.x, pose.y, pose.z], [pose.qx, pose.qy, pose.qz, pose.qw]);
    }
  }

  public function presentationPoses(frame:SimFrame):Array<WireStockPose> {
    return [for (piece in cutting.stocks) {
      var pose = frame.objectPose(record(piece).body);
      {
        position: [pose.x, pose.y, pose.z], rotation: [pose.qx, pose.qy, pose.qz, pose.qw]
      };
    }];
  }

  static inline final TARGET_BODY_PRISMS = 512;
  static inline final COARSE_UNSPLIT_PRISM_LIMIT = 256;
  /**
   * MuJoCo rejects dynamic bodies whose smallest principal inertia eigenvalue
   * falls below `mjEPS` (1e-14). A sliver below this threshold cannot become
   * an independent dynamic body; `carryLight` keeps it with a piece that can.
   */
  static inline final MIN_DYNAMIC_PRINCIPAL_INERTIA = 1e-13;

  static function minPrincipalInertia(inertia:Array<Float>):Float {
    var a00 = inertia[0], a01 = inertia[1], a02 = inertia[2];
    var a11 = inertia[4], a12 = inertia[5], a22 = inertia[8];
    var m = [[a00, a01, a02], [a01, a11, a12], [a02, a12, a22]];
    for (_ in 0...12) {
      var p = 0, q = 1, best = Math.abs(m[0][1]);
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
      var app = m[p][p], aqq = m[q][q], apq = m[p][q];
      var tau = (aqq - app) / (2.0 * apq);
      var t = tau >= 0 ? 1.0 / (tau + Math.sqrt(1.0 + tau * tau)) : -1.0 / (-tau + Math.sqrt(1.0 + tau * tau));
      var c = 1.0 / Math.sqrt(1.0 + t * t);
      var s = t * c;
      m[p][p] = app - t * apq;
      m[q][q] = aqq + t * apq;
      m[p][q] = 0.0;
      m[q][p] = 0.0;
      var r = 3 - p - q;
      var arp = m[r][p], arq = m[r][q];
      var nrp = c * arp - s * arq;
      var nrq = s * arp + c * arq;
      m[r][p] = nrp;
      m[p][r] = nrp;
      m[r][q] = nrq;
      m[q][r] = nrq;
    }
    return Math.min(m[0][0], Math.min(m[1][1], m[2][2]));
  }

  static function representableInPhysics(piece:WireStock):Bool {
    var mass = piece.stock.massProperties(piece.density);
    return Math.isFinite(mass.mass) && mass.mass > 1e-12
      && minPrincipalInertia(mass.inertia) >= MIN_DYNAMIC_PRINCIPAL_INERTIA;
  }

  /**
   * Partition of detached pieces into those MuJoCo can simulate. Closing
   * kerfs leave slivers too light for a body of their own. No later cut need
   * ever reach one, so it must not hold back the release of the real pieces:
   * it rides with the heaviest, whose mass and inertia it changes least.
   */
  static function carryLight(parts:ReadonlyArray<WireStock>):Array<Array<Int>> {
    var heavy:Array<Int> = [], light:Array<Int> = [], carrier = -1, most = 0.0;
    for (i in 0...parts.length) {
      if (!representableInPhysics(parts[i])) {
        light.push(i);
        continue;
      }
      var volume = parts[i].stock.volume();
      if (carrier < 0 || volume > most) {
        carrier = i;
        most = volume;
      }
      heavy.push(i);
    }
    if (heavy.length < 2) return [[for (i in 0...parts.length) i]];
    return [for (i in heavy) i == carrier ? [i].concat(light) : [i]];
  }

  function extractPrisms(piece:WireStock, ?expansion:Float):Array<StockMaterialPrism> {
    var material = piece.stock;
    var maxPrisms = (MAX_BODY_VERTEX_BYTES / (8 * 3 * 8)).toInt();
    var workBudget = WireCuttingStock.materialWork(material);
    if (expansion != null) {
      return material.materialPrisms(expansion, maxPrisms, workBudget).prisms;
    }
    var attempt = material.lattice.spacing / 4;
    var softMax = material.lattice.spacing * 2;
    var hardMax = material.lattice.spacing * 16;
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

  function configurationFromHulls(piece:WireStock, previous:SimObjectConfiguration,
      hulls:Array<Array<Float>>):SimObjectConfiguration {
    var mass = piece.stock.massProperties(piece.density);
    if (!(mass.mass > 0)) throw "Wire material with no represented volume cannot become a physical body";
    return previous.freeBody(SimShape.compoundConvex(hulls), mass.mass,
      new SimInertialProperties([mass.center.x, mass.center.y, mass.center.z], mass.inertia));
  }

  function configuration(piece:WireStock, previous:SimObjectConfiguration, ?expansion:Float,
      allowCoarse:Bool = false):SimObjectConfiguration {
    var material = piece.stock, mass = material.massProperties(piece.density);
    if (!(mass.mass > 0)) throw "Wire material with no represented volume cannot become a physical body";
    var workBudget = WireCuttingStock.materialWork(material);
    if (allowCoarse && expansion == null) {
      var gridCells = material.lattice.countX * 1.0 * material.lattice.countY;
      if (gridCells <= 100000) {
        var exact:Null<StockMaterialPrisms> = null;
        try exact = material.materialPrisms(material.lattice.spacing / 4, COARSE_UNSPLIT_PRISM_LIMIT, workBudget)
        catch (_:Exception) {
          // Over the prism or work budget: the coarser body below stands in.
        }
        if (exact != null) {
          return previous.freeBody(SimShape.compoundConvex(buildPrismHulls(exact.prisms)), mass.mass,
            new SimInertialProperties([mass.center.x, mass.center.y, mass.center.z], mass.inertia));
        }
      }
      var bounds = cutting.lastMaterialBounds;
      if (bounds == null) {
        var x0 = Math.POSITIVE_INFINITY, x1 = Math.NEGATIVE_INFINITY;
        var y0 = Math.POSITIVE_INFINITY, y1 = Math.NEGATIVE_INFINITY;
        var z0 = Math.POSITIVE_INFINITY, z1 = Math.NEGATIVE_INFINITY;
        for (component in material.components()) {
          if (!(component.volume > 0)) continue;
          if (component.min.x < x0) x0 = component.min.x;
          if (component.max.x > x1) x1 = component.max.x;
          if (component.min.y < y0) y0 = component.min.y;
          if (component.max.y > y1) y1 = component.max.y;
          if (component.min.z < z0) z0 = component.min.z;
          if (component.max.z > z1) z1 = component.max.z;
        }
        var half = material.lattice.spacing * 0.5;
        if (x1 >= x0 && y1 >= y0 && z1 > z0) bounds = [x0 - half, x1 + half, y0 - half, y1 + half, z0, z1];
      }
      if (bounds != null) {
        var minX = bounds[0], maxX = bounds[1], minY = bounds[2], maxY = bounds[3], z0 = bounds[4], z1 = bounds[5];
        var hull = [
          minX, minY, z0, maxX, minY, z0, minX, maxY, z0, maxX, maxY, z0,
          minX, minY, z1, maxX, minY, z1, minX, maxY, z1, maxX, maxY, z1
        ];
        return previous.freeBody(SimShape.compoundConvex([hull]), mass.mass,
          new SimInertialProperties([mass.center.x, mass.center.y, mass.center.z], mass.inertia));
      }
    }
    var prisms = extractPrisms(piece, expansion);
    return previous.freeBody(SimShape.compoundConvex(buildPrismHulls(prisms)), mass.mass,
      new SimInertialProperties([mass.center.x, mass.center.y, mass.center.z], mass.inertia));
  }

  static inline final COMPACTION_CLEARANCE = 1e-5;
  static inline final MAX_HULL_VERTS = 64;
  static inline final MAX_HULL_FACES = 384;
  static inline final MAX_HULL_ITERS = 256;

  static function hullFromVerts(verts:Array<Float>):HullRecord {
    var x0 = Math.POSITIVE_INFINITY, x1 = Math.NEGATIVE_INFINITY;
    var y0 = Math.POSITIVE_INFINITY, y1 = Math.NEGATIVE_INFINITY;
    var z0 = Math.POSITIVE_INFINITY, z1 = Math.NEGATIVE_INFINITY;
    var i = 0;
    while (i < verts.length) {
      var x = verts[i], y = verts[i + 1], z = verts[i + 2];
      if (x < x0) x0 = x;
      if (x > x1) x1 = x;
      if (y < y0) y0 = y;
      if (y > y1) y1 = y;
      if (z < z0) z0 = z;
      if (z > z1) z1 = z;
      i += 3;
    }
    return {
      minX: x0,
      maxX: x1,
      minY: y0,
      maxY: y1,
      minZ: z0,
      maxZ: z1,
      verts: verts
    };
  }

  static function prismToVerts(p:StockMaterialPrism):Array<Float> {
    return [
      p.minX, p.minY, p.loZ[0], p.maxX, p.minY, p.loZ[1], p.minX, p.maxY, p.loZ[2], p.maxX, p.maxY, p.loZ[3],
      p.minX, p.minY, p.hiZ[0], p.maxX, p.minY, p.hiZ[1], p.minX, p.maxY, p.hiZ[2], p.maxX, p.maxY, p.hiZ[3]
    ];
  }

  static function closestOnTriangle(ax:Float, ay:Float, az:Float, bx:Float, by:Float, bz:Float,
      cx:Float, cy:Float, cz:Float, outPos:Array<Float>, outMask:Array<Int>):Void {
    var abx = bx - ax, aby = by - ay, abz = bz - az;
    var acx = cx - ax, acy = cy - ay, acz = cz - az;
    var apx = -ax, apy = -ay, apz = -az;
    var d1 = abx * apx + aby * apy + abz * apz;
    var d2 = acx * apx + acy * apy + acz * apz;
    if (d1 <= 0.0 && d2 <= 0.0) {
      outPos[0] = ax;
      outPos[1] = ay;
      outPos[2] = az;
      outMask[0] = 1;
      return;
    }
    var bpx = -bx, bpy = -by, bpz = -bz;
    var d3 = abx * bpx + aby * bpy + abz * bpz;
    var d4 = acx * bpx + acy * bpy + acz * bpz;
    if (d3 >= 0.0 && d4 <= d3) {
      outPos[0] = bx;
      outPos[1] = by;
      outPos[2] = bz;
      outMask[0] = 2;
      return;
    }
    var vc = d1 * d4 - d3 * d2;
    if (vc <= 0.0 && d1 >= 0.0 && d3 <= 0.0) {
      var v = d1 / (d1 - d3);
      outPos[0] = ax + v * abx;
      outPos[1] = ay + v * aby;
      outPos[2] = az + v * abz;
      outMask[0] = 3;
      return;
    }
    var cpx = -cx, cpy = -cy, cpz = -cz;
    var d5 = abx * cpx + aby * cpy + abz * cpz;
    var d6 = acx * cpx + acy * cpy + acz * cpz;
    if (d6 >= 0.0 && d5 <= d6) {
      outPos[0] = cx;
      outPos[1] = cy;
      outPos[2] = cz;
      outMask[0] = 4;
      return;
    }
    var vb = d5 * d2 - d1 * d6;
    if (vb <= 0.0 && d2 >= 0.0 && d6 <= 0.0) {
      var w = d2 / (d2 - d6);
      outPos[0] = ax + w * acx;
      outPos[1] = ay + w * acy;
      outPos[2] = az + w * acz;
      outMask[0] = 5;
      return;
    }
    var va = d3 * d6 - d5 * d4;
    var d43 = d4 - d3, d56 = d5 - d6;
    if (va <= 0.0 && d43 >= 0.0 && d56 >= 0.0) {
      var w = d43 / (d43 + d56);
      outPos[0] = bx + w * (cx - bx);
      outPos[1] = by + w * (cy - by);
      outPos[2] = bz + w * (cz - bz);
      outMask[0] = 6;
      return;
    }
    var sum = va + vb + vc;
    if (!(sum > 0.0)) {
      outPos[0] = ax;
      outPos[1] = ay;
      outPos[2] = az;
      outMask[0] = 1;
      return;
    }
    var denom = 1.0 / sum;
    var v = vb * denom, w = vc * denom;
    outPos[0] = ax + v * abx + w * acx;
    outPos[1] = ay + v * aby + w * acy;
    outPos[2] = az + v * abz + w * acz;
    outMask[0] = 7;
  }

  /**
   * Exact 3D GJK separation certificate between two convex hulls.
   * Returns true ONLY when an explicit separating hyperplane proves
   * dist(conv(a), conv(b)) > margin. Conservatively returns false on overlap
   * or non-convergence (zero false positives).
   */
  static function gjkDisjoint(a:HullRecord, b:HullRecord, margin:Float = 0.0):Bool {
    if (a.maxX + margin < b.minX || b.maxX + margin < a.minX
      || a.maxY + margin < b.minY || b.maxY + margin < a.minY
      || a.maxZ + margin < b.minZ || b.maxZ + margin < a.minZ) {
      return true;
    }
    var va = a.verts, vb = b.verts;
    if (va.length < 3 || vb.length < 3) return false;
    var marginSq = margin * margin;

    inline function supportDiff(dx:Float, dy:Float, dz:Float, out:Array<Float>):Void {
      var bestA = Math.NEGATIVE_INFINITY, ax = va[0], ay = va[1], az = va[2];
      var i = 0;
      while (i < va.length) {
        var x = va[i], y = va[i + 1], z = va[i + 2];
        var d = x * dx + y * dy + z * dz;
        if (d > bestA) {
          bestA = d;
          ax = x;
          ay = y;
          az = z;
        }
        i += 3;
      }
      var bestB = Math.NEGATIVE_INFINITY, bx = vb[0], by = vb[1], bz = vb[2];
      var j = 0;
      while (j < vb.length) {
        var x = vb[j], y = vb[j + 1], z = vb[j + 2];
        var d = -(x * dx + y * dy + z * dz);
        if (d > bestB) {
          bestB = d;
          bx = x;
          by = y;
          bz = z;
        }
        j += 3;
      }
      out[0] = ax - bx;
      out[1] = ay - by;
      out[2] = az - bz;
    }

    var sx = [0.0, 0.0, 0.0, 0.0];
    var sy = [0.0, 0.0, 0.0, 0.0];
    var sz = [0.0, 0.0, 0.0, 0.0];
    var wBuf = [0.0, 0.0, 0.0];
    var dirX = 0.5 * ((b.minX + b.maxX) - (a.minX + a.maxX));
    var dirY = 0.5 * ((b.minY + b.maxY) - (a.minY + a.maxY));
    var dirZ = 0.5 * ((b.minZ + b.maxZ) - (a.minZ + a.maxZ));
    if (dirX * dirX + dirY * dirY + dirZ * dirZ <= 1e-24) dirX = 1.0;
    supportDiff(dirX, dirY, dirZ, wBuf);
    var vx = wBuf[0], vy = wBuf[1], vz = wBuf[2];
    sx[0] = vx;
    sy[0] = vy;
    sz[0] = vz;
    var count = 1;
    var triPos = [0.0, 0.0, 0.0];
    var triMask = [0];
    var bestPos = [0.0, 0.0, 0.0];
    var bestMask = [0];

    for (_ in 0...48) {
      var vv = vx * vx + vy * vy + vz * vz;
      if (vv <= marginSq) return false;
      supportDiff(-vx, -vy, -vz, wBuf);
      var wx = wBuf[0], wy = wBuf[1], wz = wBuf[2];
      var vw = vx * wx + vy * wy + vz * wz;
      // Explicit separating hyperplane certificate along v / |v|.
      if (vw > 0.0 && vw * vw > marginSq * vv) return true;
      if (vv - vw <= 1e-12 * vv) return false;
      var dup = false;
      for (k in 0...count) {
        var ex = wx - sx[k], ey = wy - sy[k], ez = wz - sz[k];
        if (ex * ex + ey * ey + ez * ez <= 1e-24) {
          dup = true;
          break;
        }
      }
      if (dup) return false;
      sx[count] = wx;
      sy[count] = wy;
      sz[count] = wz;
      count++;

      if (count == 2) {
        var abx = sx[1] - sx[0], aby = sy[1] - sy[0], abz = sz[1] - sz[0];
        var ab2 = abx * abx + aby * aby + abz * abz;
        var t = ab2 > 0.0 ? -(sx[0] * abx + sy[0] * aby + sz[0] * abz) / ab2 : 0.0;
        if (t <= 0.0) {
          vx = sx[0];
          vy = sy[0];
          vz = sz[0];
          count = 1;
        } else if (t >= 1.0) {
          sx[0] = sx[1];
          sy[0] = sy[1];
          sz[0] = sz[1];
          vx = sx[0];
          vy = sy[0];
          vz = sz[0];
          count = 1;
        } else {
          vx = sx[0] + t * abx;
          vy = sy[0] + t * aby;
          vz = sz[0] + t * abz;
        }
      } else if (count == 3) {
        closestOnTriangle(sx[0], sy[0], sz[0], sx[1], sy[1], sz[1], sx[2], sy[2], sz[2], triPos, triMask);
        vx = triPos[0];
        vy = triPos[1];
        vz = triPos[2];
        var mask = triMask[0], nextCount = 0;
        for (k in 0...3) {
          if ((mask & (1 << k)) != 0) {
            sx[nextCount] = sx[k];
            sy[nextCount] = sy[k];
            sz[nextCount] = sz[k];
            nextCount++;
          }
        }
        count = nextCount;
      } else {
        // Tetrahedron (0, 1, 2, 3): check all 4 faces for origin outside.
        var faceIdx = [[0, 1, 2, 3], [0, 2, 3, 1], [0, 3, 1, 2], [1, 3, 2, 0]];
        var anyOutside = false;
        var bestD2 = Math.POSITIVE_INFINITY;
        var bestFace = -1;
        for (f in 0...4) {
          var i0 = faceIdx[f][0], i1 = faceIdx[f][1], i2 = faceIdx[f][2], opp = faceIdx[f][3];
          var e1x = sx[i1] - sx[i0], e1y = sy[i1] - sy[i0], e1z = sz[i1] - sz[i0];
          var e2x = sx[i2] - sx[i0], e2y = sy[i2] - sy[i0], e2z = sz[i2] - sz[i0];
          var nx = e1y * e2z - e1z * e2y;
          var ny = e1z * e2x - e1x * e2z;
          var nz = e1x * e2y - e1y * e2x;
          var signO = (sx[opp] - sx[i0]) * nx + (sy[opp] - sy[i0]) * ny + (sz[opp] - sz[i0]) * nz;
          var signP = (-sx[i0]) * nx + (-sy[i0]) * ny + (-sz[i0]) * nz;
          if (signO == 0.0 || signP * signO < 0.0) {
            anyOutside = true;
            closestOnTriangle(sx[i0], sy[i0], sz[i0], sx[i1], sy[i1], sz[i1], sx[i2], sy[i2], sz[i2],
              triPos, triMask);
            var d2 = triPos[0] * triPos[0] + triPos[1] * triPos[1] + triPos[2] * triPos[2];
            if (d2 < bestD2) {
              bestD2 = d2;
              bestFace = f;
              bestPos[0] = triPos[0];
              bestPos[1] = triPos[1];
              bestPos[2] = triPos[2];
              bestMask[0] = triMask[0];
            }
          }
        }
        if (!anyOutside) return false;
        vx = bestPos[0];
        vy = bestPos[1];
        vz = bestPos[2];
        var nxS = [0.0, 0.0, 0.0], nyS = [0.0, 0.0, 0.0], nzS = [0.0, 0.0, 0.0];
        var nextCount = 0;
        var mask = bestMask[0];
        for (k in 0...3) {
          if ((mask & (1 << k)) != 0) {
            var src = faceIdx[bestFace][k];
            nxS[nextCount] = sx[src];
            nyS[nextCount] = sy[src];
            nzS[nextCount] = sz[src];
            nextCount++;
          }
        }
        for (k in 0...nextCount) {
          sx[k] = nxS[k];
          sy[k] = nyS[k];
          sz[k] = nzS[k];
        }
        count = nextCount;
      }
    }
    return false;
  }

  static function firstOverlapping(cand:HullRecord, others:Array<HullRecord>,
      prefixMaxX:Array<Float>, margin:Float = 0.0):Null<HullRecord> {
    if (others.length == 0) return null;
    var lo = 0, hi = others.length - 1, right = -1;
    var limitX = cand.maxX + margin;
    while (lo <= hi) {
      var mid = (lo + hi) >> 1;
      if (others[mid].minX <= limitX) {
        right = mid;
        lo = mid + 1;
      } else {
        hi = mid - 1;
      }
    }
    var j = right;
    while (j >= 0 && prefixMaxX[j] + margin >= cand.minX) {
      var other = others[j];
      if (other.maxX + margin >= cand.minX && !gjkDisjoint(cand, other, margin)) return other;
      j--;
    }
    return null;
  }

  static function hullSeparationGroups(partHulls:Array<Array<HullRecord>>):Array<Array<Int>> {
    var lists = [for (hulls in partHulls) {
      var recs = hulls.copy();
      recs.sort((u, v) -> std.Comparison.compare(u.minX, v.minX));
      recs;
    }];
    var prefixMax = [for (recs in lists) {
      var arr:Array<Float> = [];
      var runMax = Math.NEGATIVE_INFINITY;
      for (r in recs) {
        if (r.maxX > runMax) runMax = r.maxX;
        arr.push(runMax);
      }
      arr;
    }];
    var parent = [for (i in 0...lists.length) i];
    function root(id:Int):Int {
      while (parent[id] != id) {
        parent[id] = parent[parent[id]];
        id = parent[id];
      }
      return id;
    }
    for (a in 0...lists.length) {
      for (b in a + 1...lists.length) {
        var firstRoot = root(a), secondRoot = root(b);
        if (firstRoot == secondRoot) continue;
        var contact = false;
        for (r in lists[a]) {
          if (firstOverlapping(r, lists[b], prefixMax[b], 0.0) != null) {
            contact = true;
            break;
          }
        }
        if (contact) {
          parent[firstRoot > secondRoot ? firstRoot : secondRoot] = firstRoot < secondRoot
            ? firstRoot : secondRoot;
        }
      }
    }
    var groups:Array<Array<Int>> = [], byRoot:Map<Int, Array<Int>> = [];
    for (i in 0...lists.length) {
      var id = root(i), group = byRoot.get(id);
      if (group == null) {
        group = [];
        byRoot.set(id, group);
        groups.push(group);
      }
      group.push(i);
    }
    return groups;
  }

  static function encloseFlatHull(cluster:Array<HullRecord>):HullRecord {
    var x0 = Math.POSITIVE_INFINITY, x1 = Math.NEGATIVE_INFINITY;
    var y0 = Math.POSITIVE_INFINITY, y1 = Math.NEGATIVE_INFINITY;
    var z0 = Math.POSITIVE_INFINITY, z1 = Math.NEGATIVE_INFINITY;
    for (r in cluster) {
      if (r.minX < x0) x0 = r.minX;
      if (r.maxX > x1) x1 = r.maxX;
      if (r.minY < y0) y0 = r.minY;
      if (r.maxY > y1) y1 = r.maxY;
      if (r.minZ < z0) z0 = r.minZ;
      if (r.maxZ > z1) z1 = r.maxZ;
    }
    return {
      minX: x0,
      maxX: x1,
      minY: y0,
      maxY: y1,
      minZ: z0,
      maxZ: z1,
      verts: [
        x0, y0, z0, x1, y0, z0, x0, y1, z0, x1, y1, z0,
        x0, y0, z1, x1, y0, z1, x0, y1, z1, x1, y1, z1
      ]
    };
  }

  /**
   * Exact 3D Quickhull over all vertices of `cluster`, returning a compact
   * convex hull (`<= MAX_HULL_VERTS` vertices) certified to enclose every
   * input corner. Returns null on degeneracy or excessive vertex complexity so
   * the caller cleanly subdivides.
   */
  static function quickhull3D(cluster:Array<HullRecord>):Null<HullRecord> {
    var px:Array<Float> = [], py:Array<Float> = [], pz:Array<Float> = [];
    var minX = Math.POSITIVE_INFINITY, maxX = Math.NEGATIVE_INFINITY;
    var minY = Math.POSITIVE_INFINITY, maxY = Math.NEGATIVE_INFINITY;
    var minZ = Math.POSITIVE_INFINITY, maxZ = Math.NEGATIVE_INFINITY;
    var minXi = 0, maxXi = 0, minYi = 0, maxYi = 0, minZi = 0, maxZi = 0;
    for (r in cluster) {
      var v = r.verts, i = 0;
      while (i < v.length) {
        var idx = px.length;
        var x = v[i], y = v[i + 1], z = v[i + 2];
        px.push(x);
        py.push(y);
        pz.push(z);
        if (x < minX) {
          minX = x;
          minXi = idx;
        }
        if (x > maxX) {
          maxX = x;
          maxXi = idx;
        }
        if (y < minY) {
          minY = y;
          minYi = idx;
        }
        if (y > maxY) {
          maxY = y;
          maxYi = idx;
        }
        if (z < minZ) {
          minZ = z;
          minZi = idx;
        }
        if (z > maxZ) {
          maxZ = z;
          maxZi = idx;
        }
        i += 3;
      }
    }
    var nPts = px.length;
    if (nPts < 4) return null;
    var scale = Math.max(maxX - minX, Math.max(maxY - minY, maxZ - minZ));
    if (!(scale > 1e-9)) return null;
    var seedEps = 1e-7 * scale;
    var visEps = 1e-11 * scale;

    var extremes = [minXi, maxXi, minYi, maxYi, minZi, maxZi];
    var i0 = extremes[0], i1 = extremes[1], bestD2 = -1.0;
    for (u in 0...6) {
      for (v in u + 1...6) {
        var a = extremes[u], b = extremes[v];
        var dx = px[b] - px[a], dy = py[b] - py[a], dz = pz[b] - pz[a];
        var d2 = dx * dx + dy * dy + dz * dz;
        if (d2 > bestD2) {
          bestD2 = d2;
          i0 = a;
          i1 = b;
        }
      }
    }
    if (!(bestD2 > seedEps * seedEps)) return null;

    var e0x = px[i1] - px[i0], e0y = py[i1] - py[i0], e0z = pz[i1] - pz[i0];
    var i2 = -1, bestArea2 = 0.0;
    for (k in 0...nPts) {
      var dx = px[k] - px[i0], dy = py[k] - py[i0], dz = pz[k] - pz[i0];
      var cx = e0y * dz - e0z * dy;
      var cy = e0z * dx - e0x * dz;
      var cz = e0x * dy - e0y * dx;
      var area2 = cx * cx + cy * cy + cz * cz;
      if (area2 > bestArea2) {
        bestArea2 = area2;
        i2 = k;
      }
    }
    if (i2 < 0 || !(bestArea2 > 1e-16 * scale * scale * scale * scale)) return null;

    var e1x = px[i2] - px[i0], e1y = py[i2] - py[i0], e1z = pz[i2] - pz[i0];
    var n0x = e0y * e1z - e0z * e1y;
    var n0y = e0z * e1x - e0x * e1z;
    var n0z = e0x * e1y - e0y * e1x;
    var n0Len = Math.sqrt(n0x * n0x + n0y * n0y + n0z * n0z);
    if (!(n0Len > 0.0)) return null;
    n0x /= n0Len;
    n0y /= n0Len;
    n0z /= n0Len;
    var i3 = -1, bestDist = 0.0;
    for (k in 0...nPts) {
      var dist = Math.abs((px[k] - px[i0]) * n0x + (py[k] - py[i0]) * n0y + (pz[k] - pz[i0]) * n0z);
      if (dist > bestDist) {
        bestDist = dist;
        i3 = k;
      }
    }
    if (i3 < 0 || !(bestDist > 1e-7 * scale)) return null;

    var cx = 0.25 * (px[i0] + px[i1] + px[i2] + px[i3]);
    var cy = 0.25 * (py[i0] + py[i1] + py[i2] + py[i3]);
    var cz = 0.25 * (pz[i0] + pz[i1] + pz[i2] + pz[i3]);

    function makeFace(a:Int, b:Int, c:Int):Null<QuickhullFace> {
      var ux = px[b] - px[a], uy = py[b] - py[a], uz = pz[b] - pz[a];
      var vx = px[c] - px[a], vy = py[c] - py[a], vz = pz[c] - pz[a];
      var nx = uy * vz - uz * vy;
      var ny = uz * vx - ux * vz;
      var nz = ux * vy - uy * vx;
      var len = Math.sqrt(nx * nx + ny * ny + nz * nz);
      if (!(len > 1e-18 * scale * scale)) return null;
      nx /= len;
      ny /= len;
      nz /= len;
      var d = nx * px[a] + ny * py[a] + nz * pz[a];
      if (nx * cx + ny * cy + nz * cz - d > 0.0) {
        var tmp = b;
        b = c;
        c = tmp;
        nx = -nx;
        ny = -ny;
        nz = -nz;
        d = -d;
      }
      if (nx * cx + ny * cy + nz * cz - d >= 0.0) return null;
      return new QuickhullFace(a, b, c, nx, ny, nz, d);
    }

    var faces:Array<QuickhullFace> = [];
    for (tri in [[i0, i1, i2], [i0, i1, i3], [i0, i2, i3], [i1, i2, i3]]) {
      var f = makeFace(tri[0], tri[1], tri[2]);
      if (f == null) return null;
      faces.push(f);
    }

    for (k in 0...nPts) {
      if (k == i0 || k == i1 || k == i2 || k == i3) continue;
      var x = px[k], y = py[k], z = pz[k];
      var bestF:Null<QuickhullFace> = null, bestD = seedEps;
      for (f in faces) {
        var dist = f.nx * x + f.ny * y + f.nz * z - f.d;
        if (dist > bestD) {
          bestD = dist;
          bestF = f;
        }
      }
      if (bestF != null) {
        bestF.outside.push(k);
        if (bestD > bestF.maxDist) {
          bestF.maxDist = bestD;
          bestF.farthest = k;
        }
      }
    }

    var aliveCount = faces.length;
    for (_ in 0...MAX_HULL_ITERS) {
      var seed:Null<QuickhullFace> = null;
      var seedDist = seedEps;
      for (f in faces) {
        if (f.alive && f.outside.length > 0 && f.maxDist > seedDist) {
          seedDist = f.maxDist;
          seed = f;
        }
      }
      if (seed == null) break;
      var apex = seed.farthest;
      var ax = px[apex], ay = py[apex], az = pz[apex];
      var visSet:Array<QuickhullFace> = [];
      for (f in faces) {
        if (f.alive && f.nx * ax + f.ny * ay + f.nz * az - f.d > visEps) visSet.push(f);
      }
      if (visSet.length == 0) return null;

      // Expand visible set across coplanar/collinear boundary faces until the
      // horizon is a clean manifold loop of strictly outward-facing new faces.
      var newFaces:Null<Array<QuickhullFace>> = null;
      for (_ in 0...16) {
        var edgeU:Array<Int> = [], edgeV:Array<Int> = [];
        for (f in visSet) {
          edgeU.push(f.a);
          edgeV.push(f.b);
          edgeU.push(f.b);
          edgeV.push(f.c);
          edgeU.push(f.c);
          edgeV.push(f.a);
        }
        var horizonU:Array<Int> = [], horizonV:Array<Int> = [];
        for (e in 0...edgeU.length) {
          var u = edgeU[e], v = edgeV[e], hasTwin = false;
          for (o in 0...edgeU.length) {
            if (edgeU[o] == v && edgeV[o] == u) {
              hasTwin = true;
              break;
            }
          }
          if (!hasTwin) {
            horizonU.push(u);
            horizonV.push(v);
          }
        }
        if (horizonU.length < 3) break;
        var outDeg:Map<Int, Int> = [], inDeg:Map<Int, Int> = [];
        for (e in 0...horizonU.length) {
          var u = horizonU[e], v = horizonV[e];
          outDeg.set(u, (outDeg.exists(u) ? outDeg.get(u) : 0) + 1);
          inDeg.set(v, (inDeg.exists(v) ? inDeg.get(v) : 0) + 1);
        }
        var manifold = true;
        for (u => value in outDeg) {
          if (value != 1 || inDeg.get(u) != 1) {
            manifold = false;
            break;
          }
        }
        var built:Array<QuickhullFace> = [];
        var badEdges:Array<Int> = [];
        if (manifold) {
          for (e in 0...horizonU.length) {
            var nf = makeFace(horizonU[e], horizonV[e], apex);
            if (nf == null || nf.a != horizonU[e] || nf.b != horizonV[e]) {
              badEdges.push(e);
            } else {
              built.push(nf);
            }
          }
          if (badEdges.length == 0) {
            newFaces = built;
            break;
          }
        }
        // Absorb non-visible neighbor faces touching bad edges (or coplanar with apex).
        var added = false;
        for (f in faces) {
          if (!f.alive || visSet.contains(f)) continue;
          var touchesBad = false;
          if (!manifold) {
            if (f.nx * ax + f.ny * ay + f.nz * az - f.d > -1e-6 * scale) touchesBad = true;
          } else {
            for (be in badEdges) {
              var u = horizonU[be], v = horizonV[be];
              if ((f.a == v && f.b == u) || (f.b == v && f.c == u) || (f.c == v && f.a == u)) {
                touchesBad = true;
                break;
              }
            }
          }
          if (touchesBad) {
            visSet.push(f);
            added = true;
          }
        }
        if (!added) break;
      }
      if (newFaces == null) return null;

      var orphans:Array<Int> = [];
      for (f in visSet) {
        f.alive = false;
        aliveCount--;
        for (idx in f.outside) {
          if (idx != apex) orphans.push(idx);
        }
      }
      for (nf in newFaces) {
        faces.push(nf);
        aliveCount++;
      }
      if (aliveCount > MAX_HULL_FACES) return null;
      for (k in orphans) {
        var x = px[k], y = py[k], z = pz[k];
        var bestF:Null<QuickhullFace> = null, bestD = seedEps;
        for (f in newFaces) {
          var dist = f.nx * x + f.ny * y + f.nz * z - f.d;
          if (dist > bestD) {
            bestD = dist;
            bestF = f;
          }
        }
        if (bestF != null) {
          bestF.outside.push(k);
          if (bestD > bestF.maxDist) {
            bestF.maxDist = bestD;
            bestF.farthest = k;
          }
        }
      }
    }

    var used:Map<Int, Bool> = [];
    var aliveFaces:Array<QuickhullFace> = [];
    for (f in faces) {
      if (f.alive) {
        if (f.outside.length > 0) return null;
        aliveFaces.push(f);
        used.set(f.a, true);
        used.set(f.b, true);
        used.set(f.c, true);
      }
    }
    var outVerts:Array<Float> = [];
    var uniqueCount = 0;
    for (idx in used.keys()) {
      uniqueCount++;
      if (uniqueCount > MAX_HULL_VERTS) return null;
      outVerts.push(px[idx]);
      outVerts.push(py[idx]);
      outVerts.push(pz[idx]);
    }
    if (uniqueCount < 4) return null;
    // Certify strict enclosure of every input vertex.
    var tol = 2e-7 * scale;
    for (f in aliveFaces) {
      var nx = f.nx, ny = f.ny, nz = f.nz, d = f.d;
      for (k in 0...nPts) {
        if (nx * px[k] + ny * py[k] + nz * pz[k] - d > tol) return null;
      }
    }
    return hullFromVerts(outVerts);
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
    var flat = encloseFlatHull(cluster);
    var blocker = firstOverlapping(flat, others, prefixMaxX, margin);
    if (blocker == null) {
      out.push(flat);
      return;
    }
    var hull = quickhull3D(cluster);
    if (hull != null) {
      var hullBlocker = firstOverlapping(hull, others, prefixMaxX, margin);
      if (hullBlocker == null) {
        out.push(hull);
        return;
      }
      blocker = hullBlocker;
    }
    // 1. Check for a clean horizontal Z-gap (e.g. lower vs upper waste slabs).
    var byZ = cluster.copy();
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
      var bz = 0.5 * (blocker.minZ + blocker.maxZ);
      var full:Array<HullRecord> = [], low:Array<HullRecord> = [], high:Array<HullRecord> = [];
      for (r in cluster) {
        var touchesBottom = r.minZ <= flat.minZ + 1e-4;
        var touchesTop = r.maxZ >= flat.maxZ - 1e-4;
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
      var nonEmpty = (full.length > 0 ? 1 : 0) + (low.length > 0 ? 1 : 0) + (high.length > 0 ? 1 : 0);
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
      var bx = 0.5 * (blocker.minX + blocker.maxX);
      var leftX:Array<HullRecord> = [], rightX:Array<HullRecord> = [];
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
    var dx = flat.maxX - flat.minX, dy = flat.maxY - flat.minY, dz = flat.maxZ - flat.minZ;
    var splitDirX = 0.0, splitDirY = 0.0, useXYDir = false;
    if (dx > 1e-6 && dy > 1e-6 && (dx >= dz || dy >= dz)) {
      var aboveBlocker = (flat.minZ + flat.maxZ) > (blocker.minZ + blocker.maxZ);
      var sxx = 0.0, sxy = 0.0, syy = 0.0;
      // 4x4 grid finite differences (captures symmetric crests and flat-prism stairs).
      var gSum = [for (_ in 0...16) 0.0];
      var gCnt = [for (_ in 0...16) 0];
      var invDx = 4.0 / dx, invDy = 4.0 / dy;
      for (r in cluster) {
        var cx = 0.5 * (r.minX + r.maxX), cy = 0.5 * (r.minY + r.maxY);
        var ix = Math.floor((cx - flat.minX) * invDx);
        var iy = Math.floor((cy - flat.minY) * invDy);
        if (ix < 0) ix = 0 else if (ix > 3) ix = 3;
        if (iy < 0) iy = 0 else if (iy > 3) iy = 3;
        var cell = iy * 4 + ix;
        gSum[cell] += aboveBlocker ? r.minZ : r.maxZ;
        gCnt[cell]++;
        if (r.verts.length == 24) {
          var v = r.verts;
          var rx = r.maxX - r.minX, ry = r.maxY - r.minY;
          if (rx > 1e-7 && ry > 1e-7) {
            var base = aboveBlocker ? 0 : 12;
            var z00 = v[base + 2], z10 = v[base + 5], z01 = v[base + 8], z11 = v[base + 11];
            var gx = 0.5 * ((z10 - z00) + (z11 - z01)) / rx;
            var gy = 0.5 * ((z01 - z00) + (z11 - z10)) / ry;
            var w = rx * ry;
            sxx += w * gx * gx;
            sxy += w * gx * gy;
            syy += w * gy * gy;
          }
        }
      }
      var cellDx = dx * 0.25, cellDy = dy * 0.25;
      var cellArea = cellDx * cellDy;
      for (iy in 0...4) {
        for (ix in 0...4) {
          var c0 = iy * 4 + ix;
          if (gCnt[c0] == 0) continue;
          var z0 = gSum[c0] / gCnt[c0];
          var gx = 0.0, gy = 0.0, hasX = false, hasY = false;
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
        var theta = 0.5 * Math.atan2(2.0 * sxy, sxx - syy);
        var gx = Math.cos(theta), gy = Math.sin(theta);
        var tx = -gy, ty = gx;
        var minG = Math.POSITIVE_INFINITY, maxG = Math.NEGATIVE_INFINITY;
        var minT = Math.POSITIVE_INFINITY, maxT = Math.NEGATIVE_INFINITY;
        for (r in cluster) {
          var cx = 0.5 * (r.minX + r.maxX), cy = 0.5 * (r.minY + r.maxY);
          var pg = cx * gx + cy * gy;
          var pt = cx * tx + cy * ty;
          if (pg < minG) minG = pg;
          if (pg > maxG) maxG = pg;
          if (pt < minT) minT = pt;
          if (pt > maxT) maxT = pt;
        }
        var spanG = maxG - minG, spanT = maxT - minT;
        var splitAlongT = (spanT > 0.08 && spanT > 12.0 * spanG)
          || (spanG < 0.002 && spanT > 4.0 * spanG);
        splitDirX = splitAlongT ? tx : gx;
        splitDirY = splitAlongT ? ty : gy;
        useXYDir = (splitAlongT ? spanT : spanG) > 1e-7;
      }
    }
    var left:Array<HullRecord> = [], right:Array<HullRecord> = [];
    if (useXYDir) {
      var minP = Math.POSITIVE_INFINITY, maxP = Math.NEGATIVE_INFINITY;
      for (r in cluster) {
        var p = 0.5 * (r.minX + r.maxX) * splitDirX + 0.5 * (r.minY + r.maxY) * splitDirY;
        if (p < minP) minP = p;
        if (p > maxP) maxP = p;
      }
      var midP = 0.5 * (minP + maxP);
      for (r in cluster) {
        var p = 0.5 * (r.minX + r.maxX) * splitDirX + 0.5 * (r.minY + r.maxY) * splitDirY;
        if (p < midP) left.push(r) else right.push(r);
      }
      if (left.length == 0 || right.length == 0) {
        var sorted = cluster.copy();
        sorted.sort((u, v) -> {
          var a = (u.minX + u.maxX) * splitDirX + (u.minY + u.maxY) * splitDirY;
          var b = (v.minX + v.maxX) * splitDirX + (v.minY + v.maxY) * splitDirY;
          return a < b ? -1 : a > b ? 1 : 0;
        });
        var mid = sorted.length >> 1;
        left = sorted.slice(0, mid);
        right = sorted.slice(mid);
      }
    } else if (dx >= dy && dx >= dz) {
      var midX = flat.minX + flat.maxX;
      for (r in cluster) {
        if (r.minX + r.maxX < midX) left.push(r) else right.push(r);
      }
      if (left.length == 0 || right.length == 0) {
        var sorted = cluster.copy();
        sorted.sort((u, v) -> {
          var a = u.minX + u.maxX, b = v.minX + v.maxX;
          return a < b ? -1 : a > b ? 1 : 0;
        });
        var mid = sorted.length >> 1;
        left = sorted.slice(0, mid);
        right = sorted.slice(mid);
      }
    } else if (dy >= dz) {
      var midY = flat.minY + flat.maxY;
      for (r in cluster) {
        if (r.minY + r.maxY < midY) left.push(r) else right.push(r);
      }
      if (left.length == 0 || right.length == 0) {
        var sorted = cluster.copy();
        sorted.sort((u, v) -> {
          var a = u.minY + u.maxY, b = v.minY + v.maxY;
          return a < b ? -1 : a > b ? 1 : 0;
        });
        var mid = sorted.length >> 1;
        left = sorted.slice(0, mid);
        right = sorted.slice(mid);
      }
    } else {
      var midZ = flat.minZ + flat.maxZ;
      for (r in cluster) {
        if (r.minZ + r.maxZ < midZ) left.push(r) else right.push(r);
      }
      if (left.length == 0 || right.length == 0) {
        var sorted = cluster.copy();
        sorted.sort((u, v) -> {
          var a = u.minZ + u.maxZ, b = v.minZ + v.maxZ;
          return a < b ? -1 : a > b ? 1 : 0;
        });
        var mid = sorted.length >> 1;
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
    var hulls = buildPrismHulls(prisms);
    if (hulls.length == prisms.length + 1) {
      return {
        base: hullFromVerts(hulls[0]),
        rest: [for (i in 1...hulls.length) hullFromVerts(hulls[i])]
      };
    }
    return {
      base: null,
      rest: [for (v in hulls) hullFromVerts(v)]
    };
  }

  static function compactSeparatedHulls(partPrisms:Array<Array<StockMaterialPrism>>,
      spacing:Float):Array<Array<HullRecord>> {
    var factored = [for (list in partPrisms) factorBaseSlab(list)];
    var current = [for (f in factored) {
      var arr:Array<HullRecord> = [];
      var base = f.base;
      if (base != null) arr.push(base);
      for (r in f.rest) arr.push(r);
      arr;
    }];
    // Compact smaller (typically convex part) pieces first so larger concave
    // waste pieces compact rapidly against a small set of sibling hulls.
    var order = [for (i in 0...current.length) i];
    order.sort((a, b) -> current[a].length - current[b].length);
    for (step in 0...order.length) {
      var p = order[step];
      if (current[p].length <= 64) continue;
      var others:Array<HullRecord> = [];
      for (q in 0...current.length) {
        if (q != p) {
          for (r in current[q]) others.push(r);
        }
      }
      others.sort((u, v) -> std.Comparison.compare(u.minX, v.minX));
      var prefixMaxX:Array<Float> = [];
      var runMax = Math.NEGATIVE_INFINITY;
      for (r in others) {
        if (r.maxX > runMax) runMax = r.maxX;
        prefixMaxX.push(runMax);
      }
      var margin = step + 1 < order.length
        ? Math.max(COMPACTION_CLEARANCE, Math.min(0.00025, spacing * 0.5))
        : COMPACTION_CLEARANCE;
      var compacted:Array<HullRecord> = [];
      var base = factored[p].base;
      if (base != null) compacted.push(base);
      compactCluster(factored[p].rest, others, prefixMaxX, margin, compacted);
      current[p] = compacted;
    }
    return current;
  }

  static function compactAgainstOthers(targetPrisms:Array<StockMaterialPrism>,
      otherBodies:Array<WireMaterialBody>, targetPiece:WireStock):Array<Array<Float>> {
    var factored = factorBaseSlab(targetPrisms);
    var base = factored.base;
    var total = factored.rest.length + (base != null ? 1 : 0);
    if (total <= TARGET_BODY_PRISMS) {
      var raw:Array<Array<Float>> = [];
      if (base != null) raw.push(base.verts);
      for (r in factored.rest) raw.push(r.verts);
      return raw;
    }
    var others:Array<HullRecord> = [];
    for (other in otherBodies) {
      var list = other.hulls;
      if (list == null) continue;
      var otherBody = other.piece.bodyPose();
      for (verts in list) {
        var mapped:Array<Float> = [];
        var i = 0;
        while (i < verts.length) {
          var rotated = processkit.session.AssemblyRobot.rotate(otherBody.rotation,
            [verts[i], verts[i + 1], verts[i + 2]]);
          var world = [
            otherBody.position[0] + rotated[0],
            otherBody.position[1] + rotated[1],
            otherBody.position[2] + rotated[2]
          ];
          var inTarget = targetPiece.local(world);
          mapped.push(inTarget.x);
          mapped.push(inTarget.y);
          mapped.push(inTarget.z);
          i += 3;
        }
        others.push(hullFromVerts(mapped));
      }
    }
    others.sort((u, v) -> std.Comparison.compare(u.minX, v.minX));
    var prefixMaxX:Array<Float> = [];
    var runMax = Math.NEGATIVE_INFINITY;
    for (r in others) {
      if (r.maxX > runMax) runMax = r.maxX;
      prefixMaxX.push(runMax);
    }
    var compacted:Array<HullRecord> = [];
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
    var x0 = Math.POSITIVE_INFINITY, x1 = Math.NEGATIVE_INFINITY;
    var y0 = Math.POSITIVE_INFINITY, y1 = Math.NEGATIVE_INFINITY;
    var capZ = Math.POSITIVE_INFINITY, area = 0.0;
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
    var fullArea = (x1 - x0) * (y1 - y0);
    var splitZ = capZ - Math.min(1e-3, (capZ - minZ) * 0.5);
    var canFactor = baseCount > 4 && splitZ - minZ > 1e-5 && capZ - splitZ > 1e-5
      && fullArea > 0 && Math.abs(area - fullArea) <= fullArea * 1e-9;
    if (canFactor) {
      for (p in prisms) {
        var isBase = p.loZ[0] == minZ && p.loZ[1] == minZ && p.loZ[2] == minZ && p.loZ[3] == minZ;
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
    var hulls:Array<Array<Float>> = [];
    if (canFactor) {
      hulls.push(prismVerts(x0, x1, y0, y1, minZ, minZ, minZ, minZ, splitZ, splitZ, splitZ, splitZ));
    }
    for (p in prisms) {
      var isBase = canFactor && p.loZ[0] == minZ && p.loZ[1] == minZ && p.loZ[2] == minZ && p.loZ[3] == minZ;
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
  static function separationGroups(descriptions:Array<SimObjectConfiguration>):Array<Array<Int>> {
    var partHulls = [for (description in descriptions) {
      var vertices = description.shape.convexVertices(), offset = 0;
      [for (count in description.shape.convexPieceCounts()) {
        var verts = vertices.slice(offset, offset + count);
        offset += count;
        hullFromVerts(verts);
      }];
    }];
    return hullSeparationGroups(partHulls);
  }

  static function separated(descriptions:Array<SimObjectConfiguration>):Bool
    return separationGroups(descriptions).length == descriptions.length;

  function markModified(body:SimObject):Void {
    for (root in roots) {
      if (root.body == body) root.modified = true;
    }
  }

  /**
   * Root identity follows the component containing most target material.
   * Without a target, the largest component gives a deterministic identity.
   */
  function primary(parts:ReadonlyArray<WireStock>):Int {
    var best = 0, bestScore = Math.NEGATIVE_INFINITY;
    for (i in 0...parts.length) {
      var material = parts[i].stock, score = material.volume();
      var reference = parts[i].target;
      if (reference != null) score -= material.compare(reference, StockAxis.Z).leftoverVolume();
      if (score > bestScore) {
        best = i;
        bestScore = score;
      }
    }
    return best;
  }

  function separatedHullsForSplit(parts:ReadonlyArray<WireStock>):{
    hulls:Array<Array<Array<Float>>>,
    groups:Array<Array<Int>>
  } {
    var partPrisms = [for (part in parts) extractPrisms(part)];
    var partHulls = [for (prisms in partPrisms) [for (p in prisms) hullFromVerts(prismToVerts(p))]];
    var groups = hullSeparationGroups(partHulls);
    if (groups.length != parts.length) {
      for (scale in [2.0, 1.5, 1.0, 0.5, 0.25, 0.0]) {
        try {
          var refined = [for (part in parts) extractPrisms(part, part.stock.lattice.spacing * scale)];
          var refinedHulls = [for (prisms in refined) [for (p in prisms) hullFromVerts(prismToVerts(p))]];
          var refinedGroups = hullSeparationGroups(refinedHulls);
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
      var spacing = parts[0].stock.lattice.spacing;
      partHulls = compactSeparatedHulls(partPrisms, spacing);
      groups = hullSeparationGroups(partHulls);
    }
    return {
      hulls: [for (list in partHulls) [for (r in list) r.verts]],
      groups: groups
    };
  }

  public function update():Void {
    for (source in cutting.stocks.copy()) {
      var entry = record(source);
      if (entry.revision == source.materialRevision) continue;
      // Stop releases native hosting but retains the clock and active servo
      // epochs. The application's next step reacquires the changed world.
      session.stop();
      var cachedDescriptions:Null<Array<SimObjectConfiguration>> = null;
      var cachedHulls:Null<Array<Array<Array<Float>>>> = null;
      var split = cutting.prepareSplit(source, parts -> {
        var simulated = carryLight(parts);
        if (simulated.length == 1) return simulated;
        var resolved = separatedHullsForSplit(parts);
        if (resolved.groups.length == parts.length) {
          if (simulated.length != parts.length) return simulated;
          var descriptions = [
            for (i in 0...parts.length)
              configurationFromHulls(parts[i], entry.configuration, resolved.hulls[i])
          ];
          var groups = separationGroups(descriptions);
          if (groups.length == parts.length) {
            cachedDescriptions = descriptions;
            cachedHulls = resolved.hulls;
          }
          return groups;
        }
        return resolved.groups;
      });
      if (split == null) {
        var next:SimObjectConfiguration;
        var nextHulls:Null<Array<Array<Float>>> = null;
        if (entries.length == 1) {
          next = configuration(source, entry.configuration, null, true);
        } else {
          var others = [for (other in entries) if (other != entry) other];
          nextHulls = compactAgainstOthers(extractPrisms(source), others, source);
          next = configurationFromHulls(source, entry.configuration, nextHulls);
        }
        next.restore(entry.body);
        entry.configuration = next;
        entry.hulls = nextHulls;
        entry.revision = source.materialRevision;
        markModified(entry.body);
        reconfigurationCount++;
      } else {
        publishSplit(entry, split, cachedDescriptions, cachedHulls);
      }
    }
  }

  function publishSplit(entry:WireMaterialBody, split:WireStockSplit,
      ?precomputed:Array<SimObjectConfiguration>,
      ?precomputedHulls:Array<Array<Array<Float>>>):Void {
    var parts = split.parts, next:Array<WireMaterialBody> = [], created:Array<SimObject> = [];
    var changed = false, old = entry.configuration, chosen = 0;
    try {
      chosen = primary(parts);
      var partHulls = precomputedHulls != null && precomputedHulls.length == parts.length
        ? precomputedHulls : null;
      var descriptions = precomputed != null && precomputed.length == parts.length ? precomputed : null;
      if (descriptions == null) {
        var resolved = separatedHullsForSplit(parts);
        if (resolved.groups.length != parts.length)
          throw "Wire component collision envelopes have no certified physical gap";
        partHulls = resolved.hulls;
        descriptions = [
          for (i in 0...parts.length) configurationFromHulls(parts[i], old, partHulls[i])
        ];
        if (!separated(descriptions))
          throw "Wire component collision envelopes have no certified physical gap";
      }
      var frame = session.capture();
      var state:BodyState;
      {
        defer frame.dispose();
        state = frame.bodyState(session.objectBody(entry.body));
      }
      // Replace the root body with its narrower retained component BEFORE
      // creating sibling offcut bodies, so no sibling is momentarily submerged
      // inside the unsplit parent hull during native model rebuild.
      descriptions[chosen].restore(entry.body);
      changed = true;
      for (i in 0...parts.length) {
        var body = entry.body;
        if (i != chosen) {
          body = descriptions[i].create(session, state.pose);
          created.push(body);
          session.setObjectVelocity(body,
            [state.linearVelocityX, state.linearVelocityY, state.linearVelocityZ],
            [state.angularVelocityX, state.angularVelocityY, state.angularVelocityZ]);
        }
        next.push(new WireMaterialBody(parts[i], body, i == chosen ? entry.owned : true, descriptions[i],
          partHulls != null ? partHulls[i] : null, parts[i].materialRevision));
      }
      cutting.commitSplit(split);
    } catch (error:Exception) {
      if (!split.committed) {
        if (changed) old.restore(entry.body);
        for (body in created) body.dispose();
        split.dispose();
        throw error;
      }
      // Acceptance is the material commit point. If retirement fails after it,
      // preserve the already-published matching bodies instead of undoing them.
      install(entry, next);
      split.dispose();
      throw error;
    }
    install(entry, next);
    split.dispose();
  }

  function install(previous:WireMaterialBody, next:Array<WireMaterialBody>):Void {
    var index = entries.indexOf(previous);
    entries.splice(index, 1);
    for (i in 0...next.length) entries.insert(index + i, next[i]);
    markModified(previous.body);
    splitCount++;
    reconfigurationCount++;
  }

  /** Called while stopped, before native session reset or destruction. */
  public function restoreOriginals():Void {
    session.stop();
    for (entry in entries) {
      if (entry.owned) entry.body.dispose();
    }
    entries = [for (entry in entries) if (!entry.owned) entry];
    for (root in roots) {
      if (root.modified) {
        root.body.initialConfiguration.restore(root.body);
        root.modified = false;
      }
    }
  }

  /** Material reset has recreated the original source pieces. */
  public function reset():Void {
    bindOriginals();
    splitCount = 0;
    reconfigurationCount = 0;
  }
}
