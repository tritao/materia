package cadkit.ui;

import cadkit.sheetmetal.SheetMaterial;
import materialkit.MaterialDef;
import materialkit.MaterialLibrary;
import materialkit.sheetmetal.KFactorTable;
import spatialkit.Degrees;
import spatialkit.Millimetres;
import spatialkit.Radians;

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
    if (definition != null && definition.sheet != null) {
      final defaults = definition.sheet;
      if (defaults == null) throw "Missing sheet defaults";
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
}
