import CadKit;
import materia.cad.Shape;
import materia.cad.modeling.Vector;
import materia.cad.parametric.Document;
import materia.cad.parametric.DocumentCodec;
import materia.cad.parametric.Feature;
import materia.cad.parametric.features.BlockFeature;
import materia.cad.parametric.features.BooleanFeature;
import materia.cad.parametric.features.BooleanOperation;
import materia.cad.parametric.features.CylinderAlongFeature;
import materia.cad.parametric.features.FilletFeature;
import materia.cad.parametric.features.LinearPatternFeature;
import materia.cad.parametric.features.MirrorFeature;
import materia.cad.parametric.features.PlaceFeature;
import materia.cad.parametric.features.PolarPatternFeature;
import materia.cad.parametric.features.RotationFeature;
import materia.cad.parametric.features.SketchFeature;

class PatternSmoke {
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

  public static function run():Void {
    final document = Document();
    final target = document.add(BlockFeature.corner(30, 10, 5));
    final tool = document.add(CylinderAlongFeature.upZ(1, 5));
    final positionedTool = document.add(PlaceFeature.offset(tool, 15, 5, 0));
    final holes = document.add(LinearPatternFeature(positionedTool, 3, 8, Vector.X()));
    final count = document.defineParameter("holes.count", 3);
    final spacing = document.defineParameter("holes.spacing", 8);
    count.bind(holes.count);
    spacing.bind(holes.spacing);
    final cut = document.add(BooleanFeature(target, holes, BooleanOperation.Cut));
    document.setOutput(cut);
    document.recompute();
    near(document.result().volume(), 30 * 10 * 5 - 3 * Math.PI * 5);

    count.set(5);
    spacing.set(5);
    document.recompute();
    near(document.result().volume(), 30 * 10 * 5 - 5 * Math.PI * 5);
    check(document.undo(), "linear spacing undo");
    check(document.undo(), "linear count undo");
    document.recompute();
    near(document.result().volume(), 30 * 10 * 5 - 3 * Math.PI * 5);
    check(document.redo(), "linear count redo");
    check(document.redo(), "linear spacing redo");
    document.recompute();
    near(document.result().volume(), 30 * 10 * 5 - 5 * Math.PI * 5);

    final committedLinearCut = document.result();
    var failed = false;
    try count.set(3.5) catch (_:Exception) failed = true;
    check(failed && count.value == 5 && document.result() == committedLinearCut,
      "linear count rejects non-integers atomically");
    final restored = DocumentCodec.decode(DocumentCodec.encode(document));
    near(restored.result().volume(), document.result().volume());
    restored.parameter("holes.count").set(3);
    restored.recompute();
    near(restored.result().volume(), 30 * 10 * 5 - 3 * Math.PI * 5);
    restored.close();
    document.close();

    final additionDocument = Document();
    final additionTarget = additionDocument.add(BlockFeature.corner(30, 10, 5));
    final boss = additionDocument.add(BlockFeature.corner(1, 1, 1));
    final positionedBoss = additionDocument.add(PlaceFeature.offset(boss, 15, 5, 5));
    final bosses = additionDocument.add(LinearPatternFeature(positionedBoss, 3, 5, Vector.X()));
    final added = additionDocument.add(BooleanFeature(additionTarget, bosses, BooleanOperation.Fuse));
    additionDocument.setOutput(added);
    additionDocument.recompute();
    near(additionDocument.result().volume(), 30 * 10 * 5 + 3);
    additionDocument.close();

    final twoAxisDocument = Document();
    final seed = twoAxisDocument.add(BlockFeature.corner(1, 1, 1));
    final array = twoAxisDocument.add(LinearPatternFeature(seed, 3, 4, Vector(1, 1, 0), 2, 6, Vector.Z()));
    twoAxisDocument.setOutput(array);
    twoAxisDocument.recompute();
    near(twoAxisDocument.result().volume(), 6);
    check(shapeOf(array).subshapeCount(CadKit.ShapeKind.Solid) == 6, "two-axis linear pattern instance count");
    twoAxisDocument.close();

    final polarDocument = Document();
    final flange = polarDocument.add(CylinderAlongFeature.upZ(30, 6));
    final boltHole = polarDocument.add(CylinderAlongFeature.upZ(2, 6));
    final boltHoles = polarDocument.add(PolarPatternFeature(boltHole,
      6,
      20,
      2 * Math.PI,
      {origin: Vector(), direction: Vector.Z(), radialDirection: Vector.X()}));
    final boltCount = polarDocument.defineParameter("bolts.count", 6);
    final boltRadius = polarDocument.defineParameter("bolts.circle-radius", 20);
    final boltSpan = polarDocument.defineParameter("bolts.angular-span", 2 * Math.PI);
    boltCount.bind(boltHoles.count);
    boltRadius.bind(boltHoles.radius);
    boltSpan.bind(boltHoles.angularSpan);
    final drilledFlange = polarDocument.add(BooleanFeature(flange, boltHoles, BooleanOperation.Cut));
    polarDocument.setOutput(drilledFlange);
    polarDocument.recompute();
    near(polarDocument.result().volume(), Math.PI * 30 * 30 * 6 - 6 * Math.PI * 2 * 2 * 6);
    check(shapeOf(boltHoles).subshapeCount(CadKit.ShapeKind.Solid) == 6,
      "full polar pattern does not duplicate its endpoint");
    boltCount.set(8);
    polarDocument.recompute();
    near(polarDocument.result().volume(), Math.PI * 30 * 30 * 6 - 8 * Math.PI * 2 * 2 * 6);
    check(polarDocument.undo(), "polar count undo");
    polarDocument.recompute();
    near(polarDocument.result().volume(), Math.PI * 30 * 30 * 6 - 6 * Math.PI * 2 * 2 * 6);
    check(polarDocument.redo(), "polar count redo");
    polarDocument.recompute();
    final restoredPolar = DocumentCodec.decode(DocumentCodec.encode(polarDocument));
    near(restoredPolar.result().volume(), polarDocument.result().volume());
    check(restoredPolar.parameter("bolts.count").value == 8, "polar count reload");
    restoredPolar.close();
    polarDocument.close();

    final orientationDocument = Document();
    final orientationSeed = orientationDocument.add(BlockFeature.corner(2, 1, 1));
    final fixedOrientation = orientationDocument.add(PolarPatternFeature(orientationSeed,
      2,
      10,
      Math.PI / 2,
      {origin: Vector(), direction: Vector.Z(), radialDirection: Vector.X(), orientInstances: false}));
    final rotatingOrientation = orientationDocument.add(PolarPatternFeature(orientationSeed,
      2,
      10,
      Math.PI / 2,
      {origin: Vector(), direction: Vector.Z(), radialDirection: Vector.X(), orientInstances: true}));
    orientationDocument.setOutput(rotatingOrientation);
    orientationDocument.recompute();
    near(shapeOf(fixedOrientation).bounds().get_max().get_y(), 11);
    near(shapeOf(rotatingOrientation).bounds().get_max().get_y(), 12);
    orientationDocument.close();

    final flangeExample = ParametricFlange();
    near(shapeOf(flangeExample.finish).volume(), Math.PI * 30 * 30 * 6 - 6 * Math.PI * 2 * 2 * 6);
    flangeExample.resize(36, 8, 25);
    near(shapeOf(flangeExample.finish).volume(), Math.PI * 36 * 36 * 6 - 8 * Math.PI * 2 * 2 * 6);
    final restoredFlange = DocumentCodec.decode(DocumentCodec.encode(flangeExample.document));
    near(restoredFlange.result().volume(), shapeOf(flangeExample.finish).volume());
    restoredFlange.close();
    flangeExample.close();

    final ventilationExample = VentilatedEnclosure();
    near(shapeOf(ventilationExample.finish).volume(), 60 * 40 * 5 - 5 * 4 * 20 * 5);
    ventilationExample.resize(80, 7, 10);
    near(shapeOf(ventilationExample.finish).volume(), 80 * 40 * 5 - 7 * 4 * 20 * 5);
    near(shapeOf(ventilationExample.slot).center().get_x(), 40);
    final restoredVentilation = DocumentCodec.decode(DocumentCodec.encode(ventilationExample.document));
    near(restoredVentilation.result().volume(), shapeOf(ventilationExample.finish).volume());
    restoredVentilation.close();
    final committedVentilation = ventilationExample.finish.currentShape();
    var failedResize = false;
    try ventilationExample.resize(30, 7, 10) catch (_:Exception) failedResize = true;
    check(failedResize && ventilationExample.finish.currentShape() == committedVentilation,
      "failed patterned enclosure edit preserves committed geometry");
    ventilationExample.close();

    final rotationDocument = Document();
    final rotationSource = rotationDocument.add(BlockFeature.corner(2, 1, 1));
    final rotation = rotationDocument.add(RotationFeature(rotationSource,
      Vector(1, 0, 0),
      Vector.Z(),
      Math.PI / 2));
    final rotationAngle = rotationDocument.defineParameter("rotation.angle", Math.PI / 2);
    rotationAngle.bind(rotation.angle);
    rotationDocument.setOutput(rotation);
    rotationDocument.recompute();
    near(rotationDocument.result().bounds().get_min().get_x(), 0);
    near(rotationDocument.result().bounds().get_max().get_x(), 1);
    near(rotationDocument.result().bounds().get_min().get_y(), -1);
    near(rotationDocument.result().bounds().get_max().get_y(), 1);
    check(rotation.provenance != null, "rotation retains operation history");
    rotationAngle.set(Math.PI);
    rotationDocument.recompute();
    near(rotationDocument.result().bounds().get_min().get_x(), 0);
    near(rotationDocument.result().bounds().get_max().get_x(), 2);
    check(rotationDocument.undo(), "rotation angle undo");
    rotationDocument.recompute();
    near(rotationDocument.result().bounds().get_max().get_y(), 1);
    final restoredRotation = DocumentCodec.decode(DocumentCodec.encode(rotationDocument));
    near(restoredRotation.result().bounds().get_max().get_y(), 1);
    restoredRotation.close();
    rotationDocument.close();

    final mirrorDocument = Document();
    final mirrorSource = mirrorDocument.add(BlockFeature.corner(10, 5, 3));
    final reflected = mirrorDocument.add(MirrorFeature(mirrorSource, Vector(), Vector.X(), "copy"));
    final retained = mirrorDocument.add(MirrorFeature(mirrorSource, Vector(), Vector.X(), "both"));
    final fusedMirror = mirrorDocument.add(MirrorFeature(mirrorSource, Vector(), Vector.X(), "fuse"));
    final downstreamFillet = mirrorDocument.add(FilletFeature(fusedMirror, 0.4));
    mirrorDocument.setOutput(downstreamFillet);
    mirrorDocument.recompute();
    final reflectedShape = shapeOf(reflected);
    near(reflectedShape.bounds().get_min().get_x(), -10);
    near(reflectedShape.bounds().get_max().get_x(), 0);
    near(reflectedShape.volume(), 150);
    check(CadKit.shapeValidChecked(reflectedShape.borrowHandle()) != 0, "reflected solid is valid");
    final retainedShape = shapeOf(retained);
    check(retainedShape.subshapeCount(CadKit.ShapeKind.Solid) == 2, "mirror both retains two solids");
    near(retainedShape.volume(), 300);
    final fusedMirrorShape = shapeOf(fusedMirror);
    near(fusedMirrorShape.volume(), 300);
    check(CadKit.shapeValidChecked(fusedMirrorShape.borrowHandle()) != 0, "fused mirror is valid");
    check(CadKit.shapeValidChecked(shapeOf(downstreamFillet).borrowHandle()) != 0,
      "mirrored solid supports downstream fillets");
    var minimumNormal = 0.0;
    var maximumNormal = 0.0;
    final reflectedFaces = reflectedShape.faces();
    for (index in 0...reflectedFaces.count()) {
      final face = reflectedFaces.at(index);
      final center = face.center();
      if (Math.abs(center.get_x() + 10) < 1e-6) minimumNormal = face.normal().get_x();
      if (Math.abs(center.get_x()) < 1e-6) maximumNormal = face.normal().get_x();
      face.close();
    }
    near(minimumNormal, -1);
    near(maximumNormal, 1);
    final restoredMirror = DocumentCodec.decode(DocumentCodec.encode(mirrorDocument));
    near(restoredMirror.result().volume(), shapeOf(downstreamFillet).volume());
    restoredMirror.close();
    final committedMirror = mirrorDocument.result();
    downstreamFillet.radius.set(100);
    var mirrorFailure = false;
    try mirrorDocument.recompute() catch (_:Exception) mirrorFailure = true;
    check(mirrorFailure && mirrorDocument.result() == committedMirror,
      "downstream mirror failure preserves committed geometry");
    mirrorDocument.close();

    final profileMirrorDocument = Document();
    final profile = profileMirrorDocument.add(SketchFeature("rectangle", 2, 4));
    final movedProfile = profileMirrorDocument.add(PlaceFeature.offset(profile, 3, 0, 0));
    final mirroredProfile = profileMirrorDocument.add(MirrorFeature(movedProfile, Vector(), Vector.X(), "copy"));
    profileMirrorDocument.setOutput(mirroredProfile);
    profileMirrorDocument.recompute();
    final mirroredProfileShape = shapeOf(mirroredProfile);
    near(mirroredProfileShape.area(), 8);
    near(Math.abs(mirroredProfileShape.faceNormal().get_z()), 1);
    check(CadKit.shapeValidChecked(mirroredProfileShape.borrowHandle()) != 0, "reflected profile is valid");
    profileMirrorDocument.close();

    final bracket = MirroredMountingBracket();
    final bracketVolume = shapeOf(bracket.finish).volume();
    check(bracketVolume > 0, "mirrored mounting bracket initial solid");
    bracket.resize(100, 70);
    final resizedBracketShape = shapeOf(bracket.finish);
    check(resizedBracketShape.volume() > bracketVolume, "mirrored bracket resize");
    near(resizedBracketShape.bounds().get_min().get_x(), -50);
    near(resizedBracketShape.bounds().get_max().get_x(), 50);
    final restoredBracket = DocumentCodec.decode(DocumentCodec.encode(bracket.document));
    near(restoredBracket.result().volume(), resizedBracketShape.volume());
    restoredBracket.close();
    bracket.close();
  }
}
