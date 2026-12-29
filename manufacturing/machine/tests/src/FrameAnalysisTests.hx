import materia.cad.modeling.Vector;
import materia.machine.structural.Angle;
import materia.machine.structural.FrameAnalysis;
import materia.machine.structural.FrameAssembly;
import materia.machine.structural.RectTube;
import materia.machine.structural.Sections;

/** `Sections` and `FrameAnalysis` against closed forms: the model is trusted only once it matches them. */
class FrameAnalysisTests {
  static function check(condition:Bool, message:String):Void if (!condition) throw 'Frame analysis: $message';

  static function relative(actual:Float, expected:Float, tolerance:Float, message:String):Void
    check(Math.abs(actual - expected) <= tolerance * Math.abs(expected), '$message: $actual, expected $expected');

  public static function run():Void {
    // Sections measured from the profiles' geometry, against the hand values.
    final tube = Sections.of(RectTube(40, 60, 3));
    relative(tube.area, 40 * 60 - 34 * 54, 1e-6, "a 40 x 60 x 3 tube's area");
    relative(tube.ixx, (40 * Math.pow(60, 3) - 34 * Math.pow(54, 3)) / 12, 1e-6, "its second moment about X");
    relative(tube.iyy, (60 * Math.pow(40, 3) - 54 * Math.pow(34, 3)) / 12, 1e-6, "its second moment about Y");
    check(Math.abs(tube.centroidX) < 1e-6 && Math.abs(tube.centroidY) < 1e-6 && Math.abs(tube.ixy) < 1e-3,
      "a tube is symmetric");
    final angle = Sections.of(Angle(50, 30, 5));
    relative(angle.area, 375, 1e-6, "a 50 x 30 x 5 angle's area");
    relative(angle.centroidX, 17.5, 1e-6, "its centroid in X");
    relative(angle.centroidY, 7.5, 1e-6, "its centroid in Y");
    relative(angle.ixx, 25781.25, 1e-6, "its second moment about X");
    relative(angle.iyy, 94531.25, 1e-6, "its second moment about Y");
    relative(angle.ixy, -28125, 1e-6, "its product of inertia");

    // A cantilever 1 m long along X, fixed at its root: tip deflection P L^3 / 3 E I in each plane, twist M L / G J.
    final steel = FrameAnalysis.STEEL;
    function cantilever():FrameAnalysis {
      final frame = FrameAnalysis();
      frame.node("root", 0, 0, 0);
      frame.node("tip", 1000, 0, 0);
      frame.member("beam", "root", "tip", tube);
      frame.fix("root");
      return frame;
    }
    final down = cantilever().solve([{node: "tip", force: [0.0, 0, -100]}]);
    relative(down.translation("tip")[2], -100 * 1e9 / (3 * steel.youngs * tube.ixx), 1e-9,
      "tip deflection under a vertical load (the section's Y up, its X about which it bends)");
    final side = cantilever().solve([{node: "tip", force: [0.0, 100, 0]}]);
    relative(side.translation("tip")[1], 100 * 1e9 / (3 * steel.youngs * tube.iyy), 1e-9,
      "tip deflection under a sideways load");
    final twisted = cantilever().solve([{node: "tip", force: [0.0, 0, 0], moment: [1e5, 0, 0]}]);
    relative(twisted.rotation("tip")[0], 1e5 * 1000 / (steel.shear * tube.torsion), 1e-9, "tip twist");

    // Simply supported over 1 m, loaded at its middle: P L^3 / 48 E I.
    final span = FrameAnalysis();
    span.node("a", 0, 0, 0);
    span.node("b", 1000, 0, 0);
    span.member("beam", "a", "b", tube);
    span.fix("a", [true, true, true, true, false, false]);
    span.fix("b", [false, true, true, false, false, false]);
    final mid = span.nearestNode(500, 0, 0);
    final middle = span.solve([{node: mid, force: [0.0, 0, -100]}]);
    relative(middle.translation(mid)[2], -100 * 1e9 / (48 * steel.youngs * tube.ixx), 1e-9,
      "a simply supported beam's middle");

    // The cantilever's first natural frequency (in the plane of its weaker bending): 1.8751² / 2 pi sqrt(E I / m L^4).
    final perLength = steel.density * 1e-12 * tube.area;
    final expected = 1.8751 * 1.8751 / (2 * Math.PI)
      * Math.sqrt(steel.youngs * tube.iyy / (perLength * Math.pow(1000, 4)));
    relative(cantilever().firstFrequency(), expected, 0.02, "a cantilever's first mode");

    // A welded portal: two 1 m legs under a 1 m beam, their tops 30 mm below the beam's centreline, welded to it. Pushed
    // sideways at the beam, it is stiffer than the same portal with pinned knees (two cantilevers) and less stiff than
    // one with an infinitely stiff beam (two fixed-guided legs): the welds join the members, and do so rigidly.
    final portal = FrameAssembly();
    final post = RectTube(40, 60, 3);
    final lintel = RectTube(40, 60, 3);
    portal.point("leftFoot", 0, 0, 0);
    portal.point("leftTop", 0, 0, 1000);
    portal.point("rightFoot", 1000, 0, 0);
    portal.point("rightTop", 1000, 0, 1000);
    portal.point("beamStart", -50, 0, 1030);
    portal.point("beamEnd", 1050, 0, 1030);
    portal.member("left", "leftFoot", "leftTop", post, Vector(0, 1, 0));
    portal.member("right", "rightFoot", "rightTop", post, Vector(0, 1, 0));
    portal.member("beam", "beamStart", "beamEnd", lintel, Vector(0, 0, 1));
    final welded = FrameAnalysis.joined(portal, [{a: "left", b: "beam"}, {a: "right", b: "beam"}]);
    welded.fix("leftFoot");
    welded.fix("rightFoot");
    final pushed = welded.solve([{node: welded.nearestNode(500, 0, 1030), force: [100.0, 0, 0]}]);
    final sway = pushed.translation(welded.nearestNode(500, 0, 1030))[0];
    // The legs bend about the profile axis across the push: with reference +Y the section's Y is world Y, so it is ∫x² (iyy).
    final legStiffness = steel.youngs * Sections.of(post).iyy;
    final cantilevers = 100 / (2 * 3 * legStiffness / 1e9);
    final guided = 100 / (2 * 12 * legStiffness / 1e9);
    check(sway < cantilevers && sway > guided,
      'a welded portal sways $sway mm, between $guided (rigid beam) and $cantilevers (pinned)');

    // A frame nothing holds is refused.
    final loose = FrameAnalysis();
    loose.node("a", 0, 0, 0);
    loose.node("b", 1000, 0, 0);
    loose.member("beam", "a", "b", tube);
    var refused = false;
    try loose.solve([{node: "b", force: [0.0, 0, -1]}]) catch (_:Exception) refused = true;
    check(refused, "a frame without supports is refused");
    println("Frame analysis: sections and beams match their closed forms");
  }
}
