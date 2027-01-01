package materia.cad.ui;

import materia.cad.parametric.DocumentHxon;
import materia.cad.parametric.DocumentHxonSchema.HxonPartSheetJog;
import materia.cad.ui.HxonPartSheetAuthoring.SheetEdgeFrame;
import materia.cad.ui.PartFeatureDraft.PartDraftFields;
import std.json.Json;

/** What one `block "sheetJog"` authors. */
typedef SheetJogDraftSpec = {
  final offsetMm:Float;
  final heightMm:Float;
  final angleDeg:Float;
  final radiusMm:Float;
  final bendDeductionMm:Null<Float>;
  final flipped:Bool;
}

/** Edge frame, sheet thickness and creation defaults for a `SheetJogDraft`. */
typedef SheetJogDraftOptions = {
  final frame:SheetEdgeFrame;
  final thicknessMm:Float;
  ?create:(SheetJogDraftSpec) -> Result<String, String>,
  ?offsetMm:Float,
  ?heightMm:Float,
  ?angleDeg:Float,
  ?radiusMm:Float
}

/**
 * Interactive live draft for a `.part.hxon` `block "sheetJog"` feature: step `offset`, return `height`, bend `angle`
 * and `radius`, an optional `bend_deduction`, and the sheet `side` the step rises on.
 */
class SheetJogDraft implements std.Observable implements materia.cad.ui.PartFeatureDraft.PartFeatureInput {
  public final kind:String = "sheetJog";
  public final frame:SheetEdgeFrame;
  public final thicknessMm:Float;
  public var offsetText:String;
  public var heightText:String;
  public var angleText:String;
  public var radiusText:String;
  /** Blank when the bends take their allowance from the K-factor. */
  public var bendDeductionText:String;
  /** The step rises on side B of the sheet. */
  public var flipped:Bool;
  public final offsetEditable:Bool;
  public final heightEditable:Bool;
  public final angleEditable:Bool;
  public final radiusEditable:Bool;
  public final bendDeductionEditable:Bool;
  public final sideEditable:Bool;
  final heightField:String;
  final radiusField:String;
  final originalOffsetText:String;
  final originalHeightText:String;
  final originalAngleText:String;
  final originalRadiusText:String;
  final originalBendDeductionText:String;
  final originalFlipped:Bool;
  final create:Null<(SheetJogDraftSpec) -> Result<String, String>>;

  public function new(session:HxonDocumentSession, public final id:String, options:SheetJogDraftOptions) {
    final doc = session.partDocument ?? throw Exception("Missing part");
    create = options.create;
    frame = options.frame;
    thicknessMm = options.thicknessMm;
    if (create != null) {
      heightField = "height";
      radiusField = "radius";
      offsetText = PartDraftFields.lengthText(options.offsetMm ?? 10.0);
      heightText = PartDraftFields.lengthText(options.heightMm ?? 15.0);
      angleText = PartDraftFields.angleText(options.angleDeg ?? 90.0);
      radiusText = PartDraftFields.lengthText(options.radiusMm ?? 2.0);
      bendDeductionText = "";
      flipped = false;
      offsetEditable = true;
      heightEditable = true;
      angleEditable = true;
      radiusEditable = true;
      bendDeductionEditable = true;
      sideEditable = true;
    } else {
      final block = doc.blockById(id);
      final data = findHxonJog(doc, id);
      if (block == null || data == null) throw Exception("Assign a persistent ID to the sheet jog first");
      heightField = block.field("height") == null && block.field("length") != null ? "length" : "height";
      radiusField = block.field("radius") == null && block.field("bend_radius") != null ? "bend_radius" : "radius";
      final height = data.height ?? data.length;
      offsetText = PartDraftFields.lengthText(data.offset.value);
      heightText = PartDraftFields.lengthText(height == null ? 0.0 : height.value);
      angleText = PartDraftFields.angleText(data.angle.value * 180.0 / Math.PI);
      final radius = data.radius ?? data.bend_radius;
      radiusText = PartDraftFields.lengthText(radius != null ? radius.value : options.radiusMm ?? 2.0);
      final deduction = data.bend_deduction;
      bendDeductionText = deduction == null ? "" : PartDraftFields.lengthText(deduction.value);
      flipped = data.side == "B";
      offsetEditable = PartDraftFields.isLiteral(block, "offset");
      heightEditable = PartDraftFields.isLiteral(block, heightField);
      angleEditable = PartDraftFields.isLiteral(block, "angle");
      radiusEditable = PartDraftFields.isLiteral(block, radiusField);
      bendDeductionEditable = PartDraftFields.isLiteral(block, "bend_deduction");
      sideEditable = PartDraftFields.isLiteral(block, "side");
    }
    originalOffsetText = offsetText;
    originalHeightText = heightText;
    originalAngleText = angleText;
    originalRadiusText = radiusText;
    originalBendDeductionText = bendDeductionText;
    originalFlipped = flipped;
  }

  public function flipDirection():Void flipped = !flipped;

  public function offsetMm(unit:String = "mm"):Float return PartDraftFields.lengthMm(offsetText, unit) ?? 10.0;

  public function heightMm(unit:String = "mm"):Float return PartDraftFields.lengthMm(heightText, unit) ?? 15.0;

  public function angleDeg():Float return PartDraftFields.angleDeg(angleText) ?? 90.0;

  public function radiusMm(unit:String = "mm"):Float return PartDraftFields.lengthMm(radiusText, unit) ?? 2.0;

  /** The smallest step whose two bends still leave the 0.1 mm riser the kernel needs between them. */
  public function minimumOffsetMm(unit:String = "mm"):Float {
    final angle = angleDeg() * Math.PI / 180.0;
    return 2.0 * (radiusMm(unit) + thicknessMm * 0.5) * (1.0 - Math.cos(angle)) + 0.2 * Math.sin(angle);
  }

  public function candidate(doc:DocumentHxon):Result<String, String> {
    final unit = doc.part.length_unit;
    final refused = PartDraftFields.refusal(offsetEditable, offsetText != originalOffsetText, "offset")
      ?? PartDraftFields.refusal(heightEditable, heightText != originalHeightText, heightField)
      ?? PartDraftFields.refusal(angleEditable, angleText != originalAngleText, "angle")
      ?? PartDraftFields.refusal(radiusEditable, radiusText != originalRadiusText, radiusField)
      ?? PartDraftFields.refusal(bendDeductionEditable, bendDeductionText != originalBendDeductionText,
      "bend_deduction")
      ?? PartDraftFields.refusal(sideEditable, flipped != originalFlipped, "side");
    if (refused != null) return Err(refused);
    final offset = PartDraftFields.lengthMm(offsetText, unit);
    if (offset == null || offset <= 0.0) return Err("Enter a positive jog offset");
    final height = PartDraftFields.lengthMm(heightText, unit);
    if (height == null || height <= 0.0) return Err("Enter a positive jog height");
    final angle = PartDraftFields.angleDeg(angleText);
    if (angle == null || angle < 1.0 || angle > 90.0 + 1e-6) return Err("Jog angle must be between 1° and 90°");
    final radius = PartDraftFields.lengthMm(radiusText, unit);
    if (radius == null || radius <= 0.0) return Err("Enter a positive bend radius");
    final blankDeduction = bendDeductionText.trim() == "";
    final deduction = blankDeduction ? null : PartDraftFields.lengthMm(bendDeductionText, unit);
    if (!blankDeduction && (deduction == null || deduction < 0.0)) {
      return Err("Enter a bend deduction of zero or more, or leave it blank");
    }
    final insert = create;
    if (insert != null) {
      return insert({
        offsetMm: offset,
        heightMm: height,
        angleDeg: angle.roundTo(4),
        radiusMm: radius,
        bendDeductionMm: deduction,
        flipped: flipped
      });
    }
    var next = doc.hxon;
    if (offsetText != originalOffsetText) next = try next.setField(id, "offset", offset + "mm");
    if (heightText != originalHeightText) next = try next.setField(id, heightField, height + "mm");
    if (angleText != originalAngleText) next = try next.setField(id, "angle", angle.roundTo(4) + "deg");
    if (radiusText != originalRadiusText) next = try next.setField(id, radiusField, radius + "mm");
    if (bendDeductionText != originalBendDeductionText) {
      if (deduction != null) next = try next.setField(id, "bend_deduction", deduction + "mm");
      else if (originalBendDeductionText != "") next = try next.removeField(id, "bend_deduction");
    }
    if (flipped != originalFlipped) next = try next.setField(id, "side", Json.print(Text(flipped ? "B" : "A")));
    return Ok(next.source);
  }

  static function findHxonJog(doc:DocumentHxon, id:String):Null<HxonPartSheetJog> {
    for (item in doc.part.sheetJog) {
      if (item.header.id == id) return item;
    }
    for (body in doc.part.body) {
      for (item in body.sheetJog) {
        if (item.header.id == id) return item;
      }
    }
    return null;
  }
}
