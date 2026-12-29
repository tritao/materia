package materia.cad.ui;

import materia.cad.modeling.Vector;
import materia.cad.parametric.DocumentHxon;
import materia.cad.parametric.DocumentHxonSchema.HxonPartSheetCorner;
import materia.cad.ui.PartFeatureDraft.PartDraftFields;
import std.collections.ReadonlyArray;
import std.json.Json;

/** Where two bend seams of one parent wall meet, in mm. `inward` points into the parent wall. */
typedef SheetCornerFrame = {
  final cornerMm:Vector;
  final wallNormal:Vector;
  final seam:Vector;
  final inward:Vector;
}

/** What one `block "sheetCorner"` relief authors; `relief` is the schema token, `sizeMm` its diameter or width. */
typedef SheetCornerReliefSpec = {
  final relief:String;
  final sizeMm:Float;
}

/** Corner frame, sheet thickness and creation defaults for a `SheetCornerReliefDraft`. */
typedef SheetCornerReliefDraftOptions = {
  final frame:SheetCornerFrame;
  final thicknessMm:Float;
  final sourceId:String;
  ?create:(SheetCornerReliefSpec) -> Result<String, String>,
  ?reliefKind:String,
  ?radiusMm:Float
}

/**
 * Interactive live draft for the relief of a `.part.hxon` `block "sheetCorner"`: `reliefKind` (`"circular"` |
 * `"rectangular"` | `"obround"`) and `radius`, half the authored `relief_size` (a rectangular relief's half width).
 */
class SheetCornerReliefDraft implements std.Observable implements materia.cad.ui.PartFeatureDraft.PartFeatureInput {
  public static final KINDS:ReadonlyArray<String> = ["circular", "rectangular", "obround"];

  public final kind:String = "sheetCorner";
  public final sourceId:String;
  public final frame:SheetCornerFrame;
  public final thicknessMm:Float;
  public var reliefKind:String;
  public var radiusText:String;
  public final reliefKindEditable:Bool;
  public final radiusEditable:Bool;
  final originalReliefKind:String;
  final originalRadiusText:String;
  final create:Null<(SheetCornerReliefSpec) -> Result<String, String>>;

  public function new(session:HxonDocumentSession, public final id:String, options:SheetCornerReliefDraftOptions) {
    final doc = session.partDocument ?? throw Exception("Missing part");
    create = options.create;
    frame = options.frame;
    thicknessMm = options.thicknessMm;
    sourceId = options.sourceId;
    if (create != null) {
      reliefKind = options.reliefKind ?? "circular";
      radiusText = PartDraftFields.lengthText(options.radiusMm ?? 2.0);
      reliefKindEditable = true;
      radiusEditable = true;
    } else {
      final block = doc.blockById(id);
      final data = findHxonCorner(doc, id);
      if (block == null || data == null) throw Exception("Assign a persistent ID to the sheet corner first");
      reliefKind = switch data.relief {
        case "square" | "rectangular": "rectangular";
        case "obround": "obround";
        default: "circular";
      };
      radiusText = PartDraftFields.lengthText(data.relief_size.value * 0.5);
      reliefKindEditable = PartDraftFields.isLiteral(block, "relief");
      radiusEditable = PartDraftFields.isLiteral(block, "relief_size");
    }
    originalReliefKind = reliefKind;
    originalRadiusText = radiusText;
  }

  /** `square` is the spelling the exact kernel cuts straight-sided; it rounds every other one. */
  static function reliefToken(value:String):String return value == "rectangular" ? "square" : value;

  public function setInput(radiusText:String, ?reliefKind:String):Void {
    this.radiusText = radiusText;
    if (reliefKind != null) this.reliefKind = reliefKind;
  }

  public function radiusMm(unit:String = "mm"):Float return PartDraftFields.lengthMm(radiusText, unit) ?? 2.0;

  public function widthMm(unit:String = "mm"):Float return radiusMm(unit) * 2.0;

  public function candidate(doc:DocumentHxon):Result<String, String> {
    final refused = PartDraftFields.refusal(reliefKindEditable, reliefKind != originalReliefKind, "relief")
      ?? PartDraftFields.refusal(radiusEditable, radiusText != originalRadiusText, "relief_size");
    if (refused != null) return Err(refused);
    if (!KINDS.contains(reliefKind)) return Err('Corner relief must be "circular", "rectangular" or "obround"');
    final radius = PartDraftFields.lengthMm(radiusText, doc.part.length_unit);
    if (radius == null || radius <= 0.0) return Err("Enter a positive relief radius");
    final size = (radius * 2.0).roundTo(6);
    final insert = create;
    if (insert != null) return insert({relief: reliefToken(reliefKind), sizeMm: size});
    var next = doc.hxon;
    if (reliefKind != originalReliefKind) {
      next = try next.setField(id, "relief", Json.print(Text(reliefToken(reliefKind))));
    }
    if (radiusText != originalRadiusText) next = try next.setField(id, "relief_size", size + "mm");
    return Ok(next.source);
  }

  static function findHxonCorner(doc:DocumentHxon, id:String):Null<HxonPartSheetCorner> {
    for (item in doc.part.sheetCorner) {
      if (item.header.id == id) return item;
    }
    for (body in doc.part.body) {
      for (item in body.sheetCorner) {
        if (item.header.id == id) return item;
      }
    }
    return null;
  }
}
