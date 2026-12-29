package materia.bim.geometry;

import materia.arch.OpeningBlueprint;
import materia.bim.BimSchema;
import materia.bim.core.Opening;
import materia.cad.modeling.Vector;
import materia.cad.parametric.BlueprintCompiler;
import materia.cad.parametric.BlueprintCompiler.CompiledBlueprint;
import materia.cad.parametric.CompiledBlueprintCache;
import materia.cad.parametric.Definition;
import materia.cad.parametric.DefinitionInput;
import materia.cad.parametric.DefinitionOutput;
import materia.cad.parametric.Document;
import materia.cad.parametric.Feature;
import materia.cad.parametric.ParameterKind;
import materia.cad.parametric.QuantityKind;
import materia.cad.parametric.TypedProperty;
import materia.cad.parametric.features.BlockFeature;
import materia.cad.parametric.features.BooleanFeature;
import materia.cad.parametric.features.BooleanOperation;
import materia.cad.parametric.features.CylinderAlongFeature;
import materia.cad.parametric.features.PlaceFeature;
import materia.cad.parametric.features.ToolCollectionFeature;
import materia.component.Blueprint;
import materia.component.Blueprint.BlueprintFeature;
import std.expression.Value;

/** Hosted opening 3D solids compiled exclusively through ADR-006 `BlueprintCompiler`. */
class OpeningDefinition {
  /** Compile an ADR-006 opening `Blueprint` (`archkit.window` or `archkit.door`) into a caller-owned
      CadKit `CompiledBlueprint` via `BlueprintCompiler`, verifying solid geometry and wall-opening port.
      When `cache` is provided, identical blueprints hit the cache and return an independently owned clone. */
  public static function compileBlueprint(blueprint:Blueprint,
      ?cache:CompiledBlueprintCache):Result<CompiledBlueprint, String> {
    if (cache != null) {
      final cached = try cache.getOrCompileOpening(blueprint);
      return Ok(cached.cloneCompiled());
    }
    final openingPort = blueprint.port("opening");
    if (openingPort == null || openingPort.kind != "archkit.wall-opening")
      return Err('Blueprint "${blueprint.componentId}" missing archkit.wall-opening port "opening"');
    final compiled = try BlueprintCompiler.compile(blueprint);
    final vol = compiled.part.volume();
    if (!Math.isFinite(vol) || vol <= 0.0) {
      compiled.close();
      return Err('Compiled opening blueprint "${blueprint.componentId}" has non-positive solid volume');
    }
    if (compiled.port("opening") == null) {
      compiled.close();
      return Err('Compiled opening blueprint "${blueprint.componentId}" did not resolve "opening" port');
    }
    return Ok(compiled);
  }

  /** Bridge a `materia.bim.core.Opening` through `OpeningBlueprint` + `BlueprintCompiler` and install a
      BIM-hostable CadKit `Definition`. */
  public static function fromOpening(document:Document, name:String, opening:Opening, wallDepth:Float,
      ?wallFace:String, ?cache:CompiledBlueprintCache):Result<Definition, String> {
    final bp = try OpeningBlueprint.fromOpening(opening, wallDepth, wallFace);
    return fromBlueprint(document, name, bp, opening, cache);
  }

  /** Compile an ADR-006 opening `Blueprint` via `BlueprintCompiler` and install a reusable,
      BIM-hostable CadKit `Definition` with both `"body"` geometry and `"opening"` wall-cut tool.
      When `cache` is provided, borrows the cached `CompiledBlueprint` without cloning or closing it. */
  public static function fromBlueprint(document:Document, name:String, blueprint:Blueprint,
      ?spec:Opening, ?cache:CompiledBlueprintCache):Result<Definition, String> {
    var ownedCompiled:Null<CompiledBlueprint> = null;
    defer ownedCompiled?.close();
    final compiledInfo = if (cache != null) {
      final cached = try cache.getOrCompileOpening(blueprint);
      {port: cached.port("opening"), hash: cached.blueprintHash};
    } else {
      final fresh = try compileBlueprint(blueprint);
      ownedCompiled = fresh;
      {port: fresh.port("opening"), hash: fresh.blueprintHash};
    };

    final openingPort = compiledInfo.port;
    if (openingPort == null) return Err('Opening blueprint "${blueprint.componentId}" missing resolved "opening" port');

    final width = readBpLength(openingPort.metadata, ["width"]);
    final height = readBpLength(openingPort.metadata, ["height"]);
    final wallDepth = readBpLength(openingPort.metadata, ["wallDepth"]);
    if (width == null || height == null || wallDepth == null || width <= 0.0 || height <= 0.0 || wallDepth <= 0.0)
      return Err('Opening blueprint "${blueprint.componentId}" port "opening" missing positive width/height/wallDepth');

    final portCutBelow = readBpLength(openingPort.metadata, ["cutBelow"]) ?? 0.0;
    final cutBelow = spec == null ? portCutBelow : Math.max(portCutBelow, spec.cutBelow());
    final lintelHeight = readBpLength(openingPort.metadata, ["lintelHeight"]) ?? 0.0;
    final lintelBearing = spec == null ? 0.0 : spec.bearing() * 1.0;
    final gap = spec == null ? 0.0 : spec.installationGap * 1.0;
    final door = isDoorBlueprint(blueprint);

    final features = blueprint.partFeatures();
    if (features == null) {
      return Err('Opening blueprint "${blueprint.componentId}" requires a FeatureGraph body for BIM definitions');
    }

    final transaction = document.hasActiveTransaction() ? null : document.beginTransaction();
    final graph = Document(null, false);
    try {
      final inputs:Array<DefinitionInput> = [];
      final bindings = Map<String, String>();
      function addInput(key:String, value:Float):Void {
        graph.defineTypedParameter(key, value, QuantityKind.Length, "mm");
        bindings.set(key, key);
        inputs.push(DefinitionInput(key, ParameterKind.Length, "mm", value));
      }
      addInput("width", width);
      addInput("height", height);
      addInput("depth", wallDepth);
      final sched = blueprint.facet("archkit.opening-schedule");
      final frameWidth = if (spec != null) spec.frame() else if (sched == null) null else readBpNumber(sched.fields,
        "frameWidth");
      if (frameWidth != null && frameWidth > 0.0) addInput("frameThickness", frameWidth);

      graph.defineTypedParameter("overlap", 1.0, QuantityKind.Length, "mm");
      graph.defineTypedParameter("cutBelow", cutBelow, QuantityKind.Length, "mm");
      graph.defineTypedParameter("installationGap", gap, QuantityKind.Length, "mm");

      final cutter = graph.add(BlockFeature.corner(width + 2.0 * gap, wallDepth + 2.0, height + cutBelow + 2.0 * gap));
      graph.defineExpression("cutWidth", QuantityKind.Length, "mm", "width + 2 * installationGap").bind(cutter.x);
      graph.defineExpression("cutDepth", QuantityKind.Length, "mm", "depth + 2 * overlap").bind(cutter.y);
      graph.defineExpression("cutHeight", QuantityKind.Length, "mm",
        "height + cutBelow + 2 * installationGap").bind(cutter.z);
      var opening:Feature = graph.add(PlaceFeature.offset(cutter, -gap, -1.0, -cutBelow - gap));

      if (lintelHeight > 0.0) {
        graph.defineTypedParameter("lintelHeight", lintelHeight, QuantityKind.Length, "mm");
        graph.defineTypedParameter("lintelBearing", lintelBearing, QuantityKind.Length, "mm");
        final lintelBox = graph.add(BlockFeature.corner(width + 2.0 * lintelBearing, wallDepth + 2.0, lintelHeight));
        graph.defineExpression("lintelSpan", QuantityKind.Length, "mm", "width + 2 * lintelBearing").bind(lintelBox.x);
        graph.parameter("cutDepth").bind(lintelBox.y);
        final lintelSeat = graph.add(PlaceFeature.offset(lintelBox, -lintelBearing, -1.0, height));
        graph.parameter("height").bind(lintelSeat.z);
        opening = graph.add(BooleanFeature(opening, lintelSeat, BooleanOperation.Fuse));
      }

      final bodyOut = switch buildFeatureGraphBody(graph, blueprint.componentId, features) {
        case Ok(out): out;
        case Err(msg):
          graph.close();
          transaction?.cancel();
          return Err(msg);
      };

      final outputs = Map<String, Int>();
      outputs.set("body", bodyOut.feature.id.toInt());
      outputs.set("opening", opening.id.toInt());
      final definition = document.createSubgraphDefinition(name, graph, inputs, [
        DefinitionOutput("body", DefinitionOutput.Geometry),
        DefinitionOutput("opening", DefinitionOutput.Tool)
      ], bindings, outputs);
      definition.setProperty(TypedProperty.token("bim.class", door ? BimSchema.DoorType : BimSchema.WindowType,
        BimSchema.DefinitionClass));
      definition.setProperty(TypedProperty.token("bim.element-class", door ? BimSchema.Door : BimSchema.Window,
        BimSchema.ElementClass));
      definition.setProperty(TypedProperty.text("ifc.ArchKit.BlueprintId", blueprint.componentId));
      definition.setProperty(TypedProperty.text("ifc.ArchKit.BlueprintVersion", blueprint.version));
      definition.setProperty(TypedProperty.text("ifc.ArchKit.BlueprintHash", compiledInfo.hash));
      definition.setProperty(TypedProperty.integer("ifc.ArchKit.InfillCount", bodyOut.infillCount));
      definition.setProperty(TypedProperty.integer("ifc.ArchKit.TrimCount", bodyOut.trimCount));
      definition.setProperty(TypedProperty.integer("ifc.ArchKit.ThresholdCount", bodyOut.thresholdCount));
      definition.setProperty(TypedProperty.integer("ifc.ArchKit.CasingCount", bodyOut.casingCount));

      final ifcFacet = blueprint.facet("archkit.ifc");
      if (ifcFacet != null) {
        final entity = readBpText(ifcFacet.fields, "entity");
        if (entity != null) definition.setProperty(TypedProperty.text("ifc.ArchKit.IfcEntity", entity));
        final op = readBpText(ifcFacet.fields, "operation");
        if (op != null) definition.setProperty(TypedProperty.text("ifc.ArchKit.Operation", op));
      }
      final thermalFacet = blueprint.facet("archkit.thermal");
      if (thermalFacet != null) {
        final uVal = readBpNumber(thermalFacet.fields, "uValue");
        if (uVal != null)
          definition.setProperty(TypedProperty.quantity("ifc.ArchKit.ThermalUValue", QuantityKind.Scalar, uVal, "1"));
      }

      graph.close();
      transaction?.commit();
      return Ok(definition);
    } catch (error:Exception) {
      graph.close();
      transaction?.cancel();
      return Err('Failed to create BIM definition from blueprint "${blueprint.componentId}": ${error.message}');
    }
  }

  /** Whether an evaluated opening `Blueprint` represents a door (`IfcDoor` / `archkit.door`). */
  public static function isDoorBlueprint(blueprint:Blueprint):Bool {
    final ifc = blueprint.facet("archkit.ifc");
    if (ifc != null && readBpText(ifc.fields, "entity") == "IfcDoor") return true;
    final sched = blueprint.facet("archkit.opening-schedule");
    if (sched != null && readBpText(sched.fields, "kind") == "door") return true;
    return blueprint.componentId == "archkit.door";
  }

  static function solidBucket(label:String):Int {
    final key = label.toLowerCase();
    if (key == "glazing" || key.startsWith("glass") || key == "leaf" || key.startsWith("leaf_")) return 4;
    if (key == "sill" || key == "sillboard" || key == "lintel") return 3;
    if (key == "threshold") return 2;
    if (key.startsWith("casing")) return 1;
    return 0;
  }

  static function buildFeatureGraphBody(graph:Document, componentId:String,
      features:std.collections.ReadonlyArray<BlueprintFeature>):Result<{
        feature:Feature,
        casingCount:Int,
        thresholdCount:Int,
        trimCount:Int,
        infillCount:Int
      }, String> {
    if (features.length == 0) return Err('Opening blueprint "$componentId" has no features');
    final byId = Map<String, Feature>();
    final unconsumed:Array<Feature> = [];
    final unconsumedLabels:Array<String> = [];
    var lastSolid:Null<Feature> = null;

    function markConsumed(feat:Feature):Void {
      final idx = unconsumed.indexOf(feat);
      if (idx >= 0) {
        unconsumed.splice(idx, 1);
        unconsumedLabels.splice(idx, 1);
      }
    }

    for (i in 0...features.length) {
      final f = features[i];
      final kind = f.kind.trim().toLowerCase();
      final fields = f.fields;
      final built:Feature = switch kind {
        case "box", "block":
          final sx = readBpLength(fields, ["x", "width"]);
          final sy = readBpLength(fields, ["y", "depth"]);
          final sz = readBpLength(fields, ["z", "height", "length"]);
          if (sx == null || sy == null || sz == null)
            return Err('Opening blueprint "$componentId" box "${f.id}" missing dimensions');
          final align = readBpStringList(fields, "align") ?? [
            BlockFeature.CENTRE,
            BlockFeature.CENTRE,
            BlockFeature.MIN
          ];
          final base = graph.add(BlockFeature(sx, sy, sz, align));
          final ox = readBpLength(fields, ["ox", "origin_x", "cx"]) ?? 0.0;
          final oy = readBpLength(fields, ["oy", "origin_y", "cy"]) ?? 0.0;
          final oz = readBpLength(fields, ["oz", "origin_z", "cz", "zMin"]) ?? 0.0;
          (ox != 0.0 || oy != 0.0 || oz != 0.0) ? graph.add(PlaceFeature.offset(base, ox, oy, oz)) : base;

        case "cylinder":
          final rOpt = readBpLength(fields, ["radius"]);
          final dOpt = readBpLength(fields, ["diameter"]);
          final radius = rOpt ?? (if (dOpt != null) dOpt * 0.5 else null);
          if (radius == null) return Err('Opening blueprint "$componentId" cylinder "${f.id}" missing radius');
          final fromVal = readBpLength(fields, ["from", "zMin"]) ?? 0.0;
          final toOpt = readBpLength(fields, ["to"]);
          final hOpt = readBpLength(fields, ["height", "length"]);
          final toVal = toOpt ?? (if (hOpt != null) fromVal + hOpt else null);
          if (toVal == null) return Err('Opening blueprint "$componentId" cylinder "${f.id}" missing height/to');
          final ox = readBpLength(fields, ["x", "ox", "origin_x"]) ?? 0.0;
          final oy = readBpLength(fields, ["y", "oy", "origin_y"]) ?? 0.0;
          final oz = readBpLength(fields, ["z", "oz", "origin_z"]) ?? 0.0;
          graph.add(CylinderAlongFeature(Vector(ox, oy, oz), Vector.Z(), radius, fromVal, toVal));

        case "cut", "fuse", "add", "union", "common", "intersect", "boolean":
          final opName = kind == "boolean" ? (readBpText(fields, "operation") ?? "fuse") : kind;
          final op = switch opName.toLowerCase() {
            case "fuse", "add", "union": BooleanOperation.Fuse;
            case "cut", "subtract": BooleanOperation.Cut;
            case "common", "intersect": BooleanOperation.Common;
            case other: return Err('Opening blueprint "$componentId" has unknown boolean op "$other"');
          };
          final firstId = readBpText(fields, "first") ?? readBpText(fields, "target");
          final secondId = readBpText(fields, "second") ?? readBpText(fields, "tool");
          final first = firstId != null ? byId.get(firstId) : lastSolid;
          if (first == null) return Err('Opening blueprint "$componentId" boolean "${f.id}" missing target');
          final second:Null<Feature> = if (secondId != null) {
            byId.get(secondId);
          } else {
            final sx = readBpLength(fields, ["x", "width"]);
            final sy = readBpLength(fields, ["y", "depth"]);
            final sz = readBpLength(fields, ["z", "height", "length"]);
            if (sx != null && sy != null && sz != null) {
              final align = readBpStringList(fields, "align") ?? [
                BlockFeature.CENTRE,
                BlockFeature.CENTRE,
                BlockFeature.MIN
              ];
              final toolBase = graph.add(BlockFeature(sx, sy, sz, align));
              final ox = readBpLength(fields, ["ox", "origin_x", "cx"]) ?? 0.0;
              final oy = readBpLength(fields, ["oy", "origin_y", "cy"]) ?? 0.0;
              final oz = readBpLength(fields, ["oz", "origin_z", "cz", "zMin"]) ?? 0.0;
              (ox != 0.0 || oy != 0.0 || oz != 0.0) ? graph.add(PlaceFeature.offset(toolBase, ox, oy, oz)) : toolBase;
            } else {
              null;
            }
          };
          if (second == null) return Err('Opening blueprint "$componentId" boolean "${f.id}" missing tool');
          markConsumed(first);
          markConsumed(second);
          graph.add(BooleanFeature(first, second, op));

        case "place", "translate":
          final srcId = readBpText(fields, "source") ?? readBpText(fields, "target");
          final src = srcId != null ? byId.get(srcId) : lastSolid;
          if (src == null) return Err('Opening blueprint "$componentId" place "${f.id}" missing source');
          final ox = readBpLength(fields, ["x", "ox", "dx"]) ?? 0.0;
          final oy = readBpLength(fields, ["y", "oy", "dy"]) ?? 0.0;
          final oz = readBpLength(fields, ["z", "oz", "dz"]) ?? 0.0;
          markConsumed(src);
          graph.add(PlaceFeature.offset(src, ox, oy, oz));

        default:
          return Err('Opening blueprint "$componentId" has unsupported feature kind "${f.kind}"');
      };

      final label = f.id != "" ? f.id : 'part_$i';
      if (f.id != "") byId.set(f.id, built);
      unconsumed.push(built);
      unconsumedLabels.push(label);
      lastSolid = built;
    }

    if (unconsumed.length == 0) return Err('Opening blueprint "$componentId" produced no solids');
    // Order solids into [frame..., casing..., threshold..., trim..., infill...] for downstream material assignment.
    final ordered:Array<Feature> = [];
    final orderedLabels:Array<String> = [];
    final counts = [0, 0, 0, 0, 0];
    for (bucket in 0...5) {
      for (i in 0...unconsumed.length) {
        if (solidBucket(unconsumedLabels[i]) == bucket) {
          ordered.push(unconsumed[i]);
          orderedLabels.push(unconsumedLabels[i]);
          counts[bucket]++;
        }
      }
    }
    final feature:Feature = ordered.length == 1 ? ordered[0]
      : graph.add(ToolCollectionFeature(ordered, orderedLabels));
    return Ok({
      feature: feature,
      casingCount: counts[1],
      thresholdCount: counts[2],
      trimCount: counts[3],
      infillCount: counts[4]
    });
  }

  static function readBpLength(fields:Map<String, Value>, keys:Array<String>):Null<Float> {
    for (key in keys) {
      final v = fields.get(key);
      if (v == null) continue;
      switch v {
        case Number(n, dim) if (dim == "" || dim == "length"): return n;
        default:
      }
    }
    return null;
  }

  static function readBpNumber(fields:Map<String, Value>, key:String):Null<Float> {
    final v = fields.get(key);
    if (v == null) return null;
    return switch v {
      case Number(n, _): n;
      default: null;
    };
  }

  static function readBpText(fields:Map<String, Value>, key:String):Null<String> {
    final v = fields.get(key);
    if (v == null) return null;
    return switch v {
      case Text(s): s;
      default: null;
    };
  }

  static function readBpStringList(fields:Map<String, Value>, key:String):Null<Array<String>> {
    final v = fields.get(key);
    if (v == null) return null;
    return switch v {
      case List(items):
        final out:Array<String> = [];
        for (item in items) {
          switch item {
            case Text(s): out.push(s);
            default: return null;
          }
        }
        out;
      default: null;
    };
  }
}
