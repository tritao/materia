import cadkit.parametric.Document;
import cadkit.parametric.DocumentCodec;
import cadkit.parametric.features.ConstrainedSketchFeature;
import cadkit.sketch.ConstrainedSketch;
import cadkit.sketch.SketchBuilder;
import cadkit.sketch.SketchConstraint;
import cadkit.sketch.SketchEntity;
import cadkit.sketch.SketchGeometry;
import cadkit.sketch.SketchPoint;
import cadkit.sketch.SketchProfile;
import cadkit.sketch.SketchSolveError;
import cadkit.sketch.SolveDiagnostic;

/**
 * An arc is a centre, a start point and an end point, so any constraint on points joins an arc to
 * anything. The solver adds two rows per arc (start and end on its circle) that nobody authored;
 * they count in the degrees of freedom and never appear in a diagnosis.
 */
class ArcEndpointsSmoke {
  public static function run():Void {
    degreesOfFreedom();
    hiddenRows();
    joinsToLines();
    roundTripDocument();
    builtSlot();
    dragAndFreedom();
  }

  /** Dragging an arc's end point keeps it on the circle; the points the arc leaves free are reported free. */
  static function dragAndFreedom():Void {
    var arc = arcAboutOrigin();
    arc.addConstraint(SketchConstraint.fixed("start", "arc.start"));
    var solved = arc.solve();
    var dragged = arc.drag(["arc.end" => [3.0, 6.0]], solved);
    var end = dragged.point("arc.end");
    near(Math.sqrt(end[0] * end[0] + end[1] * end[1]), 5, "a dragged end stays on the arc's circle", 1e-4);
    expect(end[1] > 3.5 && end[0] > 0, "and follows the pointer round the circle: " + end.join(","));
    var free = solved.freePoints;
    expect(free.indexOf("arc.end") >= 0, "the unconstrained end is free: " + free.join(","));
    expect(free.indexOf("arc.start") < 0 && free.indexOf("centre") < 0, "the fixed points are not: " + free.join(","));
  }

  /** A slot drawn with the builder: two lines and two arcs joined by end points, tangent, fully constrained. */
  static function builtSlot():Void {
    var s = new SketchBuilder();
    var left = s.point(-10, 0), right = s.point(10, 0);
    var a = s.point(-10, -5), b = s.point(10, -5), c = s.point(10, 5.2), d = s.point(-10, 5);
    var bottom = s.line(a, b), top = s.line(c, d);
    var rightArc = s.arc(right, b, c), leftArc = s.arc(left, d, a);
    s.fix(left).fix(right).horizontal(bottom).horizontal(top).tangent(bottom, rightArc).tangent(top, rightArc)
      .tangent(top, leftArc).tangent(bottom, leftArc).radius(rightArc, 5, "cap-radius").equal(leftArc, rightArc);
    var slot = s.sketch();
    var solved = slot.solve();
    near(solved.y("p5"), 5, "the top of the slot is level with the arcs", 1e-5);
    near(solved.x("p3") - solved.x("p2"), 20, "the straight sides are as long as the centres are far apart", 1e-5);
    var face = SketchProfile.build(slot, solved);
    near(face.shape.area(), 200 + 25 * Math.PI, "a 20 x 10 slot with round ends", 1e-3);
    face.close();
    var again = s.sketch();
    expect(again.entities().length == 4 && again.constraints().length == 10, "the builder hands out copies");
  }

  /** An arc about a fixed centre: radius, start angle and end angle are its three freedoms. */
  static function degreesOfFreedom():Void {
    var arc = arcAboutOrigin();
    expect(summary(arc) == "under-constrained dof=3", "a bare arc has three freedoms: " + summary(arc));
    arc.addConstraint(SketchConstraint.radius("radius", "arc", 5));
    expect(summary(arc) == "under-constrained dof=2", "a radius takes one: " + summary(arc));
    arc.addConstraint(SketchConstraint.fixed("start", "arc.start"));
    // A fixed start gives the radius and the start angle; the radius constraint repeats the first.
    expect(summary(arc) == "redundant dof=1",
      "a fixed start repeats the radius and leaves the end angle: " + summary(arc));
  }

  /** Internal rows take part in rank but never in a list of constraints. */
  static function hiddenRows():Void {
    // A fixed start 3 from the centre against a radius of 5: conflicting, and only authored constraints are named.
    var conflict = arcAboutOrigin(3);
    conflict.addConstraint(SketchConstraint.radius("radius", "arc", 5)).addConstraint(SketchConstraint.fixed("start",
      "arc.start"));
    var diagnostic = diagnose(conflict);
    expect(diagnostic.status == "conflicting", "radius 5 against a start 3 away conflicts: " + diagnostic.status);
    for (id in diagnostic.constraintIds)
      expect(id.indexOf("#") < 0, "an internal row was reported: " + id);
    expect(diagnostic.constraintIds.indexOf("radius") >= 0 && diagnostic.constraintIds.indexOf("start") >= 0,
      "the authored constraints are named: " + diagnostic.constraintIds.join(","));

    // The same radius met by the fixed start: redundant, again naming authored constraints only.
    var redundant = arcAboutOrigin(5);
    redundant.addConstraint(SketchConstraint.radius("radius", "arc", 5)).addConstraint(SketchConstraint.fixed("start",
      "arc.start"));
    var found = diagnose(redundant);
    expect(found.status == "redundant", "a radius the start already gives is redundant: " + found.status);
    for (id in found.constraintIds)
      expect(id.indexOf("#") < 0, "an internal row was reported: " + id);

    // An arc whose end is fixed off its circle cannot be solved, and says which constraints disagree.
    var off = arcAboutOrigin(5);
    off.addConstraint(SketchConstraint.fixed("start", "arc.start")).addConstraint(SketchConstraint.fixed("end",
      "arc.end"));
    off.replacePoint(new SketchPoint("arc.end", 0, 7));
    var offDiagnostic = diagnose(off);
    expect(offDiagnostic.status == "conflicting",
      "an end 7 from the centre with a start 5 away conflicts: " + offDiagnostic.status);
    for (id in offDiagnostic.constraintIds)
      expect(id.indexOf("#") < 0, "an internal row was reported: " + id);
  }

  /** An arc end joined to a line's end by one coincident constraint; the geometry then meets there. */
  static function joinsToLines():Void {
    var sketch = new ConstrainedSketch();
    sketch.addPoint(new SketchPoint("centre", 0, 0)).addPoint(new SketchPoint("from", 5,
      0)).addPoint(new SketchPoint("to", 0, 5.2))
      .addPoint(new SketchPoint("far", 0, 10.5)).addPoint(new SketchPoint("origin", 0, 0.1));
    sketch.addEntity(SketchEntity.arc("arc", "centre", "from", "to")).addEntity(SketchEntity.line("rise", "to", "far"));
    sketch.addConstraint(SketchConstraint.fixed("fix-centre",
      "centre")).addConstraint(SketchConstraint.fixed("fix-from", "from"))
      .addConstraint(SketchConstraint.fixed("fix-far", "far")).addConstraint(SketchConstraint.vertical("rise-up",
      "rise"))
      .addConstraint(SketchConstraint.pointOn("to-on-y-axis", "to", "rise"));
    var solved = sketch.solve();
    near(solved.x("to"), 0, "the end moved onto the vertical");
    near(solved.y("to"), 5, "the end stays on the circle");
    var geometry = SketchGeometry.build(sketch, solved);
    try {
      var meetings = geometry.intersections();
      expect(meetings.length == 1 && meetings[0].first == "arc" && meetings[0].second == "rise",
        "arc and line meet once");
      near(meetings[0].x, 0, "meeting x");
      near(meetings[0].y, 5, "meeting y");
      near(meetings[0].firstT, 1, "at the arc's end");
      near(meetings[0].secondT, 0, "at the line's start");
      geometry.close();
    } catch (error:Exception) {
      geometry.close();
      throw error;
    }
  }

  /** A capsule with endpoint arcs saves and loads unchanged. */
  static function roundTripDocument():Void {
    var source = new ConstrainedSketch();
    for (point in [
      new SketchPoint("l", -3, 0),
      new SketchPoint("r", 3, 0),
      new SketchPoint("bl", -3, -2),
      new SketchPoint("br", 3, -2),
      new SketchPoint("tl", -3, 2),
      new SketchPoint("tr", 3, 2)
    ])
      source.addPoint(point);
    source.addEntity(SketchEntity.line("bottom", "bl", "br")).addEntity(SketchEntity.line("top", "tr", "tl"))
      .addEntity(SketchEntity.arc("right-cap", "r", "br", "tr")).addEntity(SketchEntity.arc("left-cap", "l", "tl",
      "bl"));
    for (id in ["l", "r", "bl", "br", "tl", "tr"])
      source.addConstraint(SketchConstraint.fixed("fix-" + id, id));
    var document = new Document();
    document.add(new ConstrainedSketchFeature(source));
    var saved = DocumentCodec.encode(document);
    document.close();
    expect(saved.indexOf('"version":' + DocumentCodec.VERSION) >= 0 && saved.indexOf("startAngle") < 0,
      "a save is current-form");

    var loaded = DocumentCodec.decode(saved);
    var restored:ConstrainedSketchFeature = cast loaded.featureAt(0);
    var sketch = restored.sketch();
    var arcs = [for (entity in sketch.entities()) if (entity.kind == "arc") entity];
    expect(arcs.length == 2, "both arcs load");
    for (arc in arcs)
      expect(arc.second != null && arc.third != null, "an arc loads with its end points: " + arc.id);
    var face = SketchProfile.build(sketch, sketch.solve());
    near(face.shape.area(), 24 + 4 * Math.PI, "the capsule's area");
    face.close();
    expect(DocumentCodec.encode(loaded) == saved, "the saved document loads and saves unchanged");
    loaded.close();
  }

  /** The arc "arc" about a fixed centre at the origin: start `radius` away on the x axis, end on the y axis. */
  static function arcAboutOrigin(radius:Float = 5):ConstrainedSketch {
    var sketch = new ConstrainedSketch();
    sketch.addPoint(new SketchPoint("centre", 0, 0)).addPoint(new SketchPoint("arc.start", radius, 0))
      .addPoint(new SketchPoint("arc.end", 0, radius));
    sketch.addEntity(SketchEntity.arc("arc", "centre", "arc.start", "arc.end"));
    sketch.addConstraint(SketchConstraint.fixed("fix-centre", "centre"));
    return sketch;
  }

  static function diagnose(sketch:ConstrainedSketch):SolveDiagnostic {
    try {
      return sketch.solve().diagnostic;
    } catch (error:SketchSolveError) {
      return error.diagnostic;
    }
  }

  static function summary(sketch:ConstrainedSketch):String {
    var diagnostic = diagnose(sketch);
    return diagnostic.converged ? diagnostic.status + " dof=" + diagnostic.degreesOfFreedom : diagnostic.status;
  }

  static function near(actual:Float, expected:Float, what:String, tolerance:Float = 1e-6):Void
    expect(Math.abs(actual - expected) <= tolerance, '$what: expected $expected, got $actual');

  static function expect(condition:Bool, message:String):Void {
    if (!condition)
      throw "ArcEndpointsSmoke: " + message;
  }
}
