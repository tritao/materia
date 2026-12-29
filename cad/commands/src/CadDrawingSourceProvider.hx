package materia.cad.commands;

import materia.assembly.AssemblyFrames;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.cad.Shape;
import materia.project.SceneArtifact.SceneArtifactPart;
import materia.project.commands.DrawingCommandHandler.DrawingAssemblyInput;
import materia.project.commands.DrawingCommandHandler.DrawingPartInput;
import materia.project.commands.DrawingCommandHandler.DrawingSourceProvider;
import materia.project.commands.ProjectCommandHandler;
import materia.project.drawing.HoleCalloutExtractor;

/**
 * Adapter bridging `CadCommandHandler` and `ProjectCommandHandler` into the generic
 * `materia.project.commands.DrawingCommandHandler` (`cad.export_drawing`).
 */
class CadDrawingSourceProvider implements DrawingSourceProvider {

  public function new(final cad:CadCommandHandler, final project:ProjectCommandHandler) {}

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
    var material = "";
    if (hxon != null) {
      for (ext in hxon.extensions) {
        final matId = ext.materialId(hxon);
        if (matId != null && matId != "") {
          material = matId;
          break;
        }
      }
    }
    return {
      id: id,
      title: label,
      material: material,
      metresPerUnit: doc.metresPerUnit,
      boundsCenter: extracted.boundsCenter,
      artifact: extracted.part,
      analyticalCircles: CadExportHelpers.extractAnalyticalCircles(shape),
      features: hxon != null ? HoleCalloutExtractor.extractFromHxonPart(hxon.source) : null
    };
  }

  public function resolveAssembly():Null<DrawingAssemblyInput> {
    final projDoc = project.document;
    if (projDoc == null) return null;
    return switch projDoc.origin {
      case Scene(sceneData):
        final partById = Map<String, SceneArtifactPart>();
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
      case Definition:
        null;
    };
  }
}
