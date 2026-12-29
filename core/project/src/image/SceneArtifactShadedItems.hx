package materia.image;

import materia.assembly.AssemblyFrames;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.image.ShadedMeshRenderer.ShadedMeshItem;
import materia.material.MaterialLibrary;
import materia.project.SceneArtifact.SceneArtifactData;
import materia.project.SceneArtifact.SceneArtifactPart;
import std.bytes.Bytes;

/** Converts `.mtrg` `SceneArtifactData` parts and occurrences into `ShadedMeshItem`s for headless PNG rendering. */
class SceneArtifactShadedItems {
  public static function fromSceneArtifact(data:SceneArtifactData):Array<ShadedMeshItem> {
    final partById = Map<String, SceneArtifactPart>();
    for (p in data.parts) partById.set(p.id, p);

    final def = data.assemblyDefinition;
    if (def != null && def.occurrences.length > 0) {
      final items:Array<ShadedMeshItem> = [];
      final colorIdxByDef = Map<String, Int>();
      var nextColor = 0;
      for (occ in def.occurrences) {
        if (occ.visible == false) continue;
        final part = partById.get(occ.definition) ?? partById.get(occ.id);
        if (part == null || part.vertexCount <= 0 || part.indexCount < 3) continue;
        final existingColor = colorIdxByDef.get(occ.definition);
        final colorIdx = if (existingColor != null) {
          existingColor;
        } else {
          final assigned = nextColor;
          nextColor++;
          colorIdxByDef.set(occ.definition, assigned);
          assigned;
        };
        items.push(partToItem(part.name != "" ? part.name : occ.id, part, occ.initialPose, colorIdx));
      }
      if (items.length > 0) return items;
    }

    final items:Array<ShadedMeshItem> = [];
    for (idx in 0...data.parts.length) {
      final part = data.parts[idx];
      if (part.vertexCount <= 0 || part.indexCount < 3) continue;
      items.push(partToItem(part.name != "" ? part.name : part.id, part, null, idx));
    }
    return items;
  }

  static function partToItem(label:String, part:SceneArtifactPart, frame:Null<AssemblyFrame>,
      colorIdx:Int):ShadedMeshItem {
    final verts = frame == null ? part.vertices : transformPoints(part.vertices, part.vertexCount, frame);
    final norms = if (part.normals.length >= part.vertexCount * 24) {
      frame == null ? part.normals : transformVectors(part.normals, part.vertexCount, frame);
    } else {
      null;
    };
    final edges = if (part.edgeSegments != null && part.edgeSegments.length >= 48) {
      frame == null ? part.edgeSegments : transformEdgeSegments(part.edgeSegments, frame);
    } else {
      null;
    };

    final matId = part.materialId;
    final mat = matId == null || matId.trim() == "" ? null : MaterialLibrary.resolve(matId);
    final hasExplicitColor = part.red > 0.0 || part.green > 0.0 || part.blue > 0.0;
    final palette = ShadedMeshRenderer.paletteColor(colorIdx);
    final r = if (mat != null && mat.visual.baseColor.length >= 3) mat.visual.baseColor[0]
      else if (hasExplicitColor) part.red else palette[0];
    final g = if (mat != null && mat.visual.baseColor.length >= 3) mat.visual.baseColor[1]
      else if (hasExplicitColor) part.green else palette[1];
    final b = if (mat != null && mat.visual.baseColor.length >= 3) mat.visual.baseColor[2]
      else if (hasExplicitColor) part.blue else palette[2];
    final metallic = if (part.appearance != null) part.appearance.metallic
      else if (mat != null) mat.visual.metallic else 0.25;
    final roughness = if (part.appearance != null) part.appearance.roughness
      else if (mat != null) mat.visual.roughness else 0.45;

    return {
      label: label,
      vertices: verts,
      normals: norms,
      indices: part.indices,
      edgeSegments: edges,
      vertexCount: part.vertexCount,
      indexCount: part.indexCount,
      r: r,
      g: g,
      b: b,
      metallic: metallic,
      roughness: roughness
    };
  }

  static function transformPoints(src:Bytes, count:Int, frame:AssemblyFrame):Bytes {
    final out = Bytes.alloc(count * 24);
    for (i in 0...count) {
      final off = i * 24;
      final w = AssemblyFrames.transformPoint(frame, src.getDouble(off), src.getDouble(off + 8),
        src.getDouble(off + 16));
      out.setDouble(off, w.x);
      out.setDouble(off + 8, w.y);
      out.setDouble(off + 16, w.z);
    }
    return out;
  }

  static function transformVectors(src:Bytes, count:Int, frame:AssemblyFrame):Bytes {
    final out = Bytes.alloc(count * 24);
    for (i in 0...count) {
      final off = i * 24;
      final w = AssemblyFrames.transformVector(frame, src.getDouble(off), src.getDouble(off + 8),
        src.getDouble(off + 16));
      out.setDouble(off, w.x);
      out.setDouble(off + 8, w.y);
      out.setDouble(off + 16, w.z);
    }
    return out;
  }

  static function transformEdgeSegments(src:Bytes, frame:AssemblyFrame):Bytes {
    final segCount = Math.trunc(src.length / 48);
    final out = Bytes.alloc(segCount * 48);
    for (s in 0...segCount) {
      final off = s * 48;
      final a = AssemblyFrames.transformPoint(frame, src.getDouble(off), src.getDouble(off + 8),
        src.getDouble(off + 16));
      final b = AssemblyFrames.transformPoint(frame, src.getDouble(off + 24), src.getDouble(off + 32),
        src.getDouble(off + 40));
      out.setDouble(off, a.x);
      out.setDouble(off + 8, a.y);
      out.setDouble(off + 16, a.z);
      out.setDouble(off + 24, b.x);
      out.setDouble(off + 32, b.y);
      out.setDouble(off + 40, b.z);
    }
    return out;
  }
}
