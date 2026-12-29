import materia.cad.sheetmetal.DxfContours;
import materia.drawing.dxf.Drawing2D;
import materia.drawing.dxf.DrawingEntity;
import materia.drawing.dxf.Dxf;
import materia.drawing.dxf.DxfReader;
import materia.drawing.dxf.DxfSpline;
import materia.drawing.dxf.Segment;
import materia.drawing.dxf.DxfError.DxfErrors;
import materia.drawing.dxf.DxfReader.DxfCurve;
import materia.spatial.Vec2;

class DxfImportChecks {
  static var assertions = 0;
  static function check(ok:Bool, label:String):Void {
    assertions++;
    if (!ok) throw label;
  }
  static function near(a:Float, b:Float, label:String, tol:Float = 1e-8):Void check(Math.abs(a - b) <= tol, label);
  static function rejects(action:() -> Void, label:String):Void {
    var failed = false;
    try action() catch (_:Exception) failed = true;
    check(failed, label);
  }
  static function document(entities:String,
      header:String = "", blocks:String = ""):String return '0\nSECTION\n2\nHEADER\n' + header + '0\nENDSEC\n' + (blocks
    == "" ? "" : '0\nSECTION\n2\nBLOCKS\n'
    + blocks + '0\nENDSEC\n') + '0\nSECTION\n2\nENTITIES\n' + entities + '0\nENDSEC\n0\nEOF\n';
  static function rectangle(x:Float, y:Float, w:Float, h:Float, layer:String):Array<DxfCurve> {
    final p = [Vec2(x, y), Vec2(x + w, y), Vec2(x + w, y + h), Vec2(x, y + h)];
    return [for (i in 0...4) DxfCurve(layer, Segment.line(p[i], p[(i + 1) % 4]), 'e$i')];
  }
  static function writer():Void {
    final entities:Array<DrawingEntity> = [for (c in rectangle(0, 0, 100, 80, "OUTLINE")) Curve(Outline, c.segment)];
    entities.push(Curve(Outline, Segment.arc(Vec2(40, 40), 5, 0, 2 * Math.PI)));
    entities.push(Curve(Etch, Segment.arc(Vec2(20, 20), 3, 0.3, -1.7)));
    entities.push(Label(Text, Vec2(4, 5), 2, "cabinet"));
    final drawing = Drawing2D(entities);
    final read = Dxf.read(Dxf.write(drawing));
    check(read.curves.length == 6 && read.labels.length == 1 && read.assumedUnits,
      "R12 writer round trip and explicit unitless assumption");
    final output = DxfReader.drawing(read).entities();
    near(read.curves[5].segment.sweep, -1.7, "negative-Z OCS preserves clockwise sweep");
    near(read.curves[5].segment.start.distanceTo(Vec2(20 + 3 * Math.cos(0.3), 20 + 3 * Math.sin(0.3))),
      0,
      "clockwise arc start in WCS");
    check(output.length == entities.length && read.labels[0].text == "cabinet", "annotations survive round trip");
    final assembled = DxfContours.assemble([for (c in read.curves) if (c.layer == "OUTLINE") c]);
    check(assembled.parts.length == 1 && assembled.parts[0].holes.length == 1 && assembled.gaps.length == 0,
      "circle nested as exact hole");
    near(assembled.parts[0].outline.area(), 8000 - 25 * Math.PI, "exact circular hole area");
  }
  static function bulges():Void {
    final poly = '0\nLWPOLYLINE\n8\nCUT\n90\n2\n70\n1\n10\n0\n20\n0\n42\n1\n10\n20\n20\n0\n42\n1\n';
    final curves = Dxf.read(document(poly)).curves;
    check(curves.length == 2 && !curves[0].segment.isLine(), "bulge remains an exact arc");
    near(curves[0].segment.radius, 10, "bulge radius");
    near(curves[0].segment.sweep, Math.PI, "bulge sweep");
    near(DxfContours.assemble(curves).parts[0].outline.area(), 100 * Math.PI, "two bulges enclose a circle");
    final old =
      '0\nPOLYLINE\n8\nCUT\n70\n1\n0\nVERTEX\n10\n0\n20\n0\n42\n1\n0\nVERTEX\n10\n20\n20\n0\n42\n1\n0\nSEQEND\n';
    near(DxfContours.assemble(Dxf.read(document(old)).curves).parts[0].outline.area(),
      100 * Math.PI,
      "R12 POLYLINE bulges");
  }
  static function gaps():Void {
    final edges = rectangle(0, 0, 100, 80, "CUT");
    edges[3] = edges[3] with {segment: Segment.line(Vec2(0, 80), Vec2(0, 0.02))};
    final shuffled = [edges[2], edges[0], edges[3], edges[1]];
    var result = DxfContours.assemble(shuffled, 0.05);
    check(result.parts.length == 1 && result.gaps.length == 0, "unordered contour closes its 0.02 mm gap");
    near(result.parts[0].outline.area(), 8000, "gap bridge preserves boundary");
    result = DxfContours.assemble(shuffled, 0.005);
    check(result.parts.length == 0 && result.gaps.length == 1, "larger gap remains an actionable diagnostic");
    near(result.gaps[0].distance, 0.02, "reported gap distance");
    near(result.gaps[0].position.x, 0, "reported gap location");
    final all = rectangle(0, 0, 100, 100, "OUTER").concat(rectangle(10, 10, 20, 20, "HOLES")).concat(rectangle(15,
      15,
      5,
      5,
      "OUTER"));
    final operations:Map<String, String> = ["OUTER" => "profile", "HOLES" => "profile"];
    result = DxfContours.assemble(all, 0.05, operations);
    check(result.parts.length == 2 && result.parts[0].holes.length == 1, "layer mapping permits holes and islands");
    check(result.parts[0].outer.operation == "profile" && result.parts[0].holes[0].layer == "HOLES",
      "source layer and operation both retained");
    rejects(() -> DxfContours.assemble(rectangle(0, 0, 10, 10, "CUT").concat(rectangle(5, 5, 10, 10, "CUT"))),
      "intersecting contours refused");
  }
  static function inserts():Void {
    final block = '0\nBLOCK\n2\nunit\n10\n1\n20\n1\n0\nCIRCLE\n8\n0\n10\n2\n20\n1\n40\n1\n0\nENDBLK\n';
    final insert = '0\nINSERT\n8\nDRILL\n2\nunit\n10\n10\n20\n20\n41\n2\n42\n2\n50\n90\n70\n2\n44\n5\n';
    final d = Dxf.read(document(insert, "9\n$INSUNITS\n70\n1\n", block));
    check(!d.assumedUnits && d.curves.length == 2 && d.curves[0].layer == "DRILL",
      "INSERT arrays, inherited layer and inch units");
    final arc = d.curves[0].segment;
    near(arc.radius, 50.8, "INSERT scale and units");
    near(arc.arcCenter().x, 254, "block base X");
    near(arc.arcCenter().y, 558.8, "block base, rotation and translation");
    near(d.curves[1].segment.arcCenter().y, 685.8, "rotated array spacing independent of scale");
    final ellipse = Dxf.read(document(insert.replace('42\n2\n', '42\n1\n'), '', block), {tolerance: 0.002});
    check(ellipse.curves.length > 20 && ellipse.curves[0].segment.isLine(),
      "nonuniform insert yields tolerance-bounded ellipse chords");
    final nested = block + '0\nBLOCK\n2\nnested\n0\nINSERT\n2\nunit\n10\n3\n20\n4\n0\nENDBLK\n';
    final nestedRead = Dxf.read(document('0\nINSERT\n8\nCUT\n2\nnested\n10\n10\n20\n20\n', '', nested));
    check(nestedRead.curves.length == 1 && nestedRead.curves[0].layer == "CUT", "nested INSERT layer inheritance");
    near(nestedRead.curves[0].segment.arcCenter().x, 14, "nested INSERT transform composition");
    rejects(() -> Dxf.read(document('0\nINSERT\n2\nmissing\n')), "missing block refused");
    final recursive = '0\nBLOCK\n2\nloop\n0\nINSERT\n2\nloop\n0\nENDBLK\n';
    rejects(() -> Dxf.read(document('0\nINSERT\n2\nloop\n', '', recursive)), "recursive block refused");
  }
  static function deBoor(points:Array<Vec2>, weights:Array<Float>, knots:Array<Float>, degree:Int, t:Float):Vec2 {
    var k = degree;
    while (k < points.length - 1 && knots[k + 1] <= t) k++;
    final d = [for (i in k - degree...k + 1) [points[i].x * weights[i], points[i].y * weights[i], weights[i]]];
    for (r in 1...degree + 1) {
      for (step in 0...degree - r + 1) {
        final j = degree - step;
        final i = k - degree + j;
        final alpha = (t - knots[i]) / (knots[i + degree - r + 1] - knots[i]);
        for (axis in 0...3) d[j][axis] = (1 - alpha) * d[j - 1][axis] + alpha * d[j][axis];
      }
    }
    return Vec2(d[degree][0] / d[degree][2], d[degree][1] / d[degree][2]);
  }
  static function splineOracle(points:Array<Vec2>, weights:Array<Float>, knots:Array<Float>, degree:Int):Void {
    final segments = DxfSpline.sample(points, weights, knots, degree, 0.001);
    var worst = 0.0;
    for (step in 0...501) {
      final t = knots[degree] + (knots[points.length] - knots[degree]) * step / 500;
      final p = deBoor(points, weights, knots, degree, t);
      var nearest = Math.POSITIVE_INFINITY;
      for (s in segments) {
        final dx = s.end.x - s.start.x;
        final dy = s.end.y - s.start.y;
        final f = Math.max(0, Math.min(1, ((p.x - s.start.x) * dx + (p.y - s.start.y) * dy) / (dx * dx + dy * dy)));
        nearest = Math.min(nearest, p.distanceTo(s.point(f)));
      }
      worst = Math.max(worst, nearest);
    }
    check(worst <= 0.001 + 1e-10, "Bezier subdivision agrees with independent de Boor evaluation within tolerance");
  }
  static function splines():Void {
    final spline =
      '0\nSPLINE\n8\nCUT\n70\n12\n71\n2\n72\n6\n73\n3\n40\n0\n40\n0\n40\n0\n40\n1\n40\n1\n40\n1\n41\n1\n41\n0.7071067811865476\n41\n1\n10\n1\n20\n0\n10\n1\n20\n1\n10\n0\n20\n1\n';
    final d = Dxf.read(document(spline), {tolerance: 0.0005});
    var error = 0.0;
    for (c in d.curves) {
      for (i in 0...9) {
        final p = c.segment.point(i / 8);
        error = Math.max(error, Math.abs(Math.sqrt(p.x * p.x + p.y * p.y) - 1));
      }
    }
    check(d.curves.length > 8 && error <= 0.0005,
      "positive rational spline is within declared tolerance of the exact quarter circle");
    final points = [Vec2(0, 0), Vec2(1, 1), Vec2(2, 0)];
    final samples = DxfSpline.sample(points, [1.0, 1.0, 1.0], [0.0, 0.0, 0.0, 0.5, 1.0, 1.0], 2, 0.001);
    check(samples.length > 1, "nonuniform spline knots are refined");
    final open = DxfSpline.sample(points, [1.0, 1.0, 1.0], [0.0, 1.0, 2.0, 3.0, 4.0, 5.0], 2, 0.001);
    near(open[0].start.x, 0.5, "unclamped spline domain start");
    near(open[open.length - 1].end.x, 1.5, "unclamped spline domain end");
    splineOracle(points, [1.0, 1.0, 1.0], [0.0, 1.0, 2.0, 3.0, 4.0, 5.0], 2);
    splineOracle(points, [1.0, 0.7, 1.0], [0.0, 0.0, 0.0, 0.5, 1.0, 1.0], 2);
    splineOracle([Vec2(0, 0), Vec2(1, 2), Vec2(3, -1), Vec2(5, 1)],
      [1.0, 0.8, 1.3, 1.0],
      [0.0, 0.0, 0.0, 0.4, 1.0, 1.0, 1.0],
      2);
    splineOracle([Vec2(0, 0), Vec2(1, 2), Vec2(3, -1), Vec2(5, 1)],
      [1.0, 0.8, 1.3, 1.0],
      [0.0, 1.0, 2.0, 3.0, 4.0, 5.0, 6.0, 7.0],
      3);
    splineOracle([Vec2(0, 0), Vec2(1, 2), Vec2(3, -1), Vec2(5, 1), Vec2(7, 0)],
      [1.0, 0.8, 1.3, 1.0, 1.0],
      [0.0, 0.0, 0.0, 0.0, 0.35, 1.0, 1.0, 1.0, 1.0],
      3);
    rejects(() -> DxfSpline.sample(points, [1.0, -1.0, 1.0], [0.0, 0.0, 0.0, 1.0, 1.0, 1.0], 2, 0.01),
      "nonpositive spline weights refused");
  }
  public static function run():Void {
    assertions = 0;
    writer();
    bulges();
    gaps();
    inserts();
    splines();
    rejects(() -> Dxf.read(document('0\nELLIPSE\n')), "unhandled cutting geometry is not silently dropped");
    check(Dxf.read(document('0\nELLIPSE\n'), {allowUnsupported: true}).warnings.length == 1,
      "explicit diagnostic mode reports unsupported geometry");
    rejects(() -> Dxf.read(document('0\nLINE\n10\n0\n20\n0\n11\n1\n21\n1\n31\n2\n')),
      "nonplanar sheet geometry refused");
    switch Dxf.tryRead(document('0\nLINE\n8\nCUT\n10\n0\n20\n0\n11\n10\n21\n0\n')) {
      case Ok(doc):
        check(doc.curves.length == 1, "Dxf.tryRead decodes valid line");
        switch DxfReader.tryDrawing(doc) {
          case Ok(drw): check(drw.entities().length == 1, "DxfReader.tryDrawing converts valid doc");
          case Err(err): throw 'unexpected tryDrawing error: ${DxfErrors.format(err)}';
        }
      case Err(err): throw 'unexpected tryRead error: ${DxfErrors.format(err)}';
    }
    switch Dxf.tryRead(document("", "9\n$INSUNITS\n70\n999\n")) {
      case Err(UnsupportedUnits(999)):
      case other: throw 'expected UnsupportedUnits(999), got $other';
    }
    switch Dxf.tryRead(document('0\nELLIPSE\n')) {
      case Err(UnsupportedContent(_)):
      case other: throw 'expected UnsupportedContent, got $other';
    }
    switch Dxf.tryRead("0\n") {
      case Err(InvalidDocument(_)):
      case other: throw 'expected InvalidDocument, got $other';
    }
    println('DXF import checks passed ($assertions assertions)');
  }
  static function main():Void run();
}
