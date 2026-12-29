package materia.cad.ui;

import materia.cad.ir.FeatureGraphLowerer.LoweredPlane3D;
import materia.cad.ir.HxonSheetLowerer;
import materia.cad.ir.HxonSheetLowerer.LoweredSheetBend;
import materia.cad.parametric.DocumentHxon;
import materia.cad.sheetmetal.Sheet;
import materia.cad.sheetmetal.SheetEdgeFeature;
import materia.cad.sheetmetal.SheetHxon;
import materia.cad.sheetmetal.SheetJogFeature;
import materia.cad.sheetmetal.SheetMaterial;
import materia.cad.sheetmetal.SheetMaterialCatalog;
import materia.material.MaterialDef;
import materia.material.MaterialLibrary;
import materia.cad.sheetmetal.KFactorTable;
import materia.spatial.Degrees;
import materia.spatial.Millimetres;
import materia.spatial.Radians;

/** One bend of a sheet-metal part as the Inspector lists it: lengths in mm, `angleDeg` signed up (+) or down (-). */
typedef SheetBendRow = {
  final id:Int;
  final angleDeg:Float;
  final radiusMm:Float;
  final kFactor:Float;
  final bendAllowanceMm:Float;
  /** Null for a hem, whose sharp corner and so whose deduction is undefined past 179°. */
  final bendDeductionMm:Null<Float>;
  final deductionOverridden:Bool;
  /** Length of the bend line on the flat pattern. */
  final flatLengthMm:Float;
}

/** Unsaved form input; sheet-grade defaults or an explicit K factor produce typed stock. */
class SheetMetalAuthoring {
  public var materialId:String = "";
  public var thickness:String = "1";
  public var kFactor:String = "";
  public var grainDegrees:String = "0";
  public var radius:String = "1";
  public var length:String = "40";
  public var angleDegrees:String = "90";
  public function new() {}
  public static function number(value:String, label:String):Float {
    final text = value.trim();
    final cursor = std.text.TextCursor(text);
    if (cursor.peek() == "+".code || cursor.peek() == "-".code) cursor.advance();
    var digits = 0;
    while (isDigit(cursor.peek())) {
      cursor.advance();
      digits++;
    }
    if (cursor.skip(".".code)) {
      while (isDigit(cursor.peek())) {
        cursor.advance();
        digits++;
      }
    }
    if (digits == 0) throw label + " requires a finite number";
    if (cursor.peek() == "e".code || cursor.peek() == "E".code) {
      cursor.advance();
      if (cursor.peek() == "+".code || cursor.peek() == "-".code) cursor.advance();
      var exponentDigits = 0;
      while (isDigit(cursor.peek())) {
        cursor.advance();
        exponentDigits++;
      }
      if (exponentDigits == 0) throw label + " requires a finite number";
    }
    final result = Float.parse(text).unwrapOr(Math.NaN);
    if (!cursor.atEnd() || !Math.isFinite(result)) throw label + " requires a finite number";
    return result;
  }
  static function isDigit(code:Int):Bool return code >= 48 && code <= 57;
  public function flangeLength():Millimetres return Millimetres.of(number(length, "Flange length"));

  public function flangeAngle():Radians return Degrees.of(number(angleDegrees, "Bend angle")).toRadians();

  public function flangeRadius():Millimetres return Millimetres.of(number(radius, "Inner radius"));

  public function stock(?customMaterials:Array<MaterialDef>):SheetMaterial {
    if (materialId.trim() == "") throw "Choose a material identity";
    var definition = MaterialLibrary.get(materialId);
    if (definition == null && customMaterials
      != null) {
      for (candidate in customMaterials) {
        if (candidate.id == materialId) definition = candidate;
      }
    }
    final defaults = definition == null ? null : SheetMaterialCatalog.get(definition.id);
    if (definition != null && defaults != null) {
      final stock = SheetMaterial.fromDefinition(definition,
        number(thickness, "Thickness"),
        defaults.grain ? Degrees.of(number(grainDegrees, "Rolling direction")).toRadians().value : null);
      if (kFactor.trim() == "") return stock;
      return SheetMaterial(stock.id,
        stock.thickness,
        {
          kFactors: KFactorTable([0], [number(kFactor, "ANSI K factor")]),
          process: stock.process,
          mechanical: stock.mechanical,
          defaultRadiusRatio: stock.defaultRadiusRatio,
          minRadiusRatio: stock.minRadiusRatio,
          grainAngle: stock.grainAngle
        });
    }
    return SheetMaterial(materialId,
      number(thickness, "Thickness"),
      {
        kFactors: KFactorTable([0], [number(kFactor, "ANSI K factor")]),
        mechanical: definition?.mechanical
      });
  }

  /** The authored `bend_deduction` of every bend, in mm: its own feature's, else the sheet base's. */
  static function authoredDeductions(doc:DocumentHxon):Map<Int, Float> {
    final result = Map<Int, Float>();
    final fallback = doc.part.sheetBase.find(base -> base.bend_deduction != null)?.bend_deduction;
    function record(bendIds:std.collections.ReadonlyArray<Int>, own:Null<Millimetres>):Void {
      final deduction = own ?? fallback;
      if (deduction == null) return;
      for (bend in bendIds) result.set(bend, deduction.value);
    }
    for (flange in doc.part.sheetFlange) {
      final feature = doc.featureByBlockId(flange.header.id ?? "") as? SheetEdgeFeature;
      if (feature != null) record(feature.bendIds(), flange.bend_deduction);
    }
    for (jog in doc.part.sheetJog) {
      final feature = doc.featureByBlockId(jog.header.id ?? "") as? SheetJogFeature;
      if (feature != null) record(feature.bendIds, jog.bend_deduction);
    }
    return result;
  }

  static function loweredBends(sheet:Sheet, mm:Float, deductions:Map<Int, Float>):Array<LoweredSheetBend> {
    final thickness = sheet.thickness();
    return [
      for (bend in sheet.bends()) {
        id: bend.id,
        wallA: bend.wallA,
        edgeAId: bend.edgeA.identity,
        edgeAStart: {x: bend.edgeA.span.start.x * mm, y: bend.edgeA.span.start.y * mm},
        edgeAEnd: {x: bend.edgeA.span.end.x * mm, y: bend.edgeA.span.end.y * mm},
        wallB: bend.wallB,
        edgeBId: bend.edgeB.identity,
        edgeBStart: {x: bend.edgeB.span.start.x * mm, y: bend.edgeB.span.start.y * mm},
        edgeBEnd: {x: bend.edgeB.span.end.x * mm, y: bend.edgeB.span.end.y * mm},
        angleRad: bend.angle,
        innerRadius: bend.radius * mm,
        kFactor: sheet.material.kFactors?.at(bend.radius / thickness) ?? 0.44,
        bendDeduction: deductions.get(bend.id)
      }
    ];
  }

  /**
   * The bend table of a sheet-metal `.part.hxon`, computed by `HxonSheetLowerer.computeBendTable`. That table leaves
   * out bends past 179°, so hems are listed from the flat pattern, without a deduction.
   */
  public static function bendTable(doc:DocumentHxon):Array<SheetBendRow> {
    final sheet = SheetHxon.developedSheet(doc);
    final pattern = SheetHxon.flatPattern(doc);
    if (sheet == null || pattern == null) return [];
    final mm = doc.document.metresPerUnit * 1000.0;
    final bends = loweredBends(sheet, mm, authoredDeductions(doc));
    final entries = HxonSheetLowerer.computeBendTable({
      placement: LoweredPlane3D.planeXY(),
      materialId: sheet.material.id,
      thickness: sheet.thickness() * mm,
      explicitKFactor: null,
      baseBendRadius: null,
      explicitBendDeduction: null,
      walls: [],
      bends: bends,
      cuts: [],
      nextWallId: 1,
      nextBendId: 1
    });
    final rows:Array<SheetBendRow> = [];
    for (bend in bends) {
      final flat = pattern.bends().find(item -> item.id == bend.id);
      if (flat == null) continue;
      final entry = entries.find(item -> item.id == bend.id);
      rows.push({
        id: bend.id,
        angleDeg: Radians.of(bend.angleRad).toDegrees().value,
        radiusMm: bend.innerRadius,
        kFactor: bend.kFactor,
        bendAllowanceMm: entry != null ? entry.bendAllowance : flat.allowance * mm,
        bendDeductionMm: entry?.bendDeduction,
        deductionOverridden: entry?.deductionOverridden == true,
        flatLengthMm: flat.length() * mm
      });
    }
    return rows;
  }
}
