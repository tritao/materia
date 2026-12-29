import materia.assembly.AssemblyDefinitionCodec;
import materia.assembly.AssemblyFrames;
import materia.cad.Geometry;
import materia.cad.Shape;
import materia.cad.parametric.GeometricConnectors;
import materia.project.SceneArtifact;
import materia.project.SceneArtifact.SceneArtifactPart;
import materia.spatial.LengthUnit;
import std.bytes.Bytes;

/**
  An editor test fixture for mates: a grounded 60 × 40 × 10 mm plate with a radius-5 bore through it at
  (30, 20), and a radius-5, 30 mm pin placed off to the side, with no joints between them. The artifact
  carries face descriptors, so the editor can mate the pin's faces to the plate's.
  The editable document is ignored; accepting one lets a test regenerate the project in a session.
 */
class PinPlatePreview {
  public static function preview(?_document:String):Bytes {
    final block = Shape.box(60, 40, 10);
    final tool = Shape.cylinder(5, 12);
    final placed = tool.translate(Geometry.vec3(30, 20, -1));
    final plate = block.cut(placed);
    final pin = Shape.cylinder(5, 30);
    for (shape in [block, tool, placed]) shape.close();
    defer {
      plate.close();
      pin.close();
    }
    final parts = [part("plate", "Plate", plate), part("pin", "Pin", pin)];
    final result = SceneArtifact.encode({
      lengthUnit: "mm",
      metresPerUnit: LengthUnit.metresPerUnit("mm"),
      parts: parts,
      assemblyDefinition: {
        schemaVersion: AssemblyDefinitionCodec.VERSION,
        id: "pin-plate",
        lengthUnit: "mm",
        definitions: [{id: "plate", connectors: []}, {id: "pin", connectors: []}],
        occurrences: [
          {id: "plate", definition: "plate", initialPose: AssemblyFrames.identity(), grounded: true},
          {id: "pin", definition: "pin", initialPose: AssemblyFrames.translation(120, -40, 75)}
        ],
        joints: []
      }
    });
    return result;
  }

  static function part(id:String, name:String, shape:Shape):SceneArtifactPart {
    final mesh = shape.tessellateRelative();
    return {
      id: id,
      name: name,
      red: 0.6,
      green: 0.6,
      blue: 0.65,
      materialId: "machined-steel",
      vertexCount: mesh.vertexCount,
      indexCount: mesh.indexCount,
      vertices: mesh.vertices,
      normals: mesh.normals,
      indices: mesh.indices,
      edgeSegments: mesh.edgeSegments,
      edgeIds: mesh.edgeIds,
      faceDescriptors: GeometricConnectors.describeFaces(shape),
      faceRanges: [for (range in mesh.faceRanges) {
        faceIndex: range.faceIndex, firstIndex: range.firstIndex, indexCount: range.indexCount
      }]
    };
  }
}

// The Haxeon compiler also emits a module entry function.
function main():Void {}
