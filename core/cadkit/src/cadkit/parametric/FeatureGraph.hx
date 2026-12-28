package cadkit.parametric;

import cadkit.Geometry;
import cadkit.Mesh;
import cadkit.Shape;
import cadkit.ir.FeatureGraphProgram.FeatureGraphImportedMesh;
import cadkit.ir.FeatureGraphProgram.FeatureGraphProgramData;
import std.collections.ReadonlyArray;

/** A `FeatureGraphProgramData` in the arrays the native backends take. */
typedef MarshaledFeatureGraph = {
  ops:Array<CadKit.FeatureOp>,
  profileXy:Array<Float>,
  profileLoops:Array<CadKit.FeatureProfileLoop>,
  pathXyz:Array<Float>,
  inputMeshXyz:Array<Float>,
  inputMeshIndices:Array<Int>,
  tags:Array<String>,
  idToOpIndex:Map<String, Int>,
  consumed:Map<Int, Bool>,
  outputOpIndex:Int
}

/** The solids of a multi-body program and of the features a caller asked for, which this owns. */
class MultiBodyShapes implements std.Disposable {
  internal function new(final program:FeatureGraphProgramData, final shapesByOp:Map<Int, Shape>) {}

  /** The solid of body `name`. */
  public function body(name:String):Null<Shape> return at(program.bodyOutputs.get(name));

  /** The solid as feature `id` left it. */
  public function feature(id:String):Null<Shape> return at(program.idToOpIndex.get(id));

  function at(index:Null<Int>):Null<Shape> return index == null ? null : shapesByOp.get(index);

  public function close():Void {
    for (shape in shapesByOp) shape.close();
  }

  public function dispose():Void close();
}

/** One solid of a program as the Manifold backend meshes it. */
struct ManifoldSolid {
  public final mesh:Mesh;
  public final bounds:CadKit.Bounds;
  public final volume:Float;
  public final triangleCount:Int;
  public final skippedBrepOps:Int;
  public final watertight:Bool;
}

/** Runs `FeatureGraph` programs on the native OCCT and Manifold backends. */
class FeatureGraph {
  internal static inline final FLAG_STRICT_BREP_OPS = 2;

  /**
   * Run `program` once on OCCT and return the solid of each of its bodies, and of the features `featureIds`, with
   * their persistent element names. `importedShapes` has the imported solids by key; without it imports are meshes.
   */
  public static function executeMultiBody(program:FeatureGraphProgramData, ownerLabel:String = "FeatureGraph",
      ?featureIds:ReadonlyArray<String>,
      ?importedShapes:Map<String, Shape>):Result<MultiBodyShapes, String> {
    final bodyNames = [for (name in program.bodyOutputs.keys()) name];
    final indices:Array<Int> = [];
    for (name in bodyNames) {
      final index = program.bodyOutputs.get(name);
      if (index != null && !indices.contains(index)) indices.push(index);
    }
    if (indices.length == 0) return Err('FeatureGraph "$ownerLabel" has no bodies');
    for (id in featureIds ?? []) {
      final index = program.idToOpIndex.get(id);
      if (index != null && !indices.contains(index)) indices.push(index);
    }

    final useImportedShapes = importedShapes != null && program.importedMeshes.length > 0;
    final refs = if (useImportedShapes && importedShapes != null) {
      try importRefs(ownerLabel, program.importedMeshes, importedShapes);
    } else {
      [];
    };
    final shapesByOp = Map<Int, Shape>();
    final result = MultiBodyShapes(program, shapesByOp);
    var committed = false;
    defer {
      if (!committed) result.close();
    }
    try {
      final batch = executeBatch(marshal(program, useImportedShapes), refs, indices[0], indices.slice(1));
      defer batch.close();
      shapesByOp.set(indices[0], Shape.fromOwnedHandle(CadKit.featureBatchResultShapeChecked(batch.borrow())));
      for (i in 1...indices.length) {
        shapesByOp.set(indices[i],
          Shape.fromOwnedHandle(CadKit.featureBatchExportShapeAtChecked(batch.borrow(), i - 1)));
      }
    } catch (error:Exception) {
      return Err('FeatureGraph "$ownerLabel" compile failed: ${error.message}');
    }
    for (name in bodyNames) {
      final solid = result.body(name);
      if (solid == null || solid.subshapeCount(CadKit.ShapeKind.Solid) == 0)
        return Err('FeatureGraph "$ownerLabel" body "$name" has no solid');
    }
    committed = true;
    return Ok(result);
  }

  /** Mesh each body of `program` on Manifold. `circularSegments` of 0 uses the default 64. */
  public static function executeMultiBodyMesh(program:FeatureGraphProgramData, circularSegments:Int = 0,
      strictBrepOps:Bool = false):Result<Map<String, ManifoldSolid>, String> {
    final built = marshal(program);
    final solids = Map<String, ManifoldSolid>();
    for (name => index in program.bodyOutputs) {
      try {
        solids.set(name, executeManifold(built, index, circularSegments, strictBrepOps));
      } catch (error:Exception) {
        return Err('FeatureGraph body "$name" mesh failed: ${error.message}');
      }
    }
    return Ok(solids);
  }

  /** Mesh the solid of op `outputOpIndex`, or every unused solid together for -1. Throws on a native error. */
  internal static function executeManifold(built:MarshaledFeatureGraph, outputOpIndex:Int, circularSegments:Int,
      strictBrepOps:Bool):ManifoldSolid {
    final flags = strictBrepOps ? FLAG_STRICT_BREP_OPS : 0;
    if (built.inputMeshXyz.length > 0 && built.inputMeshIndices.length > 0) {
      final opts = CadKit.FeatureMeshOptions();
      opts.set_outputOpIndex(outputOpIndex);
      opts.set_flags(flags);
      opts.set_circularSegments(circularSegments);
      opts.set_reserved(0);
      final out = CadKit.featureGraphExecuteManifoldMeshWithInputsChecked(built.ops, built.profileXy,
        built.profileLoops, built.pathXyz, built.inputMeshXyz, built.inputMeshIndices, opts);
      defer out.out_mesh.close();
      return manifoldSolid(out.out_mesh.borrow(), out.out_summary);
    }
    if (built.profileLoops.length == 0 && built.pathXyz.length == 0) {
      final out = CadKit.featureGraphExecuteManifoldMeshChecked(built.ops, outputOpIndex, flags, circularSegments);
      defer out.out_mesh.close();
      return manifoldSolid(out.out_mesh.borrow(), out.out_summary);
    }
    final out = CadKit.featureGraphExecuteManifoldMeshWithProfilesChecked(built.ops, built.profileXy,
      built.profileLoops, built.pathXyz, outputOpIndex, flags, circularSegments);
    defer out.out_mesh.close();
    return manifoldSolid(out.out_mesh.borrow(), out.out_summary);
  }

  static function manifoldSolid(mesh:CadKit.MeshHandle, summary:CadKit.FeatureMeshSummary):ManifoldSolid {
    return ManifoldSolid(Mesh.fromNativeHandle(mesh), summary.get_bounds(), summary.get_volume(),
      summary.get_triangleCount(), summary.get_skippedBrepOps(), summary.get_watertight() != 0);
  }

  /** References to the imported solids of a program, in the order its ops number them. */
  internal static function importRefs(ownerLabel:String, importedMeshes:ReadonlyArray<FeatureGraphImportedMesh>,
      importedShapes:Map<String, Shape>):Result<Array<CadKit.ShapeRef>, String> {
    final refs:Array<CadKit.ShapeRef> = [];
    for (item in importedMeshes) {
      final shape = importedShapes.get(item.sha256);
      if (shape == null) return Err('FeatureGraph "$ownerLabel" missing imported OCCT shape for "${item.sha256}"');
      final ref = CadKit.ShapeRef();
      ref.set_shape(shape.borrowHandle());
      refs.push(ref);
    }
    return Ok(refs);
  }

  /** Run a program once on OCCT, keeping the shapes of ops `exportIndices` too. Throws on a native error. */
  internal static function executeBatch(built:MarshaledFeatureGraph, importRefs:Array<CadKit.ShapeRef>,
      outputOpIndex:Int, exportIndices:Array<Int>) {
    final featureTags = built.tags.join("\n");
    return if (importRefs.length > 0) {
      CadKit.featureGraphExecuteBatchWithInputsChecked(built.ops, built.profileXy, built.profileLoops, built.pathXyz,
        importRefs, featureTags, outputOpIndex, 0, exportIndices);
    } else if (built.profileLoops.length > 0 || built.pathXyz.length > 0) {
      CadKit.featureGraphExecuteBatchWithProfilesChecked(built.ops, built.profileXy, built.profileLoops,
        built.pathXyz, featureTags, outputOpIndex, 0, exportIndices);
    } else {
      CadKit.featureGraphExecuteBatchChecked(built.ops, featureTags, outputOpIndex, 0, exportIndices);
    };
  }

  /** Run `program` on OCCT for its one result. */
  internal static function executeShape(program:FeatureGraphProgramData):Shape {
    final built = marshal(program);
    final handle = if (built.profileLoops.length > 0 || built.pathXyz.length > 0) {
      CadKit.featureGraphExecuteWithProfilesChecked(built.ops, built.profileXy, built.profileLoops,
        built.pathXyz, "", built.outputOpIndex, 0);
    } else {
      CadKit.featureGraphExecuteChecked(built.ops, "", built.outputOpIndex, 0);
    };
    return Shape.fromOwnedHandle(handle);
  }

  /** The native form of `program`, with its imports as meshes or, for OCCT, as references to shapes. */
  internal static function marshal(program:FeatureGraphProgramData,
      useImportedShapes:Bool = false):MarshaledFeatureGraph {
    final inputMeshXyz:Array<Float> = [];
    final inputMeshIndices:Array<Int> = [];
    final meshSlices:Array<{xyzOffset:Int, vertexCount:Int, indexOffset:Int, indexCount:Int}> = [];
    if (!useImportedShapes) {
      for (m in program.importedMeshes) {
        final xyzOffset = inputMeshXyz.length;
        final indexOffset = inputMeshIndices.length;
        final vertCount = Math.floor(m.xyz.length / 3);
        for (v in m.xyz) inputMeshXyz.push(v);
        for (idx in m.indices) inputMeshIndices.push(idx);
        meshSlices.push({
          xyzOffset: xyzOffset,
          vertexCount: vertCount,
          indexOffset: indexOffset,
          indexCount: m.indices.length
        });
      }
    }

    final ops:Array<CadKit.FeatureOp> = [];
    final tags:Array<String> = [];
    for (opData in program.ops) {
      final op = CadKit.FeatureOp();
      op.set_opcode(opData.opcode);
      op.set_flags(opData.flags);
      op.set_target(opData.target);
      op.set_tool(opData.tool);
      op.set_a(Geometry.vec3(opData.ax, opData.ay, opData.az));
      op.set_b(Geometry.vec3(opData.bx, opData.by, opData.bz));
      op.set_c(Geometry.vec3(opData.cx, opData.cy, opData.cz));
      if (opData.opcode == cadkit.ir.FeatureGraphProgram.FeatureGraphOpCode.IMPORT_MESH) {
        if (useImportedShapes) {
          op.set_p0(opData.p0);
          op.set_p1(opData.p1);
          op.set_p2(0.0);
          op.set_p3(0.0);
          op.set_profileLoopOffset(0);
          op.set_profileLoopCount(0);
        } else {
          final meshIdx = Math.round(opData.p0);
          if (meshIdx >= 0 && meshIdx < meshSlices.length) {
            final slice = meshSlices[meshIdx];
            op.set_p0(slice.xyzOffset);
            op.set_p1(opData.p1);
            op.set_p2(slice.indexOffset);
            op.set_p3(0.0);
            op.set_profileLoopOffset(slice.vertexCount);
            op.set_profileLoopCount(slice.indexCount);
          } else {
            op.set_p0(opData.p0);
            op.set_p1(opData.p1);
            op.set_p2(opData.p2);
            op.set_p3(opData.p3);
            op.set_profileLoopOffset(opData.profileLoopOffset);
            op.set_profileLoopCount(opData.profileLoopCount);
          }
        }
      } else {
        op.set_p0(opData.p0);
        op.set_p1(opData.p1);
        op.set_p2(opData.p2);
        op.set_p3(opData.p3);
        op.set_profileLoopOffset(opData.profileLoopOffset);
        op.set_profileLoopCount(opData.profileLoopCount);
      }
      ops.push(op);
      tags.push(opData.tag);
    }
    final profileXy = [for (v in program.profileXy) v];
    final profileLoops:Array<CadKit.FeatureProfileLoop> = [];
    for (k in 0...program.profileLoopCounts.length) {
      final loop = CadKit.FeatureProfileLoop();
      loop.set_vertexCount(program.profileLoopCounts[k]);
      loop.set_reserved(0);
      loop.set_stationZ(k < program.profileLoopZ.length ? program.profileLoopZ[k] : 0.0);
      profileLoops.push(loop);
    }
    final pathXyz = [for (v in program.pathXyz) v];
    return {
      ops: ops,
      profileXy: profileXy,
      profileLoops: profileLoops,
      pathXyz: pathXyz,
      inputMeshXyz: inputMeshXyz,
      inputMeshIndices: inputMeshIndices,
      tags: tags,
      idToOpIndex: program.idToOpIndex,
      consumed: program.consumed,
      outputOpIndex: program.outputOpIndex
    };
  }
}
