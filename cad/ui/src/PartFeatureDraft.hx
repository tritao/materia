package materia.cad.ui;

import materia.cad.parametric.DocumentHxon;
import materia.cad.parametric.ParameterKind;
import materia.cad.sketch.edit.DimensionInput;
import std.document.Block;

interface PartFeatureInput {
  public final id:String;
  public final kind:String;
  public function candidate(doc:DocumentHxon):Result<String, String>;
}

/** One unpublished operation. Only a successfully regenerated snapshot can be committed. */
class PartFeatureDraft implements std.Observable {
  public var solid:Null<PartSolidDraft> {
    get return input as? PartSolidDraft;
  }
  public var length:Null<PartLengthDraft> {
    get return input as? PartLengthDraft;
  }
  public var hole:Null<PartHoleDraft> {
    get return input as? PartHoleDraft;
  }
  public var split:Null<PartSplitDraft> {
    get return input as? PartSplitDraft;
  }
  public var thread:Null<PartThreadDraft> {
    get return input as? PartThreadDraft;
  }
  public var sheetFlange:Null<SheetFlangeDraft> {
    get return input as? SheetFlangeDraft;
  }
  public var mirror:Null<PartMirrorDraft> {
    get return input as? PartMirrorDraft;
  }
  public var rib:Null<PartRibDraft> {
    get return input as? PartRibDraft;
  }
  public var sheetJog:Null<SheetJogDraft> {
    get return input as? SheetJogDraft;
  }
  public var sheetHem:Null<SheetHemDraft> {
    get return input as? SheetHemDraft;
  }
  public var sheetCorner:Null<SheetCornerReliefDraft> {
    get return input as? SheetCornerReliefDraft;
  }
  public var pushPull:Null<PartPushPullDraft> {
    get return input as? PartPushPullDraft;
  }
  public var emboss:Null<PartEmbossDraft> {
    get return input as? PartEmbossDraft;
  }
  public var faceOffset:Null<PartFaceOffsetDraft> {
    get return input as? PartFaceOffsetDraft;
  }
  public var brep:Null<PartBrepEditDraft> {
    get return input as? PartBrepEditDraft;
  }
  public var replacement:Null<PartReferenceDraft> {
    get return input as? PartReferenceDraft;
  }
  /** The feature the draft writes now. Push/pull and lettering can switch, such as between a pad and a pocket. */
  public var featureId:String {
    get return pushPull?.targetId ?? emboss?.targetId ?? input.id;
  }
  public var validSource:Null<String>;
  public private(set) var pending:Bool = false;
  @:unobservable var deadline:Float = 0;

  public function new(public final input:PartFeatureInput, ?source:String) {
    validSource = source;
  }

  public function queue(now:Float):Void {
    validSource = null;
    deadline = now + 0.25;
    pending = true;
  }

  public function ready(now:Float):Bool return pending && now >= deadline;

  public function candidate(doc:DocumentHxon):Result<String, String> {
    pending = false;
    validSource = null;
    return input.candidate(doc);
  }
}

/** Dimension text shared by the direct-modeling drafts: canonical `mm` / `deg` parsing and literal-field checks. */
class PartDraftFields {
  public static function lengthText(mm:Float):String return mm.roundTo(3) + " mm";

  /** `value` with exactly `digits` decimals. */
  public static function fixed(value:Float, digits:Int):String {
    var scale = 1;
    for (_ in 0...digits) scale *= 10;
    final scaled = Math.fround(Math.abs(value) * scale);
    if (!Math.isFinite(scaled) || scaled > 2.0e9) return '$value';
    final units = scaled.toInt();
    final whole = Math.floor(scaled / scale);
    var decimals = '${units - whole * scale}';
    while (decimals.byteLength() < digits) decimals = "0" + decimals;
    return (value < 0.0 && units > 0 ? "-" : "") + whole + (digits > 0 ? "." + decimals : "");
  }

  /** A signed distance for a status line, such as `+12.5 mm` or `-10.0 mm`. */
  public static function signedText(mm:Float):String {
    final shown = mm.roundTo(3);
    var digits = 1;
    while (digits < 3 && Math.abs(shown.roundTo(digits) - shown) > 1e-9) digits++;
    return (shown > 0.0 ? "+" : "") + fixed(shown, digits) + " mm";
  }

  public static function angleText(degrees:Float):String return degrees.roundTo(3) + " deg";

  /** Whether `name` is absent or a literal, so that replacing it drops no authored formula or reference. */
  public static function isLiteral(block:Block, name:String):Bool {
    final field = block.field(name);
    return field == null || switch field.expression {
      case Decimal(_, _) | Text(_) | Boolean(_) | Negative(Decimal(_, _)): true;
      default: false;
    };
  }

  /** A typed length in mm, or null when it is not one finite length. */
  public static function lengthMm(text:String, unit:String = "mm"):Null<Float> {
    final parsed = DimensionInput.parse(text, ParameterKind.Length, unit);
    return parsed.ok && parsed.name == null && Math.isFinite(parsed.canonical) ? parsed.canonical : null;
  }

  /** A typed angle in degrees, or null when it is not one finite angle. */
  public static function angleDeg(text:String):Null<Float> {
    final parsed = DimensionInput.parse(text, ParameterKind.Angle, "mm");
    return parsed.ok && parsed.name == null && Math.isFinite(parsed.canonical)
      ? parsed.canonical * 180.0 / Math.PI : null;
  }

  /** Why a changed field cannot be written, or null when it can. */
  public static function refusal(editable:Bool, changed:Bool, name:String):Null<String>
    return changed && !editable ? 'Edit the driving $name expression in HXON' : null;
}
