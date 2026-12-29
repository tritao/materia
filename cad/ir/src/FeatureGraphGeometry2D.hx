package materia.cad.ir;

import materia.cad.ir.FeatureGraphProgram.FeatureGraphOpCode;
import std.expression.Value;

/** Internal 2D point record shared across FeatureGraph geometry & profile helpers. */
typedef Pt2 = {
  x:Float,
  y:Float
}

/** Parsed helical cross-section profile loops and top-level height consumption marker. */
typedef HelixProfileSpec = {
  final outer:Array<Pt2>;
  final holes:Array<Array<Pt2>>;
  final consumedTopHeight:Bool;
}

/**
 * Internal 2D loop/polygon/profile tessellation, winding normalization, polyline thickening,
 * polygon offsetting, and 2D profile descriptor parsing for `FeatureGraphProgram`.
 */
class FeatureGraphGeometry2D {
  /** Deterministic CCW tessellation for `[x, y, bulge]` polyline/arc loops. */
  public static function tessellateBulgeLoop(rawPts:Array<{x:Float, y:Float, bulge:Float}>,
      segs:Int = FeatureGraphOpCode.DEFAULT_PROFILE_SEGMENTS):Array<{
        x:Float,
        y:Float
      }> {
    final effectiveSegs = if (segs < 8) 8 else if (segs > 512) 512 else segs;
    final out:Array<{x:Float, y:Float}> = [];
    final n = rawPts.length;
    for (i in 0...n) {
      final p0 = rawPts[i];
      final p1 = rawPts[(i + 1) % n];
      out.push({x: p0.x, y: p0.y});
      final b = p0.bulge;
      if (Math.abs(b) <= 1e-9) continue;
      final dx = p1.x - p0.x;
      final dy = p1.y - p0.y;
      final chord = Math.sqrt(dx * dx + dy * dy);
      if (chord <= 1e-12) continue;
      final sweep = 4.0 * Math.atan(b);
      final radius = chord * (1.0 + b * b) / (4.0 * Math.abs(b));
      final mx = (p0.x + p1.x) * 0.5;
      final my = (p0.y + p1.y) * 0.5;
      final nx = -dy / chord;
      final ny = dx / chord;
      final d = chord * (1.0 - b * b) / (4.0 * b);
      final cx = mx + nx * d;
      final cy = my + ny * d;
      final a0 = Math.atan2(p0.y - cy, p0.x - cx);
      var arcSteps = Math.ceil(Math.abs(sweep) / (2.0 * Math.PI) * effectiveSegs);
      if (arcSteps < 2) arcSteps = 2;
      if (arcSteps > 512) arcSteps = 512;
      for (k in 1...arcSteps) {
        final ang = a0 + sweep * (k / arcSteps);
        out.push({x: cx + radius * Math.cos(ang), y: cy + radius * Math.sin(ang)});
      }
    }
    return out;
  }

  /** Deterministic CCW rounded-rectangle loop hitting exact cardinal tangent points. */
  public static function tessellateRoundedRect(width:Float, height:Float, radius:Float,
      segs:Int = FeatureGraphOpCode.DEFAULT_PROFILE_SEGMENTS):Array<{
        x:Float,
        y:Float
      }> {
    final hx = width * 0.5;
    final hy = height * 0.5;
    var qSegs = Math.round(segs / 4.0);
    if (qSegs < 2) qSegs = 2;
    final corners = [
      {cx: hx - radius, cy: -hy + radius, a0: -Math.PI * 0.5},
      {cx: hx - radius, cy: hy - radius, a0: 0.0},
      {cx: -hx + radius, cy: hy - radius, a0: Math.PI * 0.5},
      {cx: -hx + radius, cy: -hy + radius, a0: Math.PI}
    ];
    final pts:Array<{x:Float, y:Float}> = [];
    for (corner in corners) {
      for (k in 0...(qSegs + 1)) {
        final ang = corner.a0 + (Math.PI * 0.5) * (k / qSegs);
        pts.push({x: corner.cx + radius * Math.cos(ang), y: corner.cy + radius * Math.sin(ang)});
      }
    }
    return pts;
  }

  /** Deterministic CCW horizontal slot (capsule) loop hitting exact ±length/2 and ±width/2 bounds. */
  public static function tessellateSlot(length:Float, width:Float,
      segs:Int = FeatureGraphOpCode.DEFAULT_PROFILE_SEGMENTS):Array<{
        x:Float,
        y:Float
      }> {
    return PartFeatureSemantics.tessellateSlot2D(PartFeatureSemantics.ResolvedSlot2D(0.0, 0.0, length, width, 0.0,
      length <= width + 1e-9), segs);
  }

  /** Deterministic CCW regular N-gon loop. */
  public static function tessellatePolygon(sides:Int, circumradius:Float,
      angleDeg:Float = 0.0):Array<{
        x:Float,
        y:Float
      }> {
    final apothem = circumradius * Math.cos(Math.PI / sides);
    return PartFeatureSemantics.polygonVertices2D(PartFeatureSemantics.ResolvedPolygon2D(0.0, 0.0, sides,
      circumradius, apothem, angleDeg * (Math.PI / 180.0)));
  }

  /** Deterministic CCW adaptive ellipse loop hitting exact ±rx and ±ry cardinal extrema. */
  public static function tessellateEllipse(rx:Float, ry:Float,
      segs:Int = FeatureGraphOpCode.DEFAULT_PROFILE_SEGMENTS):Array<{
        x:Float,
        y:Float
      }> {
    return PartFeatureSemantics.tessellateEllipse2D(PartFeatureSemantics.ResolvedEllipse2D(0.0, 0.0, rx, ry, 0.0),
      segs);
  }

  /** Deterministic CCW circle loop with vertex count divisible by 4 for exact cardinal bounds. */
  public static function tessellateCircle(radius:Float,
      segs:Int = FeatureGraphOpCode.DEFAULT_PROFILE_SEGMENTS):Array<{
        x:Float,
        y:Float
      }> {
    var n = ((segs + 3) >> 2) * 4;
    if (n < 8) n = 8;
    final pts:Array<{x:Float, y:Float}> = [];
    for (k in 0...n) {
      final ang = 2.0 * Math.PI * k / n;
      pts.push({x: radius * Math.cos(ang), y: radius * Math.sin(ang)});
    }
    return pts;
  }

  /** Signed 2D shoelace area (`> 0` for CCW, `< 0` for CW). */
  public static function signedArea2D(pts:Array<{x:Float, y:Float}>):Float {
    var sum = 0.0;
    final n = pts.length;
    for (i in 0...n) {
      final a = pts[i];
      final b = pts[(i + 1) % n];
      sum += a.x * b.y - b.x * a.y;
    }
    return 0.5 * sum;
  }

  /** Normalize 2D loop winding to CCW (`wantCcw = true`) or CW (`wantCcw = false`). */
  public static function normalizeLoopWinding(pts:Array<{x:Float, y:Float}>,
      wantCcw:Bool):Array<{x:Float, y:Float}> {
    final area = signedArea2D(pts);
    final reverse = wantCcw ? (area < 0.0) : (area > 0.0);
    if (!reverse) return pts;
    final out:Array<{x:Float, y:Float}> = [];
    var i = pts.length - 1;
    while (i >= 0) {
      out.push(pts[i]);
      i--;
    }
    return out;
  }

  /**
   * Thicken an open 2D polyline (`>= 2` vertices) into a closed CCW mitered polygon strip,
   * matching `cadkit::thicken_open_polyline_2d` in `feature_graph_common.cpp`.
   */
  public static function thickenOpenPolyline2D(polyline:Array<{x:Float, y:Float}>, leftOffset:Float,
      rightOffset:Float):Null<Array<{
        x:Float,
        y:Float
      }>> {
    final m = polyline.length;
    if (m < 2 || !Math.isFinite(leftOffset) || !Math.isFinite(rightOffset) || leftOffset < 0.0 || rightOffset < 0.0
      || (leftOffset + rightOffset) <= 1e-9) {
      return null;
    }
    final segCount = m - 1;
    final tangents:Array<Pt2> = [];
    final leftNormals:Array<Pt2> = [];
    for (k in 0...segCount) {
      final dx = polyline[k + 1].x - polyline[k].x;
      final dy = polyline[k + 1].y - polyline[k].y;
      final len = Math.sqrt(dx * dx + dy * dy);
      if (!Math.isFinite(len) || len <= 1e-9) return null;
      final tx = dx / len;
      final ty = dy / len;
      tangents.push({x: tx, y: ty});
      leftNormals.push({x: -ty, y: tx});
    }
    for (k in 1...segCount) {
      final dotT = tangents[k - 1].x * tangents[k].x + tangents[k - 1].y * tangents[k].y;
      if (!Math.isFinite(dotT) || dotT <= -0.999) return null;
    }

    final leftRail:Array<Pt2> = [
      {
        x: polyline[0].x + leftNormals[0].x * leftOffset,
        y: polyline[0].y + leftNormals[0].y * leftOffset
      }
    ];
    final rightRail:Array<Pt2> = [
      {
        x: polyline[0].x - leftNormals[0].x * rightOffset,
        y: polyline[0].y - leftNormals[0].y * rightOffset
      }
    ];

    for (k in 1...(m - 1)) {
      final n0 = leftNormals[k - 1];
      final n1 = leftNormals[k];
      final dotN = Math.max(-1.0, Math.min(1.0, n0.x * n1.x + n0.y * n1.y));
      final denom = 1.0 + dotN;
      if (!Math.isFinite(denom) || denom <= 1e-4) return null;
      final bx = n0.x + n1.x;
      final by = n0.y + n1.y;
      final cosHalf = Math.sqrt(Math.max(0.0, 0.5 * denom));
      final crossT = tangents[k - 1].x * tangents[k].y - tangents[k - 1].y * tangents[k].x;

      if (leftOffset <= 1e-12) {
        leftRail.push(polyline[k]);
      } else if (cosHalf < 0.25 && crossT < 0.0) {
        leftRail.push({x: polyline[k].x + n0.x * leftOffset, y: polyline[k].y + n0.y * leftOffset});
        leftRail.push({x: polyline[k].x + n1.x * leftOffset, y: polyline[k].y + n1.y * leftOffset});
      } else {
        leftRail.push({x: polyline[k].x + leftOffset * bx / denom, y: polyline[k].y + leftOffset * by / denom});
      }

      if (rightOffset <= 1e-12) {
        rightRail.push(polyline[k]);
      } else if (cosHalf < 0.25 && crossT > 0.0) {
        rightRail.push({x: polyline[k].x - n0.x * rightOffset, y: polyline[k].y - n0.y * rightOffset});
        rightRail.push({x: polyline[k].x - n1.x * rightOffset, y: polyline[k].y - n1.y * rightOffset});
      } else {
        rightRail.push({x: polyline[k].x - rightOffset * bx / denom, y: polyline[k].y - rightOffset * by / denom});
      }
    }

    final nLast = leftNormals[segCount - 1];
    leftRail.push({
      x: polyline[m - 1].x + nLast.x * leftOffset,
      y: polyline[m - 1].y + nLast.y * leftOffset
    });
    rightRail.push({
      x: polyline[m - 1].x - nLast.x * rightOffset,
      y: polyline[m - 1].y - nLast.y * rightOffset
    });

    final out:Array<{x:Float, y:Float}> = [];
    for (pt in rightRail) out.push(pt);
    var idx = leftRail.length - 1;
    while (idx >= 0) {
      out.push(leftRail[idx]);
      idx--;
    }
    return out.length >= 4 && signedArea2D(out) > 1e-12 ? out : null;
  }

  public static function offsetPolygonLoop2D(loop:Array<Pt2>, signedOffset:Float):Null<Array<Pt2>> {
    final n = loop.length;
    if (n < 3 || !Math.isFinite(signedOffset)) return null;
    if (Math.abs(signedOffset) <= 1e-12) return loop;

    final tangents:Array<Pt2> = [];
    final normals:Array<Pt2> = [];
    for (i in 0...n) {
      final next = (i + 1) % n;
      final dx = loop[next].x - loop[i].x;
      final dy = loop[next].y - loop[i].y;
      final len = Math.sqrt(dx * dx + dy * dy);
      if (!Math.isFinite(len) || len <= 1e-12) return null;
      final tx = dx / len;
      final ty = dy / len;
      tangents.push({x: tx, y: ty});
      normals.push({x: ty, y: -tx});
    }

    final out:Array<Pt2> = [];
    for (i in 0...n) {
      final prev = (i == 0) ? (n - 1) : (i - 1);
      final n0 = normals[prev];
      final n1 = normals[i];
      final det = n0.x * n1.y - n0.y * n1.x;
      var vx = 0.0;
      var vy = 0.0;
      if (Math.abs(det) <= 1e-9) {
        if (tangents[prev].x * tangents[i].x + tangents[prev].y * tangents[i].y <= 0.0) return null;
        vx = n1.x * signedOffset;
        vy = n1.y * signedOffset;
      } else {
        vx = signedOffset * (n1.y - n0.y) / det;
        vy = signedOffset * (n0.x - n1.x) / det;
      }
      final rx = loop[i].x + vx;
      final ry = loop[i].y + vy;
      if (!Math.isFinite(rx) || !Math.isFinite(ry)) return null;
      out.push({x: rx, y: ry});
    }
    return out;
  }

  public static function appendProfileLoop(profileXy:Array<Float>, profileLoopCounts:Array<Int>,
      profileLoopZ:Array<Float>, pts:Array<Pt2>, z:Float):Void {
    profileLoopCounts.push(pts.length);
    profileLoopZ.push(z);
    for (pt in pts) {
      profileXy.push(pt.x);
      profileXy.push(pt.y);
    }
  }

  public static function resolveCurveSegments(fields:Map<String, Value>, fallbackSegs:Int,
      owner:String):Result<Int, String> {
    final raw = FeatureGraphFieldReader.readOptionalLength(fields,
      ["segments", "circularSegments", "circular_segments"]);
    if (raw == null) return Ok(fallbackSegs > 0 ? fallbackSegs : FeatureGraphOpCode.DEFAULT_PROFILE_SEGMENTS);
    if (!Math.isFinite(raw) || raw < 3.0 || raw > 4096.0) {
      return Err('$owner segments must be in [3, 4096]');
    }
    return Ok(Math.round(raw));
  }

  public static function readPoint2DList(value:Value, owner:String, curveSegments:Int):Result<Array<Pt2>, String> {
    final items = switch value {
      case List(arr): arr;
      default: return Err('$owner must be a list of [x, y] or [x, y, bulge] vertices');
    };
    final rawPts:Array<{x:Float, y:Float, bulge:Float}> = [];
    for (i in 0...items.length) {
      switch items[i] {
        case List(pair) if (pair.length == 2 || pair.length == 3):
          final x = switch pair[0] {
            case Number(n, dim) if (dim == "" || dim == "length"): n;
            default: return Err('$owner[$i] requires numeric [x, y] coordinates');
          };
          final y = switch pair[1] {
            case Number(n, dim) if (dim == "" || dim == "length"): n;
            default: return Err('$owner[$i] requires numeric [x, y] coordinates');
          };
          final bulge = if (pair.length == 3) {
            switch pair[2] {
              case Number(n, dim) if (dim == ""): n;
              default: return Err('$owner[$i] bulge must be a dimensionless number');
            }
          } else {
            0.0;
          };
          if (!Math.isFinite(x) || !Math.isFinite(y) || !Math.isFinite(bulge)) {
            return Err('$owner[$i] coordinates and bulge must be finite');
          }
          rawPts.push({x: x, y: y, bulge: bulge});
        default:
          return Err('$owner[$i] must be a 2-element [x, y] or 3-element [x, y, bulge] list');
      }
    }
    if (rawPts.length >= 2) {
      final first = rawPts[0];
      final last = rawPts[rawPts.length - 1];
      final dx = last.x - first.x;
      final dy = last.y - first.y;
      if (dx * dx + dy * dy <= 1e-18) rawPts.pop();
    }
    if (rawPts.length < 2) {
      return Err('$owner requires at least 2 distinct vertices (3 for straight polygons)');
    }

    var hasBulge = false;
    for (pt in rawPts) {
      if (Math.abs(pt.bulge) > 1e-9) {
        hasBulge = true;
        break;
      }
    }
    final pts:Array<Pt2> = if (hasBulge) {
      tessellateBulgeLoop(rawPts, curveSegments);
    } else {
      [for (pt in rawPts) {x: pt.x, y: pt.y}];
    };
    if (pts.length < 3) {
      return Err('$owner requires at least 3 distinct vertices');
    }
    return Ok(pts);
  }

  public static function readOpenPolyline2D(value:Value, owner:String):Result<Array<Pt2>, String> {
    final items = switch value {
      case List(arr): arr;
      default: return Err('$owner must be a list of [x, y] vertices');
    };
    final pts:Array<Pt2> = [];
    for (i in 0...items.length) {
      switch items[i] {
        case List(pair) if (pair.length == 2):
          final x = switch pair[0] {
            case Number(n, dim) if (dim == "" || dim == "length"): n;
            default: return Err('$owner[$i] requires numeric [x, y] coordinates');
          };
          final y = switch pair[1] {
            case Number(n, dim) if (dim == "" || dim == "length"): n;
            default: return Err('$owner[$i] requires numeric [x, y] coordinates');
          };
          if (!Math.isFinite(x) || !Math.isFinite(y)) {
            return Err('$owner[$i] coordinates must be finite');
          }
          pts.push({x: x, y: y});
        default:
          return Err('$owner[$i] must be a 2-element [x, y] list');
      }
    }
    if (pts.length < 2) {
      return Err('$owner requires at least 2 distinct vertices');
    }
    for (k in 0...(pts.length - 1)) {
      final dx = pts[k + 1].x - pts[k].x;
      final dy = pts[k + 1].y - pts[k].y;
      if (dx * dx + dy * dy <= 1e-18) {
        return Err('$owner has zero-length segment at index $k');
      }
    }
    return Ok(pts);
  }

  public static function readProfileLoop(fields:Map<String, Value>, allowXYOffset:Bool, defaultSegs:Int,
      owner:String):Result<Array<Pt2>, String> {
    final segs = try resolveCurveSegments(fields, defaultSegs, owner);
    final ptsVal = fields.get("points");
    if (ptsVal != null) {
      return readPoint2DList(ptsVal, '$owner points', segs);
    }
    final shapeVal = FeatureGraphFieldReader.readString(fields, ["shape"]);
    if (shapeVal != null) {
      return tessellateShape2D(shapeVal, fields, allowXYOffset, segs, owner);
    }
    final profVal = fields.get("profile");
    if (profVal != null) {
      return switch profVal {
        case Record(rec): readProfileLoop(rec, true, segs, '$owner profile');
        case Text(shapeName): tessellateShape2D(shapeName, fields, allowXYOffset, segs, owner);
        default: Err('$owner profile must be a shape name or profile descriptor record');
      };
    }
    return Err('$owner requires points or shape ("rounded_rect", "slot", "polygon", "ellipse", "circle", "rect")');
  }

  public static function readHoleLoop(item:Value, defaultSegs:Int, owner:String):Result<Array<Pt2>, String> {
    return switch item {
      case List(_): readPoint2DList(item, owner, defaultSegs);
      case Record(rec): readProfileLoop(rec, true, defaultSegs, owner);
      default: Err('$owner must be a 2D point loop or shape descriptor record');
    };
  }

  public static function tessellateShape2D(shapeKind:String, fields:Map<String, Value>, allowXYOffset:Bool,
      segs:Int, owner:String):Result<Array<Pt2>, String> {
    final effectiveSegs = if (segs < 8) 8 else if (segs > 512) 512 else segs;
    final cx = allowXYOffset
      ? FeatureGraphFieldReader.readLength(fields, ["cx", "x", "ox", "offset_x"], 0.0)
      : FeatureGraphFieldReader.readLength(fields, ["cx", "offset_x", "offset_r"], 0.0);
    final cy = allowXYOffset
      ? FeatureGraphFieldReader.readLength(fields, ["cy", "y", "oy", "offset_y"], 0.0)
      : FeatureGraphFieldReader.readLength(fields, ["cy", "offset_y", "offset_z"], 0.0);
    if (!Math.isFinite(cx) || !Math.isFinite(cy)) {
      return Err('$owner shape center offset must be finite');
    }
    final rotKeys = allowXYOffset
      ? ["rotation", "rot", "angle", "shapeAngle", "shape_angle"]
      : ["rotation", "rot", "shapeAngle", "shape_angle"];
    final rotDeg = try FeatureGraphFieldReader.readOptionalAngleDeg(fields, rotKeys, 0.0, '$owner rotation');
    if (!Math.isFinite(rotDeg)) return Err('$owner rotation must be finite');

    final localPts:Array<Pt2> = switch shapeKind.trim().toLowerCase() {
      case "rect", "rectangle":
        final w = try FeatureGraphFieldReader.requireLength(fields, ["width", "w"], '$owner rect');
        final h = try FeatureGraphFieldReader.requireLength(fields, ["height", "h"], '$owner rect');
        if (!Math.isFinite(w) || !Math.isFinite(h) || w <= 0.0 || h <= 0.0) {
          return Err('$owner rect requires positive width and height');
        }
        final hx = w * 0.5;
        final hy = h * 0.5;
        [{x: -hx, y: -hy}, {x: hx, y: -hy}, {x: hx, y: hy}, {x: -hx, y: hy}];

      case "rounded_rect", "rounded-rect", "rounded-rectangle", "rounded_rectangle":
        final w = try FeatureGraphFieldReader.requireLength(fields, ["width", "w"], '$owner rounded_rect');
        final h = try FeatureGraphFieldReader.requireLength(fields, ["height", "h"], '$owner rounded_rect');
        final r = FeatureGraphFieldReader.readLength(fields, ["radius", "corner_radius", "cornerRadius", "r"], 0.0);
        if (!Math.isFinite(w) || !Math.isFinite(h) || w <= 0.0 || h <= 0.0 || !Math.isFinite(r) || r < 0.0) {
          return Err('$owner rounded_rect requires positive width/height and non-negative radius');
        }
        if (r <= 1e-9) {
          final hx = w * 0.5;
          final hy = h * 0.5;
          [{x: -hx, y: -hy}, {x: hx, y: -hy}, {x: hx, y: hy}, {x: -hx, y: hy}];
        } else {
          if (r * 2.0 >= Math.min(w, h) - 1e-9) {
            return Err('$owner rounded_rect radius ($r) must be less than half min($w, $h)');
          }
          tessellateRoundedRect(w, h, r, effectiveSegs);
        }

      case "slot", "capsule", "stadium":
        final lenOpt = FeatureGraphFieldReader.readOptionalLength(fields, ["length", "l"]);
        final wOpt = FeatureGraphFieldReader.readOptionalLength(fields, ["width", "w"]);
        final hOpt = FeatureGraphFieldReader.readOptionalLength(fields, ["height", "h"]);
        final rOpt = FeatureGraphFieldReader.readOptionalLength(fields, ["radius", "r"]);
        final x1Opt = FeatureGraphFieldReader.readOptionalLength(fields, ["x1"]);
        final y1Opt = FeatureGraphFieldReader.readOptionalLength(fields, ["y1"]);
        final x2Opt = FeatureGraphFieldReader.readOptionalLength(fields, ["x2"]);
        final y2Opt = FeatureGraphFieldReader.readOptionalLength(fields, ["y2"]);
        final c2c = FeatureGraphFieldReader.readBool(fields, ["center_to_center", "centerToCenter"], false);
        final resolvedSlot = switch PartFeatureSemantics.resolveSlot2D({
          cx: 0.0,
          cy: 0.0,
          width: wOpt,
          height: hOpt,
          length: lenOpt,
          radius: rOpt,
          x1: x1Opt,
          y1: y1Opt,
          x2: x2Opt,
          y2: y2Opt,
          centerToCenter: c2c,
          angleDeg: 0.0
        }) {
          case Ok(s): s;
          case Err(reason): return Err('$owner $reason');
        };
        PartFeatureSemantics.tessellateSlot2D(resolvedSlot, effectiveSegs);

      case "polygon", "ngon", "regular_polygon", "regular-polygon", "hex", "hexagon":
        final normKind = shapeKind.trim().toLowerCase();
        final rawSidesOpt = FeatureGraphFieldReader.readOptionalScalar(fields, ["sides", "n"]);
        final sidesOpt:Null<Float> = if (rawSidesOpt != null) rawSidesOpt
          else if (normKind == "hex" || normKind == "hexagon") 6.0
          else null;
        final rOpt = FeatureGraphFieldReader.readOptionalLength(fields, ["radius", "r"]);
        final afOpt = FeatureGraphFieldReader.readOptionalLength(fields, ["across_flats", "acrossFlats", "af"]);
        final inscribedOpt:Null<Bool> = fields.exists("inscribed")
          ? FeatureGraphFieldReader.readBool(fields, ["inscribed"], false)
          : null;
        final circumscribedOpt:Null<Bool> = fields.exists("circumscribed")
          ? FeatureGraphFieldReader.readBool(fields, ["circumscribed"], true)
          : null;
        final resolvedPoly = switch PartFeatureSemantics.resolvePolygon2D({
          cx: 0.0,
          cy: 0.0,
          sides: sidesOpt,
          radius: rOpt,
          acrossFlats: afOpt,
          inscribed: inscribedOpt,
          circumscribed: circumscribedOpt,
          angleDeg: 0.0
        }) {
          case Ok(p): p;
          case Err(reason): return Err('$owner $reason');
        };
        PartFeatureSemantics.polygonVertices2D(resolvedPoly);

      case "ellipse", "oval":
        final rxOpt = FeatureGraphFieldReader.readOptionalLength(fields, ["rx", "a"]);
        final ryOpt = FeatureGraphFieldReader.readOptionalLength(fields, ["ry", "b"]);
        final majOpt = FeatureGraphFieldReader.readOptionalLength(fields, ["major_radius", "majorRadius"]);
        final minOpt = FeatureGraphFieldReader.readOptionalLength(fields, ["minor_radius", "minorRadius"]);
        final wOpt = FeatureGraphFieldReader.readOptionalLength(fields, ["width", "w"]);
        final hOpt = FeatureGraphFieldReader.readOptionalLength(fields, ["height", "h"]);
        final resolvedEll = switch PartFeatureSemantics.resolveEllipse2D({
          cx: 0.0,
          cy: 0.0,
          rx: rxOpt,
          ry: ryOpt,
          majorRadius: majOpt,
          minorRadius: minOpt,
          width: wOpt,
          height: hOpt,
          angleDeg: 0.0
        }) {
          case Ok(e): e;
          case Err(reason): return Err('$owner $reason');
        };
        PartFeatureSemantics.tessellateEllipse2D(resolvedEll, effectiveSegs);

      case "circle":
        final rOpt = FeatureGraphFieldReader.readOptionalLength(fields, ["radius", "r"]);
        final dOpt = FeatureGraphFieldReader.readOptionalLength(fields, ["diameter", "d"]);
        final r = if (rOpt != null) rOpt else if (dOpt != null) dOpt * 0.5 else {
          return Err('$owner circle requires radius or diameter');
        };
        if (!Math.isFinite(r) || r <= 0.0) {
          return Err('$owner circle requires positive radius');
        }
        tessellateCircle(r, effectiveSegs);

      case other:
        return Err('$owner unsupported 2D profile shape "$other"');
    };

    if (Math.abs(rotDeg) <= 1e-12 && cx == 0.0 && cy == 0.0) {
      return Ok(localPts);
    }
    final rotRad = rotDeg * (Math.PI / 180.0);
    final cosR = Math.cos(rotRad);
    final sinR = Math.sin(rotRad);
    final transformed:Array<Pt2> = [];
    for (pt in localPts) {
      transformed.push({
        x: cx + pt.x * cosR - pt.y * sinR,
        y: cy + pt.x * sinR + pt.y * cosR
      });
    }
    return Ok(transformed);
  }

  public static function readHelixProfile(fields:Map<String, Value>, defaultSegs:Int,
      owner:String):Result<HelixProfileSpec, String> {
    final holes:Array<Array<Pt2>> = [];
    function collectHoles(src:Map<String, Value>, holeOwner:String):Result<Bool, String> {
      final hv = src.get("holes");
      if (hv == null) return Ok(true);
      if (hv is List(items)) {
        for (idx in 0...items.length) {
          holes.push(try readHoleLoop(items[idx], defaultSegs, '$holeOwner holes[$idx]'));
        }
        return Ok(true);
      }
      return Err('$holeOwner holes must be a list of 2D point loops or shape descriptors');
    }

    final profVal = fields.get("profile");
    if (profVal != null) {
      if (profVal is Record(rec)) {
        final outer = try readProfileLoop(rec, true, defaultSegs, '$owner profile');
        if (fields.get("holes") != null) {
          try collectHoles(fields, owner);
        } else {
          try collectHoles(rec, '$owner profile');
        }
        return Ok({outer: outer, holes: holes, consumedTopHeight: false});
      }
      if (profVal is List(_)) {
        final outer = try readPoint2DList(profVal, '$owner profile', defaultSegs);
        try collectHoles(fields, owner);
        return Ok({outer: outer, holes: holes, consumedTopHeight: false});
      }
    }

    final ptsVal = fields.get("points");
    if (ptsVal != null) {
      final outer = try readPoint2DList(ptsVal, '$owner points', defaultSegs);
      try collectHoles(fields, owner);
      return Ok({outer: outer, holes: holes, consumedTopHeight: false});
    }

    final wireROpt = FeatureGraphFieldReader.readOptionalLength(fields,
      ["wireRadius", "wire_radius", "profileRadius", "profile_radius", "sectionRadius", "section_radius"]);
    final wireDOpt = FeatureGraphFieldReader.readOptionalLength(fields, [
      "wireDiameter",
      "wire_diameter",
      "profileDiameter",
      "profile_diameter",
      "sectionDiameter",
      "section_diameter"
    ]);
    if (wireROpt != null || wireDOpt != null) {
      final r = wireROpt ?? ((wireDOpt ?? 0.0) * 0.5);
      if (!Math.isFinite(r) || r <= 1e-6) {
        return Err('$owner wire/profile radius must be finite and positive');
      }
      try collectHoles(fields, owner);
      return Ok({outer: tessellateCircle(r, defaultSegs), holes: holes, consumedTopHeight: false});
    }

    var shapeVal:Null<String> = FeatureGraphFieldReader.readString(fields, ["shape"]);
    if (shapeVal == null && profVal != null) {
      if (profVal is Text(s)) shapeVal = s;
    }
    if (shapeVal != null) {
      final lower = shapeVal.trim().toLowerCase();
      if (lower == "circle") {
        final dOpt = FeatureGraphFieldReader.readOptionalLength(fields, ["diameter", "d"]);
        if (dOpt == null || !Math.isFinite(dOpt) || dOpt <= 1e-6) {
          return Err('$owner circle profile requires wireRadius/profileRadius/diameter (or profile: { shape: "circle", radius: ... })');
        }
        try collectHoles(fields, owner);
        return Ok({outer: tessellateCircle(dOpt * 0.5, defaultSegs), holes: holes, consumedTopHeight: false});
      }
      final outer = try tessellateShape2D(shapeVal, fields, false, defaultSegs, owner);
      try collectHoles(fields, owner);
      final usedHeight = lower == "rect" || lower == "rectangle" || lower == "rounded_rect"
        || lower == "rounded-rect" || lower == "rounded-rectangle" || lower == "rounded_rectangle";
      return Ok({outer: outer, holes: holes, consumedTopHeight: usedHeight});
    }

    final pw = FeatureGraphFieldReader.readOptionalLength(fields,
      ["profileWidth", "profile_width", "sectionWidth", "section_width", "width"]);
    final ph = FeatureGraphFieldReader.readOptionalLength(fields, [
      "profileHeight",
      "profile_height",
      "sectionHeight",
      "section_height",
      "thickness"
    ]);
    if (pw != null && ph != null) {
      if (!Math.isFinite(pw) || !Math.isFinite(ph) || pw <= 1e-6 || ph <= 1e-6) {
        return Err('$owner rectangular profile requires positive width and thickness/profileHeight');
      }
      final hx = pw * 0.5;
      final hy = ph * 0.5;
      try collectHoles(fields, owner);
      return Ok({
        outer: [{x: -hx, y: -hy}, {x: hx, y: -hy}, {x: hx, y: hy}, {x: -hx, y: hy}],
        holes: holes,
        consumedTopHeight: false
      });
    }

    return Err('$owner requires profile (e.g. profile: { shape: "circle", radius: ... }, wireRadius, points, or shape)');
  }
}
