package materia.cad.ir;

import materia.cad.ir.FeatureGraphCurveOps.HelixPathSpec;
import materia.cad.ir.FeatureGraphCurveOps.Vec3;
import materia.cad.ir.FeatureGraphOpBuilders.FeatureGraphBuildState;
import materia.cad.ir.PartBodyTable.PartBodyHead;
import materia.cad.ir.PartBodyTable.PartBodyMetadata;
import materia.component.Blueprint.BlueprintFeature;
import std.Int64;
import std.collections.ReadonlyArray;
import std.json.JsonField;
import std.json.JsonObject;
import std.json.JsonValue;

/** Opcode and flag constants matching `cad_feature_op` in `cad/core/include/cadkit.h`. */
class FeatureGraphOpCode {
  public static inline final BOX = 1;
  public static inline final CYLINDER = 2;
  public static inline final HOLE = 3;
  public static inline final FUSE = 4;
  public static inline final CUT = 5;
  public static inline final COMMON = 6;
  public static inline final TRANSLATE = 7;
  public static inline final TRANSFORM = 8;
  public static inline final SPHERE = 9;
  public static inline final FILLET = 10;
  public static inline final CHAMFER = 11;
  public static inline final EXTRUDE = 12;
  public static inline final REVOLVE = 13;
  public static inline final LINEAR_PATTERN = 14;
  public static inline final CIRCULAR_PATTERN = 15;
  public static inline final MESH_INPUT = 16;
  public static inline final LOFT = 17;
  public static inline final SWEEP = 18;
  public static inline final SHELL = 19;
  public static inline final MIRROR = 20;
  public static inline final DRAFT = 21;
  public static inline final RIB = 22;
  public static inline final SPLIT = 23;
  public static inline final IMPORT_MESH = 24;
  public static inline final DELETE_FACE = 25;
  public static inline final OFFSET_FACE = 26;
  public static inline final NO_INPUT = -1;
  public static inline final HOLE_FLAG_NONE = 0;
  public static inline final HOLE_FLAG_COUNTERBORE = 1;
  public static inline final HOLE_FLAG_COUNTERSINK = 2;
  public static inline final SPLIT_FLAG_KEEP_POSITIVE = 0;
  public static inline final SPLIT_FLAG_KEEP_NEGATIVE = 1;
  public static inline final FLAG_CIRCULAR_NO_ORIENT = 1;
  public static inline final FLAG_LOFT_RULED = 1;
  public static inline final FLAG_LOFT_SPINE = 2;
  public static inline final FLAG_SWEEP_CLOSED = 1;
  public static inline final FLAG_SWEEP_LOCK_AXIS = 2;
  public static inline final FLAG_MIRROR_KEEP_ORIGINAL = 1;
  /** The imported shape keeps its names, as when a run continues from an earlier checkpoint. */
  public static inline final FLAG_IMPORT_KEEP_NAMES = 1;
  public static inline final RIB_FLAG_NONE = 0;
  public static inline final RIB_FLAG_OPEN_WEB = 1;
  public static inline final RIB_FLAG_SIDE_POSITIVE = 2;
  public static inline final RIB_FLAG_SIDE_NEGATIVE = 4;
  public static inline final DEFAULT_HELIX_SEGMENTS_PER_TURN = 24;
  public static inline final MIN_HELIX_SEGMENTS_PER_TURN = 8;
  public static inline final MAX_HELIX_SEGMENTS_PER_TURN = 128;
  public static inline final EDGE_SELECT_ALL = 0;
  public static inline final EDGE_SELECT_TOP = 1;
  public static inline final EDGE_SELECT_BOTTOM = 2;
  public static inline final EDGE_SELECT_VERTICAL = 4;
  public static inline final EDGE_SELECT_FEATURE_TAG = 8;
  public static inline final FILLET_FLAG_VARIABLE = 16;
  public static inline final FILLET_FLAG_FULL_ROUND = 32;
  public static inline final FACE_SELECT_NONE = 0;
  public static inline final FACE_SELECT_TOP = 1;
  public static inline final FACE_SELECT_BOTTOM = 2;
  public static inline final FACE_SELECT_FRONT = 4;
  public static inline final FACE_SELECT_BACK = 8;
  public static inline final FACE_SELECT_LEFT = 16;
  public static inline final FACE_SELECT_RIGHT = 32;
  public static inline final FACE_SELECT_FEATURE_TAG = 64;
  public static inline final FLAG_SHELL_OUTWARD = 128;
  public static inline final FACE_SELECT_HOLE = 256;
  public static inline final FACE_SELECT_BOSS = 512;
  public static inline final FACE_SELECT_FILLET = 1024;
  public static inline final MAX_PATTERN_INSTANCES = 256;
  public static inline final MAX_LOFT_SECTIONS = 64;
  public static inline final MAX_SWEEP_PATH_POINTS = 1024;
  public static inline final DEFAULT_PROFILE_SEGMENTS = 64;
}

/** Pure-data FeatureGraph operation matching every field of C ABI `cad_feature_op` plus its feature tag. */
struct FeatureGraphOpData {
  public final opcode:Int;
  public final flags:Int;
  public final target:Int;
  public final tool:Int;
  public final ax:Float;
  public final ay:Float;
  public final az:Float;
  public final bx:Float;
  public final by:Float;
  public final bz:Float;
  public final cx:Float;
  public final cy:Float;
  public final cz:Float;
  public final p0:Float;
  public final p1:Float;
  public final p2:Float;
  public final p3:Float;
  public final profileLoopOffset:Int;
  public final profileLoopCount:Int;
  public final tag:String;
  /**
   * What follows the tag: for a profile the tag of its sketch, its face, then the curve of each edge; for a finish or
   * a shell the indices of the edges or faces it picks, for a face edit or a full round also their names. Empty for a
   * faceted profile or a selector.
   */
  public final tagFields:ReadonlyArray<String> = [];
}

/** Axis-aligned 3D bounding box in millimetres. */
struct FeatureGraphBounds {
  public final minX:Float;
  public final minY:Float;
  public final minZ:Float;
  public final maxX:Float;
  public final maxY:Float;
  public final maxZ:Float;
}

/** Pre-tessellated watertight triangle mesh attached to a `FeatureGraphProgramData` (keyed by sha256). */
struct FeatureGraphImportedMesh {
  public final sha256:String;
  public final xyz:ReadonlyArray<Float>;
  public final indices:ReadonlyArray<Int>;
}

/**
 * Complete backend-agnostic FeatureGraph IR program (ops, 2D profile & 3D path side-tables, and index metadata).
 *
 * `bodyOutputs` gives the op holding the final solid of each named body and `bodyMetadata` its material and
 * whether it is exported. A single-body program has just `"main"`.
 */
struct FeatureGraphProgramData {
  public final ops:ReadonlyArray<FeatureGraphOpData>;
  public final profileXy:ReadonlyArray<Float>;
  public final profileLoopCounts:ReadonlyArray<Int>;
  public final profileLoopZ:ReadonlyArray<Float>;
  public final pathXyz:ReadonlyArray<Float>;
  public final pathPointCounts:ReadonlyArray<Int>;
  public final outputOpIndex:Int;
  public final idToOpIndex:Map<String, Int>;
  public final consumed:Map<Int, Bool>;
  public final importedMeshes:ReadonlyArray<FeatureGraphImportedMesh> = [];
  public final bodyOutputs:Map<String, Int> = Map();
  public final bodyMetadata:Map<String, PartBodyMetadata> = Map();

  /** Names of the exported bodies in op order. */
  public function exportedBodies():Array<String> {
    final names = [for (name in bodyOutputs.keys()) if (bodyMetadata.get(name)?.export ?? true) name];
    names.sort((a, b) -> (bodyOutputs.get(a) ?? -1) - (bodyOutputs.get(b) ?? -1));
    return names;
  }
}

/**
 * Pure-data Layer-1 encoder, 2D profile tessellator, and conservative/exact AABB estimator for
 * `FeatureGraph` blueprints. Consumed identically by `materia-cad` (OCCT + Manifold native),
 * `machines/web` (Wasm-GC + Manifold-WASM), and `materia-sim-assembly` (proxy bounds & inertia).
 */
class FeatureGraphProgram {
  /** The feature kinds `fromFeatures` encodes. */
  static final KINDS:ReadonlyArray<String> = [
    "box", "block", "cylinder", "sphere", "import_mesh", "import-mesh", "import", "cut", "fuse", "add", "union",
    "common", "intersect", "boolean", "hole", "place", "translate", "fillet", "chamfer", "loft", "sweep", "helix",
    "helix_sweep", "helix-sweep", "helixsweep", "thread", "rib", "gusset", "web_rib", "web-rib", "shell", "mirror",
    "split", "trim", "draft", "extrude", "revolve", "linear_pattern", "linearpattern", "linear-pattern",
    "circular_pattern", "circularpattern", "circular-pattern", "polar_pattern"
  ];

  /** Whether `fromFeatures` can encode a feature of this kind. Another kind needs a solid from outside the graph. */
  public static function encodes(kind:String):Bool return KINDS.contains(kind.trim().toLowerCase());

  /**
   * Encode a sequence of pure-data `BlueprintFeature`s into a flat `FeatureGraphProgramData`
   * command buffer with deterministic 2D profile tessellation and CCW/CW winding normalization.
   */
  public static function fromFeatures(features:ReadonlyArray<BlueprintFeature>, circularSegments:Int = 0,
      tagPrefix:String = "bp-", ?explicitOutputId:String,
      ownerLabel:String = "FeatureGraph",
      ?importedMeshes:ReadonlyArray<FeatureGraphImportedMesh>,
      ?bodies:ReadonlyArray<PartBodyHead>):Result<FeatureGraphProgramData, String> {
    if (features.length == 0) return Err('FeatureGraph for "$ownerLabel" has no features');

    final defaultCurveSegs = circularSegments > 0 ? circularSegments : FeatureGraphOpCode.DEFAULT_PROFILE_SEGMENTS;
    final state = FeatureGraphBuildState(defaultCurveSegs, importedMeshes);

    for (f in features) {
      final kind = f.kind.trim().toLowerCase();
      final named = FeatureGraphFieldReader.readString(f.fields, ["name_tag"]) ?? f.id;
      final tag = named != "" ? tagPrefix + named : "";
      final opIndex = switch kind {
        case "box", "block":
          try FeatureGraphOpBuilders.encodeBox(state, f, tag);
        case "cylinder":
          try FeatureGraphOpBuilders.encodeCylinder(state, f, tag);
        case "sphere":
          try FeatureGraphOpBuilders.encodeSphere(state, f, tag);
        case "import_mesh", "import-mesh", "import":
          try FeatureGraphOpBuilders.encodeImportMesh(state, f, tag);
        case "cut", "fuse", "add", "union", "common", "intersect", "boolean":
          try FeatureGraphOpBuilders.encodeBoolean(state, kind, f, tag);
        case "hole":
          try FeatureGraphOpBuilders.encodeHole(state, f, tag);
        case "place", "translate":
          try FeatureGraphOpBuilders.encodePlace(state, f, tag);
        case "fillet" if (f.fields.exists("law") || f.fields.exists("mode")):
          try FeatureGraphEditOps.encodeFillet(state, f, tag);
        case "fillet", "chamfer":
          try FeatureGraphOpBuilders.encodeFinish(state, kind, f, tag);
        case "delete_face", "offset_face":
          try FeatureGraphEditOps.encodeFaceEdit(state, kind, f, tag, tagPrefix);
        case "loft":
          try FeatureGraphProfileOps.encodeLoft(state, f, tag);
        case "sweep":
          try FeatureGraphProfileOps.encodeSweep(state, f, tag);
        case "helix", "helix_sweep", "helix-sweep", "helixsweep":
          try FeatureGraphProfileOps.encodeHelix(state, f, tag);
        case "thread":
          try FeatureGraphProfileOps.encodeThread(state, f, tag);
        case "rib", "gusset", "web_rib", "web-rib":
          try FeatureGraphProfileOps.encodeRib(state, kind, f, tag);
        case "shell":
          try FeatureGraphOpBuilders.encodeShell(state, f, tag);
        case "mirror":
          try FeatureGraphOpBuilders.encodeMirror(state, f, tag);
        case "split", "trim":
          try FeatureGraphOpBuilders.encodeSplit(state, f, tag);
        case "draft":
          try FeatureGraphOpBuilders.encodeDraft(state, f, tag);
        case "extrude":
          try FeatureGraphProfileOps.encodeExtrude(state, f, tag);
        case "revolve":
          try FeatureGraphProfileOps.encodeRevolve(state, f, tag);
        case "linear_pattern", "linearpattern", "linear-pattern":
          try FeatureGraphOpBuilders.encodeLinearPattern(state, f, tag);
        case "circular_pattern", "circularpattern", "circular-pattern", "polar_pattern":
          try FeatureGraphOpBuilders.encodeCircularPattern(state, f, tag);
        default:
          return Err('FeatureGraph "$ownerLabel" has unsupported feature kind "${f.kind}"');
      };

      if (f.id != "") {
        state.idToOpIndex.set(f.id, opIndex);
      }
      state.lastSolidIdx = opIndex;
    }

    if (state.lastSolidIdx < 0) {
      return Err('FeatureGraph for "$ownerLabel" produced no solid feature');
    }

    var outputOpIndex = -1;
    if (explicitOutputId != null) {
      final resolvedOut = state.idToOpIndex.get(explicitOutputId);
      if (resolvedOut == null) {
        return Err('FeatureGraph "$ownerLabel" unknown output feature "$explicitOutputId"');
      }
      outputOpIndex = resolvedOut;
    }

    final bodyOutputs = Map<String, Int>();
    final bodyMetadata = Map<String, PartBodyMetadata>();
    if (bodies == null || bodies.length == 0) {
      bodyOutputs.set(PartBodyTable.MAIN, outputOpIndex >= 0 ? outputOpIndex : state.lastSolidIdx);
      bodyMetadata.set(PartBodyTable.MAIN, PartBodyMetadata());
    } else {
      for (body in bodies) {
        final opIndex = state.idToOpIndex.get(body.featureId);
        if (opIndex == null)
          return Err('FeatureGraph "$ownerLabel" body "${body.name}" has unknown feature "${body.featureId}"');
        bodyOutputs.set(body.name, opIndex);
        bodyMetadata.set(body.name, body.metadata);
      }
    }

    return Ok(FeatureGraphProgramData(state.ops, state.profileXy, state.profileLoopCounts, state.profileLoopZ,
      state.pathXyz, state.pathPointCounts, outputOpIndex, state.idToOpIndex, state.consumed,
      state.importedMeshes, bodyOutputs, bodyMetadata));
  }

  /** Build a single-box fallback program centered at `(cx, cy, cz)` with extents `(sx, sy, sz)`. */
  public static function fallbackBox(sx:Float, sy:Float, sz:Float, cx:Float, cy:Float,
      cz:Float):FeatureGraphProgramData {
    final op = FeatureGraphOpBuilders.makeOp(FeatureGraphOpCode.BOX, {
      a: {x: cx - sx * 0.5, y: cy - sy * 0.5, z: cz - sz * 0.5},
      b: {x: sx, y: sy, z: sz}
    });
    return FeatureGraphProgramData([op], [], [], [], [], [], -1, Map(), Map(), [], [PartBodyTable.MAIN => 0],
      [PartBodyTable.MAIN => PartBodyMetadata()]);
  }

  /** Serialize a `FeatureGraphProgramData` into canonical JSON wire fields for browser/Wasm/IPC consumers. */
  public static function toJsonFields(program:FeatureGraphProgramData):Array<JsonField> {
    final opsJson:Array<JsonValue> = [];
    for (op in program.ops) {
      opsJson.push(Object(JsonObject.of([
        JsonField("opcode", Integer(Int64.ofInt(op.opcode))),
        JsonField("flags", Integer(Int64.ofInt(op.flags))),
        JsonField("target", Integer(Int64.ofInt(op.target))),
        JsonField("tool", Integer(Int64.ofInt(op.tool))),
        JsonField("a", List([jsonNum(op.ax), jsonNum(op.ay), jsonNum(op.az)])),
        JsonField("b", List([jsonNum(op.bx), jsonNum(op.by), jsonNum(op.bz)])),
        JsonField("c", List([jsonNum(op.cx), jsonNum(op.cy), jsonNum(op.cz)])),
        JsonField("p0", jsonNum(op.p0)),
        JsonField("p1", jsonNum(op.p1)),
        JsonField("p2", jsonNum(op.p2)),
        JsonField("p3", jsonNum(op.p3)),
        JsonField("profileLoopOffset", Integer(Int64.ofInt(op.profileLoopOffset))),
        JsonField("profileLoopCount", Integer(Int64.ofInt(op.profileLoopCount)))
      ])));
    }
    final fields:Array<JsonField> = [
      JsonField("outputOpIndex", Integer(Int64.ofInt(program.outputOpIndex))),
      JsonField("ops", List(opsJson)),
      JsonField("profileXy", List([for (v in program.profileXy) jsonNum(v)])),
      JsonField("profileLoopCounts", List([for (c in program.profileLoopCounts) Integer(Int64.ofInt(c))])),
      JsonField("profileLoopZ", List([for (z in program.profileLoopZ) jsonNum(z)])),
      JsonField("pathXyz", List([for (v in program.pathXyz) jsonNum(v)])),
      JsonField("pathPointCounts", List([for (c in program.pathPointCounts) Integer(Int64.ofInt(c))]))
    ];
    if (program.importedMeshes.length > 0) {
      final meshesJson:Array<JsonValue> = [];
      for (m in program.importedMeshes) {
        meshesJson.push(Object(JsonObject.of([
          JsonField("sha256", Text(m.sha256)),
          JsonField("xyz", List([for (v in m.xyz) jsonNum(v)])),
          JsonField("indices", List([for (idx in m.indices) Integer(Int64.ofInt(idx))]))
        ])));
      }
      fields.push(JsonField("importedMeshes", List(meshesJson)));
    }
    // A single-body program keeps its wire format: its one body is what `outputOpIndex` selects.
    final bodyNames = [for (name in program.bodyOutputs.keys()) name];
    if (bodyNames.length > 1) {
      bodyNames.sort((a, b) -> std.Comparison.compare(a, b));
      fields.push(JsonField("bodies", List([for (name in bodyNames) {
        final meta = program.bodyMetadata.get(name) ?? PartBodyMetadata();
        Object(JsonObject.of([
          JsonField("name", Text(name)),
          JsonField("opIndex", Integer(Int64.ofInt(program.bodyOutputs.get(name) ?? -1))),
          JsonField("material", meta.material == null ? Null : Text(meta.material)),
          JsonField("export", Bool(meta.export))
        ]));
      }])));
    }
    return fields;
  }

  /** Serialize a `FeatureGraphProgramData` into a canonical JSON object value. */
  public static function toJson(program:FeatureGraphProgramData):JsonValue
    return Object(JsonObject.of(toJsonFields(program)));

  static function jsonNum(v:Float):JsonValue {
    final safe = Math.isFinite(v) ? v : 0.0;
    return Number(safe == 0.0 ? 0.0 : safe);
  }

  /**
   * Compute tight local-space AABB (in millimetres) for a `FeatureGraphProgramData`.
   *
   * Handles all opcodes (box, cylinder with exact perpendicular radius, sphere, extrude, revolve
   * with closed-form arc extrema, linear/circular patterns, translations, rigid transforms, and
   * booleans excluding subtracted `cut` tools).
   */
  public static function estimateBounds(program:FeatureGraphProgramData):Null<FeatureGraphBounds>
    return FeatureGraphBoundsEstimator.estimate(program);

  /** Deterministic CCW tessellation for `[x, y, bulge]` polyline/arc loops. */
  public static function tessellateBulgeLoop(rawPts:Array<{x:Float, y:Float, bulge:Float}>,
      segs:Int = FeatureGraphOpCode.DEFAULT_PROFILE_SEGMENTS):Array<{
        x:Float,
        y:Float
      }> {
    return FeatureGraphGeometry2D.tessellateBulgeLoop(rawPts, segs);
  }

  /** Deterministic CCW rounded-rectangle loop hitting exact cardinal tangent points. */
  public static function tessellateRoundedRect(width:Float, height:Float, radius:Float,
      segs:Int = FeatureGraphOpCode.DEFAULT_PROFILE_SEGMENTS):Array<{
        x:Float,
        y:Float
      }> {
    return FeatureGraphGeometry2D.tessellateRoundedRect(width, height, radius, segs);
  }

  /** Deterministic CCW horizontal slot (capsule) loop hitting exact ±length/2 and ±width/2 bounds. */
  public static function tessellateSlot(length:Float, width:Float,
      segs:Int = FeatureGraphOpCode.DEFAULT_PROFILE_SEGMENTS):Array<{
        x:Float,
        y:Float
      }> {
    return FeatureGraphGeometry2D.tessellateSlot(length, width, segs);
  }

  /** Deterministic CCW regular N-gon loop. */
  public static function tessellatePolygon(sides:Int, circumradius:Float,
      angleDeg:Float = 0.0):Array<{
        x:Float,
        y:Float
      }> {
    return FeatureGraphGeometry2D.tessellatePolygon(sides, circumradius, angleDeg);
  }

  /** Deterministic CCW adaptive ellipse loop hitting exact ±rx and ±ry cardinal extrema. */
  public static function tessellateEllipse(rx:Float, ry:Float,
      segs:Int = FeatureGraphOpCode.DEFAULT_PROFILE_SEGMENTS):Array<{
        x:Float,
        y:Float
      }> {
    return FeatureGraphGeometry2D.tessellateEllipse(rx, ry, segs);
  }

  /** Deterministic CCW circle loop with vertex count divisible by 4 for exact cardinal bounds. */
  public static function tessellateCircle(radius:Float,
      segs:Int = FeatureGraphOpCode.DEFAULT_PROFILE_SEGMENTS):Array<{
        x:Float,
        y:Float
      }> {
    return FeatureGraphGeometry2D.tessellateCircle(radius, segs);
  }

  /** Signed 2D shoelace area (`> 0` for CCW, `< 0` for CW). */
  public static function signedArea2D(pts:Array<{x:Float, y:Float}>):Float
    return FeatureGraphGeometry2D.signedArea2D(pts);

  /** Normalize 2D loop winding to CCW (`wantCcw = true`) or CW (`wantCcw = false`). */
  public static function normalizeLoopWinding(pts:Array<{x:Float, y:Float}>,
      wantCcw:Bool):Array<{x:Float, y:Float}> {
    return FeatureGraphGeometry2D.normalizeLoopWinding(pts, wantCcw);
  }

  /**
   * Generate a deterministic parametric 3D helical polyline spine (constant or tapered conical
   * radius, right-handed or left-handed, arbitrary 3D axis & start angle) for `CAD_FEATURE_OP_SWEEP`.
   */
  public static function generateHelixPath(spec:HelixPathSpec):Result<{
    points:Array<{x:Float, y:Float, z:Float}>,
    initialXAxis:{x:Float, y:Float, z:Float}
  }, String> {
    return FeatureGraphCurveOps.generateHelixPath(spec);
  }

  /**
   * Build a standalone single-op axis-locked helical groove cutter `FeatureGraphProgramData`
   * from a validated `ResolvedThreadSpec`, shared by `FeatureGraph` lowering and OCCT `ThreadFeature`.
   */
  public static function buildThreadToolProgram(spec:PartFeatureSemantics.ResolvedThreadSpec,
      origin:Vec3, axis:Vec3, ?xAxis:Vec3):Result<FeatureGraphProgramData, String> {
    return FeatureGraphProfileOps.buildThreadToolProgram(spec, origin, axis, xAxis);
  }

  /**
   * Thicken an open 2D polyline (`>= 2` vertices) into a closed CCW mitered polygon strip,
   * matching `cadkit::thicken_open_polyline_2d` in `feature_graph_common.cpp`.
   */
  public static function thickenOpenPolyline2D(polyline:Array<{x:Float, y:Float}>, leftOffset:Float,
      rightOffset:Float):Null<Array<{
        x:Float,
        y:Float
      }>> {
    return FeatureGraphGeometry2D.thickenOpenPolyline2D(polyline, leftOffset, rightOffset);
  }
}
