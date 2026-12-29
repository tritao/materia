package materia.cad.ui;

import materia.cad.parametric.DocumentHxon;
import materia.cad.sheetmetal.SheetHxon;
import materia.image.ShadedMeshRenderer.ShadedMeshItem;
import materia.material.MaterialLibrary;
import std.fs.Files;
import std.fs.Path;

/**
 * Evaluates and tessellates unopened `.part.hxon` documents (including sheet-metal extensions and
 * authored material colors) into `ShadedMeshItem`s for headless thumbnail rendering.
 */
class CadThumbnailProvider {
  static inline final LINEAR_DEFLECTION_MM:Float = 0.4;
  static inline final ANGULAR_DEFLECTION_RAD:Float = 0.6;

  public static function meshItemsForPath(path:String):Null<Array<ShadedMeshItem>> {
    if (!path.toLowerCase().endsWith(".part.hxon")) return null;
    final source = switch Files.readText(path) {
      case Ok(text): text;
      case Err(_): return null;
    };
    final doc = switch DocumentHxon.parse(source, extensions: SheetHxon.extensions()) {
      case Ok(res): res;
      case Err(_): return null;
    };
    defer doc.close();
    final shape = doc.document.outputFeatureOrNull()?.currentShape();
    if (shape == null) return null;
    final mesh = shape.tessellate(LINEAR_DEFLECTION_MM, ANGULAR_DEFLECTION_RAD);
    if (mesh.vertexCount <= 0 || mesh.indexCount < 3) return null;
    var r = 0.62;
    var g = 0.68;
    var b = 0.76;
    var metallic = 0.55;
    var roughness = 0.38;
    final materialId = resolveMaterialId(doc);
    final mat = MaterialLibrary.resolve(materialId) ?? MaterialLibrary.resolve("aluminum-6061-t6");
    if (mat != null && mat.visual.baseColor.length >= 3) {
      r = mat.visual.baseColor[0];
      g = mat.visual.baseColor[1];
      b = mat.visual.baseColor[2];
      metallic = mat.visual.metallic;
      roughness = mat.visual.roughness;
    }
    return [
      {
        label: Path.of(path).name(),
        vertices: mesh.vertices,
        normals: mesh.normals,
        indices: mesh.indices,
        edgeSegments: mesh.edgeSegments,
        vertexCount: mesh.vertexCount,
        indexCount: mesh.indexCount,
        r: r,
        g: g,
        b: b,
        metallic: metallic,
        roughness: roughness
      }
    ];
  }

  static function resolveMaterialId(doc:DocumentHxon):String {
    final partMat = doc.part.material;
    if (partMat != null && partMat.trim() != "") return partMat.trim();
    for (ext in doc.extensions) {
      final extMat = ext.materialId(doc);
      if (extMat != null && extMat.trim() != "") return extMat.trim();
    }
    return "aluminum-6061-t6";
  }
}
