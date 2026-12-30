package materia.component.commands;

import materia.cad.Mesh;
import materia.cad.commands.CadExportHelpers;
import materia.cad.parametric.BlueprintCompiler.CompiledBlueprint;
import materia.component.Blueprint.BlueprintPose;
import materia.image.ShadedMeshPrimitives;
import materia.image.ShadedMeshPrimitives.ShadedMaterialStyle;
import materia.image.ShadedMeshRenderer.ShadedMeshItem;
import materia.image.ShadedMeshRenderer.ShadedMeshRenderBackend;
import materia.image.ShadedMeshRenderer.ShadedRenderOptions;
import materia.project.authoring.AssemblyMassEvaluator;
import materia.project.authoring.ComponentAssembly.EvaluatedAssembly;
import std.fs.Files;

/** One labeled kinematic pose in a motion-sweep or cycle-simulation keyframe filmstrip. */
typedef BlueprintMotionKeyframe = {
  final label:String;
  final poses:Map<String, BlueprintPose>;
  final clashingIds:Null<Array<String>>;
}

/** Options controlling a horizontal multi-keyframe filmstrip PNG render. */
typedef BlueprintMotionRenderOptions = {
  final ?width:Int;
  final ?height:Int;
  final ?views:Array<String>;
  final ?azimuthDeg:Float;
  final ?elevationDeg:Float;
  final ?showEdges:Bool;
  final ?showAxes:Bool;
  final ?background:String;
  final ?backend:String;
  final ?perspective:Bool;
  final ?showGrid:Bool;
}

/** Summary metadata returned after writing a keyframe filmstrip PNG. */
typedef BlueprintMotionRenderResult = {
  final byteSize:Int;
  final width:Int;
  final height:Int;
  final views:Array<String>;
  final triangleCount:Int;
  final bodyCount:Int;
  final frameCount:Int;
}

private typedef LocalBox = {
  final minX:Float;
  final minY:Float;
  final minZ:Float;
  final maxX:Float;
  final maxY:Float;
  final maxZ:Float;
}

/**
 * Pure-data + OCCT filmstrip builder turning sampled kinematic poses into a single side-by-side
 * shaded 3D stage rendered in one GPU/CPU pass with locked framing, identical scale and lighting,
 * and alert-red clash highlighting.
 */
class BlueprintMotionRender {
  static inline final FRAME_SPACING_FACTOR:Float = 1.35;
  static inline final CLASH_R:Float = 0.88;
  static inline final CLASH_G:Float = 0.18;
  static inline final CLASH_B:Float = 0.16;

  @:borrowed static function lookupCompiled(compiledOf:(String) -> Null<CompiledBlueprint>,
      id:String):Null<CompiledBlueprint> return compiledOf(id);

  /**
   * Build `ShadedMeshItem`s for `keyframes` laid out side-by-side along `+X` with one shared
   * world bounding box (locked scale) and thin base pads underneath each frame slot.
   * Each unique blueprint content hash is tessellated once.
   */
  public static function buildFilmstripItems(assembly:EvaluatedAssembly,
      compiledOf:(String) -> Null<CompiledBlueprint>,
      keyframes:Array<BlueprintMotionKeyframe>):Result<{
        items:Array<ShadedMeshItem>,
        frameCount:Int
      }, String> {
    if (assembly.resolved.length == 0) {
      return Err('Assembly "${assembly.name}" has no resolved occurrences to render');
    }
    if (keyframes.length == 0) {
      return Err("Filmstrip render requires at least one keyframe");
    }

    final tessByHash = Map<String, Mesh>();
    final localBoundsByHash = Map<String, LocalBox>();
    final paletteByComponent = Map<String, Int>();
    var nextPaletteIndex = 0;
    final occMeshes:Array<{
      occ:materia.project.authoring.ComponentAssembly.ResolvedOccurrence,
      mesh:Mesh,
      bounds:LocalBox,
      colorIdx:Int,
      materialId:Null<String>
    }> = [];

    try {
      for (occ in assembly.resolved) {
        final compiled = lookupCompiled(compiledOf, occ.id);
        if (compiled == null) {
          return Err('Occurrence #${occ.id} ("${occ.componentId}") has no compiled OCCT shape');
        }
        var localMesh = tessByHash.get(compiled.blueprintHash);
        var localBox = localBoundsByHash.get(compiled.blueprintHash);
        if (localMesh == null || localBox == null) {
          localMesh = compiled.part.shape.tessellate(BlueprintAssemblyExport.DEFAULT_DRAWING_LINEAR_DEFLECTION_MM,
            BlueprintAssemblyExport.DEFAULT_DRAWING_ANGULAR_DEFLECTION_RAD);
          if (localMesh.vertexCount <= 0 || localMesh.indexCount < 3) {
            return Err('Occurrence #${occ.id} produced an empty tessellation');
          }
          localBox = computeLocalBox(localMesh);
          tessByHash.set(compiled.blueprintHash, localMesh);
          localBoundsByHash.set(compiled.blueprintHash, localBox);
        }
        final existingIdx = paletteByComponent.get(occ.componentId);
        final colorIdx = if (existingIdx != null) {
          existingIdx;
        } else {
          final assigned = nextPaletteIndex;
          nextPaletteIndex++;
          paletteByComponent.set(occ.componentId, assigned);
          assigned;
        };
        occMeshes.push({
          occ: occ,
          mesh: localMesh,
          bounds: localBox,
          colorIdx: colorIdx,
          materialId: AssemblyMassEvaluator.authoredMaterial(occ.blueprint, occ.resolvedInputs)
        });
      }

      // Compute one shared world bounding box across all keyframes so framing & spacing stay locked.
      var minX = Math.POSITIVE_INFINITY;
      var minY = Math.POSITIVE_INFINITY;
      var minZ = Math.POSITIVE_INFINITY;
      var maxX = Math.NEGATIVE_INFINITY;
      var maxY = Math.NEGATIVE_INFINITY;
      var maxZ = Math.NEGATIVE_INFINITY;
      for (kf in keyframes) {
        for (entry in occMeshes) {
          final pose = kf.poses.get(entry.occ.id) ?? entry.occ.pose;
          final b = entry.bounds;
          for (corner in 0...8) {
            final lx = (corner & 1) == 0 ? b.minX : b.maxX;
            final ly = (corner & 2) == 0 ? b.minY : b.maxY;
            final lz = (corner & 4) == 0 ? b.minZ : b.maxZ;
            final p = pose.transformPoint(lx, ly, lz);
            if (p.x < minX) minX = p.x;
            if (p.y < minY) minY = p.y;
            if (p.z < minZ) minZ = p.z;
            if (p.x > maxX) maxX = p.x;
            if (p.y > maxY) maxY = p.y;
            if (p.z > maxZ) maxZ = p.z;
          }
        }
      }
      if (!Math.isFinite(minX)) {
        return Err("Filmstrip keyframes produced empty bounds");
      }

      final spanX = Math.max(10.0, maxX - minX);
      final spanY = Math.max(10.0, maxY - minY);
      final spanZ = Math.max(10.0, maxZ - minZ);
      final stepX = spanX * FRAME_SPACING_FACTOR;
      final centerX = (minX + maxX) * 0.5;
      final centerY = (minY + maxY) * 0.5;
      final padHeight = Math.max(2.0, Math.min(8.0, spanZ * 0.015));
      final padMargin = Math.max(4.0, Math.min(spanX, spanY) * 0.04);

      final items:Array<ShadedMeshItem> = [];
      for (frameIdx in 0...keyframes.length) {
        final kf = keyframes[frameIdx];
        final offsetX = frameIdx * stepX;
        final clashing = Map<String, Bool>();
        final clashList = kf.clashingIds;
        if (clashList != null) {
          for (cid in clashList) clashing.set(cid, true);
        }
        var frameHasClash = false;

        for (entry in occMeshes) {
          final occ = entry.occ;
          final pose = kf.poses.get(occ.id) ?? occ.pose;
          final worldMesh = Mesh.mergeTransformed([{
            mesh: entry.mesh,
            ox: pose.ox + offsetX,
            oy: pose.oy,
            oz: pose.oz,
            xx: pose.xx,
            xy: pose.xy,
            xz: pose.xz,
            yx: pose.yx,
            yy: pose.yy,
            yz: pose.yz,
            zx: pose.zx,
            zy: pose.zy,
            zz: pose.zz
          }]).mesh;
          final label = '${kf.label}:${occ.label != "" ? occ.label : occ.id}';
          if (clashing.exists(occ.id)) {
            frameHasClash = true;
            items.push({
              label: label,
              vertices: worldMesh.vertices,
              normals: worldMesh.normals,
              indices: worldMesh.indices,
              edgeSegments: worldMesh.edgeSegments,
              vertexCount: worldMesh.vertexCount,
              indexCount: worldMesh.indexCount,
              r: CLASH_R,
              g: CLASH_G,
              b: CLASH_B,
              metallic: 0.15,
              roughness: 0.45
            });
          } else {
            items.push(CadExportHelpers.meshToShadedItem(label, worldMesh, entry.materialId, entry.colorIdx));
          }
        }

        // Thin base pad under each keyframe slot (alert-tinted when any occurrence clashes).
        final padStyle:ShadedMaterialStyle = frameHasClash
          ? {r: 0.88, g: 0.34, b: 0.32, metallic: 0.0, roughness: 0.85}
          : {r: 0.78, g: 0.81, b: 0.86, metallic: 0.05, roughness: 0.82};
        items.push(ShadedMeshPrimitives.box('frame-pad:${kf.label}', {
          cx: centerX + offsetX,
          cy: centerY,
          cz: minZ - padHeight * 0.5,
          hx: spanX * 0.5 + padMargin,
          hy: spanY * 0.5 + padMargin,
          hz: padHeight * 0.5
        }, padStyle));
      }

      return Ok({items: items, frameCount: keyframes.length});
    } catch (error:Exception) {
      return Err('Filmstrip tessellation failed: ${error.message}');
    }
  }

  /** Render `keyframes` side-by-side in a single GPU/CPU pass and write the PNG atomically to `outputPath`. */
  public static function renderFilmstripPng(assembly:EvaluatedAssembly,
      compiledOf:(String) -> Null<CompiledBlueprint>,
      keyframes:Array<BlueprintMotionKeyframe>, outputPath:String,
      ?options:BlueprintMotionRenderOptions,
      ?backend:ShadedMeshRenderBackend):Result<BlueprintMotionRenderResult, String> {
    final built = try buildFilmstripItems(assembly, compiledOf, keyframes);
    _ = try BlueprintAssemblyExport.ensureParentDirectory(outputPath);

    final defaultWidth:Int = Math.max(960, Math.min(2048, 320 * built.frameCount)).toInt();
    final defaultViews:Null<Array<String>> = if (options?.views != null) {
      options?.views;
    } else if (options?.azimuthDeg == null && options?.elevationDeg == null) {
      ["iso"];
    } else {
      null;
    };
    final renderOpts:ShadedRenderOptions = {
      width: options?.width ?? defaultWidth,
      height: options?.height ?? 480,
      views: defaultViews,
      azimuthDeg: options?.azimuthDeg,
      elevationDeg: options?.elevationDeg,
      showEdges: options?.showEdges,
      showAxes: options?.showAxes ?? false,
      background: options?.background,
      backend: options?.backend,
      perspective: options?.perspective,
      showGrid: options?.showGrid
    };

    final rendered = try CadExportHelpers.renderShadedViewsPng(built.items, renderOpts, backend);
    if (Files.writeAtomic(outputPath, rendered.png) is Err(error)) {
      return Err('Could not write filmstrip PNG "$outputPath": ${error.describe()}');
    }
    return Ok({
      byteSize: rendered.png.length,
      width: rendered.width,
      height: rendered.height,
      views: rendered.views,
      triangleCount: rendered.triangleCount,
      bodyCount: rendered.bodyCount,
      frameCount: built.frameCount
    });
  }

  static function computeLocalBox(mesh:Mesh):LocalBox {
    var minX = Math.POSITIVE_INFINITY;
    var minY = Math.POSITIVE_INFINITY;
    var minZ = Math.POSITIVE_INFINITY;
    var maxX = Math.NEGATIVE_INFINITY;
    var maxY = Math.NEGATIVE_INFINITY;
    var maxZ = Math.NEGATIVE_INFINITY;
    for (v in 0...mesh.vertexCount) {
      final vx = mesh.vertices.getDouble(v * 24);
      final vy = mesh.vertices.getDouble(v * 24 + 8);
      final vz = mesh.vertices.getDouble(v * 24 + 16);
      if (vx < minX) minX = vx;
      if (vy < minY) minY = vy;
      if (vz < minZ) minZ = vz;
      if (vx > maxX) maxX = vx;
      if (vy > maxY) maxY = vy;
      if (vz > maxZ) maxZ = vz;
    }
    return {
      minX: minX,
      minY: minY,
      minZ: minZ,
      maxX: maxX,
      maxY: maxY,
      maxZ: maxZ
    };
  }
}
