import materia.cad.Shape;
import materia.cad.modeling.Plane;
import materia.cad.modeling.Vector;
import materia.cad.parametric.Document;
import materia.cad.parametric.DocumentCodec;
import materia.cad.parametric.Feature;
import materia.cad.parametric.SelectionRecipe;
import materia.cad.parametric.features.BlockFeature;
import materia.cad.parametric.features.BooleanFeature;
import materia.cad.parametric.features.BooleanOperation;
import materia.cad.parametric.features.ConstrainedSketchFeature;
import materia.cad.parametric.features.ExtrudeFeature;
import materia.cad.parametric.features.PlaceFeature;
import materia.cad.parametric.features.PocketFeature;
import materia.cad.parametric.features.SketchFeature;
import materia.cad.parametric.recording.DocumentBuilder;
import materia.cad.sketch.ArcAngles;
import materia.cad.sketch.ConstrainedSketch;
import materia.cad.sketch.ProfileError;
import materia.cad.sketch.SketchConstraint;
import materia.cad.sketch.SketchEntity;
import materia.cad.sketch.SketchPoint;
import materia.cad.sketch.SketchProfile;
import materia.cad.sketch.SketchSession;
import materia.cad.sketch.SketchSolveError;
import materia.cad.sketch.SolverSettings;

class ConstrainedSketchSmoke {
  static function check(value:Bool, message:String):Void {
    if (!value) throw message;
  }
  static function near(value:Float, expected:Float):Void {
    check(Math.abs(value - expected) < 1e-5, 'expected $expected, got $value');
  }
  static function shapeOf(feature:Feature):Shape {
    final shape = feature.currentShape();
    if (shape == null) throw "expected feature shape";
    return shape;
  }
  static function failObserver():Void {
    throw "observer failure";
  }
  static function fixedRectangle(width:Float, height:Float, units:String = "mm"):ConstrainedSketch {
    final sketch = ConstrainedSketch(null, units);
    final coordinates = [
      [-width / 2, -height / 2],
      [width / 2, -height / 2],
      [width / 2, height / 2],
      [-width / 2, height / 2]
    ];
    for (index in 0...4) {
      sketch.addPoint(SketchPoint("rectangle.point" + index, coordinates[index][0], coordinates[index][1]));
      sketch.addConstraint(SketchConstraint.fixed("rectangle.fixed" + index, "rectangle.point" + index));
    }
    for (index in 0...4) {
      sketch.addEntity(SketchEntity.line("rectangle.edge" + index,
        "rectangle.point" + index,
        "rectangle.point" + ((index + 1) % 4)));
    }
    return sketch;
  }
  static function sketchInUnits(source:ConstrainedSketch, units:String):ConstrainedSketch {
    final result = ConstrainedSketch(source.plane, units, source.settings);
    for (point in source.points()) result.addPoint(point);
    for (entity in source.entities()) result.addEntity(entity);
    for (constraint in source.constraints()) result.addConstraint(constraint);
    return result;
  }

  public static function run():Void {
    final sketch = ConstrainedSketch();
    sketch.addPoint(SketchPoint("p0",
      0.2, -0.1)).addPoint(SketchPoint("p1", 9.7, 0.3)).addPoint(SketchPoint("p2",
      10.4,
      5.1)).addPoint(SketchPoint("p3",
      -0.3,
      4.8));
    sketch.addEntity(SketchEntity.line("bottom",
      "p0", "p1")).addEntity(SketchEntity.line("right", "p1", "p2")).addEntity(SketchEntity.line("top",
      "p2",
      "p3")).addEntity(SketchEntity.line("left",
      "p3",
      "p0"));
    sketch.addConstraint(SketchConstraint.fixed("origin", "p0")).addConstraint(SketchConstraint.horizontal("h0",
      "bottom")).addConstraint(SketchConstraint.horizontal("h1",
      "top")).addConstraint(SketchConstraint.vertical("v0",
      "right")).addConstraint(SketchConstraint.vertical("v1",
      "left")).addConstraint(SketchConstraint.distance("width",
      "p0",
      "p1",
      10)).addConstraint(SketchConstraint.distance("height",
      "p1",
      "p2",
      5));
    final solved = sketch.solve();
    near(solved.x("p1") - solved.x("p0"), 10);
    near(solved.y("p2") - solved.y("p1"), 5);
    check(solved.diagnostic.converged, "rectangle converges");

    final circle = ConstrainedSketch();
    circle.addPoint(SketchPoint("c", 2, 3)).addEntity(SketchEntity.circle("circle", "c", 1.2));
    circle.addConstraint(SketchConstraint.fixed("center",
      "c")).addConstraint(SketchConstraint.radius("r", "circle", 4));
    near(circle.solve().radius("circle"), 4);

    final loose = ConstrainedSketch();
    loose.addPoint(SketchPoint("a", 0, 0)).addPoint(SketchPoint("b", 2, 1)).addEntity(SketchEntity.line("l",
      "a",
      "b"));
    loose.addConstraint(SketchConstraint.horizontal("horizontal", "l"));
    check(loose.solve().diagnostic.status == "under-constrained", "local degrees of freedom");
    loose.addConstraint(SketchConstraint.horizontal("duplicate", "l"));
    check(loose.solve().diagnostic.status == "redundant", "redundancy diagnosis");

    final openSketch = ConstrainedSketch();
    openSketch.addPoint(SketchPoint("draft.a", 0, 0)).addPoint(SketchPoint("draft.b", 4, 1));
    openSketch.addEntity(SketchEntity.line("draft.edge", "draft.a", "draft.b"));
    final sketchSession = SketchSession(openSketch);
    final underconstrainedSolution:materia.cad.sketch.SolvedSketch = sketchSession.solution
      ?? throw Exception("Missing underconstrained solution");
    check(sketchSession.isSolved
      && sketchSession.degreesOfFreedom == 4 && underconstrainedSolution.diagnostic.status == "under-constrained",
      "unfinished open sketches expose a solved state and remaining freedom");
    var openProfileRejected = false;
    try sketchSession.buildProfile() catch (error:ProfileError) openProfileRejected = error.kind == "open";
    check(openProfileRejected, "profile construction remains a separate closed-boundary requirement");
    check(sketchSession.edit(draft -> {
      draft.addConstraint(SketchConstraint.fixed("draft.lock-a", "draft.a"));
      draft.addConstraint(SketchConstraint.fixed("draft.lock-b", "draft.b"));
    }), "draft accepts a solvable edit");
    final previousDraftSolution = sketchSession.lastValidSolution;
    check(!sketchSession.edit(draft -> draft.addConstraint(SketchConstraint.distance("draft.conflict",
      "draft.a",
      "draft.b",
      10))),
      "conflicting draft edit is reported without discarding the authored draft");
    final conflictDiagnostic:materia.cad.sketch.SolveDiagnostic = sketchSession.diagnostic
      ?? throw Exception("Missing conflict diagnostic");
    check(!sketchSession.isSolved && conflictDiagnostic.status == "conflicting"
      && sketchSession.conflictingConstraintIds.contains("draft.conflict")
      && sketchSession.lastValidSolution == previousDraftSolution,
      "draft conflict exposes implicated constraints and retains the previous valid solution");
    check(sketchSession.edit(draft -> draft.removeConstraint("draft.conflict"))
      && sketchSession.isSolved && sketchSession.degreesOfFreedom == 0,
      "draft can recover after a conflicting constraint is removed");

    final conflict = ConstrainedSketch();
    conflict.addPoint(SketchPoint("a", 0, 0)).addPoint(SketchPoint("b", 1, 0));
    conflict.addConstraint(SketchConstraint.fixed("fa",
      "a")).addConstraint(SketchConstraint.fixed("fb", "b")).addConstraint(SketchConstraint.distance("impossible",
      "a",
      "b",
      2));
    var failed = false;
    try conflict.solve() catch (error:SketchSolveError) {
      failed = error.diagnostic.status == "conflicting" && error.diagnostic.constraintIds.length > 0;
    }
    check(failed, "conflicting constraints are distinct");

    final limited = ConstrainedSketch(null, "mm", SolverSettings(1e-12, 1e-7, 1, 1e-3));
    limited.addPoint(SketchPoint("a", 0, 0)).addPoint(SketchPoint("b", 100, 50));
    limited.addConstraint(SketchConstraint.fixed("fixed", "a")).addConstraint(SketchConstraint.distance("target",
      "a",
      "b",
      2));
    failed = false;
    try limited.solve() catch (error:SketchSolveError) failed = error.diagnostic.status == "nonconvergent";
    check(failed, "iteration exhaustion is nonconvergence");

    final invalid = ConstrainedSketch();
    invalid.addPoint(SketchPoint("bad", 0 / 0, 0));
    failed = false;
    try invalid.solve() catch (error:SketchSolveError) failed = error.diagnostic.status == "invalid"
      && error.diagnostic.constraintIds[0] == "bad";
    check(failed, "non-finite authored input is invalid");

    final translated = ConstrainedSketch();
    translated.addPoint(SketchPoint("translated.a", 1e9, 1e9)).addPoint(SketchPoint("translated.b",
      1e9 + 10,
      1e9)).addConstraint(SketchConstraint.fixed("translated.fixed",
      "translated.a")).addConstraint(SketchConstraint.distance("translated.distance",
      "translated.a",
      "translated.b",
      12));
    final translatedResult = translated.solve();
    near(translatedResult.x("translated.b") - translatedResult.x("translated.a"), 12);
    check(translatedResult.diagnostic.iterations > 0, "translation does not relax linear tolerance");
    final translatedAngle = ConstrainedSketch();
    translatedAngle.addPoint(SketchPoint("angle.a",
      1e9, 1e9)).addPoint(SketchPoint("angle.b", 1e9 + 10, 1e9)).addPoint(SketchPoint("angle.c",
      1e9 + 1,
      1e9 + 5)).addEntity(SketchEntity.line("angle.horizontal",
      "angle.a",
      "angle.b")).addEntity(SketchEntity.line("angle.vertical",
      "angle.a",
      "angle.c")).addConstraint(SketchConstraint.fixed("angle.fixedA",
      "angle.a")).addConstraint(SketchConstraint.fixed("angle.fixedB",
      "angle.b")).addConstraint(SketchConstraint.distance("angle.length",
      "angle.a",
      "angle.c",
      5)).addConstraint(SketchConstraint.perpendicular("angle.perpendicular",
      "angle.horizontal",
      "angle.vertical"));
    final translatedAngleResult = translatedAngle.solve();
    near(translatedAngleResult.x("angle.c") - translatedAngleResult.x("angle.a"), 0);

    final mixed = ConstrainedSketch();
    for (p in [
      SketchPoint("m0", 0, 0),
      SketchPoint("m1", 2, 0),
      SketchPoint("m2", 0, 1),
      SketchPoint("m3", 2, 1),
      SketchPoint("m4", 0, 2),
      SketchPoint("mc1", 0, 4),
      SketchPoint("mc2", 2, 4),
      SketchPoint("ms0", -1, 2),
      SketchPoint("ms1", 1, 2)
    ]) {
      mixed.addPoint(p);
    }
    mixed.addEntity(SketchEntity.line("ml1",
      "m0", "m1")).addEntity(SketchEntity.line("ml2", "m2", "m3")).addEntity(SketchEntity.line("ml3",
      "m0",
      "m4")).addEntity(SketchEntity.circle("mcircle1",
      "mc1",
      1)).addEntity(SketchEntity.circle("mcircle2",
      "mc2",
      1)).addEntity(SketchEntity.circle("mcircle3",
      "mc1",
      1));
    ArcAngles.addWithJoins(mixed, "marc", {
      center: "mc1",
      radius: 1,
      startAngle: 0,
      endAngle: Math.PI,
      clockwise: false,
      construction: true
    });
    mixed.addConstraint(SketchConstraint.equal("equal.lines", "ml1",
      "ml2")).addConstraint(SketchConstraint.parallel("parallel",
      "ml1",
      "ml2")).addConstraint(SketchConstraint.perpendicular("perpendicular",
      "ml1",
      "ml3")).addConstraint(SketchConstraint.angle("angle",
      "ml1",
      "ml3",
      Math.PI / 2)).addConstraint(SketchConstraint.concentric("concentric",
      "mcircle1",
      "mcircle3")).addConstraint(SketchConstraint.pointOn("point.on",
      "m1",
      "ml1")).addConstraint(SketchConstraint.tangent("tangent.circles",
      "mcircle1",
      "mcircle2")).addConstraint(SketchConstraint.symmetric("symmetric",
      "ms0",
      "ms1",
      "ml3")).addConstraint(SketchConstraint.equal("equal.radii",
      "mcircle1",
      "marc"));
    check(mixed.solve().diagnostic.converged, "expanded constraint set");

    final open = ConstrainedSketch();
    open.addPoint(SketchPoint("o0", 0, 0)).addPoint(SketchPoint("o1", 1,
      0)).addEntity(SketchEntity.line("open.line",
      "o0",
      "o1"));
    failed = false;
    try SketchProfile.build(open,
      open.solve()) catch (error:ProfileError) failed = error.kind == "open" && error.entityIds.length > 0;
    check(failed, "open profiles identify entities");

    final profile = ConstrainedSketch();
    profile.addPoint(SketchPoint("q0", -10, -5)).addPoint(SketchPoint("q1", 10,
      -5)).addPoint(SketchPoint("q2",
      10,
      5)).addPoint(SketchPoint("q3",
      -10,
      5));
    profile.addEntity(SketchEntity.line("qb",
      "q0", "q1")).addEntity(SketchEntity.line("qr", "q1", "q2")).addEntity(SketchEntity.line("qt",
      "q2",
      "q3")).addEntity(SketchEntity.line("ql",
      "q3",
      "q0"));
    for (i in 0...4) {
      final id = "hc" + i;
      profile.addPoint(SketchPoint(id, i % 2 == 0 ? -6 : 6, i < 2 ? -2 : 2));
      profile.addEntity(SketchEntity.circle("hole" + i, id, 1));
      profile.addConstraint(SketchConstraint.fixed("fix" + i, id));
      profile.addConstraint(SketchConstraint.radius("holeRadius" + i, "hole" + i, 1));
    }
    for (i in 0...4) profile.addConstraint(SketchConstraint.fixed("corner" + i, "q" + i));
    final face = SketchProfile.build(profile, profile.solve());
    final solid = face.extrude(3);
    near(solid.shape.volume(), (200 - 4 * Math.PI) * 3);
    solid.close();
    face.close();

    final capsule = ConstrainedSketch();
    for (point in [
      SketchPoint("cap.left", -3, 0),
      SketchPoint("cap.right", 3, 0),
      SketchPoint("cap.bl", -3, -2),
      SketchPoint("cap.br", 3, -2),
      SketchPoint("cap.tl", -3, 2),
      SketchPoint("cap.tr", 3, 2),
      SketchPoint("cap.hole", 0, 0),
      SketchPoint("cap.island", 0, 0)
    ]) {
      capsule.addPoint(point);
    }
    capsule.addEntity(SketchEntity.line("cap.bottom", "cap.bl", "cap.br")) // Authored left-to-right so loop assembly must reverse this edge.
      .addEntity(SketchEntity.line("cap.top", "cap.tl", "cap.tr")).addEntity(SketchEntity.circle("cap.holeCircle",
      "cap.hole",
      1)).addEntity(SketchEntity.circle("cap.islandCircle",
      "cap.island",
      0.4));
    ArcAngles.addWithJoins(capsule, "cap.rightArc", {
      center: "cap.right",
      radius: 2,
      startAngle: -Math.PI / 2,
      endAngle: Math.PI / 2
    });
    ArcAngles.addWithJoins(capsule, "cap.leftArc", {
      center: "cap.left",
      radius: 2,
      startAngle: Math.PI / 2,
      endAngle: 3 * Math.PI / 2
    });
    final capsuleFace = SketchProfile.build(capsule, capsule.solve());
    near(capsuleFace.shape.area(), 24 + 4 * Math.PI - Math.PI + 0.16 * Math.PI);
    capsuleFace.close();

    final millimetreRectangle = fixedRectangle(20, 10);
    final millimetreFace = SketchProfile.build(millimetreRectangle, millimetreRectangle.solve());
    final centimetreRectangle = fixedRectangle(2, 1, "cm");
    final centimetreFace = SketchProfile.build(centimetreRectangle, centimetreRectangle.solve());
    near(millimetreFace.shape.area(), 200);
    near(centimetreFace.shape.area(), millimetreFace.shape.area());
    millimetreFace.close();
    centimetreFace.close();
    final millimetreCircle = ConstrainedSketch();
    millimetreCircle.addPoint(SketchPoint("mm.circle.center", 0, 0)).addEntity(SketchEntity.circle("mm.circle",
      "mm.circle.center",
      5));
    final centimetreCircle = ConstrainedSketch(null, "cm");
    centimetreCircle.addPoint(SketchPoint("cm.circle.center", 0, 0)).addEntity(SketchEntity.circle("cm.circle",
      "cm.circle.center",
      0.5));
    final millimetreCircleFace = SketchProfile.build(millimetreCircle, millimetreCircle.solve());
    final centimetreCircleFace = SketchProfile.build(centimetreCircle, centimetreCircle.solve());
    near(centimetreCircleFace.shape.area(), millimetreCircleFace.shape.area());
    millimetreCircleFace.close();
    centimetreCircleFace.close();
    var unsupportedUnits = false;
    try ConstrainedSketch(null, "yd") catch (_:Exception) unsupportedUnits = true;
    check(unsupportedUnits, "constrained sketches reject unsupported length units");

    final overlap = ConstrainedSketch();
    overlap.addPoint(SketchPoint("overlap.a",
      0, 0)).addPoint(SketchPoint("overlap.b", 1, 0)).addEntity(SketchEntity.circle("overlap.first",
      "overlap.a",
      2)).addEntity(SketchEntity.circle("overlap.second",
      "overlap.b",
      2));
    failed = false;
    try SketchProfile.build(overlap,
      overlap.solve()) catch (error:ProfileError) failed = error.kind == "overlapping" && error.entityIds.length == 2;
    check(failed, "overlapping curved boundaries identify entities");

    final centimetreModel = sketchInUnits(sketch, "cm");
    final unitDocument = Document();
    final unitFeature = unitDocument.add(ConstrainedSketchFeature(centimetreModel));
    final unitWidth = unitDocument.defineTypedParameter("width", 100, materia.cad.parametric.ParameterKind.Length,
      "mm");
    unitWidth.bind(unitFeature.dimension("width"));
    unitDocument.setOutput(unitFeature);
    unitDocument.recompute();
    near(unitFeature.dimension("width").value, 100);
    near(unitFeature.sketch().constraints()[5].value, 10);
    near(unitDocument.result().area(), 5000);
    unitWidth.set(120);
    unitDocument.recompute();
    near(unitFeature.dimension("width").value, 120);
    near(unitFeature.sketch().constraints()[5].value, 12);
    near(unitDocument.result().area(), 6000);
    final unitReload = DocumentCodec.decode(DocumentCodec.encode(unitDocument));
    final unitReloadFeature = cast(unitReload.featureAt(0), ConstrainedSketchFeature);
    near(unitReloadFeature.dimension("width").value, 120);
    check(unitReloadFeature.sketch().units == "cm", "authored sketch units persist");
    near(unitReloadFeature.sketch().constraints()[5].value, 12);
    near(unitReload.result().area(), 6000);
    unitReload.close();
    unitDocument.close();

    final document = Document();
    final feature = document.add(ConstrainedSketchFeature(sketch));
    final width = document.defineParameter("width", 10);
    width.bind(feature.dimension("width"));
    final extrude = document.add(ExtrudeFeature(feature, 0, 0, 2));
    document.setOutput(extrude);
    document.recompute();
    near(document.result().volume(), 100);
    for (nextWidth in [7.0, 14.0, 9.0]) {
      width.set(nextWidth);
      document.recompute();
      near(document.result().volume(), nextWidth * 5 * 2);
    }
    width.set(10);
    document.recompute();
    near(document.result().volume(), 100);
    width.set(12);
    document.recompute();
    near(document.result().volume(), 120);
    check(document.undo(), "constrained sketch undo");
    document.recompute();
    near(document.result().volume(), 100);
    final baseConstraintCount = feature.sketch().constraints().length;
    final detached = feature.sketch();
    detached.addConstraint(SketchConstraint.parallel("detached", "bottom", "top"));
    check(feature.sketch().constraints().length == baseConstraintCount, "feature sketch snapshots are detached");
    feature.addConstraint(SketchConstraint.parallel("edit.parallel", "bottom", "top"));
    document.recompute();
    check(feature.sketch().constraints().length == baseConstraintCount + 1, "constraint addition");
    check(document.undo(), "constraint addition undo");
    document.recompute();
    check(feature.sketch().constraints().length == baseConstraintCount, "constraint addition undone");
    check(document.redo(), "constraint addition redo");
    document.recompute();
    check(feature.sketch().constraints().length == baseConstraintCount + 1, "constraint addition redone");
    final editedReload = DocumentCodec.decode(DocumentCodec.encode(document));
    final editedFeature = cast(editedReload.featureAt(0), ConstrainedSketchFeature);
    check(editedFeature.sketch().constraints().length == baseConstraintCount + 1, "constraint addition reload");
    editedReload.close();
    feature.removeConstraint("edit.parallel");
    document.recompute();
    check(document.undo(), "constraint removal undo");
    document.recompute();
    check(feature.sketch().constraints().length == baseConstraintCount + 1, "constraint removal undone");
    check(document.redo(), "constraint removal redo");
    document.recompute();
    check(feature.sketch().constraints().length == baseConstraintCount, "constraint removal redone");
    failed = false;
    try feature.removePoint("p0") catch (_:Exception) failed = true;
    check(failed && feature.sketch().points().length == 4, "referenced point removal is rejected atomically");
    final widthIdentity = feature.dimension("width");
    width.set(12);
    document.recompute();
    failed = false;
    var widthRemovalError = "";
    try feature.removeConstraint("width") catch (error:Exception) {
      widthRemovalError = error.message;
      failed = widthRemovalError.contains("named parameter width");
    }
    check(failed
      && feature.sketch().constraints().length == baseConstraintCount && feature.dimension("width") == widthIdentity,
      "bound dimensional constraint removal explains its dependency; error=" + widthRemovalError);
    width.unbind(widthIdentity);
    feature.removeConstraint("width");
    document.recompute();
    failed = false;
    try widthIdentity.set(13) catch (_:Exception) failed = true;
    check(failed, "removed dimension parameters cannot be edited through stale handles");
    final removedDimensionReload = DocumentCodec.decode(DocumentCodec.encode(document), false, false);
    final removedDimensionFeature = cast(removedDimensionReload.featureAt(0), ConstrainedSketchFeature);
    final removedNamedWidth = removedDimensionReload.parameter("width");
    failed = false;
    try removedDimensionFeature.dimension("width") catch (_:Exception) failed = true;
    check(failed && removedNamedWidth.bindings().length == 0 && removedNamedWidth.value == 12,
      "removed dimensions and their bindings do not persist as stale parameters");
    removedDimensionReload.close();
    check(document.undo(), "dimensional constraint removal undo");
    check(feature.dimension("width") == widthIdentity && feature.dimension("width").value == 12,
      "dimensional constraint undo preserves identity and value");
    width.bind(feature.dimension("width"));
    check(document.undo(), "dimension value undo after constraint restore");
    check(feature.dimension("width") == widthIdentity && feature.dimension("width").value == 10,
      "parameter history retains restored identity");
    check(document.redo(), "dimension value redo after constraint restore");
    check(feature.dimension("width").value == 12, "parameter redo uses restored identity");
    feature.replaceConstraint(SketchConstraint.distance("width", "p0", "p1", 20));
    check(feature.dimension("width") == widthIdentity && feature.dimension("width").value == 20,
      "dimensional replacement preserves identity and applies its value");
    document.recompute();
    near(document.result().volume(), 200);
    check(document.undo(), "dimensional replacement undo");
    document.recompute();
    check(feature.dimension("width").value == 12, "dimensional replacement restores its value");
    final anchorBefore = feature.sketch().points()[0];
    feature.replacePoint(SketchPoint(anchorBefore.id, anchorBefore.x + 2, anchorBefore.y + 3));
    document.recompute();
    check(feature.sketch().points()[0].x == anchorBefore.x + 2,
      "authored point replacement moves a constrained profile");
    check(document.undo(), "authored point replacement undo");
    document.recompute();
    check(feature.sketch().points()[0].x == anchorBefore.x, "authored point replacement restores its prior position");
    check(document.redo(), "authored point replacement redo");
    document.recompute();
    check(feature.sketch().points()[0].x == anchorBefore.x + 2, "authored point replacement replays");
    feature.replacePoint(anchorBefore);
    document.recompute();
    width.set(10);
    document.recompute();
    final cancelAnchor = feature.sketch().points()[0];
    final cancelTransaction = document.beginTransaction();
    width.set(13);
    feature.replacePoint(SketchPoint(cancelAnchor.id, cancelAnchor.x + 4, cancelAnchor.y));
    cancelTransaction.cancel();
    check(width.value == 10 && feature.dimension("width").value == 10
      && feature.sketch().points()[0].x == cancelAnchor.x,
      "cancel restores parameter bindings after authored sketch changes");
    document.recompute();

    final loaded = DocumentCodec.decode(DocumentCodec.encode(document));
    near(loaded.result().volume(), 100);
    loaded.parameter("width").set(14);
    loaded.recompute();
    near(loaded.result().volume(), 140);
    loaded.close();
    document.close();

    final locked = ConstrainedSketch();
    for (point in [
      SketchPoint("l0", 0, 0),
      SketchPoint("l1", 10, 0),
      SketchPoint("l2", 10, 5),
      SketchPoint("l3", 0, 5)
    ]) {
      locked.addPoint(point);
    }
    locked.addEntity(SketchEntity.line("locked.bottom", "l0", "l1")).addEntity(SketchEntity.line("locked.right",
      "l1",
      "l2")).addEntity(SketchEntity.line("locked.top",
      "l2",
      "l3")).addEntity(SketchEntity.line("locked.left",
      "l3",
      "l0"));
    for (index in 0...4) locked.addConstraint(SketchConstraint.fixed("locked.fixed" + index, "l" + index));
    locked.addConstraint(SketchConstraint.distance("locked.width", "l0", "l1", 10));
    final failureDocument = Document();
    final lockedFeature = failureDocument.add(ConstrainedSketchFeature(locked));
    failureDocument.setOutput(lockedFeature);
    failureDocument.recompute();
    final committedShape = failureDocument.result();
    lockedFeature.dimension("locked.width").set(12);
    failed = false;
    try failureDocument.recompute() catch (_:Exception) failed = true;
    check(failed && failureDocument.result() == committedShape && lockedFeature.lastDiagnostic != null
      && lockedFeature.lastAttemptDiagnostic != null && lockedFeature.lastAttemptDiagnostic.status == "conflicting",
      "failed attempt diagnostics are separate from committed geometry");
    failureDocument.close();

    final stagedDocument = Document();
    final stagedSketch = stagedDocument.add(ConstrainedSketchFeature(sketch));
    final stagedExtrude = stagedDocument.add(ExtrudeFeature(stagedSketch, 0, 0, 2));
    stagedDocument.setOutput(stagedExtrude);
    stagedDocument.recompute();
    final committedSolution = stagedSketch.solvedSketch();
    final committedDiagnostic = stagedSketch.lastDiagnostic;
    final committedSolid = stagedDocument.result();
    stagedSketch.dimension("width").set(16);
    stagedExtrude.z.set(0);
    failed = false;
    try stagedDocument.recompute() catch (_:Exception) failed = true;
    check(failed && stagedDocument.result() == committedSolid
      && stagedSketch.solvedSketch() == committedSolution && stagedSketch.lastDiagnostic == committedDiagnostic,
      "downstream failure rolls back staged solver state with geometry");
    stagedExtrude.z.set(2);
    stagedDocument.recompute();
    check(stagedSketch.solvedSketch() != committedSolution, "successful recompute commits staged solver state");
    stagedDocument.close();

    final observerDocument = Document();
    final observerBox = observerDocument.add(BlockFeature.corner(10, 8, 2));
    observerDocument.setOutput(observerBox);
    observerDocument.recompute();
    observerBox.x.set(12);
    observerDocument.afterRecompute = failObserver;
    failed = false;
    try observerDocument.recompute() catch (_:Exception) failed = true;
    check(failed, "post-recompute observer failures are reported");
    near(observerDocument.result().volume(), 192);
    final publishedShape = observerBox.currentShape();
    check(publishedShape != null && !publishedShape.isClosed(),
      "observer failure leaves the newly published shape open");
    observerDocument.afterRecompute = null;
    observerDocument.close();

    final workplaneDocument = DocumentBuilder.build(builder -> {
      final planeWidth = builder.dimension("workplane.width", 20);
      final height = builder.dimension("workplane.height", 10);
      final amount = builder.dimension("workplane.amount", 5);
      final workplaneProfile = builder.rectangle(planeWidth, height, Plane.YZ());
      builder.output(builder.extrude(workplaneProfile, amount));
    });
    near(workplaneDocument.result().volume(), 1000);
    near(workplaneDocument.result().bounds().get_max().get_x(), 5);
    final restoredWorkplane = DocumentCodec.decode(DocumentCodec.encode(workplaneDocument));
    near(restoredWorkplane.result().volume(), 1000);
    restoredWorkplane.close();
    workplaneDocument.close();

    final directionalDocument = Document();
    final directionalProfile = directionalDocument.add(SketchFeature("rectangle", 20, 10));
    final arbitrary = directionalDocument.add(ExtrudeFeature.along(directionalProfile, 5, Vector(1, 0, 1)));
    directionalDocument.setOutput(arbitrary);
    directionalDocument.recompute();
    near(directionalDocument.result().volume(), 1000 / Math.sqrt(2));
    directionalDocument.close();

    final reversedDocument = Document();
    final reversedProfile = reversedDocument.add(SketchFeature("rectangle", 20, 10));
    final reversedExtrude = reversedDocument.add(ExtrudeFeature.along(reversedProfile, 5, Vector.Z(), true));
    reversedDocument.setOutput(reversedExtrude);
    reversedDocument.recompute();
    near(reversedDocument.result().bounds().get_min().get_z(), -5);
    near(reversedDocument.result().bounds().get_max().get_z(), 0);
    reversedDocument.close();

    final symmetricDocument = Document();
    final symmetricProfile = symmetricDocument.add(SketchFeature("rectangle", 20, 10));
    final symmetricExtrude = symmetricDocument.add(ExtrudeFeature.along(symmetricProfile, 5, Vector.Z(), false, true));
    symmetricDocument.setOutput(symmetricExtrude);
    symmetricDocument.recompute();
    near(symmetricDocument.result().bounds().get_min().get_z(), -2.5);
    near(symmetricDocument.result().bounds().get_max().get_z(), 2.5);
    symmetricDocument.close();

    final attachedModel = ConstrainedSketch();
    attachedModel.addPoint(SketchPoint("attached.center", 0, 0)).addEntity(SketchEntity.circle("attached.circle",
      "attached.center",
      2)).addConstraint(SketchConstraint.fixed("attached.fixed",
      "attached.center")).addConstraint(SketchConstraint.radius("attached.radius",
      "attached.circle",
      2));
    final topSelection = SelectionRecipe("face", "plane", Vector.Z(), "max", Vector.Z(), 1);
    final attachedDocument = Document();
    final attachedBox = attachedDocument.add(BlockFeature.corner(20, 30, 10));
    final attachedFeature = attachedDocument.add(ConstrainedSketchFeature(attachedModel, {
      support: attachedBox,
      selection: topSelection,
      xDirection: Vector.X(),
      offset: 2
    }));
    final flippedFeature = attachedDocument.add(ConstrainedSketchFeature(attachedModel, {
      support: attachedBox,
      selection: topSelection,
      xDirection: Vector.X(),
      offset: 2,
      flipped: true
    }));
    attachedDocument.setOutput(attachedFeature);
    attachedDocument.recompute();
    near(attachedDocument.result().center().get_z(), 12);
    near(shapeOf(flippedFeature).center().get_z(), 8);
    attachedBox.z.set(15);
    attachedBox.x.set(24);
    attachedDocument.recompute();
    near(attachedDocument.result().center().get_x(), 12);
    near(attachedDocument.result().center().get_z(), 17);
    near(shapeOf(flippedFeature).center().get_z(), 13);
    final restoredAttached = DocumentCodec.decode(DocumentCodec.encode(attachedDocument));
    near(restoredAttached.result().center().get_z(), 17);
    restoredAttached.close();
    attachedDocument.close();

    final ambiguousDocument = Document();
    final ambiguousBox = ambiguousDocument.add(BlockFeature.corner(20, 30, 10));
    final ambiguousFaces = SelectionRecipe("face", "plane", Vector.Z(), "all", Vector.Z(), 1);
    final ambiguousAttached = ambiguousDocument.add(ConstrainedSketchFeature(attachedModel, {
      support: ambiguousBox,
      selection: ambiguousFaces,
      xDirection: Vector.X()
    }));
    ambiguousDocument.setOutput(ambiguousAttached);
    failed = false;
    try ambiguousDocument.recompute() catch (_:Exception) failed = true;
    check(failed, "ambiguous attached face selection is rejected");
    ambiguousDocument.close();

    final pocketDocument = Document();
    final pocketBox = pocketDocument.add(BlockFeature.corner(20, 30, 10));
    final pocketProfile = pocketDocument.add(ConstrainedSketchFeature(fixedRectangle(8, 6), {
      support: pocketBox,
      selection: topSelection,
      xDirection: Vector.X()
    }));
    final blindPocket = pocketDocument.add(PocketFeature.blind(pocketBox, pocketProfile, 3));
    final pocketDepth = pocketDocument.defineParameter("pocket.depth", 3);
    pocketDepth.bind(blindPocket.depth);
    pocketDocument.setOutput(blindPocket);
    pocketDocument.recompute();
    near(pocketDocument.result().volume(), 20 * 30 * 10 - 8 * 6 * 3);
    pocketDepth.set(4);
    pocketDocument.recompute();
    near(pocketDocument.result().volume(), 20 * 30 * 10 - 8 * 6 * 4);
    check(pocketDocument.undo(), "pocket depth undo");
    pocketDocument.recompute();
    near(pocketDocument.result().volume(), 20 * 30 * 10 - 8 * 6 * 3);
    check(pocketDocument.redo(), "pocket depth redo");
    pocketDocument.recompute();
    near(pocketDocument.result().volume(), 20 * 30 * 10 - 8 * 6 * 4);
    pocketBox.z.set(15);
    pocketDocument.recompute();
    near(pocketDocument.result().volume(), 20 * 30 * 15 - 8 * 6 * 4);
    near(shapeOf(pocketProfile).center().get_z(), 15);
    final restoredPocket = DocumentCodec.decode(DocumentCodec.encode(pocketDocument));
    near(restoredPocket.result().volume(), pocketDocument.result().volume());
    check(restoredPocket.parameter("pocket.depth").value == 4, "pocket named depth reload");
    restoredPocket.close();
    pocketDocument.close();

    final throughDocument = Document();
    final throughBox = throughDocument.add(BlockFeature.corner(20, 30, 10));
    final throughProfile = throughDocument.add(ConstrainedSketchFeature(fixedRectangle(8, 6), {
      support: throughBox,
      selection: topSelection,
      xDirection: Vector.X()
    }));
    final throughPocket = throughDocument.add(PocketFeature.throughAll(throughBox, throughProfile));
    throughDocument.setOutput(throughPocket);
    throughDocument.recompute();
    near(throughDocument.result().volume(), (20 * 30 - 8 * 6) * 10);
    throughBox.z.set(15);
    throughDocument.recompute();
    near(throughDocument.result().volume(), (20 * 30 - 8 * 6) * 15);
    final restoredThrough = DocumentCodec.decode(DocumentCodec.encode(throughDocument));
    near(restoredThrough.result().volume(), throughDocument.result().volume());
    restoredThrough.close();
    throughDocument.close();

    final enclosure = AttachedPocketEnclosure();
    final enclosureVolume = shapeOf(enclosure.finish).volume();
    check(enclosureVolume > 0, "attached pocket enclosure initial solid");
    enclosure.resize(70, 50, 35);
    check(shapeOf(enclosure.finish).volume() > enclosureVolume, "attached pockets survive enclosure resize");
    near(shapeOf(enclosure.topProfile).center().get_z(), 35);
    near(shapeOf(enclosure.sideProfile).bounds().get_min().get_x(), 70);
    near(shapeOf(enclosure.sideProfile).bounds().get_max().get_x(), 70);
    final restoredEnclosure = DocumentCodec.decode(DocumentCodec.encode(enclosure.document));
    near(restoredEnclosure.result().volume(), shapeOf(enclosure.finish).volume());
    restoredEnclosure.close();
    enclosure.close();

    final selectionFailureDocument = Document();
    final selectionBase = selectionFailureDocument.add(BlockFeature.corner(20, 30, 10));
    final selectionCutter = selectionFailureDocument.add(BlockFeature.corner(2, 30, 20));
    final movingCutter = selectionFailureDocument.add(PlaceFeature.offset(selectionCutter, 30, 0, 0));
    final changingSupport = selectionFailureDocument.add(BooleanFeature(selectionBase,
      movingCutter,
      BooleanOperation.Cut));
    final failureProfile = selectionFailureDocument.add(ConstrainedSketchFeature(fixedRectangle(4, 4), {
      support: changingSupport,
      selection: topSelection,
      xDirection: Vector.X()
    }));
    final failurePocket = selectionFailureDocument.add(PocketFeature.blind(changingSupport, failureProfile, 2));
    selectionFailureDocument.setOutput(failurePocket);
    selectionFailureDocument.recompute();
    final committedPocket = selectionFailureDocument.result();
    movingCutter.x.set(9);
    failed = false;
    try selectionFailureDocument.recompute() catch (_:Exception) failed = true;
    check(failed && selectionFailureDocument.result() == committedPocket,
      "failed attached face selection preserves committed pocket geometry");
    selectionFailureDocument.close();

    final plate = ConstrainedMountingPlate();
    final oldVolume = shapeOf(plate.finish).volume();
    plate.resize(100, 60, 12, 4);
    check(shapeOf(plate.finish).volume() > oldVolume, "mounting plate recompute");
    check(plate.document.undo(), "mounting plate undo");
    plate.document.recompute();
    near(shapeOf(plate.finish).volume(), oldVolume);
    check(plate.document.redo(), "mounting plate redo");
    plate.document.recompute();
    final saved = DocumentCodec.decode(DocumentCodec.encode(plate.document));
    near(saved.result().volume(), shapeOf(plate.finish).volume());
    saved.close();
    final previous = plate.finish.currentShape();
    failed = false;
    try plate.resize(20, 20, 9, 3) catch (_:Exception) failed = true;
    check(failed && previous == plate.finish.currentShape(), "contradictory plate edit preserves solid");
    plate.close();

    final bracket = ConstrainedSlottedBracket();
    final bracketVolume = shapeOf(bracket.finish).volume();
    check(bracketVolume > 0, "slotted bracket initial solid");
    for (dimensions in [[90.0, 55.0, 3.5, 7.0, 2.0], [100.0, 60.0, 4.0, 8.0, 2.5], [85.0, 48.0, 2.5, 5.0, 1.5]]) {
      bracket.resize(dimensions[0], dimensions[1], dimensions[2], dimensions[3], dimensions[4]);
      check(shapeOf(bracket.finish).volume() > 0, "slotted bracket dimension set");
    }
    check(bracket.document.undo(), "slotted bracket undo");
    bracket.document.recompute();
    check(shapeOf(bracket.finish).volume() > 0, "slotted bracket undo recompute");
    bracket.close();
  }
}
