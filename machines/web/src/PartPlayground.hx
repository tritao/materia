package machines.web;

import materia.cad.ir.FeatureGraphLowerer;
import materia.cad.ir.FeatureGraphProgram;
import materia.cad.ir.FeatureGraphProgram.FeatureGraphProgramData;
import materia.component.QuantityUnits;
import std.Int64;
import std.collections.ReadonlyArray;
import std.document.Block;
import std.document.Document;
import std.expression.Evaluator;
import std.expression.Expression;
import std.expression.Units;
import std.expression.Value;
import std.json.Json;
import std.json.JsonField;
import std.json.JsonObject;
import std.json.JsonValue;
import std.schema.HxonPath;

/** One starter `.part.hxon` preset bundled in the browser Part Playground. */
struct PartPresetEntry {
  public final id:String;
  public final title:String;
  public final category:String;
  public final description:String;
  public final source:String;
}

/** The authoring block behind one or more FeatureGraph ops. */
struct PartOpFeature {
  public final opIndex:Int;
  /** Position of the block in document order. */
  public final order:Int;
  public final featureId:String;
  public final label:String;
  public final kind:String;
  /** 1-based line of the block header. */
  public final line:Int;
}

/**
 * Pure Layer-1 client-side `.part.hxon` live preview evaluator & preset catalog.
 *
 * Parses arbitrary `.part.hxon` source text, extracts driving `param` blocks, applies optional
 * live parameter overrides (supporting typed physical units like `"1.5in"`), lowers directly
 * via `materia.cad.ir.FeatureGraphLowerer` into a Manifold-WASM `FeatureGraph` program, and returns
 * structured diagnostics with exact 1-based line/column coordinates on any error.
 */
class PartPlayground {
  static final PRESET_CBORE_BRACKET =
    'part "Bracket with CBore Holes" #p101 {\n'
    + '  length_unit = "mm"\n'
    + '  output = #out\n'
    + '\n'
    + '  param "width" #pw { value = 120mm }\n'
    + '  param "depth" #pd { value = 80mm }\n'
    + '  param "thickness" #pt { value = 12mm }\n'
    + '  param "bolt_dia" #pb { value = 6.5mm }\n'
    + '\n'
    + '  block "Base Plate" #plate {\n'
    + '    x = param.width.value\n'
    + '    y = param.depth.value\n'
    + '    z = param.thickness.value\n'
    + '  }\n'
    + '\n'
    + '  hole "CBore Hole 1" #h1 {\n'
    + '    target = #plate\n'
    + '    style = "counterbore"\n'
    + '    mode = "through-all"\n'
    + '    x = -36mm\n'
    + '    y = -22mm\n'
    + '    diameter = param.bolt_dia.value\n'
    + '    recess_diameter = 11mm\n'
    + '    recess_depth = 5.4mm\n'
    + '    face_axis = [0, 0, 1]\n'
    + '    face_position = "max"\n'
    + '  }\n'
    + '\n'
    + '  hole "CBore Hole 2" #h2 {\n'
    + '    target = #h1\n'
    + '    style = "counterbore"\n'
    + '    mode = "through-all"\n'
    + '    x = 36mm\n'
    + '    y = -22mm\n'
    + '    diameter = param.bolt_dia.value\n'
    + '    recess_diameter = 11mm\n'
    + '    recess_depth = 5.4mm\n'
    + '    face_axis = [0, 0, 1]\n'
    + '    face_position = "max"\n'
    + '  }\n'
    + '\n'
    + '  hole "CBore Hole 3" #h3 {\n'
    + '    target = #h2\n'
    + '    style = "counterbore"\n'
    + '    mode = "through-all"\n'
    + '    x = -36mm\n'
    + '    y = 22mm\n'
    + '    diameter = param.bolt_dia.value\n'
    + '    recess_diameter = 11mm\n'
    + '    recess_depth = 5.4mm\n'
    + '    face_axis = [0, 0, 1]\n'
    + '    face_position = "max"\n'
    + '  }\n'
    + '\n'
    + '  hole "CBore Hole 4" #out {\n'
    + '    target = #h3\n'
    + '    style = "counterbore"\n'
    + '    mode = "through-all"\n'
    + '    x = 36mm\n'
    + '    y = 22mm\n'
    + '    diameter = param.bolt_dia.value\n'
    + '    recess_diameter = 11mm\n'
    + '    recess_depth = 5.4mm\n'
    + '    face_axis = [0, 0, 1]\n'
    + '    face_position = "max"\n'
    + '  }\n'
    + '}\n';

  static final PRESET_L_FLANGE =
    'part "Sheet-Metal L-Flange" #p102 {\n'
    + '  length_unit = "mm"\n'
    + '  output = #out\n'
    + '\n'
    + '  param "length" #pl { value = 110mm }\n'
    + '  param "base_width" #pbw { value = 55mm }\n'
    + '  param "flange_height" #pfh { value = 65mm }\n'
    + '  param "gauge" #pg { value = 4mm }\n'
    + '  param "hole_dia" #ph { value = 8.5mm }\n'
    + '\n'
    + '  block "Base Leg" #base {\n'
    + '    x = param.length.value\n'
    + '    y = param.base_width.value\n'
    + '    z = param.gauge.value\n'
    + '  }\n'
    + '\n'
    + '  hole "Left Bolt" #h1 {\n'
    + '    target = #base\n'
    + '    style = "plain"\n'
    + '    mode = "through-all"\n'
    + '    x = -32mm\n'
    + '    y = 8mm\n'
    + '    diameter = param.hole_dia.value\n'
    + '    face_axis = [0, 0, 1]\n'
    + '    face_position = "max"\n'
    + '  }\n'
    + '\n'
    + '  hole "Right Bolt" #drilled_base {\n'
    + '    target = #h1\n'
    + '    style = "plain"\n'
    + '    mode = "through-all"\n'
    + '    x = 32mm\n'
    + '    y = 8mm\n'
    + '    diameter = param.hole_dia.value\n'
    + '    face_axis = [0, 0, 1]\n'
    + '    face_position = "max"\n'
    + '  }\n'
    + '\n'
    + '  block "Vertical Leg" #wall {\n'
    + '    x = param.length.value\n'
    + '    y = param.gauge.value\n'
    + '    z = param.flange_height.value\n'
    + '  }\n'
    + '\n'
    + '  boolean "L-Body" #out {\n'
    + '    operation = "fuse"\n'
    + '    first = #drilled_base\n'
    + '    second = #wall\n'
    + '  }\n'
    + '}\n';

  static final PRESET_STEPPED_SHAFT =
    'part "Stepped Shaft with Thread" #p103 {\n'
    + '  length_unit = "mm"\n'
    + '  output = #out\n'
    + '\n'
    + '  param "major_radius" #pmr { value = 16mm }\n'
    + '  param "flange_radius" #pfr { value = 28mm }\n'
    + '  param "shaft_length" #psl { value = 72mm }\n'
    + '  param "bore_radius" #pbr { value = 6mm }\n'
    + '\n'
    + '  cylinder "Main Journal" #j1 {\n'
    + '    radius = param.major_radius.value\n'
    + '    from = 0mm\n'
    + '    to = param.shaft_length.value\n'
    + '  }\n'
    + '\n'
    + '  cylinder "Shoulder Flange" #flange {\n'
    + '    radius = param.flange_radius.value\n'
    + '    from = 24mm\n'
    + '    to = 34mm\n'
    + '  }\n'
    + '\n'
    + '  boolean "Stepped Body" #step {\n'
    + '    operation = "fuse"\n'
    + '    first = #j1\n'
    + '    second = #flange\n'
    + '  }\n'
    + '\n'
    + '  cylinder "Center Bore" #bore {\n'
    + '    radius = param.bore_radius.value\n'
    + '    from = -2mm\n'
    + '    to = param.shaft_length.value + 2mm\n'
    + '  }\n'
    + '\n'
    + '  boolean "Drilled Shaft" #drilled {\n'
    + '    operation = "cut"\n'
    + '    first = #step\n'
    + '    second = #bore\n'
    + '  }\n'
    + '\n'
    + '  thread "End Thread" #out {\n'
    + '    target = #drilled\n'
    + '    major_diameter = param.major_radius.value * 2\n'
    + '    pitch = 2mm\n'
    + '    length = 16mm\n'
    + '    origin_x = 0mm\n'
    + '    origin_y = 0mm\n'
    + '    origin_z = param.shaft_length.value - 16mm\n'
    + '    cosmetic = true\n'
    + '  }\n'
    + '}\n';

  /** Fillet, shell, draft and chamfer in an order the browser Manifold backend meshes without skipping any. */
  static final PRESET_FINISHED_ENCLOSURE =
    'part "Finished Enclosure Tray" #p104 {\n'
    + '  length_unit = "mm"\n'
    + '  output = #out\n'
    + '\n'
    + '  param "width" #pw { value = 90mm }\n'
    + '  param "depth" #pd { value = 64mm }\n'
    + '  param "height" #ph { value = 28mm }\n'
    + '  param "corner_radius" #pr { value = 7mm }\n'
    + '  param "wall" #pwl { value = 3mm }\n'
    + '  param "chamfer" #pc { value = 1.2mm }\n'
    + '\n'
    + '  block "Tray Blank" #blank {\n'
    + '    x = param.width.value\n'
    + '    y = param.depth.value\n'
    + '    z = param.height.value\n'
    + '  }\n'
    + '\n'
    + '  fillet "Corner Rounds" #corners {\n'
    + '    source = #blank\n'
    + '    radius = param.corner_radius.value\n'
    + '    edges = "vertical"\n'
    + '  }\n'
    + '\n'
    + '  shell "Open Cavity" #cavity {\n'
    + '    source = #corners\n'
    + '    thickness = param.wall.value\n'
    + '    open_faces = "top"\n'
    + '  }\n'
    + '\n'
    + '  draft "Mould Draft" #taper {\n'
    + '    source = #cavity\n'
    + '    angle = 3deg\n'
    + '    pull = [0, 0, 1]\n'
    + '  }\n'
    + '\n'
    + '  chamfer "Base Chamfer" #out {\n'
    + '    source = #taper\n'
    + '    distance = param.chamfer.value\n'
    + '    edges = "bottom"\n'
    + '  }\n'
    + '}\n';

  static final PRESETS:ReadonlyArray<PartPresetEntry> = [
    PartPresetEntry("cbore-bracket",
      "Bracket with CBore Holes",
      "Machined",
      "Parametric mounting plate with four counterbored socket-head bolt holes.",
      PRESET_CBORE_BRACKET),
    PartPresetEntry("l-flange",
      "Sheet-Metal L-Flange",
      "Sheet Metal",
      "L-shaped structural mounting flange with parametric gauge thickness and anchor holes.",
      PRESET_L_FLANGE),
    PartPresetEntry("stepped-shaft",
      "Stepped Shaft with Thread",
      "Turned",
      "Multi-stepped cylindrical shaft with shoulder flange, through bore, and cosmetic thread.",
      PRESET_STEPPED_SHAFT),
    PartPresetEntry("finished-enclosure",
      "Finished Enclosure Tray",
      "Molded",
      "Filleted, shelled, drafted and chamfered tray; every op is meshed natively by browser Manifold.",
      PRESET_FINISHED_ENCLOSURE)
  ];

  /** Return all starter `.part.hxon` presets as a JSON payload. */
  public static function listPresets():JsonValue {
    final items:Array<JsonValue> = [
      for (p in PRESETS)
        Object(JsonObject.of([
          JsonField("id", Text(p.id)),
          JsonField("title", Text(p.title)),
          JsonField("category", Text(p.category)),
          JsonField("description", Text(p.description)),
          JsonField("source", Text(p.source))
        ]))
    ];
    return Object(JsonObject.of([
      JsonField("ok", Bool(true)),
      JsonField("presets", List(items))
    ]));
  }

  /**
   * Parse, inspect, and lower arbitrary `.part.hxon` source text into a Manifold-ready
   * `FeatureGraph` program JSON payload, returning line-numbered diagnostics on failure.
   */
  public static function evaluate(sourceText:String, ?paramsJson:String):JsonValue {
    final trimmed = sourceText.trim();
    if (trimmed == "") {
      return diagError("part.empty", "Enter a .part.hxon document to preview", 1, 1);
    }

    final doc = switch Document.parse(sourceText) {
      case Ok(parsed): parsed;
      case Err(problem):
        final loc = offsetToLineCol(sourceText, problem.offset);
        return diagError("part.parseError", problem.message, loc.line, loc.column);
    };

    if (doc.roots.length != 1) {
      return diagError("part.rootCount",
        'Expected exactly one root `part` block, found ${doc.roots.length}', 1, 1);
    }
    final root = doc.roots[0];
    if (root.kind != "part") {
      final loc = offsetToLineCol(sourceText, root.start);
      return diagError("part.rootKind",
        'Expected root block kind "part", found "${root.kind}"', loc.line, loc.column);
    }

    final partName = root.labels.length > 0 ? root.labels[0] : "Untitled Part";
    final paramOverrides = switch parseParamOverrides(root, paramsJson) {
      case Ok(map): map;
      case Err(msg): return diagError("part.paramError", msg, 1, 1);
    };

    final paramListJson = extractParamsJson(root, paramOverrides);

    final loweredRes = FeatureGraphLowerer.lowerHxonPart(sourceText, paramOverrides);
    final program = switch loweredRes {
      case Ok(prog): prog;
      case Err(msg): return diagErrorWithParams("part.lowerError", msg, 1, 1, partName, paramListJson);
    };

    if (program == null) {
      return diagErrorWithParams("part.unsupported",
        "This .part.hxon uses B-Rep-only operations outside the browser FeatureGraph preview subset",
        1,
        1,
        partName,
        paramListJson);
    }

    final bounds = FeatureGraphProgram.estimateBounds(program);
    final boundsJson:JsonValue = if (bounds != null) {
      Object(JsonObject.of([
        JsonField("min", List([numJson(bounds.minX), numJson(bounds.minY), numJson(bounds.minZ)])),
        JsonField("max", List([numJson(bounds.maxX), numJson(bounds.maxY), numJson(bounds.maxZ)]))
      ]));
    } else {
      Null;
    };

    final programObj = Object(JsonObject.of(FeatureGraphProgramEncoder.programJsonFields(program)));
    final lengthUnit = resolveLengthUnit(root);

    return Object(JsonObject.of([
      JsonField("ok", Bool(true)),
      JsonField("name", Text(partName)),
      JsonField("lengthUnit", Text(lengthUnit)),
      JsonField("opCount", Integer(Int64.ofInt(program.ops.length))),
      JsonField("params", List(paramListJson)),
      JsonField("bounds", boundsJson),
      JsonField("program", programObj),
      JsonField("opFeatures", List(opFeaturesJson(sourceText, root, program))),
      JsonField("diagnostics", List([]))
    ]));
  }

  /**
   * One entry per op of `program`, naming the block it was lowered from. A block that lowers to several
   * ops records the index of its last one, so an op belongs to the first block that ends at or after it.
   */
  static function opFeaturesJson(sourceText:String, root:Block,
      program:FeatureGraphProgramData):Array<JsonValue> {
    final found:Array<PartOpFeature> = [];
    function visit(node:Block):Void {
      final featureId = node.id ?? HxonPath.blockPath(node);
      final opIndex = node.kind == "param" ? null : program.idToOpIndex.get(featureId);
      if (opIndex != null) {
        found.push(PartOpFeature(opIndex, found.length, featureId,
          node.labels.length > 0 ? node.labels[0] : featureId, node.kind,
          offsetToLineCol(sourceText, node.start).line));
      }
      for (child in node.children) visit(child);
    }
    for (child in root.children) visit(child);
    found.sort((a, b) -> a.opIndex == b.opIndex ? a.order - b.order : a.opIndex - b.opIndex);

    final out:Array<JsonValue> = [];
    var next = 0;
    for (op in 0...program.ops.length) {
      while (next < found.length && found[next].opIndex < op) next++;
      if (next >= found.length) {
        out.push(Null);
        continue;
      }
      final feature = found[next];
      out.push(Object(JsonObject.of([
        JsonField("featureId", Text(feature.featureId)),
        JsonField("label", Text(feature.label)),
        JsonField("kind", Text(feature.kind)),
        JsonField("line", Integer(Int64.ofInt(feature.line))),
        JsonField("opcode", Integer(Int64.ofInt(program.ops[op].opcode)))
      ])));
    }
    return out;
  }

  static function resolveLengthUnit(root:Block):String {
    final ctx = Units.metricMm();
    final bindings = Map<String, Expression>();
    final aliases = Map<String, String>();
    final rootPrefix = HxonPath.blockPath(root);
    for (f in root.fields) {
      bindings.set('$rootPrefix.${f.name}', f.expression);
    }
    final ev = Evaluator(ctx, bindings, aliases);
    return switch ev.resolve('$rootPrefix.length_unit') {
      case Ok(Text(u)): u;
      default: "mm";
    };
  }

  static function extractParamsJson(root:Block, overrides:Map<String, Value>):Array<JsonValue> {
    final ctx = Units.metricMm();
    final bindings = Map<String, Expression>();
    final aliases = Map<String, String>();
    final rootPrefix = HxonPath.blockPath(root);
    for (f in root.fields) {
      bindings.set('$rootPrefix.${f.name}', f.expression);
    }
    for (child in root.children) {
      if (child.kind != "param") continue;
      final prefix = HxonPath.blockPath(child);
      if (child.id != null) aliases.set(child.id, prefix);
      for (f in child.fields) {
        bindings.set('$prefix.${f.name}', f.expression);
      }
    }
    final ev = Evaluator(ctx, bindings, aliases);
    final out:Array<JsonValue> = [];
    for (child in root.children) {
      if (child.kind != "param") continue;
      final label = child.labels.length > 0 ? child.labels[0] : (child.id ?? "param");
      final slug = slugify(label);
      final prefix = HxonPath.blockPath(child);
      final fieldName = if (child.field("value") != null) "value"
        else if (child.field("number") != null) "number"
        else "value";
      var val:Null<Value> = overrides.get(slug);
      if (val == null && child.id != null) val = overrides.get(child.id);
      if (val == null && ev.hasBinding('$prefix.$fieldName')) {
        if (ev.resolve('$prefix.$fieldName') is Ok(v)) val = v;
      }

      var numVal:Null<Float> = null;
      var dim = "";
      var unit = "";
      var valueJson:JsonValue = Null;
      if (val != null) {
        switch val {
          case Number(n, d):
            numVal = n;
            dim = d;
            unit = d != "" ? QuantityUnits.displayUnit(d) : "";
            valueJson = numJson(n);
          case Boolean(b):
            valueJson = Bool(b);
          case Text(s):
            valueJson = Text(s);
          default:
            valueJson = Text('$val');
        }
      }
      final suggestedMin = numVal != null ? Math.max(0.5, numVal * 0.25) : null;
      final suggestedMax = numVal != null ? Math.max(10.0, numVal * 2.5) : null;

      out.push(Object(JsonObject.of([
        JsonField("name", Text(slug)),
        JsonField("label", Text(label)),
        JsonField("id", child.id == null ? Null : Text(child.id)),
        JsonField("dimension", Text(dim)),
        JsonField("unit", Text(unit)),
        JsonField("value", valueJson),
        JsonField("min", suggestedMin == null ? Null : numJson(suggestedMin)),
        JsonField("max", suggestedMax == null ? Null : numJson(suggestedMax))
      ])));
    }
    return out;
  }

  static function parseParamOverrides(root:Block, paramsJson:Null<String>):Result<Map<String, Value>, String> {
    final out = Map<String, Value>();
    if (paramsJson == null || paramsJson.trim() == "") return Ok(out);
    final parsed = try Json.parse(paramsJson).mapErr(e -> 'Invalid paramsJson: $e');
    final obj = switch parsed {
      case Object(o): o;
      default: return Err("paramsJson must be a JSON object");
    };

    final dimsByKey = Map<String, String>();
    final ctx = Units.metricMm();
    final bindings = Map<String, Expression>();
    final aliases = Map<String, String>();
    for (child in root.children) {
      if (child.kind != "param") continue;
      final prefix = HxonPath.blockPath(child);
      for (f in child.fields) bindings.set('$prefix.${f.name}', f.expression);
    }
    final ev = Evaluator(ctx, bindings, aliases);
    for (child in root.children) {
      if (child.kind != "param") continue;
      final label = child.labels.length > 0 ? child.labels[0] : (child.id ?? "param");
      final slug = slugify(label);
      final prefix = HxonPath.blockPath(child);
      final fieldName = if (child.field("value") != null) "value"
        else if (child.field("number") != null) "number"
        else "value";
      var dim = "";
      if (ev.hasBinding('$prefix.$fieldName')) {
        if (ev.resolve('$prefix.$fieldName') is Ok(Number(_, d))) dim = d;
      }
      dimsByKey.set(slug, dim);
      if (child.id != null) dimsByKey.set(child.id, dim);
    }

    for (f in obj) {
      final dim = dimsByKey.get(f.name) ?? "";
      switch f.value {
        case Number(n):
          out.set(f.name, Number(n, dim));
        case Integer(i):
          out.set(f.name, Number(i.toFloat(), dim));
        case Text(s):
          final v = try QuantityUnits.parseDisplayValue(s, dim);
          out.set(f.name, Number(v, dim));
        case Bool(b):
          out.set(f.name, Boolean(b));
        default:
      }
    }
    return Ok(out);
  }

  static function slugify(label:String):String {
    final lower = label.trim().toLowerCase();
    final chars:Array<String> = [];
    var prevUnderscore = false;
    for (cp in lower.codePoints()) {
      final isAlnum = (cp >= 97 && cp <= 122) || (cp >= 48 && cp <= 57);
      if (isAlnum) {
        chars.push(String.fromCharCode(cp));
        prevUnderscore = false;
      } else if (!prevUnderscore && chars.length > 0) {
        chars.push("_");
        prevUnderscore = true;
      }
    }
    while (chars.length > 0 && chars[chars.length - 1] == "_") {
      chars.pop();
    }
    return chars.join("");
  }

  static function offsetToLineCol(source:String, offset:Int):{line:Int, column:Int} {
    final view = source.view();
    final total = view.byteLength();
    final clamped = if (offset < 0) 0 else if (offset > total) total else offset;
    var line = 1;
    var col = 1;
    for (i in 0...clamped) {
      if (view.byteAt(i) == 10) {
        line++;
        col = 1;
      } else {
        col++;
      }
    }
    return {line: line, column: col};
  }

  static function diagError(code:String, message:String, line:Int, column:Int):JsonValue {
    return diagErrorWithParams(code, message, line, column, "", []);
  }

  static function diagErrorWithParams(code:String, message:String, line:Int, column:Int, partName:String,
      params:Array<JsonValue>):JsonValue {
    return Object(JsonObject.of([
      JsonField("ok", Bool(false)),
      JsonField("name", Text(partName)),
      JsonField("error", Text('Line $line:$column — $message')),
      JsonField("params", List(params)),
      JsonField("program", Null),
      JsonField("bounds", Null),
      JsonField("diagnostics", List([
        Object(JsonObject.of([
          JsonField("severity", Text("error")),
          JsonField("code", Text(code)),
          JsonField("line", Integer(Int64.ofInt(line))),
          JsonField("column", Integer(Int64.ofInt(column))),
          JsonField("message", Text(message))
        ]))
      ]))
    ]));
  }

  static function numJson(v:Float):JsonValue {
    final safe = Math.isFinite(v) ? v : 0.0;
    return Number(safe == 0.0 ? 0.0 : safe);
  }
}
