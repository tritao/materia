package materia.cad.ui;

import materia.cad.parametric.DocumentHxon;
import materia.cad.parametric.DocumentHxonSchema.HxonPartSheetHem;
import materia.cad.ui.HxonPartSheetAuthoring.SheetEdgeFrame;
import materia.cad.ui.PartFeatureDraft.PartDraftFields;
import std.collections.ReadonlyArray;
import std.json.Json;

/** What one `block "sheetHem"` authors; `gapMm` is null for a closed hem, which has none. */
typedef SheetHemDraftSpec = {
  final style:String;
  final lengthMm:Float;
  final gapMm:Null<Float>;
  final flip:Bool;
}

/** Edge frame, sheet thickness and creation defaults for a `SheetHemDraft`. */
typedef SheetHemDraftOptions = {
  final frame:SheetEdgeFrame;
  final thicknessMm:Float;
  ?create:(SheetHemDraftSpec) -> Result<String, String>,
  ?style:String,
  ?lengthMm:Float,
  ?gapMm:Float
}

/**
 * Interactive live draft for a `.part.hxon` `block "sheetHem"` feature: `style` (`"closed"` | `"open"` |
 * `"teardrop"`), return `length`, `gap` and `flip`.
 */
class SheetHemDraft implements std.Observable implements materia.cad.ui.PartFeatureDraft.PartFeatureInput {
  public static final STYLES:ReadonlyArray<String> = ["closed", "open", "teardrop"];

  public final kind:String = "sheetHem";
  public final frame:SheetEdgeFrame;
  public final thicknessMm:Float;
  public private(set) var style:String;
  public var lengthText:String;
  public var gapText:String;
  public var flip:Bool;
  public final styleEditable:Bool;
  public final lengthEditable:Bool;
  public final gapEditable:Bool;
  public final flipEditable:Bool;
  /** The authored `side` is B, which `flip` reverses. */
  final sideB:Bool;
  final styleField:String;
  final originalStyle:String;
  final originalLengthText:String;
  final originalGapText:String;
  final originalFlip:Bool;
  final create:Null<(SheetHemDraftSpec) -> Result<String, String>>;

  public function new(session:HxonDocumentSession, public final id:String, options:SheetHemDraftOptions) {
    final doc = session.partDocument ?? throw Exception("Missing part");
    create = options.create;
    frame = options.frame;
    thicknessMm = options.thicknessMm;
    if (create != null) {
      styleField = "style";
      sideB = false;
      style = options.style ?? "closed";
      lengthText = PartDraftFields.lengthText(options.lengthMm ?? 8.0);
      gapText = PartDraftFields.lengthText(options.gapMm ?? 0.0);
      flip = false;
      styleEditable = true;
      lengthEditable = true;
      gapEditable = true;
      flipEditable = true;
    } else {
      final block = doc.blockById(id);
      final data = findHxonHem(doc, id);
      if (block == null || data == null) throw Exception("Assign a persistent ID to the sheet hem first");
      // `style` overrides the older `type` spelling, so keep whichever one the file uses.
      styleField = block.field("style") == null && block.field("type") != null ? "type" : "style";
      sideB = data.side == "B";
      style = data.style ?? data.type;
      lengthText = PartDraftFields.lengthText(data.length.value);
      gapText = PartDraftFields.lengthText(data.gap.value);
      flip = data.flip == true;
      styleEditable = PartDraftFields.isLiteral(block, styleField);
      lengthEditable = PartDraftFields.isLiteral(block, "length");
      gapEditable = PartDraftFields.isLiteral(block, "gap");
      flipEditable = PartDraftFields.isLiteral(block, "flip");
    }
    originalStyle = style;
    originalLengthText = lengthText;
    originalGapText = gapText;
    originalFlip = flip;
  }

  /** Choose the hem style. An open or teardrop hem that has no gap yet starts at one sheet thickness. */
  public function setStyle(value:String):Bool {
    if (!STYLES.contains(value)) return false;
    style = value;
    if (value != "closed" && gapMm() <= 0.0) gapText = PartDraftFields.lengthText(thicknessMm);
    return true;
  }

  public function setInput(lengthText:String, flip:Bool):Void {
    this.lengthText = lengthText;
    this.flip = flip;
  }

  public function flipDirection():Void flip = !flip;

  public function lengthMm(unit:String = "mm"):Float return PartDraftFields.lengthMm(lengthText, unit) ?? 8.0;

  public function gapMm(unit:String = "mm"):Float return PartDraftFields.lengthMm(gapText, unit) ?? 0.0;

  /** +1 when the return folds over the wall-normal side of the sheet, -1 when it folds under. */
  public function direction():Float return sideB == flip ? 1.0 : -1.0;

  public function candidate(doc:DocumentHxon):Result<String, String> {
    final unit = doc.part.length_unit;
    final refused = PartDraftFields.refusal(styleEditable, style != originalStyle, styleField)
      ?? PartDraftFields.refusal(lengthEditable, lengthText != originalLengthText, "length")
      ?? PartDraftFields.refusal(gapEditable, gapText != originalGapText, "gap")
      ?? PartDraftFields.refusal(flipEditable, flip != originalFlip, "flip");
    if (refused != null) return Err(refused);
    final length = PartDraftFields.lengthMm(lengthText, unit);
    if (length == null || length <= 0.0) return Err("Enter a positive hem length");
    final gap = PartDraftFields.lengthMm(gapText, unit);
    if (gap == null || gap < 0.0) return Err("Enter a hem gap of zero or more");
    if (style == "open" && gap <= 0.0) return Err("An open hem needs a positive gap");
    final insert = create;
    if (insert != null) {
      return insert({
        style: style,
        lengthMm: length,
        gapMm: style == "closed" ? null : gap,
        flip: flip
      });
    }
    var next = doc.hxon;
    if (style != originalStyle) next = try next.setField(id, styleField, Json.print(Text(style)));
    if (lengthText != originalLengthText) next = try next.setField(id, "length", length + "mm");
    if (gapText != originalGapText) next = try next.setField(id, "gap", gap + "mm");
    if (flip != originalFlip) next = try next.setField(id, "flip", '$flip');
    return Ok(next.source);
  }

  static function findHxonHem(doc:DocumentHxon, id:String):Null<HxonPartSheetHem> {
    for (item in doc.part.sheetHem) {
      if (item.header.id == id) return item;
    }
    for (body in doc.part.body) {
      for (item in body.sheetHem) {
        if (item.header.id == id) return item;
      }
    }
    return null;
  }
}
