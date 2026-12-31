package materia.cad.ir;

import materia.component.Blueprint;
import materia.cad.ir.FeatureGraphCurveOps.Vec3;
import materia.cad.ir.FeatureGraphLowerer.LoweredHoleFace;
import materia.cad.ir.FeatureGraphLowerer.LoweredPlane3D;
import materia.cad.ir.FeatureGraphLowerer.LoweredPoint2D;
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
import materia.cad.ir.SolidEdit;
import materia.cad.ir.SolidEdit.RadiusStop;
import materia.cad.ir.SolidEdit.SolidEdits;
import materia.component.Blueprint.BlueprintFeature;
import std.document.Block;
import std.expression.Evaluator;
import std.expression.Value;
import std.schema.HxonPath;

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

/** Holes to drill in one face. A null `depth` goes through. */
private typedef FaceDrill = {
  final face:LoweredHoleFace;
  final radius:Float;
  final depth:Null<Float>;
  final recess:PartFeatureSemantics.HoleRecess;
  final centers:Array<{x:Float, y:Float}>;
  final boltCircle:Bool;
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
 * Internal 3D feature-block lowering helpers (`block`, `cylinder`, `hole`, `linearPattern`,
 * `circularPattern`, `shell`, `mirror`, `draft`, `fillet`, `chamfer`, `boolean`) and top-level
 * feature dispatch for `FeatureGraphLowerer`.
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
      case "hole": lowerHole(state, node, prefix, featId);
      case "linearPattern": lowerLinearPattern(state, node, prefix, featId);
      case "circularPattern": lowerCircularPattern(state, node, prefix, featId);
      case "loft": HxonProfileFeatureLowerer.lowerLoft(state, node, prefix, featId);
      case "sweep": HxonProfileFeatureLowerer.lowerSweep(state, node, featId);
      case "helix": HxonProfileFeatureLowerer.lowerHelix(state, node, prefix, featId);
      case "rib": HxonProfileFeatureLowerer.lowerRib(state, node, prefix, featId);
      case "thread": HxonProfileFeatureLowerer.lowerThread(state, node, prefix, featId);
      case "shell": lowerShell(state, node, prefix, featId);
      case "mirror": lowerMirror(state, node, prefix, featId);
      case "split": lowerSplit(state, node, prefix, featId);
      case "draft": lowerDraft(state, node, prefix, featId);
      case "fillet", "chamfer": lowerFinish(state, node, prefix, featId);
      case "delete_face", "offset_face": lowerFaceEdit(state, node, prefix, featId);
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

  static function lowerHole(state:HxonLowererState, node:Block, prefix:String, featId:String):Bool {
    final eval = state.eval;
    final doCut = HxonLowererValues.resolveBool(eval, '$prefix.cut', true);
    final style = HxonLowererValues.resolveText(eval, '$prefix.style', "plain");
    final rawMode = HxonLowererValues.resolveText(eval, '$prefix.mode', "through-all");
    final hasExplicitMode = node.field("mode") != null;
    final hasExplicitThroughAll = node.field("through_all") != null;
    final throughAllVal = HxonLowererValues.resolveBool(eval, '$prefix.through_all', false);
    final hasExplicitDepth = node.field("depth") != null;
    final depthOpt = hasExplicitDepth ? HxonLowererValues.resolveOptNum(eval, '$prefix.depth') : 1.0;
    final resolvedDepth = switch PartFeatureSemantics.resolveHoleThroughAll(rawMode, hasExplicitMode,
      throughAllVal, hasExplicitThroughAll, hasExplicitDepth, depthOpt) {
        case Ok(v): v;
        case Err(_): return false;
      };
    final isThrough = resolvedDepth.throughAll;
    final depth = resolvedDepth.depth;
    final facePos = HxonLowererValues.resolveText(eval, '$prefix.face_position', "max");
    if (!doCut || (style != "plain" && style != "counterbore" && style != "countersink" && style != "tapped")
      || (style == "tapped" && node.field("thread") == null)
      || (node.field("face_name") != null && state.geometry == null)
      || (facePos != "max" && facePos != "min")) {
      return false;
    }
    final targetId = state.solidInput(node, "target");
    if (targetId == null) return false;
    final targetBox = state.boxMetaById.get(targetId);
    final targetCyl = targetBox == null ? state.cylMetaById.get(targetId) : null;
    final targetCap = (targetBox == null && targetCyl == null) ? state.extrudeCapMetaById.get(targetId) : null;
    final rawAxis = HxonLowererValues.resolveUnitVec3(eval, '$prefix.face_axis', {x: 0.0, y: 0.0, z: 1.0});
    if (rawAxis == null
      || (targetBox == null && targetCyl == null && targetCap == null && state.geometry == null)) {
      return false;
    }

    final diameter = HxonLowererValues.resolveOptNum(eval, '$prefix.diameter');
    final hxOff = HxonLowererValues.resolveNum(eval, '$prefix.x', 0.0);
    final hyOff = HxonLowererValues.resolveNum(eval, '$prefix.y', 0.0);
    if (diameter == null || !Math.isFinite(diameter) || diameter <= 0.0
      || !Math.isFinite(hxOff) || !Math.isFinite(hyOff)) {
      return false;
    }
    final hr = diameter * 0.5;

    final cboreRad = node.field("counterbore_radius") != null
      ? HxonLowererValues.resolveOptNum(eval, '$prefix.counterbore_radius')
      : null;
    final cboreDia = node.field("counterbore_diameter") != null
      ? HxonLowererValues.resolveOptNum(eval, '$prefix.counterbore_diameter')
      : null;
    final cboreDep = node.field("counterbore_depth") != null
      ? HxonLowererValues.resolveOptNum(eval, '$prefix.counterbore_depth')
      : null;
    final csinkRad = node.field("countersink_radius") != null
      ? HxonLowererValues.resolveOptNum(eval, '$prefix.countersink_radius')
      : null;
    final csinkDia = node.field("countersink_diameter") != null
      ? HxonLowererValues.resolveOptNum(eval, '$prefix.countersink_diameter')
      : null;
    final csinkAng:Null<Float> = node.field("countersink_angle") != null
      ? HxonLowererValues.resolveAngleDeg(eval, '$prefix.countersink_angle', 90.0)
      : null;
    if ((node.field("counterbore_radius") != null && cboreRad == null)
      || (node.field("counterbore_diameter") != null && cboreDia == null)
      || (node.field("counterbore_depth") != null && cboreDep == null)
      || (node.field("countersink_radius") != null && csinkRad == null)
      || (node.field("countersink_diameter") != null && csinkDia == null)) {
      return false;
    }

    final bcdOpt = node.field("bolt_circle_diameter") != null
      ? HxonLowererValues.resolveOptNum(eval, '$prefix.bolt_circle_diameter')
      : null;
    final bcrOpt = node.field("bolt_circle_radius") != null
      ? HxonLowererValues.resolveOptNum(eval, '$prefix.bolt_circle_radius')
      : null;
    final countOpt = node.field("count") != null
      ? HxonLowererValues.resolveOptNum(eval, '$prefix.count')
      : null;
    if ((node.field("bolt_circle_diameter") != null && bcdOpt == null)
      || (node.field("bolt_circle_radius") != null && bcrOpt == null)
      || (node.field("count") != null && countOpt == null)) {
      return false;
    }
    final bcStartDeg = HxonLowererValues.resolveAngleDeg(eval, '$prefix.start_angle', 0.0);
    final bcSpanDeg = HxonLowererValues.resolveAngleDeg(eval, '$prefix.span_angle', 360.0);
    final boltCircle = switch PartFeatureSemantics.resolveBoltCircle(bcdOpt, bcrOpt, countOpt,
      bcStartDeg, bcSpanDeg) {
        case Ok(v): v;
        case Err(_): return false;
      };

    final recessDia:Null<Float> = (style == "counterbore" || style == "countersink"
      || node.field("recess_diameter") != null)
      ? HxonLowererValues.resolveNum(eval, '$prefix.recess_diameter', 1.0)
      : null;
    final recessDep:Null<Float> = (style == "counterbore" || node.field("recess_depth") != null)
      ? HxonLowererValues.resolveNum(eval, '$prefix.recess_depth', 1.0)
      : null;
    final incAngleDeg:Null<Float> = (style == "countersink" || node.field("included_angle") != null)
      ? HxonLowererValues.resolveAngleDeg(eval, '$prefix.included_angle', 90.0)
      : null;

    final recessInput:PartFeatureSemantics.HoleRecessInput = {
      style: style,
      recessDiameter: recessDia,
      recessDepth: recessDep,
      includedAngleDeg: incAngleDeg,
      cboreRadius: cboreRad,
      cboreDiameter: cboreDia,
      cboreDepth: cboreDep,
      csinkRadius: csinkRad,
      csinkDiameter: csinkDia,
      csinkAngleDeg: csinkAng
    };
    final centers = boltCircle != null
      ? PartFeatureSemantics.boltCircleHoleCenters(hxOff, hyOff, boltCircle)
      : [{x: hxOff, y: hyOff}];
    final geometry = state.geometry;
    if (geometry != null) {
      final face = geometry.holeFace(node, targetId);
      if (face == null) return false;
      final recess = switch PartFeatureSemantics.resolveHoleRecess(hr, isThrough ? face.span : depth, recessInput) {
        case Ok(v): v;
        case Err(_): return false;
      };
      return drillFace(state, featId, targetId, {
        face: face,
        radius: hr,
        depth: isThrough ? null : depth,
        recess: recess,
        centers: centers,
        boltCircle: boltCircle != null
      });
    }

    var normal:Vec3;
    var faceCenter:Vec3;
    var xDir:Vec3;
    var yDir:Vec3;
    var span:Float;
    var faceArea:Float;
    var faceKey:String;
    var oppFaceKey:String;
    var existingHoles:Array<HxonLowererValues.HxonFaceHoleRecord>;
    var halfU = 0.0;
    var halfV = 0.0;
    var cylRadius = 0.0;
    var isBoxTarget = false;

    if (targetBox != null) {
      final snappedAxis = HxonLowererValues.snapCardinalAxis(rawAxis);
      if (snappedAxis == null) return false;
      isBoxTarget = true;
      normal = facePos == "max" ? snappedAxis : FeatureGraphCurveOps.scale3(snappedAxis, -1.0);
      final oppNormal = FeatureGraphCurveOps.scale3(normal, -1.0);
      faceKey = HxonLowererValues.cardinalFaceKey(normal);
      oppFaceKey = HxonLowererValues.cardinalFaceKey(oppNormal);

      final cx = (targetBox.xmin + targetBox.xmax) * 0.5;
      final cy = (targetBox.ymin + targetBox.ymax) * 0.5;
      final cz = (targetBox.zmin + targetBox.zmax) * 0.5;
      final hx = (targetBox.xmax - targetBox.xmin) * 0.5;
      final hy = (targetBox.ymax - targetBox.ymin) * 0.5;
      final hz = (targetBox.zmax - targetBox.zmin) * 0.5;

      xDir = HxonLowererValues.holeXDirection(normal);
      yDir = FeatureGraphCurveOps.cross3(normal, xDir);
      faceCenter = {x: cx + normal.x * hx, y: cy + normal.y * hy, z: cz + normal.z * hz};
      halfU = Math.abs(xDir.x) * hx + Math.abs(xDir.y) * hy + Math.abs(xDir.z) * hz;
      halfV = Math.abs(yDir.x) * hx + Math.abs(yDir.y) * hy + Math.abs(yDir.z) * hz;
      span = 2.0 * (Math.abs(normal.x) * hx + Math.abs(normal.y) * hy + Math.abs(normal.z) * hz);
      faceArea = 4.0 * halfU * halfV;
      existingHoles = targetBox.faceHoles.get(faceKey) ?? [];
    } else if (targetCyl != null) {
      final dotAx = FeatureGraphCurveOps.dot3(rawAxis, targetCyl.axis);
      if (Math.abs(dotAx) < 1.0 - 1e-6) return false;
      final alignedAxis = dotAx >= 0.0 ? targetCyl.axis : FeatureGraphCurveOps.scale3(targetCyl.axis, -1.0);
      normal = facePos == "max" ? alignedAxis : FeatureGraphCurveOps.scale3(alignedAxis, -1.0);
      final isTopEnd = FeatureGraphCurveOps.dot3(normal, targetCyl.axis) > 0.0;
      faceKey = isTopEnd ? "top" : "bottom";
      oppFaceKey = isTopEnd ? "bottom" : "top";
      final station = isTopEnd ? targetCyl.to : targetCyl.from;
      faceCenter = HxonLowererValues.add3(targetCyl.origin, FeatureGraphCurveOps.scale3(targetCyl.axis, station));
      xDir = HxonLowererValues.holeXDirection(normal);
      yDir = FeatureGraphCurveOps.cross3(normal, xDir);
      span = targetCyl.to - targetCyl.from;
      cylRadius = targetCyl.radius;
      faceArea = Math.PI * cylRadius * cylRadius;
      existingHoles = targetCyl.faceHoles.get(faceKey) ?? [];
    } else if (targetCap != null) {
      final dotAx = FeatureGraphCurveOps.dot3(rawAxis, targetCap.normal);
      if (Math.abs(dotAx) < 1.0 - 1e-6) return false;
      final alignedAxis = dotAx >= 0.0 ? targetCap.normal : FeatureGraphCurveOps.scale3(targetCap.normal, -1.0);
      normal = facePos == "max" ? alignedAxis : FeatureGraphCurveOps.scale3(alignedAxis, -1.0);
      final isTopEnd = FeatureGraphCurveOps.dot3(normal, targetCap.normal) > 0.0;
      faceKey = isTopEnd ? "top" : "bottom";
      oppFaceKey = isTopEnd ? "bottom" : "top";
      final station = isTopEnd ? targetCap.to : targetCap.from;
      faceCenter = HxonLowererValues.add3(HxonLowererValues.add3(targetCap.origin,
        FeatureGraphCurveOps.scale3(targetCap.normal, station)),
        HxonLowererValues.add3(FeatureGraphCurveOps.scale3(targetCap.xDir, targetCap.centroidU),
        FeatureGraphCurveOps.scale3(targetCap.yDir, targetCap.centroidV)));
      xDir = HxonLowererValues.holeXDirection(normal);
      yDir = FeatureGraphCurveOps.cross3(normal, xDir);
      span = targetCap.to - targetCap.from;
      faceArea = targetCap.area;
      existingHoles = targetCap.faceHoles.get(faceKey) ?? [];
    } else {
      return false;
    }

    if (!isThrough && (!Math.isFinite(depth) || depth <= 0.0 || depth >= span - 1e-3)) return false;

    final availableDepth = isThrough ? span : depth;
    final recess = switch PartFeatureSemantics.resolveHoleRecess(hr, availableDepth, recessInput) {
      case Ok(v): v;
      case Err(_): return false;
    };
    final entryRadius = switch recess {
      case HolePlain: hr;
      case HoleCounterbore(rr, rd):
        if (rd >= availableDepth - 1e-3) return false;
        rr;
      case HoleCountersink(sr, _, sd):
        if (sd >= availableDepth - 1e-3) return false;
        sr;
    };

    var removedArea = 0.0;
    var sumAu = 0.0;
    var sumAv = 0.0;
    for (h in existingHoles) {
      final a = Math.PI * h.r * h.r;
      removedArea += a;
      sumAu += a * h.u;
      sumAv += a * h.v;
    }
    final remainingArea = faceArea - removedArea;
    if (remainingArea <= 1e-6) return false;
    final centroidU = -sumAu / remainingArea;
    final centroidV = -sumAv / remainingArea;

    final placedUV:Array<{u:Float, v:Float}> = [];
    for (idx in 0...centers.length) {
      final hu = centroidU + centers[idx].x;
      final hv = centroidV + centers[idx].y;
      if (isBoxTarget) {
        if (Math.abs(hu) + entryRadius >= halfU - 1e-3 || Math.abs(hv) + entryRadius >= halfV - 1e-3) return false;
      } else if (targetCyl != null) {
        if (Math.sqrt(hu * hu + hv * hv) + entryRadius >= cylRadius - 1e-3) return false;
      } else if (targetCap != null) {
        final station = faceKey == "top" ? targetCap.to : targetCap.from;
        final capBase = HxonLowererValues.add3(targetCap.origin,
          FeatureGraphCurveOps.scale3(targetCap.normal, station));
        final worldPt = HxonLowererValues.add3(faceCenter,
          HxonLowererValues.add3(FeatureGraphCurveOps.scale3(xDir, hu), FeatureGraphCurveOps.scale3(yDir, hv)));
        final rel = FeatureGraphCurveOps.sub3(worldPt, capBase);
        final pu = FeatureGraphCurveOps.dot3(rel, targetCap.xDir);
        final pv = FeatureGraphCurveOps.dot3(rel, targetCap.yDir);
        if (!HxonLowererValues.circleStrictlyInsidePolygon(pu, pv, entryRadius, targetCap.outer,
          targetCap.holes)) {
          return false;
        }
      }
      for (h in existingHoles) {
        final du = hu - h.u;
        final dv = hv - h.v;
        if (Math.sqrt(du * du + dv * dv) <= entryRadius + h.r + 1e-3) return false;
      }
      for (prev in placedUV) {
        final du = hu - prev.u;
        final dv = hv - prev.v;
        if (Math.sqrt(du * du + dv * dv) <= 2.0 * entryRadius + 1e-3) return false;
      }
      placedUV.push({u: hu, v: hv});
    }

    final oppNormal = FeatureGraphCurveOps.scale3(normal, -1.0);
    final margin = Math.max(0.25, 1e-3 * Math.max(1.0, span));
    final boreLength = isThrough ? span + 2.0 * margin : depth + margin;

    var curTargetId = targetId;
    for (idx in 0...placedUV.length) {
      final hu = placedUV[idx].u;
      final hv = placedUV[idx].v;
      final localOrigin = HxonLowererValues.add3(HxonLowererValues.add3(faceCenter,
        FeatureGraphCurveOps.scale3(xDir, hu)),
        HxonLowererValues.add3(FeatureGraphCurveOps.scale3(yDir, hv), FeatureGraphCurveOps.scale3(normal, margin)));
      final opFeatId = idx + 1 == placedUV.length ? featId : '${featId}__bc$idx';
      final holeFields:Map<String, Value> = [
        "target" => Text(curTargetId),
        "radius" => Number(hr, "length"),
        "ox" => Number(localOrigin.x, "length"),
        "oy" => Number(localOrigin.y, "length"),
        "oz" => Number(localOrigin.z, "length"),
        "axis" => List([Number(oppNormal.x, ""), Number(oppNormal.y, ""), Number(oppNormal.z, "")]),
        "from" => Number(0.0, "length"),
        "to" => Number(boreLength, "length")
      ];
      switch recess {
        case HolePlain:
        case HoleCounterbore(rr, rd):
          holeFields.set("counterboreRadius", Number(rr, "length"));
          holeFields.set("counterboreDepth", Number(rd, "length"));
          holeFields.set("entryMargin", Number(margin, "length"));
        case HoleCountersink(sr, angDeg, _):
          holeFields.set("countersinkRadius", Number(sr, "length"));
          holeFields.set("countersinkAngle", Number(angDeg, ""));
          holeFields.set("entryMargin", Number(margin, "length"));
      }
      state.loweredFeatures.push(BlueprintFeature(opFeatId, "hole", holeFields));
      state.consumed.set(curTargetId, true);
      curTargetId = opFeatId;
    }

    if (targetBox != null) {
      final nextMeta = HxonLowererValues.cloneBoxMeta(targetBox);
      final nextFaceList = nextMeta.faceHoles.get(faceKey) ?? [];
      final cx = (targetBox.xmin + targetBox.xmax) * 0.5;
      final cy = (targetBox.ymin + targetBox.ymax) * 0.5;
      final cz = (targetBox.zmin + targetBox.zmax) * 0.5;
      final hx = (targetBox.xmax - targetBox.xmin) * 0.5;
      final hy = (targetBox.ymax - targetBox.ymin) * 0.5;
      final hz = (targetBox.zmax - targetBox.zmin) * 0.5;
      final oppCenter:Vec3 = {x: cx + oppNormal.x * hx, y: cy + oppNormal.y * hy, z: cz + oppNormal.z * hz};
      final oppXDir = HxonLowererValues.holeXDirection(oppNormal);
      final oppYDir = FeatureGraphCurveOps.cross3(oppNormal, oppXDir);
      final oppList = nextMeta.faceHoles.get(oppFaceKey) ?? [];
      for (uv in placedUV) {
        nextFaceList.push({u: uv.u, v: uv.v, r: entryRadius});
        if (isThrough) {
          final rel = FeatureGraphCurveOps.sub3(HxonLowererValues.add3(faceCenter,
            HxonLowererValues.add3(FeatureGraphCurveOps.scale3(xDir, uv.u), FeatureGraphCurveOps.scale3(yDir, uv.v))),
            oppCenter);
          oppList.push({
            u: FeatureGraphCurveOps.dot3(rel, oppXDir),
            v: FeatureGraphCurveOps.dot3(rel, oppYDir),
            r: hr
          });
        }
      }
      nextMeta.faceHoles.set(faceKey, nextFaceList);
      if (isThrough) nextMeta.faceHoles.set(oppFaceKey, oppList);
      state.boxMetaById.set(featId, nextMeta);
    } else if (targetCyl != null) {
      final nextCyl = HxonLowererValues.cloneCylMeta(targetCyl);
      final nextFaceList = nextCyl.faceHoles.get(faceKey) ?? [];
      final isTopEnd = faceKey == "top";
      final oppStation = isTopEnd ? targetCyl.from : targetCyl.to;
      final oppCenter = HxonLowererValues.add3(targetCyl.origin,
        FeatureGraphCurveOps.scale3(targetCyl.axis, oppStation));
      final oppXDir = HxonLowererValues.holeXDirection(oppNormal);
      final oppYDir = FeatureGraphCurveOps.cross3(oppNormal, oppXDir);
      final oppList = nextCyl.faceHoles.get(oppFaceKey) ?? [];
      for (uv in placedUV) {
        nextFaceList.push({u: uv.u, v: uv.v, r: entryRadius});
        if (isThrough) {
          final rel = FeatureGraphCurveOps.sub3(HxonLowererValues.add3(faceCenter,
            HxonLowererValues.add3(FeatureGraphCurveOps.scale3(xDir, uv.u), FeatureGraphCurveOps.scale3(yDir, uv.v))),
            oppCenter);
          oppList.push({
            u: FeatureGraphCurveOps.dot3(rel, oppXDir),
            v: FeatureGraphCurveOps.dot3(rel, oppYDir),
            r: hr
          });
        }
      }
      nextCyl.faceHoles.set(faceKey, nextFaceList);
      if (isThrough) nextCyl.faceHoles.set(oppFaceKey, oppList);
      state.cylMetaById.set(featId, nextCyl);
    } else if (targetCap != null) {
      final nextCap = HxonLowererValues.cloneExtrudeCapMeta(targetCap);
      final nextFaceList = nextCap.faceHoles.get(faceKey) ?? [];
      final isTopEnd = faceKey == "top";
      final oppStation = isTopEnd ? targetCap.from : targetCap.to;
      final oppCenter = HxonLowererValues.add3(HxonLowererValues.add3(targetCap.origin,
        FeatureGraphCurveOps.scale3(targetCap.normal, oppStation)),
        HxonLowererValues.add3(FeatureGraphCurveOps.scale3(targetCap.xDir, targetCap.centroidU),
        FeatureGraphCurveOps.scale3(targetCap.yDir, targetCap.centroidV)));
      final oppXDir = HxonLowererValues.holeXDirection(oppNormal);
      final oppYDir = FeatureGraphCurveOps.cross3(oppNormal, oppXDir);
      final oppList = nextCap.faceHoles.get(oppFaceKey) ?? [];
      for (uv in placedUV) {
        nextFaceList.push({u: uv.u, v: uv.v, r: entryRadius});
        if (isThrough) {
          final rel = FeatureGraphCurveOps.sub3(HxonLowererValues.add3(faceCenter,
            HxonLowererValues.add3(FeatureGraphCurveOps.scale3(xDir, uv.u), FeatureGraphCurveOps.scale3(yDir, uv.v))),
            oppCenter);
          oppList.push({
            u: FeatureGraphCurveOps.dot3(rel, oppXDir),
            v: FeatureGraphCurveOps.dot3(rel, oppYDir),
            r: hr
          });
        }
      }
      nextCap.faceHoles.set(faceKey, nextFaceList);
      if (isThrough) nextCap.faceHoles.set(oppFaceKey, oppList);
      state.extrudeCapMetaById.set(featId, nextCap);
    }
    return true;
  }

  /** Drill holes in a face found on the solid itself, as tools named the way the document names its hole tools. */
  static function drillFace(state:HxonLowererState, featId:String, targetId:String, drill:FaceDrill):Bool {
    final plane = drill.face.plane;
    final normal:Vec3 = {x: plane.nx, y: plane.ny, z: plane.nz};
    final into = FeatureGraphCurveOps.scale3(normal, -1.0);
    final span = drill.face.span;
    final margin = 1e-7 * Math.max(1.0, span);
    final available = drill.depth ?? span;
    final entryRadius = switch drill.recess {
      case HolePlain: drill.radius;
      case HoleCounterbore(radius, depth):
        if (drill.depth != null && depth >= available) return false;
        radius;
      case HoleCountersink(radius, _, depth):
        if (depth >= available) return false;
        radius;
    };
    // The document numbers the joins of overlapping holes by feature, which this cannot know.
    for (i in 0...drill.centers.length) {
      for (k in 0...i) {
        final dx = drill.centers[i].x - drill.centers[k].x;
        final dy = drill.centers[i].y - drill.centers[k].y;
        if (Math.sqrt(dx * dx + dy * dy) <= 2.0 * entryRadius + 1e-6) return false;
      }
    }

    function push(id:String, kind:String, fields:Map<String, Value>, tag:String):Void {
      fields.set("name_tag", Text(tag));
      state.loweredFeatures.push(BlueprintFeature(id, kind, fields));
    }
    function join(id:String, kind:String, first:String, second:String):Void {
      push(id, kind, ["first" => Text(first), "second" => Text(second)], id);
      state.consumed.set(first, true);
      state.consumed.set(second, true);
    }

    var tool:Null<String> = null;
    for (index in 0...drill.centers.length) {
      final center = drill.centers[index];
      final origin:Vec3 = {
        x: plane.ox + plane.xx * center.x + plane.yx * center.y + normal.x * margin,
        y: plane.oy + plane.xy * center.x + plane.yy * center.y + normal.y * margin,
        z: plane.oz + plane.xz * center.x + plane.yz * center.y + normal.z * margin
      };
      final holeId = drill.boltCircle ? '$featId-bc$index' : '$featId-tool';
      function cylinder(id:String, radius:Float, length:Float, part:String):Void {
        push(id, "cylinder", [
          "radius" => Number(radius, "length"),
          "from" => Number(0.0, "length"),
          "to" => Number(length, "length"),
          "origin_x" => Number(origin.x, "length"),
          "origin_y" => Number(origin.y, "length"),
          "origin_z" => Number(origin.z, "length"),
          "axis" => List([Number(into.x, ""), Number(into.y, ""), Number(into.z, "")])
        ], '$holeId:$part');
      }
      final plain = drill.recess.match(HolePlain);
      final boreId = plain ? holeId : holeId + "-bore";
      final depth = drill.depth;
      cylinder(boreId, drill.radius, depth == null ? span + 2.0 * margin : depth + margin, "bore");
      switch drill.recess {
        case HolePlain:
        case HoleCounterbore(radius, recessDepth):
          cylinder(holeId + "-recess", radius, recessDepth + margin, "counterbore");
          join(holeId, "fuse", boreId, holeId + "-recess");
        case HoleCountersink(radius, _, sinkDepth):
          final bottom = sinkDepth + margin;
          push(holeId + "-recess", "revolve", [
            "points" => HxonLowererValues.encodePoint2DList([
              {x: 0.0, y: 0.0},
              {x: radius, y: 0.0},
              {x: radius, y: margin},
              {x: drill.radius, y: bottom},
              {x: 0.0, y: bottom}
            ]),
            "angle" => Number(360.0, ""),
            "x" => Number(origin.x, "length"),
            "y" => Number(origin.y, "length"),
            "z" => Number(origin.z, "length"),
            "axis" => List([Number(into.x, ""), Number(into.y, ""), Number(into.z, "")]),
            "xAxis" => List([Number(plane.xx, ""), Number(plane.xy, ""), Number(plane.xz, "")])
          ], '$holeId:countersink');
          join(holeId, "fuse", boreId, holeId + "-recess");
      }
      final previous = tool;
      if (previous == null) {
        tool = holeId;
      } else {
        final joined = '$featId-bolts$index';
        join(joined, "fuse", previous, holeId);
        tool = joined;
      }
    }
    if (tool == null) return false;
    join(featId, "cut", targetId, tool);
    return true;
  }

  static function lowerLinearPattern(state:HxonLowererState, node:Block, prefix:String, featId:String):Bool {
    final eval = state.eval;
    final countVal = switch PartFeatureSemantics.validatePatternCount(HxonLowererValues.resolveOptNum(eval,
      '$prefix.count'), 2) {
        case Ok(v): v;
        case Err(_): return false;
      };
    final spacing = HxonLowererValues.resolveOptNum(eval, '$prefix.spacing');
    final dir = HxonLowererValues.resolveUnitVec3(eval, '$prefix.direction', {x: 1.0, y: 0.0, z: 0.0});
    final centered = HxonLowererValues.resolveBool(eval, '$prefix.centered', true);
    if (spacing == null || dir == null || !Math.isFinite(spacing)) return false;

    final sourceId = state.solidInput(node, "source");
    if (sourceId == null) return false;

    final step = FeatureGraphCurveOps.scale3(dir, spacing);
    state.loweredFeatures.push(BlueprintFeature(featId, "linear_pattern", [
      "source" => Text(sourceId),
      "count" => Number(countVal, ""),
      "step" => List([Number(step.x, "length"), Number(step.y, "length"), Number(step.z, "length")]),
      "centered" => Boolean(centered)
    ]));
    state.consumed.set(sourceId, true);
    return true;
  }

  static function lowerCircularPattern(state:HxonLowererState, node:Block, prefix:String, featId:String):Bool {
    final eval = state.eval;
    final countVal = switch PartFeatureSemantics.validatePatternCount(HxonLowererValues.resolveOptNum(eval,
      '$prefix.count'), 2) {
        case Ok(v): v;
        case Err(_): return false;
      };
    final radius = switch PartFeatureSemantics.validateCircularPatternRadius(HxonLowererValues.resolveOptNum(eval,
      '$prefix.radius')) {
        case Ok(v): v;
        case Err(_): return false;
      };
    var spanDeg = switch PartFeatureSemantics.validateCircularPatternSpanDeg(HxonLowererValues.resolveAngleDeg(eval,
      '$prefix.span', 360.0)) {
        case Ok(v): v;
        case Err(_): return false;
      };
    var startDeg = HxonLowererValues.resolveAngleDeg(eval, '$prefix.start', 0.0);
    final daRef = HxonLowererValues.fieldRefId(node, "datum_axis");
    final da = daRef != null ? state.resolveDatumAxisRef(daRef) : null;
    if (node.field("datum_axis") != null && da == null) return false;
    var axis = da != null
      ? da.direction
      : HxonLowererValues.resolveUnitVec3(eval, '$prefix.axis', {x: 0.0, y: 0.0, z: 1.0});
    final patOrigin:Vec3 = da != null ? da.origin : {x: 0.0, y: 0.0, z: 0.0};
    if (axis == null || !Math.isFinite(startDeg)) return false;

    final rawRadial = eval.hasBinding('$prefix.radial')
      ? HxonLowererValues.resolveUnitVec3(eval, '$prefix.radial', {x: 1.0, y: 0.0, z: 0.0})
      : PartFeatureSemantics.defaultPatternRadial(axis.x, axis.y, axis.z);
    if (rawRadial == null) return false;

    final projRadial = FeatureGraphCurveOps.sub3(rawRadial,
      FeatureGraphCurveOps.scale3(axis, FeatureGraphCurveOps.dot3(rawRadial, axis)));
    final projLen = Math.sqrt(FeatureGraphCurveOps.dot3(projRadial, projRadial));
    if (projLen <= 1e-9) return false;
    final radial = FeatureGraphCurveOps.scale3(projRadial, 1.0 / projLen);
    if (spanDeg < 0.0) {
      axis = FeatureGraphCurveOps.scale3(axis, -1.0);
      spanDeg = -spanDeg;
      startDeg = -startDeg;
    }
    final orient = HxonLowererValues.resolveBool(eval, '$prefix.orient', true);
    final sourceId = state.solidInput(node, "source");
    if (sourceId == null) return false;

    state.loweredFeatures.push(BlueprintFeature(featId, "circular_pattern", [
      "source" => Text(sourceId),
      "count" => Number(countVal, ""),
      "angle" => Number(spanDeg, ""),
      "startAngle" => Number(startDeg, ""),
      "radius" => Number(radius, "length"),
      "ox" => Number(patOrigin.x, "length"),
      "oy" => Number(patOrigin.y, "length"),
      "oz" => Number(patOrigin.z, "length"),
      "axis" => List([Number(axis.x, ""), Number(axis.y, ""), Number(axis.z, "")]),
      "radial" => List([Number(radial.x, ""), Number(radial.y, ""), Number(radial.z, "")]),
      "orient" => Boolean(orient)
    ]));
    state.consumed.set(sourceId, true);
    return true;
  }

  static function lowerShell(state:HxonLowererState, node:Block, prefix:String, featId:String):Bool {
    final eval = state.eval;
    final sourceId = state.solidInput(node, "source");
    if (sourceId == null) return false;
    final picks = documentPicks(state, node, sourceId);
    if (picks == null && ((state.geometry?.requiresDocumentNames() ?? false)
      || (node.field("face_name") != null && HxonLowererValues.resolveText(eval, '$prefix.face_name', "") != ""))) {
      return false;
    }

    final hasOpenFacesField = node.field("open_faces") != null || node.field("openFaces") != null
      || node.field("faces") != null || node.field("selector") != null;
    final explicitOutward:Null<Bool> = node.field("outward") != null
      ? HxonLowererValues.resolveBool(eval, '$prefix.outward', false)
      : null;
    final shellThick = switch PartFeatureSemantics.resolveShellThickness(HxonLowererValues.resolveOptNum(eval,
      '$prefix.thickness'), explicitOutward, hasOpenFacesField) {
        case Ok(v): v;
        case Err(_): return false;
      };
    final shellFields:Map<String, Value> = [
      "source" => Text(sourceId),
      "thickness" => Number(shellThick.thickness, "length"),
      "outward" => Boolean(shellThick.outward)
    ];
    if (picks != null) {
      shellFields.set("picks", picks);
      state.loweredFeatures.push(BlueprintFeature(featId, "shell", shellFields));
      state.consumed.set(sourceId, true);
      return true;
    }
    final openKey = if (node.field("open_faces") != null) '$prefix.open_faces' else if (node.field("openFaces") != null)
      '$prefix.openFaces' else if (node.field("faces") != null) '$prefix.faces' else if (node.field("selector") != null)
      '$prefix.selector' else null;
    if (openKey != null) {
      final faceList = HxonLowererValues.resolveStringList(eval, openKey);
      if (faceList != null) {
        for (tok in faceList) {
          if (!PartFeatureSemantics.isValidShellFaceToken(tok)) return false;
        }
        shellFields.set("openFaces", List([for (tok in faceList) Text(tok)]));
      } else {
        final faceStr = HxonLowererValues.resolveText(eval, openKey, "");
        if (faceStr == "" || !PartFeatureSemantics.isValidShellFaceToken(faceStr)) return false;
        shellFields.set("openFaces", Text(faceStr));
      }
    } else if (node.field("face_axis") != null) {
      final ax = HxonLowererValues.resolveUnitVec3(eval, '$prefix.face_axis', {x: 0.0, y: 0.0, z: 1.0});
      if (ax == null) return false;
      shellFields.set("axis", List([Number(ax.x, ""), Number(ax.y, ""), Number(ax.z, "")]));
      shellFields.set("openFaces", Text("top"));
    }
    if (node.field("axis") != null) {
      final ax = HxonLowererValues.resolveUnitVec3(eval, '$prefix.axis', {x: 0.0, y: 0.0, z: 1.0});
      if (ax == null) return false;
      shellFields.set("axis", List([Number(ax.x, ""), Number(ax.y, ""), Number(ax.z, "")]));
    }
    if (node.field("x_axis") != null || node.field("xAxis") != null) {
      final xKey = node.field("x_axis") != null ? '$prefix.x_axis' : '$prefix.xAxis';
      final xAx = HxonLowererValues.resolveUnitVec3(eval, xKey, {x: 1.0, y: 0.0, z: 0.0});
      if (xAx == null) return false;
      shellFields.set("xAxis", List([Number(xAx.x, ""), Number(xAx.y, ""), Number(xAx.z, "")]));
    }
    final featRefKey = HxonLowererValues.fieldRefId(node, "feature")
      ?? HxonLowererValues.fieldRefId(node, "feature_tag");
    if (node.field("feature") != null || node.field("feature_tag") != null) {
      final tagTargetId = featRefKey != null ? (state.idByRef.get(featRefKey) ?? state.resolveRef(featRefKey)) : null;
      if (tagTargetId == null) return false;
      shellFields.set("feature", Text(tagTargetId));
    }
    state.loweredFeatures.push(BlueprintFeature(featId, "shell", shellFields));
    state.consumed.set(sourceId, true);
    return true;
  }

  static function lowerMirror(state:HxonLowererState, node:Block, prefix:String, featId:String):Bool {
    final eval = state.eval;
    final sourceId = state.solidInput(node, "source");
    if (sourceId == null) return false;

    final dpRef = HxonLowererValues.fieldRefId(node, "datum_plane");
    final dp = dpRef != null ? state.resolveDatumPlaneRef(dpRef) : null;
    if (node.field("datum_plane") != null && dp == null) return false;
    var defaultNormal:Vec3 = {x: 1.0, y: 0.0, z: 0.0};
    if (node.field("plane") != null) {
      final preset = switch PartFeatureSemantics.parsePlanePreset(HxonLowererValues.resolveText(eval, '$prefix.plane',
        "YZ")) {
          case Ok(p): p;
          case Err(_): return false;
        };
      final basis = PartFeatureSemantics.planePresetBasis(preset);
      defaultNormal = preset == PlaneXZ ? {x: 0.0, y: 1.0, z: 0.0} : {x: basis.nx, y: basis.ny, z: basis.nz};
    }
    final normal = dp != null
      ? {x: dp.nx, y: dp.ny, z: dp.nz}
      : HxonLowererValues.resolveUnitVec3(eval, '$prefix.normal', defaultNormal);
    if (normal == null) return false;
    final offsetVal = HxonLowererValues.resolveNum(eval, '$prefix.offset', 0.0);
    if (!Math.isFinite(offsetVal)) return false;

    final origin:Vec3 = dp != null ? {x: dp.ox, y: dp.oy, z: dp.oz} : FeatureGraphCurveOps.scale3(normal, offsetVal);
    final mode = HxonLowererValues.resolveText(eval, '$prefix.mode', "both");
    final explicitKeep:Null<Bool> = if (node.field("merge") != null) {
      HxonLowererValues.resolveBool(eval, '$prefix.merge', false);
    } else if (node.field("keep_original") != null) {
      HxonLowererValues.resolveBool(eval, '$prefix.keep_original', false);
    } else if (node.field("keepOriginal") != null) {
      HxonLowererValues.resolveBool(eval, '$prefix.keepOriginal', false);
    } else {
      null;
    };
    final keepOriginal = switch PartFeatureSemantics.resolveMirrorKeepOriginal(mode, explicitKeep) {
      case Ok(v): v;
      case Err(_): return false;
    };
    state.loweredFeatures.push(BlueprintFeature(featId, "mirror", [
      "source" => Text(sourceId),
      "origin" => List([
        Number(origin.x, "length"),
        Number(origin.y, "length"),
        Number(origin.z, "length")
      ]),
      "normal" => List([Number(normal.x, ""), Number(normal.y, ""), Number(normal.z, "")]),
      "keepOriginal" => Boolean(keepOriginal)
    ]));
    state.consumed.set(sourceId, true);
    return true;
  }

  static function lowerSplit(state:HxonLowererState, node:Block, prefix:String, featId:String):Bool {
    final eval = state.eval;
    final rawKeep = HxonLowererValues.resolveText(eval, '$prefix.keep', "positive");
    final keepsBoth = PartFeatureSemantics.splitKeepsBoth(rawKeep);
    if (!keepsBoth && node.field("secondary_body") != null) return false;
    final targetId = keepsBoth ? state.splitInput(node) : state.solidInput(node, "target");
    if (targetId == null) return false;

    final hasPlaneField = node.field("plane") != null;
    final dpRef = HxonLowererValues.fieldRefId(node, "plane");
    final dp = dpRef != null ? state.resolveDatumPlaneRef(dpRef) : null;
    if (hasPlaneField && dp == null) return false;

    final hasOrigin = node.field("origin") != null;
    final rawOrigin = hasOrigin ? HxonLowererValues.resolveRawVec3(eval, '$prefix.origin') : {x: 0.0, y: 0.0, z: 0.0};
    if (hasOrigin && rawOrigin == null) return false;
    final hasNormal = node.field("normal") != null;
    final rawNormal = hasNormal
      ? HxonLowererValues.resolveRawVec3(eval, '$prefix.normal')
      : {x: 0.0, y: 0.0, z: 1.0};
    if (hasNormal && rawNormal == null) return false;

    final offsetVal = HxonLowererValues.resolveNum(eval, '$prefix.offset', 0.0);
    final resolved = switch PartFeatureSemantics.resolveSplitPlane({
      datum: dp != null ? {ox: dp.ox, oy: dp.oy, oz: dp.oz, nx: dp.nx, ny: dp.ny, nz: dp.nz} : null,
      hasExplicitOrigin: hasOrigin,
      rawOx: rawOrigin?.x ?? 0.0,
      rawOy: rawOrigin?.y ?? 0.0,
      rawOz: rawOrigin?.z ?? 0.0,
      hasExplicitNormal: hasNormal,
      rawNx: rawNormal?.x ?? 0.0,
      rawNy: rawNormal?.y ?? 0.0,
      rawNz: rawNormal?.z ?? 1.0,
      offset: offsetVal,
      rawKeep: keepsBoth ? "positive" : rawKeep
    }) {
      case Ok(v): v;
      case Err(_): return false;
    };

    pushSplitHalf(state, featId, targetId, resolved, resolved.keepNegative);
    if (keepsBoth) {
      final secondary = node.field("secondary_body") == null ? null
        : HxonLowererValues.resolveText(eval, '$prefix.secondary_body', "");
      final secondaryName = switch Blueprint.parseBodyName(secondary ?? "_") {
        case Ok(name): secondary == null ? null : name;
        case Err(_): return false;
      };
      final names = switch state.bodies.splitNames(state.scope, targetId, secondaryName) {
        case Ok(found): found;
        case Err(_): return false;
      };
      final negativeId = featId + SPLIT_NEGATIVE_SUFFIX;
      pushSplitHalf(state, negativeId, targetId, resolved, true);
      state.negativeHalf = {id: negativeId, names: names};
    }
    state.consumed.set(targetId, true);
    return true;
  }

  /** Feature ID of a split's negative half after that of its positive half, when it keeps both. */
  static inline final SPLIT_NEGATIVE_SUFFIX = "__negative";

  /** One side of a split. Both sides of a two-sided split take the same solid. */
  static function pushSplitHalf(state:HxonLowererState, featId:String, targetId:String,
      resolved:PartFeatureSemantics.ResolvedSplitPlane, keepNegative:Bool):Void {
    state.loweredFeatures.push(BlueprintFeature(featId, "split", [
      "target" => Text(targetId),
      "origin" => List([
        Number(resolved.ox, "length"),
        Number(resolved.oy, "length"),
        Number(resolved.oz, "length")
      ]),
      "normal" => List([Number(resolved.nx, ""), Number(resolved.ny, ""), Number(resolved.nz, "")]),
      "keep" => Text(keepNegative ? "negative" : "positive")
    ]));

    final keepN:Vec3 = keepNegative
      ? {x: -resolved.nx, y: -resolved.ny, z: -resolved.nz}
      : {x: resolved.nx, y: resolved.ny, z: resolved.nz};
    final targetBox = state.boxMetaById.get(targetId);
    final snappedKeep = HxonLowererValues.snapCardinalAxis(keepN);
    if (targetBox != null && snappedKeep != null && !targetBox.faceHoles.keys().hasNext()) {
      var xmin = targetBox.xmin;
      var xmax = targetBox.xmax;
      var ymin = targetBox.ymin;
      var ymax = targetBox.ymax;
      var zmin = targetBox.zmin;
      var zmax = targetBox.zmax;
      if (snappedKeep.x > 0.5) xmin = Math.max(xmin, resolved.ox)
      else if (snappedKeep.x < -0.5) xmax = Math.min(xmax, resolved.ox)
      else if (snappedKeep.y > 0.5) ymin = Math.max(ymin, resolved.oy)
      else if (snappedKeep.y < -0.5) ymax = Math.min(ymax, resolved.oy)
      else if (snappedKeep.z > 0.5) zmin = Math.max(zmin, resolved.oz)
      else if (snappedKeep.z < -0.5) zmax = Math.min(zmax, resolved.oz);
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
    } else {
      final targetCyl = state.cylMetaById.get(targetId);
      if (targetCyl != null && !targetCyl.faceHoles.keys().hasNext()) {
        final dotAx = FeatureGraphCurveOps.dot3(keepN, targetCyl.axis);
        if (Math.abs(dotAx) > 1.0 - 1e-6) {
          final planeStation = FeatureGraphCurveOps.dot3(FeatureGraphCurveOps.sub3({
            x: resolved.ox,
            y: resolved.oy,
            z: resolved.oz
          }, targetCyl.origin),
            targetCyl.axis);
          var fromVal = targetCyl.from;
          var toVal = targetCyl.to;
          if (dotAx > 0.0) fromVal = Math.max(fromVal, planeStation)
          else toVal = Math.min(toVal, planeStation);
          if (toVal > fromVal + 1e-6) {
            state.cylMetaById.set(featId, {
              origin: targetCyl.origin,
              axis: targetCyl.axis,
              from: fromVal,
              to: toVal,
              radius: targetCyl.radius,
              faceHoles: Map()
            });
          }
        }
      }
    }
  }

  static function lowerDraft(state:HxonLowererState, node:Block, prefix:String, featId:String):Bool {
    final eval = state.eval;
    // Only exact geometry can find the wall the document picks (e.g. examples/drafted-tray.part.hxon).
    if (!state.documentNames() && (node.field("face_name") != null || node.field("face_axis") != null)) return false;
    final sourceId = state.solidInput(node, "source");
    final angleDeg = switch PartFeatureSemantics.validateDraftAngleDeg(HxonLowererValues.resolveAngleDeg(eval,
      '$prefix.angle', 0.0), true) {
        case Ok(v): v;
        case Err(_): return false;
      };
    final pull = HxonLowererValues.resolveUnitVec3(eval, '$prefix.pull', {x: 0.0, y: 0.0, z: 1.0});
    if (sourceId == null || pull == null) return false;

    final neutralOrigin:Vec3 = if (node.field("neutral_origin") != null) {
      final rawOrig = HxonLowererValues.resolveRawVec3(eval, '$prefix.neutral_origin');
      if (rawOrig == null) return false;
      rawOrig;
    } else {
      final offsetVal = HxonLowererValues.resolveNum(eval, '$prefix.offset', 0.0);
      if (!Math.isFinite(offsetVal)) return false;
      FeatureGraphCurveOps.scale3(pull, offsetVal);
    };
    final draftFields:Map<String, Value> = [
      "source" => Text(sourceId),
      "angle" => Number(angleDeg, ""),
      "pull" => List([Number(pull.x, ""), Number(pull.y, ""), Number(pull.z, "")]),
      "neutralOrigin" => List([
        Number(neutralOrigin.x, "length"),
        Number(neutralOrigin.y, "length"),
        Number(neutralOrigin.z, "length")
      ])
    ];
    final featRefKey = HxonLowererValues.fieldRefId(node, "feature")
      ?? HxonLowererValues.fieldRefId(node, "feature_tag");
    if (node.field("feature") != null || node.field("feature_tag") != null) {
      final tagTargetId = featRefKey != null ? (state.idByRef.get(featRefKey) ?? state.resolveRef(featRefKey)) : null;
      if (tagTargetId == null) return false;
      draftFields.set("feature", Text(tagTargetId));
    }
    if (state.documentNames()) {
      final picks = documentPicks(state, node, sourceId);
      if (picks == null) return false;
      draftFields.set("picks", picks);
    }
    state.loweredFeatures.push(BlueprintFeature(featId, "draft", draftFields));
    state.consumed.set(sourceId, true);
    return true;
  }

  /** The elements the document picks for `node`, or null to leave them to the selector of its fields. */
  static function documentPicks(state:HxonLowererState, node:Block, sourceId:String):Null<Value> {
    final picks = state.geometry?.pickedElements(node, sourceId);
    return picks == null ? null : List([for (index in picks) Text('$index')]);
  }

  static function lowerFaceEdit(state:HxonLowererState, node:Block, prefix:String, featId:String):Bool {
    final eval = state.eval;
    final sourceId = state.solidInput(node, "source");
    if (sourceId == null) return false;
    var madeBy:Null<String> = null;
    if (node.field("feature") != null) {
      final maker = state.resolveRef(HxonLowererValues.fieldRefId(node, "feature"));
      if (maker == null) return false;
      madeBy = state.faceTag(maker);
    }
    final faces = HxonLowererValues.resolveStringList(eval, '$prefix.faces');
    final indices = HxonLowererValues.resolveIntList(eval, '$prefix.face_indices');
    final radius = HxonLowererValues.resolveOptNum(eval, '$prefix.radius');
    // What does not resolve is for the document to report.
    if ((node.field("faces") != null && faces == null) || (node.field("face_indices") != null && indices == null)
      || (node.field("radius") != null && radius == null)) {
      return false;
    }
    final selector = HxonLowererValues.resolveText(eval, '$prefix.select', "");
    final choice = SolidEdits.resolveFaces({
      faces: faces,
      indices: indices,
      madeBy: madeBy,
      selector: selector == "" ? null : selector,
      radius: radius
    });
    final edit = switch choice {
      case Ok(found) if (node.kind == "offset_face"):
        SolidEdits.resolveOffset(found, HxonLowererValues.resolveOptNum(eval, '$prefix.distance'));
      case Ok(found): Ok(DeleteFaces(found));
      case Err(reason): Err(reason);
    };
    return pushEdit(state, featId, sourceId, edit);
  }

  static function pushEdit(state:HxonLowererState, featId:String, sourceId:String,
      edit:Result<SolidEdit, String>, ?picks:Array<Int>):Bool {
    return switch edit {
      case Ok(found):
        state.loweredFeatures.push(SolidEdits.blueprint(featId, sourceId, found, picks));
        state.consumed.set(sourceId, true);
        true;
      case Err(_): false;
    };
  }

  static function lowerFinish(state:HxonLowererState, node:Block, prefix:String, featId:String):Bool {
    final eval = state.eval;
    final isFillet = node.kind == "fillet";
    final sourceId = state.solidInput(node, "source");
    if (sourceId == null) return false;
    final shaped = node.field("radius_start") != null || node.field("radius_end") != null
      || node.children.exists(child -> child.kind == "stop");
    if (isFillet && (shaped || node.field("mode") != null || node.field("center_face") != null
      || node.field("side_faces") != null)) {
      if (HxonLowererValues.resolveText(eval, '$prefix.mode', "constant") == "full_round") {
        final center = HxonLowererValues.resolveText(eval, '$prefix.center_face', "");
        final sides = HxonLowererValues.resolveStringList(eval, '$prefix.side_faces');
        if (shaped || node.field("radius") != null || (node.field("side_faces") != null && sides == null)) return false;
        return pushEdit(state, featId, sourceId, SolidEdits.resolveFullRound(center, sides));
      }
      if (shaped) return lowerVariableFillet(state, node, prefix, featId, sourceId);
      if (node.field("center_face") != null || node.field("side_faces") != null) return false;
    }
    final picks = documentPicks(state, node, sourceId);
    if (picks != null) {
      final amountField = isFillet ? "radius" : "distance";
      final amount = PartFeatureSemantics.validateFinishAmount(node.kind,
        HxonLowererValues.resolveOptNum(eval, '$prefix.$amountField'));
      return switch amount {
        case Ok(value):
          state.loweredFeatures.push(BlueprintFeature(featId, node.kind, [
            "source" => Text(sourceId),
            amountField => Number(value, "length"),
            "picks" => picks
          ]));
          state.consumed.set(sourceId, true);
          true;
        case Err(_): false;
      };
    }
    if (state.documentNames()) return false;
    return lowerSelectedFinish(state, node, prefix, featId, sourceId, isFillet
      ? HxonLowererValues.resolveOptNum(eval, '$prefix.radius')
      : HxonLowererValues.resolveOptNum(eval, '$prefix.distance'));
  }

  static function lowerVariableFillet(state:HxonLowererState, node:Block, prefix:String, featId:String,
      sourceId:String):Bool {
    final eval = state.eval;
    if (node.field("radius") != null) return false;
    final stops:Array<RadiusStop> = [];
    for (child in node.children) {
      if (child.kind != "stop") continue;
      final path = HxonPath.blockPath(child);
      final u = HxonLowererValues.resolveOptNum(eval, '$path.at');
      final radius = HxonLowererValues.resolveOptNum(eval, '$path.radius');
      if (u == null || radius == null) return false;
      stops.push({u: u, radius: radius});
    }
    final edit = SolidEdits.resolveRadiusLaw(HxonLowererValues.resolveOptNum(eval, '$prefix.radius_start'),
      HxonLowererValues.resolveOptNum(eval, '$prefix.radius_end'), stops);
    final picks = state.geometry?.pickedElements(node, sourceId);
    if (picks != null) return pushEdit(state, featId, sourceId, edit, picks);
    if (state.documentNames()) return false;
    // The selector is that of a constant fillet, whose radius then makes way for the law.
    if (!edit.isOk() || !lowerSelectedFinish(state, node, prefix, featId, sourceId, 1.0)) return false;
    final feature = state.loweredFeatures.pop();
    if (feature == null) return false;
    feature.fields.remove("radius");
    return switch edit {
      case Ok(found):
        for (name => value in SolidEdits.blueprint(featId, sourceId, found).fields) feature.fields.set(name, value);
        state.loweredFeatures.push(feature);
        true;
      case Err(_): false;
    };
  }

  /** A fillet or chamfer of `size` on the edges its fields select rather than pick. */
  static function lowerSelectedFinish(state:HxonLowererState, node:Block, prefix:String, featId:String,
      sourceId:String, size:Null<Float>):Bool {
    final eval = state.eval;
    final isFillet = node.kind == "fillet";
    // Preserve clean Ok(null) fallback to DocumentHxon for explicit edge-ID picks,
    // edge geometry predicates or vertex picks.
    if (node.children.exists(child -> child.kind != "stop")
      || node.field("edge_name") != null
      || node.field("vertex") != null
      || node.field("vertices") != null) {
      return false;
    }
    var expectedCount:Null<Int> = null;
    if (node.field("expected_count") != null) {
      final rawCount = HxonLowererValues.resolveOptNum(eval, '$prefix.expected_count');
      if (rawCount == null || !Math.isFinite(rawCount) || rawCount <= 0.0 || Math.floor(rawCount) != rawCount) {
        return false;
      }
      expectedCount = Math.round(rawCount);
    }
    if (node.field("edge_geometry") != null) {
      final geom = HxonLowererValues.resolveText(eval, '$prefix.edge_geometry', "any");
      if (geom != "any") return false;
    }
    final amount = switch PartFeatureSemantics.validateFinishAmount(node.kind, size) {
      case Ok(v): v;
      case Err(_): return false;
    };

    final finishFields:Map<String, Value> = [
      "source" => Text(sourceId),
      (isFillet ? "radius" : "distance") => Number(amount, "length")
    ];
    var resolvedAxis:Null<Vec3> = null;
    final selectorTokens:Array<String> = [];

    // 1. Direct FeatureGraph selector fields (`edges` / `selector`)
    final edgesKey = if (node.field("edges") != null) '$prefix.edges' else if (node.field("selector") != null)
      '$prefix.selector' else null;
    if (edgesKey != null) {
      final edgeList = HxonLowererValues.resolveStringList(eval, edgesKey);
      if (edgeList != null) {
        for (tok in edgeList) selectorTokens.push(tok);
      } else {
        final edgeStr = HxonLowererValues.resolveText(eval, edgesKey, "");
        if (edgeStr == "") return false;
        selectorTokens.push(edgeStr);
      }
    }

    // 2. Standard .part.hxon geometric query fields (`edge_position`, `edge_parallel`, `edge_axis`)
    if (node.field("edge_position") != null) {
      switch PartFeatureSemantics.edgePositionSelectors(HxonLowererValues.resolveText(eval, '$prefix.edge_position',
        "all")) {
        case Ok(tokens):
          for (tok in tokens) selectorTokens.push(tok);
        case Err(_):
          return false;
      }
    }
    if (node.field("edge_axis") != null) {
      final ax = HxonLowererValues.resolveUnitVec3(eval, '$prefix.edge_axis', {x: 0.0, y: 0.0, z: 1.0});
      if (ax == null) return false;
      resolvedAxis = ax;
    } else if (node.field("axis") != null) {
      final ax = HxonLowererValues.resolveUnitVec3(eval, '$prefix.axis', {x: 0.0, y: 0.0, z: 1.0});
      if (ax == null) return false;
      resolvedAxis = ax;
    }
    if (node.field("edge_parallel") != null) {
      final par = HxonLowererValues.resolveUnitVec3(eval, '$prefix.edge_parallel', {x: 0.0, y: 0.0, z: 1.0});
      if (par == null) return false;
      if (resolvedAxis != null && Math.abs(FeatureGraphCurveOps.dot3(resolvedAxis, par)) < 1.0 - 1e-6) return false;
      resolvedAxis = par;
      selectorTokens.push("vertical");
    }

    // Validate and normalize every selector token via shared PartFeatureSemantics.
    final normalizedSelectors = switch PartFeatureSemantics.normalizeEdgeSelectorTokens(selectorTokens, false) {
      case Ok(kinds): kinds;
      case Err(_): return false;
    };
    if (normalizedSelectors.length == 1) {
      finishFields.set("edges", Text(PartFeatureSemantics.edgeSelectorToken(normalizedSelectors[0])));
    } else if (normalizedSelectors.length > 1) {
      finishFields.set("edges", List([
        for (kind in normalizedSelectors) Text(PartFeatureSemantics.edgeSelectorToken(kind))
      ]));
    }

    // 3. Optional feature tag lineage filter (`feature` / `feature_tag`)
    final featRefKey = HxonLowererValues.fieldRefId(node, "feature")
      ?? HxonLowererValues.fieldRefId(node, "feature_tag");
    if (node.field("feature") != null || node.field("feature_tag") != null) {
      final tagTargetId = featRefKey != null ? (state.idByRef.get(featRefKey) ?? state.resolveRef(featRefKey)) : null;
      if (tagTargetId == null) return false;
      finishFields.set("feature", Text(tagTargetId));
    }

    if (resolvedAxis != null) {
      finishFields.set("axis", List([
        Number(resolvedAxis.x, ""),
        Number(resolvedAxis.y, ""),
        Number(resolvedAxis.z, "")
      ]));
    }
    if (expectedCount != null) {
      finishFields.set("expectedCount", Number(expectedCount, ""));
    }

    state.loweredFeatures.push(BlueprintFeature(featId, isFillet ? "fillet" : "chamfer", finishFields));
    state.consumed.set(sourceId, true);

    // Preserve planar top/bottom cap metadata when rounding or chamfering the 4 edges of a box
    // parallel to a cardinal axis so downstream holes stay on the unified FeatureGraph engine.
    final sourceBox = state.boxMetaById.get(sourceId);
    final snappedAxis = resolvedAxis != null ? HxonLowererValues.snapCardinalAxis(resolvedAxis) : null;
    if (sourceBox != null && snappedAxis != null && normalizedSelectors.length == 1
      && normalizedSelectors[0] == SelectVertical && !sourceBox.faceHoles.keys().hasNext()) {
      final cx = (sourceBox.xmin + sourceBox.xmax) * 0.5;
      final cy = (sourceBox.ymin + sourceBox.ymax) * 0.5;
      final cz = (sourceBox.zmin + sourceBox.zmax) * 0.5;
      final hx = (sourceBox.xmax - sourceBox.xmin) * 0.5;
      final hy = (sourceBox.ymax - sourceBox.ymin) * 0.5;
      final hz = (sourceBox.zmax - sourceBox.zmin) * 0.5;
      final xDir = HxonLowererValues.holeXDirection(snappedAxis);
      final yDir = FeatureGraphCurveOps.cross3(snappedAxis, xDir);
      final halfU = Math.abs(xDir.x) * hx + Math.abs(xDir.y) * hy + Math.abs(xDir.z) * hz;
      final halfV = Math.abs(yDir.x) * hx + Math.abs(yDir.y) * hy + Math.abs(yDir.z) * hz;
      final halfN = Math.abs(snappedAxis.x) * hx + Math.abs(snappedAxis.y) * hy + Math.abs(snappedAxis.z) * hz;
      if (amount > 0.0 && amount < halfU - 1e-3 && amount < halfV - 1e-3) {
        final octagon:Array<LoweredPoint2D> = [
          {x: -halfU + amount, y: -halfV},
          {x: halfU - amount, y: -halfV},
          {x: halfU, y: -halfV + amount},
          {x: halfU, y: halfV - amount},
          {x: halfU - amount, y: halfV},
          {x: -halfU + amount, y: halfV},
          {x: -halfU, y: halfV - amount},
          {x: -halfU, y: -halfV + amount}
        ];
        final capArea = 4.0 * halfU * halfV - 2.0 * amount * amount;
        state.extrudeCapMetaById.set(featId, {
          origin: {x: cx, y: cy, z: cz},
          xDir: xDir,
          yDir: yDir,
          normal: snappedAxis,
          from: -halfN,
          to: halfN,
          outer: octagon,
          holes: [],
          centroidU: 0.0,
          centroidV: 0.0,
          area: capArea,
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
