import materia.cad.modeling.Part;
import materia.machine.tooling.ToolingBlock;
import materia.tooling.casting.CastingMoldPlan.MoldBox;
import materia.tooling.process.FillAnalysis;
import materia.tooling.process.OrthogonalSections;
import materia.tooling.process.OrthogonalSections.SectionAxis;

/** Independent BREP checks for the neutral exact event-plane fill calculation. */
class ProcessNativeTests {
  static var assertions = 0;

  static function check(ok:Bool, message:String):Void {
    assertions++;
    if (!ok) throw message;
  }

  static function box(x:Float, z:Float, width:Float, height:Float):MoldBox return {
    x: x,
    y: 0,
    z: z,
    width: width,
    depth: 2,
    height: height
  };

  static function verify(vented:Bool):Void {
    final cells = [box(0, 0, 2, 10), box(2, 0, 2, 2), box(4, 0, 4, 6)];
    if (vented) cells.push(box(6, 6, 2, 4));
    final report = FillAnalysis.analyze("fixture",
      cells,
      [{id: "ceiling", box: box(4, 6, 4, 4)}],
      10,
      {
        sourceFingerprint: "source",
        processFingerprint: "process",
        cores: [],
        densityKgM3: 2400,
        gravityMps2: 9.80665,
        pourRateMm3PerSecond: null,
        maximumAirEscapeWidthMm: null,
        extraLevels: [1, 3, 5, 9]
      });
    final owned:Array<Part> = [];
    defer {
      for (part in owned) {
        if (!part.shape.isClosed()) part.close();
      }
    }
    for (b in cells) owned.push(ToolingBlock.placedBox(b));
    final source = Part.fuseAll(owned);
    owned.push(source);
    final expectedKey = vented ? "region-309f3c650a5f2104caa68736" : "region-af25c6ff7f81cebabb25d66c";
    check(materia.machine.tooling.CastingFillGeometry.componentKey(source) == expectedKey,
      "Caching canonical vertex keys preserves the established native component identity");
    check(Math.abs(source.volume() - report.geometricResinVolumeMm3) < 1e-7,
      "fill region agrees with fused BREP volume");
    final trappedParts:Array<Part> = [];
    for (pocket in report.trappedPockets) {
      final boxes = switch pocket.geometry {
        case Rectilinear(boxes, _):
          boxes;
        case CadAirAbove(_, _):
          throw "This independent control requires the box fast path";
      };
      for (box in boxes) {
        final part = ToolingBlock.placedBox(box);
        owned.push(part);
        trappedParts.push(part);
      }
    }
    final fluid = trappedParts.length == 0 ? source : source.subtractAll(trappedParts);
    if (fluid != source) owned.push(fluid);
    check(Math.abs(fluid.volume() - report.totalMixVolumeMm3) < 1e-7,
      "actual liquid quantity excludes BREP trapped-air region");
    for (level in report.levels) {
      if (level.heightMm == 0) continue;
      final mask = ToolingBlock.placedBox({x: -1, y: -1, z: -1, width: 10, depth: 4, height: level.heightMm + 1});
      owned.push(mask);
      final below = fluid.intersect(mask);
      owned.push(below);
      check(Math.abs(below.volume() - level.mixVolumeMm3) < 1e-7,
        "fill curve agrees with independent BREP intersection at " + level.heightMm);
    }
    final sections = OrthogonalSections.analyze("fixture", "source", cells, []);
    for (axis in [SectionAxis.X, SectionAxis.Y, SectionAxis.Z]) {
      final pieces:Array<Part> = [];
      for (span in sections.spans) {
        if (span.axis == axis) {
          for (strip in span.strips) {
            final part = ToolingBlock.placedBox(strip);
            owned.push(part);
            pieces.push(part);
          }
        }
      }
      final rebuilt = Part.fuseAll(pieces);
      owned.push(rebuilt);
      final missing = source.subtract(rebuilt);
      final extra = rebuilt.subtract(source);
      owned.push(missing);
      owned.push(extra);
      check(missing.volume() + extra.volume() < 1e-7,
        "opposing-face sections reconstruct BREP by symmetric difference on axis " + axis);
    }
    final mask = ToolingBlock.placedBox({x: -1, y: -1, z: 2, width: 10, depth: 4, height: 9});
    owned.push(mask);
    final air = source.intersect(mask);
    owned.push(air);
    final count = air.shape.subshapeCount(CadKit.ShapeKind.Solid);
    check(count == 2, "BREP confirms topology at neck closure plane: vented=" + vented + ", count=" + count);
    check(report.trappedPockets.length == (vented ? 0 : 1), "neutral trapped component count matches BREP topology");
    {
      var trappedVolume = 0.0;
      for (i in 0...count) {
        final solid = air.shape.subshape(CadKit.ShapeKind.Solid, i);
        defer solid.close();
        if (solid.bounds().get_max().get_z() < 10 - 1e-7) trappedVolume += solid.volume();
      }
      check(Math.abs(trappedVolume - (vented ? 0 : report.trappedPockets[0].volumeMm3)) < 1e-7,
        "trapped-air limiting volume agrees with BREP component");
    }
  }

  static function verifyJunction():Void {
    final boxes:Array<MoldBox> = [
      {x: -5, y: -1, z: -4, width: 10, depth: 2, height: 8},
      {x: -1, y: -5, z: -4, width: 2, depth: 10, height: 8}
    ];
    final report = materia.tooling.process.JunctionThickness.analyze("junction",
      "source",
      boxes,
      [],
      {diameterToleranceMm: 0.01, maximumCells: 50000});
    final owned:Array<Part> = [];
    defer {
      for (part in owned) {
        if (!part.shape.isClosed()) part.close();
      }
    }
    final blocks:Array<Part> = [];
    for (box in boxes) {
      final part = ToolingBlock.placedBox(box);
      owned.push(part);
      blocks.push(part);
    }
    final source = Part.fuseAll(blocks);
    owned.push(source);
    var area = 0.0;
    for (face in report.faces) {
      final b = face.region;
      area += if (face.axis
        == SectionAxis.X) b.depth * b.height else if (face.axis == SectionAxis.Y) b.width * b.height
        else b.width * b.depth;
    }
    check(Math.abs(source.shape.area() - area) < 1e-7, "exposed rectangles agree with independent BREP surface area");
    for (extra in [-1e-6, 0.01]) {
      final ball = Part(materia.cad.Shape.sphere(report.lowerDiameterMm / 2 + extra));
      owned.push(ball);
      final placed = ball.translated(materia.cad.modeling.Vector(report.witness.x, report.witness.y, report.witness.z));
      owned.push(placed);
      final outside = placed.subtract(source);
      owned.push(outside);
      check(extra < 0 ? outside.volume() < 1e-8 : outside.volume() > 1e-7,
        extra < 0 ? "witness sphere is inside native union" : "enlarging witness sphere crosses native boundary");
    }
    check(report.lowerDiameterMm <= 2 * Math.sqrt(2) + 1e-7 && report.upperDiameterMm >= 2 * Math.sqrt(2) - 1e-7,
      "native cross fixture agrees with analytic global interval");
  }

  public static function main():Void run();

  public static function run():Void {
    verify(false);
    verify(true);
    verifyJunction();
    println('ProcessNativeTests: $assertions assertions passed');
  }
}
