package materia.cad.ir;

import materia.cad.ir.PartFeatureSemantics.Ellipse2DInput;
import materia.cad.ir.PartFeatureSemantics.Polygon2DInput;
import materia.cad.ir.PartFeatureSemantics.ResolvedEllipse2D;
import materia.cad.ir.PartFeatureSemantics.ResolvedPolygon2D;
import materia.cad.ir.PartFeatureSemantics.ResolvedSketchPrimitive2D;
import materia.cad.ir.PartFeatureSemantics.ResolvedSlot2D;
import materia.cad.ir.PartFeatureSemantics.SketchPrimitiveInput;
import materia.cad.ir.PartFeatureSemantics.Slot2DInput;

/**
 * 2D sketch primitives: validation, exact outlines, tessellation and area. `PartFeatureSemantics` is the public
 * entry point and documents each function.
 */
internal class PartSketchSemantics {
  public static function resolveSlot2D(input:Slot2DInput):Result<ResolvedSlot2D, String> {
    final cx = input.cx ?? 0.0;
    final cy = input.cy ?? 0.0;
    final widthOpt = input.width;
    final heightOpt = input.height;
    final lengthOpt = input.length;
    final radiusOpt = input.radius;
    final x1Opt = input.x1;
    final y1Opt = input.y1;
    final x2Opt = input.x2;
    final y2Opt = input.y2;
    final centerToCenter = input.centerToCenter ?? false;
    final angleDeg = input.angleDeg ?? 0.0;
    if (!Math.isFinite(cx) || !Math.isFinite(cy) || !Math.isFinite(angleDeg)) {
      return Err("slot center and angle must be finite");
    }
    final hasAnyEndpoint = x1Opt != null || y1Opt != null || x2Opt != null || y2Opt != null;
    if (hasAnyEndpoint) {
      if (x1Opt == null || y1Opt == null || x2Opt == null || y2Opt == null) {
        return Err("slot endpoint mode requires all four of x1, y1, x2, and y2");
      }
      if (!Math.isFinite(x1Opt) || !Math.isFinite(y1Opt) || !Math.isFinite(x2Opt) || !Math.isFinite(y2Opt)) {
        return Err("slot endpoints must be finite");
      }
      if (lengthOpt != null) {
        return Err("slot cannot combine endpoints (x1, y1, x2, y2) with length");
      }
      final slotWidth = try resolveSlotWidth(widthOpt, radiusOpt, heightOpt);
      final dx = x2Opt - x1Opt;
      final dy = y2Opt - y1Opt;
      final c2c = Math.sqrt(dx * dx + dy * dy);
      final effCx = cx + (x1Opt + x2Opt) * 0.5;
      final effCy = cy + (y1Opt + y2Opt) * 0.5;
      final overallLength = c2c + slotWidth;
      final isCircle = c2c <= 1e-9;
      final angleRad = isCircle ? (angleDeg * (Math.PI / 180.0)) : Math.atan2(dy, dx);
      return Ok(ResolvedSlot2D(effCx, effCy, overallLength, slotWidth, angleRad, isCircle));
    }

    var overallLength = 0.0;
    var slotWidth = 0.0;
    if (lengthOpt != null) {
      if (!Math.isFinite(lengthOpt)) return Err("slot length must be finite");
      slotWidth = try resolveSlotWidth(widthOpt, radiusOpt, heightOpt);
      if (centerToCenter) {
        if (lengthOpt < -1e-9) return Err("slot center-to-center length must be non-negative");
        overallLength = Math.max(0.0, lengthOpt) + slotWidth;
      } else {
        if (lengthOpt < slotWidth - 1e-9) {
          return Err("slot overall length must be >= width (or set center_to_center = true)");
        }
        overallLength = Math.max(lengthOpt, slotWidth);
      }
    } else if (widthOpt != null && radiusOpt != null && heightOpt == null) {
      if (!Math.isFinite(widthOpt) || !Math.isFinite(radiusOpt) || radiusOpt <= 0.0) {
        return Err("slot requires positive finite length and radius");
      }
      slotWidth = radiusOpt * 2.0;
      if (centerToCenter) {
        if (widthOpt < -1e-9) return Err("slot center-to-center length must be non-negative");
        overallLength = Math.max(0.0, widthOpt) + slotWidth;
      } else {
        if (widthOpt < slotWidth - 1e-9) return Err("slot length must be >= 2 * radius");
        overallLength = Math.max(widthOpt, slotWidth);
      }
    } else if (widthOpt != null && heightOpt != null) {
      // Legacy `.part.hxon` convention: width = overall length, height = slot width.
      if (!Math.isFinite(widthOpt) || !Math.isFinite(heightOpt) || heightOpt <= 0.0) {
        return Err("slot requires positive width and height");
      }
      slotWidth = heightOpt;
      if (centerToCenter) {
        if (widthOpt < -1e-9) return Err("slot center-to-center length must be non-negative");
        overallLength = Math.max(0.0, widthOpt) + slotWidth;
      } else {
        if (widthOpt < slotWidth - 1e-9) return Err("slot overall length must be >= slot width");
        overallLength = Math.max(widthOpt, slotWidth);
      }
    } else {
      return Err("slot requires length + width/radius, endpoints (x1,y1,x2,y2) + width/radius, or width + height");
    }

    final isCircle = (overallLength - slotWidth) <= 1e-9;
    return Ok(ResolvedSlot2D(cx, cy, overallLength, slotWidth, angleDeg * (Math.PI / 180.0), isCircle));
  }

  static function resolveSlotWidth(widthOpt:Null<Float>, radiusOpt:Null<Float>,
      heightOpt:Null<Float>):Result<Float, String> {
    if (widthOpt != null && radiusOpt != null && Math.abs(widthOpt - radiusOpt * 2.0) > 1e-6) {
      return Err("slot cannot specify conflicting width and radius");
    }
    final w = if (widthOpt != null) widthOpt
      else if (radiusOpt != null) radiusOpt * 2.0
      else if (heightOpt != null) heightOpt
      else {
        return Err("slot requires width or radius");
      };
    if (!Math.isFinite(w) || w <= 1e-9) return Err("slot width/radius must be finite and positive");
    return Ok(w);
  }

  public static function resolvePolygon2D(input:Polygon2DInput):Result<ResolvedPolygon2D, String> {
    final cx = input.cx ?? 0.0;
    final cy = input.cy ?? 0.0;
    final sidesOpt = input.sides;
    final radiusOpt = input.radius;
    final acrossFlatsOpt = input.acrossFlats;
    final inscribedOpt = input.inscribed;
    final circumscribedOpt = input.circumscribed;
    final angleDeg = input.angleDeg ?? 0.0;
    if (!Math.isFinite(cx) || !Math.isFinite(cy) || !Math.isFinite(angleDeg)) {
      return Err("polygon center and angle must be finite");
    }
    if (sidesOpt == null || !Math.isFinite(sidesOpt) || Math.floor(sidesOpt) != sidesOpt
      || sidesOpt < 3.0 || sidesOpt > PartFeatureSemantics.MAX_POLYGON_SIDES) {
      return Err('polygon sides must be an integer in [3, ${PartFeatureSemantics.MAX_POLYGON_SIDES}]');
    }
    final sides = Math.round(sidesOpt);
    if (inscribedOpt != null && circumscribedOpt != null && inscribedOpt == circumscribedOpt) {
      return Err("polygon cannot set conflicting inscribed and circumscribed flags");
    }
    if (radiusOpt != null && acrossFlatsOpt != null) {
      return Err("polygon cannot specify both radius and across_flats");
    }
    final cosHalf = Math.cos(Math.PI / sides);
    var circumradius = 0.0;
    if (acrossFlatsOpt != null) {
      if (!Math.isFinite(acrossFlatsOpt) || acrossFlatsOpt <= 1e-9) {
        return Err("polygon across_flats must be finite and positive");
      }
      circumradius = acrossFlatsOpt / (2.0 * cosHalf);
    } else if (radiusOpt != null) {
      if (!Math.isFinite(radiusOpt) || radiusOpt <= 1e-9) {
        return Err("polygon radius must be finite and positive");
      }
      final useInradius = (inscribedOpt == true) || (circumscribedOpt == false);
      circumradius = useInradius ? (radiusOpt / cosHalf) : radiusOpt;
    } else {
      return Err("polygon requires radius or across_flats");
    }
    final apothem = circumradius * cosHalf;
    return Ok(ResolvedPolygon2D(cx, cy, sides, circumradius, apothem, angleDeg * (Math.PI / 180.0)));
  }

  public static function resolveEllipse2D(input:Ellipse2DInput):Result<ResolvedEllipse2D, String> {
    final cx = input.cx ?? 0.0;
    final cy = input.cy ?? 0.0;
    final rxOpt = input.rx;
    final ryOpt = input.ry;
    final majorOpt = input.majorRadius;
    final minorOpt = input.minorRadius;
    final widthOpt = input.width;
    final heightOpt = input.height;
    final angleDeg = input.angleDeg ?? 0.0;
    if (!Math.isFinite(cx) || !Math.isFinite(cy) || !Math.isFinite(angleDeg)) {
      return Err("ellipse center and angle must be finite");
    }
    if (rxOpt != null && majorOpt != null && Math.abs(rxOpt - majorOpt) > 1e-6) {
      return Err("ellipse cannot specify conflicting rx and major_radius");
    }
    if (ryOpt != null && minorOpt != null && Math.abs(ryOpt - minorOpt) > 1e-6) {
      return Err("ellipse cannot specify conflicting ry and minor_radius");
    }
    final rxFromAxis = rxOpt ?? majorOpt;
    final ryFromAxis = ryOpt ?? minorOpt;
    if (rxFromAxis != null && widthOpt != null && Math.abs(rxFromAxis * 2.0 - widthOpt) > 1e-6) {
      return Err("ellipse cannot specify conflicting rx/major_radius and width");
    }
    if (ryFromAxis != null && heightOpt != null && Math.abs(ryFromAxis * 2.0 - heightOpt) > 1e-6) {
      return Err("ellipse cannot specify conflicting ry/minor_radius and height");
    }
    final rx:Null<Float> = if (rxFromAxis != null) rxFromAxis
      else if (widthOpt != null) widthOpt * 0.5
      else null;
    final ry:Null<Float> = if (ryFromAxis != null) ryFromAxis
      else if (heightOpt != null) heightOpt * 0.5
      else null;
    if (rx == null || ry == null || !Math.isFinite(rx) || !Math.isFinite(ry) || rx <= 1e-9 || ry <= 1e-9) {
      return Err("ellipse requires positive finite rx/ry (or major_radius/minor_radius or width/height)");
    }
    return Ok(ResolvedEllipse2D(cx, cy, rx, ry, angleDeg * (Math.PI / 180.0)));
  }

  public static function resolveSketchPrimitive(input:SketchPrimitiveInput):Result<ResolvedSketchPrimitive2D, String> {
    final profile = input.profile;
    final cx = input.cx ?? 0.0;
    final cy = input.cy ?? 0.0;
    final widthOpt = input.width;
    final heightOpt = input.height;
    final lengthOpt = input.length;
    final radiusOpt = input.radius;
    final diameterOpt = input.diameter;
    final x1Opt = input.x1;
    final y1Opt = input.y1;
    final x2Opt = input.x2;
    final y2Opt = input.y2;
    final centerToCenter = input.centerToCenter ?? false;
    final sidesOpt = input.sides;
    final acrossFlatsOpt = input.acrossFlats;
    final inscribedOpt = input.inscribed;
    final circumscribedOpt = input.circumscribed;
    final rxOpt = input.rx;
    final ryOpt = input.ry;
    final majorOpt = input.majorRadius;
    final minorOpt = input.minorRadius;
    final angleDeg = input.angleDeg ?? 0.0;
    if (!Math.isFinite(cx) || !Math.isFinite(cy) || !Math.isFinite(angleDeg)) {
      return Err("sketch primitive center and angle must be finite");
    }
    final angleRad = angleDeg * (Math.PI / 180.0);
    final normProfile = profile.trim().toLowerCase();
    return switch normProfile {
      case "rect", "rectangle":
        final w = widthOpt;
        final h = heightOpt ?? 1.0;
        if (w == null || !Math.isFinite(w) || !Math.isFinite(h) || w <= 0.0 || h <= 0.0) {
          return Err("rectangle sketch requires positive width and height");
        }
        Ok(PrimRect(cx, cy, w, h, angleRad));
      case "rounded-rectangle", "rounded_rect", "rounded-rect", "rounded_rectangle":
        final w = widthOpt;
        final h = heightOpt ?? 1.0;
        final r = radiusOpt ?? 0.0;
        if (w == null || !Math.isFinite(w) || !Math.isFinite(h) || !Math.isFinite(r)
          || w <= 0.0 || h <= 0.0 || r < 0.0) {
          return Err("rounded-rectangle sketch requires positive width/height and non-negative radius");
        }
        if (r <= 1e-9) {
          Ok(PrimRect(cx, cy, w, h, angleRad));
        } else {
          if (r * 2.0 >= Math.min(w, h) - 1e-9) {
            return Err("rounded-rectangle radius must be less than half the smaller side");
          }
          Ok(PrimRoundedRect(cx, cy, w, h, r, angleRad));
        }
      case "circle":
        final r = if (radiusOpt != null) radiusOpt
          else if (diameterOpt != null) diameterOpt * 0.5
          else if (widthOpt != null) widthOpt
          else {
            return Err("circle sketch requires width, radius, or diameter");
          };
        if (!Math.isFinite(r) || r <= 0.0) return Err("circle sketch requires positive radius");
        Ok(PrimCircle(cx, cy, r));
      case "slot", "capsule", "stadium":
        Ok(PrimSlot(try resolveSlot2D({
          cx: cx,
          cy: cy,
          width: widthOpt,
          height: heightOpt,
          length: lengthOpt,
          radius: radiusOpt,
          x1: x1Opt,
          y1: y1Opt,
          x2: x2Opt,
          y2: y2Opt,
          centerToCenter: centerToCenter,
          angleDeg: angleDeg
        })));
      case "polygon", "ngon", "regular-polygon", "regular_polygon", "hex", "hexagon":
        final effSides:Null<Float> = if (sidesOpt != null) sidesOpt
          else if (normProfile == "hex" || normProfile == "hexagon") 6.0
          else null;
        Ok(PrimPolygon(try resolvePolygon2D({
          cx: cx,
          cy: cy,
          sides: effSides,
          radius: radiusOpt,
          acrossFlats: acrossFlatsOpt,
          inscribed: inscribedOpt,
          circumscribed: circumscribedOpt,
          angleDeg: angleDeg
        })));
      case "ellipse", "oval":
        Ok(PrimEllipse(try resolveEllipse2D({
          cx: cx,
          cy: cy,
          rx: rxOpt,
          ry: ryOpt,
          majorRadius: majorOpt,
          minorRadius: minorOpt,
          width: widthOpt,
          height: heightOpt,
          angleDeg: angleDeg
        })));
      case other:
        Err('Unsupported sketch profile "$other"');
    };
  }

  static function transformPt2(x:Float, y:Float, cx:Float, cy:Float, cosA:Float, sinA:Float):{x:Float, y:Float} {
    return {
      x: cx + x * cosA - y * sinA,
      y: cy + x * sinA + y * cosA
    };
  }

  public static function slotBulgeLoop2D(slot:ResolvedSlot2D):Array<{x:Float, y:Float, bulge:Float}> {
    final r = slot.width * 0.5;
    final c = Math.max(0.0, (slot.overallLength - slot.width) * 0.5);
    final cosA = Math.cos(slot.angleRad);
    final sinA = Math.sin(slot.angleRad);
    if (slot.isCircle || c <= 1e-9) {
      final p0 = transformPt2(-r, 0.0, slot.cx, slot.cy, cosA, sinA);
      final p1 = transformPt2(r, 0.0, slot.cx, slot.cy, cosA, sinA);
      return [
        {x: p0.x, y: p0.y, bulge: 1.0},
        {x: p1.x, y: p1.y, bulge: 1.0}
      ];
    }
    final p0 = transformPt2(-c, -r, slot.cx, slot.cy, cosA, sinA);
    final p1 = transformPt2(c, -r, slot.cx, slot.cy, cosA, sinA);
    final p2 = transformPt2(c, r, slot.cx, slot.cy, cosA, sinA);
    final p3 = transformPt2(-c, r, slot.cx, slot.cy, cosA, sinA);
    return [
      {x: p0.x, y: p0.y, bulge: 0.0},
      {x: p1.x, y: p1.y, bulge: 1.0},
      {x: p2.x, y: p2.y, bulge: 0.0},
      {x: p3.x, y: p3.y, bulge: 1.0}
    ];
  }

  public static function polygonVertices2D(poly:ResolvedPolygon2D):Array<{x:Float, y:Float}> {
    final pts:Array<{x:Float, y:Float}> = [];
    for (k in 0...poly.sides) {
      final theta = poly.angleRad + (2.0 * Math.PI * k) / poly.sides;
      pts.push({
        x: poly.cx + poly.circumradius * Math.cos(theta),
        y: poly.cy + poly.circumradius * Math.sin(theta)
      });
    }
    return pts;
  }

  public static function tessellateEllipse2D(ell:ResolvedEllipse2D, segs:Int = 64):Array<{x:Float, y:Float}> {
    final aspect = Math.max(ell.rx / ell.ry, ell.ry / ell.rx);
    final minAdaptive = Math.ceil(64.0 * Math.min(4.0, Math.sqrt(aspect)));
    final requested = if (segs < 8) 8 else if (segs > 512) 512 else segs;
    final target = Math.min(512, Math.max(requested, minAdaptive)).toInt();
    var n = ((target + 3) >> 2) * 4;
    if (n < 16) n = 16;
    final cosA = Math.cos(ell.angleRad);
    final sinA = Math.sin(ell.angleRad);
    final pts:Array<{x:Float, y:Float}> = [];
    for (k in 0...n) {
      final theta = (2.0 * Math.PI * k) / n;
      final lx = ell.rx * Math.cos(theta);
      final ly = ell.ry * Math.sin(theta);
      pts.push(transformPt2(lx, ly, ell.cx, ell.cy, cosA, sinA));
    }
    return pts;
  }

  public static function tessellateSlot2D(slot:ResolvedSlot2D, segs:Int = 64):Array<{x:Float, y:Float}> {
    final effectiveSegs = if (segs < 8) 8 else if (segs > 512) 512 else segs;
    final r = slot.width * 0.5;
    final cosA = Math.cos(slot.angleRad);
    final sinA = Math.sin(slot.angleRad);
    if (slot.isCircle || (slot.overallLength - slot.width) <= 1e-9) {
      var n = ((effectiveSegs + 3) >> 2) * 4;
      if (n < 8) n = 8;
      final pts:Array<{x:Float, y:Float}> = [];
      for (k in 0...n) {
        final ang = (2.0 * Math.PI * k) / n;
        pts.push(transformPt2(r * Math.cos(ang), r * Math.sin(ang), slot.cx, slot.cy, cosA, sinA));
      }
      return pts;
    }
    final c = (slot.overallLength - slot.width) * 0.5;
    var halfSegs = ((effectiveSegs + 3) >> 2) * 2;
    if (halfSegs < 4) halfSegs = 4;
    final pts:Array<{x:Float, y:Float}> = [];
    for (k in 0...(halfSegs + 1)) {
      final ang = -Math.PI * 0.5 + Math.PI * (k / halfSegs);
      pts.push(transformPt2(c + r * Math.cos(ang), r * Math.sin(ang), slot.cx, slot.cy, cosA, sinA));
    }
    for (k in 0...(halfSegs + 1)) {
      final ang = Math.PI * 0.5 + Math.PI * (k / halfSegs);
      pts.push(transformPt2(-c + r * Math.cos(ang), r * Math.sin(ang), slot.cx, slot.cy, cosA, sinA));
    }
    return pts;
  }

  public static function tessellateSketchPrimitive2D(prim:ResolvedSketchPrimitive2D,
      segs:Int = 64):Array<{
        x:Float,
        y:Float
      }> {
    final effectiveSegs = if (segs < 8) 8 else if (segs > 512) 512 else segs;
    return switch prim {
      case PrimRect(cx, cy, w, h, angleRad):
        final hx = w * 0.5;
        final hy = h * 0.5;
        final cosA = Math.cos(angleRad);
        final sinA = Math.sin(angleRad);
        [
          transformPt2(-hx, -hy, cx, cy, cosA, sinA),
          transformPt2(hx, -hy, cx, cy, cosA, sinA),
          transformPt2(hx, hy, cx, cy, cosA, sinA),
          transformPt2(-hx, hy, cx, cy, cosA, sinA)
        ];
      case PrimRoundedRect(cx, cy, w, h, r, angleRad):
        final hx = w * 0.5;
        final hy = h * 0.5;
        var qSegs = Math.round(effectiveSegs / 4.0);
        if (qSegs < 2) qSegs = 2;
        final cosA = Math.cos(angleRad);
        final sinA = Math.sin(angleRad);
        final corners = [
          {cx: hx - r, cy: -hy + r, a0: -Math.PI * 0.5},
          {cx: hx - r, cy: hy - r, a0: 0.0},
          {cx: -hx + r, cy: hy - r, a0: Math.PI * 0.5},
          {cx: -hx + r, cy: -hy + r, a0: Math.PI}
        ];
        final pts:Array<{x:Float, y:Float}> = [];
        for (corner in corners) {
          for (k in 0...(qSegs + 1)) {
            final ang = corner.a0 + (Math.PI * 0.5) * (k / qSegs);
            pts.push(transformPt2(corner.cx + r * Math.cos(ang), corner.cy + r * Math.sin(ang), cx, cy, cosA, sinA));
          }
        }
        pts;
      case PrimCircle(cx, cy, r):
        var n = ((effectiveSegs + 3) >> 2) * 4;
        if (n < 8) n = 8;
        final pts:Array<{x:Float, y:Float}> = [];
        for (k in 0...n) {
          final ang = (2.0 * Math.PI * k) / n;
          pts.push({x: cx + r * Math.cos(ang), y: cy + r * Math.sin(ang)});
        }
        pts;
      case PrimSlot(slot):
        tessellateSlot2D(slot, effectiveSegs);
      case PrimPolygon(poly):
        polygonVertices2D(poly);
      case PrimEllipse(ell):
        tessellateEllipse2D(ell, effectiveSegs);
    };
  }

  public static function primitiveEdgeIds(prim:ResolvedSketchPrimitive2D):Array<String> {
    return switch prim {
      case PrimRect(_, _, _, _, _):
        ["sketch:bottom", "sketch:right", "sketch:top", "sketch:left"];
      case PrimPolygon(poly):
        [for (k in 0...poly.sides) 'sketch:e$k'];
      default:
        [];
    };
  }

  public static function primitiveAnalyticArea(prim:ResolvedSketchPrimitive2D):Float {
    return switch prim {
      case PrimRect(_, _, w, h, _): w * h;
      case PrimRoundedRect(_, _, w, h, r, _): w * h - (4.0 - Math.PI) * r * r;
      case PrimCircle(_, _, r): Math.PI * r * r;
      case PrimSlot(slot):
        final r = slot.width * 0.5;
        final straight = Math.max(0.0, slot.overallLength - slot.width);
        Math.PI * r * r + straight * slot.width;
      case PrimPolygon(poly):
        0.5 * poly.sides * poly.circumradius * poly.circumradius * Math.sin((2.0 * Math.PI) / poly.sides);
      case PrimEllipse(ell):
        Math.PI * ell.rx * ell.ry;
    };
  }
}
