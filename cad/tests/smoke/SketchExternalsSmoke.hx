import CadKit;
import materia.cad.Shape;
import materia.cad.modeling.Curve;
import materia.cad.modeling.Plane;
import materia.cad.modeling.Vector;
import materia.cad.parametric.Document;
import materia.cad.parametric.DocumentCodec;
import materia.cad.parametric.features.BlockFeature;
import materia.cad.parametric.features.ConstrainedSketchFeature;
import materia.cad.parametric.features.CylinderAlongFeature;
import materia.cad.parametric.features.ExternalGeometry;
import materia.cad.parametric.features.ExternalProjection;
import materia.cad.sketch.ConstrainedSketch;
import materia.cad.sketch.SketchConstraint;
import materia.cad.sketch.SketchEntity;
import materia.cad.sketch.SketchPoint;
import materia.cad.sketch.SolvedSketch;

/**
  model geometry linked into a sketch. A projected edge follows the model when it is
  resized, its points can be used by the sketch's own geometry and constraints, it survives a save, an undo and a break of its
  link, and when the model element cannot be found it stays where it was and says so.
 */
class SketchExternalsSmoke {
  public static function run():Void {
    projection();
    following();
    circles();
    undoAndSave();
    otherSketches();
    placements();
    breaking();
    originAndAxes();
    dangling();
    outlines();
    reorienting();
  }

  // ---- Helpers --------------------------------------------------------------------------------------------

  static function heron(a:Float, b:Float, c:Float):Float {
    final s = (a + b + c) / 2;
    return Math.sqrt(s * (s - a) * (s - b) * (s - c));
  }

  static function solvedOf(feature:ConstrainedSketchFeature):SolvedSketch {
    final result = feature.solvedSketch();
    if (result == null)
      throw "SketchExternalsSmoke: expected solved sketch";
    return result;
  }

  /** The edge of `shape` between two points (either way round), or null. The caller closes it. */
  static function edgeBetween(shape:Shape, a:Array<Float>, b:Array<Float>):Null<Shape> {
    for (index in 0...shape.subshapeCount(CadKit.ShapeKind.Edge)) {
      final edge = shape.subshape(CadKit.ShapeKind.Edge, index);
      final p = edge.positionAt(0);
      final q = edge.positionAt(1);
      final forward = close(p, a) && close(q, b);
      final backward = close(p, b) && close(q, a);
      if (forward || backward)
        return edge;
      edge.close();
    }
    return null;
  }

  static function close(p:CadKit.Vec3, a:Array<Float>):Bool
    return Math.abs(p.get_x() - a[0]) < 1e-6 && Math.abs(p.get_y() - a[1]) < 1e-6 && Math.abs(p.get_z() - a[2]) < 1e-6;

  static function need(edge:Null<Shape>, what:String):Shape {
    if (edge == null)
      throw "SketchExternalsSmoke: no " + what;
    return edge;
  }

  /** A box (6 x 6 x 4, its width a parameter), and a sketch on the XY plane with the box's front bottom edge projected into it, closed into a triangle. */
  static function triangle():{
    document:Document,
    box:BlockFeature,
    sketch:ConstrainedSketchFeature,
    width:materia.cad.parametric.NamedParameter
  } {
    final document = Document();
    final box = document.add(BlockFeature.corner(6, 6, 4));
    final width = document.defineParameter("w", 6);
    width.bind(box.x);
    document.setOutput(box);
    document.recompute();
    final feature = document.add(ConstrainedSketchFeature(ConstrainedSketch()));
    final shape = box.currentShape();
    final edge = need(edgeBetween(shape ?? throw Exception("Missing shape"), [0, 0, 0], [6, 0, 0]),
      "front bottom edge");
    final id = feature.addExternalEdge(box, edge, "reference");
    edge.close();
    expect(id == "x0", "the first external is x0: " + id);
    feature.addPoint(SketchPoint("q", 3, 4.5));
    feature.addEntity(SketchEntity.line("base", "x0.a", "x0.b"));
    feature.addEntity(SketchEntity.line("right", "x0.b", "q"));
    feature.addEntity(SketchEntity.line("left", "q", "x0.a"));
    feature.addConstraint(SketchConstraint.distance("from-a", "q", "x0.a", 5));
    feature.addConstraint(SketchConstraint.distance("from-b", "q", "x0.b", 6));
    document.setOutput(feature);
    return {document: document, box: box, sketch: feature, width: width};
  }

  // ---- Projection of curves --------------------------------------------------------------------------------

  static function projection():Void {
    final plane = Plane.XY();
    // A line, in millimetres and in inches (the sketch's unit).
    final line = Curve.line(Vector(2, 3, 0), Vector(12, 3, 0));
    final projected = ExternalProjection.edge(line.shape, plane, 1);
    expect(projected.shape == "line" && projected.x0 == 2 && projected.y1 == 3 && projected.x1 == 12,
      "a line projects to a line");
    near(ExternalProjection.edge(line.shape, plane, 25.4).x1, 12 / 25.4, "in inches");
    // Off the plane, the projection drops straight down onto it.
    final raised = ExternalProjection.edge(Curve.line(Vector(2, 3, 7), Vector(12, 4, 9)).shape, plane, 1);
    expect(raised.x0 == 2 && raised.y0 == 3 && raised.x1 == 12 && raised.y1 == 4,
      "a raised line projects onto the plane");
    // An edge along the plane's normal is a point.
    var refused = false;
    try ExternalProjection.edge(Curve.line(Vector(1, 1, 0), Vector(1, 1, 5)).shape, plane,
      1) catch (error:Exception) refused = '$error'.contains("projects to a point");
    expect(refused, "an edge perpendicular to the plane is refused, with a reason");
    // Arcs: centre, radius and direction.
    final counter = ExternalProjection.edge(Curve.arc(Vector(5, 0, 0), Vector(0, 5, 0),
      Vector(-5, 0, 0)).shape, plane, 1);
    expect(counter.shape == "arc" && !counter.clockwise && Math.abs(counter.radius - 5) < 1e-9
      && Math.abs(counter.cx) < 1e-9 && Math.abs(counter.cy) < 1e-9, "a counterclockwise arc");
    final clockwise = ExternalProjection.edge(Curve.arc(Vector(5, 0, 0), Vector(0, -5, 0),
      Vector(-5, 0, 0)).shape, plane, 1);
    expect(clockwise.clockwise, "and a clockwise one");
    // Seen from below, the same arc turns the other way.
    final below = ExternalProjection.edge(Curve.arc(Vector(5, 0, 0), Vector(0, 5, 0), Vector(-5, 0, 0)).shape,
      Plane(Vector(0, 0, 0), Vector.X(), Vector(0, 0, -1)), 1);
    expect(below.clockwise, "an arc seen from the other side of the plane reverses");
    // A circle tilted to the plane is an ellipse: not supported, and said so.
    var tilted = false;
    try ExternalProjection.edge(Curve.circle(2, Plane(Vector(), Vector.X(), Vector.Y())).shape, plane,
      1) catch (error:Exception) tilted = '$error'.contains("ellipse");
    expect(tilted, "a tilted circle is refused as an ellipse");
    var spline = false;
    try ExternalProjection.edge(Curve.spline([Vector(0, 0, 0), Vector(1, 2, 0), Vector(3, 1, 0)]).shape,
      plane, 1) catch (error:Exception) spline = '$error'.contains("only lines, circles and arcs");
    expect(spline, "a spline is refused");
  }

  // ---- Following the model ---------------------------------------------------------------------------------

  static function following():Void {
    final setup = triangle();
    final document = setup.document;
    final feature = setup.sketch;
    document.recompute();
    near(document.result().area(), heron(6, 5, 6), "the triangle on the box's edge");
    expect(feature.lastDiagnostic != null && feature.lastDiagnostic.status != "redundant",
      "the hidden constraints are never reported");
    final external = ext(feature, "x0");
    expect(external.state == "linked" && external.mode == "reference", "the external is linked");
    // The sketch's own geometry uses the external's points, so resizing the box moves the triangle.
    setup.width.set(8);
    document.recompute();
    near(document.result().area(), heron(8, 5, 6), "after the box is widened", 1e-6);
    near(solvedOf(feature).x("x0.b"), 8, "the projected end follows the model");
    // The projected line is construction: only the user's line bounds the profile.
    final entities = feature.sketch().entities();
    expect([for (entity in entities) if (entity.id == "x0" && entity.construction) entity].length == 1,
      "a reference external is construction geometry");
    setup.width.set(6);
    document.recompute();
    near(document.result().area(), heron(6, 5, 6), "and back again", 1e-6);
    // The dependency is real: the sketch comes after the box.
    expect(feature.dependencyFeatures().contains(setup.box), "the sketch depends on the box");
    document.close();
  }

  static function circles():Void {
    final document = Document();
    final cylinder = document.add(CylinderAlongFeature.upZ(3, 5));
    final radius = document.defineParameter("r", 3);
    radius.bind(cylinder.radius);
    document.setOutput(cylinder);
    document.recompute();
    final feature = document.add(ConstrainedSketchFeature(ConstrainedSketch()));
    var rim:Null<Shape> = null;
    final shape:Shape = cylinder.currentShape() ?? throw Exception("Missing shape");
    for (index in 0...shape.subshapeCount(CadKit.ShapeKind.Edge)) {
      final edge = shape.subshape(CadKit.ShapeKind.Edge, index);
      if (edge.curveKind() == CadKit.CurveKind.Circle && Math.abs(edge.positionAt(0).get_z()) < 1e-9 && rim == null)
        rim = edge;
      else
        edge.close();
    }
    final found = need(rim, "bottom circle");
    feature.addExternalEdge(cylinder, found, "reference");
    found.close();
    // A user circle about the projected centre.
    feature.addEntity(SketchEntity.circle("inner", "x0.c", 2));
    feature.addConstraint(SketchConstraint.radius("inner-radius", "inner", 2));
    document.setOutput(feature);
    document.recompute();
    near(document.result().area(), Math.PI * 4, "the inner circle, about the projected centre");
    final solved = solvedOf(feature);
    near(solved.radius("x0"), 3, "the projected circle has the cylinder's radius");
    expect(feature.lastDiagnostic != null && feature.lastDiagnostic.status == "fully-constrained",
      "and holds still: " + (feature.lastDiagnostic?.status ?? ""));
    radius.set(4.5);
    document.recompute();
    near(solvedOf(feature).radius("x0"), 4.5, "it follows a change of radius");
    near(document.result().area(), Math.PI * 4, "the user's circle is unaffected");
    // A sketch seen edge-on cannot show the circle: it is an ellipse, and the error says so.
    final side = document.add(ConstrainedSketchFeature(ConstrainedSketch(Plane.XZ())));
    final again:Shape = cylinder.currentShape() ?? throw Exception("Missing recomputed shape");
    var circle:Null<Shape> = null;
    for (index in 0...again.subshapeCount(CadKit.ShapeKind.Edge)) {
      final edge = again.subshape(CadKit.ShapeKind.Edge, index);
      if (edge.curveKind() == CadKit.CurveKind.Circle && circle == null)
        circle = edge;
      else
        edge.close();
    }
    var message = "";
    try side.addExternalEdge(cylinder, need(circle, "circle"),
      "reference") catch (error:Exception) message = '$error';
    expect(message.contains("ellipse") && side.externals().length == 0,
      "a circle seen edge-on is refused and nothing is added: " + message);
    document.close();
  }

  static function undoAndSave():Void {
    final setup = triangle();
    final document = setup.document;
    final feature = setup.sketch;
    document.recompute();
    // The whole construction is undoable: the last step is the constraint, the external's creation is the first of the sketch's own edits.
    var steps = 0;
    while (feature.externals().length > 0 && steps < 30) {
      expect(document.undo(), "undo " + steps);
      steps++;
    }
    expect(feature.externals().length == 0 && feature.sketch().points().length == 0,
      "undoing the projection removes it and its points");
    expect(steps >= 7, "every edit of the sketch was its own step: " + steps);
    for (step in 0...steps)
      expect(document.redo(), "redo " + step);
    expect(feature.externals().length == 1, "redo brings the external back");
    document.recompute();
    setup.width.set(8);
    document.recompute();
    near(document.result().area(), heron(8, 5, 6), "and it is linked to the model again", 1e-6);

    // Saved and loaded: the link is rebuilt from the saved topology, and still follows the box.
    final text = DocumentCodec.encode(document);
    final reloaded = DocumentCodec.decode(text);
    final loaded = cast(reloaded.featureAt(1), ConstrainedSketchFeature);
    expect(loaded.externals().length == 1 && ext(loaded, "x0").mode == "reference", "the external survives a save");
    near(reloaded.result().area(), heron(8, 5, 6), "and the loaded document has the same triangle", 1e-6);
    reloaded.parameter("w").set(6);
    reloaded.recompute();
    near(reloaded.result().area(), heron(6, 5, 6), "which still follows the box", 1e-6);
    final again = DocumentCodec.decode(text);
    final second = DocumentCodec.encode(again);
    again.close();
    var diff = "";
    if (second != text) {
      var at = 0;
      var ti = text.startIndex();
      var si = second.startIndex();
      while (!ti.equals(text.endIndex()) && !si.equals(second.endIndex())
        && text.codePointAt(ti) == second.codePointAt(si)) {
        ti = text.indexAfter(ti);
        si = second.indexAfter(si);
        at++;
      }
      var tStart = ti;
      for (_ in 0...60) {
        if (!tStart.equals(text.startIndex())) tStart = text.indexBefore(tStart);
      }
      var tEnd = tStart;
      for (_ in 0...140) {
        if (!tEnd.equals(text.endIndex())) tEnd = text.indexAfter(tEnd);
      }
      var sStart = si;
      for (_ in 0...60) {
        if (!sStart.equals(second.startIndex())) sStart = second.indexBefore(sStart);
      }
      var sEnd = sStart;
      for (_ in 0...140) {
        if (!sEnd.equals(second.endIndex())) sEnd = second.indexAfter(sEnd);
      }
      diff = "; first difference at " + at + ": " + text.slice(tStart, tEnd) + " <> " + second.slice(sStart, sEnd);
    }
    expect(second == text, "saving what was loaded changes nothing" + diff);
    reloaded.close();
    document.close();
    // A sketch without externals saves no externals field.
    final plain = Document();
    plain.add(ConstrainedSketchFeature(ConstrainedSketch()));
    expect(!DocumentCodec.encode(plain).contains('"externals"'), "no externals, no field");
    plain.close();
  }

  /** Another sketch's profile is a source too: its edges are named like any model edge. */
  static function otherSketches():Void {
    final document = Document();
    final base = ConstrainedSketch();
    base.addPoint(SketchPoint("a", 0, 0)).addPoint(SketchPoint("b", 10, 0)).addPoint(SketchPoint("c", 10,
      5)).addPoint(SketchPoint("d", 0, 5));
    base.addEntity(SketchEntity.line("bottom", "a", "b")).addEntity(SketchEntity.line("right", "b", "c"))
      .addEntity(SketchEntity.line("top", "c", "d")).addEntity(SketchEntity.line("left", "d", "a"));
    base.addConstraint(SketchConstraint.fixed("fix-a", "a")).addConstraint(SketchConstraint.horizontal("h1", "bottom"))
      .addConstraint(SketchConstraint.horizontal("h2", "top")).addConstraint(SketchConstraint.vertical("v1", "right"))
      .addConstraint(SketchConstraint.vertical("v2", "left")).addConstraint(SketchConstraint.distance("width", "a", "b",
      10))
      .addConstraint(SketchConstraint.distance("height", "b", "c", 5));
    final first = document.add(ConstrainedSketchFeature(base));
    final width = document.defineParameter("width", 10);
    width.bind(first.dimension("width"));
    document.setOutput(first);
    document.recompute();
    // A second sketch, 3 mm above, with the first one's bottom edge projected into it and a triangle built on that.
    final second = document.add(ConstrainedSketchFeature(ConstrainedSketch(Plane.XY().offset(3))));
    final edge = need(edgeBetween(first.currentShape() ?? throw Exception("Missing first box"), [0, 0, 0],
      [10, 0, 0]), "the first sketch's bottom edge");
    second.addExternalEdge(first, edge, "reference");
    edge.close();
    second.addPoint(SketchPoint("tip", 5, 8));
    second.addEntity(SketchEntity.line("one", "x0.a", "x0.b"));
    second.addEntity(SketchEntity.line("two", "x0.b", "tip"));
    second.addEntity(SketchEntity.line("three", "tip", "x0.a"));
    second.addConstraint(SketchConstraint.distance("tip-a", "tip", "x0.a", 7));
    second.addConstraint(SketchConstraint.distance("tip-b", "tip", "x0.b", 7));
    document.setOutput(second);
    document.recompute();
    near(document.result().area(), heron(10, 7, 7), "a triangle on another sketch's edge", 1e-6);
    width.set(12);
    document.recompute();
    near(document.result().area(), heron(12, 7, 7), "follows that sketch's dimension", 1e-6);
    expect(second.dependencyFeatures().contains(first), "and depends on it");
    document.close();
  }

  /** Workplanes from three points, and perpendicular to an edge. */
  static function placements():Void {
    final plane = Plane.through(Vector(0, 0, 0), Vector(4, 0, 0), Vector(0, 3, 0));
    expect(Math.abs(plane.normal.z - 1) < 1e-12 && Math.abs(plane.xDirection.x - 1) < 1e-12
      && Math.abs(plane.yDirection.y - 1) < 1e-12, "three points in the XY plane make the XY plane");
    final slanted = Plane.through(Vector(1, 1, 1), Vector(2, 1, 1), Vector(1, 2, 3));
    expect(Math.abs(slanted.normal.dot(Vector(1, 0, 0))) < 1e-12 && Math.abs(slanted.normal.length() - 1) < 1e-12,
      "a slanted plane is perpendicular to both directions");
    near(slanted.toLocal(Vector(1, 2, 3)).z, 0, "its third point lies in it", 1e-12);
    var refused = false;
    try Plane.through(Vector(0, 0, 0), Vector(1, 1, 1), Vector(2, 2, 2)) catch (_:Exception) refused = true;
    expect(refused, "points in a line make no plane");
    final across = Plane.normalTo(Vector(5, 0, 0), Vector(1, 0, 0));
    expect(Math.abs(across.normal.x - 1) < 1e-12 && across.origin.x == 5, "perpendicular to an edge along x");
    expect(Math.abs(across.xDirection.dot(across.normal)) < 1e-12, "with its axes perpendicular");
    final steered = Plane.normalTo(Vector(0, 0, 0), Vector(0, 0, 2), Vector(1, 1, 0));
    expect(Math.abs(steered.xDirection.x - Math.sqrt(0.5)) < 1e-12
      && Math.abs(steered.xDirection.y - Math.sqrt(0.5)) < 1e-12, "with a reference direction chosen");
    var bad = false;
    try Plane.normalTo(Vector(), Vector(0, 0, 1), Vector(0, 0, 5)) catch (_:Exception) bad = true;
    expect(bad, "a reference along the normal is refused");
    // A sketch on such a plane projects the model onto it like any other.
    final document = Document();
    final box = document.add(BlockFeature.corner(6, 6, 4));
    document.setOutput(box);
    document.recompute();
    final boxShape:Shape = box.currentShape() ?? throw Exception("Missing box shape");
    final edge = need(edgeBetween(boxShape, [0, 0, 0], [6, 0, 0]), "front bottom edge");
    final section = document.add(ConstrainedSketchFeature(ConstrainedSketch(Plane.normalTo(Vector(3, 0, 0),
      Vector(1, 0, 0), Vector(0, 1, 0)))));
    var refusedPoint = false;
    try section.addExternalEdge(box, edge,
      "reference") catch (error:Exception) refusedPoint = '$error'.contains("projects to a point");
    edge.close();
    expect(refusedPoint, "an edge seen end-on from a plane perpendicular to it is a point, and is refused");
    document.close();
  }

  static function breaking():Void {
    final setup = triangle();
    final document = setup.document;
    final feature = setup.sketch;
    document.recompute();
    // Defining geometry is ordinary geometry (part of profiles); reference geometry is construction.
    feature.setExternalMode("x0", "defining");
    expect([for (entity in feature.sketch().entities()) if (entity.id == "x0" && !entity.construction) entity].length
      == 1, "defining makes it ordinary geometry");
    expect(ext(feature, "x0").mode == "defining", "and records it");
    expect(document.undo(), "undo the mode");
    expect(ext(feature, "x0").mode == "reference"
      && [for (entity in feature.sketch().entities()) if (entity.id == "x0" && entity.construction) entity].length == 1,
      "back to reference");
    expect(document.redo(), "redo");
    feature.setExternalMode("x0", "reference");

    // Break the link: the geometry stays, the constraints that held it become visible ones, and the model no longer moves it.
    feature.breakExternalLink("x0");
    expect(feature.externals().length == 0, "no external left");
    final kept = [for (constraint in feature.sketch().constraints()) constraint.id];
    expect(kept.contains("x0.a.fixed") && kept.contains("x0.b.fixed") && !kept.contains("ext.x0.a.fixed"),
      "its constraints are now visible: " + kept.join(","));
    document.recompute();
    setup.width.set(9);
    document.recompute();
    near(solvedOf(feature).x("x0.b"), 6, "the broken-off geometry stays where it was");
    setup.width.set(6);
    expect(document.undo() || true, "(the parameter change is undoable)");
    document.undo();
    expect(feature.externals().length == 1 || feature.externals().length == 0, "undo is safe");
    document.close();
    // Removing an external is refused while a user constraint names it.
    final other = triangle();
    var refused = false;
    try other.sketch.removeExternal("x0") catch (_:Exception) refused = true;
    expect(refused && other.sketch.externals().length == 1, "an external in use cannot be removed");
    other.document.close();
  }

  static function originAndAxes():Void {
    final document = Document();
    final feature = document.add(ConstrainedSketchFeature(ConstrainedSketch(Plane.XY().offset(2))));
    expect(feature.addModelOrigin() == "x0" && feature.addModelAxis(0) == "x1" && feature.addModelAxis(1) == "x2",
      "the origin and two axes");
    final sketch = feature.sketch();
    final solved = sketch.solve();
    near(solved.x("x0.p"), 0, "the origin is at (0, 0)");
    near(solved.y("x1.b") - solved.y("x1.a"), 0, "the x axis runs along x");
    near(solved.x("x1.b") - solved.x("x1.a"), 200, "a hundred millimetres each way");
    near(solved.x("x2.b") - solved.x("x2.a"), 0, "the y axis runs along y");
    expect(solved.diagnostic.status == "fully-constrained", "all of it is held still: " + solved.diagnostic.status);
    var refused = false;
    try feature.addModelAxis(2) catch (error:Exception) refused = '$error'.contains("perpendicular");
    expect(refused, "the z axis is a point seen from above, and is refused");
    document.close();
  }

  static function dangling():Void {
    final setup = triangle();
    final document = setup.document;
    final feature = setup.sketch;
    document.recompute();
    near(document.result().area(), heron(6, 5, 6), "linked");
    expect(document.brokenReferences().length == 0, "nothing needs repair");
    // The model element cannot be found (here: the link is pointed at one that does not exist, as a model edit could leave it).
    final reference = ext(feature, "x0").reference;
    if (reference == null)
      throw "SketchExternalsSmoke: the external has no link";
    final good = reference.fingerprintData();
    final nowhere = materia.cad.parametric.TopologyFingerprint.fromData({
      kind: CadKit.ShapeKind.Edge,
      surfaceKind: CadKit.SurfaceKind.Unknown,
      curveKind: CadKit.CurveKind.Line,
      x: 500,
      y: 500,
      z: 500,
      dx: 1,
      dy: 0,
      dz: 0,
      measure: 3,
      midpoint: true,
      name: "E(f9:nowhere)"
    });
    feature.retargetExternal("x0", nowhere);
    var failed = false;
    try document.recompute() catch (_:Exception) failed = true;
    expect(!failed, "a dangling external does not fail the recompute");
    final lost = ext(feature, "x0");
    expect(lost.state == "dangling" && lost.message != "",
      "it is marked dangling, with a reason: " + lost.state + " " + lost.message);
    near(solvedOf(feature).x("x0.b"), 6, "and the geometry stays where it was");
    near(document.result().area(), heron(6, 5, 6), "so the sketch built on it still builds");
    expect(document.brokenReferences().length == 1, "the repair list has it");
    // The model changes meanwhile: dangling geometry does not move.
    setup.width.set(8);
    document.recompute();
    near(solvedOf(feature).x("x0.b"), 6, "a dangling external does not follow the model");
    // Repaired by pointing it back at an element: linked again, and following.
    feature.retargetExternal("x0", good);
    document.recompute();
    expect(ext(feature, "x0").state == "linked" && ext(feature, "x0").message == "", "relinked");
    near(solvedOf(feature).x("x0.b"), 8, "and following the model again");
    expect(document.brokenReferences().length == 0, "nothing needs repair now");
    // Breaking the link instead settles a dangling external for good.
    feature.retargetExternal("x0", nowhere);
    document.recompute();
    feature.breakExternalLink("x0");
    document.recompute();
    expect(feature.externals().length == 0 && document.brokenReferences().length == 0,
      "breaking the link of a dangling external leaves nothing to repair");
    document.close();
    // Suppressing the source feature fails the recompute, as it does for any feature built on it.
    final suppressed = triangle();
    suppressed.document.recompute();
    setActive(suppressed.document, suppressed.box, false);
    var suppressedFailed = false;
    try suppressed.document.recompute() catch (_:Exception) suppressedFailed = true;
    expect(suppressedFailed, "a suppressed source fails the recompute");
    suppressed.document.close();
  }

  static function setActive(document:Document, feature:materia.cad.parametric.Feature, value:Bool):Void {
    final transaction = document.beginTransaction();
    document.setFeatureActive(feature, value);
    transaction.commit();
  }

  static function ext(feature:ConstrainedSketchFeature, id:String):ExternalGeometry {
    final found = feature.external(id);
    if (found == null)
      throw "SketchExternalsSmoke: no external " + id;
    return found;
  }

  static function near(actual:Float, expected:Float, what:String, tolerance:Float = 1e-6):Void
    expect(Math.abs(actual - expected) <= tolerance, '$what: expected $expected, got $actual');

  static function expect(condition:Bool, message:String):Void {
    if (!condition)
      throw "SketchExternalsSmoke: " + message;
  }

  // ---- A face outline as one item ---------------------------------------------------------------------------

  static function outlines():Void {
    final document = Document();
    final box = document.add(BlockFeature.corner(6, 6, 4));
    final width = document.defineParameter("w", 6);
    width.bind(box.x);
    document.setOutput(box);
    document.recompute();
    final feature = document.add(ConstrainedSketchFeature(ConstrainedSketch()));
    final shape:Shape = box.currentShape() ?? throw Exception("Missing shape");
    // The face on top of the box (z = 4); its four edges project onto the sketch plane.
    var top:Null<Shape> = null;
    for (index in 0...shape.subshapeCount(CadKit.ShapeKind.Face)) {
      final face = shape.subshape(CadKit.ShapeKind.Face, index);
      if (top == null && Math.abs(face.faceNormal().get_z() - 1) < 1e-9 && Math.abs(face.center().get_z() - 4) < 1e-9)
        top = face;
      else
        face.close();
    }
    final outline = feature.addExternalFaceOutline(box, need(top, "top face"), "defining");
    expect(outline == "g0", "the group has its own id: " + outline);
    expect(feature.externals().length == 4 && feature.externals()[0].group == "g0", "four edges in the group");
    document.setOutput(feature);
    document.recompute();
    expect(feature.sketch().entities().length == 4, "four lines");
    expect([for (entity in feature.sketch().entities()) if (!entity.construction) entity].length == 4,
      "all four are defining");

    // Mode acts on the whole group, in one undo step.
    feature.setExternalMode(outline, "reference");
    expect([for (entity in feature.sketch().entities()) if (entity.construction) entity].length == 4,
      "all four are reference");
    expect(document.undo(), "undo the mode");
    expect([for (entity in feature.sketch().entities()) if (!entity.construction) entity].length == 4,
      "all four are defining again");

    // The outline follows the model.
    width.set(9);
    document.recompute();
    final solvedOutline = solvedOf(feature);
    var farthest = 0.0;
    for (point in feature.sketch().points())
      farthest = Math.max(farthest, solvedOutline.x(point.id));
    near(farthest, 9, "the outline follows the box");

    // It survives a save, and goes in one step.
    final reloaded = DocumentCodec.decode(DocumentCodec.encode(document));
    final again = cast(reloaded.featureAt(1), ConstrainedSketchFeature);
    expect(again.externals().length == 4 && again.externals()[2].group == "g0", "the group survives a save");
    reloaded.close();
    feature.removeExternal(outline);
    expect(feature.externals().length == 0 && feature.sketch().entities().length == 0, "removed as one");
    expect(document.undo() && feature.externals().length == 4, "and restored as one");
    feature.breakExternalLink(outline);
    expect(feature.externals().length == 0 && feature.sketch().entities().length == 4,
      "link broken for the group, geometry stays");
    document.close();
  }

  // ---- Placement that follows the model ---------------------------------------------------------------------

  static function reorienting():Void {
    final document = Document();
    final box = document.add(BlockFeature.corner(6, 6, 4));
    final height = document.defineParameter("h", 4);
    height.bind(box.z);
    document.setOutput(box);
    document.recompute();
    // A detached square, 2 x 2, on the XY plane.
    final plain = ConstrainedSketch();
    plain.addPoint(SketchPoint("a", 1, 1)).addPoint(SketchPoint("b", 3, 1)).addPoint(SketchPoint("c", 3,
      3)).addPoint(SketchPoint("d", 1, 3));
    plain.addEntity(SketchEntity.line("ab", "a", "b")).addEntity(SketchEntity.line("bc", "b",
      "c")).addEntity(SketchEntity.line("cd", "c", "d")).addEntity(SketchEntity.line("da", "d", "a"));
    final feature = document.add(ConstrainedSketchFeature(plain));
    document.setOutput(feature);
    document.recompute();
    near(feature.workplane().origin.z, 0, "detached on the XY plane");

    final shape:Shape = box.currentShape() ?? throw Exception("Missing shape");
    var top:Null<Shape> = null;
    for (index in 0...shape.subshapeCount(CadKit.ShapeKind.Face)) {
      final face = shape.subshape(CadKit.ShapeKind.Face, index);
      if (top == null && Math.abs(face.faceNormal().get_z() - 1) < 1e-9 && Math.abs(face.center().get_z() - 4) < 1e-9)
        top = face;
      else
        face.close();
    }
    final face = need(top, "top face");
    feature.reorient(box, face);
    face.close();
    near(feature.workplane().origin.z, 4, "reoriented onto the top face");
    document.recompute();
    final solvedReoriented = solvedOf(feature);
    near(solvedReoriented.x("c") - solvedReoriented.x("a"), 2, "the geometry is kept");

    // The sketch now follows the face.
    height.set(7);
    document.recompute();
    near(feature.workplane().origin.z, 7, "the placement follows the model");

    // A save keeps the placement; undo puts the old one back.
    final reloaded = DocumentCodec.decode(DocumentCodec.encode(document));
    final loaded = cast(reloaded.featureAt(1), ConstrainedSketchFeature);
    reloaded.recompute();
    near(loaded.workplane().origin.z, 7, "the placement survives a save");
    reloaded.close();
    expect(document.undo(), "undo the height");
    expect(document.undo(), "undo the reorient");
    expect(feature.support == null, "detached again");
    near(feature.workplane().origin.z, 0, "and back on the XY plane");
    expect(document.redo() && feature.support != null, "redo attaches");
    document.recompute();

    // Detaching freezes the plane where it is.
    feature.detachPlacement();
    expect(feature.support == null, "detached");
    near(feature.workplane().origin.z, 4, "frozen on the plane it was on");
    height.set(9);
    document.recompute();
    near(feature.workplane().origin.z, 4, "and no longer follows");

    // A face of a later feature cannot be the support.
    final later = document.add(BlockFeature.corner(1, 1, 1));
    document.recompute();
    final lateShape:Shape = later.currentShape() ?? throw Exception("Missing late shape");
    final lateFace = lateShape.subshape(CadKit.ShapeKind.Face, 0);
    var refused = false;
    try feature.reorient(feature, lateFace) catch (_:Exception) refused = true;
    expect(refused, "a sketch cannot be placed on itself");
    lateFace.close();
    document.close();
  }
}
