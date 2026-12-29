import materia.drawing.Sheet;
import materia.drawing.Sheet.DrawingRevision;
import materia.drawing.Sheet.Mark;
import materia.drawing.Sheet.SheetDetails;
import materia.drawing.SheetDxf;
import materia.drawing.SheetPdf;
import materia.drawing.SheetSnap;
import materia.drawing.SheetSvg;
import materia.drawing.dxf.DxfReader;
import materia.project.drawing.DrawingAnnotationGenerator;
import materia.project.drawing.DrawingProjection;
import materia.project.drawing.DrawingProjection.DrawingArc;
import materia.project.drawing.DrawingProjection.DrawingBounds;
import materia.project.drawing.DrawingProjection.DrawingViewSpec;
import materia.project.drawing.DrawingProjection.ProjectedDrawingView;
import materia.project.drawing.DrawingSvgExporter;
import materia.project.drawing.DrawingSvgExporter.DrawingBomRow;
import materia.project.drawing.DrawingSvgExporter.MechanicalSheetOptions;
import materia.project.drawing.HoleCalloutExtractor;
import materia.project.SceneArtifact.SceneArtifactPart;
import materia.project.ThreadRenderData;
import materia.project.ThreadSpecData.ThreadHand;
import materia.project.ThreadSpecData.ThreadProfile;
import std.bytes.Bytes;
import std.fs.Files;
import std.fs.Path;
import std.fs.TempDir;

class DrawingProjectionTests {
  static var assertions = 0;
  static function check(value:Bool, message:String):Void {
    assertions++;
    if (!value) throw message;
  }
  static function rejects(action:() -> Void, message:String):Void {
    var threw = false;
    try action() catch (_:Exception) threw = true;
    check(threw, message);
  }

  static function cube():SceneArtifactPart {
    final points = [
      [0.0, 0.0, 0.0],
      [1.0, 0.0, 0.0],
      [1.0, 1.0, 0.0],
      [0.0, 1.0, 0.0],
      [0.0, 0.0, 1.0],
      [1.0, 0.0, 1.0],
      [1.0, 1.0, 1.0],
      [0.0, 1.0, 1.0]
    ];
    final vertices = Bytes.alloc(points.length * 24);
    final normals = Bytes.alloc(points.length * 24);
    for (index in 0...points.length) {
      for (axis in 0...3) vertices.setDouble(index * 24 + axis * 8, points[index][axis]);
    }
    final triangles = [
      4,
      5,
      6,
      4,
      6,
      7,
      0,
      2,
      1,
      0,
      3,
      2,
      0,
      1,
      5,
      0,
      5,
      4,
      1,
      2,
      6,
      1,
      6,
      5,
      0,
      4,
      7,
      0,
      7,
      3,
      3,
      7,
      6,
      3,
      6,
      2
    ];
    final indices = Bytes.alloc(triangles.length * 4);
    for (index in 0...triangles.length) indices.setInt32(index * 4, triangles[index]);
    final edgePoints = [
      [0.0, 0.0, 0.0, 1.0, 0.0, 0.0],
      [1.0, 0.0, 0.0, 1.0, 1.0, 0.0],
      [1.0, 1.0, 0.0, 0.0, 1.0, 0.0],
      [0.0, 1.0, 0.0, 0.0, 0.0, 0.0],
      [0.0, 0.0, 1.0, 1.0, 0.0, 1.0],
      [1.0, 0.0, 1.0, 1.0, 1.0, 1.0],
      [1.0, 1.0, 1.0, 0.0, 1.0, 1.0],
      [0.0, 1.0, 1.0, 0.0, 0.0, 1.0],
      [0.0, 0.0, 0.0, 0.0, 0.0, 1.0],
      [1.0, 0.0, 0.0, 1.0, 0.0, 1.0],
      [1.0, 1.0, 0.0, 1.0, 1.0, 1.0],
      [0.0, 1.0, 0.0, 0.0, 1.0, 1.0]
    ];
    final edges = Bytes.alloc(edgePoints.length * 48);
    for (edge in 0...edgePoints.length) {
      for (coordinate in 0...6) {
        edges.setDouble(edge * 48 + coordinate * 8,
          edgePoints[edge][coordinate]);
      }
    }
    return {
      id: "cube",
      name: "Cube",
      red: 0.5,
      green: 0.5,
      blue: 0.5,
      vertexCount: points.length,
      indexCount: triangles.length,
      vertices: vertices,
      normals: normals,
      indices: indices,
      edgeSegments: edges,
      edgeIds: Bytes.alloc(edgePoints.length * 4),
      faceRanges: []
    };
  }

  static function narrowOccluder():SceneArtifactPart {
    final points = [[0.0, 0.0, 0.0], [1.0, 0.0, 0.0], [0.514, -0.1, 1.0], [0.526, -0.1, 1.0], [0.52, 0.1, 1.0]];
    final vertices = Bytes.alloc(points.length * 24);
    final normals = Bytes.alloc(points.length * 24);
    for (index in 0...points.length) {
      for (axis in 0...3) vertices.setDouble(index * 24 + axis * 8, points[index][axis]);
    }
    final indices = Bytes.alloc(12);
    indices.setInt32(0, 2);
    indices.setInt32(4, 3);
    indices.setInt32(8, 4);
    final edges = Bytes.alloc(48);
    edges.setDouble(0, 0);
    edges.setDouble(8, 0);
    edges.setDouble(16, 0);
    edges.setDouble(24, 1);
    edges.setDouble(32, 0);
    edges.setDouble(40, 0);
    return {
      id: "narrow-occluder",
      name: "Narrow occluder",
      red: 0.5,
      green: 0.5,
      blue: 0.5,
      vertexCount: points.length,
      indexCount: 3,
      vertices: vertices,
      normals: normals,
      indices: indices,
      edgeSegments: edges,
      edgeIds: Bytes.alloc(4),
      faceRanges: []
    };
  }

  static function withThreads(part:SceneArtifactPart,
      threads:Array<ThreadRenderData>):SceneArtifactPart return {
        id: part.id,
        name: part.name,
        closed: part.closed,
        comparisonTarget: part.comparisonTarget,
        red: part.red,
        green: part.green,
        blue: part.blue,
        appearance: part.appearance,
        materialId: part.materialId,
        materialDensity: part.materialDensity,
        materialSpec: part.materialSpec,
        volume: part.volume,
        centerOfMass: part.centerOfMass,
        inertia: part.inertia,
        physicalMassKg: part.physicalMassKg,
        physicalMassDeclared: part.physicalMassDeclared,
        physicalInertiaKgM2: part.physicalInertiaKgM2,
        vertexCount: part.vertexCount,
        indexCount: part.indexCount,
        vertices: part.vertices,
        normals: part.normals,
        indices: part.indices,
        edgeSegments: part.edgeSegments,
        edgeIds: part.edgeIds,
        faceRanges: part.faceRanges,
        faceDescriptors: part.faceDescriptors,
        threads: threads,
        details: part.details
      };

  public static function run():Int {
    assertions = 0;
    var part = cube();
    final front:DrawingViewSpec = {id: "front", direction: [0, 0, 1], up: [0, 1, 0]};
    final visible = DrawingProjection.project(part, 0.001, front);
    final visibleLines = [for (line in visible.lines) if (line.style == "visible") line];
    check(visibleLines.length == 4, "the front orthographic view retains its four visible boundary edges");
    check(visible.bounds.minX == 0 && visible.bounds.maxX == 1,
      "orthographic projection builds a stable millimetre-valued view frame");
    final hidden = DrawingProjection.project(part, 0.001,
      {id: "front", direction: [0, 0, 1], up: [0, 1, 0], showHiddenLines: true});
    check([for (line in hidden.lines) if (line.style == "hidden") line].length == 4,
      "hidden-line mode classifies the rear face behind the front surface");
    final narrow = narrowOccluder();
    final narrowView:DrawingViewSpec = {id: "narrow-hidden", direction: [0, 0, 1], up: [0, 1, 0],
      showHiddenLines: true};
    final narrowDrawing = DrawingProjection.project(narrow, 0.001, narrowView);
    final narrowHidden = [for (line in narrowDrawing.lines) if (line.style == "hidden") line];
    check(narrowHidden.length == 1 && Math.abs(Math.abs(narrowHidden[0].x2 - narrowHidden[0].x1) - 0.006) < 1e-6,
      "exact hidden-line clipping retains a short occlusion that fixed edge sampling would miss");

    final thread:ThreadRenderData = {
      faceName: "bore:cyl.side",
      faceIndex: 3,
      spec: {
        designation: "M6",
        majorDiameter: 6,
        pitch: 1,
        starts: 1,
        hand: ThreadHand.RightHand,
        internal: true,
        toleranceClass: "6H",
        profile: ThreadProfile.Metric
      },
      origin: [0.5, 0.5, 1],
      xDirection: [1, 0, 0],
      direction: [0, 0, 1],
      length: 8,
      ringAtStart: false,
      ringAtEnd: true
    };
    part = withThreads(part, [thread]);
    final sectionView:DrawingViewSpec = {
      id: "section",
      direction: [1, 0, 0],
      up: [0, 0, 1],
      showHiddenLines: true,
      section: DrawingSectionSpec(origin: [0.5, 0, 0], normal: [1, 0, 0], keepPositive: true)
    };
    final section = DrawingProjection.project(part, 0.001, sectionView);
    check([for (line in section.lines) if (line.style == "section") line].length >= 4,
      "a section plane clips the retained half and adds its cut boundary");
    final hatches = [for (line in section.lines) if (line.style == "section-hatch") line];
    check(hatches.length > 0 && [for (line in visible.lines) if (line.style == "section-hatch") line].length == 0,
      "section views hatch cut material while ordinary orthographic views do not");
    for (line in hatches) {
      check(Math.abs(line.x2 - line.x1) > 0
        && Math.abs(line.y2 - line.y1) > 0 && line.x1 >= -1e-8 && line.x1 <= 1 + 1e-8 && line.x2 >= -1e-8
        && line.x2 <= 1 + 1e-8 && line.y1 >= -1e-8 && line.y1 <= 1 + 1e-8 && line.y2 >= -1e-8 && line.y2 <= 1 + 1e-8,
        "section hatches remain inside the material boundary as oblique line segments");
    }
    var sectionEdgeMaxX = -Math.POSITIVE_INFINITY;
    for (line in section.lines) sectionEdgeMaxX = Math.max(sectionEdgeMaxX, Math.max(line.x1, line.x2));
    check(section.callouts.length == 1
      && section.callouts[0].x > sectionEdgeMaxX && section.callouts[0].leaderX < section.callouts[0].x,
      'thread callouts occupy a clear annotation lane with a leader tied to the named face: count=${section.callouts.length}, '
      + (section.callouts.length
      == 0 ? "none" : 'x=${section.callouts[0].x}, leader=${section.callouts[0].leaderX}, edge=${sectionEdgeMaxX}'));
    check(section.bounds.maxX - section.bounds.minX > 0.99 && section.bounds.maxY - section.bounds.minY > 0.99,
      "a face-on section projects a closed square boundary");

    final threaded = DrawingProjection.project(part, 0.001, {id: "thread-end", direction: [0, 0, 1], up: [0, 1, 0]});
    final threadedArcs = threaded.arcs ?? [];
    final threadMajorArcs = [for (a in threadedArcs) if (a.faceName == thread.faceName
      && a.style == "thread-major") a];
    final threadMinorArcs = [for (a in threadedArcs) if (a.faceName == thread.faceName
      && a.style == "thread-minor") a];
    check(threadMajorArcs.length == 1 && Math.abs(Math.abs(threadMajorArcs[0].sweepDeg) - 360.0) < 1e-4
      && [for (line in threaded.lines) if (line.faceName == thread.faceName) line].length == 0,
      "an end-on internal thread draws the minor diameter as a single native full major-weight circle");
    check(threadMinorArcs.length == 1 && Math.abs(Math.abs(threadMinorArcs[0].sweepDeg) - 270.0) < 1e-4,
      "an end-on internal thread draws the nominal major diameter as a single native three-quarter thin arc");
    final blindBottom = DrawingProjection.project(part,
      0.001,
      {id: "blind-hole-bottom", direction: [0, 0, -1], up: [0, 1, 0]});
    check([for (line in blindBottom.lines) if (line.faceName == thread.faceName) line].length == 0
      && [for (arc in blindBottom.arcs ?? []) if (arc.faceName == thread.faceName) arc].length == 0,
      "a blind thread has no end symbol when viewed from its closed end");
    final throughThread:ThreadRenderData = {
      faceName: thread.faceName,
      faceIndex: thread.faceIndex,
      spec: thread.spec,
      origin: thread.origin,
      xDirection: thread.xDirection,
      direction: thread.direction,
      length: thread.length,
      ringAtStart: true,
      ringAtEnd: true
    };
    part = withThreads(part, [throughThread]);
    final throughTop = DrawingProjection.project(part,
      0.001,
      {id: "through-hole-top", direction: [0, 0, 1], up: [0, 1, 0]});
    final throughBottom = DrawingProjection.project(part,
      0.001,
      {id: "through-hole-bottom", direction: [0, 0, -1], up: [0, 1, 0]});
    check([for (arc in throughTop.arcs ?? []) if (arc.faceName == thread.faceName) arc].length == 2
      && [for (arc in throughBottom.arcs ?? []) if (arc.faceName == thread.faceName) arc].length == 2
      && [for (line in throughTop.lines) if (line.faceName == thread.faceName) line].length == 0
      && [for (line in throughBottom.lines) if (line.faceName == thread.faceName) line].length == 0,
      "a through thread emits native end circle and 3/4 arc symbols from either open end");
    part = withThreads(part, [thread]);
    check(threaded.callouts.length == 1 && threaded.callouts[0].text.contains("M6 × 1")
      && threaded.callouts[0].text.contains("6H") && threaded.callouts[0].text.contains("8 mm deep"),
      "thread callouts derive size, pitch, tolerance and depth from the named thread data");
    var meterPart = cube();
    for (offset in 0...(meterPart.vertices.length / 8).toInt()) {
      meterPart.vertices.setDouble(offset * 8,
        meterPart.vertices.getDouble(offset * 8) * 0.001);
    }
    final edgeSegments = meterPart.edgeSegments;
    if (edgeSegments != null) {
      for (offset in 0...(edgeSegments.length / 8).toInt()) {
        edgeSegments.setDouble(offset * 8,
          edgeSegments.getDouble(offset * 8) * 0.001);
      }
    }
    final meterThread:ThreadRenderData = {
      faceName: thread.faceName,
      faceIndex: thread.faceIndex,
      spec: thread.spec,
      origin: [0.0005, 0.0005, 0.001],
      xDirection: [1, 0, 0],
      direction: [0, 0, 1],
      length: 0.008,
      ringAtStart: thread.ringAtStart,
      ringAtEnd: thread.ringAtEnd
    };
    meterPart = withThreads(meterPart, [meterThread]);
    final metricView = DrawingProjection.project(meterPart, 1.0,
      {id: "thread-end", direction: [0, 0, 1], up: [0, 1, 0]});
    check(Math.abs(metricView.bounds.minX - threaded.bounds.minX) < 1e-8 && Math.abs(metricView.bounds.maxY
      - threaded.bounds.maxY) < 1e-8 && metricView.callouts[0].text == threaded.callouts[0].text,
      "thread graphics and notes use part units while thread dimensions stay millimetric");
    final ballThread:ThreadRenderData = {
      faceName: "race:spherical.side",
      faceIndex: 4,
      spec: {
        designation: "BS8",
        majorDiameter: 8,
        pitch: 3,
        starts: 1,
        hand: ThreadHand.RightHand,
        internal: true,
        toleranceClass: "nominal",
        profile: ThreadProfile.Ball
      },
      origin: [0.5, 0.5, 1],
      xDirection: [1, 0, 0],
      direction: [0, 0, 1],
      length: 8,
      ringAtStart: false,
      ringAtEnd: true
    };
    part = withThreads(part, [ballThread]);
    final ballView = DrawingProjection.project(part, 0.001, {id: "ball-race", direction: [0, 0, 1], up: [0, 1, 0]});
    check(ballView.callouts.length == 0
      && [for (line in ballView.lines) if (line.faceName == ballThread.faceName) line].length == 0,
      "ball-race data does not masquerade as a screw-thread drawing symbol");
    final externalThread:ThreadRenderData = {
      faceName: "shank:cyl.side",
      faceIndex: 5,
      spec: {
        designation: "M6",
        majorDiameter: 6,
        pitch: 1,
        starts: 1,
        hand: ThreadHand.RightHand,
        internal: false,
        toleranceClass: "6g",
        profile: ThreadProfile.Metric
      },
      origin: [0.5, 0.5, 1],
      xDirection: [0, 1, 0],
      direction: [1, 0, 0],
      length: 8,
      ringAtStart: false,
      ringAtEnd: true
    };
    part = withThreads(part, [externalThread]);
    final externalView = DrawingProjection.project(part, 0.001,
      {id: "shaft-side", direction: [0, 0, 1], up: [0, 1, 0]});
    final externalLines = [for (line in externalView.lines) if (line.faceName == externalThread.faceName) line];
    check(externalLines.length >= 5 && [for (line in externalLines) if (line.style == "thread-major") line].length >= 3
      && externalView.callouts[0].text.contains("8 mm long")
      && [for (line in externalView.lines) if (line.faceName == null && line.style == "visible") line].length > 0,
      "a partial external thread retains its named interval, major/minor sides and end limit");
    final externalEndView = DrawingProjection.project(part,
      0.001, {id: "shaft-end", direction: [1, 0, 0], up: [0, 1, 0]});
    final extEndArcs = externalEndView.arcs ?? [];
    final extMajorArcs = [for (a in extEndArcs) if (a.faceName == externalThread.faceName
      && a.style == "thread-major") a];
    final extMinorArcs = [for (a in extEndArcs) if (a.faceName == externalThread.faceName
      && a.style == "thread-minor") a];
    check(extMajorArcs.length == 1 && Math.abs(Math.abs(extMajorArcs[0].sweepDeg) - 360.0) < 1e-4,
      "an end-on external thread draws the nominal major diameter as a native full circle");
    check(extMinorArcs.length == 1 && Math.abs(Math.abs(extMinorArcs[0].sweepDeg) - 270.0) < 1e-4,
      "an end-on external thread draws the minor diameter as a native three-quarter thin arc");
    part = withThreads(part, [thread]);
    final svg = DrawingSvgExporter.svg(threaded);
    check(svg.contains("<circle ") && svg.contains('<path d="M ')
      && svg.contains("data-style=\"thread-major\"")
      && svg.contains("data-face-name=\"bore:cyl.side\"") && svg.contains("data-style=\"callout-leader\"")
      && svg.contains("M6 × 1") && svg.contains("width=\"210mm\"") && svg.contains("Scale "),
      "the drawing artifact exports native circle/arc tags, line styles, named-face callout, physical page dimensions and view scale");
    final renamedThread:ThreadRenderData = {
      faceName: "bore:revised.side",
      faceIndex: thread.faceIndex,
      spec: thread.spec,
      origin: thread.origin,
      xDirection: thread.xDirection,
      direction: thread.direction,
      length: thread.length,
      ringAtStart: thread.ringAtStart,
      ringAtEnd: thread.ringAtEnd
    };
    part = withThreads(part, [renamedThread]);
    final renamed = DrawingProjection.project(part, 0.001, {id: "renamed-hole", direction: [0, 0, 1], up: [0, 1, 0]});
    check(renamed.callouts.length == 1 && renamed.callouts[0].faceName == renamedThread.faceName
      && [for (arc in renamed.arcs ?? []) if (arc.faceName == renamedThread.faceName) arc].length == 2,
      "projected symbols and callouts follow the edited named face from the same thread packet");
    rejects(() -> DrawingProjection.project(part, 0.001, {id: "bad", direction: [0, 0, 0], up: [0, 1, 0]}),
      "drawing views reject a zero projection direction");

    // DrawingKit Sheet / Viewport / SheetSvg / SheetPdf / BOM Table integration.
    final singleSheet = DrawingSvgExporter.singleViewSheet(threaded).unwrap();
    check(singleSheet.problem() == "" && singleSheet.width == 210 && singleSheet.height == 148
      && singleSheet.views.length == 1,
      "singleViewSheet produces a valid A5 DrawingKit Sheet with one viewport");
    final singleSheetSvg = SheetSvg.render(singleSheet).unwrap();
    check(singleSheetSvg.contains("data-style=\"thread-major\"")
      && singleSheetSvg.contains("data-style=\"thread-minor\"")
      && singleSheetSvg.contains("data-face-name=\"bore:cyl.side\"")
      && singleSheetSvg.contains("data-style=\"callout-leader\"")
      && singleSheetSvg.contains("M6 × 1"),
      "singleViewSheet SVG via SheetSvg preserves thread strokes, leaders and callout labels");

    final centreView:ProjectedDrawingView = {
      partId: hidden.partId,
      viewId: "front-with-centre",
      lengthUnit: hidden.lengthUnit,
      lines: hidden.lines.concat([{x1: 0.5, y1: -0.2, x2: 0.5, y2: 1.2, style: "centre"}]),
      callouts: hidden.callouts,
      bounds: hidden.bounds
    };
    final bomRows = [
      DrawingBomRow("1", "cube", "Tapped test block", "1", "6061-T6"),
      DrawingBomRow("2", "m6-screw", "ISO 4762 M6 x 8", "2", "A2-70")
    ];
    final sheetOptions = MechanicalSheetOptions(sheetId: "M101",
      project: "Materia Mechanical",
      title: "Tapped Block — Multi-View",
      number: "M101",
      format: "A3",
      bomTitle: "PARTS LIST",
      bomRows:,
      showDimensions: true);
    final multiSheet = DrawingSvgExporter.toSheet([centreView, section, threaded], sheetOptions).unwrap();
    check(multiSheet.problem() == "" && multiSheet.width == 420 && multiSheet.height == 297
      && multiSheet.views.length == 4,
      "multi-view mechanical sheet places three projected viewports and the BOM table without overlap or overflow");
    final bomVp = multiSheet.viewportById("bom");
    final frontVp = multiSheet.viewportById("front-with-centre");
    check(bomVp != null && bomVp.transform == null, "BOM table viewport has no model-space ViewportTransform");
    check(frontVp != null && frontVp.transform != null,
      "projected mechanical viewport carries an exact ViewportTransform");
    if (frontVp != null) {
      final paperPt = frontVp.modelToPaper(0.5, 0.5);
      final backPt = paperPt == null ? null : frontVp.paperToModel(paperPt.x, paperPt.y);
      check(backPt != null && Math.abs(backPt.x - 0.5) < 1e-6 && Math.abs(backPt.y - 0.5) < 1e-6,
        "projected viewport modelToPaper/paperToModel round-trips accurately");
    }
    final multiSvg = SheetSvg.render(multiSheet).unwrap();
    check(multiSvg.contains('width="420mm" height="297mm"')
      && multiSvg.contains("data-style=\"visible\"")
      && multiSvg.contains("data-style=\"hidden\"")
      && multiSvg.contains("stroke-dasharray=\"1.5 1.0\"")
      && multiSvg.contains("data-style=\"centre\"")
      && multiSvg.contains("stroke-dasharray=\"4.0 1.0 0.8 1.0\"")
      && multiSvg.contains("data-style=\"section\"")
      && multiSvg.contains("data-style=\"section-hatch\"")
      && multiSvg.contains("data-style=\"thread-major\"")
      && multiSvg.contains("data-style=\"dimension\"")
      && multiSvg.contains("PARTS LIST")
      && multiSvg.contains("Tapped test block")
      && multiSvg.contains("6061-T6")
      && multiSvg.contains("Materia Mechanical"),
      "multi-view SheetSvg preserves visible, hidden dashed, centreline, section, thread, dimension, title block and BOM marks");

    final revisedSheet = DrawingSvgExporter.toSheet([threaded],
      MechanicalSheetOptions(format: "A4",
      details: SheetDetails(drawnBy: "J. Matos", checkedBy: "QA", status: "ISSUED"),
      revision: DrawingRevision("A", "2026-12-26", "Initial mechanical release"))).unwrap();
    check(revisedSheet.problem() == "", "mechanical sheet with details and revision block validates cleanly");
    final revisedSvg = SheetSvg.render(revisedSheet).unwrap();
    check(revisedSvg.contains("DRAWN BY") && revisedSvg.contains("J. Matos") && revisedSvg.contains("REV A"),
      "mechanical sheet renders authorship details and revision metadata in the DrawingKit title block");

    check(SheetPdf.render([]).isErr(), "SheetPdf.render rejects an empty sheet list");
    check(SheetPdf.write([multiSheet], "bad.txt").isErr(), "SheetPdf.write rejects a non-.pdf destination");
    switch DrawingSvgExporter.pdf([centreView, section, threaded], sheetOptions) {
      case Ok(pdfBytes):
        final pdfHeader = pdfBytes.length >= 7 ? pdfBytes.sub(0, 7).toString() : "";
        check(pdfBytes.length > 1000 && pdfHeader == "%PDF-1.",
          'multi-view mechanical PDF via SheetPdf.render returns valid PDF bytes (len=${pdfBytes.length}, header=$pdfHeader)');

        final multiPagePdf = SheetPdf.render([multiSheet, revisedSheet], "Mechanical-Pack").unwrap();
        final multiPageHeader = multiPagePdf.length >= 7 ? multiPagePdf.sub(0, 7).toString() : "";
        check(multiPagePdf.length > pdfBytes.length && multiPageHeader == "%PDF-1.",
          'SheetPdf.render combines multiple mechanical sheets into a valid multi-page PDF');
      case Err(reason):
        check(false, 'multi-view mechanical PDF via SheetPdf.render failed: $reason');
    }

    final multiDxf = DrawingSvgExporter.dxf([centreView, section, threaded], sheetOptions).unwrap();
    check(multiDxf.contains("AC1009")
      && multiDxf.contains("DASHED")
      && multiDxf.contains("CENTER")
      && multiDxf.contains("HIDDEN")
      && multiDxf.contains("SECTION")
      && multiDxf.contains("HATCH")
      && multiDxf.contains("PARTS LIST")
      && multiDxf.contains("EOF"),
      "DrawingSvgExporter.dxf renders R12 ASCII DXF with engineering layers, dashed linetypes, and BOM text");
    check(SheetDxf.toR12Ascii("⌖ ∅0.1 ±0.05 90°") == "POS %%C0.1 %%P0.05 90%%D",
      "SheetDxf.toR12Ascii maps Unicode engineering and GD&T symbols to standard DXF R12 ASCII");

    check(DrawingSvgExporter.toSheet([]).isErr(), "toSheet rejects an empty view list");
    check(DrawingSvgExporter.toViewport(threaded, 10, 10, 0).isErr(), "toViewport rejects a non-positive scale");
    check(DrawingSvgExporter.toSheet([threaded], MechanicalSheetOptions(format: "B99")).isErr(),
      "toSheet rejects an unknown paper format");

    // Regression: mm-scale parts with coordinates > 2.147 units must not overflow 32-bit pointKey quantization.
    final largePts = [
      [-40.0, -25.0, 0.0],
      [40.0, -25.0, 0.0],
      [40.0, 25.0, 0.0],
      [-40.0, 25.0, 0.0],
      [-40.0, -25.0, 12.0],
      [40.0, -25.0, 12.0],
      [40.0, 25.0, 12.0],
      [-40.0, 25.0, 12.0]
    ];
    final largeVerts = Bytes.alloc(largePts.length * 24);
    final largeNorms = Bytes.alloc(largePts.length * 24);
    for (i in 0...largePts.length) {
      for (a in 0...3) largeVerts.setDouble(i * 24 + a * 8, largePts[i][a]);
    }
    final largeTris = [
      4,
      5,
      6,
      4,
      6,
      7,
      0,
      2,
      1,
      0,
      3,
      2,
      0,
      1,
      5,
      0,
      5,
      4,
      1,
      2,
      6,
      1,
      6,
      5,
      0,
      4,
      7,
      0,
      7,
      3,
      3,
      7,
      6,
      3,
      6,
      2
    ];
    final largeIdx = Bytes.alloc(largeTris.length * 4);
    for (i in 0...largeTris.length) largeIdx.setInt32(i * 4, largeTris[i]);
    final largeEdgePts = [
      [-40.0, -25.0, 0.0, 40.0, -25.0, 0.0],
      [40.0, -25.0, 0.0, 40.0, 25.0, 0.0],
      [40.0, 25.0, 0.0, -40.0, 25.0, 0.0],
      [-40.0, 25.0, 0.0, -40.0, -25.0, 0.0],
      [-40.0, -25.0, 12.0, 40.0, -25.0, 12.0],
      [40.0, -25.0, 12.0, 40.0, 25.0, 12.0],
      [40.0, 25.0, 12.0, -40.0, 25.0, 12.0],
      [-40.0, 25.0, 12.0, -40.0, -25.0, 12.0],
      [-40.0, -25.0, 0.0, -40.0, -25.0, 12.0],
      [40.0, -25.0, 0.0, 40.0, -25.0, 12.0],
      [40.0, 25.0, 0.0, 40.0, 25.0, 12.0],
      [-40.0, 25.0, 0.0, -40.0, 25.0, 12.0]
    ];
    final largeEdges = Bytes.alloc(largeEdgePts.length * 48);
    for (e in 0...largeEdgePts.length) {
      for (c in 0...6) largeEdges.setDouble(e * 48 + c * 8, largeEdgePts[e][c]);
    }
    final largePart:SceneArtifactPart = {
      id: "large-block",
      name: "Large Block",
      red: 0.5,
      green: 0.5,
      blue: 0.5,
      vertexCount: largePts.length,
      indexCount: largeTris.length,
      vertices: largeVerts,
      normals: largeNorms,
      indices: largeIdx,
      edgeSegments: largeEdges,
      edgeIds: Bytes.alloc(largeEdgePts.length * 4),
      faceRanges: []
    };
    final largeSection = DrawingProjection.project(largePart, 0.001, {
      id: "Section A-A",
      direction: [0.0, -1.0, 0.0],
      up: [0.0, 0.0, 1.0],
      section: DrawingSectionSpec(origin: [0.0, 0.0, 6.0], normal: [0.0, -1.0, 0.0], keepPositive: false)
    });
    check([for (line in largeSection.lines) if (line.style == "section") line].length >= 4
      && [for (line in largeSection.lines) if (line.style == "section-hatch") line].length >= 10,
      "mm-scale section projection closes and hatches parts exceeding 32-bit scaled coordinates");

    // Standard view specs + DrawingSvgExporter.writeFile dispatch (.svg, .dxf, unsupported extension).
    final stdSpecs = DrawingProjection.standardViewSpecs([0.0, 0.0, 6.0], {
      includeFront: true,
      includeTop: true,
      includeRight: true,
      includeIso: true,
      includeSection: true,
      sectionAxis: 1,
      showHiddenLines: true
    });
    check(stdSpecs.length == 5 && stdSpecs[0].id == "Front" && stdSpecs[3].id == "Isometric"
      && stdSpecs[4].id == "Section A-A" && stdSpecs[4].section != null,
      "standardViewSpecs produces Front/Top/Right/Isometric + Section A-A");
    final stdViews = [for (spec in stdSpecs) DrawingProjection.project(largePart, 0.001, spec)];
    final stdSheet = DrawingSvgExporter.toSheet(stdViews, MechanicalSheetOptions(format: "A3")).unwrap();
    scoped var outDir = TempDir.create("drawing-write-file").unwrap();
    final svgPath = Path.of(outDir.path).join("sheet.svg").toString();
    final dxfPath = Path.of(outDir.path).join("sheet.dxf").toString();
    final badPath = Path.of(outDir.path).join("sheet.txt").toString();
    check(DrawingSvgExporter.writeFile(stdSheet, svgPath).isOk() && Files.readText(svgPath).unwrap().contains("<svg"),
      "DrawingSvgExporter.writeFile writes valid SVG");
    check(DrawingSvgExporter.writeFile(stdSheet, dxfPath).isOk() && Files.readText(dxfPath).unwrap().contains("EOF"),
      "DrawingSvgExporter.writeFile writes valid R12 DXF");
    check(DrawingSvgExporter.writeFile(stdSheet, badPath).isErr(),
      "DrawingSvgExporter.writeFile rejects unsupported extensions");

    // Declarative `.drawing.hxon` round-trip and shared `MechanicalDrawingDocument.composeSheet`.
    final drawingSrc = 'drawing "M202" {\n'
      + '  source = "large-block.part.hxon"\n'
      + '  format = "A3"\n'
      + '  section = true\n'
      + '  drawn_by = "QA"\n'
      + '  revision = "B"\n'
      + '  balloon "1" #b1 { x = 120mm y = 40mm target_x = 100mm target_y = 60mm }\n'
      + '  gdt #g1 { symbol = "⌖" tolerance = "∅0.1" datum_a = "A" x = 150mm y = 55mm target_x = 110mm target_y = 65mm }\n'
      + '  detail "B" #d1 { parent = "Top" cx = 0mm cy = 0mm r = 12mm mag = 2.5 }\n'
      + '}\n';
    final parsedDrw = materia.project.drawing.MechanicalDrawingDocument.parseHxon(drawingSrc).unwrap();
    check(parsedDrw.sheetNumber == "M202" && parsedDrw.source == "large-block.part.hxon"
      && parsedDrw.includeSection && parsedDrw.drawnBy == "QA" && parsedDrw.revisionCode == "B"
      && parsedDrw.balloons.length == 1 && parsedDrw.gdtFrames.length == 1 && parsedDrw.detailViews.length == 1,
      "MechanicalDrawingDocument.parseHxon parses source, title block, annotations, and detail views");
    final roundTripped = materia.project.drawing.MechanicalDrawingDocument
      .parseHxon(materia.project.drawing.MechanicalDrawingDocument.toHxon(parsedDrw)).unwrap();
    check(roundTripped.sheetNumber == "M202" && roundTripped.source == "large-block.part.hxon"
      && roundTripped.detailViews.length == 1 && roundTripped.gdtFrames.length == 1,
      "MechanicalDrawingDocument.toHxon round-trips declaratively");
    final composed = materia.project.drawing.MechanicalDrawingDocument.composeSheet(parsedDrw, stdViews,
      [0.0, 0.0, 6.0],
      "Large Block", bomRows).unwrap();
    check(composed.sectionCutParentViewId == "Top"
      && composed.sheet.viewportById("Detail B") != null
      && composed.snapTargets.length > 0,
      "MechanicalDrawingDocument.composeSheet attaches section cut, detail viewport, annotations, and snap targets");

    // Native HLR circular loop consolidation + end-on SVG/DXF/SheetSnap parity + octagon/ellipse rejection.
    final boreEdges:Array<Array<Float>> = [
      // Outer 40x40 square on top face z=12
      [-20.0, -20.0, 12.0, 20.0, -20.0, 12.0],
      [20.0, -20.0, 12.0, 20.0, 20.0, 12.0],
      [20.0, 20.0, 12.0, -20.0, 20.0, 12.0],
      [-20.0, 20.0, 12.0, -20.0, -20.0, 12.0]
    ];
    // 24-segment circular bore centered at (5, -3) with radius 6 mm
    final boreSegs = 24;
    for (i in 0...boreSegs) {
      final a0 = i * 2.0 * Math.PI / boreSegs;
      final a1 = (i + 1) * 2.0 * Math.PI / boreSegs;
      boreEdges.push([
        5.0 + 6.0 * Math.cos(a0),
        -3.0 + 6.0 * Math.sin(a0),
        12.0,
        5.0 + 6.0 * Math.cos(a1),
        -3.0 + 6.0 * Math.sin(a1),
        12.0
      ]);
    }
    // Regular octagon (8 sides) centered at (-10, 10) with radius 4 mm — must stay straight lines!
    for (i in 0...8) {
      final a0 = i * 2.0 * Math.PI / 8.0;
      final a1 = (i + 1) * 2.0 * Math.PI / 8.0;
      boreEdges.push([
        -10.0 + 4.0 * Math.cos(a0),
        10.0 + 4.0 * Math.sin(a0),
        12.0,
        -10.0 + 4.0 * Math.cos(a1),
        10.0 + 4.0 * Math.sin(a1),
        12.0
      ]);
    }
    final boreEdgeBytes = Bytes.alloc(boreEdges.length * 48);
    for (e in 0...boreEdges.length) {
      for (c in 0...6) boreEdgeBytes.setDouble(e * 48 + c * 8, boreEdges[e][c]);
    }
    final borePart:SceneArtifactPart = {
      id: "bored-plate",
      name: "Bored Plate",
      red: 0.5,
      green: 0.5,
      blue: 0.5,
      vertexCount: largePts.length,
      indexCount: largeTris.length,
      vertices: largeVerts,
      normals: largeNorms,
      indices: largeIdx,
      edgeSegments: boreEdgeBytes,
      edgeIds: Bytes.alloc(boreEdges.length * 4),
      faceRanges: []
    };
    final boreTop = DrawingProjection.project(borePart, 0.001, {id: "Top", direction: [0, 0, 1], up: [0, 1, 0]});
    final topArcs = boreTop.arcs ?? [];
    check(topArcs.length == 1
      && Math.abs(topArcs[0].cx - 5.0) < 1e-3
      && Math.abs(topArcs[0].cy - (-3.0)) < 1e-3
      && Math.abs(topArcs[0].radius - 6.0) < 1e-3
      && Math.abs(Math.abs(topArcs[0].sweepDeg) - 360.0) < 1e-3,
      'consolidateCircularArcs collapses 24-segment circular bore to 1 exact DrawingArc (arcs=${topArcs.length})');
    // 4 square edges + 8 octagon edges = 12 lines preserved untouched
    check(boreTop.lines.length == 12,
      'square and regular octagon stay as exact DrawingLine segments (lines=${boreTop.lines.length})');

    // Isometric projection turns the circle into an ellipse and must NOT falsely merge into a circular arc.
    final inv3 = 1.0 / Math.sqrt(3.0);
    final inv6 = 1.0 / Math.sqrt(6.0);
    final boreIso = DrawingProjection.project(borePart, 0.001, {
      id: "Isometric",
      direction: [inv3, -inv3, inv3],
      up: [-inv6, inv6, 2.0 * inv6]
    });
    check((boreIso.arcs ?? []).length == 0,
      'isometric elliptical projection is not falsely merged into a circular DrawingArc');

    // Native Mark.Circle in DrawingSvgExporter.toViewport, SVG <circle>, DXF CIRCLE, and exact SheetSnap circle.
    final boreSheet = DrawingSvgExporter.toSheet([boreTop], MechanicalSheetOptions(format: "A4")).unwrap();
    final boreVp = boreSheet.viewportById("Top");
    check(boreVp != null && boreVp.marks.exists(m -> m.match(Circle(_, _, _, _, _))),
      "DrawingSvgExporter.toViewport emits native Mark.Circle for consolidated DrawingArc");
    final boreSvg = SheetSvg.render(boreSheet).unwrap();
    check(boreSvg.contains("<circle "), "exported mechanical SVG emits native <circle> for circular bore");
    final boreDxf = SheetDxf.render(boreSheet).unwrap();
    check(boreDxf.contains("0\nCIRCLE\n"), "exported mechanical DXF emits native R12 CIRCLE for circular bore");
    final boreSnaps = SheetSnap.extract(boreSheet);
    final snappedCircle = boreSnaps.find(s -> s.viewId == "Top" && s.kind == "circle");
    check(snappedCircle != null
      && Math.abs(snappedCircle.modelX - 5.0) < 0.05
      && Math.abs(snappedCircle.modelY - (-3.0)) < 0.05
      && Math.abs(snappedCircle.radiusModel - 6.0) < 0.05,
      'SheetSnap.extract finds exact native circle center and radius (snap=$snappedCircle)');

    // Open circular arc consolidation: 8-segment 90° corner fillet attached to straight edges.
    final filletEdges:Array<Array<Float>> = [
      [0.0, 0.0, 12.0, 15.0, 0.0, 12.0],
      [20.0, 5.0, 12.0, 20.0, 20.0, 12.0],
      [20.0, 20.0, 12.0, 0.0, 20.0, 12.0],
      [0.0, 20.0, 12.0, 0.0, 0.0, 12.0]
    ];
    final filletSegs = 8;
    for (i in 0...filletSegs) {
      final a0 = -Math.PI / 2.0 + i * (Math.PI / 2.0) / filletSegs;
      final a1 = -Math.PI / 2.0 + (i + 1) * (Math.PI / 2.0) / filletSegs;
      filletEdges.push([
        15.0 + 5.0 * Math.cos(a0),
        5.0 + 5.0 * Math.sin(a0),
        12.0,
        15.0 + 5.0 * Math.cos(a1),
        5.0 + 5.0 * Math.sin(a1),
        12.0
      ]);
    }
    final filletBytes = Bytes.alloc(filletEdges.length * 48);
    for (e in 0...filletEdges.length) {
      for (c in 0...6) filletBytes.setDouble(e * 48 + c * 8, filletEdges[e][c]);
    }
    final filletPart:SceneArtifactPart = {
      id: "fillet-plate",
      name: "Fillet Plate",
      red: 0.5,
      green: 0.5,
      blue: 0.5,
      vertexCount: largePts.length,
      indexCount: largeTris.length,
      vertices: largeVerts,
      normals: largeNorms,
      indices: largeIdx,
      edgeSegments: filletBytes,
      edgeIds: Bytes.alloc(filletEdges.length * 4),
      faceRanges: []
    };
    final filletTop = DrawingProjection.project(filletPart, 0.001, {id: "Top", direction: [0, 0, 1], up: [0, 1, 0]});
    final filletArcs = filletTop.arcs ?? [];
    check(filletArcs.length == 1
      && Math.abs(filletArcs[0].cx - 15.0) < 1e-3
      && Math.abs(filletArcs[0].cy - 5.0) < 1e-3
      && Math.abs(filletArcs[0].radius - 5.0) < 1e-3
      && Math.abs(Math.abs(filletArcs[0].sweepDeg) - 90.0) < 1e-2
      && filletTop.lines.length == 4,
      'consolidateCircularArcs collapses 8-segment 90° corner fillet into 1 exact DrawingArc leaving 4 straight edges (arcs=${filletArcs.length}, lines=${filletTop.lines.length})');

    // Shared `AssemblyDrawingMerge.mergeSceneParts` & `composeAutoSheet`
    final mergedAsm = materia.project.drawing.AssemblyDrawingMerge.mergeSceneParts("Pair", [
      {part: largePart, frame: materia.assembly.AssemblyFrames.identity(), componentId: "blk", label: "Block A"},
      {
        part: largePart,
        frame: materia.assembly.AssemblyFrames.withTranslation(materia.assembly.AssemblyFrames.identity(), 100.0, 0.0,
          0.0),
        componentId: "blk",
        label: "Block B"
      }
    ], 0.5);
    check(mergedAsm.artifact.vertexCount == largePart.vertexCount * 2
      && mergedAsm.bomRows.length == 1 && mergedAsm.bomRows[0].quantity == "2",
      "AssemblyDrawingMerge.mergeSceneParts merges posed parts, transforms geometry, and aggregates BOM counts");
    final autoComposed = materia.project.drawing.AssemblyDrawingMerge.composeAutoSheet(mergedAsm.artifact, 0.001,
      mergedAsm.center, "Pair", mergedAsm.bomRows).unwrap();
    check(autoComposed.viewCount >= 3 && autoComposed.bomLineCount == 1 && autoComposed.sheet.problem() == "",
      "AssemblyDrawingMerge.composeAutoSheet projects and fits a valid multi-view drawing sheet");
    final fallbackComposed = materia.project.drawing.MechanicalDrawingDocument
      .composeSheetWithFallback(materia.project.drawing.MechanicalDrawingDocument.withFormat(parsedDrw, "A3"), stdViews,
      [
        0.0,
        0.0,
        6.0
      ], "Plate",
      [DrawingBomRow("1", "plate-1", "Plate", "1", "Steel")]).unwrap();
    check(fallbackComposed.sheet.views.length >= 4 && fallbackComposed.sheet.problem() == "",
      "MechanicalDrawingDocument.composeSheetWithFallback composes valid sheet");

    // Wave 2: HoleCalloutExtractor + DrawingAnnotationGenerator (centermarks, BCD pitch circle,
    // concentric counterbore/countersink grouping, thread callouts, pitch dimensions, SVG/DXF/PDF).
    final flangeHxon =
      'part "Flange" #fl1 {\n'
      + '  param "bore_d" #p_b { value = 6.6mm export = true }\n'
      + '  hole "Center" #h0 { target = #c1 diameter = 20mm through_all = true }\n'
      + '  hole "BoltCircle" #h1 {\n'
      + '    target = #h0\n'
      + '    diameter = param.bore_d.value\n'
      + '    counterbore_diameter = 11mm\n'
      + '    counterbore_depth = 6.5mm\n'
      + '    through_all = true\n'
      + '    bolt_circle_diameter = 80mm\n'
      + '    count = 6\n'
      + '  }\n'
      + '  thread "M8Tap" #t1 { target = #h1 diameter = 8mm pitch = 1.25mm length = 16mm side = "internal" cosmetic = true }\n'
      + '}\n';
    final extractedMeta = HoleCalloutExtractor.extractFromHxonPart(flangeHxon);
    check(extractedMeta.holes.length == 7 && extractedMeta.threads.length == 1,
      'HoleCalloutExtractor extracts 1 center bore + 6 expanded BCD holes + 1 thread (holes=${extractedMeta.holes.length}, threads=${extractedMeta.threads.length})');

    final flangeArcs:Array<DrawingArc> = [
      {cx: 0.0, cy: 0.0, radius: 55.0, startDeg: 0.0, sweepDeg: 360.0, style: "visible"},
      {cx: 0.0, cy: 0.0, radius: 10.0, startDeg: 0.0, sweepDeg: 360.0, style: "visible"}
    ];
    for (k in 0...6) {
      final rad = k * 60.0 * Math.PI / 180.0;
      final hx = 40.0 * Math.cos(rad);
      final hy = 40.0 * Math.sin(rad);
      flangeArcs.push({cx: hx, cy: hy, radius: 3.3, startDeg: 0.0, sweepDeg: 360.0, style: "visible"});
      flangeArcs.push({cx: hx, cy: hy, radius: 5.5, startDeg: 0.0, sweepDeg: 360.0, style: "visible"});
    }
    final flangeBounds = DrawingBounds(-55.0, -55.0, 55.0, 55.0);
    final flangeAnn = DrawingAnnotationGenerator.generate("Top", flangeArcs, [], flangeBounds, {
      dirX: 0.0,
      dirY: 0.0,
      dirZ: 1.0,
      rightX: 1.0,
      rightY: 0.0,
      rightZ: 0.0,
      upX: 0.0,
      upY: 1.0,
      upZ: 0.0,
      unitScale: 1.0
    }, extractedMeta);
    check(flangeAnn.pitchCircles.length == 1 && Math.abs(flangeAnn.pitchCircles[0].radius - 40.0) < 0.05,
      "DrawingAnnotationGenerator detects 80 mm BCD pitch circle on 6 counterbored holes");
    check(flangeAnn.centermarks.length >= 14,
      "DrawingAnnotationGenerator emits merged centermarks and radial BCD ticks");
    check(flangeAnn.holeCallouts.exists(c -> c.text == "6× Ø6.6 THRU ⌴ Ø11.0 ↧6.5 ON Ø80.0 BCD"),
      "DrawingAnnotationGenerator formats counterbored BCD callout");
    check(flangeAnn.holeCallouts.exists(c -> c.text == "Ø20.0 THRU"),
      "DrawingAnnotationGenerator formats center bore callout");
    check(flangeAnn.holeCallouts.exists(c -> c.text == "M8×1.25 ↧16.0"),
      "DrawingAnnotationGenerator formats ISO metric thread callout");

    final flangeView:ProjectedDrawingView = {
      partId: "flange",
      viewId: "Top",
      lengthUnit: "mm",
      lines: [],
      arcs: flangeArcs,
      callouts: [],
      bounds: flangeBounds,
      annotations: flangeAnn
    };
    final flangeSheet = DrawingSvgExporter.toSheet([flangeView], MechanicalSheetOptions(sheetId: "M301",
      title: "Mounting Flange", number: "M301", format: "A4", showDimensions: true)).unwrap();
    check(flangeSheet.problem() == "", "Annotated flange sheet validates cleanly");
    final flangeSvg = SheetSvg.render(flangeSheet).unwrap();
    check(flangeSvg.contains('<g class="centerlines">') && flangeSvg.contains('<g class="dimensions">')
      && flangeSvg.contains('<g class="callouts">') && flangeSvg.contains('data-style="pitch-circle"')
      && flangeSvg.contains("6× Ø6.6 THRU ⌴ Ø11.0 ↧6.5 ON Ø80.0 BCD"),
      "Flange SVG emits semantic centerlines/dimensions/callouts groups and BCD callout");
    final flangeDxf = SheetDxf.render(flangeSheet).unwrap();
    final flangeDxfParsed = DxfReader.tryRead(flangeDxf).unwrap();
    check(flangeDxfParsed.warnings.length == 0
      && flangeDxf.contains("6x %%C6.6 THRU CBORE %%C11.0 DP 6.5 ON %%C80.0 BCD")
      && flangeDxfParsed.curves.exists(c -> c.layer == "CENTER" && c.entity.startsWith("CIRCLE:"))
      && flangeDxfParsed.curves.exists(c -> c.layer == "CALLOUTS"),
      "Flange DXF emits CENTER pitch circle, CALLOUTS leaders, and R12 ASCII callout text with 0 DxfReader warnings");
    final flangePdf = SheetPdf.render([flangeSheet], "Mounting Flange").unwrap();
    check(flangePdf.length > 2000 && flangePdf.sub(0, 8).toString() == "%PDF-1.7",
      "Flange PDF renders valid PDF/A-2b bytes");

    return assertions;
  }
}
