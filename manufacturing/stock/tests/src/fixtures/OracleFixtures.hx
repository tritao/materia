package fixtures;

import materia.cad.modeling.Part;
import materia.cad.modeling.Vector;
import materia.cam.CamContour;
import materia.cam.CamJob;
import materia.spatial.Vec3;
import materia.stock.CutMove;
import materia.stock.CutMoves;
import materia.toolpath.geometry.PathGeometry;
import materia.toolpath.tool.CutterProfile;
import materia.toolpath.tool.Tool;
import oracle.ExactOracle;

/**
  Reference cases for the simulator: each builds exact stock with the OCCT
  oracle and checks it against closed-form volumes and ray depths, so the
  oracle itself is trusted before simulated stock is compared with it.
 **/
class OracleFixtures {
  static inline final STOCK_X = 0.04;
  static inline final STOCK_Y = 0.02;
  static inline final STOCK_Z = 0.01;
  static inline final VOLUME_TOLERANCE = 1e-7; // relative
  static inline final DEPTH_TOLERANCE = 1e-9; // metres

  public static function run():Void {
    final r = 0.003;
    final length = 0.02;
    final a = Vec3(0.01, 0.01, 0);
    final b = Vec3(0.03, 0.01, 0);
    function slot(depth:Float):PathGeometry return Line(Vec3(a.x, a.y, -depth), Vec3(b.x, b.y, -depth));

    // Flat end mill slot: stadium footprint times depth.
    var d = 0.002;
    final flat = removal(CutterProfile.flat(2 * r, 0.02), [slot(d)], "flat slot");
    relative(flat.removed, (2 * r * length + Math.PI * r * r) * d, "flat slot removes a stadium prism");
    rays(flat.stock,
      Vector(0.02, 0.01, 0.05),
      Vector(0, 0, -1),
      0.1,
      [{enter: 0.05 + d, exit: 0.05 + STOCK_Z}],
      "flat slot floor");
    rays(flat.stock,
      Vector(-0.01, 0.01, -0.001),
      Vector(1, 0, 0),
      0.06,
      [{enter: 0.01, exit: 0.01 + a.x - r}, {enter: 0.01 + b.x + r, exit: 0.05}],
      "flat slot walls");
    flat.stock.close();

    // Ball end mill slot deeper than its radius.
    d = 0.004;
    final ballSection = Math.PI * r * r / 2 + 2 * r * (d - r);
    final ballTool = 2 / 3 * Math.PI * r * r * r + Math.PI * r * r * (d - r);
    final ball = removal(CutterProfile.ball(2 * r, 0.02), [slot(d)], "ball slot");
    relative(ball.removed, ballSection * length + ballTool, "ball slot removes its section swept plus the tool");
    final offset = 0.002;
    rays(ball.stock,
      Vector(0.02, 0.01 + offset, 0.05),
      Vector(0, 0, -1),
      0.1,
      [{enter: 0.05 + d - r + Math.sqrt(r * r - offset * offset), exit: 0.05 + STOCK_Z}],
      "ball slot floor follows the ball");
    ball.stock.close();

    // 90 degree V-bit engraving shallower than its cone.
    d = 0.002;
    final vee = removal(CutterProfile.vee(2 * r, Math.PI / 2, 0.02), [slot(d)], "V groove");
    relative(vee.removed, d * d * length + Math.PI * d * d * d / 3, "V groove removes a triangle swept plus a cone");
    vee.stock.close();

    // Bull-nose slot: integrate the profile numerically for the reference.
    final corner = 0.001;
    function bullRadius(h:Float):Float return h
      >= corner ? r : r - corner + Math.sqrt(corner * corner - (corner - h) * (corner - h));
    final bullSectionArea = integrate(h -> 2 * bullRadius(h), 0, d);
    final bullToolVolume = integrate(h -> Math.PI * bullRadius(h) * bullRadius(h), 0, d);
    final bull = removal(CutterProfile.bullNose(2 * r, corner, 0.02), [slot(d)], "bull-nose slot");
    relative(bull.removed,
      bullSectionArea * length + bullToolVolume,
      "bull-nose slot removes its section swept plus the tool");
    bull.stock.close();

    // Plunge from above the stock: only the part below the top is removed.
    final plunge = removal(CutterProfile.flat(2 * r, 0.02),
      [Line(Vec3(0.02, 0.01, 0.001), Vec3(0.02, 0.01, -0.003))],
      "plunge");
    relative(plunge.removed, Math.PI * r * r * 0.003, "plunge removes a cylinder");
    plunge.stock.close();

    // Half-circle arc with a ball mill: Pappus for the swept section.
    d = 0.004;
    final rho = 0.005;
    final arc = removal(CutterProfile.ball(2 * r, 0.02),
      [Arc(Vec3(0.02, 0.01, -d), rho, 0, Math.PI)],
      "ball half arc");
    relative(arc.removed,
      ballSection * rho * Math.PI + ballTool, "ball arc removes its section revolved plus the tool");
    rays(arc.stock,
      Vector(0.02, 0.01 + rho, 0.05),
      Vector(0, 0, -1),
      0.1,
      [{enter: 0.05 + d, exit: 0.05 + STOCK_Z}],
      "ball arc floor at its apex");
    arc.stock.close();

    // Full circle: the section revolved all the way round, with no caps.
    final circle = removal(CutterProfile.ball(2 * r, 0.02),
      [Arc(Vec3(0.02, 0.01, -d), rho, Math.PI / 2, -2 * Math.PI)],
      "ball full circle");
    Assert.near(circle.removed / (ballSection * rho * 2 * Math.PI),
      1.0,
      "full-circle arc removes its section revolved once",
      VOLUME_TOLERANCE);
    circle.stock.close();

    // Caps reaching round into the sweep are refused, not mis-checked.
    var refused = false;
    try ExactOracle.sweptSolid(CutterProfile.ball(2 * r,
      0.02), Arc(Vec3(0.02, 0.01, -d), rho, 0, 1.9 * Math.PI)).close() catch (_:Exception) refused = true;
    Assert.check(refused, "an arc whose caps overlap its sweep is refused");

    camProgram();
  }

  /**
    A CamKit profile and pocket, cut exactly. This is the end-to-end reference
    for simulating real CAM output.
   **/
  static function camProgram():Void {
    final contour = CamContour([
      Vec3(0.01, 0.005, 0),
      Vec3(0.03, 0.005, 0),
      Vec3(0.03, 0.015, 0),
      Vec3(0.01, 0.015, 0)
    ]);
    final tool = Tool.shaped(2, 0.0, CutterProfile.flat(0.002, 0.02));
    // One 2 mm level: a 10% ramp would need 20 mm, longer than the first
    // 18 mm pass, so CamKit plunges vertically. The oracle cannot build the
    // swept solid of a ramp (XY and Z together) and would refuse it.
    final program = CamJob(0.005,
      12000, Vec3(0, 0, 0.005)).pocket(contour, tool, -0.002, 0.01, 0.0015, 0.002).finish();
    // Moves wholly above the stock cannot cut it; skipping them saves booleans.
    final moves = [for (move in CutMoves.fromProgram(program)) if (switch move.motion {
      case Path(geometry):
        lowestPoint(geometry) < 0.0;
      case Framed(_, _):
        true;
      case Wire(_):
        false;
    }) move];
    Assert.check(moves.length > 5, "CAM pocket produces cutting moves");
    final result = removalOf(moves, "CAM pocket");
    // A round cutter leaves a tool-radius fillet in each inside corner.
    final cornerRadius = 0.001;
    relative(result.removed,
      (0.02 * 0.01 - (4 - Math.PI) * cornerRadius * cornerRadius) * 0.002,
      "pocket clears its contour to depth apart from corner fillets");
    rays(result.stock,
      Vector(0.02, 0.01, 0.05),
      Vector(0, 0, -1),
      0.1,
      [{enter: 0.052, exit: 0.06}],
      "pocket floor at depth");
    rays(result.stock,
      Vector(0.02, -0.01, -0.001),
      Vector(0, 1, 0),
      0.04,
      [{enter: 0.01, exit: 0.015}, {enter: 0.025, exit: 0.03}],
      "pocket walls on the contour");
    result.stock.close();
  }

  static function lowestPoint(geometry:PathGeometry):Float return switch geometry {
    case Ruled(_, _):
      throw "Point stock fixtures need projected wire slabs";
    case Line(start, end):
      Math.min(start.z, end.z);
    case Arc(center, _, _, _):
      center.z;
    case Circular(center, _, _, _, _, rise):
      center.z + Math.min(0, rise);
  };

  static function removal(profile:CutterProfile,
      moves:Array<PathGeometry>, label:String):{stock:Part,
    removed:Float} return removalOf(ExactOracle.pathMoves(profile, moves),
    label);

  /** Cuts `moves` exactly, and checks StockKit core's stock against the result ray by ray. */
  static function removalOf(moves:Array<CutMove>, label:String):{stock:Part, removed:Float} {
    final blank = Part.box(STOCK_X, STOCK_Y, STOCK_Z, Min, Min, Max);
    try {
      final stock = ExactOracle.cut(blank, moves);
      final removed = blank.volume() - stock.volume();
      blank.close();
      CoreComparison.againstOracle(stock,
        moves,
        {minX: 0, minY: 0, minZ: -STOCK_Z, maxX: STOCK_X, maxY: STOCK_Y, maxZ: 0},
        label);
      return {stock: stock, removed: removed};
    } catch (error:Exception) {
      blank.close();
      throw error;
    }
  }

  static function relative(actual:Float, expected:Float, message:String):Void Assert.near(actual,
    expected,
    message,
    Math.abs(expected) * VOLUME_TOLERANCE);

  static function rays(stock:Part,
      origin:Vector,
      direction:Vector,
      length:Float,
      expected:Array<{enter:Float, exit:Float}>,
      message:String):Void {
    final actual = ExactOracle.rayIntervals(stock, origin, direction, length);
    Assert.near(actual.length, expected.length, '$message: interval count', 0);
    for (i in 0...expected.length) {
      Assert.near(actual[i].enter, expected[i].enter, '$message: enter $i', DEPTH_TOLERANCE);
      Assert.near(actual[i].exit, expected[i].exit, '$message: exit $i', DEPTH_TOLERANCE);
    }
  }

  /** Composite Simpson's rule; the integrands here are smooth per piece. */
  static function integrate(f:(Float) -> Float, a:Float, b:Float):Float {
    final n = 20000;
    final h = (b - a) / n;
    var sum = f(a) + f(b);
    for (i in 1...n) sum += f(a + i * h) * (i % 2 == 1 ? 4 : 2);
    return sum * h / 3;
  }
}
