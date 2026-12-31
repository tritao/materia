package materia.cad.ir;

import materia.component.Blueprint;
import materia.cad.ir.FeatureGraphCurveOps.Vec3;
import materia.cad.ir.FeatureGraphProgram.FeatureGraphBounds;
import materia.cad.ir.FeatureGraphProgram.FeatureGraphImportedMesh;
import materia.cad.ir.FeatureGraphProgram.FeatureGraphProgramData;
import materia.cad.ir.HxonFeatureLowerer.HxonLowererState;
import materia.cad.ir.HxonLowererValues.HxonBlockEntry;
import materia.cad.ir.HxonLowererValues.HxonBoxTrackMeta;
import materia.cad.ir.HxonLowererValues.HxonCylTrackMeta;
import materia.cad.ir.HxonLowererValues.HxonDatumAxis;
import materia.cad.ir.HxonLowererValues.HxonLoweredPath3D;
import materia.cad.ir.PartBodyTable.PartBodyHead;
import materia.cad.ir.PartBodyTable.PartBodyMetadata;
import materia.cad.ir.PartBodyTable.PartBodyScope;
import materia.cad.ir.PartFeatureSemantics.ResolvedThreadSpec;
import materia.component.Blueprint.BlueprintFeature;
import materia.component.Blueprint.PartBodySource;
import std.collections.ReadonlyArray;
import std.document.Block;
import std.document.Document;
import std.expression.Context;
import std.expression.Evaluator;
import std.expression.Expression;
import std.expression.Units;
import std.expression.Value;
import std.schema.HxonPath;

/**
 * Pure-data result of lowering a part into unified `FeatureGraph` IR. `outputFeatureId` is null when the result is
 * every solid no other feature uses, as for a part of several bodies. `bodies` is empty when a caller asked for a
 * single feature of the history rather than the part.
 */
struct LoweredFeatureGraph {
  public final features:ReadonlyArray<BlueprintFeature>;
  public final outputFeatureId:Null<String>;
  public final tagPrefix:String;
  public final importedMeshes:ReadonlyArray<FeatureGraphImportedMesh> = [];
  public final bodies:ReadonlyArray<PartBodyHead> = [];

  /** Just the body `name` and the features it is made from, which keep their IDs and so their persistent names. */
  public function forBody(name:String):Result<LoweredFeatureGraph, String> {
    final body = bodies.find(item -> item.name == name);
    if (body == null)
      return Err('Part has no body "$name" (bodies: ${[for (item in bodies) item.name].join(", ")})');
    return Ok(LoweredFeatureGraph(featuresOf([body]), body.featureId, tagPrefix, importedMeshes, [body]));
  }

  /** The part without its tool and construction bodies, or null when it exports none. */
  public function exportedOnly():Null<LoweredFeatureGraph> {
    if (bodies.length < 2) return this;
    final exported = [for (body in bodies) if (body.metadata.export) body];
    if (exported.length == 0) return null;
    // An output the document names is the whole result.
    final output = outputFeatureId;
    if (output != null) {
      final chosen = bodies.find(item -> item.featureId == output);
      return chosen == null ? this : LoweredFeatureGraph(featuresOf([chosen]), output, tagPrefix, importedMeshes,
        [chosen]);
    }
    if (exported.length == 1) {
      return LoweredFeatureGraph(featuresOf(exported), exported[0].featureId, tagPrefix, importedMeshes, exported);
    }
    final kept = featuresOf(exported);
    final used = Map<String, Bool>();
    for (feature in kept) {
      for (id in inputsOf(feature)) used.set(id, true);
    }
    // The result is every unused solid, so a body kept as a combine tool goes in as a copy.
    final heads:Array<PartBodyHead> = [];
    for (body in exported) {
      if (!used.exists(body.featureId)) {
        heads.push(body);
        continue;
      }
      final copyId = body.featureId + "__body";
      kept.push(BlueprintFeature(copyId, "place", ["source" => Text(body.featureId)]));
      heads.push(PartBodyHead(body.name, copyId, body.metadata));
    }
    return LoweredFeatureGraph(kept, null, tagPrefix, importedMeshes, heads);
  }

  function featuresOf(heads:Array<PartBodyHead>):Array<BlueprintFeature> {
    final needed = Map<String, Bool>();
    for (body in heads) needed.set(body.featureId, true);
    var index = features.length;
    while (--index >= 0) {
      final feature = features[index];
      if (!needed.exists(feature.id)) continue;
      for (id in inputsOf(feature)) needed.set(id, true);
    }
    return [for (feature in features) if (needed.exists(feature.id)) feature];
  }

  /** Every feature `feature` names: the solids it takes and the one its edge or face selector is limited to. */
  public static function inputsOf(feature:BlueprintFeature):Array<String> {
    final ids:Array<String> = [];
    for (key in ["target", "source", "first", "second", "tool", "feature"]) {
      if (feature.fields.get(key) is Text(id)) ids.push(id);
    }
    return ids;
  }
}

/** Optional lowering configuration for `FeatureGraphLowerer.lowerPartBody` and `lowerPartProgram`. */
typedef PartLowerOptions = {
  ?circularSegments:Int,
  ?solvedProfiles:Map<String, SolvedSketchProfile>,
  ?targetOutputId:String,
  ?importedMeshesBySha:Map<String, FeatureGraphImportedMesh>,
  ?componentId:String,
  /** Keep tool and construction bodies, and list every body in the output table. */
  ?allBodies:Bool
}

/** Kernel-free 2D point in millimetres. */
typedef LoweredPoint2D = {
  x:Float,
  y:Float
}

/** Kernel-free 3D workplane (origin + orthonormal `x`, `y`, `normal` basis in millimetres). */
struct LoweredPlane3D {
  public final ox:Float;
  public final oy:Float;
  public final oz:Float;
  public final xx:Float;
  public final xy:Float;
  public final xz:Float;
  public final yx:Float;
  public final yy:Float;
  public final yz:Float;
  public final nx:Float;
  public final ny:Float;
  public final nz:Float;

  public static function planeXY(ox:Float = 0.0, oy:Float = 0.0, oz:Float = 0.0):LoweredPlane3D
    return LoweredPlane3D(ox, oy, oz, 1.0, 0.0, 0.0, 0.0, 1.0, 0.0, 0.0, 0.0, 1.0);

  public static function planeXZ(ox:Float = 0.0, oy:Float = 0.0, oz:Float = 0.0):LoweredPlane3D
    return LoweredPlane3D(ox, oy, oz, 1.0, 0.0, 0.0, 0.0, 0.0, 1.0, 0.0, -1.0, 0.0);

  public static function planeYZ(ox:Float = 0.0, oy:Float = 0.0, oz:Float = 0.0):LoweredPlane3D
    return LoweredPlane3D(ox, oy, oz, 0.0, 1.0, 0.0, 0.0, 0.0, 1.0, 1.0, 0.0, 0.0);

  /** Shift plane origin along its normal by `distance`. */
  public function offsetAlongNormal(distance:Float):LoweredPlane3D {
    if (distance == 0.0) return this;
    return LoweredPlane3D(ox + nx * distance, oy + ny * distance, oz + nz * distance, xx, xy, xz, yx, yy, yz,
      nx, ny, nz);
  }

  /** Translate plane origin by `(dx, dy, dz)` in world space. */
  public function translateOrigin(dx:Float, dy:Float, dz:Float):LoweredPlane3D {
    if (dx == 0.0 && dy == 0.0 && dz == 0.0) return this;
    return LoweredPlane3D(ox + dx, oy + dy, oz + dz, xx, xy, xz, yx, yy, yz, nx, ny, nz);
  }

  /** Construct an orthonormal plane from origin, xDirection, and normal (matching `materia.cad.modeling.Plane`). */
  public static function fromOriginXNormal(origin:Vec3, xDirection:Vec3, normal:Vec3):LoweredPlane3D {
    final nLen = Math.sqrt(normal.x * normal.x + normal.y * normal.y + normal.z * normal.z);
    final fnx = nLen > 1e-12 ? normal.x / nLen : 0.0;
    final fny = nLen > 1e-12 ? normal.y / nLen : 0.0;
    final fnz = nLen > 1e-12 ? normal.z / nLen : 1.0;

    final dotXN = xDirection.x * fnx + xDirection.y * fny + xDirection.z * fnz;
    final px = xDirection.x - fnx * dotXN;
    final py = xDirection.y - fny * dotXN;
    final pz = xDirection.z - fnz * dotXN;
    final pLen = Math.sqrt(px * px + py * py + pz * pz);
    final fxx = pLen > 1e-12 ? px / pLen : 1.0;
    final fxy = pLen > 1e-12 ? py / pLen : 0.0;
    final fxz = pLen > 1e-12 ? pz / pLen : 0.0;

    final fyx = fny * fxz - fnz * fxy;
    final fyy = fnz * fxx - fnx * fxz;
    final fyz = fnx * fxy - fny * fxx;
    return LoweredPlane3D(origin.x, origin.y, origin.z, fxx, fxy, fxz, fyx, fyy, fyz, fnx, fny, fnz);
  }
}

/** Pure-data 2D sketch or profile description anchored on a `LoweredPlane3D`. */
typedef LoweredProfile2D = {
  final plane:LoweredPlane3D;
  final shapeKind:String;
  final isRectangle:Bool;
  final isCircle:Bool;
  final width:Float;
  final height:Float;
  final radius:Float;
  final outer:Array<LoweredPoint2D>;
  final holes:Array<Array<LoweredPoint2D>>;
  final ?outerEdgeIds:Array<String>;
  /** Null when the document gives the profile no persistent names. */
  final ?names:LoweredProfileNames;
}

/**
 * Persistent names of a profile: the tag of its sketch, its face, and the curve each edge of each loop lies on.
 * `outline` is the outer loop `outer` names, counter-clockwise; `holes` names the edges of the profile's own holes.
 */
struct LoweredProfileNames {
  public final sketch:String;
  public final face:String;
  public final outline:Array<LoweredPoint2D>;
  public final outer:Array<String>;
  public final holes:Array<Array<String>> = [];

  /**
   * Names for a profile of block `id`, or null when the block has no ID to name it by or two of its loops have a
   * curve of the same name, which the document tells apart by the order it builds them in.
   */
  public static function of(id:Null<String>, face:String, outline:Array<LoweredPoint2D>, outer:Array<String>,
      ?holes:Array<Array<String>>):Null<LoweredProfileNames> {
    if (id == null) return null;
    final loopOf = Map<String, Int>();
    for (index => loop in [outer].concat(holes ?? [])) {
      for (curve in loop) {
        if ((loopOf.get(curve) ?? index) != index) return null;
        loopOf.set(curve, index);
      }
    }
    return LoweredProfileNames("hxon-" + id, face, outline, outer, holes ?? []);
  }

  /** The names after the profile is mirrored and each loop turned back to its own direction. */
  public function reversedLoops():LoweredProfileNames
    return LoweredProfileNames(sketch, face, outline, reversed(outer), [for (hole in holes) reversed(hole)]);

  /** The names of a loop's edges after its points are reversed. */
  public static function reversed(edges:Array<String>):Array<String> {
    final count = edges.length;
    return [for (i in 0...count) edges[(2 * count - 2 - i) % count]];
  }

  /** The name of a face bounded by the curves `ids`. */
  public static function regionOf(ids:Array<String>):String {
    final sorted = ids.copy();
    std.Comparison.sort(sorted);
    return "r." + sorted.join("+");
  }

  /** Whether every edge is a curve of its own, so none is a piece of an arc. */
  public function isStraight():Bool {
    for (loop in [outer].concat(holes)) {
      for (i in 0...loop.length) {
        if (loop[i] == loop[(i + 1) % loop.length]) return false;
      }
    }
    return true;
  }

  /** The `curves` field of an `extrude` feature. */
  public function encode():Value {
    final all = [sketch, face].concat(outer);
    for (hole in holes) {
      for (curve in hole) all.push(curve);
    }
    return List([for (name in all) Text(name)]);
  }
}

/** The planar face a hole enters: its workplane with the outward normal, and how deep the solid is behind it. */
struct LoweredHoleFace {
  public final plane:LoweredPlane3D;
  public final span:Float;
}

/**
 * Exact geometry of the features lowered so far, for what pure data cannot give: a sketch on a face and a hole in a
 * named face. A lowering that has it names every face as the part document does.
 */
interface PartGeometry {
  /** Where the lowering puts its features, so after a failure these are the ones before it. */
  function features():Array<BlueprintFeature>;
  /** Likewise for the imported meshes its features number. */
  function importedMeshes():Array<FeatureGraphImportedMesh>;
  function expressionContext():Context;
  /** Whether to refuse the features whose faces the document may name otherwise. */
  function requiresDocumentNames():Bool;
  /** Solve sketch `node`, which lies on `plane` unless it has a support. `resolve` lowers a feature it refers to. */
  function solveSketch(node:Block, plane:Null<LoweredPlane3D>,
      resolve:(String) -> Null<String>):Null<SolvedSketchProfile>;
  /** Likewise for an open path, with its curves. */
  function solvePath(node:Block, plane:Null<LoweredPlane3D>,
      resolve:(String) -> Null<String>):Null<HxonLoweredPath3D>;
  /** The face datum plane `node` is attached to, before its offset. */
  function supportPlane(node:Block, resolve:(String) -> Null<String>):Null<LoweredPlane3D>;
  function holeFace(node:Block, targetId:String):Null<LoweredHoleFace>;
  function solidBounds(id:String):Null<FeatureGraphBounds>;
  /** The input standing for the solid of `node`, for a block whose shape no operation makes: a file or a sheet. */
  function documentSolid(node:Block):Null<FeatureGraphImportedMesh>;
  /** The input standing for the cutter of thread `id`, which the document names as a solid of its own. */
  function threadCutter(id:String, spec:ResolvedThreadSpec, origin:Vec3, axis:Vec3,
      xAxis:Null<Vec3>):Null<FeatureGraphImportedMesh>;
  /**
   * The indices of the edges a finish `node`, or the faces a shell or draft, picks on `sourceId`: none for all edges.
   * Null when the document has no such elements.
   */
  function pickedElements(node:Block, sourceId:String):Null<Array<Int>>;
}

/** Pre-solved constrained sketch profile supplied during live drag fast previews. */
typedef SolvedSketchProfile = {
  final profile:LoweredProfile2D;
  final supportId:Null<String>;
}

/**
 * Pure-data Layer-1 lowerer from `.part.hxon` documents (`block`, `cylinder`, primitive `sketch`
 * including `rectangle`/`circle`/`rounded-rectangle`/`slot` + `extrude`/`revolve`, polygonal
 * `profile` + `extrude`/`revolve`, unconstrained closed-loop `constrained` sketches with optional
 * inner cutouts + `extrude`/`revolve`, `plain`/`counterbore`/`countersink` `hole`, `thread`,
 * `boolean`, `linearPattern`, `circularPattern`) into unified `FeatureGraph` IR.
 *
 * Documents using B-Rep-only operations outside the flat batch IR (constraint-solved sketches,
 * arcs/circles in constrained sketches, fillets, chamfers, sweeps, lofts, shells, drafts, mirrors,
 * sheet-metal, pinned assets, countersunk holes, non-mm units, or suppressed features) return
 * `Ok(null)` so `materia-cad` falls back cleanly to `DocumentHxon`.
 */
class FeatureGraphLowerer {
  /**
   * Parse and lower a `.part.hxon` source string into pure-data `BlueprintFeature` IR.
   *
   * Optional `params` override matching `param` block values directly in the expression evaluator.
   * Optional `solvedProfiles` supply pre-solved constrained sketches for live-drag fast previews.
   * Optional `targetOutputId` selects a mid-history feature instead of the final part output.
   * The result leaves out bodies the part does not export, unless `allBodies`.
   */
  public static function tryLowerSource(source:String, ?params:Map<String, Value>,
      ?solvedProfiles:Map<String, SolvedSketchProfile>,
      ?targetOutputId:String,
      ?importedMeshesBySha:Map<String, FeatureGraphImportedMesh>,
      allBodies:Bool = false):Result<Null<LoweredFeatureGraph>, String> {
    final doc = switch Document.parse(source) {
      case Ok(parsed): parsed;
      case Err(problem): return Err(problem.message);
    };
    return Ok(tryLowerParsedDocument(doc, params, solvedProfiles, targetOutputId, importedMeshesBySha, allBodies));
  }

  /**
   * Lower any single-part `PartBodySource` (`Features` or `HxonSource`) into pure-data
   * `LoweredFeatureGraph` IR. Returns `Ok(null)` when an `HxonSource` requires full B-Rep
   * (`DocumentHxon`) evaluation. An `HxonSource` that names a body lowers to that body alone.
   */
  public static function lowerPartBody(source:PartBodySource,
      ?options:PartLowerOptions):Result<Null<LoweredFeatureGraph>, String> {
    return switch source {
      case Features(features):
        Ok(LoweredFeatureGraph(features, options?.targetOutputId, "bp-"));
      case HxonSource(_, hxonSource, params, bodyName):
        final lowered = try tryLowerSource(hxonSource, params, options?.solvedProfiles, options?.targetOutputId,
          options?.importedMeshesBySha, bodyName != null || (options?.allBodies ?? false));
        lowered == null || bodyName == null ? Ok(lowered) : Ok(try lowered.forBody(bodyName));
    };
  }

  /**
   * Lower and encode any single-part `PartBodySource` (`Features` or `HxonSource`) directly
   * into a backend-agnostic `FeatureGraphProgramData`. Returns `Ok(null)` when an `HxonSource`
   * requires full B-Rep (`DocumentHxon`) evaluation.
   */
  public static function lowerPartProgram(source:PartBodySource,
      ?options:PartLowerOptions):Result<Null<FeatureGraphProgramData>, String> {
    final lowered = try lowerPartBody(source, options);
    if (lowered == null) return Ok(null);
    final ownerLabel = options?.componentId ?? switch source {
      case Features(_): "FeatureGraph";
      case HxonSource(_, _, _): "HxonPart";
    };
    final program = try FeatureGraphProgram.fromFeatures(lowered.features, options?.circularSegments ?? 0,
      lowered.tagPrefix, lowered.outputFeatureId, ownerLabel, lowered.importedMeshes, lowered.bodies);
    return Ok(program);
  }

  /**
   * Parse, lower, and encode a `.part.hxon` source string directly into a `FeatureGraphProgramData`.
   * Returns `Ok(null)` when the document requires full B-Rep (`DocumentHxon`) evaluation.
   */
  public static function lowerHxonPart(source:String, ?params:Map<String, Value>, circularSegments:Int = 0,
      ?solvedProfiles:Map<String, SolvedSketchProfile>,
      ?targetOutputId:String,
      ?importedMeshesBySha:Map<String, FeatureGraphImportedMesh>):Result<Null<FeatureGraphProgramData>, String> {
    return lowerPartProgram(HxonSource("", source, params ?? Map()), {
      circularSegments: circularSegments,
      solvedProfiles: solvedProfiles,
      targetOutputId: targetOutputId,
      importedMeshesBySha: importedMeshesBySha
    });
  }

  /**
   * Attempt to lower an already-parsed `std.document.Document` into `LoweredFeatureGraph`. The result leaves out
   * bodies the part does not export, unless `allBodies`. With `geometry` it also lowers what depends on earlier faces.
   */
  public static function tryLowerParsedDocument(doc:Document, ?params:Map<String, Value>,
      ?solvedProfiles:Map<String, SolvedSketchProfile>,
      ?targetOutputId:String,
      ?importedMeshesBySha:Map<String, FeatureGraphImportedMesh>,
      allBodies:Bool = false,
      ?geometry:PartGeometry):Null<LoweredFeatureGraph> {
    if (doc.roots.length != 1 || doc.roots[0].kind != "part") return null;
    final root = doc.roots[0];

    final ctx = geometry?.expressionContext() ?? Units.metricMm();
    final bindings = Map<String, Expression>();
    final aliases = Map<String, String>();
    final prefixOf = Map<Block, String>();
    final counts = Map<String, Int>();
    final allNodes:Array<Block> = [];

    final queue:Array<Block> = [root];
    var qIdx = 0;
    while (qIdx < queue.length) {
      final b = queue[qIdx++];
      allNodes.push(b);
      final base = HxonPath.blockPath(b);
      counts.set(base, (counts.get(base) ?? 0) + 1);
      for (ch in b.children) queue.push(ch);
    }

    final seen = Map<String, Int>();
    for (b in allNodes) {
      final base = HxonPath.blockPath(b);
      final total = counts.get(base) ?? 1;
      final prefix = if (total == 1) {
        base;
      } else {
        final idx = (seen.get(base) ?? 0) + 1;
        seen.set(base, idx);
        '$base~$idx';
      };
      prefixOf.set(b, prefix);
      if (b.id != null) aliases.set(b.id, prefix);
      for (field in b.fields) {
        bindings.set('$prefix.${field.name}', field.expression);
      }
    }

    if (params != null && HxonLowererValues.hasAnyEntry(params)) {
      HxonLowererValues.applyParamOverrides(root, prefixOf, params, ctx, bindings, aliases);
    }

    final eval = Evaluator(ctx, bindings, aliases);
    final rootPrefix = prefixOf.get(root) ?? HxonPath.blockPath(root);
    // Lengths lower to millimetres whatever the unit; only a caller with geometry knows to convert the solids back.
    if (geometry == null && HxonLowererValues.resolveText(eval, '$rootPrefix.length_unit', "mm") != "mm") return null;

    final datumLookup = Map<String, HxonBlockEntry>();
    final datumPlanes = Map<String, LoweredPlane3D>();
    final datumAxes = Map<String, HxonDatumAxis>();
    final datumVisiting = Map<String, Bool>();

    function registerDatum(node:Block):Void {
      final prefix = prefixOf.get(node) ?? HxonPath.blockPath(node);
      final blockPath = HxonPath.blockPath(node);
      final rec:HxonBlockEntry = {node: node, prefix: prefix, blockPath: blockPath};
      datumLookup.set(prefix, rec);
      datumLookup.set(blockPath, rec);
      if (node.id != null) datumLookup.set(node.id, rec);
    }
    for (child in root.children) {
      if (child.kind == "datumPlane" || child.kind == "datumAxis") {
        registerDatum(child);
      } else if (child.kind == "body") {
        for (featNode in child.children) {
          if (featNode.kind == "datumPlane" || featNode.kind == "datumAxis") registerDatum(featNode);
        }
      }
    }

    var lowerRef:(String) -> Null<String> = _ -> null;
    var resolveDatumPlaneRef:(String) -> Null<LoweredPlane3D> = _ -> null;
    resolveDatumPlaneRef = function(key:String):Null<LoweredPlane3D> {
      final existing = datumPlanes.get(key);
      if (existing != null) return existing;
      final rec = datumLookup.get(key);
      if (rec == null || rec.node.kind != "datumPlane" || datumVisiting.exists(rec.prefix)) return null;
      if (!HxonLowererValues.resolveBool(eval, '${rec.prefix}.active', true)) return null;
      datumVisiting.set(rec.prefix, true);
      final resolved = HxonLowererValues.resolveDatumPlaneBlock(eval, rec.node, rec.prefix, resolveDatumPlaneRef,
        node -> geometry?.supportPlane(node, ref -> lowerRef(ref)));
      datumVisiting.remove(rec.prefix);
      if (resolved == null) return null;
      datumPlanes.set(rec.prefix, resolved);
      datumPlanes.set(rec.blockPath, resolved);
      if (rec.node.id != null) datumPlanes.set(rec.node.id, resolved);
      return resolved;
    };

    function resolveDatumAxisRef(key:String):Null<HxonDatumAxis> {
      final existing = datumAxes.get(key);
      if (existing != null) return existing;
      final rec = datumLookup.get(key);
      if (rec == null || rec.node.kind != "datumAxis") return null;
      if (!HxonLowererValues.resolveBool(eval, '${rec.prefix}.active', true)) return null;
      final resolved = HxonLowererValues.resolveDatumAxisBlock(eval, rec.prefix);
      if (resolved == null) return null;
      datumAxes.set(rec.prefix, resolved);
      datumAxes.set(rec.blockPath, resolved);
      if (rec.node.id != null) datumAxes.set(rec.node.id, resolved);
      return resolved;
    }

    final nodesInOrder:Array<HxonBlockEntry> = [];
    final nodeLookup = Map<String, HxonBlockEntry>();
    final profileLookup = Map<String, LoweredProfile2D>();
    final pathLookup = Map<String, HxonLoweredPath3D>();
    final profileSupportLookup = Map<String, String>();
    // With geometry a sketch is lowered when a feature first needs it, once the faces it refers to exist.
    final sketchLookup = Map<String, HxonBlockEntry>();
    final sketchesInOrder:Array<HxonBlockEntry> = [];

    function registerProfile(prefix:String, blockPath:String, id:Null<String>, profile:LoweredProfile2D,
        ?supportId:String):Void {
      profileLookup.set(prefix, profile);
      profileLookup.set(blockPath, profile);
      if (id != null) profileLookup.set(id, profile);
      if (supportId != null) {
        profileSupportLookup.set(prefix, supportId);
        profileSupportLookup.set(blockPath, supportId);
        if (id != null) profileSupportLookup.set(id, supportId);
      }
    }

    function registerPath(prefix:String, blockPath:String, id:Null<String>, path:HxonLoweredPath3D):Void {
      pathLookup.set(prefix, path);
      pathLookup.set(blockPath, path);
      if (id != null) pathLookup.set(id, path);
    }

    function resolveBlockPlane(node:Block, prefix:String):Null<LoweredPlane3D> {
      final x = HxonLowererValues.resolveNum(eval, '$prefix.x', 0.0);
      final y = HxonLowererValues.resolveNum(eval, '$prefix.y', 0.0);
      final z = HxonLowererValues.resolveNum(eval, '$prefix.z', 0.0);
      if (!Math.isFinite(x) || !Math.isFinite(y) || !Math.isFinite(z)) return null;
      final dpRef = HxonLowererValues.fieldRefId(node, "datum_plane");
      if (node.field("datum_plane") != null) {
        if (dpRef == null) return null;
        final dp = resolveDatumPlaneRef(dpRef);
        return dp?.translateOrigin(x, y, z);
      }
      return HxonLowererValues.resolveSketchPlane(HxonLowererValues.resolveText(eval, '$prefix.plane', "XY"), x, y, z);
    }

    /** Register the profile or path of a sketch block. */
    function lowerSketch(rec:HxonBlockEntry):Bool {
      final node = rec.node;
      final prefix = rec.prefix;
      final blockPath = rec.blockPath;
      if (solvedProfiles != null && node.kind == "constrained") {
        final cached = (node.id == null ? null : solvedProfiles.get(node.id)) ?? solvedProfiles.get(blockPath)
          ?? solvedProfiles.get(prefix);
        if (cached != null) {
          registerProfile(prefix, blockPath, node.id, cached.profile, cached.supportId);
          return true;
        }
      }
      final attached = geometry != null && node.kind == "constrained" && node.field("support") != null;
      final plane = attached ? null : resolveBlockPlane(node, prefix);
      if (plane == null && !attached) return false;
      final openPath = node.kind == "constrained" && HxonLowererValues.resolveBool(eval, '$prefix.open_path', false);
      if (openPath) {
        final path = if (geometry != null && geometry.requiresDocumentNames()) {
          geometry.solvePath(node, plane, ref -> lowerRef(ref));
        } else if (plane != null) {
          HxonSketchLowerer.lowerUnconstrainedOpenPathSketch(eval, node, prefixOf, plane);
        } else {
          null;
        };
        if (path == null) return false;
        registerPath(prefix, blockPath, node.id, path);
        return true;
      }
      if (geometry != null && node.kind == "constrained") {
        final solved = geometry.solveSketch(node, plane, ref -> lowerRef(ref));
        if (solved == null) return false;
        registerProfile(prefix, blockPath, node.id, solved.profile, solved.supportId);
        return true;
      }
      if (plane == null) return false;
      final lowered = switch node.kind {
        case "sketch": HxonSketchLowerer.lowerSketchBlock(eval, node, prefix, prefixOf, plane);
        case "profile": HxonSketchLowerer.lowerProfileBlock(eval, node, prefixOf, plane);
        default: HxonSketchLowerer.lowerUnconstrainedPolygonSketch(eval, node, prefix, prefixOf, plane);
      };
      if (lowered == null) return false;
      registerProfile(prefix, blockPath, node.id, lowered);
      return true;
    }

    function registerNode(node:Block, ?enclosingBody:String):Bool {
      if (node.kind == "datumPlane" || node.kind == "datumAxis") return true;
      final prefix = prefixOf.get(node) ?? HxonPath.blockPath(node);
      final blockPath = HxonPath.blockPath(node);
      if (!HxonLowererValues.resolveBool(eval, '$prefix.active', true)) return false;

      switch node.kind {
        case "sketch", "profile", "constrained":
          final rec:HxonBlockEntry = {node: node, prefix: prefix, blockPath: blockPath};
          if (geometry == null) return lowerSketch(rec);
          sketchesInOrder.push(rec);
          sketchLookup.set(prefix, rec);
          sketchLookup.set(blockPath, rec);
          if (node.id != null) sketchLookup.set(node.id, rec);
          return true;

        case "block", "cylinder", "import", "extrude", "revolve", "loft", "sweep", "helix", "rib", "thread",
          "shell", "mirror", "split", "draft", "hole", "boolean", "combine", "linearPattern", "circularPattern",
          "fillet", "delete_face", "offset_face",
          "chamfer", "sheetBase", "sheetFlange", "sheetCut", "sheetHem", "sheetJog", "sheetRip", "sheetCorner":
          final rec:HxonBlockEntry = {
            node: node,
            prefix: prefix,
            blockPath: blockPath,
            enclosingBody: enclosingBody
          };
          nodesInOrder.push(rec);
          nodeLookup.set(prefix, rec);
          nodeLookup.set(blockPath, rec);
          if (node.id != null) nodeLookup.set(node.id, rec);
          return true;

        default:
          return false;
      }
    }

    for (child in root.children) {
      if (child.kind == "param" || child.kind == "port" || child.kind == "facet") continue;
      if (child.kind == "body") {
        final bodyPrefix = prefixOf.get(child) ?? HxonPath.blockPath(child);
        if (!HxonLowererValues.resolveBool(eval, '$bodyPrefix.active', true)) return null;
        for (featNode in child.children) {
          if (!registerNode(featNode, PartBodyTable.labelOf(child))) return null;
        }
        continue;
      }
      if (!registerNode(child)) return null;
    }

    if (nodesInOrder.length == 0) return null;

    final loweredFeatures = geometry?.features() ?? [];
    final idByPrefix = Map<String, String>();
    final idByRef = Map<String, String>();
    final boxMetaById = Map<String, HxonBoxTrackMeta>();
    final cylMetaById = Map<String, HxonCylTrackMeta>();
    final consumed = Map<String, Bool>();
    final visiting = Map<String, Bool>();
    final bodies = PartBodyTable();
    final declaredBodies = PartBodyTable.declared(root, block -> prefixOf.get(block) ?? HxonPath.blockPath(block),
      eval);
    for (name => properties in declaredBodies) {
      if (Blueprint.parseBodyName(name).isErr()) return null;
      bodies.describe(name, properties);
    }
    var lastSolidId:Null<String> = null;
    var failed = false;

    var lowerRecord:(HxonBlockEntry) -> Null<String> = _ -> null;

    function resolveRef(key:Null<String>):Null<String> {
      if (key == null) return null;
      final existing = idByRef.get(key);
      if (existing != null) return existing;
      final targetRec = nodeLookup.get(key);
      if (targetRec == null) return null;
      return lowerRecord(targetRec);
    }

    lowerRef = resolveRef;

    function profileOf(key:String):Null<LoweredProfile2D> {
      final rec = sketchLookup.get(key);
      if (rec != null && !profileLookup.exists(key) && !pathLookup.exists(key)) _ = lowerSketch(rec);
      return profileLookup.get(key);
    }

    function pathOf(key:String):Null<HxonLoweredPath3D> {
      _ = profileOf(key);
      return pathLookup.get(key);
    }

    final state = HxonLowererState({
      eval: eval,
      profileOf: profileOf,
      pathOf: pathOf,
      profileSupportLookup: profileSupportLookup,
      loweredFeatures: loweredFeatures,
      idByRef: idByRef,
      boxMetaById: boxMetaById,
      cylMetaById: cylMetaById,
      consumed: consumed,
      resolveRef: resolveRef,
      resolveDatumPlaneRef: resolveDatumPlaneRef,
      resolveDatumAxisRef: resolveDatumAxisRef,
      bodies: bodies,
      importedMeshesBySha: importedMeshesBySha,
      geometry: geometry
    });

    // A feature that starts a solid can describe its body, unless a `body` block does. Sheet metal names its stock.
    function describeNewBody(rec:HxonBlockEntry, featId:String, inputId:Null<String>):Void {
      final node = rec.node;
      final name = bodies.ownerOf(featId);
      if (name == null || inputId != null || declaredBodies.exists(name)) return;
      final hasMaterial = node.field("material") != null && node.kind != "sheetBase";
      if (!hasMaterial && node.field("export") == null) return;
      final read = PartBodyTable.readMetadata(node, rec.prefix, eval);
      bodies.describe(name, PartBodyMetadata(hasMaterial ? read.material : null, read.export));
    }

    lowerRecord = function(rec:HxonBlockEntry):Null<String> {
      if (failed) return null;
      final existing = idByPrefix.get(rec.prefix);
      if (existing != null) return existing;
      if (visiting.exists(rec.prefix)) {
        failed = true;
        return null;
      }
      visiting.set(rec.prefix, true);

      final featId = rec.node.id ?? rec.blockPath;
      final named = rec.node.field("body") == null ? null
        : HxonLowererValues.resolveText(eval, '${rec.prefix}.body', "");
      if (named != null && Blueprint.parseBodyName(named).isErr()) {
        failed = true;
        return null;
      }
      // Lowering a feature may first lower the ones it refers to.
      final outer = {scope: state.scope, inputId: state.inputId, negativeHalf: state.negativeHalf};
      final scope = PartBodyScope(named?.trim(), rec.enclosingBody);
      state.scope = scope;
      state.inputId = null;
      state.negativeHalf = null;
      final lowered = HxonFeatureLowerer.lowerFeature(state, rec, featId);
      final inputId = state.inputId;
      final negativeHalf = state.negativeHalf;
      state.scope = outer.scope;
      state.inputId = outer.inputId;
      state.negativeHalf = outer.negativeHalf;
      if (!lowered || failed) {
        failed = true;
        return null;
      }
      for (id in consumed.keys()) bodies.spend(id);
      if (negativeHalf != null) {
        bodies.commitSplit(featId, negativeHalf.id, negativeHalf.names);
      } else {
        bodies.commit(featId, scope, inputId);
        describeNewBody(rec, featId, inputId);
      }

      visiting.remove(rec.prefix);
      idByPrefix.set(rec.prefix, featId);
      idByRef.set(rec.prefix, featId);
      idByRef.set(rec.blockPath, featId);
      if (rec.node.id != null) idByRef.set(rec.node.id, featId);
      lastSolidId = featId;
      return featId;
    };

    for (rec in nodesInOrder) {
      if (lowerRecord(rec) == null || failed) return null;
    }
    for (rec in sketchesInOrder) {
      // The document also fails on a broken sketch that nothing uses.
      final needed = rec.node.kind != "constrained" || (geometry?.requiresDocumentNames() ?? false);
      if (needed && ((profileOf(rec.prefix) == null && pathOf(rec.prefix) == null) || failed)) return null;
    }

    final outputRef = HxonLowererValues.fieldRefId(root, "output");
    final outputId = if (targetOutputId != null) {
      idByRef.get(targetOutputId) ?? idByPrefix.get(targetOutputId);
    } else if (outputRef != null) {
      idByRef.get(outputRef);
    } else {
      lastSolidId;
    };
    if (outputId == null || loweredFeatures.length == 0) return null;

    if (targetOutputId != null) return LoweredFeatureGraph(loweredFeatures, outputId, "hxon-", state.importedMeshes);

    // Every solid left over must be a body. Anything else is a stray that only the B-Rep document can explain.
    final heads = bodies.finish();
    if (heads.length == 0 || bodies.problem() != null) return null;
    for (feat in loweredFeatures) {
      if (!consumed.exists(feat.id) && !heads.any(head -> head.featureId == feat.id)) return null;
    }
    if (heads.length == 1) {
      if (heads[0].featureId != outputId) return null;
      return LoweredFeatureGraph(loweredFeatures, outputId, "hxon-", state.importedMeshes, heads);
    }
    if (outputRef != null && !heads.any(head -> head.featureId == outputId)) return null;
    final whole = LoweredFeatureGraph(loweredFeatures, outputRef == null ? null : outputId, "hxon-",
      state.importedMeshes, heads);
    return allBodies ? whole : whole.exportedOnly();
  }

  /** Validate that a 2D loop has `>= 3` non-degenerate edges and non-zero area. */
  public static function isValidSimpleLoop(pts:Array<LoweredPoint2D>):Bool
    return HxonSketchLowerer.isValidSimpleLoop(pts);
}
