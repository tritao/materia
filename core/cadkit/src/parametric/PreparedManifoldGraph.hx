package cadkit.parametric;

import cadkit.Geometry;
import cadkit.Mesh;
import cadkit.ir.FeatureGraphLowerer.LoweredProfile2D;
import cadkit.modeling.Vector;
import cadkit.parametric.BlueprintCompiler.FastPreviewMesh;
import cadkit.parametric.FeatureGraph.ManifoldPreviewSession;

/** Buffers and metadata used to construct a `PreparedManifoldGraph`. */
typedef PreparedManifoldGraphData = {
  componentId:String,
  version:String,
  hash:String,
  ops:Array<CadKit.FeatureOp>,
  idToOpIndex:Map<String, Int>,
  profileXy:Array<Float>,
  profileLoops:Array<CadKit.FeatureProfileLoop>,
  pathXyz:Array<Float>,
  inputMeshXyz:Array<Float>,
  inputMeshIndices:Array<Int>,
  outputOpIndex:Int,
  flags:Int
}

/**
 * Reusable, zero-reparse Manifold FeatureGraph command buffer.
 *
 * Built once at drag-start (either from a lowered `.part.hxon` graph or from an `OP_MESH_INPUT`
 * frozen parent solid + single delta feature), mutated in-place on each drag tick without
 * rewriting/re-parsing HXON or re-tessellating profiles, and safely `clone()`able for off-thread
 * background evaluation.
 */
class PreparedManifoldGraph {
  public static inline final OP_BOX = 1;
  public static inline final OP_CYLINDER = 2;
  public static inline final OP_HOLE = 3;
  public static inline final OP_FUSE = 4;
  public static inline final OP_CUT = 5;
  public static inline final OP_EXTRUDE = 12;
  public static inline final OP_REVOLVE = 13;
  public static inline final OP_LINEAR_PATTERN = 14;
  public static inline final OP_CIRCULAR_PATTERN = 15;
  public static inline final OP_MESH_INPUT = 16;
  public static inline final OP_LOFT = 17;
  public static inline final OP_SWEEP = 18;
  public static inline final OP_SHELL = 19;
  public static inline final OP_MIRROR = 20;
  public static inline final OP_DRAFT = 21;
  public static inline final OP_RIB = 22;
  public static inline final OP_SPLIT = 23;
  public static inline final OP_IMPORT_MESH = 24;
  public static inline final NO_INPUT = -1;
  /** The segments `FeatureGraph.LOD_PREVIEW` stands for, for profiles that are sampled before the graph runs. */
  public static inline final LOD_PREVIEW_SEGMENTS = 20;

  public final componentId:String;
  public final version:String;
  public final hash:String;
  public final ops:Array<CadKit.FeatureOp>;
  public final idToOpIndex:Map<String, Int>;
  public final profileXy:Array<Float>;
  public final profileLoops:Array<CadKit.FeatureProfileLoop>;
  public final pathXyz:Array<Float>;
  public final inputMeshXyz:Array<Float>;
  public final inputMeshIndices:Array<Int>;
  public final outputOpIndex:Int;
  public final flags:Int;

  public function new(data:PreparedManifoldGraphData) {
    this.componentId = data.componentId;
    this.version = data.version;
    this.hash = data.hash;
    this.ops = data.ops;
    this.idToOpIndex = data.idToOpIndex;
    this.profileXy = data.profileXy;
    this.profileLoops = data.profileLoops;
    this.pathXyz = data.pathXyz;
    this.inputMeshXyz = data.inputMeshXyz;
    this.inputMeshIndices = data.inputMeshIndices;
    this.outputOpIndex = data.outputOpIndex;
    this.flags = data.flags;
  }

  /** Resolve the flat op index for a feature ID (or `-1` if absent). */
  public function opIndex(featureId:String):Int return idToOpIndex.get(featureId) ?? -1;

  /**
   * Snapshot a thread-safe copy of this prepared graph (deep-copies the mutable `FeatureOp`
   * structs while sharing the immutable profile and parent-mesh side-tables).
   */
  public function clone():PreparedManifoldGraph {
    final copiedOps:Array<CadKit.FeatureOp> = [];
    for (src in ops) {
      final dst = CadKit.FeatureOp();
      dst.set_opcode(src.get_opcode());
      dst.set_flags(src.get_flags());
      dst.set_target(src.get_target());
      dst.set_tool(src.get_tool());
      final a = src.get_a();
      final b = src.get_b();
      final c = src.get_c();
      dst.set_a(Geometry.vec3(a.get_x(), a.get_y(), a.get_z()));
      dst.set_b(Geometry.vec3(b.get_x(), b.get_y(), b.get_z()));
      dst.set_c(Geometry.vec3(c.get_x(), c.get_y(), c.get_z()));
      dst.set_p0(src.get_p0());
      dst.set_p1(src.get_p1());
      dst.set_p2(src.get_p2());
      dst.set_p3(src.get_p3());
      dst.set_profileLoopOffset(src.get_profileLoopOffset());
      dst.set_profileLoopCount(src.get_profileLoopCount());
      copiedOps.push(dst);
    }
    return PreparedManifoldGraph({
      componentId: componentId,
      version: version,
      hash: hash,
      ops: copiedOps,
      idToOpIndex: idToOpIndex,
      profileXy: profileXy,
      profileLoops: profileLoops,
      pathXyz: pathXyz,
      inputMeshXyz: inputMeshXyz,
      inputMeshIndices: inputMeshIndices,
      outputOpIndex: outputOpIndex,
      flags: flags
    });
  }

  /** Execute at the coarse level of detail used while a handle moves, only the ops that changed since `session` last ran. */
  public function executePreview(?session:ManifoldPreviewSession):Result<FastPreviewMesh, String> {
    final previewFlags = flags | FeatureGraph.LOD_PREVIEW;
    if (session == null) return run(0, previewFlags);
    try {
      final out = session.run({
        ops: ops,
        profileXy: profileXy,
        profileLoops: profileLoops,
        pathXyz: pathXyz,
        inputMeshXyz: inputMeshXyz,
        inputMeshIndices: inputMeshIndices
      }, outputOpIndex, 0, previewFlags);
      return Ok(FastPreviewMesh(componentId, version, hash, out.mesh, out.bounds, out.volume, out.triangleCount,
        out.skippedBrepOps, out.watertight, out.faceOpMap));
    } catch (error:Exception) {
      return Err('PreparedManifoldGraph "$componentId" execution failed: ${error.message}');
    }
  }

  /** Execute the prepared graph directly in one native Manifold call (zero HXON parsing/lowering). */
  public function execute(circularSegments:Int = 0):Result<FastPreviewMesh, String> return run(circularSegments, flags);

  function run(circularSegments:Int, flags:Int):Result<FastPreviewMesh, String> {
    try {
      if (inputMeshXyz.length > 0 && inputMeshIndices.length > 0) {
        final opts = CadKit.FeatureMeshOptions();
        opts.set_outputOpIndex(outputOpIndex);
        opts.set_flags(flags);
        opts.set_circularSegments(circularSegments);
        opts.set_reserved(0);
        final out = CadKit.featureGraphExecuteManifoldMeshWithInputsChecked(ops, profileXy, profileLoops,
          pathXyz, inputMeshXyz, inputMeshIndices, opts);
        defer out.out_mesh.close();
        final mesh = Mesh.fromNativeHandle(out.out_mesh.borrow());
        final summary = out.out_summary;
        return Ok(FastPreviewMesh(componentId, version, hash, mesh, summary.get_bounds(),
          summary.get_volume(), summary.get_triangleCount(), summary.get_skippedBrepOps(),
          summary.get_watertight() != 0));
      }
      if (profileLoops.length == 0 && pathXyz.length == 0) {
        final out = CadKit.featureGraphExecuteManifoldMeshChecked(ops, outputOpIndex, flags, circularSegments);
        defer out.out_mesh.close();
        final mesh = Mesh.fromNativeHandle(out.out_mesh.borrow());
        final summary = out.out_summary;
        return Ok(FastPreviewMesh(componentId, version, hash, mesh, summary.get_bounds(),
          summary.get_volume(), summary.get_triangleCount(), summary.get_skippedBrepOps(),
          summary.get_watertight() != 0));
      }
      final out = CadKit.featureGraphExecuteManifoldMeshWithProfilesChecked(ops, profileXy, profileLoops,
        pathXyz, outputOpIndex, flags, circularSegments);
      defer out.out_mesh.close();
      final mesh = Mesh.fromNativeHandle(out.out_mesh.borrow());
      final summary = out.out_summary;
      return Ok(FastPreviewMesh(componentId, version, hash, mesh, summary.get_bounds(),
        summary.get_volume(), summary.get_triangleCount(), summary.get_skippedBrepOps(),
        summary.get_watertight() != 0));
    } catch (error:Exception) {
      return Err('PreparedManifoldGraph "$componentId" execution failed: ${error.message}');
    }
  }

  /** Mutate an `OP_EXTRUDE` op's height and origin in-place (zero allocations / zero re-parsing). */
  public function setExtrudeDepth(idx:Int, height:Float, ?origin:Vector):Bool {
    if (idx < 0 || idx >= ops.length || !Math.isFinite(height) || Math.abs(height) <= 1e-9) return false;
    final op = ops[idx];
    if (op.get_opcode() != OP_EXTRUDE) return false;
    op.set_p0(height);
    if (origin != null) op.set_a(Geometry.vec3(origin.x, origin.y, origin.z));
    return true;
  }

  /** Mutate an `OP_REVOLVE` op's sweep angle in degrees in-place. */
  public function setRevolveAngle(idx:Int, angleDeg:Float):Bool {
    if (idx < 0 || idx >= ops.length || !Math.isFinite(angleDeg) || angleDeg <= 1e-6 || angleDeg > 360.0) return false;
    final op = ops[idx];
    if (op.get_opcode() != OP_REVOLVE) return false;
    op.set_p0(angleDeg);
    return true;
  }

  /** Mutate an `OP_HOLE` op's radius and optional blind depth in-place. */
  public function setHoleParams(idx:Int, radiusMm:Float, ?depthMm:Float):Bool {
    if (idx < 0 || idx >= ops.length || !Math.isFinite(radiusMm) || radiusMm <= 1e-6) return false;
    final op = ops[idx];
    if (op.get_opcode() != OP_HOLE) return false;
    op.set_p2(radiusMm);
    if (depthMm != null && Math.isFinite(depthMm) && depthMm > 1e-6) op.set_p1(depthMm);
    return true;
  }

  /** Mutate an `OP_LINEAR_PATTERN` op's step vector in-place. */
  public function setLinearPatternStep(idx:Int, step:Vector):Bool {
    if (idx < 0 || idx >= ops.length) return false;
    final op = ops[idx];
    if (op.get_opcode() != OP_LINEAR_PATTERN) return false;
    op.set_a(Geometry.vec3(step.x, step.y, step.z));
    return true;
  }

  /** Mutate an `OP_CIRCULAR_PATTERN` op's orbital radius in-place. */
  public function setCircularPatternRadius(idx:Int, radiusMm:Float):Bool {
    if (idx < 0 || idx >= ops.length || !Math.isFinite(radiusMm) || radiusMm < 0.0) return false;
    final op = ops[idx];
    if (op.get_opcode() != OP_CIRCULAR_PATTERN) return false;
    op.set_p3(radiusMm);
    return true;
  }

  /** Extract flat POD vertex XYZ and triangle index arrays from a CadKit `Mesh` once at drag start. */
  public static function extractMeshBuffers(mesh:Mesh):Result<{xyz:Array<Float>, indices:Array<Int>}, String> {
    if (mesh.vertexCount < 4 || mesh.indexCount < 12 || (mesh.indexCount % 3) != 0)
      return Err("Parent mesh does not form a closed triangle solid");
    final xyz:Array<Float> = [];
    for (v in 0...mesh.vertexCount) {
      final off = v * 24;
      xyz.push(mesh.vertices.getDouble(off));
      xyz.push(mesh.vertices.getDouble(off + 8));
      xyz.push(mesh.vertices.getDouble(off + 16));
    }
    final indices:Array<Int> = [];
    for (i in 0...mesh.indexCount) {
      indices.push(mesh.indices.getInt32(i * 4));
    }
    return Ok({xyz: xyz, indices: indices});
  }

  /**
   * Build a 3-op O(1) prefix-cached Manifold graph `[OP_MESH_INPUT(0), OP_EXTRUDE(1), OP_FUSE/CUT(2)]`
   * for live-dragging a pad or pocket on top of ANY frozen upstream parent solid (including solids
   * with fillets, chamfers, shells, lofts, or sweeps).
   */
  public static function forPrefixExtrude(componentId:String, parentMesh:Mesh, profile:LoweredProfile2D,
      amountMm:Float, isCut:Bool, reversed:Bool = false, symmetric:Bool = false):Result<PreparedManifoldGraph, String> {
    if (profile.outer.length < 3 || !Math.isFinite(amountMm) || amountMm <= 1e-6)
      return Err("Prefix extrude requires a valid polygonal profile and positive depth");
    final buffers = try extractMeshBuffers(parentMesh);
    final profileXy:Array<Float> = [];
    final profileLoopCounts:Array<Int> = [];
    for (pt in profile.outer) {
      profileXy.push(pt.x);
      profileXy.push(pt.y);
    }
    profileLoopCounts.push(profile.outer.length);
    for (holeLoop in profile.holes) {
      if (holeLoop.length < 3) continue;
      for (pt in holeLoop) {
        profileXy.push(pt.x);
        profileXy.push(pt.y);
      }
      profileLoopCounts.push(holeLoop.length);
    }

    final plane = profile.plane;
    final planeOrigin = Vector(plane.ox, plane.oy, plane.oz);
    final planeNormal = Vector(plane.nx, plane.ny, plane.nz);
    final sign = (isCut ? -1.0 : 1.0) * (reversed ? -1.0 : 1.0);
    final nudge = isCut ? 0.02 : 0.01;
    final origin = symmetric
      ? planeOrigin.add(planeNormal.scale(-amountMm * 0.5))
      : planeOrigin.add(planeNormal.scale(-sign * nudge));
    final totalHeight = symmetric ? amountMm : (amountMm + nudge) * sign;

    final opParent = CadKit.FeatureOp();
    opParent.set_opcode(OP_MESH_INPUT);
    opParent.set_flags(0);
    opParent.set_target(NO_INPUT);
    opParent.set_tool(NO_INPUT);

    final opTool = CadKit.FeatureOp();
    opTool.set_opcode(OP_EXTRUDE);
    opTool.set_flags(0);
    opTool.set_target(NO_INPUT);
    opTool.set_tool(NO_INPUT);
    opTool.set_a(Geometry.vec3(origin.x, origin.y, origin.z));
    opTool.set_b(Geometry.vec3(plane.xx, plane.xy, plane.xz));
    opTool.set_c(Geometry.vec3(plane.nx, plane.ny, plane.nz));
    opTool.set_p0(totalHeight);
    opTool.set_profileLoopOffset(0);
    opTool.set_profileLoopCount(profileLoopCounts.length);

    final opBool = CadKit.FeatureOp();
    opBool.set_opcode(isCut ? OP_CUT : OP_FUSE);
    opBool.set_flags(0);
    opBool.set_target(0);
    opBool.set_tool(1);

    final idToOp = ["parent" => 0, "tool" => 1, "result" => 2];
    final profileLoops:Array<CadKit.FeatureProfileLoop> = [];
    for (count in profileLoopCounts) {
      final lp = CadKit.FeatureProfileLoop();
      lp.set_vertexCount(count);
      lp.set_reserved(0);
      lp.set_stationZ(0.0);
      profileLoops.push(lp);
    }
    return Ok(PreparedManifoldGraph({
      componentId: componentId,
      version: "preview",
      hash: componentId + ":prefix",
      ops: [opParent, opTool, opBool],
      idToOpIndex: idToOp,
      profileXy: profileXy,
      profileLoops: profileLoops,
      pathXyz: [],
      inputMeshXyz: buffers.xyz,
      inputMeshIndices: buffers.indices,
      outputOpIndex: 2,
      flags: 0
    }));
  }

  /**
   * Build a 2-op O(1) prefix-cached Manifold graph `[OP_MESH_INPUT(0), OP_HOLE(target=0)]` for
   * live-dragging a hole diameter/depth on top of ANY frozen upstream parent solid.
   */
  public static function forPrefixHole(componentId:String, parentMesh:Mesh, origin:Vector, drillAxis:Vector,
      radiusMm:Float, depthMm:Float):Result<PreparedManifoldGraph, String> {
    if (!Math.isFinite(radiusMm) || radiusMm <= 1e-6 || !Math.isFinite(depthMm) || depthMm <= 1e-6)
      return Err("Prefix hole requires positive radius and depth");
    final buffers = try extractMeshBuffers(parentMesh);
    final opParent = CadKit.FeatureOp();
    opParent.set_opcode(OP_MESH_INPUT);
    opParent.set_flags(0);
    opParent.set_target(NO_INPUT);
    opParent.set_tool(NO_INPUT);

    final opHole = CadKit.FeatureOp();
    opHole.set_opcode(OP_HOLE);
    opHole.set_flags(0);
    opHole.set_target(0);
    opHole.set_tool(NO_INPUT);
    opHole.set_a(Geometry.vec3(origin.x, origin.y, origin.z));
    opHole.set_b(Geometry.vec3(drillAxis.x, drillAxis.y, drillAxis.z));
    opHole.set_p0(0.0);
    opHole.set_p1(depthMm);
    opHole.set_p2(radiusMm);

    final idToOp = ["parent" => 0, "hole" => 1];
    return Ok(PreparedManifoldGraph({
      componentId: componentId,
      version: "preview",
      hash: componentId + ":prefix-hole",
      ops: [opParent, opHole],
      idToOpIndex: idToOp,
      profileXy: [],
      profileLoops: [],
      pathXyz: [],
      inputMeshXyz: buffers.xyz,
      inputMeshIndices: buffers.indices,
      outputOpIndex: 1,
      flags: 0
    }));
  }
}
