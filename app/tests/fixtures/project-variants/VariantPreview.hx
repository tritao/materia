import materia.assembly.AssemblyDefinitionCodec;
import materia.assembly.AssemblyFrames;
import materia.cad.Shape;
import materia.project.SceneArtifact;
import std.bytes.Bytes;

/** Deliberately different geometry makes variant persistence observable. */
class VariantPreview {
  public static function small():Bytes return box(10);
  public static function large():Bytes return box(20);
  public static function mission():Bytes return box(10, true);
  public static function missionAlt():Bytes return box(20, true);
  static function box(size:Float, withMission:Bool = false):Bytes {
    final shape = Shape.box(size, size, size);
    defer shape.close();
    final mesh = shape.tessellateRelative();
    final bytes = SceneArtifact.encode({
      lengthUnit: "mm",
      metresPerUnit: 0.001,
      parts: [{
        id: "machine",
        name: "Fixture machine",
        red: 0.5,
        green: 0.5,
        blue: 0.6,
        materialId: "machined-steel",
        vertexCount: mesh.vertexCount,
        indexCount: mesh.indexCount,
        vertices: mesh.vertices,
        normals: mesh.normals,
        indices: mesh.indices,
        faceRanges: [for (range in mesh.faceRanges) {
          faceIndex: range.faceIndex, firstIndex: range.firstIndex, indexCount: range.indexCount
        }]
      }],
      missions: withMission ? [{
        steps: [{
          kind: "moveJoints",
          at: {occurrence: "slide", connector: "tip"},
          joints: [{joint: "axis", position: 0.01}]
        }],
        loop: false
      }] : null,
      project: {
        dynamicParts: [],
        motions: [],
        sources: {
          features: [{id: "fixture-body", label: "Fixture body", occurrence: "machine", faces: [], whole: true}],
          members: [{occurrence: "machine", sources: ["fixture-body"], shared: false}]
        },
        navigation: [{
          occurrence: "machine",
          label: size == 10 ? "Open mold" : "Back to machine",
          variant: size == 10 ? "large" : "small",
          target: "machine"
        }]
      },
      assemblyDefinition: {
        schemaVersion: AssemblyDefinitionCodec.VERSION,
        id: "variant-fixture",
        lengthUnit: "mm",
        definitions: [{
          id: "machine",
          connectors: withMission ? [
            {name: "rail", frame: AssemblyFrames.identity()},
            {name: "tip", frame: AssemblyFrames.identity()}
          ] : []
        }],
        occurrences: withMission ? [
          {
            id: "machine",
            definition: "machine",
            grounded: true,
            initialPose: AssemblyFrames.identity()
          },
          {
            id: "slide",
            definition: "machine",
            grounded: false,
            initialPose: AssemblyFrames.identity()
          }
        ] : [{
          id: "machine",
          definition: "machine",
          grounded: true,
          initialPose: AssemblyFrames.identity()
        }],
        joints: withMission ? [{
          id: "axis",
          type: "prismatic",
          role: "tree",
          parent: "machine",
          parentConnector: "rail",
          child: "slide",
          childConnector: "tip",
          axis: materia.assembly.AssemblyDefinition.AssemblyVector(1.0, 0.0, 0.0),
          limits: {lower: 0.0, upper: 100.0, velocity: null, effort: null},
          defaultValue: 0.0
        }] : []
      }
    });
    return bytes;
  }
}

function main():Void {}
