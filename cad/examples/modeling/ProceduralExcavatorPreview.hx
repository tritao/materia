import materia.project.SceneArtifact;
import materia.project.SceneArtifact.SceneArtifactPart;
import materia.spatial.LengthUnit;
import std.bytes.Bytes;

/** Project entrypoint that exposes code-authored CAD parts as a scene artifact. */
class ProceduralExcavatorPreview {
  public static function preview():Bytes {
    final components = ProceduralExcavator.build();
    final parts:Array<SceneArtifactPart> = [];
    defer {
      for (component in components) component.close();
    }
    final colors = [
      [0.77, 0.53, 0.26],
      [0.72, 0.31, 0.19],
      [0.35, 0.48, 0.63],
      [0.72, 0.66, 0.48],
      [0.28, 0.34, 0.40],
      [0.84, 0.76, 0.57]
    ];
    for (index in 0...components.length) {
      final component = components[index];
      final mesh = component.part.shape.tessellateRelative();
      final color = colors[index % colors.length];
      parts.push({
        id: "excavator/" + component.name,
        name: component.name,
        red: color[0],
        green: color[1],
        blue: color[2],
        materialId: "painted",
        vertexCount: mesh.vertexCount,
        indexCount: mesh.indexCount,
        vertices: mesh.vertices,
        normals: mesh.normals,
        indices: mesh.indices,
        edgeSegments: mesh.edgeSegments,
        edgeIds: mesh.edgeIds,
        faceDescriptors: materia.cad.parametric.GeometricConnectors.describeFaces(component.part.shape),
        faceRanges: [for (range in mesh.faceRanges) {
          faceIndex: range.faceIndex, firstIndex: range.firstIndex, indexCount: range.indexCount
        }]
      });
    }
    final result = SceneArtifact.encode({
      lengthUnit: "mm",
      metresPerUnit: LengthUnit.metresPerUnit("mm"),
      parts: parts,
      assemblyDefinition: ProceduralExcavatorAssembly.buildDefinition(),
      assemblyState: ProceduralExcavatorAssembly.buildState()
    });
    return result;
  }
}

// The Haxeon compiler also emits a module entry function.
function main():Void {}
