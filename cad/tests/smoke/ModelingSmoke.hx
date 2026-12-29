import CadKit;
import materia.cad.Edge;
import materia.cad.Shape;
import materia.cad.modeling.Axis;
import materia.cad.modeling.BuildLine;
import materia.cad.modeling.BuildPart;
import materia.cad.modeling.BuildSketch;
import materia.cad.modeling.Curve;
import materia.cad.modeling.Location;
import materia.cad.modeling.Locations;
import materia.cad.modeling.Part;
import materia.cad.modeling.Plane;
import materia.cad.modeling.Polygon;
import materia.cad.modeling.Scope;
import materia.cad.modeling.Selection;
import materia.cad.modeling.Sketch;
import materia.cad.modeling.Vector;
import materia.cad.parametric.Document;
import materia.cad.parametric.DocumentCodec;
import materia.cad.parametric.Feature;
import materia.cad.parametric.features.ExtrudeFeature;
import materia.cad.parametric.features.ImportedShapeFeature;
import materia.cad.parametric.features.SketchFeature;

class ModelingSmoke {
  static function check(value:Bool, message:String):Void {
    if (!value) throw message;
  }

  static function near(a:Float, b:Float):Void {
    check(Math.abs(a - b) < 0.00001, "measurement mismatch: " + a + " / " + b);
  }

  static function shapeOf(feature:Feature):Shape {
    final shape = feature.currentShape();
    if (shape == null) throw "expected feature shape";
    return shape;
  }

  /** A closed handle refuses to be measured. */
  static function isReleased(edge:Edge):Bool {
    try edge.length() catch (_:Exception) return true;
    return false;
  }

  /** An edge search hands over only the edge it returns: rejected ones are closed, also when the predicate throws. */
  static function edgeSearchReleasesRejectedEdges():Void {
    final box = Shape.box(1, 2, 3);
    defer box.close();
    final seen:Array<Edge> = [];
    final found = box.edges().first(edge -> {
      seen.push(edge);
      return seen.length == 3;
    });
    if (found == null) throw "the third edge matches";
    check(seen.length == 3 && isReleased(seen[0]) && isReleased(seen[1]), "rejected edges are closed");
    check(!isReleased(found), "the found edge stays open for its caller");
    found.close();
    var last:Null<Edge> = null;
    var failed = false;
    try box.edges().first(edge -> {
      last = edge;
      throw "predicate failure";
    }) catch (_:Exception) failed = true;
    check(failed && last != null, "a predicate's failure reaches the caller");
    if (last != null) check(isReleased(last), "the edge a predicate failed on is closed");
  }

  public static function run():Void {
    edgeSearchReleasesRejectedEdges();
    final span = Part.cylinderSpan(2, 1, 5);
    near(span.volume(), 16 * Math.PI);
    near(span.shape.bounds().get_min().get_z(), 1);
    span.close();
    final alongY = Part.cylinderAlongY(1, 2, 5);
    near(alongY.volume(), 3 * Math.PI);
    alongY.close();
    final along = Part.cylinderAlong(1, Vector(1, 2, 3), Vector.X(), 4);
    near(along.volume(), 4 * Math.PI);
    along.close();
    final revolved = Part.revolve([{r: 1, z: 0}, {r: 2, z: 0}, {r: 2, z: 3}, {r: 1, z: 3}]);
    near(revolved.volume(), 9 * Math.PI);
    revolved.close();
    final hexagon = Polygon.regular(6, 10);
    near(hexagon[0].x, 5);
    final prism = Part.prism(hexagon, 0, 2);
    check(prism.solidCount() == 1, "polygon prism solid count");
    prism.close();
    final borrowedBase = Part.box(10, 10, 2);
    final borrowedTool = Part.cylinderSpan(1, 0, 2);
    final borrowedFuse = Part.fuseAll([borrowedBase, borrowedTool]);
    check(!borrowedBase.shape.isClosed() && !borrowedTool.shape.isClosed(), "fuseAll borrows inputs");
    borrowedFuse.close();
    final borrowedCut = borrowedBase.subtractAll([borrowedTool]);
    near(borrowedCut.volume(), 200 - 2 * Math.PI);
    check(!borrowedBase.shape.isClosed() && !borrowedTool.shape.isClosed(), "subtractAll borrows inputs");
    borrowedCut.close();
    borrowedTool.close();
    borrowedBase.close();
    // Parts fuse to the same solid however many there are and however they are grouped: N bars of 2 x 1 x 1, each overlapping
    // the next, make one bar of length N + 1, and a bar apart from them makes a second solid.
    for (count in 1...9) {
      final bars = [for (index in 0...count) Part.box(2, 1, 1, Min, Min, Min).translated(Vector(index, 0, 0))];
      final fused = Part.fuseAll(bars);
      near(fused.volume(), count + 1);
      check(fused.solidCount() == 1, "fuseAll of " + count + " overlapping bars is one solid");
      fused.close();
      bars.push(Part.box(2, 1, 1, Min, Min, Min).translated(Vector(count + 10, 0, 0)));
      final apart = Part.fuseAll(bars);
      near(apart.volume(), count + 3);
      check(apart.solidCount() == 2, "fuseAll of " + count + " bars and one apart is two solids");
      apart.close();
      for (bar in bars) bar.close();
    }
    final plane = Plane(Vector(3, 4, 5), Vector.X(), Vector.Y().scale(-1));
    final v = Vector(1, 2, 3);
    final local = plane.toLocal(plane.toWorld(v));
    near(local.x, 1);
    near(local.y, 2);
    near(local.z, 3);
    final location = Location.translation(Vector(4, 5, 6)).compose(Location.rotation(Axis.Z(), Math.PI / 2));
    final roundtrip = location.inverse().plane.toWorld(location.plane.toWorld(v));
    near(roundtrip.x, 1);
    near(roundtrip.y, 2);
    near(roundtrip.z, 3);
    final sketch = BuildSketch.build(b -> {
      b.rectangle(80, 50);
      b.circles(3, Locations.grid(2, 2, 60, 30), Subtract);
    });
    near(sketch.shape.area(), 4000 - 36 * Math.PI);
    final plate = sketch.extrude(6);
    near(plate.volume(), (4000 - 36 * Math.PI) * 6);
    final properties = plate.massProperties();
    near(properties.volume, plate.volume());
    near(properties.surfaceArea, plate.shape.area());
    near(properties.centerOfMass.x, 0);
    near(properties.centerOfMass.y, 0);
    near(properties.centerOfMass.z, 3);
    near(properties.mass(2), properties.volume * 2);
    final inertiaBox = Part.box(10, 20, 30);
    final tensor = inertiaBox.massProperties().inertia;
    near(tensor.xx, 650000);
    near(tensor.yy, 500000);
    near(tensor.zz, 250000);
    near(tensor.xy, 0);
    near(inertiaBox.massProperties().inertiaAtDensity(2).xx, 1300000);
    final turned = tensor.rotated(0, 0, Math.sin(Math.PI / 8), Math.cos(Math.PI / 8));
    near(turned.xx, 575000);
    near(turned.xy, 75000);
    final rotatedShape = Shape.fromOwnedHandle(CadKit.shapeRotateChecked(inertiaBox.shape.borrowHandle(),
      materia.cad.Geometry.vec3(0, 0, 1),
      Math.PI / 4));
    near(rotatedShape.massProperties().inertia.xx, turned.xx);
    near(rotatedShape.massProperties().inertia.xy, turned.xy);
    rotatedShape.close();
    inertiaBox.close();
    var invalidDensity = false;
    try properties.mass(-1) catch (_:Exception) invalidDensity = true;
    check(invalidDensity, "density must be finite and nonnegative");
    var nonSolidProperties = false;
    try sketch.shape.massProperties() catch (_:Exception) nonSolidProperties = true;
    check(nonSolidProperties, "mass properties reject shapes without positive volume");
    check(plate.valid() && plate.solidCount() == 1, "plate topology");
    final selected = plate.edges().parallel(Axis.Z()).filter(s -> {
      return Math.abs(Selection.center(s).x) > 39;
    });
    check(selected.count() == 4, "four corner edges");
    final rounded = plate.fillet(selected, 2);
    selected.close();
    check(rounded.valid() && rounded.volume() < plate.volume(), "rounded plate");
    final path = "/tmp/cadkit-modeling-haxe.step";
    rounded.exportStep(path);
    final imported = Shape.importStep(path);
    near(imported.volume(), rounded.volume());
    imported.close();
    final stepText = std.fs.Files.readText(path).unwrap();
    final importedText = Shape.importStepText(stepText);
    near(importedText.volume(), rounded.volume());
    importedText.close();
    final importedDocument = Document();
    final importedFeature = importedDocument.add(ImportedShapeFeature(stepText));
    importedDocument.setOutput(importedFeature);
    importedDocument.recompute();
    final reopenedImport = DocumentCodec.decode(DocumentCodec.encode(importedDocument));
    near(reopenedImport.result().volume(), rounded.volume());
    reopenedImport.close();
    importedDocument.close();
    std.fs.Files.delete(path).unwrap();
    final generated = plate.generated(CadKit.ShapeKind.Face);
    check(generated.count() > 0, "extrusion history");
    generated.close();
    final top = plate.faces().parallel(Axis.Z()).extreme(Axis.Z());
    final topShape = top.unique();
    near(topShape.center().get_z(), 6);
    topShape.close();
    final topEdges = top.children(CadKit.ShapeKind.Edge);
    check(topEdges.count() == 8, "nested edges");
    topEdges.close();
    top.close();
    final faces = plate.faces();
    final groups = faces.groupBy(s -> {
      return Selection.center(s).z;
    });
    check(groups.length == 3, "face groups");
    for (group in groups) group.close();
    faces.close();
    final placed = sketch.placed(plane.location());
    final sideways = placed.extrude(2);
    check(sideways.valid(), "workplane extrusion");
    sideways.close();
    placed.close();
    final slot = Sketch.slot(20, 4);
    near(slot.shape.area(), 64 + 4 * Math.PI);
    slot.close();
    final outline = BuildLine.build(b -> {
      b.line(Vector(0, 0), Vector(10, 0));
      b.arc(Vector(10, 0), Vector(15, 5), Vector(10, 10));
      b.line(Vector(10, 10), Vector(0, 10));
      b.line(Vector(0, 10), Vector(0, 0));
    });
    final profile = Sketch.face(outline);
    check(profile.valid(), "line builder profile");
    profile.close();
    outline.close();
    final spline = Curve.spline([Vector(), Vector(1, 1), Vector(2, 0)]);
    check(spline.valid(), "spline");
    spline.close();
    final c0 = Curve.circle(2);
    final c1 = Curve.circle(2, Plane.XY().offset(5));
    final loft = Part.loft([c0, c1]);
    near(loft.volume(), 20 * Math.PI);
    loft.close();
    final offset = c0.offset(1);
    check(offset.valid(), "offset");
    offset.close();
    final disk = Sketch.circle(2);
    final spine = Curve.polyline([Vector(), Vector(0, 0, 5)]);
    final swept = disk.sweep(spine);
    near(swept.volume(), 20 * Math.PI);
    final projection = c1.project(disk, Vector(0, 0, -1));
    check(projection.valid(), "projection");
    projection.close();
    swept.close();
    spine.close();
    disk.close();
    c1.close();
    c0.close();
    final box = Part.box(10, 10, 10);
    final lid = box.faces().parallel(Axis.Z()).extreme(Axis.Z());
    final shell = box.shell(lid, -1);
    near(shell.volume(), 424);
    shell.close();
    lid.close();
    box.close();
    final result = MountingPlate.build();
    near(result.volume(), rounded.volume());
    result.close();
    final scoped = Scope.run((s:Scope) -> {
      final base = s.own(Part.box(10, 10, 2));
      final tool = s.own(Part.cylinder(1, 2));
      return s.own(base.subtract(tool));
    });
    near(scoped.volume(), 200 - 2 * Math.PI);
    scoped.close();
    var temp:Null<Part> = null;
    var failed = false;
    try {
      Scope.run((s:Scope) -> {
        temp = s.own(Part.box(1, 1, 1));
        if (temp != null) throw "deliberate scope failure";
        return temp;
      });
    } catch (_:Exception) {
      failed = true;
    }
    check(failed && temp != null && temp.shape.isClosed(), "scope failure cleanup");
    final empty = BuildPart.build(b -> {});
    check(empty.isEmpty() && empty.solidCount() == 0, "empty part");
    empty.close();
    final pattern = BuildPart.build(b -> {
      final seed = Part.cylinder(1, 2);
      try {
        b.pattern(seed, Locations.polar(4, 10));
        seed.close();
      } catch (error:Exception) {
        seed.close();
        throw error;
      }
    });
    check(pattern.solidCount() == 4, "multiple solids");
    pattern.close();
    final wrongShape = sketch.shape.cloneShape();
    var typeFailed = false;
    try {
      final wrong = Part(wrongShape);
      wrong.close();
    } catch (_:Exception) {
      typeFailed = true;
    }
    check(typeFailed && wrongShape.isClosed(), "invalid typed model cleanup");
    final tied = plate.faces().parallel(Axis.Z());
    var ambiguous = false;
    try {
      final wrong = tied.unique();
      wrong.close();
    } catch (_:Exception) {
      ambiguous = true;
    }
    check(ambiguous && tied.count() == 2, "selection preserves ambiguous matches");
    tied.close();
    final borrowed = Part.box(2, 2, 2);
    var builderFailed = false;
    try {
      BuildPart.build(b -> {
        b.add(borrowed);
        final selection = b.edges();
        try {
          b.fillet(selection, -1);
          selection.close();
        } catch (error:Exception) {
          selection.close();
          throw error;
        }
      });
    } catch (_:Exception) {
      builderFailed = true;
    }
    check(builderFailed && !borrowed.shape.isClosed(), "failed builder preserves borrowed input");
    near(borrowed.volume(), 8);
    borrowed.close();
    rounded.close();
    plate.close();
    sketch.close();
    final document = Document();
    final feature = document.add(SketchFeature("rectangle", 10, 20, Plane.XY().offset(3)));
    final extrusion = document.add(ExtrudeFeature(feature, 0, 0, 4));
    document.recompute();
    near(shapeOf(extrusion).volume(), 800);
    final transaction = document.beginTransaction();
    feature.width.set(15);
    transaction.commit();
    document.recompute();
    near(shapeOf(extrusion).volume(), 1200);
    check(document.undo(), "profile undo");
    document.recompute();
    near(shapeOf(extrusion).volume(), 800);
    check(document.redo(), "profile redo");
    document.recompute();
    near(shapeOf(extrusion).volume(), 1200);
    final loaded = DocumentCodec.decode(DocumentCodec.encode(document));
    near(shapeOf(loaded.featureAt(1)).volume(), 1200);
    near(shapeOf(loaded.featureAt(1)).bounds().get_min().get_z(), 3);
    loaded.close();
    document.close();
  }
}
