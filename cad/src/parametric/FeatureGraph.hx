package materia.cad.parametric;

import materia.cad.Geometry;
import materia.cad.Mesh;
import materia.cad.Shape;
import materia.cad.ir.FeatureGraphProgram;
import materia.cad.ir.FeatureGraphProgram.FeatureGraphImportedMesh;
import materia.cad.ir.FeatureGraphProgram.FeatureGraphProgramData;
import materia.component.Blueprint.BlueprintFeature;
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

/** The part of a `MarshaledFeatureGraph` that a Manifold run reads. */
typedef ManifoldGraphBuffers = {
  ops:Array<CadKit.FeatureOp>,
  profileXy:Array<Float>,
  profileLoops:Array<CadKit.FeatureProfileLoop>,
  pathXyz:Array<Float>,
  inputMeshXyz:Array<Float>,
  inputMeshIndices:Array<Int>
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

/** How a `ManifoldPreviewSession` runs a program. */
typedef ManifoldPreviewOptions = {
  /** The op whose solid to mesh; by default the program's own output. */
  ?outputOpIndex:Int,
  /** Segments per circle; by default what `flags` asks for, or 64. */
  ?circularSegments:Int,
  /** `FeatureGraph.LOD_PREVIEW`, `LOD_QUALITY` and `STRICT_BREP_OPS`, combined. */
  ?flags:Int
}

/** A Manifold mesh that knows which op made each of its faces, and how much of its run was reused. */
struct ManifoldPreview {
  public final mesh:Mesh;
  public final bounds:CadKit.Bounds;
  public final volume:Float;
  public final triangleCount:Int;
  public final skippedBrepOps:Int;
  public final watertight:Bool;
  public final reusedOps:Int;
  public final executedOps:Int;
  /** The op that made each face, by the position of the face in `mesh.faceRanges`. */
  public final faceOpMap:Array<Int>;

  /** The op that made face `faceIndex`, or -1 when there is no such face. */
  public function faceOpIndexForFace(faceIndex:Int):Int
    return faceIndex >= 0 && faceIndex < faceOpMap.length ? faceOpMap[faceIndex] : -1;

  /** The id of the feature of `program` that made face `faceIndex`. */
  public function featureIdForFace(program:FeatureGraphProgramData, faceIndex:Int):Null<String>
    return FeatureGraph.featureIdForOp(program.idToOpIndex, faceOpIndexForFace(faceIndex));

  /** The face that triangle `triangle` of the mesh belongs to, or -1. */
  public function faceForTriangle(triangle:Int):Int {
    // The ranges follow each other through the index stream.
    var low = 0;
    var high = mesh.faceRanges.length - 1;
    while (low <= high) {
      final middle = (low + high) >> 1;
      final range = mesh.faceRanges[middle];
      if (triangle * 3 < range.firstIndex) {
        high = middle - 1;
      } else if (triangle * 3 >= range.firstIndex + range.indexCount) {
        low = middle + 1;
      } else {
        return middle;
      }
    }
    return -1;
  }
}

/**
 * Meshes a program on Manifold over and over while it is edited. Each run executes only the ops from the first
 * changed one on, and gives exactly the mesh a run from scratch would. Runs may come from any thread.
 */
class ManifoldPreviewSession implements std.Disposable {
  final cache:CadKit.OwnedManifoldCacheHandle;

  public function new() {
    cache = CadKit.manifoldCacheCreateChecked();
  }

  /** Mesh `program`, reusing what the last run that succeeded has in common with it. */
  public function execute(program:FeatureGraphProgramData,
      ?options:ManifoldPreviewOptions):Result<ManifoldPreview, String> {
    try {
      return Ok(run(FeatureGraph.marshal(program), options?.outputOpIndex ?? program.outputOpIndex,
        options?.circularSegments ?? 0, options?.flags ?? 0));
    } catch (error:Exception) {
      return Err('FeatureGraph preview failed: ${error.message}');
    }
  }

  /** `execute` for a program in native form. Throws on a native error. */
  internal function run(graph:ManifoldGraphBuffers, outputOpIndex:Int, circularSegments:Int,
      flags:Int):ManifoldPreview {
    final options = CadKit.FeatureMeshOptions();
    options.set_outputOpIndex(outputOpIndex);
    options.set_flags(flags | FeatureGraph.FACE_OP_IDS);
    options.set_circularSegments(circularSegments);
    options.set_reserved(0);
    final out = CadKit.featureGraphExecuteManifoldCachedChecked(cache.borrow(), graph.ops, graph.profileXy,
      graph.profileLoops, graph.pathXyz, graph.inputMeshXyz, graph.inputMeshIndices, options);
    defer out.out_mesh.close();
    final byOp = Mesh.fromNativeHandle(out.out_mesh.borrow());
    final summary = out.out_result.get_summary();
    final stats = out.out_result.get_stats();
    return ManifoldPreview(byOp.withNumberedFaces(), summary.get_bounds(), summary.get_volume(),
      summary.get_triangleCount(), summary.get_skippedBrepOps(), summary.get_watertight() != 0,
      stats.get_reusedOps(), stats.get_executedOps(), [for (range in byOp.faceRanges) range.faceIndex]);
  }

  /** Free what is held for the next run. The session can still be used. */
  public function clear():Void CadKit.manifoldCacheClearChecked(cache.borrow());

  public function close():Void cache.close();

  public function dispose():Void close();
}

/** Runs `FeatureGraph` programs on the native OCCT and Manifold backends. */
class FeatureGraph {
  /** Fail on a fillet, chamfer, shell or draft the mesh backend cannot do, instead of leaving it out. */
  public static inline final STRICT_BREP_OPS = 2;
  /** 20 segments per circle, for a mesh that is replaced while dragging. */
  public static inline final LOD_PREVIEW = 4;
  /** 48 segments per circle. */
  public static inline final LOD_QUALITY = 8;
  internal static inline final FACE_OP_IDS = 16;

  /**
   * The id of the feature that op `opIndex` belongs to, given the last op of each feature. A feature's ops are
   * in a row, so it is the first one to end at the op or after it.
   */
  public static function featureIdForOp(idToOpIndex:Map<String, Int>, opIndex:Int):Null<String> {
    if (opIndex < 0) return null;
    var found:Null<String> = null;
    var foundEnd = -1;
    for (id => end in idToOpIndex) {
      if (end < opIndex || (found != null && end >= foundEnd)) continue;
      found = id;
      foundEnd = end;
    }
    return found;
  }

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

  /** Run `program` once on OCCT and keep the solid of every feature, so that a later run can continue from any. */
  public static function executeCheckpointed(program:FeatureGraphProgramData, ownerLabel:String = "FeatureGraph",
      ?importedShapes:Map<String, Shape>):Result<MultiBodyShapes, String>
    return executeMultiBody(program, ownerLabel, [for (id in program.idToOpIndex.keys()) id], importedShapes);

  /** Run `feature`, which works on the feature `INPUT_ID`, on `solid`. Its ID is the tag of the names it makes. */
  @:owned internal static function executeOn(solid:Shape, feature:BlueprintFeature):Shape {
    final input = BlueprintFeature(INPUT_ID, "import_mesh", [
      "meshIndex" => Number(0.0, ""),
      "keep_names" => Boolean(true)
    ]);
    final result = switch runOn(solid, [input, feature]) {
      case Ok(made): made;
      case Err(reason): throw ParametricError(reason);
    };
    defer result.close();
    final made = result.feature(feature.id) ?? throw ParametricError('"${feature.id}" made no solid');
    return made.cloneShape();
  }

  static function runOn(solid:Shape, features:Array<BlueprintFeature>):Result<MultiBodyShapes, String> {
    final program = try FeatureGraphProgram.fromFeatures(features, 0, "", null, "Feature",
      [FeatureGraphImportedMesh(INPUT_ID, [], [])]);
    return executeCheckpointed(program, "Feature", [INPUT_ID => solid]);
  }

  internal static inline final INPUT_ID = "input";

  /** Mesh each body of `program` on Manifold, running the ops they share once. `circularSegments` of 0 uses 64. */
  public static function executeMultiBodyMesh(program:FeatureGraphProgramData, circularSegments:Int = 0,
      strictBrepOps:Bool = false):Result<Map<String, ManifoldSolid>, String> {
    final built = marshal(program);
    final flags = strictBrepOps ? STRICT_BREP_OPS : 0;
    final session = ManifoldPreviewSession();
    defer session.close();
    final solids = Map<String, ManifoldSolid>();
    for (name => index in program.bodyOutputs) {
      try {
        final out = session.run(built, index, circularSegments, flags);
        solids.set(name, ManifoldSolid(out.mesh, out.bounds, out.volume, out.triangleCount, out.skippedBrepOps,
          out.watertight));
      } catch (error:Exception) {
        return Err('FeatureGraph body "$name" mesh failed: ${error.message}');
      }
    }
    return Ok(solids);
  }

  /** Mesh the solid of op `outputOpIndex`, or every unused solid together for -1. Throws on a native error. */
  internal static function executeManifold(built:MarshaledFeatureGraph, outputOpIndex:Int, circularSegments:Int,
      strictBrepOps:Bool):ManifoldSolid {
    final flags = strictBrepOps ? STRICT_BREP_OPS : 0;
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
      if (opData.opcode == materia.cad.ir.FeatureGraphProgram.FeatureGraphOpCode.IMPORT_MESH) {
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
      tags.push([opData.tag].concat([for (field in opData.tagFields) field]).join("\t"));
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
