package materia.project.authoring;

import materia.cad.ir.FeatureGraphLowerer;
import materia.cad.ir.PartBodyTable;
import materia.cad.ir.PartBodyTable.PartBodyMetadata;
import materia.component.Blueprint;
import materia.component.Blueprint.BlueprintFacet;
import materia.component.Blueprint.BlueprintPort;
import materia.component.Blueprint.BlueprintPose;
import materia.component.Blueprint.PinnedAssetRef;
import materia.component.Blueprint.TopologyKind;
import materia.component.ComponentContract.ParameterHints;
import materia.component.ComponentDescriptor;
import materia.component.ComponentDescriptor.ComponentSourceKind;
import materia.component.ComponentDescriptor.InputSpec;
import materia.component.ComponentRegistry;
import materia.component.TypeFamily;
import std.document.Block;
import std.document.Document;
import std.expression.Context;
import std.expression.Evaluator;
import std.expression.Units;
import std.expression.Value;
import std.json.JsonValue;
import std.schema.Binding;
import std.schema.BlockHeader;
import std.schema.Hxon;
import std.schema.HxonPath;
import std.schema.Quantity;
import std.schema.Schema;

private struct PurePartParamInput {
  public final header:BlockHeader;
  public final value:Null<JsonValue>;
  public final number:Null<Float>;
  public final description:Null<String>;
  public final export:Bool;
  public final min:Null<Float>;
  public final max:Null<Float>;
  public final choices:Null<Array<String>>;
}

private struct PurePartPortInput {
  public final header:BlockHeader;
  public final kind:String;
  public final anchor:String;
  public final x:Quantity;
  public final y:Quantity;
  public final z:Quantity;
  public final axis:Null<Array<Float>>;
  public final x_axis:Null<Array<Float>>;
  public final body:Null<String>;
  public final feature:Null<String>;
  public final selector:Null<String>;
}

private struct PurePartImportInput {
  public final header:BlockHeader;
  public final asset:String;
  public final sha256:String;
  public final format:String;
  public final origin:Array<Float>;
  public final axis:Null<Array<Float>>;
  public final x_axis:Null<Array<Float>>;
  public final scale:Float;
  public final solid:Int;
  public final body:Null<String>;
  public final material:Null<String>;
  public final export:Null<Bool>;
  public final active:Bool;
}

private struct PurePartBodyInput {
  public final header:BlockHeader;
  public final output:Null<String>;
  public final material:Null<String>;
  public final export:Bool;
  public final active:Bool;
  @:rename("import")
  public final imports:Array<PurePartImportInput>;
  public final datumPlane:Array<JsonValue>;
  public final datumAxis:Array<JsonValue>;
  public final sketch:Array<JsonValue>;
  public final constrained:Array<JsonValue>;
  public final profile:Array<JsonValue>;
  public final block:Array<JsonValue>;
  public final cylinder:Array<JsonValue>;
  public final extrude:Array<JsonValue>;
  public final revolve:Array<JsonValue>;
  public final hole:Array<JsonValue>;
  public final fillet:Array<JsonValue>;
  @:rename("delete_face")
  public final deleteFace:Array<JsonValue>;
  @:rename("offset_face")
  public final offsetFace:Array<JsonValue>;
  public final chamfer:Array<JsonValue>;
  public final boolean:Array<JsonValue>;
  public final linearPattern:Array<JsonValue>;
  public final circularPattern:Array<JsonValue>;
  public final mirror:Array<JsonValue>;
  public final shell:Array<JsonValue>;
  public final draft:Array<JsonValue>;
  public final sweep:Array<JsonValue>;
  public final loft:Array<JsonValue>;
  public final helix:Array<JsonValue>;
  public final rib:Array<JsonValue>;
  public final thread:Array<JsonValue>;
  public final split:Array<JsonValue>;
  public final sheetBase:Array<JsonValue>;
  public final sheetFlange:Array<JsonValue>;
  public final sheetCut:Array<JsonValue>;
  public final sheetHem:Array<JsonValue>;
  public final sheetJog:Array<JsonValue>;
  public final sheetRip:Array<JsonValue>;
  public final sheetCorner:Array<JsonValue>;
}

private struct PurePartFacetInput {
  public final header:BlockHeader;
  public final value:Null<String>;
  public final key:Null<String>;
  public final text:Null<String>;
  public final number:Null<Float>;
}

private struct PurePartSchemaInput {
  public final header:BlockHeader;
  public final length_unit:String;
  public final output:Null<String>;
  public final material:Null<String>;
  public final description:Null<String>;
  public final param:Array<PurePartParamInput>;
  public final port:Array<PurePartPortInput>;
  @:rename("import")
  public final imports:Array<PurePartImportInput>;
  public final facet:Array<PurePartFacetInput>;
  public final datumPlane:Array<JsonValue>;
  public final datumAxis:Array<JsonValue>;
  public final body:Array<PurePartBodyInput>;
  public final combine:Array<JsonValue>;
  public final sketch:Array<JsonValue>;
  public final constrained:Array<JsonValue>;
  public final profile:Array<JsonValue>;
  public final block:Array<JsonValue>;
  public final cylinder:Array<JsonValue>;
  public final extrude:Array<JsonValue>;
  public final revolve:Array<JsonValue>;
  public final hole:Array<JsonValue>;
  public final fillet:Array<JsonValue>;
  @:rename("delete_face")
  public final deleteFace:Array<JsonValue>;
  @:rename("offset_face")
  public final offsetFace:Array<JsonValue>;
  public final chamfer:Array<JsonValue>;
  public final boolean:Array<JsonValue>;
  public final linearPattern:Array<JsonValue>;
  public final circularPattern:Array<JsonValue>;
  public final mirror:Array<JsonValue>;
  public final shell:Array<JsonValue>;
  public final draft:Array<JsonValue>;
  public final sweep:Array<JsonValue>;
  public final loft:Array<JsonValue>;
  public final helix:Array<JsonValue>;
  public final rib:Array<JsonValue>;
  public final thread:Array<JsonValue>;
  public final split:Array<JsonValue>;
  public final sheetBase:Array<JsonValue>;
  public final sheetFlange:Array<JsonValue>;
  public final sheetCut:Array<JsonValue>;
  public final sheetHem:Array<JsonValue>;
  public final sheetJog:Array<JsonValue>;
  public final sheetRip:Array<JsonValue>;
  public final sheetCorner:Array<JsonValue>;
}

private typedef ExportedParam = {
  final name:String;
  final blockKey:String;
  final fieldName:String;
  final dimension:Null<String>;
  final defaultValue:Null<Value>;
}

typedef PurePartInterfaceParam = {
  final id:Null<String>;
  final name:String;
  final label:String;
  final blockKey:String;
}

typedef PurePartInterface = {
  final exportedParams:Array<PurePartInterfaceParam>;
  final exportedParamIds:Array<String>;
  final hasBasePort:Bool;
  final ports:Array<BlueprintPort>;
}

/**
 * Canonical pure-data (zero-OCCT, Wasm-GC safe) self-describing `.part.hxon` component loader
 * implementing ADR-006.
 *
 * Reads a `.part.hxon` document directly against `parametric.schema.hxon`, extracts exported
 * `param` blocks as `InputSpec`s, `port` blocks as `DatumFrame` or `TopologyAnchor`
 * `BlueprintPort`s, `facet` blocks as `BlueprintFacet`s, and active `import` blocks as
 * `PinnedAssetRef`s, and constructs a kernel-free `ComponentDescriptor` producing pure-data
 * `Blueprint`s (`BlueprintBody.Part(HxonSource(...))`).
 */
class PurePartComponent {
  static final partSchema = switch Schema.parse(Embed.text("../../../../cad/schemas/parametric.schema.hxon")) {
    case Ok(s): s;
    case Err(e): throw Exception('Invalid parametric.schema.hxon: $e');
  };

  /**
   * Read the self-describing component interface of a `.part.hxon` source string without running OCCT.
   *
   * Returns exported parameter descriptors/IDs, whether a `"base"` datum port exists, and all declared ports.
   */
  public static function readInterface(source:String):Result<PurePartInterface, String> {
    final ctx = Units.metricMm();
    final baseDoc = try Document.parse(source).mapErr(e -> e.describe(source));
    if (baseDoc.roots.length != 1 || baseDoc.roots[0].kind != "part")
      return Err("Expected one part root block");
    final baseBinding = try Hxon.bindDocument<PurePartSchemaInput>(baseDoc, partSchema, ctx, HxonPath.blockPath);
    final basePart = baseBinding.value;

    final exportedParams:Array<PurePartInterfaceParam> = [];
    final exportedParamIds:Array<String> = [];
    final seenNames = Map<String, Bool>();

    for (p in basePart.param) {
      if (!p.export) continue;
      final label = headerLabel(p.header);
      final name = HxonPath.slug(label);
      if (seenNames.exists(name)) return Err('Part exports duplicate parameter "$name"');
      seenNames.set(name, true);
      final blockKey = p.header.id ?? ("param." + name);
      exportedParams.push({
        id: p.header.id,
        name: name,
        label: label,
        blockKey: blockKey
      });
      exportedParamIds.push(blockKey);
    }

    final ports = try extractTypedPorts(basePart.port);
    final hasBasePort = ports.exists(port -> port.name == "base" && port.anchor.match(DatumFrame(_)));
    return Ok({
      exportedParams: exportedParams,
      exportedParamIds: exportedParamIds,
      hasBasePort: hasBasePort,
      ports: ports
    });
  }

  /**
   * Parse a `.part.hxon` source string into a neutral `ComponentDescriptor` without running OCCT. `sourcePath` is the
   * file it was read from.
   */
  public static function describe(documentId:String, source:String, version:String = "1.0.0",
      ?sourcePath:String):Result<ComponentDescriptor, String> {
    final trimmedId = documentId.trim();
    if (trimmedId == "") return Err("PurePartComponent documentId must not be empty");
    final trimmedVersion = version.trim();
    if (trimmedVersion == "") return Err('PurePartComponent "$trimmedId" version must not be empty');

    final ctx = Units.metricMm();
    final baseDoc = try Document.parse(source).mapErr(e -> e.describe(source));
    if (baseDoc.roots.length != 1 || baseDoc.roots[0].kind != "part")
      return Err('Part "$trimmedId" expected one part root block');
    final baseBinding = try Hxon.bindDocument<PurePartSchemaInput>(baseDoc, partSchema, ctx, HxonPath.blockPath);
    final input = baseBinding.value;
    final root = baseDoc.roots[0];

    final activeAssets = try extractActiveAssets(trimmedId, input);
    final sourceKind = (activeAssets.length > 0 && !hasNonImportModelingFeature(input))
      ? ComponentSourceKind.PinnedAsset
      : ComponentSourceKind.HxonPart;

    final inputSpecs:Array<InputSpec> = [];
    final exported:Array<ExportedParam> = [];
    final seenNames = Map<String, Bool>();
    final paramBlocks = [for (child in root.children) if (child.kind == "param") child];

    for (i in 0...input.param.length) {
      final param = input.param[i];
      if (!param.export) continue;
      final block = paramBlocks[i];
      final label = headerLabel(param.header);
      final name = HxonPath.slug(label);
      if (seenNames.exists(name)) return Err('Part "$trimmedId" exports duplicate parameter "$name"');
      seenNames.set(name, true);

      final blockKey = block.id ?? HxonPath.blockPath(block);
      final hasValue = block.field("value") != null;
      final hasNumber = block.field("number") != null;
      final fieldName = if (hasValue) "value" else if (hasNumber) "number" else "value";

      var inputType = "Any";
      var defaultValue:Null<Value> = null;
      var unit:Null<String> = null;
      var dimension:Null<String> = null;

      if (hasValue || hasNumber) {
        final prefix = baseBinding.key(block) ?? HxonPath.blockPath(block);
        final resolved = try baseBinding.model.resolve(prefix + "." + fieldName);
        switch resolved {
          case Number(amount, dim) if (dim != ""):
            inputType = "quantity:" + dim;
            defaultValue = Number(amount, dim);
            unit = Units.canonicalSuffix(ctx, dim);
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
          case Nil:
            inputType = "Any";
            defaultValue = null;
          default:
            return Err('Exported parameter "$name" in "$trimmedId" has unsupported value type');
        }
      }

      final hints = ParameterHints(param.choices ?? [], param.min, param.max, false);
      inputSpecs.push(InputSpec(name, inputType, defaultValue, unit, hints, param.description ?? "",
        defaultValue == null));
      exported.push({
        name: name,
        blockKey: blockKey,
        fieldName: fieldName,
        dimension: dimension,
        defaultValue: defaultValue
      });
    }

    // Validate ports eagerly so malformed port definitions fail at describe() time.
    _ = try extractTypedPorts(input.port);

    final partLabel = input.header.labels.length > 0 ? input.header.labels[0] : trimmedId;
    final descriptor = ComponentDescriptor({
      id: trimmedId,
      label: partLabel,
      version: trimmedVersion,
      sourceKind: sourceKind,
      sourcePath: sourcePath
    }, inputSpecs, [],
      (resolved, _host) -> buildBlueprint(trimmedId, trimmedVersion, baseBinding, exported, resolved, ctx));
    return Ok(descriptor);
  }

  /** Port metadata key naming the body a port is on, for a port that says so. */
  static inline final PORT_BODY = "body";

  static inline final PART_SUFFIX = ".part.hxon";

  /**
   * Resolve a component reference against `registry`. `"<component>#<body>"` is one body of a multi-body part, with
   * the inputs of the whole part; the component may be given as its file, `"enclosure.part.hxon#lid"`. The result has
   * `reference` as its ID. A reference without a body resolves as `ComponentRegistry.resolve` does.
   */
  public static function resolveReference(registry:ComponentRegistry, reference:String,
      ?version:String):Result<ComponentDescriptor, String> {
    final parts = reference.splitOnceLast("#");
    if (parts == null || registry.has(reference, version)) return registry.resolve(reference, version);
    final body = try PartBodyTable.parseName(parts.after).mapErr(reason -> 'Component "$reference": $reason');
    final file = parts.before.trim();
    final stem = file.endsWith(PART_SUFFIX) && !registry.has(file, version) ? file.splitOnceLast(PART_SUFFIX) : null;
    final id = stem?.before ?? file;
    return Ok(bodyDescriptor(try registry.resolve(id, version), body, reference));
  }

  /** The component that is body `bodyName` of the multi-body part `master`. */
  public static function bodyDescriptor(master:ComponentDescriptor, bodyName:String,
      ?id:String):ComponentDescriptor {
    return ComponentDescriptor({
      id: id ?? master.id + "#" + bodyName,
      label: '${master.label} ($bodyName)',
      version: master.version,
      sourceKind: master.sourceKind,
      sourcePath: master.sourcePath
    }, [for (item in master.inputs) item], [for (item in master.hostInputs) item],
      (inputs, host) -> bodyBlueprint(try master.build(inputs, host), bodyName),
      (inputs, host) -> master.describe(inputs, host));
  }

  /**
   * The blueprint of body `bodyName` of a multi-body part: its solid, material and ports. A port belongs to the body
   * it names, or else to every body its feature is part of; one without either is on every body. So is a port that
   * names just a feature when only the B-Rep compiler can follow the part, as with sketch arcs or sheet metal.
   */
  public static function bodyBlueprint(master:Blueprint, bodyName:String):Result<Blueprint, String> {
    final owner = 'Component "${master.componentId}#$bodyName"';
    final hxon = master.hxonSource();
    if (hxon == null) return Err('$owner: only a .part.hxon part has named bodies');
    final all = try FeatureGraphLowerer.tryLowerSource(hxon.source, hxon.params, null, null, null, true)
      .mapErr(reason -> '$owner: $reason');
    var metadata:Null<PartBodyMetadata> = null;
    var features:Null<Map<String, Bool>> = null;
    if (all != null) {
      final own = try all.forBody(bodyName).mapErr(reason -> '$owner: $reason');
      metadata = own.bodies[0].metadata;
      final ids = Map<String, Bool>();
      for (feature in own.features) ids.set(feature.id, true);
      features = ids;
    } else {
      // Only the B-Rep compiler can follow this part's history, but its `body` blocks are still readable.
      metadata = try declaredBody(hxon.source, bodyName).mapErr(reason -> '$owner: $reason');
    }
    if (metadata?.export == false) return Err('$owner is a construction body, which the part does not export');

    final ports = [for (port in master.ports) if (isOnBody(port, bodyName, features)) port];
    final facets = [for (facet in master.facets) facet];
    final material = metadata?.material;
    if (material != null) {
      final at = facets.findIndex(facet -> facet.kind == MATERIAL_FACET);
      final named = BlueprintFacet(MATERIAL_FACET, ["value" => Text(material)]);
      if (at < 0) facets.push(named) else facets[at] = named;
    }
    return Ok(Blueprint(master.componentId + "#" + bodyName, master.version,
      Blueprint.hxonBody(hxon.documentId, hxon.source, hxon.params, bodyName), ports, facets, master.findings,
      master.assets));
  }

  static inline final MATERIAL_FACET = "materialkit.material";

  static function declaredBody(source:String, bodyName:String):Result<Null<PartBodyMetadata>, String> {
    final doc = try Document.parse(source).mapErr(e -> e.describe(source));
    final binding = try Hxon.bindDocument<PurePartSchemaInput>(doc, partSchema, Units.metricMm(), HxonPath.blockPath);
    return Ok(PartBodyTable.declared(doc.roots[0], block -> binding.key(block) ?? HxonPath.blockPath(block),
      binding.model).get(bodyName));
  }

  static function isOnBody(port:BlueprintPort, bodyName:String, features:Null<Map<String, Bool>>):Bool {
    if (port.metadata.get(PORT_BODY) is Text(name)) return name == bodyName;
    return switch port.anchor {
      case TopologyAnchor(target) if (features != null && target.feature != ""): features.exists(target.feature);
      default: true;
    };
  }

  /** Extract and validate all `port` blocks on a validated `part` root block. */
  public static function extractPorts(root:Block, model:Evaluator):Result<Array<BlueprintPort>, String> {
    final keys = evaluatorKeys(root);
    final result:Array<BlueprintPort> = [];
    final seen = Map<String, Bool>();
    for (block in root.children) {
      if (block.kind != "port") continue;
      final name = labelOf(block);
      if (seen.exists(name)) return Err('Duplicate port "$name"');
      seen.set(name, true);
      final prefix = keys.get(block) ?? HxonPath.blockPath(block);
      final kind = resolveOptionalString(model, block, prefix, "kind") ?? "cadkit.frame";
      final anchor = resolveOptionalString(model, block, prefix, "anchor") ?? "datum";
      result.push(try buildPort({
        name: name,
        kind: kind,
        anchor: anchor,
        ox: resolveFloatDefault(model, prefix + ".x", 0.0),
        oy: resolveFloatDefault(model, prefix + ".y", 0.0),
        oz: resolveFloatDefault(model, prefix + ".z", 0.0),
        axis: resolveFloatList(model, block, prefix, "axis"),
        xAxis: resolveFloatList(model, block, prefix, "x_axis"),
        body: resolveOptionalString(model, block, prefix, "body"),
        feature: resolveOptionalString(model, block, prefix, "feature"),
        selector: resolveOptionalString(model, block, prefix, "selector")
      }));
    }
    return Ok(result);
  }

  static function extractTypedPorts(ports:Array<PurePartPortInput>):Result<Array<BlueprintPort>, String> {
    final result:Array<BlueprintPort> = [];
    final seen = Map<String, Bool>();
    for (port in ports) {
      final name = headerLabel(port.header);
      if (seen.exists(name)) return Err('Duplicate port "$name"');
      seen.set(name, true);
      result.push(try buildPort({
        name: name,
        kind: port.kind,
        anchor: port.anchor,
        ox: port.x.amount,
        oy: port.y.amount,
        oz: port.z.amount,
        axis: port.axis,
        xAxis: port.x_axis,
        body: port.body,
        feature: port.feature,
        selector: port.selector
      }));
    }
    return Ok(result);
  }

  static function buildPort(spec:PortSpec):Result<BlueprintPort, String> {
    final metadata = Map<String, Value>();
    if (spec.body != null) metadata.set(PORT_BODY, Text(try PartBodyTable.parseName(spec.body)));
    return switch spec.anchor {
      case "datum":
        final pose = try datumPose(spec.name, spec.ox, spec.oy, spec.oz, spec.axis, spec.xAxis);
        Ok(BlueprintPort.datum(spec.name, spec.kind, pose, metadata));
      case "face", "edge", "axis":
        final selector = spec.selector;
        if (selector == null || selector.trim() == "")
          return Err('Topology port "${spec.name}" requires a non-empty selector');
        final topoKind = switch spec.anchor {
          case "face": TopologyKind.Face;
          case "edge": TopologyKind.Edge;
          default: TopologyKind.Axis;
        };
        Ok(BlueprintPort.topology(spec.name, spec.kind, spec.feature ?? "", topoKind, selector.trim(), metadata));
      default:
        Err('Port "${spec.name}" has unsupported anchor "${spec.anchor}"');
    };
  }

  static function buildBlueprint(documentId:String, version:String,
      baseBinding:Binding<PurePartSchemaInput>, exported:Array<ExportedParam>, resolved:Map<String, Value>,
      ctx:Context):Result<Blueprint, String> {
    var currentDoc = baseBinding.document;
    final effectiveParams = Map<String, Value>();
    final unitFn = (dim:String) -> Units.canonicalSuffix(ctx, dim);

    for (entry in exported) {
      final raw = resolved.get(entry.name);
      if (raw == null) continue;
      final coerced = coerceValue(raw, entry.dimension);
      effectiveParams.set(entry.name, coerced);
      if (entry.defaultValue == null || !valuesEqual(coerced, entry.defaultValue)) {
        final encoded = try TypeFamily.encode(coerced, unitFn);
        final block = findBlock(currentDoc, entry.blockKey);
        if (block == null) return Err('Unknown param block "${entry.blockKey}" in "$documentId"');
        currentDoc = switch currentDoc.setField(block, entry.fieldName, encoded) {
          case Ok(next): next;
          case Err(problem): return Err(problem.describe(currentDoc.source));
        };
      }
    }

    final bound = currentDoc == baseBinding.document ? baseBinding : try baseBinding.rebind(currentDoc);
    final input = bound.value;
    final ports = try extractTypedPorts(input.port);
    final facets = extractFacets(input.facet);
    final assets = try extractActiveAssets(documentId, input);
    final body = Blueprint.hxonBody(documentId, currentDoc.source, effectiveParams);

    return Ok(Blueprint(documentId, version, body, ports, facets, [], assets));
  }

  static function extractActiveAssets(documentId:String,
      input:PurePartSchemaInput):Result<Array<PinnedAssetRef>, String> {
    final rawImports:Array<PurePartImportInput> = [];
    for (imp in input.imports) {
      if (imp.active) rawImports.push(imp);
    }
    for (body in input.body) {
      if (!body.active) continue;
      for (imp in body.imports) {
        if (imp.active) rawImports.push(imp);
      }
    }
    final result:Array<PinnedAssetRef> = [];
    for (imp in rawImports) {
      final label = headerLabel(imp.header);
      final asset = imp.asset.trim();
      if (asset == "") return Err('Part "$documentId" import "$label" requires a non-empty asset path');
      final sha = imp.sha256.trim().toLowerCase();
      if (sha == "") return Err('Part "$documentId" import "$label" requires a non-empty sha256 digest');
      final fmt = switch imp.format.trim().toLowerCase() {
        case "step", "stp": "step";
        case "brep": "brep";
        case "stl": "stl";
        default: return Err('Part "$documentId" import "$label" has unsupported format "${imp.format}"');
      };
      if (!Math.isFinite(imp.scale) || imp.scale <= 1e-12) {
        return Err('Part "$documentId" import "$label" scale must be finite and positive');
      }
      if (imp.solid < -1) {
        return Err('Part "$documentId" import "$label" solid index must be >= -1');
      }
      if (imp.origin.length != 3 || !Math.isFinite(imp.origin[0]) || !Math.isFinite(imp.origin[1])
        || !Math.isFinite(imp.origin[2])) {
        return Err('Part "$documentId" import "$label" origin requires 3 finite components');
      }
      _ = try datumPose('import "$label"', imp.origin[0], imp.origin[1], imp.origin[2], imp.axis, imp.x_axis);
      result.push(PinnedAssetRef(asset, sha, fmt));
    }
    return Ok(result);
  }

  static function hasNonImportModelingFeature(input:PurePartSchemaInput):Bool {
    if (input.sketch.length > 0 || input.constrained.length > 0 || input.profile.length > 0
      || input.block.length > 0 || input.cylinder.length > 0 || input.extrude.length > 0
      || input.revolve.length > 0 || input.hole.length > 0 || input.fillet.length > 0
      || input.chamfer.length > 0 || input.boolean.length > 0 || input.linearPattern.length > 0
      || input.circularPattern.length > 0 || input.mirror.length > 0 || input.shell.length > 0
      || input.draft.length > 0 || input.sweep.length > 0 || input.loft.length > 0
      || input.helix.length > 0 || input.rib.length > 0 || input.thread.length > 0
      || input.split.length > 0 || input.sheetBase.length > 0 || input.sheetFlange.length > 0
      || input.sheetCut.length > 0 || input.sheetHem.length > 0 || input.sheetJog.length > 0
      || input.sheetRip.length > 0 || input.sheetCorner.length > 0 || input.deleteFace.length > 0
      || input.offsetFace.length > 0) {
      return true;
    }
    for (body in input.body) {
      if (!body.active) continue;
      if (body.sketch.length > 0 || body.constrained.length > 0 || body.profile.length > 0
        || body.block.length > 0 || body.cylinder.length > 0 || body.extrude.length > 0
        || body.revolve.length > 0 || body.hole.length > 0 || body.fillet.length > 0
        || body.chamfer.length > 0 || body.boolean.length > 0 || body.linearPattern.length > 0
        || body.circularPattern.length > 0 || body.mirror.length > 0 || body.shell.length > 0
        || body.draft.length > 0 || body.sweep.length > 0 || body.loft.length > 0
        || body.helix.length > 0 || body.rib.length > 0 || body.thread.length > 0
        || body.split.length > 0 || body.sheetBase.length > 0 || body.sheetFlange.length > 0
        || body.sheetCut.length > 0 || body.sheetHem.length > 0 || body.sheetJog.length > 0
        || body.sheetRip.length > 0 || body.sheetCorner.length > 0 || body.deleteFace.length > 0
        || body.offsetFace.length > 0) {
        return true;
      }
    }
    return false;
  }

  static function findBlock(doc:Document, key:String):Null<Block> {
    final byId = doc.byId(key);
    if (byId != null) return byId;
    for (child in doc.roots[0].children) {
      if (HxonPath.blockPath(child) == key) return child;
    }
    return null;
  }

  static function extractFacets(facets:Array<PurePartFacetInput>):Array<BlueprintFacet> {
    final result:Array<BlueprintFacet> = [];
    for (facet in facets) {
      final kind = headerLabel(facet.header);
      final fields = Map<String, Value>();
      if (facet.value != null) fields.set("value", Text(facet.value));
      if (facet.key != null && facet.text != null && facet.number == null) {
        fields.set(facet.key, Text(facet.text));
      } else if (facet.key != null && facet.number != null && facet.text == null) {
        fields.set(facet.key, Number(facet.number, ""));
      } else {
        if (facet.key != null) fields.set("key", Text(facet.key));
        if (facet.text != null) fields.set("text", Text(facet.text));
        if (facet.number != null) fields.set("number", Number(facet.number, ""));
      }
      result.push(BlueprintFacet(kind, fields));
    }
    return result;
  }

  static function datumPose(portName:String, ox:Float, oy:Float, oz:Float, axisList:Null<Array<Float>>,
      xAxisList:Null<Array<Float>>):Result<BlueprintPose, String> {
    final z = axisList == null ? [0.0, 0.0, 1.0] : try parseUnitVec(axisList, 'port "$portName" axis');
    var x:Array<Float>;
    if (xAxisList != null) {
      final rawX = try parseUnitVec(xAxisList, 'port "$portName" x_axis');
      final d = dot3(rawX, z);
      final proj = [rawX[0] - z[0] * d, rawX[1] - z[1] * d, rawX[2] - z[2] * d];
      final len = len3(proj);
      if (len < 1e-6) return Err('port "$portName" x_axis must not be parallel to axis');
      x = [proj[0] / len, proj[1] / len, proj[2] / len];
    } else if (axisList == null) {
      x = [1.0, 0.0, 0.0];
    } else {
      final ax = Math.abs(z[0]);
      final ay = Math.abs(z[1]);
      final az = Math.abs(z[2]);
      final seed = if (ax <= ay && ax <= az) [1.0, 0.0, 0.0] else if (ay <= az) [0.0, 1.0, 0.0] else [0.0, 0.0, 1.0];
      final d = dot3(seed, z);
      final proj = [seed[0] - z[0] * d, seed[1] - z[1] * d, seed[2] - z[2] * d];
      final len = len3(proj);
      x = [proj[0] / len, proj[1] / len, proj[2] / len];
    }
    final rawY = cross3(z, x);
    final yLen = len3(rawY);
    final y = [rawY[0] / yLen, rawY[1] / yLen, rawY[2] / yLen];
    final pose = BlueprintPose(ox, oy, oz, x[0], x[1], x[2], y[0], y[1], y[2], z[0], z[1], z[2]);
    if (!pose.isValid()) return Err('port "$portName" produced an invalid datum frame');
    return Ok(pose);
  }

  static function parseUnitVec(values:Array<Float>, owner:String):Result<Array<Float>, String> {
    if (values.length != 3) return Err('$owner requires exactly 3 components');
    for (v in values) {
      if (!Math.isFinite(v)) return Err('$owner components must be finite');
    }
    final len = len3(values);
    if (len < 1e-12) return Err('$owner must not be zero');
    return Ok([values[0] / len, values[1] / len, values[2] / len]);
  }

  static function dot3(a:Array<Float>, b:Array<Float>):Float return a[0] * b[0] + a[1] * b[1] + a[2] * b[2];

  static function len3(v:Array<Float>):Float return Math.sqrt(dot3(v, v));

  static function cross3(a:Array<Float>, b:Array<Float>):Array<Float>
    return [a[1] * b[2] - a[2] * b[1], a[2] * b[0] - a[0] * b[2], a[0] * b[1] - a[1] * b[0]];

  static function resolveOptionalString(model:Evaluator, block:Block, prefix:String, key:String):Null<String> {
    if (block.field(key) == null && !model.hasBinding(prefix + "." + key)) return null;
    return switch model.resolve(prefix + "." + key) {
      case Ok(Text(s)): s;
      default: null;
    };
  }

  static function resolveFloatDefault(model:Evaluator, key:String, fallback:Float):Float {
    return switch model.resolve(key) {
      case Ok(Number(n, _)): n;
      default: fallback;
    };
  }

  static function resolveFloatList(model:Evaluator, block:Block, prefix:String, key:String):Null<Array<Float>> {
    if (block.field(key) == null && !model.hasBinding(prefix + "." + key)) return null;
    return switch model.resolve(prefix + "." + key) {
      case Ok(List(items)):
        final out:Array<Float> = [];
        for (item in items) {
          if (item is Number(n, _)) out.push(n);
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

  static function evaluatorKeys(root:Block):Map<Block, String> {
    final nodes = [root];
    final prefixes:Array<String> = [];
    final sharing = Map<String, Int>();
    var index = 0;
    while (index < nodes.length) {
      final node = nodes[index++];
      final prefix = HxonPath.blockPath(node);
      prefixes.push(prefix);
      sharing.set(prefix, (sharing.get(prefix) ?? 0) + 1);
      for (child in node.children) nodes.push(child);
    }
    final keys = Map<Block, String>();
    final order = Map<String, Int>();
    for (i in 0...nodes.length) {
      final prefix = prefixes[i];
      if (sharing.get(prefix) == 1) {
        keys.set(nodes[i], prefix);
      } else {
        final place = (order.get(prefix) ?? 0) + 1;
        order.set(prefix, place);
        keys.set(nodes[i], '$prefix~$place');
      }
    }
    return keys;
  }

  static function headerLabel(header:BlockHeader):String
    return header.labels.length > 0 ? header.labels[0] : (header.id ?? header.kind);

  static function labelOf(block:Block):String
    return block.labels.length > 0 ? block.labels[0] : (block.id ?? block.kind);
}

private typedef PortSpec = {
  name:String,
  kind:String,
  anchor:String,
  ox:Float,
  oy:Float,
  oz:Float,
  axis:Null<Array<Float>>,
  xAxis:Null<Array<Float>>,
  body:Null<String>,
  feature:Null<String>,
  selector:Null<String>
}
