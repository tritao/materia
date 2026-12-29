import materia.spatial.Vec3;
import materia.toolpath.geometry.GeometryOffset;
import materia.toolpath.geometry.GeometryTools;
import materia.toolpath.geometry.PathGeometry;
import materia.toolpath.path.Provenance;
import materia.toolpath.path.RuledGeometry;
import materia.toolpath.path.ToolpathFrame;
import materia.toolpath.path.ToolpathOp;
import materia.toolpath.path.ToolpathProgram;
import materia.toolpath.setup.Setup;
import materia.toolpath.setup.TravelEnvelope;
import materia.toolpath.setup.WireFrame;
import materia.toolpath.tool.ToolLibrary;

class RuledPathTests {
  static var assertions = 0;

  static function check(ok:Bool, message:String):Void {
    assertions++;
    if (!ok) throw message;
  }

  static function near(actual:Float, expected:Float):Void check(Math.abs(actual - expected) < 1e-11,
    'expected $expected, got $actual');

  static function point(actual:Vec3, x:Float, y:Float, z:Float):Void {
    near(actual.x, x);
    near(actual.y, y);
    near(actual.z, z);
  }

  static function rejects(action:() -> Void, fragment:String):Void {
    var message = "";
    try action() catch (error:Exception) message = '$error';
    check(message.contains(fragment), 'expected "$fragment" in "$message"');
  }

  static function p(x:Float, y:Float, z:Float):Vec3 return Vec3(x, y, z);

  static function frame():WireFrame return WireFrame(p(0, 0, 0), p(1, 0, 0), p(0, 1, 0), 0, 1);

  static function program(ops:Array<ToolpathOp>, ?setup:Setup):ToolpathProgram return ToolpathProgram(ops,
    ToolLibrary(),
    [setup ?? Setup("wire", p(0, 0, 0), null, frame())]);

  static function move(g:PathGeometry, feed:Float = 0.01, tolerance:Float = 0):ToolpathOp return Move(Cut,
    g,
    feed,
    tolerance,
    Provenance.cam(7));

  public static function run():Int {
    assertions = 0;
    final g = Ruled(Line(p(0, 0, 0), p(1, 0, 0)), Line(p(0, 0, 1), p(0.5, 0, 1)));
    near(GeometryTools.length(g), 1);
    var q = RuledGeometry.pointsAt(g, 0.5);
    point(q.a, 0.5, 0, 0);
    point(q.b, 0.25, 0, 1);
    var rates = RuledGeometry.ratesAt(g, 0.5);
    point(rates.a, 1, 0, 0);
    point(rates.b, 0.5, 0, 0);
    var second = RuledGeometry.curvatureAt(g, 0.5);
    point(second.a, 0, 0, 0);
    point(second.b, 0, 0, 0);
    final normal = RuledGeometry.normalSpeeds(g, 0.5, 2);
    near(normal.a, 2 / Math.sqrt(1.0625));
    near(normal.b, 1 / Math.sqrt(1.0625));
    final parallel = Ruled(Line(p(0, 0, 0), p(1, 0, 0)), Line(p(0, 0, 1), p(1, 0, 1)));
    near(RuledGeometry.normalSpeeds(parallel, 0.5, 2).a, 2);

    for (sign in [-1, 1]) {
      final arc = Ruled(Arc(p(0, 0, 0), 1, 0, sign * Math.PI), Arc(p(0, 0, 1), 0.5, 0, sign * Math.PI));
      q = RuledGeometry.pointsAt(arc, Math.PI / 2);
      point(q.a, 0, sign, 0);
      point(q.b, 0, sign * 0.5, 1);
      rates = RuledGeometry.ratesAt(arc, Math.PI / 2);
      point(rates.a, -1, 0, 0);
      point(rates.b, -0.5, 0, 0);
      second = RuledGeometry.curvatureAt(arc, Math.PI / 2);
      point(second.a, 0, -sign, 0);
      point(second.b, 0, -sign * 0.5, 0);
      near(RuledGeometry.normalSpeeds(arc, Math.PI / 2, 2).a, 2);
    }

    final basis = WireFrame(p(1, 2, 3), p(0, 1, 0), p(0, 0, 1), 0, 1);
    point(basis.point(p(4, 5, 6)), 7, 6, 8);
    point(basis.local(p(7, 6, 8)), 4, 5, 6);
    final placed = program([move(g)], Setup("wire", p(10, 20, 30), null, basis));
    final state = ToolpathFrame.of(placed);
    q = state.wirePoints(g, 0.5);
    point(q.a, 11, 22.5, 33);
    point(q.b, 12, 22.25, 33);
    q = state.wirePoints(g, 0.5, true);
    point(q.a, 1, 2.5, 3);
    point(q.b, 2, 2.25, 3);
    final shifted = GeometryOffset.translate(g, [2.0, 3.0, 4.0]);
    q = RuledGeometry.pointsAt(shifted, 0.5);
    point(q.a, 2.5, 3, 4);
    point(q.b, 2.25, 3, 5);
    rejects(() -> {
      GeometryTools.pointAt(g, 0);
    }, "pointsAt");
    rejects(() -> {
      GeometryTools.tangentAt(g, 0);
    }, "ratesAt");
    rejects(() -> {
      TravelEnvelope(p(-10, -10, -10), p(10, 10, 10)).check(placed);
    }, "both towers");

    final pivot = Ruled(Line(p(0, 0, 0), p(0, 0, 0)), Line(p(0, 0, 1), p(1, 0, 1)));
    final findings = program([move(pivot)]).wireFindings;
    check(findings.length == 1 && findings[0].code == "WIRE_PIVOT" && findings[0].opIndex == 0
      && findings[0].provenance.operationId == "cam:7",
      "pivot has source provenance");
    q = RuledGeometry.pointsAt(pivot, 0.5);
    point(q.a, 0, 0, 0);
    point(q.b, 0.5, 0, 1);
    rejects(() -> {
      program([move(Ruled(Line(p(0, 0, 0), p(0, 0, 0)), Line(p(0, 0, 1), p(0, 0, 1))))]);
    },
      "at least one station");
    rejects(() -> {
      program([move(g)], Setup("plain", p(0, 0, 0)));
    }, "wire frame");
    rejects(() -> {
      program([move(Ruled(Line(p(0, 0, 0), p(1, 0, 0)), Line(p(0, 0, 2), p(1, 0, 2))))]);
    },
      "station plane B");
    rejects(() -> {
      program([move(Ruled(Line(p(0, 0, 0), p(1, 0, 0.1)), Line(p(0, 0, 1), p(1, 0, 1))))]);
    },
      "one local station");
    rejects(() -> {
      program([move(Ruled(g, Line(p(0, 0, 1), p(1, 0, 1))))]);
    }, "nested ruled");
    rejects(() -> {
      program([move(g), move(Ruled(Line(p(1, 0, 0), p(2, 0, 0)), Line(p(0.6, 0, 1), p(1, 0, 1))))]);
    },
      "join at both");
    rejects(() -> {
      program([move(Line(p(0, 0, 0), p(1, 0, 0)))]);
    }, "paired station");
    for (feed in [0.0, -1.0, Math.NaN, Math.POSITIVE_INFINITY]) {
      rejects(() -> {
        program([move(g, feed)]);
      }, "Wire feed");
    }
    for (tolerance in [-1.0, Math.NaN, Math.POSITIVE_INFINITY]) {
      rejects(() -> {
        program([move(g, 0.01, tolerance)]);
      }, "Wire tolerance");
    }
    rejects(() -> {
      program([ToolLengthOffset(1, 0.1, Provenance.cam(7)), move(g)]);
    }, "tool-length");
    rejects(() -> {
      program([Deposit(1e-8, 0.0002, 0.0001, Provenance.cam(7)), move(g)]);
    }, "deposit filament");
    rejects(() -> {
      RuledGeometry.pointsAt(g, -0.1);
    }, "outside its span");
    rejects(() -> {
      RuledGeometry.pointsAt(g, 1.1);
    }, "outside its span");
    rejects(() -> {
      RuledGeometry.normalSpeeds(g, 0, Math.NaN);
    }, "nonnegative");
    rejects(() -> {
      program([move(Ruled(Arc(p(0, 0, 0), 1e-308, 1e308, 1e308), Line(p(0, 0, 1), p(1, 0, 1))))]);
    },
      "remain finite");
    rejects(() -> {
      program([move(Ruled(Arc(p(0, 0, 0), Math.NaN, 0, 1), Line(p(0, 0, 1), p(1, 0, 1))))]);
    },
      "positive radius");
    final mixed = Ruled(Arc(p(0, 0, 0), 1, 0, Math.PI / 2), Line(p(1, 0, 1), p(0, 1, 1)));
    q = RuledGeometry.pointsAt(mixed, Math.PI / 4);
    point(q.a, Math.sqrt(0.5), Math.sqrt(0.5), 0);
    point(q.b, 0.5, 0.5, 1);
    rejects(() -> {
      WireFrame(p(0, 0, 0), p(2, 0, 0), p(0, 1, 0), 0, 1);
    }, "orthonormal");
    rejects(() -> {
      WireFrame(p(0, 0, 0), p(1, 0, 0), p(1, 0, 0), 0, 1);
    }, "orthonormal");
    rejects(() -> {
      WireFrame(p(0, 0, 0), p(1, 0, 0), p(0, 1, 0), 1, 0);
    }, "A < B");
    rejects(() -> {
      WireFrame(p(Math.NaN, 0, 0), p(1, 0, 0), p(0, 1, 0), 0, 1);
    }, "finite");
    // Work -> machine transitions join in physical coordinates, not in their local charts.
    final next = Ruled(Line(p(3, 0, 0), p(4, 0, 0)), Line(p(2.5, 0, 1), p(3, 0, 1)));
    final machine = MachineMove(Cut, next, 0.01, 0, Provenance.cam(8));
    check(program([move(g), machine], Setup("wire", p(2, 0, 0), null, frame())).wireFindings.length == 0,
      "work/machine coordinate continuity");
    rejects(() -> {
      program([move(g), machine]);
    }, "join at both");
    check(ToolpathProgram([move(Line(p(0, 0, 0), p(1, 0, 0)))],
      ToolLibrary(),
      [Setup("plain", p(0, 0, 0))]).wireFindings.length == 0,
      "point programs unchanged");
    return assertions;
  }
}
