package materia.component.commands;

import materia.cad.Mesh;
import materia.cad.commands.CadExportHelpers;
import materia.cad.parametric.BlueprintCompiler.CompiledBlueprint;
import materia.component.Blueprint.BlueprintPose;
import materia.image.ShadedMeshRenderer;
import materia.image.ShadedMeshRenderer.ShadedMeshItem;
import materia.image.ShadedMeshRenderer.ShadedMeshRenderBackend;
import materia.image.ShadedMeshRenderer.ShadedPanelFrame;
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

/**
 * Pure-data + OCCT filmstrip builder turning sampled kinematic poses into per-frame panel tiles
 * rendered with locked shared framing, identical camera angle and lighting, crisp panel dividers,
 * per-frame keyframe labels, and alert-red clash highlighting.
 */
class BlueprintMotionRender {
  static inline final CLASH_R:Float = 0.88;
  static inline final CLASH_G:Float = 0.18;
  static inline final CLASH_B:Float = 0.16;

  @:borrowed static function lookupCompiled(compiledOf:(String) -> Null<CompiledBlueprint>,
      id:String):Null<CompiledBlueprint> return compiledOf(id);

  /**
   * Build un-offset per-frame `ShadedPanelFrame`s for `keyframes`, with clashing occurrences
   * highlighted in alert red and `" [CLASH]"` appended to clashing frame labels.
   * Each unique blueprint content hash is tessellated once.
   */
  public static function buildFilmstripFrames(assembly:EvaluatedAssembly,
      compiledOf:(String) -> Null<CompiledBlueprint>,
      keyframes:Array<BlueprintMotionKeyframe>):Result<Array<ShadedPanelFrame>, String> {
    if (assembly.resolved.length == 0) {
      return Err('Assembly "${assembly.name}" has no resolved occurrences to render');
    }
    if (keyframes.length == 0) {
      return Err("Filmstrip render requires at least one keyframe");
    }

    final tessByHash = Map<String, Mesh>();
    final paletteByComponent = Map<String, Int>();
    var nextPaletteIndex = 0;
    final occMeshes:Array<{
      occ:materia.project.authoring.ComponentAssembly.ResolvedOccurrence,
      mesh:Mesh,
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
        if (localMesh == null) {
          localMesh = compiled.part.shape.tessellate(BlueprintAssemblyExport.DEFAULT_DRAWING_LINEAR_DEFLECTION_MM,
            BlueprintAssemblyExport.DEFAULT_DRAWING_ANGULAR_DEFLECTION_RAD);
          if (localMesh.vertexCount <= 0 || localMesh.indexCount < 3) {
            return Err('Occurrence #${occ.id} produced an empty tessellation');
          }
          tessByHash.set(compiled.blueprintHash, localMesh);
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
          colorIdx: colorIdx,
          materialId: AssemblyMassEvaluator.authoredMaterial(occ.blueprint, occ.resolvedInputs)
        });
      }

      final frames:Array<ShadedPanelFrame> = [];
      for (kf in keyframes) {
        final clashing = Map<String, Bool>();
        final clashList = kf.clashingIds;
        if (clashList != null) {
          for (cid in clashList) clashing.set(cid, true);
        }
        final frameHasClash = clashList != null && clashList.length > 0;
        final items:Array<ShadedMeshItem> = [];

        for (entry in occMeshes) {
          final occ = entry.occ;
          final pose = kf.poses.get(occ.id) ?? occ.pose;
          final worldMesh = Mesh.mergeTransformed([{
            mesh: entry.mesh,
            ox: pose.ox,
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

        frames.push({
          label: frameHasClash ? '${kf.label} [CLASH]' : kf.label,
          items: items
        });
      }

      return Ok(frames);
    } catch (error:Exception) {
      return Err('Filmstrip tessellation failed: ${error.message}');
    }
  }

  /** Render `keyframes` as true per-frame panel tiles and write the PNG atomically to `outputPath`. */
  public static function renderFilmstripPng(assembly:EvaluatedAssembly,
      compiledOf:(String) -> Null<CompiledBlueprint>,
      keyframes:Array<BlueprintMotionKeyframe>, outputPath:String,
      ?options:BlueprintMotionRenderOptions,
      ?backend:ShadedMeshRenderBackend):Result<BlueprintMotionRenderResult, String> {
    final frames = try buildFilmstripFrames(assembly, compiledOf, keyframes);
    _ = try BlueprintAssemblyExport.ensureParentDirectory(outputPath);

    final defaultWidth:Int = Math.max(960, Math.min(2048, 320 * frames.length)).toInt();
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

    final rendered = try ShadedMeshRenderer.renderFramesWithBackend(frames, renderOpts, backend);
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
      frameCount: frames.length
    });
  }
}
