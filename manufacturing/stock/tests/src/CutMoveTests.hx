import materia.cam.CamContour;

import materia.cam.CamJob;
import materia.spatial.Vec3;
import materia.stock.CutMoves;
import materia.toolpath.path.Provenance;
import materia.toolpath.path.ToolpathOp;
import materia.toolpath.path.ToolpathProgram;
import materia.toolpath.setup.Setup;
import materia.toolpath.tool.CutterProfile;
import materia.toolpath.tool.Tool;
import materia.toolpath.tool.ToolLibrary;

class CutMoveTests {
  public static function run():Void {
    tools();
    sharedProgram();
    camProgram();
    additive();
    framed();
  }

  /**
    A framed move turned about Z cuts what the same move written turned cuts; a plunge turned onto +X drills the
    stock's side; an indexed program's moves take the frame of each index.
   **/
  static function framed():Void {
    final lattice = materia.stock.StockLattice({
      originX: -0.0101,
      originY: -0.0102,
      originZ: -0.0103,
      spacing: 0.0002,
      countX: 100,
      countY: 100,
      countZ: 100
    });
    final mill = Tool(1, 0.05, 0.006);
    final source = Provenance.cam(1);
    final angle = 0.7;
    final c = Math.cos(angle);
    final s = Math.sin(angle);
    final about = materia.stock.CutFrame(Vec3(0.001, -0.0005, 0.0), Vec3(c, s, 0), Vec3(-s, c, 0),
      Vec3(0, 0, 1));
    final start = Vec3(-0.006, 0.001, 0.007);
    final end = Vec3(0.005, 0.003, 0.007);
    final turned = materia.stock.Stock.box(lattice, -0.008, -0.008, -0.008, 0.008, 0.008, 0.008);
    final written = materia.stock.Stock.box(lattice, -0.008, -0.008, -0.008, 0.008, 0.008, 0.008);
    final a =
      turned.cut([materia.stock.CutMove(mill, Framed(Line(start, end), about), Cut, 0, source)]).removedVolume();
    final b =
      written.cut([materia.stock.CutMove(mill, Path(Line(about.place(start), about.place(end))), Cut, 0, source)])
      .removedVolume();
    Assert.check(a > 0, "the turned slot cuts");
    Assert.near(a, b, "a move turned about Z cuts what it cuts written turned", 1e-15);
    for (i in [20, 50, 77]) {
      for (j in [30, 51, 64]) {
        final x = turned.ray(i, j);
        final y = written.ray(i, j);
        Assert.check(x.length == y.length, "turned and written rays have the same intervals");
        for (k in 0...x.length) Assert.near(x[k].lo, y[k].lo, "turned and written rays agree", 1e-12);
      }
    }
    turned.dispose();
    written.dispose();
    // A plunge 4 mm into the stock's +X face with the tool along +X: a 6 mm hole 4 mm deep.
    final side = materia.stock.Stock.box(lattice, -0.008, -0.008, -0.008, 0.008, 0.008, 0.008);
    final onto = materia.stock.CutFrame(Vec3(0.008, 0.0004, -0.0006), Vec3(0, 0, -1), Vec3(0, 1, 0),
      Vec3(1, 0, 0));
    final drilled = side.cut([materia.stock.CutMove(mill,
      Framed(Line(Vec3(0, 0, 0.002), Vec3(0, 0, -0.004)), onto), Cut, 0,
      source)]).removedVolume();
    final hole = Math.PI * 0.003 * 0.003 * 0.004;
    Assert.check(Math.abs(drilled - hole) < 0.03 * hole,
      'a plunge along +X drills a 6 mm hole 4 mm deep: $drilled vs $hole');
    final through = side.ray(54, 47, X);
    Assert.check(through.length == 1 && Math.abs(through[0].hi - 0.004) < 1e-9,
      "the hole's floor stands 4 mm in along X");
    side.dispose();
    // An indexed program: moves after each position take that index's frame.
    final tools = ToolLibrary();
    tools.set(mill);
    final span = Provenance.cam(0);
    final program = ToolpathProgram([
      ToolpathOp.SetSetup("1", span),
      ToolpathOp.ToolChange(1, span),
      ToolpathOp.Move(Rapid, Line(Vec3(0, 0, 0.02), Vec3(0, 0, 0.01)), 0, 0, span),
      ToolpathOp.PositionJoint("A", Math.PI / 2, span),
      ToolpathOp.Move(Cut, Line(Vec3(0, 0, 0.01), Vec3(0.001, 0, 0.01)), 0.01, 0, span)
    ], tools,
      [Setup("1", Vec3(0, 0, 0))]);
    var frames = 0;
    final moves = CutMoves.fromProgram(program, null, (joint, position) -> {
      frames++;
      Assert.check(joint == "A" && position == Math.PI / 2, "the turn sees the joint and its position");
      return onto;
    });
    Assert.check(frames == 1 && moves.length == 2, "one index, two moves");
    Assert.check(switch moves[0].motion {
      case Path(_): true;
      case _: false;
    }, "a move before any index is not turned");
    Assert.check(switch moves[1].motion {
      case Framed(_, f): f == onto;
      case _: false;
    }, "a move after the index takes its frame");
  }

  /**
    A bead of filament is a stadium swept along the nozzle's path, laid on stock that starts empty: its volume, the
    union of overlapping beads, a second layer standing on the first, and the move that made each surface.
   **/
  static function additive():Void {
    final lattice = materia.stock.StockLattice({
      originX: -0.001043,
      originY: -0.001037,
      originZ: -0.000553,
      spacing: 0.0001,
      countX: 140,
      countY: 80,
      countZ: 40
    });
    final stock = materia.stock.Stock.empty(lattice);
    Assert.near(stock.volume(), 0.0, "empty stock holds nothing", 1e-18);
    final height = 0.0002;
    final width = 0.0005;
    final flat = width / 2 - height / 2;
    final radius = height / 2;
    final bead = Tool.shaped(1,
      height,
      CutterProfile([
        Line(0, 0, flat, 0, Cutting),
        Arc(flat, radius, flat, 0, flat + radius, radius, Cutting),
        Arc(flat, radius, flat + radius, radius, flat, height, Cutting)
      ]));
    final source = Provenance.cam(1);
    function laid(z:Float, from:Float, to:Float):materia.stock.CutMove return materia.stock.CutMove(bead,
      Path(Line(Vec3(from, 0.0, z), Vec3(to, 0.0, z))),
      Cut,
      0,
      source);
    final area = (width - height) * height + Math.PI * height * height / 4;
    final first = stock.add([laid(0.0, 0.0, 0.008)])[0];
    Assert.check(first > area * 0.008 && first < area * 0.008 * 1.15,
      "a bead adds its section times its length and a little for its ends");
    Assert.near(stock.volume(), first, "the stock holds what was added", 1e-15);
    Assert.near(stock.add([laid(0.0, 0.0, 0.008)])[0], 0.0, "a bead inside material adds nothing", 1e-15);
    final second = stock.add([laid(height, 0.0, 0.008)])[0];
    Assert.check(second > 0.7 * area * 0.008, "a second layer adds a bead's worth");
    final ray = stock.ray(31, 10);
    Assert.check(ray.length == 1, "two layers are one interval");
    Assert.near(ray[0].hi - ray[0].lo, 2 * height, "two layers high", 1e-12);
    Assert.check(stock.history.length == 3, "every add is in the history, as a cut is");
    stock.dispose();
  }

  static function sharedProgram():Void {
    final tool = Tool(8, 0, 0.004);
    final library = ToolLibrary();
    library.set(tool);
    final source = Provenance.cam(7, "face:3");
    final start = Vec3(0.01, 0.01, 0.002);
    final end = Vec3(0.02, 0.01, -0.001);
    final program = ToolpathProgram([
      Move(Rapid, Line(start, end), 0, 0, source),
      ToolChange(8, source),
      ToolLengthOffset(8, 0.003, source),
      Move(Ramp, Line(start, end), 0.001, 0, source),
      Move(Retract, Line(end, start), 0, 0, source),
      MachineMove(Rapid, Line(start, end), 0, 0, source)
    ],
      library,
      [Setup("1", Vec3(0, 0, 0))]);
    final moves = CutMoves.fromProgram(program);
    Assert.check(moves.length == 2 && moves[0].kind == Ramp && moves[1].kind == Retract && moves[1].rapid,
      "shared move kinds reach stock simulation");
    Assert.check(moves[0].operationId == "cam:7"
      && moves[0].featureRef == "face:3" && moves[0].toolId == 8 && moves[0].provenance == source,
      "stock move retains operation, feature, tool and provenance");
    switch moves[0].motion {
      case Path(Line(a, b)):
        // H8 claims 3 mm but tool 8 measures 0: the real tip rides 3 mm high.
        Assert.near(a.z, 0.005, "a wrong H length lifts the start off its programmed tip", 1e-12);
        Assert.near(b.z, 0.002, "a wrong H length lifts the end off its programmed tip", 1e-12);
      case _:
        Assert.check(false, "ramp remains a line");
    }
    final measured = ToolLibrary();
    measured.set(Tool(8, 0.003, 0.004));
    final matched = CutMoves.fromProgram(ToolpathProgram([
      ToolChange(8, source),
      ToolLengthOffset(8, 0.003, source),
      Move(Ramp, Line(start, end), 0.001, 0, source),
      ToolLengthOffset(0, 0.0, source),
      Move(Ramp, Line(start, end), 0.001, 0, source)
    ],
      measured,
      [Setup("1", Vec3(0, 0, 0))]));
    switch [matched[0].motion, matched[1].motion] {
      case [Path(Line(a, _)), Path(Line(b, _))]:
        Assert.near(a.z, start.z, "with G43 H matching the tool, the tip is the programmed point", 1e-12);
        Assert.near(b.z, start.z - 0.003, "after G49 the programmed point is the gauge line", 1e-12);
      case _:
        Assert.check(false, "matched stock cuts remain lines");
    }
    final placed = ToolpathProgram([
      ToolChange(8, source),
      Move(Cut, Line(Vec3(0, 0, 0), Vec3(0.01, 0, 0)), 0.01, 0, source),
      SetSetup("2", source),
      Move(Cut, Line(Vec3(0, 0, 0), Vec3(0.01, 0, 0)), 0.01, 0, source)
    ],
      library,
      [Setup("1", Vec3(0, 0, 0)), Setup("2", Vec3(0.1, 0, 0))]);
    final placedMoves = CutMoves.fromProgram(placed);
    switch [placedMoves[0].motion, placedMoves[1].motion] {
      case [Path(Line(_, first)), Path(Line(_, second))]:
        Assert.near(second.x - first.x, 0.1, "stock moves follow the program's active setup", 1e-12);
      case _:
        Assert.check(false, "placed stock cuts remain lines");
    }
  }

  static function tools():Void {
    final ball = CutterProfile.ball(0.006, 0.02).withHolder(0.02, 0.03);
    final tool = Tool.shaped(4, 0.08, ball);
    Assert.near(tool.diameter, 0.006, "shaped tool takes its cutting diameter", 1e-15);
    Assert.check(tool.profile() == ball, "shaped tool simulates its own shape");
    Assert.check(tool.withLength(0.09).cutter == ball, "a new length keeps the shape");
    var rejected = false;
    try Tool(4, 0.08, 0.008, ball) catch (_:Exception) rejected = true;
    Assert.check(rejected, "a diameter that contradicts the shape is rejected");

    final plain = Tool(5, 0.0, 0.004);
    Assert.near(plain.profile().cuttingDiameter(), 0.004, "a diameter-only tool simulates as a flat mill", 1e-15);
    Assert.near(plain.profile().height(),
      Tool.DEFAULT_FLUTE_LENGTH,
      "with the default flute length when its length is unknown",
      1e-15);
    Assert.near(Tool(5, 0.03, 0.004).profile().height(), 0.03, "or flutes over its whole length", 1e-15);
    rejected = false;
    try Tool(6, 0.0, 0.0).profile() catch (_:Exception) rejected = true;
    Assert.check(rejected, "a tool with no size has nothing to simulate");

    final library = ToolLibrary();
    library.set(tool);
    Assert.check(library.tool(4).cutter == ball, "tool library keeps the shape");
  }

  static function camProgram():Void {
    final contour = CamContour([
      Vec3(0.01, 0.005, 0),
      Vec3(0.03, 0.005, 0),
      Vec3(0.03, 0.015, 0),
      Vec3(0.01, 0.015, 0)
    ]);
    final small = Tool(2, 0.0, 0.002);
    final large = Tool.shaped(3, 0.0, CutterProfile.bullNose(0.006, 0.001, 0.02));
    final program = CamJob(0.005, 12000).pocket(contour, small, -0.002, 0.01, 0.0015, 0.001).profile(contour,
      large,
      -0.003,
      0.01).finish();
    Assert.check(program.tools.tool(3) == large, "CAM programs keep the tools they use");
    // CAM retracts before each tool change; the first retract has no tool loaded.
    var motions = 0;
    var loaded = false;
    for (op in program.ops) {
      switch op {
        case ToolChange(_, _):
          loaded = true;
        case Move(_, _, _, _, _):
          if (loaded) motions++;
        case _:
      }
    }
    final moves = CutMoves.fromProgram(program);
    Assert.check(moves.length == motions, "every CAM motion with a tool loaded becomes a cut move");
    Assert.check(moves[0].tool == small && moves[moves.length - 1].tool == large, "moves follow the CAM tool changes");
    var rejected = false;
    try CamJob(0.005, 12000).pocket(contour, small, -0.002, 0.01, 0.0015, 0.001).profile(contour,
      Tool(2, 0.0, 0.004),
      -0.003,
      0.01) catch (_:Exception) rejected = true;
    Assert.check(rejected, "a CAM job cannot reuse a tool number for another tool");
  }

}
