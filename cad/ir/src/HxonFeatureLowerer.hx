package materia.cad.ir;

import materia.cad.ir.FeatureGraphLowerer.LoweredPlane3D;
import materia.cad.ir.FeatureGraphLowerer.LoweredProfile2D;
import materia.cad.ir.FeatureGraphLowerer.PartGeometry;
import materia.cad.ir.FeatureGraphProgram.FeatureGraphBounds;
import materia.cad.ir.FeatureGraphProgram.FeatureGraphImportedMesh;
import materia.cad.ir.HxonLowererValues.HxonBlockEntry;
import materia.cad.ir.HxonLowererValues.HxonBoxTrackMeta;
import materia.cad.ir.HxonLowererValues.HxonCylTrackMeta;
import materia.cad.ir.HxonLowererValues.HxonDatumAxis;
import materia.cad.ir.HxonLowererValues.HxonExtrudeCapMeta;
import materia.cad.ir.HxonLowererValues.HxonLoweredPath3D;
import materia.cad.ir.HxonSheetLowerer.LoweredSheetModel;
import materia.cad.ir.PartBodyTable.PartBodyScope;
import materia.cad.ir.PartBodyTable.SplitBodyNames;
import materia.component.Blueprint.BlueprintFeature;
import std.document.Block;
import std.expression.Evaluator;
import std.expression.Value;

/** Inputs required to initialize `HxonLowererState`. */
typedef HxonLowererStateInit = {
  eval:Evaluator,
  profileOf:(String) -> Null<LoweredProfile2D>,
  pathOf:(String) -> Null<HxonLoweredPath3D>,
  profileSupportLookup:Map<String, String>,
  loweredFeatures:Array<BlueprintFeature>,
  idByRef:Map<String, String>,
  boxMetaById:Map<String, HxonBoxTrackMeta>,
  cylMetaById:Map<String, HxonCylTrackMeta>,
  consumed:Map<String, Bool>,
  resolveRef:(Null<String>) -> Null<String>,
  resolveDatumPlaneRef:(String) -> Null<LoweredPlane3D>,
  resolveDatumAxisRef:(String) -> Null<HxonDatumAxis>,
  bodies:PartBodyTable,
  ?importedMeshesBySha:Map<String, FeatureGraphImportedMesh>,
  ?geometry:PartGeometry
}

/** Shared lowering state passed across 3D feature lowerer helpers during a document pass. */
class HxonLowererState {
  /** Where the feature being lowered works, and the solid it takes, if any. */
  public var scope:PartBodyScope = PartBodyScope();
  public var inputId:Null<String> = null;
  /** The feature and names of the negative half, when the feature being lowered keeps both. */
  public var negativeHalf:Null<{id:String, names:SplitBodyNames}> = null;
  public final bodies:PartBodyTable;
  public final importedMeshes:Array<FeatureGraphImportedMesh>;
  public final importedMeshIndexByKey:Map<String, Int> = Map();
  public final sheetMetaById:Map<String, LoweredSheetModel> = Map();
  public final extrudeCapMetaById:Map<String, HxonExtrudeCapMeta> = Map();
  public final eval:Evaluator;
  /** The profile of a sketch block, solving the sketch if that has not been done. */
  public final profileOf:(String) -> Null<LoweredProfile2D>;
  public final pathOf:(String) -> Null<HxonLoweredPath3D>;
  public final profileSupportLookup:Map<String, String>;
  public final loweredFeatures:Array<BlueprintFeature>;
  public final idByRef:Map<String, String>;
  public final boxMetaById:Map<String, HxonBoxTrackMeta>;
  public final cylMetaById:Map<String, HxonCylTrackMeta>;
  public final consumed:Map<String, Bool>;
  public final resolveRef:(Null<String>) -> Null<String>;
  public final resolveDatumPlaneRef:(String) -> Null<LoweredPlane3D>;
  public final resolveDatumAxisRef:(String) -> Null<HxonDatumAxis>;
  public final importedMeshesBySha:Null<Map<String, FeatureGraphImportedMesh>>;
  /** When set, features are named as in the part document. */
  public final geometry:Null<PartGeometry>;

  public function new(init:HxonLowererStateInit) {
    this.eval = init.eval;
    this.profileOf = init.profileOf;
    this.pathOf = init.pathOf;
    this.profileSupportLookup = init.profileSupportLookup;
    this.loweredFeatures = init.loweredFeatures;
    this.idByRef = init.idByRef;
    this.boxMetaById = init.boxMetaById;
    this.cylMetaById = init.cylMetaById;
    this.consumed = init.consumed;
    this.resolveRef = init.resolveRef;
    this.resolveDatumPlaneRef = init.resolveDatumPlaneRef;
    this.resolveDatumAxisRef = init.resolveDatumAxisRef;
    this.importedMeshesBySha = init.importedMeshesBySha;
    this.geometry = init.geometry;
    this.importedMeshes = init.geometry?.importedMeshes() ?? [];
    this.bodies = init.bodies;
  }

  /**
   * The solid the current operation works on: the one its `field` names, or else the current solid of the body it
   * works in. Null when the reference or the body is unknown, or they disagree.
   */
  public function solidInput(node:Block, field:String):Null<String> {
    final refId = refInput(node, field);
    if (refId == null && hasRef(node, field)) return null;
    return take(bodies.select(scope, refId));
  }

  /** `solidInput` for a split that keeps both halves, whose `body` may name the positive one. */
  public function splitInput(node:Block):Null<String> {
    final refId = refInput(node, "target");
    if (refId == null && hasRef(node, "target")) return null;
    return take(bodies.selectForSplit(scope, refId));
  }

  /** Whether `field` holds a reference; an empty one counts as absent. */
  public static function hasRef(node:Block, field:String):Bool
    return node.field(field) != null && HxonLowererValues.fieldRefId(node, field) != "";

  function refInput(node:Block, field:String):Null<String>
    return hasRef(node, field) ? resolveRef(HxonLowererValues.fieldRefId(node, field)) : null;

  function take(selected:Result<String, String>):Null<String> {
    return switch selected {
      case Ok(id):
        inputId = id;
        id;
      case Err(_): null;
    };
  }

  /** Whether faces must be named exactly as `DocumentHxon` names them. */
  public function documentNames():Bool return geometry?.requiresDocumentNames() ?? false;

  /**
   * Add a feature of `kind`, or with `combine` a tool of that kind and the boolean that works it into its target, as
   * the document has them. `part` is the tag the document's own program gives the faces first.
   */
  public function pushTool(featId:String, kind:String, fields:Map<String, Value>, combine:Null<{
    kind:String,
    target:String
  }>, ?part:String):Void {
    final toolId = combine == null ? featId : featId + "-tool";
    if (part != null) fields.set("name_tag", Text('$toolId:$part'));
    loweredFeatures.push(BlueprintFeature(toolId, kind, fields));
    if (combine == null) return;
    loweredFeatures.push(BlueprintFeature(featId, combine.kind, [
      "first" => Text(combine.target),
      "second" => Text(toolId)
    ]));
    consumed.set(combine.target, true);
    consumed.set(toolId, true);
  }

  /** The tag the document gives the faces feature `id` makes: that of the tool it works in, if it has one. */
  public function faceTag(id:String):String {
    final tool = loweredFeatures.find(feature -> feature.id == id + "-tool");
    if (tool == null) return id;
    return switch tool.fields.get("name_tag") {
      case Text(name): name.split(":")[0];
      default: tool.id;
    };
  }

  /** Estimate tight local-space AABB for an already-lowered solid feature ID via `FeatureGraphBoundsEstimator`. */
  public function estimateTargetBounds(targetId:String):Null<FeatureGraphBounds> {
    if (loweredFeatures.length == 0) return null;
    // Data alone does not say how far these reach.
    if (geometry != null
      && loweredFeatures.any(f -> f.kind == "import_mesh" || f.kind == "delete_face" || f.kind == "offset_face"
      || (f.kind == "sweep" && f.fields.exists("curves")) || (f.kind == "loft" && f.fields.exists("path")))) {
      return geometry.solidBounds(targetId);
    }
    return switch FeatureGraphProgram.fromFeatures(loweredFeatures, 0, "hxon-", targetId, "HxonBounds",
      importedMeshes) {
        case Ok(prog): FeatureGraphProgram.estimateBounds(prog);
        case Err(_): null;
      };
  }
}

/**
 * Top-level feature dispatch for `FeatureGraphLowerer`, with the primitive, import and boolean
 * lowering (`block`, `cylinder`, `import`, `boolean`, `combine`). The larger families live in
 * `HxonHoleLowerer`, `HxonTransformLowerer` and `HxonFinishLowerer`.
 */
class HxonFeatureLowerer {
  public static function lowerFeature(state:HxonLowererState, rec:HxonBlockEntry, featId:String):Bool {
    final node = rec.node;
    final prefix = rec.prefix;
    if (state.documentNames()) {
      if (node.id == null) return false;
      if (node.kind == "import" || node.kind.startsWith("sheet")) return lowerDocumentSolid(state, node, featId);
    }
    return switch node.kind {
      case "block": lowerBlock(state, prefix, featId);
      case "cylinder": lowerCylinder(state, node, prefix, featId);
      case "import": lowerImport(state, node, prefix, featId);
      case "extrude": HxonProfileFeatureLowerer.lowerExtrude(state, node, prefix, featId);
      case "revolve": HxonProfileFeatureLowerer.lowerRevolve(state, node, prefix, featId);
      case "hole": HxonHoleLowerer.lowerHole(state, node, prefix, featId);
      case "linearPattern": HxonTransformLowerer.lowerLinearPattern(state, node, prefix, featId);
      case "circularPattern": HxonTransformLowerer.lowerCircularPattern(state, node, prefix, featId);
      case "loft": HxonProfileFeatureLowerer.lowerLoft(state, node, prefix, featId);
      case "sweep": HxonProfileFeatureLowerer.lowerSweep(state, node, featId);
      case "helix": HxonProfileFeatureLowerer.lowerHelix(state, node, prefix, featId);
      case "rib": HxonProfileFeatureLowerer.lowerRib(state, node, prefix, featId);
      case "thread": HxonProfileFeatureLowerer.lowerThread(state, node, prefix, featId);
      case "shell": HxonTransformLowerer.lowerShell(state, node, prefix, featId);
      case "mirror": HxonTransformLowerer.lowerMirror(state, node, prefix, featId);
      case "split": HxonTransformLowerer.lowerSplit(state, node, prefix, featId);
      case "draft": HxonFinishLowerer.lowerDraft(state, node, prefix, featId);
      case "fillet", "chamfer": HxonFinishLowerer.lowerFinish(state, node, prefix, featId);
      case "delete_face", "offset_face": HxonFinishLowerer.lowerFaceEdit(state, node, prefix, featId);
      case "boolean": lowerBoolean(state, node, prefix, featId);
      case "combine": lowerCombine(state, prefix, featId);
      case "sheetBase": HxonSheetLowerer.lowerSheetBase(state, node, prefix, featId);
      case "sheetFlange": HxonSheetLowerer.lowerSheetFlange(state, node, prefix, featId);
      case "sheetCut": HxonSheetLowerer.lowerSheetCut(state, node, prefix, featId);
      case "sheetHem": HxonSheetLowerer.lowerSheetHem(state, node, prefix, featId);
      case "sheetJog": HxonSheetLowerer.lowerSheetJog(state, node, prefix, featId);
      case "sheetCorner": HxonSheetLowerer.lowerSheetCorner(state, node, prefix, featId);
      default: false;
    };
  }

  static function lowerBlock(state:HxonLowererState, prefix:String, featId:String):Bool {
    final eval = state.eval;
    final sx = HxonLowererValues.resolveOptNum(eval, '$prefix.x');
    final sy = HxonLowererValues.resolveOptNum(eval, '$prefix.y');
    final sz = HxonLowererValues.resolveOptNum(eval, '$prefix.z');
    if (sx == null || sy == null || sz == null || !(sx > 0.0 && sy > 0.0 && sz > 0.0)) return false;

    final align = HxonLowererValues.resolveStringList(eval, '$prefix.align') ?? ["centre", "centre", "min"];
    if (align.length != 3) return false;
    final a0 = switch PartFeatureSemantics.parseAxisAlign(align[0]) {
      case Ok(v): v;
      case Err(_): return false;
    };
    final a1 = switch PartFeatureSemantics.parseAxisAlign(align[1]) {
      case Ok(v): v;
      case Err(_): return false;
    };
    final a2 = switch PartFeatureSemantics.parseAxisAlign(align[2]) {
      case Ok(v): v;
      case Err(_): return false;
    };
    final x0 = PartFeatureSemantics.axisAlignStart(sx, a0);
    final y0 = PartFeatureSemantics.axisAlignStart(sy, a1);
    final z0 = PartFeatureSemantics.axisAlignStart(sz, a2);
    final ox = HxonLowererValues.resolveNum(eval, '$prefix.x0', HxonLowererValues.resolveNum(eval, '$prefix.ox', 0.0));
    final oy = HxonLowererValues.resolveNum(eval, '$prefix.y0', HxonLowererValues.resolveNum(eval, '$prefix.oy', 0.0));
    final oz = HxonLowererValues.resolveNum(eval, '$prefix.z0', HxonLowererValues.resolveNum(eval, '$prefix.oz', 0.0));
    if (!Math.isFinite(ox) || !Math.isFinite(oy) || !Math.isFinite(oz)) return false;

    final boxFields:Map<String, Value> = [
      "x" => Number(sx, "length"),
      "y" => Number(sy, "length"),
      "z" => Number(sz, "length"),
      "align" => List([
        Text(PartFeatureSemantics.axisAlignToken(a0)),
        Text(PartFeatureSemantics.axisAlignToken(a1)),
        Text(PartFeatureSemantics.axisAlignToken(a2))
      ])
    ];
    if (ox != 0.0) boxFields.set("ox", Number(ox, "length"));
    if (oy != 0.0) boxFields.set("oy", Number(oy, "length"));
    if (oz != 0.0) boxFields.set("oz", Number(oz, "length"));
    state.loweredFeatures.push(BlueprintFeature(featId, "box", boxFields));
    state.boxMetaById.set(featId, {
      xmin: x0 + ox,
      xmax: x0 + ox + sx,
      ymin: y0 + oy,
      ymax: y0 + oy + sy,
      zmin: z0 + oz,
      zmax: z0 + oz + sz,
      faceHoles: Map()
    });
    return true;
  }

  static function lowerCylinder(state:HxonLowererState, node:Block, prefix:String, featId:String):Bool {
    final eval = state.eval;
    final radOpt = if (eval.hasBinding('$prefix.radius')) HxonLowererValues.resolveOptNum(eval,
      '$prefix.radius') else if (eval.hasBinding('$prefix.diameter'))
      HxonLowererValues.scaleOpt(HxonLowererValues.resolveOptNum(eval, '$prefix.diameter'), 0.5) else null;
    final fromVal = HxonLowererValues.resolveNum(eval, '$prefix.from', 0.0);
    final toOpt = if (eval.hasBinding('$prefix.to')) HxonLowererValues.resolveOptNum(eval,
      '$prefix.to') else if (eval.hasBinding('$prefix.length'))
      HxonLowererValues.addOpt(HxonLowererValues.resolveOptNum(eval, '$prefix.length'), fromVal) else null;
    final daRef = HxonLowererValues.fieldRefId(node, "datum_axis");
    final da = daRef != null ? state.resolveDatumAxisRef(daRef) : null;
    if (node.field("datum_axis") != null && da == null) return false;
    final axis = da != null
      ? da.direction
      : HxonLowererValues.resolveUnitVec3(eval, '$prefix.axis', {x: 0.0, y: 0.0, z: 1.0});
    if (radOpt == null || toOpt == null || axis == null || !Math.isFinite(fromVal)
      || !(radOpt > 0.0) || !(toOpt > fromVal)) {
      return false;
    }
    final ox = da != null
      ? da.origin.x
      : HxonLowererValues.resolveNum(eval, '$prefix.origin_x',
      HxonLowererValues.resolveNum(eval, '$prefix.ox', HxonLowererValues.resolveNum(eval, '$prefix.x', 0.0)));
    final oy = da != null
      ? da.origin.y
      : HxonLowererValues.resolveNum(eval, '$prefix.origin_y',
      HxonLowererValues.resolveNum(eval, '$prefix.oy', HxonLowererValues.resolveNum(eval, '$prefix.y', 0.0)));
    final oz = da != null
      ? da.origin.z
      : HxonLowererValues.resolveNum(eval, '$prefix.origin_z',
      HxonLowererValues.resolveNum(eval, '$prefix.oz', HxonLowererValues.resolveNum(eval, '$prefix.z', 0.0)));
    if (!Math.isFinite(ox) || !Math.isFinite(oy) || !Math.isFinite(oz)) return false;

    state.loweredFeatures.push(BlueprintFeature(featId, "cylinder", [
      "radius" => Number(radOpt, "length"),
      "from" => Number(fromVal, "length"),
      "to" => Number(toOpt, "length"),
      "origin_x" => Number(ox, "length"),
      "origin_y" => Number(oy, "length"),
      "origin_z" => Number(oz, "length"),
      "axis" => List([Number(axis.x, ""), Number(axis.y, ""), Number(axis.z, "")])
    ]));
    state.cylMetaById.set(featId, {
      origin: {x: ox, y: oy, z: oz},
      axis: axis,
      from: fromVal,
      to: toOpt,
      radius: radOpt,
      faceHoles: Map()
    });
    return true;
  }

  /** A solid the document makes itself, taken as it is with its names. */
  static function lowerDocumentSolid(state:HxonLowererState, node:Block, featId:String):Bool {
    final sourceKey = HxonLowererValues.fieldRefId(node, "source");
    final sourceId = sourceKey == null ? null : state.resolveRef(sourceKey);
    final input = state.geometry?.documentSolid(node);
    if (input == null) return false;
    if (sourceId != null) {
      state.inputId = sourceId;
      state.consumed.set(sourceId, true);
    }
    state.loweredFeatures.push(BlueprintFeature(featId, "import_mesh", [
      "meshIndex" => Number(state.importedMeshes.length, ""),
      "keep_names" => Boolean(true)
    ]));
    state.importedMeshes.push(input);
    return true;
  }

  static function lowerImport(state:HxonLowererState, node:Block, prefix:String, featId:String):Bool {
    final meshesBySha = state.importedMeshesBySha;
    if (meshesBySha == null) return false;
    final eval = state.eval;
    final asset = HxonLowererValues.resolveText(eval, '$prefix.asset', "");
    final sha256 = HxonLowererValues.resolveText(eval, '$prefix.sha256', "");
    final format = HxonLowererValues.resolveText(eval, '$prefix.format', "step");
    final scale = HxonLowererValues.resolveNum(eval, '$prefix.scale', 1.0);
    final solidFloat = HxonLowererValues.resolveNum(eval, '$prefix.solid', -1.0);
    if (!Math.isFinite(solidFloat) || Math.floor(solidFloat) != solidFloat) return false;
    final solidIdx = Math.round(solidFloat);
    final originVec = node.field("origin") != null ? HxonLowererValues.resolveRawVec3(eval, '$prefix.origin') : null;
    if (node.field("origin") != null && originVec == null) return false;
    final axisVec = node.field("axis") != null ? HxonLowererValues.resolveRawVec3(eval, '$prefix.axis') : null;
    if (node.field("axis") != null && axisVec == null) return false;
    final xAxisVec = node.field("x_axis") != null ? HxonLowererValues.resolveRawVec3(eval, '$prefix.x_axis') : null;
    if (node.field("x_axis") != null && xAxisVec == null) return false;

    final spec = switch PartFeatureSemantics.resolveImportSpec({
      asset: asset,
      sha256: sha256,
      format: format,
      origin: originVec == null ? null : [originVec.x, originVec.y, originVec.z],
      axis: axisVec == null ? null : [axisVec.x, axisVec.y, axisVec.z],
      xAxis: xAxisVec == null ? null : [xAxisVec.x, xAxisVec.y, xAxisVec.z],
      scale: scale,
      solid: solidIdx,
      requireFullSha256: false
    }) {
      case Ok(v): v;
      case Err(_): return false;
    };

    final solidKey = spec.solid >= 0 ? '${spec.sha256}#${spec.solid}' : spec.sha256;
    var mesh = meshesBySha.get(solidKey);
    if (mesh == null && spec.solid < 0) mesh = meshesBySha.get(spec.sha256);
    if (mesh == null) return false;

    var meshIndex = state.importedMeshIndexByKey.get(solidKey);
    if (meshIndex == null) {
      meshIndex = state.importedMeshes.length;
      state.importedMeshes.push(mesh);
      state.importedMeshIndexByKey.set(solidKey, meshIndex);
    }

    final fields:Map<String, Value> = [
      "meshIndex" => Number(meshIndex, ""),
      "scale" => Number(spec.scale, ""),
      "origin" => List([Number(spec.ox, "length"), Number(spec.oy, "length"), Number(spec.oz, "length")])
    ];
    if (spec.hasCustomFrame) {
      fields.set("axis", List([Number(spec.zx, ""), Number(spec.zy, ""), Number(spec.zz, "")]));
      fields.set("x_axis", List([Number(spec.xx, ""), Number(spec.xy, ""), Number(spec.xz, "")]));
    }
    state.loweredFeatures.push(BlueprintFeature(featId, "import_mesh", fields));

    // Register exact transformed mesh bounds so downstream `hole` / `split` / `through_all` ops lower cleanly.
    final vertCount = Math.floor(mesh.xyz.length / 3);
    if (vertCount >= 4) {
      var xmin = Math.POSITIVE_INFINITY;
      var ymin = Math.POSITIVE_INFINITY;
      var zmin = Math.POSITIVE_INFINITY;
      var xmax = Math.NEGATIVE_INFINITY;
      var ymax = Math.NEGATIVE_INFINITY;
      var zmax = Math.NEGATIVE_INFINITY;
      for (v in 0...vertCount) {
        final sx = mesh.xyz[v * 3] * spec.scale;
        final sy = mesh.xyz[v * 3 + 1] * spec.scale;
        final sz = mesh.xyz[v * 3 + 2] * spec.scale;
        final wx = spec.ox + spec.xx * sx + spec.yx * sy + spec.zx * sz;
        final wy = spec.oy + spec.xy * sx + spec.yy * sy + spec.zy * sz;
        final wz = spec.oz + spec.xz * sx + spec.yz * sy + spec.zz * sz;
        if (wx < xmin) xmin = wx;
        if (wy < ymin) ymin = wy;
        if (wz < zmin) zmin = wz;
        if (wx > xmax) xmax = wx;
        if (wy > ymax) ymax = wy;
        if (wz > zmax) zmax = wz;
      }
      if (xmax > xmin + 1e-6 && ymax > ymin + 1e-6 && zmax > zmin + 1e-6) {
        state.boxMetaById.set(featId, {
          xmin: xmin,
          xmax: xmax,
          ymin: ymin,
          ymax: ymax,
          zmin: zmin,
          zmax: zmax,
          faceHoles: Map()
        });
      }
    }
    return true;
  }

  static function lowerBoolean(state:HxonLowererState, node:Block, prefix:String, featId:String):Bool {
    final boolOp = switch PartFeatureSemantics.parseBooleanOp(HxonLowererValues.resolveText(state.eval,
      '$prefix.operation', ""), false) {
        case Ok(v): v;
        case Err(_): return false;
      };
    final firstId = state.resolveRef(HxonLowererValues.fieldRefId(node, "first"));
    final secondId = state.resolveRef(HxonLowererValues.fieldRefId(node, "second"));
    if (firstId == null || secondId == null) return false;
    state.inputId = firstId;

    state.loweredFeatures.push(BlueprintFeature(featId, PartFeatureSemantics.booleanOpToken(boolOp), [
      "first" => Text(firstId),
      "second" => Text(secondId)
    ]));
    state.consumed.set(firstId, true);
    state.consumed.set(secondId, true);
    return true;
  }

  /** Combine the current solids of whole bodies, each named rather than referenced. */
  static function lowerCombine(state:HxonLowererState, prefix:String, featId:String):Bool {
    final eval = state.eval;
    final boolOp = switch PartFeatureSemantics.parseBooleanOp(HxonLowererValues.resolveText(eval,
      '$prefix.operation', "union"), true) {
        case Ok(v): v;
        case Err(_): return false;
      };
    final target = HxonLowererValues.resolveText(eval, '$prefix.target', "").trim();
    final toolNames = switch PartFeatureSemantics.resolveCombineTools(target,
      HxonLowererValues.resolveStringList(eval, '$prefix.tools') ?? []) {
        case Ok(names): names;
        case Err(_): return false;
      };
    final keepTools = HxonLowererValues.resolveBool(eval, '$prefix.keep_tools', false);
    final targetId = state.bodies.head(target);
    if (targetId == null) return false;

    var currentId = targetId;
    for (i in 0...toolNames.length) {
      final toolId = state.bodies.head(toolNames[i]);
      if (toolId == null) return false;
      final stepId = i + 1 == toolNames.length ? featId : '${featId}__step$i';
      state.loweredFeatures.push(BlueprintFeature(stepId, PartFeatureSemantics.booleanOpToken(boolOp), [
        "first" => Text(currentId),
        "second" => Text(toolId)
      ]));
      state.consumed.set(currentId, true);
      if (!keepTools) state.consumed.set(toolId, true);
      currentId = stepId;
    }
    state.inputId = targetId;
    return true;
  }
}
