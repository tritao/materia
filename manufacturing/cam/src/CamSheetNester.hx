package materia.cam;

import materia.cam.CamSheetNfp.CamNestVariant;
import materia.cam.CamSheetNfp.CamNestPlaced;
import materia.cam.CamSheetNfp.CamNfpStats;
import materia.sheet.SheetCutPlan;
import materia.sheet.SheetPartRequirement;
import materia.sheet.SheetPlanValidator;
import materia.sheet.SheetPolygon;
import materia.sheet.SheetProjectCodec;
import materia.sheet.SheetProjectRecord;
import materia.sheet.SheetStockSpec;
import materia.sheet.SheetPolygon.SheetShape;
import materia.sheet.SheetPolygon.SheetRemnant;

struct CamNestStock {
  public final stock:SheetStockSpec;
  public final quantity:Int;
}
typedef CamNestOptions = {
  toolDiameter:Float,
  gap:Float,
  edgeMargin:Float,
  @:optional var seed:Int;
  @:optional var rotationStepDegrees:Float;
  @:optional var minimumRemnantSide:Float;
  @:optional var batchId:String;
}
typedef CamNestResult = {
  plans:Array<SheetCutPlan>,
  requirements:Array<SheetPartRequirement>,
  utilisation:Float,
  elapsedSeconds:Float,
  engine:String,
  guillotineSheets:Null<Int>,
  stats:CamNfpStats,
  seed:Int
}
private typedef Slot = {stock:SheetStockSpec, index:Int, width:Float, height:Float, placed:Array<CamNestPlaced>};
private typedef Instance = {
  id:String,
  requirement:SheetPartRequirement,
  area:Float,
  variants:Array<CamNestVariant>,
  tie:Int
};
private struct FreeRect {
  public final x:Float;
  public final y:Float;
  public final width:Float;
  public final height:Float;
}

/** Deterministic bottom-left no-fit nesting over material polygons, including holes and concavity. Dimensions are mm. */
class CamSheetNester {
  static function hash(text:String, seed:Int):Int {
    var h = seed;
    for (code in text.codePoints()) h = (h * 31 + code) | 0;
    return h;
  }
  static function compatible(req:SheetPartRequirement, stock:SheetStockSpec):Bool {
    final thickness = SheetPlanValidator.millimetres(stock.thickness, stock.lengthUnit);
    return req.materialId == stock.materialId && thickness >= req.thickness - req.thicknessToleranceMinus - 1e-7
      && thickness <= req.thickness + req.thicknessTolerancePlus + 1e-7;
  }
  static function slots(stocks:Array<CamNestStock>):Array<Slot> {
    final result:Array<Slot> = [];
    for (item in stocks) {
      if (item.quantity < 1 || item.quantity > 100 || result.length + item.quantity
        > 1000) {
        throw "Nesting stock quantity must be 1..100, with at most 1000 source sheets";
      }
      for (_ in 0...item.quantity) {
        final w = SheetPlanValidator.millimetres(item.stock.width,
          item.stock.lengthUnit);
        final h = SheetPlanValidator.millimetres(item.stock.height,
          item.stock.lengthUnit);
        if (w <= 0 || h <= 0 || w > 10000 || h > 10000) throw "Invalid nesting sheet dimensions";
        result.push({
          stock: item.stock,
          index: result.length,
          width: Math.floor(w / SheetPolygon.QUANTUM) * SheetPolygon.QUANTUM,
          height: Math.floor(h / SheetPolygon.QUANTUM) * SheetPolygon.QUANTUM,
          placed: []
        });
      }
    }
    return result;
  }
  static function capture(req:SheetPartRequirement, step:Float):SheetPartRequirement {
    final scale = SheetPlanValidator.millimetres(1, req.lengthUnit);
    var shape:SheetShape = req.shape == null ? SheetPolygon.rectangle(0,
      0,
      req.blankWidth * scale,
      req.blankHeight * scale) : [for (loop in req.shape) [for (p in loop) SheetPolygon.point(p.x * scale,
      p.y * scale)]];
    shape = SheetPolygon.normalized(shape);
    var angles:Array<Float> = req.allowedAngles?.copy() ?? [for (i in 0...Math.ceil(360 / step)) i * step];
    if (req.directionConstraint == "width-aligned") angles = [for (a in angles) if (a == 0) a];
    if (angles.length == 0) throw 'Nesting grain lock conflicts with rotations for ${req.id}';
    return {
      id: req.id,
      revision: req.revision,
      partId: req.partId,
      partRevision: req.partRevision,
      quantity: req.quantity,
      materialId: req.materialId,
      lengthUnit: "mm",
      thickness: req.thickness * scale,
      thicknessToleranceMinus: req.thicknessToleranceMinus * scale,
      thicknessTolerancePlus: req.thicknessTolerancePlus * scale,
      blankWidth: req.blankWidth * scale,
      blankHeight: req.blankHeight * scale,
      widthToleranceMinus: req.widthToleranceMinus * scale,
      widthTolerancePlus: req.widthTolerancePlus * scale,
      heightToleranceMinus: req.heightToleranceMinus * scale,
      heightTolerancePlus: req.heightTolerancePlus * scale,
      allowedRotations: req.allowedRotations.copy(),
      directionConstraint: req.directionConstraint,
      shape: shape,
      allowedAngles: angles
    };
  }
  static function pack(instances:Array<Instance>,
      stock:Array<CamNestStock>,
      margin:Float,
      spacing:Float,
      stats:CamNfpStats):Null<Array<Slot>> {
    final sheets = slots(stock);
    for (item in instances) {
      var assigned = false;
      for (sheet in sheets) {
        if (!compatible(item.requirement, sheet.stock)) continue;
        var best:Null<CamNestPlaced> = null;
        for (variant in item.variants) {
          for (p in CamSheetNfp.candidates(sheet.placed, variant, sheet.width, sheet.height, margin, spacing, stats)) {
            final shape = SheetPolygon.transform(variant.shape, 0, p.x, p.y);
            var valid = true;
            for (other in sheet.placed) {
              if (!SheetPolygon.separated(shape, other.shape, spacing)) {
                valid = false;
                break;
              }
            }
            if (!valid) continue;
            final candidate = CamSheetNfp.place(item.id, item.requirement.id, variant, p);
            if (best == null || candidate.y < best.y - SheetPolygon.EPS
              || (Math.abs(candidate.y - best.y) < SheetPolygon.EPS && candidate.x < best.x - SheetPolygon.EPS)
              || (Math.abs(candidate.y - best.y) < SheetPolygon.EPS && Math.abs(candidate.x - best.x) < SheetPolygon.EPS
              && variant.angle < best.variant.angle)) {
              best = candidate;
            }
            break;
          }
        }
        if (best != null) {
          sheet.placed.push(best);
          assigned = true;
          break;
        }
      }
      if (!assigned) return null;
    }
    return sheets;
  }
  static function rectangle(shape:SheetShape):Bool {
    if (shape.length != 1 || shape[0].length != 4) return false;
    final loop = shape[0];
    for (i in 0...4) {
      final a = loop[i];
      final b = loop[(i + 1) % 4];
      if (a.x != b.x && a.y != b.y) return false;
    }
    return true;
  }
  /** A real guillotine partition is a competing candidate, so rectangular inputs cannot regress against it. */
  static function guillotine(instances:Array<Instance>,
      stock:Array<CamNestStock>, margin:Float, spacing:Float):Null<Array<Slot>> {
    for (item in instances) {
      final shape = item.requirement.shape;
      if (shape == null || !rectangle(shape)) return null;
    }
    spacing = Math.ceil(spacing / SheetPolygon.QUANTUM) * SheetPolygon.QUANTUM;
    final sheets = slots(stock);
    final free:Array<Array<FreeRect>> = [for (s in sheets) [FreeRect(x: margin,
      y: margin,
      width: s.width - 2 * margin + spacing,
      height: s.height - 2 * margin + spacing)]];
    for (item in instances) {
      var found = false;
      for (index in 0...sheets.length) {
        final sheet = sheets[index];
        if (!compatible(item.requirement, sheet.stock)) continue;
        var selected = -1;
        var variant:Null<CamNestVariant> = null;
        var waste = Math.POSITIVE_INFINITY;
        for (i in 0...free[index].length) {
          for (v in item.variants) {
            if (v.angle % 90 != 0) continue;
            final b = SheetPolygon.bounds(v.shape);
            final w = b.maxX - b.minX + spacing;
            final h = b.maxY - b.minY + spacing;
            final f = free[index][i];
            if (w <= f.width + SheetPolygon.EPS
              && h <= f.height + SheetPolygon.EPS && f.width * f.height - w * h < waste) {
              selected = i;
              variant = v;
              waste = f.width * f.height - w * h;
            }
          }
        }
        if (selected < 0 || variant == null) continue;
        final f = free[index].splice(selected,
          1)[0];
        final b = SheetPolygon.bounds(variant.shape);
        final w = b.maxX - b.minX + spacing;
        final h = b.maxY - b.minY + spacing;
        sheet.placed.push(CamSheetNfp.place(item.id,
          item.requirement.id,
          variant,
          SheetPolygon.point(f.x - b.minX, f.y - b.minY)));
        if (f.width - w > f.height - h) {
          if (f.width - w > SheetPolygon.EPS) free[index].push(f with {x: f.x + w, width: f.width - w});
          if (f.height - h > SheetPolygon.EPS) {
            free[index].push(FreeRect(x: f.x, y: f.y + h, width: w,
              height: f.height - h));
          }
        } else {
          if (f.width - w > SheetPolygon.EPS) {
            free[index].push(FreeRect(x: f.x + w, y: f.y, width: f.width - w,
              height: h));
          }
          if (f.height - h > SheetPolygon.EPS) free[index].push(f with {y: f.y + h, height: f.height - h});
        }
        found = true;
        break;
      }
      if (!found) return null;
    }
    return sheets;
  }
  static function sourceArea(sheets:Array<Slot>):Float {
    var area = 0.0;
    for (s in sheets) {
      if (s.placed.length > 0) area += s.width * s.height;
    }
    return area;
  }
  static function remnantRects(sheet:Slot, spacing:Float, minimum:Float):Array<SheetRemnant> {
    var xs = [0.0, sheet.width];
    var ys = [0.0, sheet.height];
    for (part in sheet.placed) {
      for (loop in part.shape) {
        for (p in loop) {
          for (x in [p.x - spacing, p.x + spacing]) {
            if (x > 0 && x < sheet.width) xs.push(SheetPolygon.snap(x));
          }
          for (y in [p.y - spacing, p.y + spacing]) {
            if (y > 0 && y < sheet.height) ys.push(SheetPolygon.snap(y));
          }
        }
      }
    }
    function axis(values:Array<Float>):Array<Float> {
      values.sort((a, b) -> std.Comparison.compare(a, b));
      final unique:Array<Float> = [];
      for (v in values) {
        if (unique.length == 0 || v != unique[unique.length - 1]) unique.push(v);
      }
      if (unique.length <= 64) return unique;
      return [for (i in 0...64) unique[((unique.length - 1) * i / 63).toInt()]];
    }
    xs = axis(xs);
    ys = axis(ys);
    final rectangles:Array<SheetRemnant> = [];
    for (row in 0...ys.length - 1) {
      final runs:Array<SheetRemnant> = [];
      for (column in 0...xs.length - 1) {
        final x = xs[column];
        final y = ys[row];
        final w = xs[column + 1] - x;
        final h = ys[row + 1] - y;
        if (w < 0.0005 || h < 0.0005) continue;
        final shape = SheetPolygon.rectangle(x, y, w, h);
        var valid = true;
        for (p in sheet.placed) {
          if (!SheetPolygon.separated(shape, p.shape, spacing)) {
            valid = false;
            break;
          }
        }
        if (!valid) continue;
        if (runs.length > 0 && Math.abs(runs[runs.length - 1].x + runs[runs.length - 1].width - x)
          < SheetPolygon.EPS) {
          final prev = runs[runs.length - 1];
          runs[runs.length - 1] = {id: prev.id, x: prev.x, y: prev.y, width: prev.width + w, height: prev.height};
        } else {
          runs.push({id: "", x: x, y: y, width: w, height: h});
        }
      }
      for (run in runs) {
        var extended = false;
        for (idx in 0...rectangles.length) {
          final r = rectangles[idx];
          if (Math.abs(r.x - run.x) < SheetPolygon.EPS
            && Math.abs(r.width - run.width) < SheetPolygon.EPS
            && Math.abs(r.y + r.height - run.y) < SheetPolygon.EPS) {
            rectangles[idx] = {id: r.id, x: r.x, y: r.y, width: r.width, height: r.height + run.height};
            extended = true;
            break;
          }
        }
        if (!extended) rectangles.push(run);
      }
    }
    final retained = [for (r in rectangles) if (r.width >= minimum && r.height >= minimum) r];
    return [for (i in 0...retained.length) {
      id: 'remnant-${sheet.index}-${i+1}',
      x: retained[i].x,
      y: retained[i].y,
      width: retained[i].width,
      height: retained[i].height
    }];
  }
  public static function nest(requirements:Array<SheetPartRequirement>,
      stock:Array<CamNestStock>,
      options:CamNestOptions):CamNestResult {
    final started = std.time.Clock.unixTime();
    if (requirements == null || requirements.length == 0 || stock == null || stock.length == 0 || options == null
      || !Math.isFinite(options.toolDiameter) || options.toolDiameter <= 0 || !Math.isFinite(options.gap) || options.gap
      < 0 || !Math.isFinite(options.edgeMargin) || options.edgeMargin < 0) {
      throw "Invalid sheet nesting inputs";
    }
    final step:Float = options.rotationStepDegrees ?? 90.0;
    final seed = options.seed ?? 1;
    if (!Math.isFinite(step) || step < 1
      || step > 360) {
      throw "Rotation step must be 1..360 degrees; explicit angle lists may contain arbitrary angles";
    }
    final captured = [for (req in requirements) capture(req, step)];
    final empty = SheetProjectCodec.empty();
    final record:SheetProjectRecord = {
      schemaVersion: empty.schemaVersion,
      stockSpecs: [for (s in stock) s.stock],
      requirements: captured,
      plans: empty.plans,
      stockPieces: empty.stockPieces,
      executions: empty.executions
    };
    SheetProjectCodec.validate(record);
    var instanceCount = 0;
    for (req in captured) {
      if (req.quantity > 1000 - instanceCount) throw "Sheet nesting is limited to 1000 instances per batch";
      instanceCount += req.quantity;
    }
    final stats = CamNfpStats();
    final instances:Array<Instance> = [];
    for (req in captured) {
      final shape = req.shape;
      final angles = req.allowedAngles;
      if (shape == null || angles == null) throw 'Sheet requirement "${req.id}" is missing shape or angles';
      final base = CamSheetNfp.decompose(shape, stats);
      final variants:Array<CamNestVariant> = [];
      for (angle in angles) {
        variants.push({
          angle: angle,
          shape: SheetPolygon.transform(shape, angle, 0, 0),
          pieces: [for (piece in base) SheetPolygon.transform([piece], angle, 0, 0)[0]]
        });
      }
      for (i in 0...req.quantity) {
        final id = '${req.id}-${i+1}';
        instances.push({
          id: id,
          requirement: req,
          area: SheetPolygon.materialArea(shape),
          variants: variants,
          tie: hash(id, seed)
        });
      }
    }
    instances.sort((a,
      b) -> if (a.area != b.area)(if (a.area > b.area) -1 else 1) else if (a.tie != b.tie)(if (a.tie < b.tie) -1 else 1)
      else std.Comparison.compare(a.id,
      b.id));
    final margin = Math.ceil(options.edgeMargin / SheetPolygon.QUANTUM) * SheetPolygon.QUANTUM;
    final spacing = options.toolDiameter + options.gap;
    final baseline = guillotine(instances, stock, margin, spacing);
    var sheets = pack(instances,
      stock,
      margin,
      spacing,
      stats);
    var engine = "no-fit";
    if (baseline != null && (sheets == null || sourceArea(baseline) < sourceArea(sheets) - SheetPolygon.EPS)) {
      sheets = baseline;
      engine = "guillotine-candidate";
    }
    if (sheets
      == null) {
      throw "No complete layout found with the requested sheets, rotations and deterministic search order";
    }
    final plans:Array<SheetCutPlan> = [];
    var total = 0.0;
    final minimum:Float = options.minimumRemnantSide ?? 100.0;
    if (!Math.isFinite(minimum) || minimum <= 0) throw "Minimum remnant side must be positive";
    final batch = options.batchId ?? 'nest-$seed';
    for (sheet in sheets) {
      if (sheet.placed.length > 0) {
        final plan:SheetCutPlan = {
          schemaVersion: 2,
          id: '$batch-sheet-${sheet.index+1}',
          revision: 1,
          stockSpecId: sheet.stock.id,
          stockSpecRevision: sheet.stock.revision,
          stockSpecFingerprint: SheetPlanValidator.stockFingerprint(sheet.stock),
          lengthUnit: "mm",
          kerf: options.toolDiameter,
          edgeMargin: options.edgeMargin,
          requirements: SheetPlanValidator.captureRequirements(captured),
          placements: [],
          cuts: [],
          retainedRegionIds: [],
          layout: "freeform",
          batchId: batch,
          sheetIndex: sheet.index,
          nestGap: options.gap,
          freePlacements: [for (p in sheet.placed) {
            id: p.id, requirementId: p.requirementId, x: p.x, y: p.y, angle: p.variant.angle, loops: p.shape
          }],
          remnants: remnantRects(sheet, spacing, minimum)
        };
        final checked = SheetPlanValidator.validate(plan, sheet.stock, captured);
        if (!checked.valid) throw 'Nesting independent validation failed: ${checked.messages.join("; ")}';
        total += checked.partAreaMm2;
        plans.push(plan);
      }
    }
    var baselineCount:Null<Int> = null;
    if (baseline != null) {
      var count = 0;
      for (s in baseline) {
        if (s.placed.length > 0) count++;
      }
      baselineCount = count;
    }
    final result:CamNestResult = {
      plans: plans,
      requirements: captured,
      utilisation: total / sourceArea(sheets),
      elapsedSeconds: std.time.Clock.unixTime() - started,
      engine: engine,
      guillotineSheets: baselineCount,
      stats: stats,
      seed: seed
    };
    validateBatch(result, [for (s in stock) s.stock]);
    return result;
  }
  public static function validateBatch(result:CamNestResult, stock:Array<SheetStockSpec>):Void {
    final counts = Map<String, Int>();
    final ids = Map<String, Bool>();
    var batch:Null<String> = null;
    for (plan in result.plans) {
      if (ids.exists(plan.id) || (batch != null && plan.batchId != batch))
        throw "Mixed or duplicate nesting batch plans";
      ids.set(plan.id, true);
      batch = plan.batchId;
      var found:Null<SheetStockSpec> = null;
      for (s in stock) {
        if (s.id == plan.stockSpecId) found = s;
      }
      if (found == null) throw 'Missing stock specification "${plan.stockSpecId}"';
      final checked = SheetPlanValidator.validate(plan, found, result.requirements);
      if (!checked.valid) throw checked.messages.join("; ");
      final freePlacements = plan.freePlacements;
      if (freePlacements == null) throw 'Missing free placements on plan "${plan.id}"';
      for (p in freePlacements) {
        if (ids.exists(p.id)) throw "Duplicate nesting batch placement";
        ids.set(p.id, true);
        final count = counts.get(p.requirementId) ?? 0;
        counts.set(p.requirementId, count + 1);
      }
    }
    for (req in result.requirements) {
      if (!counts.exists(req.id)
        || counts.get(req.id) != req.quantity) {
        throw "Nesting batch does not meet its exact quantities";
      }
    }
  }
}
