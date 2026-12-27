package cadkit.parametric;

import std.bytes.Bytes;
import std.collections.ReadonlyArray;
import std.document.Document;
import std.json.Json;
import std.json.JsonValue;

/**
 * Typed builder for emitting valid HXON blocks with escaped labels/strings, unit-formatted quantities,
 * unique ID allocation, and span-validated block-kind retyping.
 */
class HxonBlockWriter {
  final kind:String;
  final label:Null<String>;
  final id:Null<String>;
  final entries:Array<String> = [];

  public function new(kind:String, ?label:String, ?id:String) {
    this.kind = kind;
    this.label = label;
    this.id = id;
  }

  public static function block(kind:String, ?label:String, ?id:String):HxonBlockWriter
    return new HxonBlockWriter(kind, label, id);

  public static function quote(value:String):String return Json.print(JsonValue.Text(value));

  public function text(name:String, value:String):HxonBlockWriter {
    entries.push(name + " = " + quote(value));
    return this;
  }

  public function ref(name:String, targetId:String):HxonBlockWriter return text(name, targetId);

  public function lengthMm(name:String, valueMm:Float):HxonBlockWriter {
    entries.push(name + " = " + valueMm + "mm");
    return this;
  }

  public function angleDeg(name:String, degrees:Float):HxonBlockWriter {
    entries.push(name + " = " + degrees + "deg");
    return this;
  }

  public function bool(name:String, value:Bool):HxonBlockWriter {
    entries.push(name + " = " + (value ? "true" : "false"));
    return this;
  }

  public function int(name:String, value:Int):HxonBlockWriter {
    entries.push(name + " = " + value);
    return this;
  }

  public function float(name:String, value:Float):HxonBlockWriter {
    entries.push(name + " = " + value);
    return this;
  }

  public function listStrings(name:String, values:ReadonlyArray<String>):HxonBlockWriter {
    entries.push(name + " = [" + [for (v in values) quote(v)].join(", ") + "]");
    return this;
  }

  public function listFloats(name:String, values:ReadonlyArray<Float>):HxonBlockWriter {
    entries.push(name + " = [" + [for (v in values) '${v + 0.0}'].join(", ") + "]");
    return this;
  }

  /** Append pre-formatted field assignments (such as `HxonFaceSupport.fields()` or `HxonEdgePicks.source()`). */
  public function rawFields(fragment:String):HxonBlockWriter {
    final trimmed = fragment.trim();
    if (trimmed != "") entries.push(trimmed);
    return this;
  }

  public function build(multiline:Bool = false):String {
    var head = kind;
    if (label != null) head += " " + quote(label);
    if (id != null) head += " #" + id;
    if (entries.length == 0) return head + " {}";
    if (multiline) return head + " {\n  " + entries.join("\n  ") + "\n}";
    return head + " { " + entries.join(" ") + " }";
  }

  /** Allocate the next unused block ID `<prefix><N>` (and matching label `<labelPrefix> <N>` if provided). */
  public static function nextId(doc:DocumentHxon, prefix:String, ?existingLabels:ReadonlyArray<String>,
      ?labelPrefix:String):{
        id:String,
        number:Int
      } {
    var number = 1;
    while (doc.blockById(prefix + number) != null
      || (existingLabels != null && labelPrefix != null
      && existingLabels.contains(labelPrefix + " " + number))) {
      number++;
    }
    return {id: prefix + number, number: number};
  }

  /**
   * Retype an existing block's kind token in place after verifying its exact byte span matches `expectedKind`.
   * Preserves comments, field formatting, and surrounding document spans losslessly.
   */
  public static function retypeBlock(document:Document, blockId:String, expectedKind:String,
      newKind:String):Result<String, String> {
    final target = document.byId(blockId);
    if (target == null || target.kind != expectedKind) return Err('Missing $expectedKind #$blockId');
    final bytes = Bytes.ofString(document.source);
    final offset = target.start;
    final expectedLen = Bytes.ofString(expectedKind).length;
    if (offset < 0 || offset + expectedLen > bytes.length
      || bytes.getString(offset, expectedLen) != expectedKind) {
      return Err('Invalid $expectedKind span for #$blockId');
    }
    return Ok(bytes.getString(0, offset) + newKind
      + bytes.getString(offset + expectedLen, bytes.length - offset - expectedLen));
  }
}
