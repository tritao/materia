package materia.cad.ui;

import app.core.ui.DraftInput;
import app.core.ui.DraftInput.VcbCommand;
import haxeon.ui.core.UiKey;

/**
 * Evenly spaced instances of one copy gesture. `count` includes the source; `step` and `total` are signed, in the
 * gesture's own unit (mm or degrees).
 */
struct CopyArray {
  public final count:Int;
  public final step:Float;
  public final total:Float;
  /** Whether `total` was divided (`/N`) rather than `step` repeated (`*N`). */
  public final divided:Bool;

  /** `*N` repeats `measure`, `/N` divides it over the N - 1 gaps, and anything else is one copy at `measure`. */
  public static function of(command:Null<VcbCommand>, measure:Float):CopyArray return switch command {
    case VcbRepeat(count): CopyArray(count, measure, measure * (count - 1), false);
    case VcbDivide(count): CopyArray(count, measure / (count - 1), measure, true);
    case VcbValue(_, _) | null: CopyArray(2, measure, measure, false);
  };

  public static function isCount(command:Null<VcbCommand>):Bool
    return command != null && (command.match(VcbRepeat(_)) || command.match(VcbDivide(_)));
}

/**
 * Key-by-key VCB typing for viewport drags. Drag tools receive keys without modifiers, so a press of Shift itself is
 * remembered until the next key, which is what lets the main-row `Shift+8` type `*`.
 */
class VcbKeys {
  /** The snap step a viewport reports while Shift is held. */
  static inline final SHIFT_STEP_M:Float = 0.001;

  var shift:Bool = false;

  public function new() {}

  /** Whether `key` types `*` as `Shift+8`. Consumes a remembered Shift. */
  public function typesStar(key:UiKey):Bool {
    if (key == UiKey.LeftShift || key == UiKey.RightShift) {
      shift = true;
      return false;
    }
    final held = shift;
    shift = false;
    return held && key == UiKey.Value8;
  }

  /** `text` after `key`, or null when the key is not part of a VCB entry. */
  public function type(text:String, key:UiKey):Null<String> return DraftInput.vcbKey(text, key, typesStar(key));

  /** A snap step other than Shift's own means that Shift has been released. */
  public function snapped(stepMetres:Float):Void {
    if (Math.abs(stepMetres - SHIFT_STEP_M) > 1e-9) shift = false;
  }
}

/** Exact fields of the pattern block a part copy gesture authors. */
enum PartCopyPattern {
  LinearCopies(count:Int, spacingMm:Float, direction:Array<Float>);
  CircularCopies(count:Int, radiusMm:Float, startDeg:Float, spanDeg:Float);
}

/**
 * Turns a part copy gesture and its VCB entry into a `linearPattern` / `circularPattern` block. The kernel centres a
 * linear pattern on its source and ends an arc on its last instance, but closes a full turn on the first.
 */
class PartMoveCopyDraft {
  static inline final EPSILON:Float = 1e-6;

  /** Copies `distanceMm` along `direction`; a negative distance reverses the direction, since spacing is positive. */
  public static function linear(command:Null<VcbCommand>, distanceMm:Float,
      direction:Array<Float>):Result<PartCopyPattern, String> {
    if (!Math.isFinite(distanceMm) || Math.abs(distanceMm) < EPSILON) return Err("Drag or type a copy distance first");
    final copies = CopyArray.of(command, distanceMm);
    final sign = copies.step < 0.0 ? -1.0 : 1.0;
    return Ok(LinearCopies(copies.count, exact(Math.abs(copies.step)),
      [for (v in direction) v == 0.0 ? 0.0 : v * sign]));
  }

  /** Copies turned by `angleDeg` about the pattern axis, `radiusMm` from it. */
  public static function circular(command:Null<VcbCommand>, angleDeg:Float, radiusMm:Float,
      startDeg:Float = 0.0):Result<PartCopyPattern, String> {
    if (!Math.isFinite(angleDeg) || Math.abs(angleDeg) < EPSILON) return Err("Drag or type a copy angle first");
    if (!Math.isFinite(radiusMm) || radiusMm < EPSILON) return Err("A circular pattern needs a radius");
    final copies = CopyArray.of(command, angleDeg);
    final span = Math.abs(copies.total);
    if (span > 360.0 + EPSILON) return Err("The copies would pass a full turn");
    // A repeat landing exactly on the source is a closed ring with one instance fewer.
    final closed = !copies.divided && Math.abs(span - 360.0) <= EPSILON;
    final count = closed ? copies.count - 1 : copies.count;
    if (count < 2) return Err("A full turn puts the copy on its source");
    return Ok(CircularCopies(count, exact(radiusMm), exact(startDeg), exact(copies.total)));
  }

  /** The block kind `pattern` is authored as. */
  public static function blockKind(pattern:PartCopyPattern):String return switch pattern {
    case LinearCopies(_, _, _): "linearPattern";
    case CircularCopies(_, _, _, _): "circularPattern";
  };

  /** Offsets of a linear pattern's instances from its source, as the kernel places them. */
  public static function linearOffsets(count:Int, spacingMm:Float):Array<Float>
    return [for (index in 0...count)(index - (count - 1) * 0.5) * spacingMm];

  /** Short live text for a copy of `measure`, such as `Copy 40 mm`, `5 × 40 mm` or `5 over 200 mm`. */
  public static function readout(command:Null<VcbCommand>, measure:Float, unit:String):String {
    final copies = CopyArray.of(command, measure);
    final amount = '${measure.roundTo(3)} $unit';
    if (!CopyArray.isCount(command)) return "Copy " + amount;
    return copies.divided ? '${copies.count} over $amount' : '${copies.count} × $amount';
  }

  /** Fill an open pattern draft. Fields that already hold the value keep their authored text. */
  public static function applyTo(draft:PartSolidDraft, pattern:PartCopyPattern):Result<Bool, String> {
    if (draft.kind != blockKind(pattern)) return Err("Open a matching pattern first");
    switch pattern {
      case LinearCopies(count, spacing, direction):
        _ = try setDirection(draft, direction);
        _ = try setDimension(draft, "count", '$count');
        _ = try setDimension(draft, "spacing", '$spacing mm');
      case CircularCopies(count, radius, start, span):
        _ = try setChoice(draft, "orient", "true");
        _ = try setDimension(draft, "count", '$count');
        _ = try setDimension(draft, "radius", '$radius mm');
        _ = try setDimension(draft, "start", '$start deg');
        _ = try setDimension(draft, "span", '$span deg');
    }
    return Ok(true);
  }

  /** Open a new pattern of the focused solid with `pattern`'s fields, previewed and ready to apply as one edit. */
  public static function open(part:HxonPartProject, pattern:PartCopyPattern):Result<Bool, String> {
    if (!part.beginSolid(blockKind(pattern))) return Err("Choose a solid with a persistent ID to copy");
    final draft = part.featureDraft?.solid;
    if (draft == null) return Err("The pattern did not open");
    _ = try applyTo(draft, pattern);
    return part.previewFeature() ? Ok(true) : Err(part.sketchMessage);
  }

  static function setDimension(draft:PartSolidDraft, key:String, text:String):Result<Bool, String> {
    final field = draft.dimensions.find(item -> item.key == key);
    if (field == null) return Err('The pattern has no $key');
    if (sameNumber(field.text, text)) return Ok(false);
    if (!field.editable) return Err('Edit the driving $key expression in HXON');
    field.text = text;
    return Ok(true);
  }

  static function setChoice(draft:PartSolidDraft, key:String, value:String):Result<Bool, String> {
    final choice = draft.choices.find(item -> item.key == key);
    if (choice == null) return Err('The pattern has no $key');
    if (choice.value == value) return Ok(false);
    if (!choice.editable) return Err('Edit the driving $key expression in HXON');
    choice.value = value;
    return Ok(true);
  }

  static function setDirection(draft:PartSolidDraft, direction:Array<Float>):Result<Bool, String> {
    final choice = draft.choices.find(item -> item.key == "direction");
    if (choice == null) return Err("The pattern has no direction");
    if (sameVector(choice.value, direction)) return Ok(false);
    final known = choice.options.find(option -> sameVector(option.value, direction));
    if (known != null) return setChoice(draft, "direction", known.value);
    final value = '[${direction.join(", ")}]';
    choice.options.push({value: value, label: "Custom " + value});
    return setChoice(draft, "direction", value);
  }

  /** The vector a `[x, y, z]` choice stores, or null when it is not one. */
  public static function vector(text:String):Null<Array<Float>> {
    final values:Array<Float> = [];
    for (item in text.replace("[", "").replace("]", "").split(",")) {
      switch Float.parse(item.trim()) {
        case Ok(value): values.push(value);
        case Err(_): return null;
      }
    }
    return values.length == 3 ? values : null;
  }

  static function sameVector(text:String, direction:Array<Float>):Bool {
    final values = vector(text);
    if (values == null) return false;
    for (i in 0...3) {
      if (Math.abs(values[i] - direction[i]) > 1e-9) return false;
    }
    return true;
  }

  static function sameNumber(a:String, b:String):Bool {
    final left = a.trim().split(" ");
    final right = b.trim().split(" ");
    if (left.length != right.length || (left.length > 1 && left[1] != right[1])) return false;
    return switch [Float.parse(left[0]), Float.parse(right[0])] {
      case [Ok(x), Ok(y)]: Math.abs(x - y) < 1e-9;
      default: false;
    };
  }

  /** Drops binary round-off from a divided value without losing authored precision. */
  static function exact(value:Float):Float return value.roundTo(9);
}
