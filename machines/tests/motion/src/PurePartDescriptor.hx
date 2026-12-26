import componentkit.Blueprint;
import componentkit.Blueprint.BlueprintBody;
import componentkit.Blueprint.BlueprintFacet;
import componentkit.Blueprint.BlueprintPort;
import componentkit.Blueprint.BlueprintPose;
import componentkit.ComponentContract.ParameterHints;
import componentkit.ComponentDescriptor;
import componentkit.ComponentDescriptor.ComponentSourceKind;
import componentkit.ComponentDescriptor.InputSpec;
import componentkit.TypeFamily;
import projectkit.authoring.ComponentAssembly;
import std.document.Block;
import std.document.Document;
import std.expression.Expression;
import std.expression.Value;

private typedef ExportedPartParam = {
  final name:String;
  final blockId:Null<String>;
  final fieldName:String;
  final dimension:Null<String>;
  final defaultValue:Null<Value>;
}

/**
 * Pure-data `.part.hxon` ComponentDescriptor loader (zero OCCT / zero CadKit dependency;
 * Host + Wasm-GC safe) producing bit-for-bit identical `Blueprint`s and hashes to
 * `cadkit.parametric.PartComponent.describe`.
 */
class PurePartDescriptor {
  public static function describe(documentId:String, source:String,
      version:String = "1.0.0"):Result<ComponentDescriptor, String> {
    final doc = try Document.parse(source).mapErr(e -> e.describe(source));
    if (doc.roots.length != 1 || doc.roots[0].kind != "part")
      return Err('Expected one part root block in "$documentId"');
    final root = doc.roots[0];
    final partLabel = root.labels.length > 0 ? root.labels[0] : documentId;

    final inputSpecs:Array<InputSpec> = [];
    final exported:Array<ExportedPartParam> = [];
    final ports:Array<BlueprintPort> = [];
    final facets:Array<BlueprintFacet> = [];

    for (child in root.children) {
      switch child.kind {
        case "param":
          if (!boolField(child, "export", false)) continue;
          final label = child.labels.length > 0 ? child.labels[0] : (child.id ?? "param");
          final name = slug(label);
          final hasValue = child.field("value") != null;
          final fieldName = hasValue ? "value" : (child.field("number") != null ? "number" : "value");
          final rawExpr = child.field(fieldName)?.expression;

          var inputType = "Any";
          var defaultValue:Null<Value> = null;
          var unit:Null<String> = null;
          var dimension:Null<String> = null;

          if (rawExpr != null) {
            final parsed = try evalLiteral(rawExpr);
            switch parsed {
              case Number(amount, dim) if (dim != ""):
                inputType = "quantity:" + dim;
                defaultValue = Number(amount, dim);
                unit = ComponentAssembly.canonicalUnit(dim);
                dimension = dim;
              case Number(amount, _):
                inputType = "Float";
                defaultValue = Number(amount, "");
                dimension = "";
              case Text(text):
                inputType = "String";
                defaultValue = Text(text);
              case Boolean(flag):
                inputType = "Bool";
                defaultValue = Boolean(flag);
              default:
                return Err('Unsupported exported param literal "$name" in "$documentId"');
            }
          }

          final minVal = floatField(child, "min");
          final maxVal = floatField(child, "max");
          final desc = stringField(child, "description") ?? "";
          final hints = new ParameterHints([], minVal, maxVal, false);
          inputSpecs.push(new InputSpec(name, inputType, defaultValue, unit, hints, desc, defaultValue == null));
          exported.push({
            name: name,
            blockId: child.id,
            fieldName: fieldName,
            dimension: dimension,
            defaultValue: defaultValue
          });

        case "port":
          final portName = child.labels.length > 0 ? child.labels[0] : (child.id ?? "port");
          final kind = stringField(child, "kind") ?? "cadkit.frame";
          final anchor = stringField(child, "anchor") ?? "datum";
          if (anchor != "datum") return Err('PurePartDescriptor only supports datum ports on "$documentId"');
          final ox = lengthField(child, "x", 0.0);
          final oy = lengthField(child, "y", 0.0);
          final oz = lengthField(child, "z", 0.0);
          final axis = floatListField(child, "axis");
          final xAxis = floatListField(child, "x_axis");
          final pose = try datumPose(portName, ox, oy, oz, axis, xAxis);
          ports.push(BlueprintPort.datum(portName, kind, pose));

        case "facet":
          final kind = child.labels.length > 0 ? child.labels[0] : (child.id ?? "facet");
          final fields = new Map<String, Value>();
          final val = stringField(child, "value");
          final key = stringField(child, "key");
          final text = stringField(child, "text");
          final num = floatField(child, "number");
          if (val != null) fields.set("value", Text(val));
          if (key != null && text != null && num == null) {
            fields.set(key, Text(text));
          } else if (key != null && num != null && text == null) {
            fields.set(key, Number(num, ""));
          } else {
            if (key != null) fields.set("key", Text(key));
            if (text != null) fields.set("text", Text(text));
            if (num != null) fields.set("number", Number(num, ""));
          }
          facets.push(new BlueprintFacet(kind, fields));

        default:
      }
    }

    return Ok(new ComponentDescriptor(documentId, partLabel, version, ComponentSourceKind.HxonPart, inputSpecs, [],
      (resolved, _host) -> buildBlueprint(documentId, version, doc, exported, ports, facets, resolved)));
  }

  static function buildBlueprint(documentId:String, version:String, baseDoc:Document,
      exported:Array<ExportedPartParam>, ports:Array<BlueprintPort>, facets:Array<BlueprintFacet>,
      resolved:Map<String, Value>):Result<Blueprint, String> {
    var currentDoc = baseDoc;
    final effectiveParams = new Map<String, Value>();
    for (entry in exported) {
      final raw = resolved.get(entry.name);
      if (raw == null) continue;
      final coerced = coerceValue(raw, entry.dimension);
      effectiveParams.set(entry.name, coerced);
      if (entry.defaultValue == null || !valuesEqual(coerced, entry.defaultValue)) {
        final encoded = try TypeFamily.encode(coerced, ComponentAssembly.canonicalUnit);
        final target = findParamBlock(currentDoc, entry.blockId, entry.name);
        if (target == null) return Err('Missing param "${entry.name}" in "$documentId"');
        currentDoc = switch currentDoc.setField(target, entry.fieldName, encoded) {
          case Ok(next): next;
          case Err(problem): return Err(problem.describe(currentDoc.source));
        };
      }
    }
    return Ok(new Blueprint(documentId, version, BlueprintBody.HxonPart(documentId, currentDoc.source, effectiveParams),
      ports, facets, []));
  }

  static function findParamBlock(doc:Document, blockId:Null<String>, name:String):Null<Block> {
    if (blockId != null) {
      final byId = doc.byId(blockId);
      if (byId != null) return byId;
    }
    if (doc.roots.length == 0) return null;
    for (child in doc.roots[0].children) {
      if (child.kind == "param" && child.labels.length > 0 && slug(child.labels[0]) == name) return child;
    }
    return null;
  }

  static function datumPose(portName:String, ox:Float, oy:Float, oz:Float, axisList:Null<Array<Float>>,
      xAxisList:Null<Array<Float>>):Result<BlueprintPose, String> {
    final z = axisList == null ? [0.0, 0.0, 1.0] : try normalizeVec(axisList, 'port "$portName" axis');
    var x:Array<Float>;
    if (xAxisList != null) {
      final rawX = try normalizeVec(xAxisList, 'port "$portName" x_axis');
      final d = rawX[0] * z[0] + rawX[1] * z[1] + rawX[2] * z[2];
      x = try normalizeVec([rawX[0] - z[0] * d, rawX[1] - z[1] * d, rawX[2] - z[2] * d], 'port "$portName" x_axis');
    } else if (axisList == null) {
      x = [1.0, 0.0, 0.0];
    } else {
      final ax = Math.abs(z[0]);
      final ay = Math.abs(z[1]);
      final az = Math.abs(z[2]);
      final seed = ax <= ay && ax <= az ? [1.0, 0.0, 0.0] : (ay <= az ? [0.0, 1.0, 0.0] : [0.0, 0.0, 1.0]);
      final d = seed[0] * z[0] + seed[1] * z[1] + seed[2] * z[2];
      x = try normalizeVec([seed[0] - z[0] * d, seed[1] - z[1] * d, seed[2] - z[2] * d], 'port "$portName" x');
    }
    final y = try normalizeVec([
      z[1] * x[2] - z[2] * x[1],
      z[2] * x[0] - z[0] * x[2],
      z[0] * x[1] - z[1] * x[0]
    ], 'port "$portName" y');
    final pose = new BlueprintPose(ox, oy, oz, x[0], x[1], x[2], y[0], y[1], y[2], z[0], z[1], z[2]);
    if (!pose.isValid()) return Err('port "$portName" produced invalid datum frame');
    return Ok(pose);
  }

  static function normalizeVec(v:Array<Float>, owner:String):Result<Array<Float>, String> {
    if (v.length != 3) return Err('$owner requires 3 components');
    final len = Math.sqrt(v[0] * v[0] + v[1] * v[1] + v[2] * v[2]);
    if (len < 1e-12) return Err('$owner must not be zero');
    return Ok([v[0] / len, v[1] / len, v[2] / len]);
  }

  static function evalLiteral(expr:Expression):Result<Value, String> {
    return switch expr {
      case Text(s): Ok(Value.Text(s));
      case Boolean(b): Ok(Value.Boolean(b));
      case Decimal(raw, suffix):
        final n = switch Float.parse(raw) {
          case Ok(v) if (Math.isFinite(v)): v;
          default: return Err('Invalid numeric literal "$raw"');
        };
        if (suffix == "") return Ok(Value.Number(n, ""));
        final unit = ComponentAssembly.context().units.get(suffix);
        if (unit == null) return Err('Unknown unit suffix "$suffix"');
        Ok(Value.Number(n * unit.factor, unit.dimension));
      case Negative(inner):
        switch try evalLiteral(inner) {
          case Number(n, dim): Ok(Value.Number(-n, dim));
          default: Err("Expected numeric operand for negation");
        }
      default: Err("Unsupported non-literal expression");
    };
  }

  static function stringField(block:Block, key:String):Null<String> {
    return switch block.field(key)?.expression {
      case Text(s): s;
      default: null;
    };
  }

  static function boolField(block:Block, key:String, fallback:Bool):Bool {
    return switch block.field(key)?.expression {
      case Boolean(b): b;
      default: fallback;
    };
  }

  static function floatField(block:Block, key:String):Null<Float> {
    final expr = block.field(key)?.expression;
    if (expr == null) return null;
    return switch evalLiteral(expr) {
      case Ok(Number(n, _)): n;
      default: null;
    };
  }

  static function lengthField(block:Block, key:String, fallback:Float):Float {
    return floatField(block, key) ?? fallback;
  }

  static function floatListField(block:Block, key:String):Null<Array<Float>> {
    return switch block.field(key)?.expression {
      case Items(items):
        final out:Array<Float> = [];
        for (item in items) {
          switch evalLiteral(item) {
            case Ok(Number(n, _)): out.push(n);
            default: return null;
          }
        }
        out;
      default: null;
    };
  }

  static function coerceValue(value:Value, expectedDimension:Null<String>):Value {
    if (expectedDimension == null || expectedDimension == "") return value;
    return switch value {
      case Number(amount, ""): Number(amount, expectedDimension);
      default: value;
    };
  }

  static function valuesEqual(a:Value, b:Value):Bool {
    return switch [a, b] {
      case [Number(va, da), Number(vb, db)]: da == db && Math.abs(va - vb) <= 1e-12;
      case [Text(sa), Text(sb)]: sa == sb;
      case [Boolean(ba), Boolean(bb)]: ba == bb;
      case [Nil, Nil]: true;
      default: false;
    };
  }

  static function slug(label:String):String {
    final lower = label.toLowerCase();
    final out = new std.text.StringBuilder();
    var prevUnderscore = false;
    for (i in 0...lower.length) {
      final c = lower.charCodeAt(i) ?? 0;
      final isAlnum = (c >= "a".code && c <= "z".code) || (c >= "0".code && c <= "9".code);
      if (isAlnum) {
        out.append(lower.charAt(i));
        prevUnderscore = false;
      } else if (!prevUnderscore && out.length > 0) {
        out.append("_");
        prevUnderscore = true;
      }
    }
    var result = out.toString();
    while (result.endsWith("_")) result = result.substr(0, result.length - 1);
    return result;
  }
}
