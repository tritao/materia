package materia.machine.testing;

import materia.project.SceneArtifact;
import materia.project.drawing.DrawingProjection;
import materia.project.drawing.DrawingProjection.DrawingViewSpec;
import materia.project.drawing.DrawingSvgExporter;

/** Exports drawing views from the same named-face CAD threads used by the editor. */
class ThreadDrawingPreviewFixture {
  public static function exports():Array<{name:String, svg:String}> {
    final artifact = SceneArtifact.decode(ThreadPreviewFixture.preview());
    final plate = artifact.parts[0], screw = artifact.parts[1];
    if (plate.threads == null || plate.threads.length != 2 || screw.threads == null || screw.threads.length
      != 1) {
      throw "Drawing preview needs the two named taps and one external screw thread from CAD";
    }
    final section:DrawingViewSpec = {
      id: "plate-section",
      direction: [0, -1, 0],
      up: [0, 0, 1],
      showHiddenLines: true,
      section: DrawingSectionSpec(origin: [0, 0, 0], normal: [0, 1, 0], keepPositive: true)
    };
    final end:DrawingViewSpec = {id: "plate-end", direction: [0, 0, 1], up: [0, 1, 0], showHiddenLines: true};
    final shaft:DrawingViewSpec = {id: "screw-side", direction: [0, -1, 0], up: [0, 0, 1], showHiddenLines: true};
    final sectionDrawing = DrawingProjection.project(plate, artifact.metresPerUnit, section);
    final endDrawing = DrawingProjection.project(plate, artifact.metresPerUnit, end);
    final shaftDrawing = DrawingProjection.project(screw, artifact.metresPerUnit, shaft);
    if ([for (line in sectionDrawing.lines) if (line.style == "section") line].length < 3
      || [for (line in sectionDrawing.lines) if (line.style == "section-hatch") line].length == 0
      || endDrawing.callouts.length != 2 || shaftDrawing.callouts.length
      != 1) {
      throw 'Drawing preview lost section hatching, boundaries or named thread callouts: section='
        + [for (line in sectionDrawing.lines) if (line.style == "section") line].length
        + ' hatches=' + [for (line in sectionDrawing.lines) if (line.style == "section-hatch") line].length
        + ', end=' + endDrawing.callouts.length + ', shaft=' + shaftDrawing.callouts.length;
    }
    return [
      {name: "plate-section.svg", svg: DrawingSvgExporter.svg(sectionDrawing)},
      {name: "plate-end.svg", svg: DrawingSvgExporter.svg(endDrawing)},
      {name: "screw-side.svg", svg: DrawingSvgExporter.svg(shaftDrawing)}
    ];
  }

  public static function check():Void {
    final drawings = exports();
    if (drawings.length != 3) throw "Thread drawing preview must produce three SVG views";
    for (drawing in drawings) {
      if (!drawing.svg.contains("<svg")) throw 'Drawing ${drawing.name} lost SVG markup';
    }
    println('Thread drawing preview passed (${drawings.length} SVG views)');
  }
}
