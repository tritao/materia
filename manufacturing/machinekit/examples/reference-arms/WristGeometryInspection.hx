import materia.cad.Shape;
import materia.cad.modeling.AssemblyModel;
import materia.project.SceneArtifact;
import materia.project.SceneArtifact.SceneArtifactPart;
import std.json.JsonObject;

/** Read-only inspection of the pinned supplier STEP; subshape IDs are evidence, not part semantics. */
class WristGeometryInspection {
  static function vector(v:CadKit.Vec3):Array<Float> return [v.get_x(), v.get_y(), v.get_z()];
  public static function main():Void {
    final root = ReferenceAssetLocation.DIRECTORY;
    final file = root + "/cad/fairino-v6-step/FRCobots-V6.0 STEP Models/FR5-V6.0 Model.STEP";
    final directory = root + "/wrist-geometry-inspection";
    std.fs.Files.createDirectory(directory).unwrap();
    if (ReferenceWristInterfaces.digest(std.fs.Files.read(file).unwrap())
      != "d7a7e07f50a221dfba9ca807bc2a4241518fdfe162233b7c0d404341e78687be") {
      throw "FR5 source STEP changed; review subshape evidence before inspection";
    }
    final source = Shape.importStep(file);
    final model = AssemblyModel("mm");
    final parts:Array<SceneArtifactPart> = [];
    final records:Array<JsonObject> = [];
    final count = source.subshapeCount(CadKit.ShapeKind.Solid);
    println('Inspecting $count FR5 STEP solids');
    _ = std.io.Stdio.stdout().flush();
    for (i in 0...count) {
      final solid = source.subshape(CadKit.ShapeKind.Solid, i);
      final bounds = solid.bounds();
      final cylinders:Array<JsonObject> = [];
      final planes:Array<JsonObject> = [];
      final edges:Array<JsonObject> = [];
      for (k in 0...solid.subshapeCount(CadKit.ShapeKind.Face)) {
        final face = solid.subshape(CadKit.ShapeKind.Face, k);
        if (face.surfaceKind() == CadKit.SurfaceKind.Cylinder) {
          final axis = face.faceAxis();
          final fb = face.bounds();
          cylinders.push(StudyReport.row([
            "low" => vector(fb.get_min()),
            "high" => vector(fb.get_max()),
            "face" => k,
            "radius" => axis.get_radius(),
            "origin" => vector(axis.get_origin()),
            "direction" => vector(axis.get_direction()),
            "centre" => vector(face.center())
          ]));
        }
        if (i == 36 && face.surfaceKind() == CadKit.SurfaceKind.Plane) {
          final fb = face.bounds();
          planes.push(StudyReport.row([
            "face" => k,
            "centre" => vector(face.center()),
            "normal" => vector(face.faceNormal()),
            "area" => face.faceArea(),
            "low" => vector(fb.get_min()),
            "high" => vector(fb.get_max())
          ]));
        }
        face.close();
      }
      if (i == 36) {
        for (k in 0...solid.subshapeCount(CadKit.ShapeKind.Edge)) {
          final edge = solid.subshape(CadKit.ShapeKind.Edge, k);
          final eb = edge.bounds();
          if (edge.curveKind() == CadKit.CurveKind.Circle) {
            final axis = edge.edgeAxis();
            edges.push(StudyReport.row([
              "edge" => k,
              "kind" => "circle",
              "origin" => vector(axis.get_origin()),
              "direction" => vector(axis.get_direction()),
              "radius" => axis.get_radius(),
              "low" => vector(eb.get_min()),
              "high" => vector(eb.get_max())
            ]));
          } else if (edge.curveKind() == CadKit.CurveKind.Line) {
            edges.push(StudyReport.row([
              "edge" => k,
              "kind" => "line",
              "low" => vector(eb.get_min()),
              "high" => vector(eb.get_max())
            ]));
          }
          edge.close();
        }
      }
      final mesh = solid.tessellate(0.15);
      final id = "step-solid-" + i;
      std.fs.Files.write(directory + "/" + id + ".vertices", mesh.vertices).unwrap();
      std.fs.Files.write(directory + "/" + id + ".indices", mesh.indices).unwrap();
      records.push(StudyReport.row([
        "solid" => i,
        "low" => vector(bounds.get_min()),
        "high" => vector(bounds.get_max()),
        "faces" => solid.subshapeCount(CadKit.ShapeKind.Face),
        "cylinders" => cylinders,
        "planes" => planes,
        "edges" => edges,
        "vertexCount" => mesh.vertexCount,
        "indexCount" => mesh.indexCount
      ]));
      final shade = 0.35 + 0.06 * (i % 7);
      parts.push({
        id: id,
        name: 'Supplier FR5 solid $i',
        red: shade,
        green: shade,
        blue: shade + 0.05,
        physicalMassKg: 0,
        physicalMassDeclared: true,
        vertexCount: mesh.vertexCount,
        indexCount: mesh.indexCount,
        vertices: mesh.vertices,
        normals: mesh.normals,
        indices: mesh.indices,
        edgeSegments: mesh.edgeSegments,
        edgeIds: mesh.edgeIds,
        faceRanges: [for (r in mesh.faceRanges) {
          faceIndex: r.faceIndex, firstIndex: r.firstIndex, indexCount: r.indexCount
        }]
      });
      model.add(id);
      model.ground(id);
      if (i == 36) {
        solid.exportStep(directory + "/fr5-terminal-wrist.step");
        final isolated = AssemblyModel("mm");
        isolated.add(id);
        isolated.ground(id);
        final terminal = isolated.definition("fr5-source-terminal-wrist");
        for (d in terminal.definitions) d.collisionHulls = [];
        std.fs.Files.write(directory + "/fr5-terminal-wrist.mtrg",
          SceneArtifact.encode({
            lengthUnit: "mm",
            metresPerUnit: 0.001,
            parts: [parts[parts.length - 1]],
            assemblyDefinition: terminal,
            assemblyState: isolated.initialState("fr5-source-terminal-wrist").record()
          })).unwrap();
      }
      solid.close();
    }
    source.close();
    final definition = model.definition("supplier-fr5-step-inspection");
    for (d in definition.definitions) d.collisionHulls = [];
    std.fs.Files.write(directory + "/fr5-step.mtrg",
      SceneArtifact.encode({
        lengthUnit: "mm",
        metresPerUnit: 0.001,
        parts: parts,
        assemblyDefinition: definition,
        assemblyState: model.initialState("supplier-fr5-step-inspection").record()
      })).unwrap();
    std.fs.Files.writeText(directory + "/fr5-step.json",
      std.json.Json.print(materia.cad.parametric.DocumentCodec.toJsonValue({
        source: file,
        sha256: ReferenceWristInterfaces.digest(std.fs.Files.read(file).unwrap()),
        solids: records
      }),
      "  ")).unwrap();
    println("Exported STEP geometry and exact cylindrical face observations");
  }
}
