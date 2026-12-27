package materia.tooling.casting;

import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.casting.CastingSection.CastingSectionBand;
import materia.tooling.panel.PanelAssemblyPlan.PanelAssemblyRecord;
import materia.tooling.panel.PanelStockSpec;

/** Board choices and cutter dimensions are recipe inputs, never planner defaults.
 * Lengths are mm. A zero taper is the ordinary straight router cutter.
 */
typedef FormerCutter = {
  var id:String;
  var tipDiameterMm:Float;
  var taperDegrees:Float;
  var fluteLengthMm:Float;
  var stickOutMm:Float;
}

typedef FormerPocketScrew = {
  var diameterMm:Float;
  var lengthMm:Float;
  var jigAngleDegrees:Float;
  var edgeDistanceMm:Float;
  var maximumPitchMm:Float;
}

typedef FormerRecipe = {
  var pocketScrew:FormerPocketScrew;
  var stocks:Array<PanelStockSpec>;
  var cutters:Array<FormerCutter>;
  /** Sacrificial radial stock for the rough contour; never a tolerance budget. */
  var finishingStockMm:Float;
  var toleranceMm:Float;
}

enum FormerBuild {
  Solid(stock:PanelStockSpec, facingDepthMm:Float, cutter:FormerCutter);
  PanelBox(stock:PanelStockSpec, panels:PanelAssemblyRecord, body:FormerBoxExtent);
  Unsupported(reason:String);
}

typedef FormerBoxExtent = {
  var pose:AssemblyFrame;
  var widthMm:Float;
  var depthMm:Float;
  var heightMm:Float;
}

typedef FormerSheetAttachment = {
  var id:String;
  var stock:PanelStockSpec;
  var region:materia.casting.CastingRegion;
  var pose:AssemblyFrame;
}

/** The envelope is the existing cavity-shaping former. Construction describes
 * its board material separately, including the open interior of a panel box.
 */
typedef FormerConstructionPlan = {
  var stockToMold:AssemblyFrame;
  var widthMm:Float;
  var depthMm:Float;
  var heightMm:Float;
  var build:FormerBuild;
  var attachments:Array<FormerSheetAttachment>;
  var airRegions:Array<materia.casting.CastingRegion>;
  var sealingRegions:Array<materia.casting.CastingRegion>;
}

/** Native section extraction supplies these neutral records. CamKit owns
 * compensation and consumes exactly these same line/arc contours.
 */
typedef FormerMachiningPlan = {
  var id:String;
  var stockToMold:AssemblyFrame;
  var widthMm:Float;
  var depthMm:Float;
  var heightMm:Float;
  var stock:PanelStockSpec;
  var bands:Array<CastingSectionBand>;
  var draftDegrees:Float;
  var cutter:FormerCutter;
  var roughingCutter:FormerCutter;
  var finishingStockMm:Float;
  var toleranceMm:Float;
}

class FormerConstruction {
  public static function recipeSnapshot(raw:std.json.JsonValue):FormerRecipe {
    final obj = materia.casting.CastingRecordCodec.requireObject(raw, "former recipe");
    materia.casting.CastingRecordCodec.jsonFields(obj,
      ["stocks", "cutters", "finishingStockMm", "toleranceMm", "pocketScrew"]);
    final stocks = [for (row in materia.casting.CastingRecordCodec.jsonArray(obj,
      "stocks")) materia.tooling.ToolingCodec.stockSnapshot(row)];
    final cutters:Array<FormerCutter> = [];
    final ids:Map<String, Bool> = [];
    for (rowValue in materia.casting.CastingRecordCodec.jsonArray(obj, "cutters")) {
      final row = materia.casting.CastingRecordCodec.requireObject(rowValue, "former cutter");
      materia.casting.CastingRecordCodec.jsonFields(row,
        ["id", "tipDiameterMm", "taperDegrees", "fluteLengthMm", "stickOutMm"]);
      final tool:FormerCutter = {
        id: materia.casting.CastingRecordCodec.jsonString(row, "id"),
        tipDiameterMm: materia.casting.CastingRecordCodec.jsonNumber(row, "tipDiameterMm"),
        taperDegrees: materia.casting.CastingRecordCodec.jsonNumber(row, "taperDegrees"),
        fluteLengthMm: materia.casting.CastingRecordCodec.jsonNumber(row, "fluteLengthMm"),
        stickOutMm: materia.casting.CastingRecordCodec.jsonNumber(row, "stickOutMm")
      };
      materia.casting.CastingFeatureCodec.identifier(tool.id);
      if (ids.exists(tool.id) || tool.tipDiameterMm <= 0 || tool.taperDegrees < 0 || tool.taperDegrees >= 90
        || tool.fluteLengthMm <= 0 || tool.stickOutMm < tool.fluteLengthMm) {
        throw "Invalid former cutter: " + tool.id;
      }
      if (cutters.any(existing -> Math.abs(existing.taperDegrees - tool.taperDegrees)
        < 1e-7)) {
        throw "Ambiguous former cutter for draft " + tool.taperDegrees;
      }
      ids.set(tool.id, true);
      cutters.push(tool);
    }
    if (stocks.length == 0
      || stocks.length > 16 || cutters.length == 0 || cutters.length > 32) {
      throw "Invalid former stock/cutter count";
    }
    stocks.sort((a, b) -> std.Comparison.compare(materia.tooling.ToolingCodec.canonical(a),
      materia.tooling.ToolingCodec.canonical(b)));
    for (index in 1...stocks.length) {
      if (materia.tooling.ToolingCodec.canonical(stocks[index - 1])
        == materia.tooling.ToolingCodec.canonical(stocks[index])) {
        throw "Duplicate former stock";
      }
    }
    cutters.sort((a, b) -> std.Comparison.compare(a.id, b.id));
    final allowance = materia.casting.CastingRecordCodec.jsonNumber(obj, "finishingStockMm");
    final tolerance = materia.casting.CastingRecordCodec.jsonNumber(obj, "toleranceMm");
    if (allowance < 0 || tolerance <= 0) throw "Invalid former finishing stock/tolerance";
    final rawScrew = materia.casting.CastingRecordCodec.requireFieldObject(obj, "pocketScrew", "former pocket screw");
    materia.casting.CastingRecordCodec.jsonFields(rawScrew,
      ["diameterMm", "lengthMm", "jigAngleDegrees", "edgeDistanceMm", "maximumPitchMm"]);
    final screw:FormerPocketScrew = {
      diameterMm: materia.casting.CastingRecordCodec.jsonNumber(rawScrew, "diameterMm"),
      lengthMm: materia.casting.CastingRecordCodec.jsonNumber(rawScrew, "lengthMm"),
      jigAngleDegrees: materia.casting.CastingRecordCodec.jsonNumber(rawScrew, "jigAngleDegrees"),
      edgeDistanceMm: materia.casting.CastingRecordCodec.jsonNumber(rawScrew, "edgeDistanceMm"),
      maximumPitchMm: materia.casting.CastingRecordCodec.jsonNumber(rawScrew, "maximumPitchMm")
    };
    if (screw.diameterMm <= 0 || screw.lengthMm <= screw.diameterMm
      || screw.jigAngleDegrees <= 0 || screw.jigAngleDegrees >= 45 || screw.edgeDistanceMm < 2 * screw.diameterMm
      || screw.maximumPitchMm < 2 * screw.edgeDistanceMm) {
      throw "Invalid former pocket screw/jig choice";
    }
    return {stocks: stocks, cutters: cutters, finishingStockMm: allowance, toleranceMm: tolerance, pocketScrew: screw};
  }

  public static function buildRecord(value:FormerBuild):std.json.JsonValue return switch value {
    case Solid(stock, facingDepth, cutter):
      materia.project.CanonicalJson.toJsonValue({
        kind: "solid-board", stock: stock, facingDepthMm: facingDepth, cutter: cutter
      });
    case PanelBox(stock, panels, body):
      materia.project.CanonicalJson.toJsonValue({
        kind: "panel-box", stock: stock, panels: panels, body: body
      });
    case Unsupported(reason):
      materia.project.CanonicalJson.toJsonValue({kind: "unsupported", reason: reason});
  };

  /** Smallest sufficient declared sheet, independent of declaration order.
   * Returning null selects the panel-box construction, never a laminated block.
   */
  public static function solidStock(stocks:Array<PanelStockSpec>,
      heightMm:Float, widthMm:Float, depthMm:Float):Null<PanelStockSpec> {
    if (!Math.isFinite(heightMm) || heightMm <= 0) throw "Invalid former height";
    final suitable = stocks.filter(stock -> stock.measuredThickness >= heightMm - 1e-7
      && ((stock.allowedRotations.contains(0) && widthMm <= stock.width && depthMm <= stock.height)
      || (stock.allowedRotations.contains(90) && depthMm <= stock.width && widthMm <= stock.height)));
    suitable.sort((a, b) -> a.measuredThickness == b.measuredThickness
      ? std.Comparison.compare(materia.tooling.ToolingCodec.canonical(a),
      materia.tooling.ToolingCodec.canonical(b)) : std.Comparison.compare(a.measuredThickness,
      b.measuredThickness));
    return suitable.length == 0 ? null : suitable[0];
  }

  public static function cutter(recipe:FormerRecipe, draftDegrees:Float, _id:String):Null<FormerCutter> {
    final matching = recipe.cutters.filter(tool -> Math.abs(tool.taperDegrees - draftDegrees) < 1e-7);
    return matching.length == 0 ? null : matching[0];
  }
}
