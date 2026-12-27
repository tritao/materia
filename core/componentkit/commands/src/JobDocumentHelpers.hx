package componentkit.commands;

import projectkit.authoring.ComponentAssembly;
import projectkit.authoring.ComponentAssembly.EvaluatedAssembly;
import std.document.Block;
import std.expression.Evaluator;
import std.expression.Expression;
import std.expression.Value;
import std.json.JsonField;
import std.json.JsonObject;
import std.json.JsonValue;

/** Shared pure-data HXON parsing and assembly-binding helpers for declarative job extensions. */
internal class JobDocumentHelpers {
  public static function portExists(assembly:EvaluatedAssembly, portRef:String):Bool {
    if (assembly.ports.exists(p -> p.name == portRef)) return true;
    final split = portRef.splitOnce(".");
    if (split == null) return false;
    final occ = assembly.occurrence(split.before.trim());
    if (occ == null) return false;
    final portName = split.after.trim();
    return occ.blueprint?.port(portName) != null;
  }

  public static function numericInput(val:Null<Value>):Null<Float> {
    if (val == null) return null;
    return switch val {
      case Number(n, _): Math.isFinite(n) ? n : null;
      default: null;
    };
  }

  public static function evalExpr(expr:Expression):Result<Value, String> {
    final eval = Evaluator(ComponentAssembly.context(), ["v" => expr]);
    return eval.resolve("v").mapErr(e -> '$e');
  }

  public static function requireString(block:Block, name:String, owner:String):Result<String, String> {
    final field = block.field(name);
    if (field == null) return Err('$owner missing required field "$name"');
    return switch field.expression {
      case Text(s) if (s.trim() != ""): Ok(s.trim());
      default: Err('$owner.$name must be a non-empty string');
    };
  }

  public static function optionalString(block:Block, name:String):Null<String> {
    final field = block.field(name);
    if (field == null) return null;
    return switch field.expression {
      case Text(s) if (s.trim() != ""): s.trim();
      default: null;
    };
  }

  public static function requireStringOrRef(block:Block, name:String, owner:String):Result<String, String> {
    final value = optionalStringOrRef(block, name);
    return value != null ? Ok(value) : Err('$owner missing required string or #reference field "$name"');
  }

  public static function optionalStringOrRef(block:Block, name:String):Null<String> {
    final field = block.field(name);
    if (field == null) return null;
    return switch field.expression {
      case Text(s) if (s.trim() != ""): s.trim();
      case Reference(id) if (id.trim() != ""): id.trim();
      default: null;
    };
  }

  public static function requireFloat(block:Block, name:String, owner:String):Result<Float, String> {
    final field = block.field(name);
    if (field == null) return Err('$owner missing required field "$name"');
    final val = try evalExpr(field.expression).mapErr(e -> '$owner.$name: $e');
    return switch val {
      case Number(n, _) if (Math.isFinite(n)): Ok(n);
      default: Err('$owner.$name must evaluate to a finite number');
    };
  }

  public static function optionalFloat(block:Block, name:String, owner:String):Result<Null<Float>, String> {
    final field = block.field(name);
    if (field == null) return Ok(null);
    final val = try evalExpr(field.expression).mapErr(e -> '$owner.$name: $e');
    return switch val {
      case Number(n, _) if (Math.isFinite(n)): Ok((n:Null<Float>));
      default: Err('$owner.$name must evaluate to a finite number');
    };
  }

  public static function optionalBool(block:Block, name:String, defaultValue:Bool):Result<Bool, String> {
    final field = block.field(name);
    if (field == null) return Ok(defaultValue);
    return switch field.expression {
      case Boolean(b): Ok(b);
      default: Err('Field "$name" must be a boolean');
    };
  }

  public static function requireLengthMm(block:Block, name:String, owner:String,
      bareScale:Float):Result<Float, String> {
    final field = block.field(name);
    if (field == null) return Err('$owner missing required length field "$name"');
    return exprToLengthMm(field.expression, '$owner.$name', bareScale);
  }

  public static function optionalLengthMm(block:Block, name:String, owner:String,
      bareScale:Float):Result<Null<Float>, String> {
    final field = block.field(name);
    if (field == null) return Ok(null);
    return exprToLengthMm(field.expression, '$owner.$name', bareScale).map(v -> (v:Null<Float>));
  }

  public static function requireVec2Mm(block:Block, name:String, owner:String,
      bareScale:Float):Result<Array<Float>, String> {
    final field = block.field(name);
    if (field == null) return Err('$owner missing required 2D vector "$name"');
    return switch field.expression {
      case Items(values) if (values.length == 2):
        final out:Array<Float> = [];
        for (i in 0...2) {
          out.push(try exprToLengthMm(values[i], '$owner.$name[$i]', bareScale));
        }
        Ok(out);
      default: Err('$owner.$name must be a 2-element vector [a, b]');
    };
  }

  public static function requireVec3Mm(block:Block, name:String, owner:String,
      bareScale:Float):Result<Array<Float>, String> {
    final field = block.field(name);
    if (field == null) return Err('$owner missing required 3D vector "$name"');
    return switch field.expression {
      case Items(values) if (values.length == 3):
        final out:Array<Float> = [];
        for (i in 0...3) {
          out.push(try exprToLengthMm(values[i], '$owner.$name[$i]', bareScale));
        }
        Ok(out);
      default: Err('$owner.$name must be a 3-element vector [x, y, z]');
    };
  }

  public static function optionalVec3Mm(block:Block, name:String, owner:String,
      bareScale:Float):Result<Array<Float>, String> {
    final field = block.field(name);
    if (field == null) return Ok([0.0, 0.0, 0.0]);
    return switch field.expression {
      case Items(values) if (values.length == 3):
        final out:Array<Float> = [];
        for (i in 0...3) {
          out.push(try exprToLengthMm(values[i], '$owner.$name[$i]', bareScale));
        }
        Ok(out);
      default: Err('$owner.$name must be a 3-element vector [x, y, z]');
    };
  }

  public static function exprToLengthMm(expr:Expression, label:String, bareScale:Float):Result<Float, String> {
    final val = try evalExpr(expr).mapErr(e -> '$label: $e');
    return switch val {
      case Number(n, "length") if (Math.isFinite(n)): Ok(n);
      case Number(n, "") if (Math.isFinite(n)): Ok(n * bareScale);
      default: Err('$label must evaluate to a length quantity or number');
    };
  }

  public static function requireQuantity(block:Block, name:String, owner:String, dimension:String,
      dimScale:Float = 1.0):Result<Float, String> {
    final field = block.field(name);
    if (field == null) return Err('$owner missing required field "$name"');
    return exprToQuantity(field.expression, '$owner.$name', dimension, dimScale);
  }

  public static function optionalQuantity(block:Block, name:String, owner:String, dimension:String,
      dimScale:Float = 1.0):Result<Null<Float>, String> {
    final field = block.field(name);
    if (field == null) return Ok(null);
    return exprToQuantity(field.expression, '$owner.$name', dimension, dimScale).map(v -> (v:Null<Float>));
  }

  public static function exprToQuantity(expr:Expression, label:String, dimension:String,
      dimScale:Float = 1.0):Result<Float, String> {
    final val = try evalExpr(expr).mapErr(e -> '$label: $e');
    return switch val {
      case Number(n, dim) if (dim == dimension && Math.isFinite(n)): Ok(n * dimScale);
      case Number(n, "") if (Math.isFinite(n)): Ok(n);
      default: Err('$label must evaluate to a $dimension quantity or finite number');
    };
  }

  public static function optionalVec3MmOrNull(block:Block, name:String, owner:String,
      bareScale:Float):Result<Null<Array<Float>>, String> {
    final field = block.field(name);
    if (field == null) return Ok(null);
    return switch field.expression {
      case Items(values) if (values.length == 3):
        final out:Array<Float> = [];
        for (i in 0...3) {
          out.push(try exprToLengthMm(values[i], '$owner.$name[$i]', bareScale));
        }
        Ok(out);
      default: Err('$owner.$name must be a 3-element vector [x, y, z]');
    };
  }

  public static function obj(fields:Array<JsonField>):JsonValue return JsonValue.Object(JsonObject.of(fields));

  public static function round3(v:Float):Float return v.roundTo(3);
}
