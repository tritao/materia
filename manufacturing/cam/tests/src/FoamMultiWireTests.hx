import materia.cam.foam.FoamBoards;
import materia.cam.foam.FoamCopies;
import materia.cam.foam.FoamCutSettings;
import materia.cam.foam.FoamKerfField;
import materia.cam.foam.FoamProfile;
import materia.cam.hotwire.HotWireTestParts;
import materia.spatial.Vec3;
import materia.stock.CutMove;
import materia.stock.Stock;
import materia.stock.StockLattice;
import materia.stock.WireSweep;
import materia.toolpath.foam.HotWireMaterial;
import materia.toolpath.geometry.GeometryOffset;
import materia.toolpath.geometry.PathGeometry;
import materia.toolpath.path.RuledGeometry;
import materia.toolpath.path.RuledGeometry.StationPoints;
import materia.toolpath.path.ToolpathProgram;
import materia.toolpath.setup.Fixture;
import materia.toolpath.setup.Setup;
import materia.toolpath.setup.SetupStock;
import materia.toolpath.setup.WireFrame;
import materia.toolpath.setup.WireSet;
import materia.toolpath.tool.Tool;

class FoamMultiWireTests {
  static var checks = 0;

  static function check(value:Bool, message:String):Void {
    checks++;
    if (!value) throw message;
  }

  static function near(a:Float, b:Float, tolerance:Float, message:String):Void
    check(Math.abs(a - b) <= tolerance, '$message: expected $b, got $a');

  static function p(x:Float, y:Float, z:Float):Vec3 return Vec3(x, y, z);

  static function refuses(action:() -> Void, fragment:String):Void {
    var message = "";
    try action() catch (error:Exception) message = '$error';
    check(message.contains(fragment), 'Expected "$fragment", got "$message"');
  }

  // Geometric stock verification consumes the emitted powered moves and
  // every declared wire, rather than reconstructing cuts from recipe inputs.
  static function cut(program:ToolpathProgram, settings:FoamCutSettings, spacing:Float):Stock {
    final setup = program.setups[0];
    final block = setup.stock;
    final frame = setup.wireFrame;
    final wireSet = setup.wireSet;
    if (block == null || frame == null || wireSet == null) throw "Multi-wire stock fixture needs its setup";
    final stock = Stock.box(StockLattice.covering(block.minX, block.minY, block.bottom, block.maxX, block.maxY,
      block.top,
      spacing), block.minX, block.minY, block.bottom, block.maxX, block.maxY, block.top);
    final moves:Array<CutMove> = [];
    var powered = false;
    final tool = Tool(1, 0, settings.wireDiameter);
    var opIndex = 0;
    for (op in program.ops) {
      switch op {
        case Heat(_, Power(watts), _, _): powered = watts > 0;
        case Move(Cut, geometry, _, _, source):
          check(powered, "every stock sweep comes from a powered cut");
          for (offset in wireSet.offsets) {
            final curve = GeometryOffset.translate(geometry, [offset.x, offset.y, 0.0]);
            final pair = RuledGeometry.sides(curve);
            var pieces = 1;
            for (side in [pair.a, pair.b]) {
              if (side is Arc(_, r, _, sweep)) {
                final step = Math.min(Math.PI / 2, 4 * Math.asin(Math.sqrt(Math.min(1.0, 1e-6 / (2 * r)))));
                pieces = Math.max(pieces, Math.ceil(Math.abs(sweep) / step)).toInt();
              }
            }
            final length = RuledGeometry.length(curve);
            var previous = frame.pointsAt(curve, 0);
            for (i in 1...pieces + 1) {
              final next = frame.pointsAt(curve, i == pieces ? length : length * (i / pieces));
              moves.push(CutMove(tool, Wire(WireSweep(previous.a, previous.b, next.a, next.b,
                settings.radius())), Cut, opIndex, source));
              previous = next;
            }
          }
        case ProgramStop(_): check(!powered, "copy removal stops have wire power off");
        case _:
      }
      opIndex++;
    }
    stock.cut(moves);
    return stock;
  }

  public static function run():Int {
    checks = 0;
    final wires = WireSet([for (i in 0...6) p(0, -i * 0.05, 0)]);
    final frame = WireFrame(p(0, 0, 0), p(1, 0, 0), p(0, 0, -1), -0.5, 0.5);
    final setup = Setup("boards", p(0, 0, 0), SetupStock({
      minX: -0.6, maxX: 0.6, minY: -0.5, maxY: 0.5, top: 1, bottom: 0, safeZ: 1.05
    }), frame, wires);
    final settings = FoamCutSettings(0.01, 46.5, 0.0004, 11.1, {kerfA: 0.0005, kerfB: 0.0005});
    final initial:StationPoints = {a: p(-0.62, -1.06, -0.5), b: p(-0.62, -1.06, 0.5)};
    final boards = FoamBoards(setup, initial, settings, 0.0495);
    var stock = cut(boards.program, settings, 0.005);
    final field = FoamKerfField(HotWireMaterial.eps(), 70, 0.0004);
    final materialSettings = FoamCutSettings(0.01, 46.5, 0.0004, 11.1, {
      clearance: 0.01,
      tolerance: 1e-5,
      maxSegments: 100000,
      kerfField: field
    });
    final materialBoards = FoamBoards(setup, initial, materialSettings, 0.0495);
    for (i in 0...6) {
      near(materialBoards.heights[i], boards.heights[i], 1e-12, "model kerf places each board at the correct height");
    }
    refuses(() -> {
      FoamBoards(setup, initial, materialSettings, 0.05);
    }, "pitch");
    final pieces = stock.components();
    pieces.sort((a, b) -> a.min.z < b.min.z ? -1 : 1);
    check(pieces.length == 7, "six boards and top waste are separate native stock components");
    for (i in 0...6) near(pieces[i].max.z - pieces[i].min.z, 0.0495, 1e-8, 'finished board $i thickness');
    near(stock.volume(), 1.2 * (1 - 6 * 0.0005), 1e-7, "board stock removes exactly six kerfs");
    stock.dispose();
    refuses(() -> {
      FoamBoards(setup, initial, settings, 0.05);
    }, "pitch");
    final obstructed = Setup("obstructed", p(0, 0, 0), SetupStock({
      minX: -0.6, maxX: 0.6, minY: -0.5, maxY: 0.5, top: 1, bottom: 0, safeZ: 1.05,
      fixtures: [Fixture("upper-wire obstruction", -0.01, 0.01, -0.01, 0.01, 0.199, 0.201)]
    }), frame, wires);
    refuses(() -> {
      FoamBoards(obstructed, initial, settings, 0.0495);
    }, "upper-wire obstruction");

    final length = 1.2;
    final copyFrame = WireFrame(p(0, 0, 0), p(1, 0, 0), p(0, 0, -1), -length / 2, length / 2);
    final copySetup = Setup("copies", p(0, 0, 0), SetupStock({
      minX: -0.02, maxX: 0.14, minY: -0.6, maxY: 0.6, top: 1.1, bottom: 0, safeZ: 1.12
    }), copyFrame, WireSet([
      p(0, 0, 0),
      p(0, -0.18, 0)
    ]));
    final outline = HotWireTestParts.corniceOutline();
    function profile(z:Float):FoamProfile {
      final points = [for (point in outline) p(point.x / 1000, -point.z / 1000, z)];
      return FoamProfile([for (i in 0...points.length) Line(points[i], points[(i + 1) % points.length])]);
    }
    final root = profile(-0.6);
    final tip = profile(0.6);
    final copySettings = FoamCutSettings(0.01, 46.5, 0.0004, 11.1, {kerfA: 0.0006, kerfB: 0.0006});
    final start:StationPoints = {a: p(-0.03, -1.13, -0.6), b: p(-0.03, -1.13, 0.6)};
    final copies = FoamCopies(copySetup, start, copySettings, root, tip, [
      p(0, -0.002, 0),
      p(0, -0.362, 0),
      p(0, -0.722, 0)
    ]);
    check(copies.placements.length == 6, "two installed wires and three passes produce six full-size cornices");
    var stops = 0;
    for (op in copies.program.ops) {
      if (op is ProgramStop(source)) {
        stops++;
        check(source.featureRef == "remove finished copies", "removal stops explain the operator action");
      }
    }
    check(stops == 2, "three indexed passes require two explicit copy-removal stops");
    stock = cut(copies.program, copySettings, 0.002);
    final all = stock.components();
    final parts = [for (piece in all) if (Math.abs(piece.max.z - piece.min.z - 0.15) < 0.001) piece];
    parts.sort((a, b) -> a.min.z < b.min.z ? -1 : 1);
    check(parts.length == 6, "native swept slabs separate all six cornice copies");
    final nominal = HotWireTestParts.cornice();
    final volume = nominal.volume() / 1e9;
    nominal.close();
    for (i in 0...6) {
      near(parts[i].min.z, 0.002 + i * 0.18, 0.0006, 'cornice $i placement');
      near(parts[i].max.z - parts[i].min.z, 0.15, 0.0006, 'cornice $i full height');
      near(parts[i].max.x - parts[i].min.x, 0.12, 0.0006, 'cornice $i full depth');
      near(parts[i].volume, volume, volume * 0.02, 'cornice $i retained volume');
    }
    stock.dispose();
    final cramped = Setup("cramped", p(0, 0, 0), copySetup.stock, copyFrame, wires);
    refuses(() -> {
      FoamCopies(cramped, start, copySettings, root, tip, [p(0, -0.002, 0)]);
    }, "Overlapping target copies");
    println('Multi-wire CAM tests passed ($checks assertions)');
    return checks;
  }
}
