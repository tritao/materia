package cadkit.ir;

import cadkit.ir.FeatureGraphProgram.FeatureGraphOpCode;
import cadkit.ir.FeatureGraphProgram.FeatureGraphProgramData;
import componentkit.Blueprint.BlueprintFeature;
import std.collections.ReadonlyArray;
import std.document.Block;
import std.document.Document;
import std.expression.Context;
import std.expression.Evaluator;
import std.expression.Expression;
import std.expression.Units;
import std.expression.Value;
import std.schema.HxonPath;

/** Pure-data result of lowering a `.part.hxon` document into unified `FeatureGraph` IR. */
struct LoweredFeatureGraph {
  public final features:ReadonlyArray<BlueprintFeature>;
  public final outputFeatureId:String;
  public final tagPrefix:String;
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
    return new LoweredPlane3D(ox, oy, oz, 1.0, 0.0, 0.0, 0.0, 1.0, 0.0, 0.0, 0.0, 1.0);

  public static function planeXZ(ox:Float = 0.0, oy:Float = 0.0, oz:Float = 0.0):LoweredPlane3D
    return new LoweredPlane3D(ox, oy, oz, 1.0, 0.0, 0.0, 0.0, 0.0, 1.0, 0.0, -1.0, 0.0);

  public static function planeYZ(ox:Float = 0.0, oy:Float = 0.0, oz:Float = 0.0):LoweredPlane3D
    return new LoweredPlane3D(ox, oy, oz, 0.0, 1.0, 0.0, 0.0, 0.0, 1.0, 1.0, 0.0, 0.0);

  /** Shift plane origin along its normal by `distance`. */
  public function offsetAlongNormal(distance:Float):LoweredPlane3D {
    if (distance == 0.0) return this;
    return new LoweredPlane3D(ox + nx * distance, oy + ny * distance, oz + nz * distance, xx, xy, xz, yx, yy, yz,
      nx, ny, nz);
  }

  /** Translate plane origin by `(dx, dy, dz)` in world space. */
  public function translateOrigin(dx:Float, dy:Float, dz:Float):LoweredPlane3D {
    if (dx == 0.0 && dy == 0.0 && dz == 0.0) return this;
    return new LoweredPlane3D(ox + dx, oy + dy, oz + dz, xx, xy, xz, yx, yy, yz, nx, ny, nz);
  }

  /** Construct an orthonormal plane from origin, xDirection, and normal (matching `cadkit.modeling.Plane`). */
  public static function fromOriginXNormal(ox:Float, oy:Float, oz:Float, xDirX:Float, xDirY:Float, xDirZ:Float,
      nX:Float, nY:Float, nZ:Float):LoweredPlane3D {
    final nLen = Math.sqrt(nX * nX + nY * nY + nZ * nZ);
    final fnx = nLen > 1e-12 ? nX / nLen : 0.0;
    final fny = nLen > 1e-12 ? nY / nLen : 0.0;
    final fnz = nLen > 1e-12 ? nZ / nLen : 1.0;

    final dotXN = xDirX * fnx + xDirY * fny + xDirZ * fnz;
    final px = xDirX - fnx * dotXN;
    final py = xDirY - fny * dotXN;
    final pz = xDirZ - fnz * dotXN;
    final pLen = Math.sqrt(px * px + py * py + pz * pz);
    final fxx = pLen > 1e-12 ? px / pLen : 1.0;
    final fxy = pLen > 1e-12 ? py / pLen : 0.0;
    final fxz = pLen > 1e-12 ? pz / pLen : 0.0;

    final fyx = fny * fxz - fnz * fxy;
    final fyy = fnz * fxx - fnx * fxz;
    final fyz = fnx * fxy - fny * fxx;
    return new LoweredPlane3D(ox, oy, oz, fxx, fxy, fxz, fyx, fyy, fyz, fnx, fny, fnz);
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
}

/** Pre-solved constrained sketch profile supplied during live drag fast previews. */
typedef SolvedSketchProfile = {
  final profile:LoweredProfile2D;
  final supportId:Null<String>;
}

private typedef Vec3 = {
  x:Float,
  y:Float,
  z:Float
}

private typedef DatumAxisData = {
  origin:Vec3,
  direction:Vec3
}

private typedef LoweredPath3D = {
  final plane:LoweredPlane3D;
  final points2d:Array<LoweredPoint2D>;
  final points:Array<Vec3>;
  final closed:Bool;
}

private typedef FaceHoleRecord = {
  final u:Float;
  final v:Float;
  final r:Float;
}

private typedef BoxTrackMeta = {
  final xmin:Float;
  final xmax:Float;
  final ymin:Float;
  final ymax:Float;
  final zmin:Float;
  final zmax:Float;
  final faceHoles:Map<String, Array<FaceHoleRecord>>;
}

/**
 * Pure-data Layer-1 lowerer from `.part.hxon` documents (`block`, `cylinder`, primitive `sketch`
 * including `rectangle`/`circle`/`rounded-rectangle`/`slot` + `extrude`/`revolve`, polygonal
 * `profile` + `extrude`/`revolve`, unconstrained closed-loop `constrained` sketches with optional
 * inner cutouts + `extrude`/`revolve`, `plain`/`counterbore` `hole`, `boolean`, `linearPattern`,
 * `circularPattern`) into unified `FeatureGraph` IR.
 *
 * Documents using B-Rep-only operations outside the flat batch IR (constraint-solved sketches,
 * arcs/circles in constrained sketches, fillets, chamfers, sweeps, lofts, shells, drafts, mirrors,
 * sheet-metal, pinned assets, countersunk holes, non-mm units, or suppressed features) return
 * `Ok(null)` so `cadkit` falls back cleanly to `DocumentHxon`.
 */
class FeatureGraphLowerer {
  /**
   * Parse and lower a `.part.hxon` source string into pure-data `BlueprintFeature` IR.
   *
   * Optional `params` override matching `param` block values directly in the expression evaluator.
   * Optional `solvedProfiles` supply pre-solved constrained sketches for live-drag fast previews.
   * Optional `targetOutputId` selects a mid-history feature instead of the final part output.
   */
  public static function tryLowerSource(source:String, ?params:Map<String, Value>,
      ?solvedProfiles:Map<String, SolvedSketchProfile>,
      ?targetOutputId:String):Result<Null<LoweredFeatureGraph>, String> {
    final doc = switch Document.parse(source) {
      case Ok(parsed): parsed;
      case Err(problem): return Err(problem.message);
    };
    return Ok(tryLowerParsedDocument(doc, params, solvedProfiles, targetOutputId));
  }

  /**
   * Parse, lower, and encode a `.part.hxon` source string directly into a `FeatureGraphProgramData`.
   * Returns `Ok(null)` when the document requires full B-Rep (`DocumentHxon`) evaluation.
   */
  public static function lowerHxonPart(source:String, ?params:Map<String, Value>, circularSegments:Int = 0,
      ?solvedProfiles:Map<String, SolvedSketchProfile>,
      ?targetOutputId:String):Result<Null<FeatureGraphProgramData>, String> {
    final lowered = try tryLowerSource(source, params, solvedProfiles, targetOutputId);
    if (lowered == null) return Ok(null);
    final program = try FeatureGraphProgram.fromFeatures(lowered.features, circularSegments, lowered.tagPrefix,
      lowered.outputFeatureId, "HxonPart");
    return Ok(program);
  }

  /** Attempt to lower an already-parsed `std.document.Document` into `LoweredFeatureGraph`. */
  public static function tryLowerParsedDocument(doc:Document, ?params:Map<String, Value>,
      ?solvedProfiles:Map<String, SolvedSketchProfile>,
      ?targetOutputId:String):Null<LoweredFeatureGraph> {
    if (doc.roots.length != 1 || doc.roots[0].kind != "part") return null;
    final root = doc.roots[0];

    final ctx = Units.metricMm();
    final bindings = new Map<String, Expression>();
    final aliases = new Map<String, String>();
    final prefixOf = new Map<Block, String>();
    final counts = new Map<String, Int>();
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

    final seen = new Map<String, Int>();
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

    if (params != null && hasAnyEntry(params)) {
      applyParamOverrides(root, prefixOf, params, ctx, bindings, aliases);
    }

    final eval = new Evaluator(ctx, bindings, aliases);
    final rootPrefix = prefixOf.get(root) ?? HxonPath.blockPath(root);
    if (resolveText(eval, '$rootPrefix.length_unit', "mm") != "mm") return null;

    final datumLookup = new Map<String, {node:Block, prefix:String, blockPath:String}>();
    final datumPlanes = new Map<String, LoweredPlane3D>();
    final datumAxes = new Map<String, DatumAxisData>();
    final datumVisiting = new Map<String, Bool>();

    function registerDatum(node:Block):Void {
      final prefix = prefixOf.get(node) ?? HxonPath.blockPath(node);
      final blockPath = HxonPath.blockPath(node);
      final rec = {node: node, prefix: prefix, blockPath: blockPath};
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

    var resolveDatumPlaneRef:(String) -> Null<LoweredPlane3D> = _ -> null;
    resolveDatumPlaneRef = function(key:String):Null<LoweredPlane3D> {
      final existing = datumPlanes.get(key);
      if (existing != null) return existing;
      final rec = datumLookup.get(key);
      if (rec == null || rec.node.kind != "datumPlane" || datumVisiting.exists(rec.prefix)) return null;
      if (!resolveBool(eval, '${rec.prefix}.active', true)) return null;
      datumVisiting.set(rec.prefix, true);
      final resolved = resolveDatumPlaneBlock(eval, rec.node, rec.prefix, resolveDatumPlaneRef);
      datumVisiting.remove(rec.prefix);
      if (resolved == null) return null;
      datumPlanes.set(rec.prefix, resolved);
      datumPlanes.set(rec.blockPath, resolved);
      if (rec.node.id != null) datumPlanes.set(rec.node.id, resolved);
      return resolved;
    };

    function resolveDatumAxisRef(key:String):Null<DatumAxisData> {
      final existing = datumAxes.get(key);
      if (existing != null) return existing;
      final rec = datumLookup.get(key);
      if (rec == null || rec.node.kind != "datumAxis") return null;
      if (!resolveBool(eval, '${rec.prefix}.active', true)) return null;
      final resolved = resolveDatumAxisBlock(eval, rec.prefix);
      if (resolved == null) return null;
      datumAxes.set(rec.prefix, resolved);
      datumAxes.set(rec.blockPath, resolved);
      if (rec.node.id != null) datumAxes.set(rec.node.id, resolved);
      return resolved;
    }

    final nodesInOrder:Array<{node:Block, prefix:String, blockPath:String}> = [];
    final nodeLookup = new Map<String, {node:Block, prefix:String, blockPath:String}>();
    final profileLookup = new Map<String, LoweredProfile2D>();
    final pathLookup = new Map<String, LoweredPath3D>();
    final profileSupportLookup = new Map<String, String>();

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

    function registerPath(prefix:String, blockPath:String, id:Null<String>, path:LoweredPath3D):Void {
      pathLookup.set(prefix, path);
      pathLookup.set(blockPath, path);
      if (id != null) pathLookup.set(id, path);
    }

    function resolveBlockPlane(node:Block, prefix:String):Null<LoweredPlane3D> {
      final x = resolveNum(eval, '$prefix.x', 0.0);
      final y = resolveNum(eval, '$prefix.y', 0.0);
      final z = resolveNum(eval, '$prefix.z', 0.0);
      if (!Math.isFinite(x) || !Math.isFinite(y) || !Math.isFinite(z)) return null;
      final dpRef = fieldRefId(node, "datum_plane");
      if (node.field("datum_plane") != null) {
        if (dpRef == null) return null;
        final dp = resolveDatumPlaneRef(dpRef);
        return dp?.translateOrigin(x, y, z);
      }
      return resolveSketchPlane(resolveText(eval, '$prefix.plane', "XY"), x, y, z);
    }

    function registerNode(node:Block):Bool {
      if (node.kind == "datumPlane" || node.kind == "datumAxis") return true;
      final prefix = prefixOf.get(node) ?? HxonPath.blockPath(node);
      final blockPath = HxonPath.blockPath(node);
      if (!resolveBool(eval, '$prefix.active', true)) return false;

      switch node.kind {
        case "sketch":
          final plane = resolveBlockPlane(node, prefix);
          if (plane == null) return false;
          final lowered = lowerSketchBlock(eval, prefix, plane);
          if (lowered == null) return false;
          registerProfile(prefix, blockPath, node.id, lowered);
          return true;

        case "profile":
          final plane = resolveBlockPlane(node, prefix);
          if (plane == null) return false;
          final lowered = lowerProfileBlock(eval, node, prefix, prefixOf, plane);
          if (lowered == null) return false;
          registerProfile(prefix, blockPath, node.id, lowered);
          return true;

        case "constrained":
          var cached:Null<SolvedSketchProfile> = null;
          if (solvedProfiles != null) {
            if (node.id != null) cached = solvedProfiles.get(node.id);
            if (cached == null) cached = solvedProfiles.get(blockPath);
            if (cached == null) cached = solvedProfiles.get(prefix);
          }
          if (cached != null) {
            registerProfile(prefix, blockPath, node.id, cached.profile, cached.supportId);
            return true;
          }
          final plane = resolveBlockPlane(node, prefix);
          if (plane == null) return false;
          if (resolveBool(eval, '$prefix.open_path', false)) {
            final loweredPath = lowerUnconstrainedOpenPathSketch(eval, node, prefix, prefixOf, plane);
            if (loweredPath == null) return false;
            registerPath(prefix, blockPath, node.id, loweredPath);
            return true;
          }
          final lowered = lowerUnconstrainedPolygonSketch(eval, node, prefix, prefixOf, plane);
          if (lowered == null) return false;
          registerProfile(prefix, blockPath, node.id, lowered);
          return true;

        case "block", "cylinder", "extrude", "revolve", "loft", "sweep", "helix", "rib", "shell", "mirror", "draft",
          "hole", "boolean", "linearPattern", "circularPattern", "fillet", "chamfer":
          final rec = {node: node, prefix: prefix, blockPath: blockPath};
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
      if (child.kind == "pinnedAsset") return null;
      if (child.kind == "body") {
        final bodyPrefix = prefixOf.get(child) ?? HxonPath.blockPath(child);
        if (!resolveBool(eval, '$bodyPrefix.active', true)) return null;
        for (featNode in child.children) {
          if (!registerNode(featNode)) return null;
        }
        continue;
      }
      if (!registerNode(child)) return null;
    }

    if (nodesInOrder.length == 0) return null;

    final loweredFeatures:Array<BlueprintFeature> = [];
    final idByPrefix = new Map<String, String>();
    final idByRef = new Map<String, String>();
    final boxMetaById = new Map<String, BoxTrackMeta>();
    final consumed = new Map<String, Bool>();
    final visiting = new Map<String, Bool>();
    var lastSolidId:Null<String> = null;
    var failed = false;

    var lowerRecord:({node: Block, prefix: String, blockPath: String}) -> Null<String> = _ -> null;

    function resolveRef(key:Null<String>):Null<String> {
      if (key == null) return null;
      final existing = idByRef.get(key);
      if (existing != null) return existing;
      final targetRec = nodeLookup.get(key);
      if (targetRec == null) return null;
      return lowerRecord(targetRec);
    }

    lowerRecord = function(rec:{node:Block, prefix:String, blockPath:String}):Null<String> {
      if (failed) return null;
      final existing = idByPrefix.get(rec.prefix);
      if (existing != null) return existing;
      if (visiting.exists(rec.prefix)) {
        failed = true;
        return null;
      }
      visiting.set(rec.prefix, true);

      final node = rec.node;
      final prefix = rec.prefix;
      final featId = node.id ?? rec.blockPath;

      switch node.kind {
        case "block":
          final sx = resolveOptNum(eval, '$prefix.x');
          final sy = resolveOptNum(eval, '$prefix.y');
          final sz = resolveOptNum(eval, '$prefix.z');
          if (sx == null || sy == null || sz == null || !(sx > 0.0 && sy > 0.0 && sz > 0.0)) {
            failed = true;
            return null;
          }
          final align = resolveStringList(eval, '$prefix.align') ?? ["centre", "centre", "min"];
          if (align.length != 3) {
            failed = true;
            return null;
          }
          final a0 = switch PartFeatureSemantics.parseAxisAlign(align[0]) {
            case Ok(v): v;
            case Err(_):
              failed = true;
              return null;
          };
          final a1 = switch PartFeatureSemantics.parseAxisAlign(align[1]) {
            case Ok(v): v;
            case Err(_):
              failed = true;
              return null;
          };
          final a2 = switch PartFeatureSemantics.parseAxisAlign(align[2]) {
            case Ok(v): v;
            case Err(_):
              failed = true;
              return null;
          };
          final x0 = PartFeatureSemantics.axisAlignStart(sx, a0);
          final y0 = PartFeatureSemantics.axisAlignStart(sy, a1);
          final z0 = PartFeatureSemantics.axisAlignStart(sz, a2);
          final ox = resolveNum(eval, '$prefix.x0', resolveNum(eval, '$prefix.ox', 0.0));
          final oy = resolveNum(eval, '$prefix.y0', resolveNum(eval, '$prefix.oy', 0.0));
          final oz = resolveNum(eval, '$prefix.z0', resolveNum(eval, '$prefix.oz', 0.0));
          if (!Math.isFinite(ox) || !Math.isFinite(oy) || !Math.isFinite(oz)) {
            failed = true;
            return null;
          }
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
          loweredFeatures.push(new BlueprintFeature(featId, "box", boxFields));
          boxMetaById.set(featId, {
            xmin: x0 + ox,
            xmax: x0 + ox + sx,
            ymin: y0 + oy,
            ymax: y0 + oy + sy,
            zmin: z0 + oz,
            zmax: z0 + oz + sz,
            faceHoles: new Map()
          });

        case "cylinder":
          final radOpt = eval.hasBinding('$prefix.radius')
            ? resolveOptNum(eval, '$prefix.radius')
            : (eval.hasBinding('$prefix.diameter') ? scaleOpt(resolveOptNum(eval, '$prefix.diameter'), 0.5) : null);
          final fromVal = resolveNum(eval, '$prefix.from', 0.0);
          final toOpt = eval.hasBinding('$prefix.to')
            ? resolveOptNum(eval, '$prefix.to')
            : (eval.hasBinding('$prefix.length') ? addOpt(resolveOptNum(eval, '$prefix.length'), fromVal) : null);
          final daRef = fieldRefId(node, "datum_axis");
          final da = daRef != null ? resolveDatumAxisRef(daRef) : null;
          if (node.field("datum_axis") != null && da == null) {
            failed = true;
            return null;
          }
          final axis = da != null ? da.direction : resolveUnitVec3(eval, '$prefix.axis', {x: 0.0, y: 0.0, z: 1.0});
          if (radOpt == null || toOpt == null || axis == null || !Math.isFinite(fromVal)
            || !(radOpt > 0.0) || !(toOpt > fromVal)) {
            failed = true;
            return null;
          }
          final ox = da != null
            ? da.origin.x
            : resolveNum(eval, '$prefix.origin_x', resolveNum(eval, '$prefix.ox',
            resolveNum(eval, '$prefix.x', 0.0)));
          final oy = da != null
            ? da.origin.y
            : resolveNum(eval, '$prefix.origin_y', resolveNum(eval, '$prefix.oy',
            resolveNum(eval, '$prefix.y', 0.0)));
          final oz = da != null
            ? da.origin.z
            : resolveNum(eval, '$prefix.origin_z', resolveNum(eval, '$prefix.oz',
            resolveNum(eval, '$prefix.z', 0.0)));
          if (!Math.isFinite(ox) || !Math.isFinite(oy) || !Math.isFinite(oz)) {
            failed = true;
            return null;
          }
          loweredFeatures.push(new BlueprintFeature(featId, "cylinder", [
            "radius" => Number(radOpt, "length"),
            "from" => Number(fromVal, "length"),
            "to" => Number(toOpt, "length"),
            "origin_x" => Number(ox, "length"),
            "origin_y" => Number(oy, "length"),
            "origin_z" => Number(oz, "length"),
            "axis" => List([Number(axis.x, ""), Number(axis.y, ""), Number(axis.z, "")])
          ]));

        case "extrude":
          final srcKey = fieldRefId(node, "source");
          final prof = srcKey != null ? profileLookup.get(srcKey) : null;
          final amount = resolveOptNum(eval, '$prefix.amount');
          if (prof == null || amount == null || !Math.isFinite(amount) || amount <= 0.0) {
            failed = true;
            return null;
          }
          final opMode = switch PartFeatureSemantics.parseExtrudeOperation(resolveText(eval, '$prefix.operation',
            "new")) {
              case Ok(v): v;
              case Err(_):
                failed = true;
                return null;
            };
          final isPad = opMode == ExtrudePad;
          final isPocket = opMode == ExtrudePocket;
          final supportRef = (isPad || isPocket) && srcKey != null ? profileSupportLookup.get(srcKey) : null;
          final supportSolidId = supportRef == null ? null : resolveRef(supportRef);
          if ((isPad || isPocket) && supportSolidId == null) {
            failed = true;
            return null;
          }
          final plane = prof.plane;
          final planeNormal:Vec3 = {x: plane.nx, y: plane.ny, z: plane.nz};
          final rawDir = (isPad || isPocket)
            ? planeNormal
            : resolveUnitVec3(eval, '$prefix.direction', {x: 0.0, y: 0.0, z: 1.0});
          if (rawDir == null) {
            failed = true;
            return null;
          }
          final dirDotNormal = dot3(rawDir, planeNormal);
          if (Math.abs(dirDotNormal) < 1.0 - 1e-9) {
            failed = true;
            return null;
          }
          final reversed = resolveBool(eval, '$prefix.reversed', false);
          final symmetric = resolveBool(eval, '$prefix.symmetric', false);
          final draftDeg = resolveAngleDeg(eval, '$prefix.draft', 0.0);
          if (!PartFeatureSemantics.isValidDraftAngleDeg(draftDeg)) {
            failed = true;
            return null;
          }
          final hasDraft = Math.abs(draftDeg) > 1e-9;
          final sign = (isPocket ? -1.0 : 1.0) * (reversed ? -1.0 : 1.0);
          final extrudeDir = scale3(rawDir, sign);
          final snappedDir = snapCardinalAxis(rawDir);
          final toolId = (isPad || isPocket) ? featId + "__tool" : featId;
          final planeOrigin:Vec3 = {x: plane.ox, y: plane.oy, z: plane.oz};
          final planeXDir:Vec3 = {x: plane.xx, y: plane.xy, z: plane.xz};
          final planeYDir:Vec3 = {x: plane.yx, y: plane.yy, z: plane.yz};

          if (prof.isRectangle && snappedDir != null && !isPad && !isPocket && !hasDraft) {
            final w = prof.width;
            final h = prof.height;
            final snappedExtrude = scale3(snappedDir, sign);
            final halfSpan = add3(scale3(planeXDir, w * 0.5), scale3(planeYDir, h * 0.5));
            final hx = Math.abs(halfSpan.x);
            final hy = Math.abs(halfSpan.y);
            final hz = Math.abs(halfSpan.z);
            final startVec = symmetric ? scale3(snappedExtrude, -amount * 0.5) : {x: 0.0, y: 0.0, z: 0.0};
            final endVec = symmetric ? scale3(snappedExtrude, amount * 0.5) : scale3(snappedExtrude, amount);
            final xmin = planeOrigin.x - hx + Math.min(startVec.x, endVec.x);
            final xmax = planeOrigin.x + hx + Math.max(startVec.x, endVec.x);
            final ymin = planeOrigin.y - hy + Math.min(startVec.y, endVec.y);
            final ymax = planeOrigin.y + hy + Math.max(startVec.y, endVec.y);
            final zmin = planeOrigin.z - hz + Math.min(startVec.z, endVec.z);
            final zmax = planeOrigin.z + hz + Math.max(startVec.z, endVec.z);
            loweredFeatures.push(new BlueprintFeature(toolId, "box", [
              "x" => Number(xmax - xmin, "length"),
              "y" => Number(ymax - ymin, "length"),
              "z" => Number(zmax - zmin, "length"),
              "ox" => Number(xmin, "length"),
              "oy" => Number(ymin, "length"),
              "oz" => Number(zmin, "length"),
              "align" => List([Text("min"), Text("min"), Text("min")])
            ]));
            boxMetaById.set(toolId, {
              xmin: xmin,
              xmax: xmax,
              ymin: ymin,
              ymax: ymax,
              zmin: zmin,
              zmax: zmax,
              faceHoles: new Map()
            });
          } else if (prof.isCircle && !isPad && !isPocket && !hasDraft) {
            final radius = prof.width;
            final fromVal = symmetric ? -amount * 0.5 : 0.0;
            final toVal = symmetric ? amount * 0.5 : amount;
            loweredFeatures.push(new BlueprintFeature(toolId, "cylinder", [
              "radius" => Number(radius, "length"),
              "from" => Number(fromVal, "length"),
              "to" => Number(toVal, "length"),
              "origin_x" => Number(planeOrigin.x, "length"),
              "origin_y" => Number(planeOrigin.y, "length"),
              "origin_z" => Number(planeOrigin.z, "length"),
              "axis" => List([Number(extrudeDir.x, ""), Number(extrudeDir.y, ""), Number(extrudeDir.z, "")])
            ]));
          } else if (prof.shapeKind == "rounded_rect" || prof.shapeKind == "slot") {
            final signedNormalDir = dot3(extrudeDir, planeNormal) >= 0.0 ? 1.0 : -1.0;
            final origin = symmetric ? add3(planeOrigin, scale3(planeNormal, -amount * 0.5)) : planeOrigin;
            final heightVal = symmetric ? amount : amount * signedNormalDir;
            final featFields:Map<String, Value> = [
              "height" => Number(heightVal, "length"),
              "x" => Number(origin.x, "length"),
              "y" => Number(origin.y, "length"),
              "z" => Number(origin.z, "length"),
              "xAxis" => List([Number(planeXDir.x, ""), Number(planeXDir.y, ""), Number(planeXDir.z, "")]),
              "axis" => List([Number(planeNormal.x, ""), Number(planeNormal.y, ""), Number(planeNormal.z, "")])
            ];
            if (hasDraft) featFields.set("draft", Number(draftDeg, ""));
            if (prof.shapeKind == "rounded_rect") {
              featFields.set("profile", Record([
                "shape" => Text("rounded_rect"),
                "width" => Number(prof.width, "length"),
                "height" => Number(prof.height, "length"),
                "radius" => Number(prof.radius, "length")
              ]));
            } else {
              featFields.set("shape", Text("slot"));
              featFields.set("length", Number(prof.width, "length"));
              featFields.set("width", Number(prof.height, "length"));
            }
            loweredFeatures.push(new BlueprintFeature(toolId, "extrude", featFields));
          } else {
            final signedNormalDir = dot3(extrudeDir, planeNormal) >= 0.0 ? 1.0 : -1.0;
            final nudge = isPocket ? 0.02 : (isPad ? 0.01 : 0.0);
            final baseOrigin = symmetric
              ? add3(planeOrigin, scale3(planeNormal, -amount * 0.5))
              : add3(planeOrigin, scale3(planeNormal, -signedNormalDir * nudge));
            final totalAmt = symmetric ? amount : (amount + nudge);
            final heightVal = symmetric ? totalAmt : totalAmt * signedNormalDir;
            final outerPts = resolveProfileOuterPoints(prof);
            if (outerPts.length < 3) {
              failed = true;
              return null;
            }
            final featFields:Map<String, Value> = [
              "points" => encodePoint2DList(outerPts),
              "height" => Number(heightVal, "length"),
              "x" => Number(baseOrigin.x, "length"),
              "y" => Number(baseOrigin.y, "length"),
              "z" => Number(baseOrigin.z, "length"),
              "xAxis" => List([Number(planeXDir.x, ""), Number(planeXDir.y, ""), Number(planeXDir.z, "")]),
              "axis" => List([Number(planeNormal.x, ""), Number(planeNormal.y, ""), Number(planeNormal.z, "")])
            ];
            if (hasDraft) featFields.set("draft", Number(draftDeg, ""));
            if (prof.holes.length > 0) {
              featFields.set("holes", List([for (holeLoop in prof.holes) encodePoint2DList(holeLoop)]));
            }
            loweredFeatures.push(new BlueprintFeature(toolId, "extrude", featFields));
          }
          if ((isPad || isPocket) && supportSolidId != null) {
            loweredFeatures.push(new BlueprintFeature(featId, isPad ? "fuse" : "cut", [
              "first" => Text(supportSolidId),
              "second" => Text(toolId)
            ]));
            consumed.set(supportSolidId, true);
            consumed.set(toolId, true);
          }

        case "revolve":
          final srcKey = fieldRefId(node, "source");
          final prof = srcKey != null ? profileLookup.get(srcKey) : null;
          if (prof == null) {
            failed = true;
            return null;
          }
          final profOuter:Array<LoweredPoint2D> = if (prof.outer.length >= 3) {
            prof.outer;
          } else if (prof.shapeKind == "rounded_rect") {
            [for (pt in FeatureGraphProgram.tessellateRoundedRect(prof.width, prof.height, prof.radius)) {
              x: pt.x,
              y: pt.y
            }];
          } else if (prof.shapeKind == "slot") {
            [for (pt in FeatureGraphProgram.tessellateSlot(prof.width, prof.height)) {x: pt.x, y: pt.y}];
          } else if (prof.shapeKind == "circle") {
            [for (pt in FeatureGraphProgram.tessellateCircle(prof.width)) {x: pt.x, y: pt.y}];
          } else {
            [];
          };
          if (profOuter.length < 3) {
            failed = true;
            return null;
          }
          final daRef = fieldRefId(node, "datum_axis");
          final da = daRef != null ? resolveDatumAxisRef(daRef) : null;
          if (node.field("datum_axis") != null && da == null) {
            failed = true;
            return null;
          }
          var axisDir = da != null ? da.direction : resolveUnitVec3(eval, '$prefix.axis', {x: 0.0, y: 0.0, z: 1.0});
          var angleDeg = resolveAngleDeg(eval, '$prefix.angle', 360.0);
          if (axisDir == null || !Math.isFinite(angleDeg) || Math.abs(angleDeg) <= 1e-6) {
            failed = true;
            return null;
          }
          if (angleDeg < 0.0) {
            axisDir = scale3(axisDir, -1.0);
            angleDeg = -angleDeg;
          }
          if (angleDeg > 360.0 + 1e-6) {
            failed = true;
            return null;
          }
          if (angleDeg > 360.0) angleDeg = 360.0;

          final axOrigin:Vec3 = da != null
            ? da.origin
            : {
              x: resolveNum(eval, '$prefix.origin_x', 0.0),
              y: resolveNum(eval, '$prefix.origin_y', 0.0),
              z: resolveNum(eval, '$prefix.origin_z', 0.0)
            };
          if (!Math.isFinite(axOrigin.x) || !Math.isFinite(axOrigin.y) || !Math.isFinite(axOrigin.z)) {
            failed = true;
            return null;
          }
          final plane = prof.plane;
          final planeNormal:Vec3 = {x: plane.nx, y: plane.ny, z: plane.nz};
          final planeOrigin:Vec3 = {x: plane.ox, y: plane.oy, z: plane.oz};
          final planeXDir:Vec3 = {x: plane.xx, y: plane.xy, z: plane.xz};
          final planeYDir:Vec3 = {x: plane.yx, y: plane.yy, z: plane.yz};
          if (Math.abs(dot3(axisDir, planeNormal)) > 1e-9
            || Math.abs(dot3(sub3(axOrigin, planeOrigin), planeNormal)) > 1e-6) {
            failed = true;
            return null;
          }
          var radialDir = norm3(cross3(planeNormal, axisDir));
          var allNonNeg = true;
          var allNonPos = true;
          final rawOuter:Array<LoweredPoint2D> = [];
          for (pt in profOuter) {
            final world = add3(add3(planeOrigin, scale3(planeXDir, pt.x)), scale3(planeYDir, pt.y));
            final rel = sub3(world, axOrigin);
            final r = dot3(rel, radialDir);
            final z = dot3(rel, axisDir);
            if (r < -1e-9) allNonNeg = false;
            if (r > 1e-9) allNonPos = false;
            rawOuter.push({x: r, y: z});
          }
          if (!allNonNeg && !allNonPos) {
            failed = true;
            return null;
          }
          final flipRadial = !allNonNeg && allNonPos;
          if (flipRadial) radialDir = scale3(radialDir, -1.0);
          final rzOuter:Array<LoweredPoint2D> = [];
          for (pt in rawOuter) {
            final r = flipRadial ? -pt.x : pt.x;
            rzOuter.push({x: r < 0.0 ? 0.0 : r, y: pt.y});
          }
          final rzHoles:Array<Array<LoweredPoint2D>> = [];
          for (holeLoop in prof.holes) {
            final projected:Array<LoweredPoint2D> = [];
            for (pt in holeLoop) {
              final world = add3(add3(planeOrigin, scale3(planeXDir, pt.x)), scale3(planeYDir, pt.y));
              final rel = sub3(world, axOrigin);
              final r = dot3(rel, radialDir);
              final z = dot3(rel, axisDir);
              if (r <= 1e-9) {
                failed = true;
                return null;
              }
              projected.push({x: r, y: z});
            }
            rzHoles.push(projected);
          }

          final revFields:Map<String, Value> = [
            "points" => encodePoint2DList(rzOuter),
            "angle" => Number(angleDeg, ""),
            "x" => Number(axOrigin.x, "length"),
            "y" => Number(axOrigin.y, "length"),
            "z" => Number(axOrigin.z, "length"),
            "axis" => List([Number(axisDir.x, ""), Number(axisDir.y, ""), Number(axisDir.z, "")]),
            "xAxis" => List([Number(radialDir.x, ""), Number(radialDir.y, ""), Number(radialDir.z, "")])
          ];
          if (rzHoles.length > 0) {
            revFields.set("holes", List([for (holeLoop in rzHoles) encodePoint2DList(holeLoop)]));
          }
          loweredFeatures.push(new BlueprintFeature(featId, "revolve", revFields));

        case "hole":
          final doCut = resolveBool(eval, '$prefix.cut', true);
          final style = resolveText(eval, '$prefix.style', "plain");
          final mode = resolveText(eval, '$prefix.mode', "through-all");
          final facePos = resolveText(eval, '$prefix.face_position', "max");
          if (!doCut || (style != "plain" && style != "counterbore") || node.field("face_name") != null
            || (mode != "through-all" && mode != "blind") || (facePos != "max" && facePos != "min")) {
            failed = true;
            return null;
          }
          final targetId = resolveRef(fieldRefId(node, "target"));
          final targetBox = targetId != null ? boxMetaById.get(targetId) : null;
          final rawAxis = resolveUnitVec3(eval, '$prefix.face_axis', {x: 0.0, y: 0.0, z: 1.0});
          final snappedAxis = rawAxis != null ? snapCardinalAxis(rawAxis) : null;
          if (targetId == null || targetBox == null || snappedAxis == null) {
            failed = true;
            return null;
          }
          final normal = facePos == "max" ? snappedAxis : scale3(snappedAxis, -1.0);
          final oppNormal = scale3(normal, -1.0);
          final faceKey = cardinalFaceKey(normal);
          final oppFaceKey = cardinalFaceKey(oppNormal);

          final cx = (targetBox.xmin + targetBox.xmax) * 0.5;
          final cy = (targetBox.ymin + targetBox.ymax) * 0.5;
          final cz = (targetBox.zmin + targetBox.zmax) * 0.5;
          final hx = (targetBox.xmax - targetBox.xmin) * 0.5;
          final hy = (targetBox.ymax - targetBox.ymin) * 0.5;
          final hz = (targetBox.zmax - targetBox.zmin) * 0.5;

          final xDir = holeXDirection(normal);
          final yDir = cross3(normal, xDir);
          final faceCenter:Vec3 = {x: cx + normal.x * hx, y: cy + normal.y * hy, z: cz + normal.z * hz};
          final halfU = Math.abs(xDir.x) * hx + Math.abs(xDir.y) * hy + Math.abs(xDir.z) * hz;
          final halfV = Math.abs(yDir.x) * hx + Math.abs(yDir.y) * hy + Math.abs(yDir.z) * hz;
          final span = 2.0 * (Math.abs(normal.x) * hx + Math.abs(normal.y) * hy + Math.abs(normal.z) * hz);

          final isCounterbore = style == "counterbore";
          final diameter = resolveOptNum(eval, '$prefix.diameter');
          final hxOff = resolveNum(eval, '$prefix.x', 0.0);
          final hyOff = resolveNum(eval, '$prefix.y', 0.0);
          final depth = resolveNum(eval, '$prefix.depth', 1.0);
          final recessDia = isCounterbore ? resolveNum(eval, '$prefix.recess_diameter', 1.0) : 0.0;
          final recessDepth = isCounterbore ? resolveNum(eval, '$prefix.recess_depth', 1.0) : 0.0;
          if (diameter == null || !Math.isFinite(diameter) || diameter <= 0.0
            || !Math.isFinite(hxOff) || !Math.isFinite(hyOff)) {
            failed = true;
            return null;
          }
          final hr = diameter * 0.5;
          final rr = recessDia * 0.5;
          if (mode == "blind" && (!Math.isFinite(depth) || depth <= 0.0 || depth >= span - 1e-3)) {
            failed = true;
            return null;
          }
          if (isCounterbore) {
            final maxRecessDepth = mode == "blind" ? depth - 1e-3 : span - 1e-3;
            if (!Math.isFinite(recessDia) || recessDia <= diameter || !Math.isFinite(recessDepth)
              || recessDepth <= 0.0 || recessDepth >= maxRecessDepth) {
              failed = true;
              return null;
            }
          }
          final entryRadius = isCounterbore ? rr : hr;

          final existingHoles = targetBox.faceHoles.get(faceKey) ?? [];
          final faceArea = 4.0 * halfU * halfV;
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
          if (remainingArea <= 1e-6) {
            failed = true;
            return null;
          }
          final centroidU = -sumAu / remainingArea;
          final centroidV = -sumAv / remainingArea;
          final hu = centroidU + hxOff;
          final hv = centroidV + hyOff;

          if (Math.abs(hu) + entryRadius >= halfU - 1e-3 || Math.abs(hv) + entryRadius >= halfV - 1e-3) {
            failed = true;
            return null;
          }
          for (h in existingHoles) {
            final du = hu - h.u;
            final dv = hv - h.v;
            if (Math.sqrt(du * du + dv * dv) <= entryRadius + h.r + 1e-3) {
              failed = true;
              return null;
            }
          }

          final margin = Math.max(1e-7 * Math.max(1.0, span), 1e-7);
          final boreLength = mode == "blind" ? depth + margin : span + 2.0 * margin;
          final localOrigin = add3(add3(faceCenter, scale3(xDir, hu)), add3(scale3(yDir, hv),
            scale3(normal, margin)));

          if (isCounterbore) {
            final boreId = featId + "$bore";
            loweredFeatures.push(new BlueprintFeature(boreId, "hole", [
              "target" => Text(targetId),
              "radius" => Number(hr, "length"),
              "ox" => Number(localOrigin.x, "length"),
              "oy" => Number(localOrigin.y, "length"),
              "oz" => Number(localOrigin.z, "length"),
              "axis" => List([Number(oppNormal.x, ""), Number(oppNormal.y, ""), Number(oppNormal.z, "")]),
              "from" => Number(0.0, "length"),
              "to" => Number(boreLength, "length")
            ]));
            consumed.set(targetId, true);
            loweredFeatures.push(new BlueprintFeature(featId, "hole", [
              "target" => Text(boreId),
              "radius" => Number(rr, "length"),
              "ox" => Number(localOrigin.x, "length"),
              "oy" => Number(localOrigin.y, "length"),
              "oz" => Number(localOrigin.z, "length"),
              "axis" => List([Number(oppNormal.x, ""), Number(oppNormal.y, ""), Number(oppNormal.z, "")]),
              "from" => Number(0.0, "length"),
              "to" => Number(recessDepth + margin, "length")
            ]));
            consumed.set(boreId, true);
          } else {
            loweredFeatures.push(new BlueprintFeature(featId, "hole", [
              "target" => Text(targetId),
              "radius" => Number(hr, "length"),
              "ox" => Number(localOrigin.x, "length"),
              "oy" => Number(localOrigin.y, "length"),
              "oz" => Number(localOrigin.z, "length"),
              "axis" => List([Number(oppNormal.x, ""), Number(oppNormal.y, ""), Number(oppNormal.z, "")]),
              "from" => Number(0.0, "length"),
              "to" => Number(boreLength, "length")
            ]));
            consumed.set(targetId, true);
          }

          final nextMeta = cloneBoxMeta(targetBox);
          final nextFaceList = nextMeta.faceHoles.get(faceKey) ?? [];
          nextFaceList.push({u: hu, v: hv, r: entryRadius});
          nextMeta.faceHoles.set(faceKey, nextFaceList);
          if (mode == "through-all") {
            final oppCenter:Vec3 = {x: cx + oppNormal.x * hx, y: cy + oppNormal.y * hy, z: cz + oppNormal.z * hz};
            final oppXDir = holeXDirection(oppNormal);
            final oppYDir = cross3(oppNormal, oppXDir);
            final rel = sub3(add3(faceCenter, add3(scale3(xDir, hu), scale3(yDir, hv))), oppCenter);
            final oppList = nextMeta.faceHoles.get(oppFaceKey) ?? [];
            oppList.push({u: dot3(rel, oppXDir), v: dot3(rel, oppYDir), r: hr});
            nextMeta.faceHoles.set(oppFaceKey, oppList);
          }
          boxMetaById.set(featId, nextMeta);

        case "linearPattern":
          final countVal = switch PartFeatureSemantics.validatePatternCount(resolveOptNum(eval, '$prefix.count'), 2) {
            case Ok(v): v;
            case Err(_):
              failed = true;
              return null;
          };
          final spacing = resolveOptNum(eval, '$prefix.spacing');
          final dir = resolveUnitVec3(eval, '$prefix.direction', {x: 1.0, y: 0.0, z: 0.0});
          final centered = resolveBool(eval, '$prefix.centered', true);
          if (spacing == null || dir == null || !Math.isFinite(spacing)) {
            failed = true;
            return null;
          }
          final sourceId = resolveRef(fieldRefId(node, "source"));
          if (sourceId == null) {
            failed = true;
            return null;
          }
          final step = scale3(dir, spacing);
          loweredFeatures.push(new BlueprintFeature(featId, "linear_pattern", [
            "source" => Text(sourceId),
            "count" => Number(countVal, ""),
            "step" => List([Number(step.x, "length"), Number(step.y, "length"), Number(step.z, "length")]),
            "centered" => Boolean(centered)
          ]));
          consumed.set(sourceId, true);

        case "circularPattern":
          final countVal = switch PartFeatureSemantics.validatePatternCount(resolveOptNum(eval, '$prefix.count'), 2) {
            case Ok(v): v;
            case Err(_):
              failed = true;
              return null;
          };
          final radius = switch PartFeatureSemantics.validateCircularPatternRadius(resolveOptNum(eval,
            '$prefix.radius')) {
              case Ok(v): v;
              case Err(_):
                failed = true;
                return null;
            };
          var spanDeg = switch PartFeatureSemantics.validateCircularPatternSpanDeg(resolveAngleDeg(eval,
            '$prefix.span', 360.0)) {
              case Ok(v): v;
              case Err(_):
                failed = true;
                return null;
            };
          var startDeg = resolveAngleDeg(eval, '$prefix.start', 0.0);
          final daRef = fieldRefId(node, "datum_axis");
          final da = daRef != null ? resolveDatumAxisRef(daRef) : null;
          if (node.field("datum_axis") != null && da == null) {
            failed = true;
            return null;
          }
          var axis = da != null ? da.direction : resolveUnitVec3(eval, '$prefix.axis', {x: 0.0, y: 0.0, z: 1.0});
          final patOrigin:Vec3 = da != null ? da.origin : {x: 0.0, y: 0.0, z: 0.0};
          if (axis == null || !Math.isFinite(startDeg)) {
            failed = true;
            return null;
          }
          final rawRadial = eval.hasBinding('$prefix.radial')
            ? resolveUnitVec3(eval, '$prefix.radial', {x: 1.0, y: 0.0, z: 0.0})
            : PartFeatureSemantics.defaultPatternRadial(axis.x, axis.y, axis.z);
          if (rawRadial == null) {
            failed = true;
            return null;
          }
          final projRadial = sub3(rawRadial, scale3(axis, dot3(rawRadial, axis)));
          final projLen = Math.sqrt(dot3(projRadial, projRadial));
          if (projLen <= 1e-9) {
            failed = true;
            return null;
          }
          final radial = scale3(projRadial, 1.0 / projLen);
          if (spanDeg < 0.0) {
            axis = scale3(axis, -1.0);
            spanDeg = -spanDeg;
            startDeg = -startDeg;
          }
          final orient = resolveBool(eval, '$prefix.orient', true);
          final sourceId = resolveRef(fieldRefId(node, "source"));
          if (sourceId == null) {
            failed = true;
            return null;
          }
          loweredFeatures.push(new BlueprintFeature(featId, "circular_pattern", [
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
          consumed.set(sourceId, true);

        case "loft":
          final secRefs = fieldRefList(node, "sections");
          if (secRefs == null || secRefs.length < 2 || secRefs.length > FeatureGraphOpCode.MAX_LOFT_SECTIONS) {
            failed = true;
            return null;
          }
          final seenSec = new Map<String, Bool>();
          final profiles:Array<LoweredProfile2D> = [];
          for (key in secRefs) {
            if (seenSec.exists(key)) {
              failed = true;
              return null;
            }
            seenSec.set(key, true);
            final prof = profileLookup.get(key);
            if (prof == null || prof.holes.length > 0) {
              failed = true;
              return null;
            }
            profiles.push(prof);
          }

          final basePlane = profiles[0].plane;
          final baseOrigin:Vec3 = {x: basePlane.ox, y: basePlane.oy, z: basePlane.oz};
          final baseX:Vec3 = {x: basePlane.xx, y: basePlane.xy, z: basePlane.xz};
          final baseY:Vec3 = {x: basePlane.yx, y: basePlane.yy, z: basePlane.yz};
          final baseN:Vec3 = {x: basePlane.nx, y: basePlane.ny, z: basePlane.nz};

          final sectionValues:Array<Value> = [];
          final stations:Array<Float> = [];
          for (prof in profiles) {
            final p = prof.plane;
            final pn:Vec3 = {x: p.nx, y: p.ny, z: p.nz};
            if (Math.abs(dot3(pn, baseN)) < 1.0 - 1e-6) {
              failed = true;
              return null;
            }
            final rawPts:Array<LoweredPoint2D> = if (prof.outer.length >= 3) {
              prof.outer;
            } else if (prof.shapeKind == "rounded_rect") {
              [for (pt in FeatureGraphProgram.tessellateRoundedRect(prof.width, prof.height, prof.radius)) {
                x: pt.x,
                y: pt.y
              }];
            } else if (prof.shapeKind == "slot") {
              [for (pt in FeatureGraphProgram.tessellateSlot(prof.width, prof.height)) {x: pt.x, y: pt.y}];
            } else if (prof.shapeKind == "circle") {
              [for (pt in FeatureGraphProgram.tessellateCircle(prof.width)) {x: pt.x, y: pt.y}];
            } else {
              [];
            };
            if (rawPts.length < 3) {
              failed = true;
              return null;
            }
            final pOrigin:Vec3 = {x: p.ox, y: p.oy, z: p.oz};
            final pX:Vec3 = {x: p.xx, y: p.xy, z: p.xz};
            final pY:Vec3 = {x: p.yx, y: p.yy, z: p.yz};
            final stationZ = dot3(sub3(pOrigin, baseOrigin), baseN);
            if (!Math.isFinite(stationZ)) {
              failed = true;
              return null;
            }
            stations.push(stationZ);
            final projected:Array<LoweredPoint2D> = [];
            for (pt in rawPts) {
              final world = add3(add3(pOrigin, scale3(pX, pt.x)), scale3(pY, pt.y));
              final rel = sub3(world, baseOrigin);
              projected.push({x: dot3(rel, baseX), y: dot3(rel, baseY)});
            }
            sectionValues.push(Record([
              "points" => encodePoint2DList(projected),
              "z" => Number(stationZ, "length")
            ]));
          }

          var inc = true;
          var dec = true;
          for (k in 0...(stations.length - 1)) {
            final dz = stations[k + 1] - stations[k];
            if (!(dz > 1e-9)) inc = false;
            if (!(dz < -1e-9)) dec = false;
          }
          if (!inc && !dec) {
            failed = true;
            return null;
          }

          final ruled = resolveBool(eval, '$prefix.ruled', false);
          loweredFeatures.push(new BlueprintFeature(featId, "loft", [
            "sections" => List(sectionValues),
            "ruled" => Boolean(ruled),
            "x" => Number(baseOrigin.x, "length"),
            "y" => Number(baseOrigin.y, "length"),
            "z" => Number(baseOrigin.z, "length"),
            "xAxis" => List([Number(baseX.x, ""), Number(baseX.y, ""), Number(baseX.z, "")]),
            "axis" => List([Number(baseN.x, ""), Number(baseN.y, ""), Number(baseN.z, "")])
          ]));

        case "sweep":
          // Preserve clean Ok(null) fallback for edge-picked solid path sweeps.
          if (node.field("edge_name") != null || node.field("edge_geometry") != null) {
            failed = true;
            return null;
          }
          final profKey = fieldRefId(node, "profile");
          final pathKey = fieldRefId(node, "path");
          final prof = profKey != null ? profileLookup.get(profKey) : null;
          if (prof == null || pathKey == null || profKey == pathKey) {
            failed = true;
            return null;
          }
          var spine:Null<LoweredPath3D> = pathLookup.get(pathKey);
          if (spine == null) {
            final pathProf = profileLookup.get(pathKey);
            if (pathProf != null && pathProf.holes.length == 0) {
              final loop2d = resolveProfileOuterPoints(pathProf);
              if (loop2d.length >= 3) {
                final pp = pathProf.plane;
                final pOrig:Vec3 = {x: pp.ox, y: pp.oy, z: pp.oz};
                final pX:Vec3 = {x: pp.xx, y: pp.xy, z: pp.xz};
                final pY:Vec3 = {x: pp.yx, y: pp.yy, z: pp.yz};
                final pts3:Array<Vec3> = [
                  for (pt in loop2d) add3(add3(pOrig, scale3(pX, pt.x)), scale3(pY, pt.y))
                ];
                spine = {plane: pp, points2d: loop2d, points: pts3, closed: true};
              }
            }
          }
          if (spine == null || spine.points.length < (spine.closed ? 3 : 2)) {
            failed = true;
            return null;
          }
          final profOuter = resolveProfileOuterPoints(prof);
          if (profOuter.length < 3) {
            failed = true;
            return null;
          }
          final p0 = spine.points[0];
          final p1 = spine.points[1];
          final seg0 = sub3(p1, p0);
          final seg0Len = Math.sqrt(dot3(seg0, seg0));
          if (seg0Len <= 1e-9) {
            failed = true;
            return null;
          }
          final t0 = scale3(seg0, 1.0 / seg0Len);
          final profPlane = prof.plane;
          final profOrig:Vec3 = {x: profPlane.ox, y: profPlane.oy, z: profPlane.oz};
          final profX:Vec3 = {x: profPlane.xx, y: profPlane.xy, z: profPlane.xz};
          final profY:Vec3 = {x: profPlane.yx, y: profPlane.yy, z: profPlane.yz};
          final profN:Vec3 = {x: profPlane.nx, y: profPlane.ny, z: profPlane.nz};
          // Profile plane must be perpendicular to initial tangent and pass through start point.
          if (Math.abs(dot3(profN, t0)) < 1.0 - 1e-4 || Math.abs(dot3(sub3(p0, profOrig), profN)) > 1e-3) {
            failed = true;
            return null;
          }
          final sweepX = norm3(sub3(profX, scale3(t0, dot3(profX, t0))));
          final sweepY = norm3(cross3(t0, sweepX));
          function projectToSweepFrame(loop:Array<LoweredPoint2D>):Array<LoweredPoint2D> {
            return [for (pt in loop) {
              final world = add3(add3(profOrig, scale3(profX, pt.x)), scale3(profY, pt.y));
              final rel = sub3(world, p0);
              {x: dot3(rel, sweepX), y: dot3(rel, sweepY)};
            }];
          }
          final sweepFields:Map<String, Value> = [
            "points" => encodePoint2DList(projectToSweepFrame(profOuter)),
            "path" => List([
              for (pt in spine.points) List([
                Number(pt.x, "length"),
                Number(pt.y, "length"),
                Number(pt.z, "length")
              ])
            ]),
            "closed" => Boolean(spine.closed),
            "xAxis" => List([Number(sweepX.x, ""), Number(sweepX.y, ""), Number(sweepX.z, "")])
          ];
          if (prof.holes.length > 0) {
            sweepFields.set("holes", List([for (h in prof.holes) encodePoint2DList(projectToSweepFrame(h))]));
          }
          loweredFeatures.push(new BlueprintFeature(featId, "sweep", sweepFields));

        case "helix":
          final radius = resolveOptNum(eval, '$prefix.radius');
          final endRadiusOpt = eval.hasBinding('$prefix.end_radius')
            ? resolveOptNum(eval, '$prefix.end_radius')
            : null;
          final pitchOpt = eval.hasBinding('$prefix.pitch') ? resolveOptNum(eval, '$prefix.pitch') : null;
          final heightOpt = eval.hasBinding('$prefix.height') ? resolveOptNum(eval, '$prefix.height') : null;
          final turnsOpt = eval.hasBinding('$prefix.turns') ? resolveOptNum(eval, '$prefix.turns') : null;
          final wireRadOpt = eval.hasBinding('$prefix.wire_radius')
            ? resolveOptNum(eval, '$prefix.wire_radius')
            : null;
          final wireDiaOpt = eval.hasBinding('$prefix.wire_diameter')
            ? resolveOptNum(eval, '$prefix.wire_diameter')
            : null;
          final segsOpt = eval.hasBinding('$prefix.segments_per_turn')
            ? resolveOptNum(eval, '$prefix.segments_per_turn')
            : null;
          if ((eval.hasBinding('$prefix.end_radius') && endRadiusOpt == null)
            || (eval.hasBinding('$prefix.pitch') && pitchOpt == null)
            || (eval.hasBinding('$prefix.height') && heightOpt == null)
            || (eval.hasBinding('$prefix.turns') && turnsOpt == null)
            || (node.field("wire_radius") != null && wireRadOpt == null)
            || (node.field("wire_diameter") != null && wireDiaOpt == null)
            || (eval.hasBinding('$prefix.segments_per_turn') && segsOpt == null)) {
            failed = true;
            return null;
          }
          final hasLeftHanded = node.field("left_handed") != null || node.field("leftHanded") != null;
          final explicitLeftHanded:Null<Bool> = hasLeftHanded
            ? resolveBool(eval, node.field("left_handed") != null ? '$prefix.left_handed' : '$prefix.leftHanded', false)
            : null;
          final handedness:Null<String> = node.field("handedness") != null
            ? resolveText(eval, '$prefix.handedness', "")
            : null;
          final spec = switch PartFeatureSemantics.resolveHelixSpec(radius, endRadiusOpt, pitchOpt, heightOpt, turnsOpt,
            node.field("profile") != null, wireRadOpt, wireDiaOpt, resolveAngleDeg(eval, '$prefix.start_angle', 0.0),
            explicitLeftHanded, handedness, segsOpt, resolveText(eval, '$prefix.operation', "new"),
            node.field("target") != null, false) {
              case Ok(v): v;
              case Err(_):
                failed = true;
                return null;
            };

          final daRef = fieldRefId(node, "datum_axis");
          final da = daRef != null ? resolveDatumAxisRef(daRef) : null;
          if (node.field("datum_axis") != null && da == null) {
            failed = true;
            return null;
          }
          final axis = da != null ? da.direction : resolveUnitVec3(eval, '$prefix.axis', {x: 0.0, y: 0.0, z: 1.0});
          if (axis == null) {
            failed = true;
            return null;
          }
          final ox = da != null ? da.origin.x : resolveNum(eval, '$prefix.origin_x', 0.0);
          final oy = da != null ? da.origin.y : resolveNum(eval, '$prefix.origin_y', 0.0);
          final oz = da != null ? da.origin.z : resolveNum(eval, '$prefix.origin_z', 0.0);
          if (!Math.isFinite(ox) || !Math.isFinite(oy) || !Math.isFinite(oz)) {
            failed = true;
            return null;
          }

          final helixFields:Map<String, Value> = [
            "radius" => Number(spec.dims.radius, "length"),
            "endRadius" => Number(spec.dims.endRadius, "length"),
            "pitch" => Number(spec.dims.pitch, "length"),
            "height" => Number(spec.dims.height, "length"),
            "turns" => Number(spec.dims.turns, ""),
            "origin" => List([Number(ox, "length"), Number(oy, "length"), Number(oz, "length")]),
            "axis" => List([Number(axis.x, ""), Number(axis.y, ""), Number(axis.z, "")]),
            "startAngle" => Number(spec.startAngleDeg, ""),
            "leftHanded" => Boolean(spec.leftHanded),
            "segmentsPerTurn" => Number(spec.segmentsPerTurn, "")
          ];
          if (node.field("x_axis") != null) {
            final xAx = resolveUnitVec3(eval, '$prefix.x_axis', {x: 1.0, y: 0.0, z: 0.0});
            if (xAx == null) {
              failed = true;
              return null;
            }
            helixFields.set("xAxis", List([Number(xAx.x, ""), Number(xAx.y, ""), Number(xAx.z, "")]));
          }

          switch spec.section {
            case ProfileSection:
              final profKey = fieldRefId(node, "profile");
              final prof = profKey != null ? profileLookup.get(profKey) : null;
              if (prof == null) {
                failed = true;
                return null;
              }
              final outerPts = resolveProfileOuterPoints(prof);
              if (outerPts.length < 3) {
                failed = true;
                return null;
              }
              helixFields.set("points", encodePoint2DList(outerPts));
              if (prof.holes.length > 0) {
                helixFields.set("holes", List([for (h in prof.holes) encodePoint2DList(h)]));
              }
            case WireSection(wr):
              helixFields.set("wireRadius", Number(wr, "length"));
          }

          if (spec.operation is Combine(boolOp)) {
            final targetId = resolveRef(fieldRefId(node, "target"));
            if (targetId == null) {
              failed = true;
              return null;
            }
            helixFields.set("target", Text(targetId));
            helixFields.set("boolean", Text(PartFeatureSemantics.booleanOpToken(boolOp)));
            consumed.set(targetId, true);
          }
          loweredFeatures.push(new BlueprintFeature(featId, "helix", helixFields));

        case "rib":
          var targetId:Null<String> = null;
          if (node.field("target") != null) {
            targetId = resolveRef(fieldRefId(node, "target"));
            if (targetId == null) {
              failed = true;
              return null;
            }
          }

          final pathKey = fieldRefId(node, "path");
          final profKey = fieldRefId(node, "profile");
          final srcKey = fieldRefId(node, "source");
          if (PartFeatureSemantics.validateRibSectionRefs(node.field("path") != null, node.field("profile") != null,
            node.field("source") != null).isErr()) {
            failed = true;
            return null;
          }

          final openPath:Null<LoweredPath3D> = if (pathKey != null) {
            pathLookup.get(pathKey);
          } else if (profKey == null && srcKey != null) {
            pathLookup.get(srcKey);
          } else {
            null;
          };

          final closedProf:Null<LoweredProfile2D> = if (openPath == null) {
            final key = profKey ?? srcKey;
            key != null ? profileLookup.get(key) : null;
          } else {
            null;
          };

          if (openPath == null && closedProf == null) {
            failed = true;
            return null;
          }

          final rawDepth = eval.hasBinding('$prefix.depth') ? resolveOptNum(eval, '$prefix.depth') : null;
          final ribSpec = switch PartFeatureSemantics.resolveRibSpec(openPath != null,
            resolveOptNum(eval, '$prefix.thickness'), rawDepth, resolveAngleDeg(eval, '$prefix.draft', 0.0),
            resolveText(eval, '$prefix.side', "midplane"), resolveBool(eval, '$prefix.reversed', false), false) {
              case Ok(v): v;
              case Err(_):
                failed = true;
                return null;
            };

          final ribFields:Map<String, Value> = [
            "thickness" => Number(ribSpec.thickness, "length"),
            "side" => Text(PartFeatureSemantics.ribSideToken(ribSpec.side))
          ];
          if (Math.abs(ribSpec.draftDeg) > 1e-12) ribFields.set("draft", Number(ribSpec.draftDeg, ""));
          if (targetId != null) {
            ribFields.set("target", Text(targetId));
            consumed.set(targetId, true);
          }

          if (openPath != null) {
            final pl = openPath.plane;
            ribFields.set("path", encodePoint2DList(openPath.points2d));
            ribFields.set("depth", Number(ribSpec.signedDepth, "length"));
            ribFields.set("origin", List([
              Number(pl.ox, "length"),
              Number(pl.oy, "length"),
              Number(pl.oz, "length")
            ]));
            ribFields.set("xAxis", List([Number(pl.xx, ""), Number(pl.xy, ""), Number(pl.xz, "")]));
            ribFields.set("axis", List([Number(pl.nx, ""), Number(pl.ny, ""), Number(pl.nz, "")]));
          } else if (closedProf != null) {
            final outerPts = resolveProfileOuterPoints(closedProf);
            if (outerPts.length < 3) {
              failed = true;
              return null;
            }
            final pl = closedProf.plane;
            ribFields.set("points", encodePoint2DList(outerPts));
            if (closedProf.holes.length > 0) {
              ribFields.set("holes", List([for (h in closedProf.holes) encodePoint2DList(h)]));
            }
            ribFields.set("origin", List([
              Number(pl.ox, "length"),
              Number(pl.oy, "length"),
              Number(pl.oz, "length")
            ]));
            ribFields.set("xAxis", List([Number(pl.xx, ""), Number(pl.xy, ""), Number(pl.xz, "")]));
            ribFields.set("axis", List([Number(pl.nx, ""), Number(pl.ny, ""), Number(pl.nz, "")]));
          }

          loweredFeatures.push(new BlueprintFeature(featId, "rib", ribFields));

        case "shell":
          // Preserve clean Ok(null) fallback to DocumentHxon when explicit persistent face_name is set.
          if (node.field("face_name") != null) {
            final fn = resolveText(eval, '$prefix.face_name', "");
            if (fn != "") {
              failed = true;
              return null;
            }
          }
          final sourceId = resolveRef(fieldRefId(node, "source"));
          if (sourceId == null) {
            failed = true;
            return null;
          }
          final hasOpenFacesField = node.field("open_faces") != null || node.field("openFaces") != null
            || node.field("faces") != null || node.field("selector") != null;
          final explicitOutward:Null<Bool> = node.field("outward") != null
            ? resolveBool(eval, '$prefix.outward', false) : null;
          final shellThick = switch PartFeatureSemantics.resolveShellThickness(resolveOptNum(eval, '$prefix.thickness'),
            explicitOutward, hasOpenFacesField) {
              case Ok(v): v;
              case Err(_):
                failed = true;
                return null;
            };
          final shellFields:Map<String, Value> = [
            "source" => Text(sourceId),
            "thickness" => Number(shellThick.thickness, "length"),
            "outward" => Boolean(shellThick.outward)
          ];
          final openKey = node.field("open_faces") != null
            ? '$prefix.open_faces'
            : (node.field("openFaces") != null
            ? '$prefix.openFaces'
            : (node.field("faces") != null
            ? '$prefix.faces' : (node.field("selector") != null ? '$prefix.selector' : null)));
          if (openKey != null) {
            final faceList = resolveStringList(eval, openKey);
            if (faceList != null) {
              for (tok in faceList) {
                if (!PartFeatureSemantics.isValidShellFaceToken(tok)) {
                  failed = true;
                  return null;
                }
              }
              shellFields.set("openFaces", List([for (tok in faceList) Text(tok)]));
            } else {
              final faceStr = resolveText(eval, openKey, "");
              if (faceStr == "" || !PartFeatureSemantics.isValidShellFaceToken(faceStr)) {
                failed = true;
                return null;
              }
              shellFields.set("openFaces", Text(faceStr));
            }
          } else if (node.field("face_axis") != null) {
            final ax = resolveUnitVec3(eval, '$prefix.face_axis', {x: 0.0, y: 0.0, z: 1.0});
            if (ax == null) {
              failed = true;
              return null;
            }
            shellFields.set("axis", List([Number(ax.x, ""), Number(ax.y, ""), Number(ax.z, "")]));
            shellFields.set("openFaces", Text("top"));
          }
          if (node.field("axis") != null) {
            final ax = resolveUnitVec3(eval, '$prefix.axis', {x: 0.0, y: 0.0, z: 1.0});
            if (ax == null) {
              failed = true;
              return null;
            }
            shellFields.set("axis", List([Number(ax.x, ""), Number(ax.y, ""), Number(ax.z, "")]));
          }
          if (node.field("x_axis") != null || node.field("xAxis") != null) {
            final xKey = node.field("x_axis") != null ? '$prefix.x_axis' : '$prefix.xAxis';
            final xAx = resolveUnitVec3(eval, xKey, {x: 1.0, y: 0.0, z: 0.0});
            if (xAx == null) {
              failed = true;
              return null;
            }
            shellFields.set("xAxis", List([Number(xAx.x, ""), Number(xAx.y, ""), Number(xAx.z, "")]));
          }
          final featRefKey = fieldRefId(node, "feature") ?? fieldRefId(node, "feature_tag");
          if (node.field("feature") != null || node.field("feature_tag") != null) {
            final tagTargetId = featRefKey != null ? (idByRef.get(featRefKey) ?? resolveRef(featRefKey)) : null;
            if (tagTargetId == null) {
              failed = true;
              return null;
            }
            shellFields.set("feature", Text(tagTargetId));
          }
          loweredFeatures.push(new BlueprintFeature(featId, "shell", shellFields));
          consumed.set(sourceId, true);

        case "mirror":
          final sourceId = resolveRef(fieldRefId(node, "source"));
          if (sourceId == null) {
            failed = true;
            return null;
          }
          final dpRef = fieldRefId(node, "datum_plane");
          final dp = dpRef != null ? resolveDatumPlaneRef(dpRef) : null;
          if (node.field("datum_plane") != null && dp == null) {
            failed = true;
            return null;
          }
          final normal = dp != null
            ? {x: dp.nx, y: dp.ny, z: dp.nz}
            : resolveUnitVec3(eval, '$prefix.normal', {x: 1.0, y: 0.0, z: 0.0});
          if (normal == null) {
            failed = true;
            return null;
          }
          final offsetVal = resolveNum(eval, '$prefix.offset', 0.0);
          if (!Math.isFinite(offsetVal)) {
            failed = true;
            return null;
          }
          final origin:Vec3 = dp != null ? {x: dp.ox, y: dp.oy, z: dp.oz} : scale3(normal, offsetVal);
          final mode = resolveText(eval, '$prefix.mode', "both");
          final explicitKeep:Null<Bool> = if (node.field("keep_original") != null) {
            resolveBool(eval, '$prefix.keep_original', false);
          } else if (node.field("keepOriginal") != null) {
            resolveBool(eval, '$prefix.keepOriginal', false);
          } else {
            null;
          };
          final keepOriginal = switch PartFeatureSemantics.resolveMirrorKeepOriginal(mode, explicitKeep) {
            case Ok(v): v;
            case Err(_):
              failed = true;
              return null;
          };
          loweredFeatures.push(new BlueprintFeature(featId, "mirror", [
            "source" => Text(sourceId),
            "origin" => List([
              Number(origin.x, "length"),
              Number(origin.y, "length"),
              Number(origin.z, "length")
            ]),
            "normal" => List([Number(normal.x, ""), Number(normal.y, ""), Number(normal.z, "")]),
            "keepOriginal" => Boolean(keepOriginal)
          ]));
          consumed.set(sourceId, true);

        case "draft":
          // Preserve clean Ok(null) fallback to DocumentHxon when explicit single-wall face_name
          // or face_axis selection is specified (e.g. examples/drafted-tray.part.hxon).
          if (node.field("face_name") != null || node.field("face_axis") != null) {
            failed = true;
            return null;
          }
          final sourceId = resolveRef(fieldRefId(node, "source"));
          final angleDeg = switch PartFeatureSemantics.validateDraftAngleDeg(resolveAngleDeg(eval, '$prefix.angle',
            0.0), true) {
              case Ok(v): v;
              case Err(_):
                failed = true;
                return null;
            };
          final pull = resolveUnitVec3(eval, '$prefix.pull', {x: 0.0, y: 0.0, z: 1.0});
          if (sourceId == null || pull == null) {
            failed = true;
            return null;
          }
          final neutralOrigin:Vec3 = if (node.field("neutral_origin") != null) {
            final rawOrig = resolveRawVec3(eval, '$prefix.neutral_origin');
            if (rawOrig == null) {
              failed = true;
              return null;
            }
            rawOrig;
          } else {
            final offsetVal = resolveNum(eval, '$prefix.offset', 0.0);
            if (!Math.isFinite(offsetVal)) {
              failed = true;
              return null;
            }
            scale3(pull, offsetVal);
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
          final featRefKey = fieldRefId(node, "feature") ?? fieldRefId(node, "feature_tag");
          if (node.field("feature") != null || node.field("feature_tag") != null) {
            final tagTargetId = featRefKey != null ? (idByRef.get(featRefKey) ?? resolveRef(featRefKey)) : null;
            if (tagTargetId == null) {
              failed = true;
              return null;
            }
            draftFields.set("feature", Text(tagTargetId));
          }
          loweredFeatures.push(new BlueprintFeature(featId, "draft", draftFields));
          consumed.set(sourceId, true);

        case "fillet", "chamfer":
          final isFillet = node.kind == "fillet";
          // Preserve clean Ok(null) fallback to DocumentHxon for explicit edge-ID picks,
          // edge geometry/count predicates, vertex picks, or variable radius tables.
          if (node.children.length > 0
            || node.field("edge_name") != null
            || node.field("expected_count") != null
            || node.field("vertex") != null
            || node.field("vertices") != null
            || node.field("radii") != null) {
            failed = true;
            return null;
          }
          if (node.field("edge_geometry") != null) {
            final geom = resolveText(eval, '$prefix.edge_geometry', "any");
            if (geom != "any") {
              failed = true;
              return null;
            }
          }
          final sourceId = resolveRef(fieldRefId(node, "source"));
          final amount = switch PartFeatureSemantics.validateFinishAmount(node.kind,
            resolveOptNum(eval, isFillet ? '$prefix.radius' : '$prefix.distance')) {
              case Ok(v): v;
              case Err(_):
                failed = true;
                return null;
            };
          if (sourceId == null) {
            failed = true;
            return null;
          }

          final finishFields:Map<String, Value> = [
            "source" => Text(sourceId),
            (isFillet ? "radius" : "distance") => Number(amount, "length")
          ];
          var resolvedAxis:Null<Vec3> = null;
          final selectorTokens:Array<String> = [];

          // 1. Direct FeatureGraph selector fields (`edges` / `selector`)
          final edgesKey = node.field("edges") != null
            ? '$prefix.edges' : (node.field("selector") != null ? '$prefix.selector' : null);
          if (edgesKey != null) {
            final edgeList = resolveStringList(eval, edgesKey);
            if (edgeList != null) {
              for (tok in edgeList) selectorTokens.push(tok);
            } else {
              final edgeStr = resolveText(eval, edgesKey, "");
              if (edgeStr == "") {
                failed = true;
                return null;
              }
              selectorTokens.push(edgeStr);
            }
          }

          // 2. Standard .part.hxon geometric query fields (`edge_position`, `edge_parallel`, `edge_axis`)
          if (node.field("edge_position") != null) {
            switch PartFeatureSemantics.edgePositionSelectors(resolveText(eval, '$prefix.edge_position', "all")) {
              case Ok(tokens):
                for (tok in tokens) selectorTokens.push(tok);
              case Err(_):
                failed = true;
                return null;
            }
          }
          if (node.field("edge_axis") != null) {
            final ax = resolveUnitVec3(eval, '$prefix.edge_axis', {x: 0.0, y: 0.0, z: 1.0});
            if (ax == null) {
              failed = true;
              return null;
            }
            resolvedAxis = ax;
          } else if (node.field("axis") != null) {
            final ax = resolveUnitVec3(eval, '$prefix.axis', {x: 0.0, y: 0.0, z: 1.0});
            if (ax == null) {
              failed = true;
              return null;
            }
            resolvedAxis = ax;
          }
          if (node.field("edge_parallel") != null) {
            final par = resolveUnitVec3(eval, '$prefix.edge_parallel', {x: 0.0, y: 0.0, z: 1.0});
            if (par == null) {
              failed = true;
              return null;
            }
            if (resolvedAxis != null && Math.abs(dot3(resolvedAxis, par)) < 1.0 - 1e-6) {
              failed = true;
              return null;
            }
            resolvedAxis = par;
            selectorTokens.push("vertical");
          }

          // Validate and normalize every selector token via shared PartFeatureSemantics.
          final normalizedSelectors = switch PartFeatureSemantics.normalizeEdgeSelectorTokens(selectorTokens, false) {
            case Ok(kinds): kinds;
            case Err(_):
              failed = true;
              return null;
          };
          if (normalizedSelectors.length == 1) {
            finishFields.set("edges", Text(PartFeatureSemantics.edgeSelectorToken(normalizedSelectors[0])));
          } else if (normalizedSelectors.length > 1) {
            finishFields.set("edges", List([
              for (kind in normalizedSelectors) Text(PartFeatureSemantics.edgeSelectorToken(kind))
            ]));
          }

          // 3. Optional feature tag lineage filter (`feature` / `feature_tag`)
          final featRefKey = fieldRefId(node, "feature") ?? fieldRefId(node, "feature_tag");
          if (node.field("feature") != null || node.field("feature_tag") != null) {
            final tagTargetId = featRefKey != null ? (idByRef.get(featRefKey) ?? resolveRef(featRefKey)) : null;
            if (tagTargetId == null) {
              failed = true;
              return null;
            }
            finishFields.set("feature", Text(tagTargetId));
          }

          if (resolvedAxis != null) {
            finishFields.set("axis", List([
              Number(resolvedAxis.x, ""),
              Number(resolvedAxis.y, ""),
              Number(resolvedAxis.z, "")
            ]));
          }

          loweredFeatures.push(new BlueprintFeature(featId, isFillet ? "fillet" : "chamfer", finishFields));
          consumed.set(sourceId, true);

        case "boolean":
          final boolOp = switch PartFeatureSemantics.parseBooleanOp(resolveText(eval, '$prefix.operation', ""), false) {
            case Ok(v): v;
            case Err(_):
              failed = true;
              return null;
          };
          final firstId = resolveRef(fieldRefId(node, "first"));
          final secondId = resolveRef(fieldRefId(node, "second"));
          if (firstId == null || secondId == null) {
            failed = true;
            return null;
          }
          loweredFeatures.push(new BlueprintFeature(featId, PartFeatureSemantics.booleanOpToken(boolOp), [
            "first" => Text(firstId),
            "second" => Text(secondId)
          ]));
          consumed.set(firstId, true);
          consumed.set(secondId, true);

        default:
          failed = true;
          return null;
      }

      visiting.remove(rec.prefix);
      idByPrefix.set(prefix, featId);
      idByRef.set(prefix, featId);
      idByRef.set(rec.blockPath, featId);
      if (node.id != null) idByRef.set(node.id, featId);
      lastSolidId = featId;
      return featId;
    };

    for (rec in nodesInOrder) {
      if (lowerRecord(rec) == null || failed) return null;
    }

    final outputRef = fieldRefId(root, "output");
    final outputId = if (targetOutputId != null) {
      idByRef.get(targetOutputId) ?? idByPrefix.get(targetOutputId);
    } else if (outputRef != null) {
      idByRef.get(outputRef);
    } else {
      lastSolidId;
    };
    if (outputId == null || loweredFeatures.length == 0) return null;

    if (targetOutputId == null) {
      var unconsumedCount = 0;
      var soleUnconsumed:Null<String> = null;
      for (feat in loweredFeatures) {
        if (!consumed.exists(feat.id)) {
          unconsumedCount++;
          soleUnconsumed = feat.id;
        }
      }
      if (unconsumedCount != 1 || soleUnconsumed != outputId) return null;
    }

    return new LoweredFeatureGraph(loweredFeatures, outputId, "hxon-");
  }

  static function applyParamOverrides(root:Block, prefixOf:Map<Block, String>, params:Map<String, Value>,
      ctx:Context, bindings:Map<String, Expression>, aliases:Map<String, String>):Void {
    final baseEval = new Evaluator(ctx, bindings, aliases);
    for (child in root.children) {
      if (child.kind != "param") continue;
      final prefix = prefixOf.get(child) ?? HxonPath.blockPath(child);
      final slug = blockLabelSlug(child);
      var rawVal:Null<Value> = params.get(slug);
      if (rawVal == null && child.id != null) rawVal = params.get(child.id);
      if (rawVal == null) continue;

      final fieldName = child.field("value") != null ? "value" : (child.field("number") != null ? "number" : "value");
      var origDim = "";
      if (baseEval.hasBinding('$prefix.$fieldName')) {
        if (baseEval.resolve('$prefix.$fieldName') is Ok(Number(_, dim))) {
          origDim = dim;
        }
      }
      final expr = valueToExpression(rawVal, origDim, ctx);
      if (expr != null) bindings.set('$prefix.$fieldName', expr);
    }
  }

  static function valueToExpression(value:Value, fallbackDim:String, ctx:Context):Null<Expression> {
    return switch value {
      case Number(n, dim) if (Math.isFinite(n)):
        final effDim = dim != "" ? dim : fallbackDim;
        final suffix = effDim == "" ? "" : (Units.canonicalSuffix(ctx, effDim) ?? "");
        if (n < 0.0) Negative(Decimal('${-n}', suffix)) else Decimal('$n', suffix);
      case Text(s):
        Text(s);
      case Boolean(b):
        Boolean(b);
      case Nil:
        Nil;
      default:
        null;
    };
  }

  static function blockLabelSlug(block:Block):String {
    final label = block.labels.length > 0 ? block.labels[0] : (block.id ?? block.kind);
    return HxonPath.slug(label);
  }

  static function resolveSketchPlane(name:String, x:Float, y:Float, z:Float):Null<LoweredPlane3D> {
    if (!Math.isFinite(x) || !Math.isFinite(y) || !Math.isFinite(z)) return null;
    return switch PartFeatureSemantics.resolvePlaneBasis(name) {
      case Ok(b): new LoweredPlane3D(x, y, z, b.xx, b.xy, b.xz, b.yx, b.yy, b.yz, b.nx, b.ny, b.nz);
      case Err(_): null;
    };
  }

  static function resolveDatumPlaneBlock(eval:Evaluator, node:Block, prefix:String,
      datumPlaneByRef:(String) -> Null<LoweredPlane3D>):Null<LoweredPlane3D> {
    final mode = resolveText(eval, '$prefix.mode', "offset");
    final flipped = resolveBool(eval, '$prefix.flipped', false);
    var result:LoweredPlane3D;
    if (mode == "threePoint") {
      final p0 = resolveRawVec3(eval, '$prefix.origin');
      final p1 = resolveRawVec3(eval, '$prefix.x_point');
      final p2 = resolveRawVec3(eval, '$prefix.y_point');
      if (p0 == null || p1 == null || p2 == null) return null;
      final vx = sub3(p1, p0);
      final vy = sub3(p2, p0);
      final normal = cross3(vx, vy);
      if (Math.sqrt(dot3(vx, vx)) < 1e-12 || Math.sqrt(dot3(normal, normal)) < 1e-12) return null;
      result = LoweredPlane3D.fromOriginXNormal(p0.x, p0.y, p0.z, vx.x, vx.y, vx.z, normal.x, normal.y, normal.z);
    } else {
      if (node.field("support") != null) return null;
      final base:Null<LoweredPlane3D> = if (node.field("from") != null) {
        final fromRef = fieldRefId(node, "from");
        fromRef == null ? null : datumPlaneByRef(fromRef);
      } else {
        resolveSketchPlane(resolveText(eval, '$prefix.base', "XY"), 0.0, 0.0, 0.0);
      };
      if (base == null) return null;
      final offset = resolveNum(eval, '$prefix.offset', 0.0);
      if (!Math.isFinite(offset)) return null;
      result = switch mode {
        case "offset":
          base.offsetAlongNormal(offset);
        case "midplane":
          final second = resolveNum(eval, '$prefix.second_offset', 0.0);
          if (!Math.isFinite(second)) return null;
          base.offsetAlongNormal((offset + second) * 0.5);
        case "angle":
          final rotAxis:Null<Vec3> = eval.hasBinding('$prefix.axis')
            ? resolveUnitVec3(eval, '$prefix.axis', {x: base.xx, y: base.xy, z: base.xz})
            : {x: base.xx, y: base.xy, z: base.xz};
          if (rotAxis == null) return null;
          final shifted = base.offsetAlongNormal(offset);
          final angleDeg = resolveAngleDeg(eval, '$prefix.angle', 0.0);
          if (!Math.isFinite(angleDeg)) return null;
          final theta = angleDeg * (Math.PI / 180.0);
          final newNormal = norm3(rotateAround({x: shifted.nx, y: shifted.ny, z: shifted.nz}, rotAxis, theta));
          final newX = norm3(rotateAround({x: shifted.xx, y: shifted.xy, z: shifted.xz}, rotAxis, theta));
          LoweredPlane3D.fromOriginXNormal(shifted.ox, shifted.oy, shifted.oz, newX.x, newX.y, newX.z,
            newNormal.x, newNormal.y, newNormal.z);
        default:
          return null;
      };
    }
    return flipped
      ? LoweredPlane3D.fromOriginXNormal(result.ox, result.oy, result.oz, result.xx, result.xy, result.xz,
      -result.nx, -result.ny, -result.nz)
      : result;
  }

  static function resolveDatumAxisBlock(eval:Evaluator, prefix:String):Null<DatumAxisData> {
    final dir = resolveUnitVec3(eval, '$prefix.direction', {x: 0.0, y: 0.0, z: 1.0});
    if (dir == null) return null;
    final ox = resolveNum(eval, '$prefix.origin_x', 0.0);
    final oy = resolveNum(eval, '$prefix.origin_y', 0.0);
    final oz = resolveNum(eval, '$prefix.origin_z', 0.0);
    if (!Math.isFinite(ox) || !Math.isFinite(oy) || !Math.isFinite(oz)) return null;
    return {origin: {x: ox, y: oy, z: oz}, direction: dir};
  }

  static function lowerSketchBlock(eval:Evaluator, prefix:String, plane:LoweredPlane3D):Null<LoweredProfile2D> {
    final profile = resolveText(eval, '$prefix.profile', "");
    switch profile {
      case "rectangle":
        final w = resolveOptNum(eval, '$prefix.width');
        final h = resolveNum(eval, '$prefix.height', 1.0);
        if (w == null || !Math.isFinite(w) || !Math.isFinite(h) || w <= 0.0 || h <= 0.0) return null;
        final hw = w * 0.5;
        final hh = h * 0.5;
        return {
          plane: plane,
          shapeKind: "rectangle",
          isRectangle: true,
          isCircle: false,
          width: w,
          height: h,
          radius: 0.0,
          outer: [
            {x: -hw, y: -hh},
            {x: hw, y: -hh},
            {x: hw, y: hh},
            {x: -hw, y: hh}
          ],
          holes: []
        };
      case "circle":
        final r = resolveOptNum(eval, '$prefix.width');
        if (r == null || !Math.isFinite(r) || r <= 0.0) return null;
        return {
          plane: plane,
          shapeKind: "circle",
          isRectangle: false,
          isCircle: true,
          width: r,
          height: r,
          radius: r,
          outer: [],
          holes: []
        };
      case "rounded-rectangle", "rounded_rect", "rounded_rectangle":
        final w = resolveOptNum(eval, '$prefix.width');
        final h = resolveNum(eval, '$prefix.height', 1.0);
        final r = resolveNum(eval, '$prefix.radius', 0.0);
        if (w == null || !Math.isFinite(w) || !Math.isFinite(h) || !Math.isFinite(r) || w <= 0.0 || h <= 0.0
          || r <= 0.0 || r * 2.0 >= Math.min(w, h)) {
          return null;
        }
        return {
          plane: plane,
          shapeKind: "rounded_rect",
          isRectangle: false,
          isCircle: false,
          width: w,
          height: h,
          radius: r,
          outer: [],
          holes: []
        };
      case "slot":
        final w = resolveOptNum(eval, '$prefix.width');
        final h = resolveNum(eval, '$prefix.height', 1.0);
        if (w == null || !Math.isFinite(w) || !Math.isFinite(h) || w <= 0.0 || h <= 0.0 || w < h) return null;
        if (Math.abs(w - h) <= 1e-9) {
          final r = h * 0.5;
          return {
            plane: plane,
            shapeKind: "circle",
            isRectangle: false,
            isCircle: true,
            width: r,
            height: r,
            radius: r,
            outer: [],
            holes: []
          };
        }
        return {
          plane: plane,
          shapeKind: "slot",
          isRectangle: false,
          isCircle: false,
          width: w,
          height: h,
          radius: 0.0,
          outer: [],
          holes: []
        };
      default:
        return null;
    }
  }

  static function lowerProfileBlock(eval:Evaluator, node:Block, _prefix:String,
      prefixOf:Map<Block, String>, plane:LoweredPlane3D):Null<LoweredProfile2D> {
    final outer:Array<LoweredPoint2D> = [];
    for (ch in node.children) {
      if (ch.kind != "vertex") return null;
      final vp = prefixOf.get(ch) ?? HxonPath.blockPath(ch);
      final u = resolveOptNum(eval, '$vp.u');
      final v = resolveOptNum(eval, '$vp.v');
      if (u == null || v == null || !Math.isFinite(u) || !Math.isFinite(v)) return null;
      outer.push({x: u, y: v});
    }
    if (!isValidSimpleLoop(outer)) return null;
    return {
      plane: plane,
      shapeKind: "",
      isRectangle: false,
      isCircle: false,
      width: 0.0,
      height: 0.0,
      radius: 0.0,
      outer: outer,
      holes: []
    };
  }

  static function lowerUnconstrainedPolygonSketch(eval:Evaluator, node:Block, prefix:String,
      prefixOf:Map<Block, String>, plane:LoweredPlane3D):Null<LoweredProfile2D> {
    if (resolveBool(eval, '$prefix.open_path', false) || node.field("support") != null) return null;

    final ptsById = new Map<String, LoweredPoint2D>();
    final lineBlocks:Array<Block> = [];
    for (ch in node.children) {
      if (ch.kind == "point") {
        final pid = ch.id;
        if (pid == null) return null;
        final pp = prefixOf.get(ch) ?? HxonPath.blockPath(ch);
        final px = resolveOptNum(eval, '$pp.x');
        final py = resolveOptNum(eval, '$pp.y');
        if (px == null || py == null || !Math.isFinite(px) || !Math.isFinite(py)) return null;
        ptsById.set(pid, {x: px, y: py});
      } else if (ch.kind == "line") {
        lineBlocks.push(ch);
      } else {
        // Any constraint, arc, circle, spline, conic, or projected edge requires DocumentHxon.
        return null;
      }
    }

    final adjacency = new Map<String, Array<String>>();
    var edgeCount = 0;
    for (l in lineBlocks) {
      final lp = prefixOf.get(l) ?? HxonPath.blockPath(l);
      if (resolveBool(eval, '$lp.construction', false)) continue;
      final start = resolveText(eval, '$lp.start', "");
      final end = resolveText(eval, '$lp.end', "");
      if (start == "" || end == "" || !ptsById.exists(start) || !ptsById.exists(end) || start == end) return null;
      final aList = adjacency.get(start) ?? [];
      aList.push(end);
      adjacency.set(start, aList);
      final bList = adjacency.get(end) ?? [];
      bList.push(start);
      adjacency.set(end, bList);
      edgeCount++;
    }
    if (edgeCount < 3) return null;

    for (neighbors in adjacency) {
      if (neighbors.length != 2) return null;
    }

    final visited = new Map<String, Bool>();
    final loops:Array<Array<LoweredPoint2D>> = [];
    for (startId in adjacency.keys()) {
      if (visited.exists(startId)) continue;
      final loop:Array<LoweredPoint2D> = [];
      var prev = "";
      var curr = startId;
      while (true) {
        visited.set(curr, true);
        final pt = ptsById.get(curr);
        if (pt == null) return null;
        loop.push(pt);
        final nbrs = adjacency.get(curr);
        if (nbrs == null || nbrs.length != 2) return null;
        final next = (nbrs[0] == prev) ? nbrs[1] : nbrs[0];
        if (next == startId) break;
        if (visited.exists(next)) return null;
        prev = curr;
        curr = next;
      }
      if (!isValidSimpleLoop(loop)) return null;
      loops.push(loop);
    }
    if (loops.length == 0) return null;

    var outerIdx = 0;
    var maxArea = Math.abs(FeatureGraphProgram.signedArea2D(loops[0]));
    for (i in 1...loops.length) {
      final a = Math.abs(FeatureGraphProgram.signedArea2D(loops[i]));
      if (a > maxArea) {
        maxArea = a;
        outerIdx = i;
      }
    }
    final outer = FeatureGraphProgram.normalizeLoopWinding(loops[outerIdx], true);
    final holes:Array<Array<LoweredPoint2D>> = [];
    for (i in 0...loops.length) {
      if (i == outerIdx) continue;
      final candidate = loops[i];
      for (pt in candidate) {
        if (!pointInsideLoop2D(pt.x, pt.y, outer)) return null;
      }
      holes.push(FeatureGraphProgram.normalizeLoopWinding(candidate, false));
    }

    return {
      plane: plane,
      shapeKind: "",
      isRectangle: false,
      isCircle: false,
      width: 0.0,
      height: 0.0,
      radius: 0.0,
      outer: outer,
      holes: holes
    };
  }

  static function resolveProfileOuterPoints(prof:LoweredProfile2D):Array<LoweredPoint2D> {
    if (prof.outer.length >= 3) return prof.outer;
    return switch prof.shapeKind {
      case "rounded_rect":
        [for (pt in FeatureGraphProgram.tessellateRoundedRect(prof.width, prof.height, prof.radius)) {
          x: pt.x,
          y: pt.y
        }];
      case "slot":
        [for (pt in FeatureGraphProgram.tessellateSlot(prof.width, prof.height)) {x: pt.x, y: pt.y}];
      case "circle":
        [for (pt in FeatureGraphProgram.tessellateCircle(prof.width)) {x: pt.x, y: pt.y}];
      default:
        [];
    };
  }

  /** Lower an unconstrained `constrained` sketch with `open_path = true` (lines + optional arcs) to 3D waypoints. */
  static function lowerUnconstrainedOpenPathSketch(eval:Evaluator, node:Block, _prefix:String,
      prefixOf:Map<Block, String>, plane:LoweredPlane3D):Null<LoweredPath3D> {
    if (node.field("support") != null) return null;

    final ptsById = new Map<String, LoweredPoint2D>();
    final segs:Array<{
      startId:String,
      endId:String,
      isArc:Bool,
      centerId:String,
      clockwise:Bool
    }> = [];
    for (ch in node.children) {
      if (ch.kind == "point") {
        final pid = ch.id;
        if (pid == null) return null;
        final pp = prefixOf.get(ch) ?? HxonPath.blockPath(ch);
        final px = resolveOptNum(eval, '$pp.x');
        final py = resolveOptNum(eval, '$pp.y');
        if (px == null || py == null || !Math.isFinite(px) || !Math.isFinite(py)) return null;
        ptsById.set(pid, {x: px, y: py});
      } else if (ch.kind == "line") {
        final lp = prefixOf.get(ch) ?? HxonPath.blockPath(ch);
        if (resolveBool(eval, '$lp.construction', false)) continue;
        final start = resolveText(eval, '$lp.start', "");
        final end = resolveText(eval, '$lp.end', "");
        if (start == "" || end == "" || start == end) return null;
        segs.push({startId: start, endId: end, isArc: false, centerId: "", clockwise: false});
      } else if (ch.kind == "arc") {
        final ap = prefixOf.get(ch) ?? HxonPath.blockPath(ch);
        if (resolveBool(eval, '$ap.construction', false)) continue;
        final start = resolveText(eval, '$ap.start', "");
        final end = resolveText(eval, '$ap.end', "");
        final center = resolveText(eval, '$ap.center', "");
        final cw = resolveBool(eval, '$ap.clockwise', false);
        if (start == "" || end == "" || center == "" || start == end) return null;
        segs.push({startId: start, endId: end, isArc: true, centerId: center, clockwise: cw});
      } else {
        // Any solver constraint, spline, conic, ellipse, or projected edge falls back cleanly to DocumentHxon.
        return null;
      }
    }
    if (segs.length == 0) return null;

    final adj = new Map<String, Array<{segIdx:Int, otherId:String, reversed:Bool}>>();
    for (idx in 0...segs.length) {
      final s = segs[idx];
      if (!ptsById.exists(s.startId) || !ptsById.exists(s.endId)) return null;
      if (s.isArc && !ptsById.exists(s.centerId)) return null;
      final a = adj.get(s.startId) ?? [];
      a.push({segIdx: idx, otherId: s.endId, reversed: false});
      adj.set(s.startId, a);
      final b = adj.get(s.endId) ?? [];
      b.push({segIdx: idx, otherId: s.startId, reversed: true});
      adj.set(s.endId, b);
    }

    var startVertex:Null<String> = null;
    var endpointCount = 0;
    for (vid => edges in adj) {
      if (edges.length == 1) {
        endpointCount++;
        if (startVertex == null) startVertex = vid;
      } else if (edges.length != 2) {
        return null;
      }
    }
    if (endpointCount != 2 || startVertex == null) return null;

    // Prefer the first segment's start vertex if it's an endpoint for deterministic traversal order.
    if ((adj.get(segs[0].startId)?.length ?? 0) == 1) startVertex = segs[0].startId;

    final orig:Vec3 = {x: plane.ox, y: plane.oy, z: plane.oz};
    final pxDir:Vec3 = {x: plane.xx, y: plane.xy, z: plane.xz};
    final pyDir:Vec3 = {x: plane.yx, y: plane.yy, z: plane.yz};
    function toWorld(pt:LoweredPoint2D):Vec3 return add3(add3(orig, scale3(pxDir, pt.x)), scale3(pyDir, pt.y));

    final used = new Map<Int, Bool>();
    var usedCount = 0;
    final outPts2d:Array<LoweredPoint2D> = [];
    final outPts:Array<Vec3> = [];
    final firstPt = ptsById.get(startVertex);
    if (firstPt == null) return null;
    outPts2d.push(firstPt);
    outPts.push(toWorld(firstPt));

    var curr = startVertex;
    while (true) {
      final edges = adj.get(curr) ?? [];
      var picked:Null<{segIdx:Int, otherId:String, reversed:Bool}> = null;
      for (e in edges) {
        if (!used.exists(e.segIdx)) {
          picked = e;
          break;
        }
      }
      if (picked == null) break;
      used.set(picked.segIdx, true);
      usedCount++;
      final s = segs[picked.segIdx];
      final endPt = ptsById.get(picked.otherId);
      if (endPt == null) return null;
      if (s.isArc) {
        final startPt = ptsById.get(curr);
        final centerPt = ptsById.get(s.centerId);
        if (startPt == null || centerPt == null) return null;
        final r0 = Math.sqrt((startPt.x - centerPt.x) * (startPt.x - centerPt.x)
          + (startPt.y - centerPt.y) * (startPt.y - centerPt.y));
        final r1 = Math.sqrt((endPt.x - centerPt.x) * (endPt.x - centerPt.x)
          + (endPt.y - centerPt.y) * (endPt.y - centerPt.y));
        if (r0 <= 1e-9 || Math.abs(r0 - r1) > 1e-4) return null;
        final a0 = Math.atan2(startPt.y - centerPt.y, startPt.x - centerPt.x);
        final a1 = Math.atan2(endPt.y - centerPt.y, endPt.x - centerPt.x);
        final effectiveCw = picked.reversed ? !s.clockwise : s.clockwise;
        var sweep = a1 - a0;
        if (effectiveCw) {
          while (sweep >= 0.0) sweep -= 2.0 * Math.PI;
        } else {
          while (sweep <= 0.0) sweep += 2.0 * Math.PI;
        }
        var steps = Math.ceil((Math.abs(sweep) / (2.0 * Math.PI)) * FeatureGraphOpCode.DEFAULT_PROFILE_SEGMENTS);
        if (steps < 4) steps = 4;
        if (steps > 128) steps = 128;
        for (k in 1...(steps + 1)) {
          final ang = a0 + sweep * (k / steps);
          final p2d:LoweredPoint2D = {x: centerPt.x + r0 * Math.cos(ang), y: centerPt.y + r0 * Math.sin(ang)};
          outPts2d.push(p2d);
          outPts.push(toWorld(p2d));
        }
      } else {
        outPts2d.push(endPt);
        outPts.push(toWorld(endPt));
      }
      curr = picked.otherId;
    }

    if (usedCount != segs.length || outPts.length < 2
      || outPts.length > FeatureGraphOpCode.MAX_SWEEP_PATH_POINTS) {
      return null;
    }
    return {plane: plane, points2d: outPts2d, points: outPts, closed: false};
  }

  /** Validate that a 2D loop has `>= 3` non-degenerate edges and non-zero area. */
  public static function isValidSimpleLoop(pts:Array<LoweredPoint2D>):Bool {
    if (pts.length < 3) return false;
    final n = pts.length;
    for (i in 0...n) {
      final a = pts[i];
      final b = pts[(i + 1) % n];
      final dx = b.x - a.x;
      final dy = b.y - a.y;
      if (dx * dx + dy * dy <= 1e-18) return false;
    }
    return Math.abs(FeatureGraphProgram.signedArea2D(pts)) > 1e-12;
  }

  static function pointInsideLoop2D(px:Float, py:Float, loop:Array<LoweredPoint2D>):Bool {
    var inside = false;
    final n = loop.length;
    var j = n - 1;
    for (i in 0...n) {
      final xi = loop[i].x;
      final yi = loop[i].y;
      final xj = loop[j].x;
      final yj = loop[j].y;
      if (((yi > py) != (yj > py)) && (px < (xj - xi) * (py - yi) / (yj - yi) + xi)) {
        inside = !inside;
      }
      j = i;
    }
    return inside;
  }

  static function encodePoint2DList(pts:Array<LoweredPoint2D>):Value {
    return List([for (pt in pts) List([Number(pt.x, "length"), Number(pt.y, "length")])]);
  }

  static function hasAnyEntry(map:Map<String, Value>):Bool {
    for (_ in map.keys()) return true;
    return false;
  }

  static function scaleOpt(v:Null<Float>, factor:Float):Null<Float> return v == null ? null : v * factor;
  static function addOpt(v:Null<Float>, offset:Float):Null<Float> return v == null ? null : v + offset;

  static function fieldRefId(block:Block, fieldName:String):Null<String> {
    final field = block.field(fieldName);
    if (field == null) return null;
    return switch field.expression {
      case Reference(id): id;
      case ReferencePath(id, _): id;
      case Text(id): id;
      default: null;
    };
  }

  static function fieldRefList(block:Block, fieldName:String):Null<Array<String>> {
    final field = block.field(fieldName);
    if (field == null) return null;
    return switch field.expression {
      case Items(items):
        final out:Array<String> = [];
        for (item in items) {
          switch item {
            case Reference(id): out.push(id);
            case ReferencePath(id, _): out.push(id);
            case Text(id): out.push(id);
            default: return null;
          }
        }
        out;
      default: null;
    };
  }

  static function resolveOptNum(eval:Evaluator, key:String):Null<Float> {
    if (!eval.hasBinding(key)) return null;
    return switch eval.resolve(key) {
      case Ok(Number(n, _)) if (Math.isFinite(n)): n;
      default: null;
    };
  }

  static function resolveNum(eval:Evaluator, key:String, fallback:Float):Float
    return resolveOptNum(eval, key) ?? fallback;

  static function resolveAngleDeg(eval:Evaluator, key:String, fallback:Float):Float {
    if (!eval.hasBinding(key)) return fallback;
    return switch eval.resolve(key) {
      case Ok(Number(n, dim)) if (Math.isFinite(n)): dim == "angle" ? n * (180.0 / Math.PI) : n;
      default: fallback;
    };
  }

  static function resolveBool(eval:Evaluator, key:String, fallback:Bool):Bool {
    if (!eval.hasBinding(key)) return fallback;
    if (eval.resolve(key) is Ok(Boolean(b))) return b;
    return fallback;
  }

  static function resolveText(eval:Evaluator, key:String, fallback:String):String {
    if (!eval.hasBinding(key)) return fallback;
    if (eval.resolve(key) is Ok(Text(s))) return s;
    return fallback;
  }

  static function resolveStringList(eval:Evaluator, key:String):Null<Array<String>> {
    if (!eval.hasBinding(key)) return null;
    if (eval.resolve(key) is Ok(List(items))) {
      final out:Array<String> = [];
      for (it in items) {
        if (it is Text(s)) out.push(s) else return null;
      }
      return out;
    }
    return null;
  }

  static function resolveRawVec3(eval:Evaluator, key:String):Null<Vec3> {
    if (!eval.hasBinding(key)) return null;
    if (eval.resolve(key) is Ok(List(items))) {
      if (items.length != 3) return null;
      final nums:Array<Float> = [];
      for (item in items) {
        if (item is Number(n, _)) {
          if (!Math.isFinite(n)) return null;
          nums.push(n);
        } else {
          return null;
        }
      }
      return {x: nums[0], y: nums[1], z: nums[2]};
    }
    return null;
  }

  static function resolveUnitVec3(eval:Evaluator, key:String, fallback:Vec3):Null<Vec3> {
    if (!eval.hasBinding(key)) return fallback;
    if (eval.resolve(key) is Ok(List(items))) {
      if (items.length != 3) return null;
      final nums:Array<Float> = [];
      for (item in items) {
        if (item is Number(n, _)) {
          if (!Math.isFinite(n)) return null;
          nums.push(n);
        } else {
          return null;
        }
      }
      final len = Math.sqrt(nums[0] * nums[0] + nums[1] * nums[1] + nums[2] * nums[2]);
      if (len < 1e-12) return null;
      return {x: nums[0] / len, y: nums[1] / len, z: nums[2] / len};
    }
    return null;
  }

  static function cloneBoxMeta(meta:BoxTrackMeta):BoxTrackMeta {
    final copied = new Map<String, Array<FaceHoleRecord>>();
    for (k => list in meta.faceHoles) copied.set(k, list.copy());
    return {
      xmin: meta.xmin,
      xmax: meta.xmax,
      ymin: meta.ymin,
      ymax: meta.ymax,
      zmin: meta.zmin,
      zmax: meta.zmax,
      faceHoles: copied
    };
  }

  static function add3(a:Vec3, b:Vec3):Vec3 return {x: a.x + b.x, y: a.y + b.y, z: a.z + b.z};
  static function sub3(a:Vec3, b:Vec3):Vec3 return {x: a.x - b.x, y: a.y - b.y, z: a.z - b.z};
  static function scale3(a:Vec3, s:Float):Vec3 return {x: a.x * s, y: a.y * s, z: a.z * s};
  static function dot3(a:Vec3, b:Vec3):Float return a.x * b.x + a.y * b.y + a.z * b.z;

  static function cross3(a:Vec3, b:Vec3):Vec3 {
    return {
      x: a.y * b.z - a.z * b.y,
      y: a.z * b.x - a.x * b.z,
      z: a.x * b.y - a.y * b.x
    };
  }

  static function norm3(v:Vec3):Vec3 {
    final len = Math.sqrt(dot3(v, v));
    return (Math.isFinite(len) && len > 1e-12)
      ? {x: v.x / len, y: v.y / len, z: v.z / len}
      : {x: 0.0, y: 0.0, z: 1.0};
  }

  static function rotateAround(v:Vec3, axis:Vec3, angleRad:Float):Vec3 {
    final c = Math.cos(angleRad);
    final s = Math.sin(angleRad);
    return add3(add3(scale3(v, c), scale3(cross3(axis, v), s)), scale3(axis, dot3(axis, v) * (1.0 - c)));
  }

  static function holeXDirection(normal:Vec3):Vec3 {
    final helper:Vec3 = Math.abs(normal.z) < 0.9 ? {x: 0.0, y: 0.0, z: 1.0} : {x: 1.0, y: 0.0, z: 0.0};
    return norm3(sub3(helper, scale3(normal, dot3(helper, normal))));
  }

  static function snapCardinalAxis(v:Vec3):Null<Vec3> {
    if (Math.abs(v.x) > 1.0 - 1e-9 && Math.abs(v.y) < 1e-9 && Math.abs(v.z) < 1e-9)
      return {x: v.x > 0.0 ? 1.0 : -1.0, y: 0.0, z: 0.0};
    if (Math.abs(v.y) > 1.0 - 1e-9 && Math.abs(v.x) < 1e-9 && Math.abs(v.z) < 1e-9)
      return {x: 0.0, y: v.y > 0.0 ? 1.0 : -1.0, z: 0.0};
    if (Math.abs(v.z) > 1.0 - 1e-9 && Math.abs(v.x) < 1e-9 && Math.abs(v.y) < 1e-9)
      return {x: 0.0, y: 0.0, z: v.z > 0.0 ? 1.0 : -1.0};
    return null;
  }

  static function cardinalFaceKey(n:Vec3):String {
    if (n.x > 0.5) return "+x";
    if (n.x < -0.5) return "-x";
    if (n.y > 0.5) return "+y";
    if (n.y < -0.5) return "-y";
    if (n.z > 0.5) return "+z";
    return "-z";
  }
}
