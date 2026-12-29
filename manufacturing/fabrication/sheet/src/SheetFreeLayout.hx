package materia.sheet;

import materia.material.MaterialDef;
import materia.sheet.SheetPolygon.SheetRemnant;
import materia.sheet.SheetPolygon.SheetShape;
import materia.sheet.SheetPolygon.SheetShapePlacement;
import std.text.StringBuilder;

/** Independent polygon validation for version-2 free-form layouts; no nesting heuristic is trusted here. */
class SheetFreeLayout {
  public static function placements(plan:SheetCutPlan):Array<SheetShapePlacement> {
    final placements = plan.freePlacements;
    if (plan.schemaVersion != 2 || placements == null) throw "Not a free-form layout";
    return placements;
  }
  public static function remnants(plan:SheetCutPlan):Array<SheetRemnant> {
    final remnants = plan.remnants;
    if (plan.schemaVersion != 2 || remnants == null) throw "Missing free-form remnants";
    return remnants;
  }
  public static function checkData(plan:SheetCutPlan):Void {
    if (plan.schemaVersion != 2 || plan.id == null || plan.id.trim() == ""
      || plan.revision < 1 || plan.layout != "freeform" || plan.lengthUnit != "mm" || plan.batchId == null
      || plan.batchId.trim() == "" || plan.sheetIndex == null || plan.sheetIndex < 0 || plan.nestGap == null
      || !Math.isFinite(plan.nestGap) || plan.nestGap < 0 || plan.freePlacements == null || plan.freePlacements.length
      == 0 || plan.freePlacements.length > 10000 || plan.remnants == null || plan.placements == null
      || plan.placements.length != 0 || plan.cuts == null || plan.cuts.length != 0 || plan.retainedRegionIds == null
      || plan.retainedRegionIds.length != 0) {
      throw "Invalid free-form sheet layout schema or mixed guillotine data";
    }
    for (p in placements(plan)) {
      if (p.id == null || p.id.length == 0
        || p.requirementId == null || !Math.isFinite(p.x) || !Math.isFinite(p.y) || !Math.isFinite(p.angle)
        || p.angle < 0 || p.angle >= 360) {
        throw "Invalid free-form placement identity or pose";
      }
      SheetPolygon.validate(p.loops);
    }
    for (r in remnants(plan)) {
      if (r.id == null
        || r.id.length == 0 || !Math.isFinite(r.x) || !Math.isFinite(r.y) || !Math.isFinite(r.width)
        || !Math.isFinite(r.height) || r.width <= 0 || r.height <= 0) {
        throw "Invalid free-form rectangular remnant";
      }
    }
  }
  static function xml(text:String):String return text.replace("&", "&amp;").replace("<", "&lt;").replace(">",
    "&gt;").replace('"', "&quot;");
  public static function csv(plan:SheetCutPlan):String {
    function quote(value:Any):String return '"' + '$value'.replace('"', '""') + '"';
    function row(values:Array<Any>):String return [for (v in values) quote(v)].join(",");
    function loopsJson(loops:SheetShape):String return std.json.Json
      .print(std.json.JsonValue.List([for (loop in loops)
      std.json.JsonValue.List([for (point in loop) std.json.JsonValue.Object(std.json.JsonObject
      .of([
        std.json.JsonField("x", std.json.JsonValue.Number(point.x)),
        std.json.JsonField("y", std.json.JsonValue.Number(point.y))
      ]))])]));
    final rows = ["record_type,id,requirement_id,x_mm,y_mm,angle_deg,material_area_mm2,polygon_loops_json"];
    for (p in placements(plan)) {
      rows.push(row([
        "part",
        p.id,
        p.requirementId,
        p.x,
        p.y,
        p.angle,
        SheetPolygon.materialArea(p.loops),
        loopsJson(p.loops)
      ]));
    }
    for (r in remnants(plan)) {
      rows.push(row([
        "remnant",
        r.id,
        "",
        r.x,
        r.y,
        0,
        r.width * r.height,
        loopsJson(SheetPolygon.rectangle(r.x, r.y, r.width, r.height))
      ]));
    }
    return rows.join("\n") + "\n";
  }
  public static function svg(plan:SheetCutPlan, width:Float, height:Float):String {
    final out = StringBuilder();
    out.append('<svg xmlns="http://www.w3.org/2000/svg" width="${width}mm" height="${height}mm" viewBox="0 0 $width $height"><title>${xml(plan.id)} · free-form planning layout</title>');
    out.append('<g transform="translate(0,$height) scale(1,-1)"><rect width="$width" height="$height" fill="#eee"/>');
    for (p in placements(plan)) {
      final path = StringBuilder();
      for (loop in p.loops) {
        path.append('M ${loop[0].x} ${loop[0].y}');
        for (i in 1...loop.length) path.append(' L ${loop[i].x} ${loop[i].y}');
        path.append(" Z ");
      }
      out.append('<path d="${path.toString()}" fill="#b9d8ec" fill-rule="evenodd" stroke="#234" stroke-width="0.2"><title>${xml(p.id)}</title></path>');
    }
    for (r in remnants(plan))
      out.append('<rect x="${r.x}" y="${r.y}" width="${r.width}" height="${r.height}" fill="#cce6c2" stroke="#463" stroke-width="0.2"/>');
    out.append("</g></svg>\n");
    return out.toString();
  }
  public static function validate(plan:SheetCutPlan,
      stock:SheetStockSpec,
      requirements:Array<SheetPartRequirement>,
      ?source:StockPiece,
      ?customMaterials:Array<MaterialDef>):SheetPlanValidation {
    final errors:Array<String> = [];
    var sourceAreaMm2 = 0.0;
    var partAreaMm2 = 0.0;
    var retainedAreaMm2 = 0.0;
    var discardedAreaMm2 = 0.0;
    var areaBalanceErrorMm2 = 0.0;
    try {
      checkData(plan);
      final placed = placements(plan);
      final remaining = remnants(plan);
      if (stock == null
        || requirements == null || !Math.isFinite(plan.kerf) || plan.kerf < 0 || !Math.isFinite(plan.edgeMargin)
        || plan.edgeMargin < 0) {
        throw "Missing free-form stock/requirements or invalid spacing";
      }
      if (plan.stockSpecId != stock.id || plan.stockSpecRevision != stock.revision || plan.stockSpecFingerprint
        != SheetPlanValidator.stockFingerprint(stock)) {
        throw "Free-form plan is stale: stock specification changed";
      }
      var known = false;
      try known = materia.material.MaterialLibrary.get(stock.materialId) != null catch (_:Exception) {
        // Not in built-in library; customMaterials are checked next before throwing.
      }
      if (customMaterials != null) {
        for (material in customMaterials) {
          if (material.id == stock.materialId) known = true;
        }
      }
      if (!known) throw "Unknown free-form stock material";
      final width = SheetPlanValidator.millimetres(source == null ? stock.width : source.width,
        source == null ? stock.lengthUnit : source.lengthUnit);
      final height = SheetPlanValidator.millimetres(source == null ? stock.height : source.height,
        source == null ? stock.lengthUnit : source.lengthUnit);
      final thickness = SheetPlanValidator.millimetres(source == null ? stock.thickness : source.thickness,
        source == null ? stock.lengthUnit : source.lengthUnit);
      if (width <= 0 || height <= 0 || thickness <= 0 || !Math.isFinite(width)
        || !Math.isFinite(height) || !Math.isFinite(thickness)) {
        throw "Invalid free-form source dimensions";
      }
      if (source != null && (source.stockSpecId != stock.id
        || source.materialId != stock.materialId)) {
        throw "Free-form source does not match stock";
      }
      sourceAreaMm2 = width * height;
      final byId = Map<String, SheetPartRequirement>();
      final refs = Map<String, Bool>();
      final seen = Map<String, Bool>();
      final counts = Map<String, Int>();
      for (req in requirements) {
        if (byId.exists(req.id)) throw "Duplicate free-form requirement";
        byId.set(req.id, req);
      }
      if (plan.requirements == null
        || plan.requirements.length != requirements.length) {
        throw "Free-form requirement snapshots do not match";
      }
      for (reference in plan.requirements) {
        final req = byId.get(reference.id);
        if (req == null || refs.exists(reference.id) || reference.revision != req.revision || reference.fingerprint
          != SheetPlanValidator.requirementFingerprint(req)) {
          throw "Free-form plan is stale: a requirement changed";
        }
        refs.set(reference.id, true);
      }
      for (p in placed) {
        final req = byId.get(p.requirementId);
        if (req == null || seen.exists(p.id)) throw "Unknown requirement or duplicate placement";
        seen.set(p.id, true);
        final scale = SheetPlanValidator.millimetres(1, req.lengthUnit);
        final nominal = req.thickness * scale;
        if (req.materialId != stock.materialId
          || thickness < nominal - req.thicknessToleranceMinus * scale - SheetPolygon.EPS || thickness > nominal
          + req.thicknessTolerancePlus * scale + SheetPolygon.EPS) {
          throw "Free-form part material/thickness mismatch";
        }
        if (req.shape == null) throw "Free-form part lacks its captured polygon outline";
        final angles:Array<Float> = req.allowedAngles ?? [for (a in req.allowedRotations)(a:Float)];
        if (!angles.contains(p.angle) || (req.directionConstraint == "width-aligned"
          && p.angle != 0)) {
          throw "Free-form part violates its allowed rotation/grain lock";
        }
        final original:SheetShape = [for (loop in req.shape) [for (v in loop) SheetPolygon.point(v.x * scale,
          v.y * scale)]];
        SheetPolygon.validate(original);
        final expected = SheetPolygon.transform(SheetPolygon.transform(original, p.angle, 0, 0), 0, p.x, p.y);
        if (expected.length != p.loops.length) throw "Placed outline differs from its requirement";
        for (i in 0...expected.length) {
          if (expected[i].length != p.loops[i].length) throw "Placed outline vertex count differs from its requirement";
          for (j in 0...expected[i].length) {
            if (Math.abs(expected[i][j].x - p.loops[i][j].x) > SheetPolygon.EPS
              || Math.abs(expected[i][j].y - p.loops[i][j].y)
              > SheetPolygon.EPS) {
              throw "Placed outline differs from its requirement pose";
            }
          }
        }
        final bounds = SheetPolygon.bounds(p.loops);
        if (bounds.minX < plan.edgeMargin - SheetPolygon.EPS || bounds.minY < plan.edgeMargin - SheetPolygon.EPS
          || bounds.maxX > width - plan.edgeMargin + SheetPolygon.EPS
          || bounds.maxY > height - plan.edgeMargin + SheetPolygon.EPS) {
          throw "Free-form edge margin violation";
        }
        final count = counts.exists(req.id) ? counts.get(req.id) : 0;
        counts.set(req.id, count + 1);
        if (count + 1 > req.quantity) throw "Free-form sheet overproduces a requirement";
        partAreaMm2 += SheetPolygon.materialArea(p.loops);
      }
      final gap = plan.nestGap;
      if (gap == null) throw "Missing nest gap";
      final spacing = plan.kerf + gap;
      for (i in 0...placed.length) {
        for (j in i + 1...placed.length) {
          if (!SheetPolygon.separated(placed[i].loops,
            placed[j].loops,
            spacing)) {
            throw "Free-form parts overlap or violate tool/gap spacing";
          }
        }
      }
      for (i in 0...remaining.length) {
        final r = remaining[i];
        if (seen.exists(r.id)) throw "Duplicate remnant identity";
        seen.set(r.id, true);
        if (r.x < 0 || r.y < 0 || r.x + r.width > width + SheetPolygon.EPS
          || r.y + r.height > height + SheetPolygon.EPS) {
          throw "Remnant lies outside source";
        }
        final shape = SheetPolygon.rectangle(r.x, r.y, r.width, r.height);
        for (p in placed) {
          if (!SheetPolygon.separated(shape,
            p.loops, spacing)) {
            throw "Remnant intersects a part or its cutting allowance";
          }
        }
        for (j in 0...i) {
          final b = remaining[j];
          if (r.x < b.x + b.width - SheetPolygon.EPS && b.x < r.x + r.width - SheetPolygon.EPS && r.y
            < b.y + b.height - SheetPolygon.EPS && b.y < r.y + r.height - SheetPolygon.EPS) {
            throw "Remnants overlap";
          }
        }
        retainedAreaMm2 += r.width * r.height;
      }
      // Layout geometry cannot assign kerf vs unretained waste until a cutting sequence exists.
      discardedAreaMm2 = sourceAreaMm2 - partAreaMm2 - retainedAreaMm2;
      if (discardedAreaMm2 < -Math.max(1e-6,
        sourceAreaMm2 * 1e-9)) {
        throw "Free-form area accounting exceeds its sheet";
      }
      discardedAreaMm2 = Math.max(0, discardedAreaMm2);
      areaBalanceErrorMm2 = sourceAreaMm2
        - partAreaMm2 - retainedAreaMm2 - discardedAreaMm2;
    } catch (error:Exception) errors.push('$error');
    return {
      valid: errors.length == 0,
      messages: errors,
      regions: [],
      cutLines: [],
      kerfLossAreaMm2: 0,
      marginWasteAreaMm2: 0,
      discardedAreaMm2: discardedAreaMm2,
      retainedAreaMm2: retainedAreaMm2,
      partAreaMm2: partAreaMm2,
      sourceAreaMm2: sourceAreaMm2,
      areaBalanceErrorMm2: areaBalanceErrorMm2
    };
  }
}
