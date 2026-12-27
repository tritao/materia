import cadkit.Shape;
import cadkit.commands.CadCommandHandler;
import cadkit.commands.CadExportHelpers;
import cadkit.sheetmetal.SheetHxon;
import materia.assembly.AssemblyFrames;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import projectkit.commands.DrawingCommandHandler.DrawingAssemblyInput;
import projectkit.commands.DrawingCommandHandler.DrawingPartInput;
import projectkit.commands.DrawingCommandHandler.DrawingSourceProvider;
import projectkit.commands.ProjectCommandHandler;
import projectkit.commands.ProjectCommandHandler.ProjectDocumentOrigin;
import materia.project.SceneArtifact.SceneArtifactPart;

/**
 * Thin MCP adapter bridging `CadCommandHandler` and `ProjectCommandHandler` into the
 * generic `projectkit.commands.DrawingCommandHandler` (`cad.export_drawing`).
 */
class McpDrawingSourceProvider implements DrawingSourceProvider {
  final cad:CadCommandHandler;
  final project:ProjectCommandHandler;

  public function new(cad:CadCommandHandler, project:ProjectCommandHandler) {
    this.cad = cad;
    this.project = project;
  }

  public function resolvePart():Null<DrawingPartInput> {
    final doc = cad.document;
    if (doc == null || doc.isClosed()) return null;
    final hxon = cad.hxonDocument;
    final shape:Null<Shape> = hxon != null ? hxon.result() : doc.outputFeatureOrNull()?.currentShape();
    if (shape == null) return null;

    final label = hxon != null && hxon.part.header.labels.length > 0
      ? hxon.part.header.labels[0]
      : (hxon?.part?.header?.id ?? "Part");
    final id = hxon?.part?.header?.id ?? label;
    final extracted = CadExportHelpers.shapeToSceneArtifactPart(id, label, shape);
    return {
      id: id,
      title: label,
      material: hxon == null ? "" : (SheetHxon.sheetFeature(hxon)?.sheet()?.material?.id ?? ""),
      metresPerUnit: doc.metresPerUnit,
      boundsCenter: extracted.boundsCenter,
      artifact: extracted.part
    };
  }

  public function resolveAssembly():Null<DrawingAssemblyInput> {
    final projDoc = project.document;
    if (projDoc == null) return null;
    return switch projDoc.origin {
      case Scene(sceneData):
        final partById = new Map<String, SceneArtifactPart>();
        for (p in sceneData.parts) partById.set(p.id, p);
        final items:Array<{
          part:SceneArtifactPart,
          frame:AssemblyFrame,
          componentId:String,
          label:String
        }> = [];
        for (occ in projDoc.flat.occurrences) {
          final p = partById.get(occ.definition);
          if (p == null) continue;
          final frame = occ.initialPose ?? AssemblyFrames.identity();
          items.push({
            part: p,
            frame: frame,
            componentId: occ.definition,
            label: p.name != "" ? p.name : occ.id
          });
        }
        if (items.length == 0) {
          for (p in sceneData.parts) {
            items.push({part: p, frame: AssemblyFrames.identity(), componentId: p.id, label: p.name});
          }
        }
        items.length == 0 ? null : {
          title: items.length == 1 ? items[0].label : "Assembly",
          metresPerUnit: sceneData.metresPerUnit,
          items: items
        };
      case Hxon(_) | Definition:
        null;
    };
  }
}
