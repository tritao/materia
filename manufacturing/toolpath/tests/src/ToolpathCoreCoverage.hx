import materia.spatial.Vec3;
import materia.toolpath.geometry.ArcPlane;
import materia.toolpath.geometry.GeometryOffset;
import materia.toolpath.geometry.GeometryTools;
import materia.toolpath.geometry.PathGeometry;
import materia.toolpath.path.Provenance;
import materia.toolpath.path.ToolpathOp;
import materia.toolpath.path.ToolpathProgram;
import materia.toolpath.setup.Fixture;
import materia.toolpath.setup.Setup;
import materia.toolpath.setup.SetupStock;
import materia.toolpath.setup.TravelEnvelope;
import materia.toolpath.tool.CutterProfile;
import materia.toolpath.tool.CutterSegment;
import materia.toolpath.tool.Tool;
import materia.toolpath.tool.ToolLibrary;

/** Core geometry and validation checks with no producer or motion dependency. */
class ToolpathCoreCoverage {
  static var assertions = 0;

  static function check(ok:Bool, message:String):Void {
    assertions++;
    if (!ok) throw message;
  }

  static function near(actual:Float, expected:Float, message:String,
      tolerance:Float = 1e-9):Void check(Math.abs(actual - expected) <= tolerance,
    '$message: expected $expected, got $actual');

  static function rejects(action:() -> Void, fragment:String):Void {
    var message = "";
    try action() catch (error:Exception) message = '$error';
    check(message.contains(fragment), 'expected "$fragment" in "$message"');
  }

  public static function run():Int {
    geometry();
    offsets();
    setups();
    travel();
    cutters();
    return assertions;
  }

  static function geometry():Void {
    final line = PathGeometry.Line(Vec3(0, 0, 0), Vec3(3, 4, 0));
    near(GeometryTools.length(line), 5, "line length");
    var mid = GeometryTools.pointAt(line, 2.5);
    near(mid.x, 1.5, "line midpoint X");
    near(mid.y, 2, "line midpoint Y");
    var tangent = GeometryTools.tangentAt(line, 1);
    near(tangent.x, 0.6, "line tangent X");
    near(tangent.y, 0.8, "line tangent Y");
    rejects(() -> GeometryTools.pointAt(line, 6), "outside");
    rejects(() -> GeometryTools.tangentAt(PathGeometry.Line(Vec3(0, 0, 0), Vec3(0, 0, 0)), 0),
      "nonzero");

    final arc = PathGeometry.Arc(Vec3(0, 0, 0), 1, 0, Math.PI / 2);
    near(GeometryTools.length(arc), Math.PI / 2, "XY arc length");
    mid = GeometryTools.pointAt(arc, GeometryTools.length(arc) / 2);
    near(mid.x, Math.sqrt(0.5), "XY arc midpoint X");
    near(mid.y, Math.sqrt(0.5), "XY arc midpoint Y");
    tangent = GeometryTools.tangentAt(arc, 0);
    near(tangent.x, 0, "XY arc start tangent X");
    near(tangent.y, 1, "XY arc start tangent Y");
    tangent = GeometryTools.tangentAt(arc, GeometryTools.length(arc));
    near(tangent.x, -1, "XY arc end tangent X");
    final reverse = PathGeometry.Arc(Vec3(0, 0, 0), 1, Math.PI / 2, -Math.PI / 2);
    tangent = GeometryTools.tangentAt(reverse, 0);
    near(tangent.x, 1, "negative arc sweep reverses tangent");
    near(GeometryTools.pointAt(reverse, GeometryTools.length(reverse)).x, 1, "negative arc sweep ends at X");
    final full = PathGeometry.Arc(Vec3(0, 0, 0), 1, 0, 2 * Math.PI);
    near(GeometryTools.length(full), 2 * Math.PI, "full circle length");
    near(GeometryTools.pointAt(full, GeometryTools.length(full)).x, 1, "full circle closes");

    for (plane in [ArcPlane.XY, ArcPlane.XZ, ArcPlane.YZ]) {
      final helix = PathGeometry.Circular(Vec3(0, 0, 0), 1, 0, Math.PI / 2, plane, 0.2);
      final length = GeometryTools.length(helix);
      near(length, Math.sqrt(Math.PI * Math.PI / 4 + 0.04), '$plane helix length');
      var end = GeometryTools.pointAt(helix, length);
      tangent = GeometryTools.tangentAt(helix, length / 2);
      near(Math.sqrt(tangent.x * tangent.x + tangent.y * tangent.y + tangent.z * tangent.z),
        1,
        '$plane helix unit tangent');
      switch plane {
        case XY:
          near(end.z, 0.2, "XY helix rise");
        case XZ:
          near(end.y, 0.2, "XZ helix rise");
        case YZ:
          near(end.x, 0.2, "YZ helix rise");
      }
      final backwards = PathGeometry.Circular(Vec3(0, 0, 0), 1, Math.PI / 2, -Math.PI / 2, plane, -0.2);
      end = GeometryTools.pointAt(backwards, GeometryTools.length(backwards));
      switch plane {
        case XY:
          near(end.z, -0.2, "negative XY helix rise");
        case XZ:
          near(end.y, -0.2, "negative XZ helix rise");
        case YZ:
          near(end.x, -0.2, "negative YZ helix rise");
      }
    }
  }

  static function offsets():Void {
    final square = [Vec3(0, 0, 0), Vec3(1, 0, 0), Vec3(1, 1, 0), Vec3(0, 1, 0)];
    final outside = GeometryOffset.profile(square, 0.1, -0.01, true);
    final inside = GeometryOffset.profile(square, 0.1, -0.01, false);
    check(outside.length == 8, "outside square rounds four corners");
    check(inside.length == 4, "inside square trims four corners");
    var first = GeometryTools.pointAt(outside[0], 0);
    near(first.y, -0.1, "outside offset moves away from stock");
    first = GeometryTools.pointAt(inside[0], 0);
    near(first.x, 0.1, "inside offset trims first corner X");
    near(first.y, 0.1, "inside offset moves toward stock");
    final shifted = GeometryOffset.translate(outside[0], [2, 3, 4]);
    first = GeometryTools.pointAt(shifted, 0);
    near(first.x, 2, "translated line X");
    near(first.y, 2.9, "translated line Y");
    near(first.z, 3.99, "translated line Z");
    final arc = GeometryOffset.translate(PathGeometry.Arc(Vec3(1, 2, 3), 0.5, 0, Math.PI), [1, -1, 2]);
    first = GeometryTools.pointAt(arc, 0);
    near(first.x, 2.5, "translated arc X");
    near(first.y, 1, "translated arc Y");
    final circle = GeometryOffset.translate(PathGeometry.Circular(Vec3(0,
      0, 0), 1, 0, Math.PI, XZ, 0.2), [1, 2, 3]);
    first = GeometryTools.pointAt(circle, 0);
    near(first.x, 2, "translated circular X");
    near(first.y, 2, "translated circular Y");
    rejects(() -> GeometryOffset.translate(arc, [1, 2]), "three offsets");
    rejects(() -> GeometryOffset.translate(arc, [Math.NaN, 0, 0]), "finite");
    rejects(() -> GeometryOffset.profile(square, 0, 0, true), "positive radius");
    rejects(() -> GeometryOffset.profile(square, 0.6, 0, false), "narrow feature");
    rejects(() -> GeometryOffset.profile([Vec3(0, 0, 0), Vec3(1, 0, 0), Vec3(2, 0, 0)], 0.1, 0,
      true),
      "nonzero contour area");
  }

  static function setups():Void {
    final library = ToolLibrary();
    library.set(Tool(4, 0, 0.1));
    final clear = Setup("1", Vec3(0, 0, 0), SetupStock({
      minX: -1, maxX: 1, minY: -1, maxY: 1, top: 0, bottom: -0.2, safeZ: 0.2
    }));
    final span = Provenance.cam(3);
    final cut = [
      ToolpathOp.ToolChange(4, span),
      ToolpathOp.Move(Cut, PathGeometry.Line(Vec3(0, 0, 0), Vec3(0.2, 0, -0.1)), 0.01, 0, span)
    ];
    clear.validate(cut, library);
    check(true, "stocked setup accepts a clear cut");
    final shallow = Setup("1", Vec3(0, 0, 0), SetupStock({
      minX: -1, maxX: 1, minY: -1, maxY: 1, top: 0, bottom: -0.05, safeZ: 0.2
    }));
    rejects(() -> shallow.validate(cut, library), "below stock bottom");
    final lowRapid = [ToolpathOp.Move(Rapid,
      PathGeometry.Line(Vec3(0, 0, 0.1), Vec3(0.2, 0, 0.1)),
      0,
      0,
      span)];
    rejects(() -> clear.validate(lowRapid, library), "below safe Z");
    final clamp = Fixture("clamp", 0.08, 0.12, -0.02, 0.02, -0.2, 0.15);
    final occupied = Setup("1", Vec3(0, 0, 0), SetupStock({
      minX: -1, maxX: 1, minY: -1, maxY: 1, top: 0, bottom: -0.2, safeZ: 0.2, fixtures: [clamp]
    }));
    rejects(() -> occupied.validate(cut, library), "clamp");
    rejects(() -> SetupStock({
      minX: -1, maxX: 1, minY: -1, maxY: 1, top: 0, bottom: -0.2, safeZ: 0.1, fixtures: [clamp]
    }), "safe Z");
    final shaped = ToolLibrary();
    shaped.set(Tool.shaped(4,
      0.045,
      CutterProfile.flat(0.004, 0.01).withShank(0.004, 0.005).withHolder(0.02, 0.03)));
    final shortCut = [
      ToolpathOp.ToolChange(4, span),
      ToolpathOp.ToolLengthOffset(4, 0.045, span),
      ToolpathOp.Move(Cut, PathGeometry.Line(Vec3(0, 0, 0), Vec3(0.001, 0, -0.001)), 0.01, 0, span)
    ];
    final holderFixture = Setup("1",
      Vec3(0, 0, 0),
      SetupStock({
        minX: -1, maxX: 1, minY: -1, maxY: 1, top: 0, bottom: -0.2, safeZ: 0.2,
        fixtures: [Fixture("jaw", 0.004, 0.01, -0.003, 0.003, 0.02, 0.03)]
      }));
    rejects(() -> holderFixture.validate(shortCut, shaped), "non-cutting tool profile");
    final aboveHolder = Setup("1",
      Vec3(0, 0, 0),
      SetupStock({
        minX: -1, maxX: 1, minY: -1, maxY: 1, top: 0, bottom: -0.2, safeZ: 0.2,
        fixtures: [Fixture("above", 0.004, 0.01, -0.003, 0.003, 0.06, 0.07)]
      }));
    aboveHolder.validate(shortCut, shaped);
    check(true, "fixture above finite holder does not collide");
    rejects(() -> Setup("1", Vec3(0, 0, 0)).validate(cut, library), "needs stock");
  }

  static function travel():Void {
    final library = ToolLibrary();
    final setup = Setup("1", Vec3(0, 0, 0));
    final span = Provenance.cam(11);
    function violations(geometry:PathGeometry,
        lower:Vec3, upper:Vec3):Array<materia.toolpath.setup.TravelViolation> return TravelEnvelope(lower,
      upper).check(ToolpathProgram([ToolpathOp.Move(Cut, geometry, 0.01, 0, span)],
      library,
      [setup]));
    for (sweep in [Math.PI / 2, -Math.PI / 2]) {
      final start = sweep > 0 ? -Math.PI / 4 : Math.PI / 4;
      final arc = PathGeometry.Arc(Vec3(0, 0, 0), 1, start, sweep);
      final found = violations(arc, Vec3(-2, -2, -2), Vec3(0.9, 2, 2));
      check(found.length == 1 && found[0].axis == 0 && found[0].provenance == span,
        "XY arc quadrant high point preserves provenance");
    }
    final xz = PathGeometry.Circular(Vec3(0, 0, 0), 1, Math.PI / 4, Math.PI / 2, XZ, 0.1);
    final yz = PathGeometry.Circular(Vec3(0, 0, 0), 1, Math.PI / 4, -Math.PI / 2, YZ, 0.1);
    check(violations(xz, Vec3(-2, -2, -2), Vec3(2, 2, 0.9))[0].axis == 2,
      "XZ helix finds Z quadrant high point");
    check(violations(yz, Vec3(-2, -2, -2), Vec3(2, 0.9, 2))[0].axis == 1,
      "negative YZ helix finds Y quadrant high point");
    check(violations(xz, Vec3(-2, -2, -2), Vec3(2, 0.05, 2))[0].axis == 1, "helix checks axial rise");
    rejects(() -> TravelEnvelope(Vec3(1, 0, 0), Vec3(0, 1, 1)), "ordered bounds");
  }

  static function cutters():Void {
    final library = ToolLibrary();
    final flat = CutterProfile.flat(0.01, 0.02);
    final ball = CutterProfile.ball(0.01, 0.02);
    final bull = CutterProfile.bullNose(0.01, 0.001, 0.02);
    final vee = CutterProfile.vee(0.01, Math.PI / 2, 0.02);
    for (shape in [flat, ball, bull, vee]) {
      near(shape.cuttingDiameter(), 0.01, "cutter cutting diameter");
      near(shape.fluteLength(), 0.02, "cutter flute length");
    }
    check(switch flat.segments[0] {
      case CutterSegment.Line(0, 0, _, 0, _):
        true;
      case _:
        false;
    }, "flat mill has a flat tip");
    check(switch ball.segments[0] {
      case CutterSegment.Arc(_, _, _, _, _, _, _):
        true;
      case _:
        false;
    }, "ball mill has a round tip");
    check(switch bull.segments[0] {
      case CutterSegment.Line(0, 0, _, 0, _):
        true;
      case _:
        false;
    }
      && switch bull.segments[1] {
      case CutterSegment.Arc(_, _, _, _, _, _, _):
        true;
      case _:
        false;
    }, "bull nose has a flat centre and round corner");
    check(switch vee.segments[0] {
      case CutterSegment.Line(0, 0, _, z, _) if (z > 0):
        true;
      case _:
        false;
    }, "V bit rises from a sharp tip");
    final shaped = Tool.shaped(7, 0.03, bull);
    library.set(shaped);
    check(library.tool(7).profile() == bull, "library keeps the exact cutter");
    near(library.tool(7).diameter, 0.01, "tool diameter follows its shape");
    rejects(() -> library.tool(8), "Unknown tool");
    rejects(() -> CutterProfile.bullNose(0.01, 0.006, 0.02), "corner radius");
    rejects(() -> CutterProfile.vee(0.01, Math.PI, 0.02), "included angle");
  }
}
