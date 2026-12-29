import CadKit;
import materia.cad.Shape;
import materia.cad.modeling.Vector;
import materia.cad.parametric.AssetStore;
import materia.cad.parametric.Document;
import materia.cad.parametric.DocumentCodec;
import materia.cad.parametric.DocumentHxon;
import materia.cad.parametric.DocumentHxonSchema;
import materia.cad.parametric.Feature;
import materia.cad.parametric.FeatureGraphCheckpoints;
import materia.cad.parametric.ParametricError;
import materia.cad.parametric.RecomputeError;
import materia.cad.parametric.ReferenceState;
import materia.cad.parametric.SelectionRecipe;
import materia.cad.parametric.features.BlockFeature;
import materia.cad.parametric.features.BooleanFeature;
import materia.cad.parametric.features.BooleanOperation;
import materia.cad.parametric.features.ChamferFeature;
import materia.cad.parametric.features.ConstrainedSketchFeature;
import materia.cad.parametric.features.FilletFeature;
import materia.cad.parametric.features.GridFeature;
import materia.cad.parametric.features.LoftFeature;
import materia.cad.parametric.features.OffsetFeature;
import materia.cad.parametric.features.PlaceFeature;
import materia.cad.parametric.features.PocketFeature;
import materia.cad.parametric.features.PolylineFeature;
import materia.cad.parametric.features.ProjectFeature;
import materia.cad.parametric.features.ShellFeature;
import materia.cad.parametric.features.SketchFeature;
import materia.cad.parametric.features.SweepFeature;
import materia.cad.parametric.features.WireFeature;
import materia.cad.sheetmetal.SheetHxon;
import materia.cad.sketch.ConstrainedSketch;
import materia.cad.sketch.SketchConstraint;
import materia.cad.sketch.SketchEntity;
import materia.cad.sketch.SketchPoint;
import std.expression.Units;

class DocumentModelingSmoke {
  static function check(value:Bool, message:String):Void {
    if (!value) throw message;
  }

  static function near(actual:Float, expected:Float):Void {
    check(Math.abs(actual - expected) < 0.00001, "document measurement mismatch " + actual + " / " + expected);
  }

  static function valid(shape:Shape):Void {
    check(CadKit.shapeValidChecked(shape.borrowHandle()) != 0, "invalid feature result");
  }

  static function shapeOf(feature:Feature):Shape {
    final shape = feature.currentShape();
    if (shape == null) throw "expected feature shape";
    return shape;
  }

  static function plateVolume(width:Float, depth:Float):Float {
    return (width * depth - (4 - Math.PI) * 4 - 36 * Math.PI) * 6;
  }

  /** An L-shaped profile of area 36 whose lines run counter-clockwise, or clockwise. */
  static function profile(clockwise:Bool):ConstrainedSketch {
    final corners = [[-4.0, -3.0], [4.0, -3.0], [4.0, 0.0], [0.0, 0.0], [0.0, 3.0], [-4.0, 3.0]];
    if (clockwise) corners.reverse();
    final sketch = ConstrainedSketch();
    for (i in 0...corners.length) {
      sketch.addPoint(SketchPoint("p" + i, corners[i][0], corners[i][1]));
      sketch.addConstraint(SketchConstraint.fixed("fixed" + i, "p" + i));
    }
    for (i in 0...corners.length)
      sketch.addEntity(SketchEntity.line("edge" + i, "p" + i, "p" + (i + 1) % corners.length));
    return sketch;
  }

  /** The volume a pocket removes from a 20 x 30 x 10 block, drawn on its `direction` face. */
  static function pocketed(clockwise:Bool, through:Bool, direction:Vector):Float {
    final document = Document();
    defer document.close();
    final block = document.add(BlockFeature.corner(20, 30, 10));
    final drawn = document.add(ConstrainedSketchFeature(profile(clockwise), {
      support: block,
      selection: SelectionRecipe("face", "plane", direction, "max", direction),
      xDirection: Vector.X()
    }));
    document.setOutput(document.add(through ? PocketFeature.throughAll(block, drawn)
      : PocketFeature.blind(block, drawn, 3)));
    document.recompute();
    valid(document.result());
    return 20 * 30 * 10 - document.result().volume();
  }

  /** A pocket goes into the solid whichever way round its outline was drawn. */
  static function pocketWinding():Void {
    for (direction in [Vector.Z(), Vector(0, 0, -1)]) {
      for (clockwise in [false, true]) {
        near(pocketed(clockwise, false, direction), 36 * 3);
        near(pocketed(clockwise, true, direction), 36 * 10);
      }
    }
  }

  static function frustum(bottom:Float, top:Float, height:Float):Float
    return height / 3.0 * (bottom * bottom + top * top + bottom * top);

  /** A rib whose top is a tangent half cylinder. */
  static function fullRound(length:Float, width:Float, height:Float):Float {
    final r = width / 2.0;
    return width * length * height - width * length * r + Math.PI * r * r / 2.0 * length;
  }

  /** Parts whose every solid comes from the FeatureGraph: a name, the source, and the volume of its last solid in mm. */
  static function checkpointParts():Array<{name:String, source:String, volume:Null<Float>}> {
    return [
      {
        name: "draft",
        // A wedge comes off one wall: half of 20 mm x 20 mm tan(8 deg) over the 40 mm of the wall.
        volume: 60.0 * 40.0 * 20.0 - 0.5 * 20.0 * 20.0 * Math.tan(8.0 * Math.PI / 180.0) * 40.0,
        source: 'part "P" #p {
  block "Blank" #b1 { x = 60mm y = 40mm z = 20mm }
  draft "Taper" #d1 {
    source = "b1" face_axis = [1, 0, 0] face_name = "hxon-b1:box.+x" pull = [0, 0, 1] offset = 0mm angle = 8deg
  }
}'
      },
      {
        name: "gusset",
        volume: 40.0 * 20.0 * 6.0 + 6.0 * 20.0 * 24.0 + 0.5 * 24.0 * 20.0 * 4.0,
        source: 'part "P" #p {
  block "Base" #b1 { x = 40mm y = 20mm z = 6mm align = ["min", "centre", "min"] }
  block "Wall" #b2 { x = 6mm y = 20mm z = 30mm align = ["min", "centre", "min"] }
  boolean "L" #u1 { operation = "fuse" first = "b1" second = "b2" }
  profile "Tri" #pr1 {
    plane = "XZ"
    vertex "v0" { u = 6mm v = 6mm }
    vertex "v1" { u = 30mm v = 6mm }
    vertex "v2" { u = 6mm v = 26mm }
  }
  rib "Gusset" #r1 { target = "u1" profile = "pr1" thickness = 4mm side = "both" }
}'
      },
      {
        name: "web",
        volume: null,
        source: 'part "P" #p {
  block "Plate" #b1 { x = 60mm y = 40mm z = 5mm }
  constrained "Path" #cp1 {
    support = "b1" face_axis = [0, 0, 1] open_path = true
    point #1 { x = -22mm y = -5mm }
    point #2 { x = 0mm y = -5mm }
    point #3 { x = 0mm y = 5mm }
    point #4 { x = 10mm y = 5mm }
    line #11 { start = "2" end = "1" }
    arc #12 { center = "3" start = "2" end = "4" }
  }
  rib "Web" #r1 { target = "b1" path = "cp1" thickness = 3mm depth = 12mm draft = 2deg }
  rib "Loose" #r2 { path = "cp1" thickness = 2mm depth = 4mm side = "positive" }
  boolean "Whole" #u1 { operation = "fuse" first = "r1" second = "r2" }
}'
      },
      {
        name: "bent tube",
        volume: Math.PI * (36.0 - 16.0) * (40.0 + 15.0 * Math.PI + 50.0),
        source: 'part "P" #p {
  constrained "Section" #a1 {
    plane = "YZ"
    point #10 { x = 0mm y = 0mm }
    circle #12 { center = "10" radius = 6mm }
    circle #13 { center = "10" radius = 4mm }
  }
  constrained "Centreline" #a2 {
    open_path = true
    point #20 { x = 0mm y = 0mm }
    point #21 { x = 40mm y = 0mm }
    point #22 { x = 40mm y = 30mm }
    point #23 { x = 70mm y = 30mm }
    point #24 { x = 70mm y = 80mm }
    line #30 { start = "20" end = "21" }
    arc #31 { center = "22" start = "21" end = "23" }
    line #32 { start = "23" end = "24" }
  }
  sweep "Tube" #w1 { profile = "a1" path = "a2" }
}'
      },
      {
        name: "swept ring",
        volume: 2.0 * Math.PI * 26.0 * Math.PI * 16.0,
        source: 'part "P" #p {
  sketch "Section" #a1 { profile = "circle" width = 4mm plane = "XZ" x = 26mm }
  sketch "Guide" #a2 { profile = "circle" width = 26mm }
  sweep "Ring" #w1 { profile = "a1" path = "a2" }
}'
      },
      {
        name: "loft",
        volume: 30.0 / 3.0 * (800.0 + 200.0 + Math.sqrt(800.0 * 200.0)),
        source: 'part "P" #p {
  sketch "Bottom" #a1 { profile = "rectangle" width = 40mm height = 20mm }
  sketch "Top" #a2 { profile = "rectangle" width = 20mm height = 10mm z = 30mm }
  loft "Hopper" #l1 { sections = ["a1", "a2"] ruled = true }
}'
      },
      {
        name: "reducer",
        volume: null,
        source: 'part "P" #p {
  sketch "Inlet" #a1 { profile = "circle" width = 25mm }
  sketch "Shoulder" #a2 { profile = "circle" width = 21mm z = 14mm }
  sketch "Outlet" #a3 { profile = "circle" width = 12mm z = 50mm }
  loft "Transition" #l1 { sections = ["a1", "a2", "a3"] ruled = false }
  block "Table" #b1 { x = 80mm y = 80mm z = 10mm align = ["centre", "centre", "max"] }
  boolean "Whole" #u1 { operation = "fuse" first = "l1" second = "b1" }
}'
      },
      {
        name: "square to round",
        volume: null,
        source: 'part "P" #p {
  sketch "Square" #a1 { profile = "rounded-rectangle" width = 40mm height = 40mm radius = 4mm z = 30mm }
  sketch "Round" #a2 { profile = "circle" width = 10mm }
  loft "Adapter" #l1 { sections = ["a1", "a2"] ruled = false }
}'
      },
      {
        name: "helix",
        volume: null,
        source: 'part "P" #p {
  cylinder "Core" #c1 { radius = 8mm from = 0mm to = 20mm }
  sketch "Bead" #s1 { profile = "rectangle" width = 2mm height = 2mm }
  helix "Rail" #h1 { target = "c1" operation = "fuse" profile = "s1" radius = 8mm pitch = 6mm height = 6mm origin_z = 4mm segments_per_turn = 8 }
}'
      },
      {
        name: "spring",
        volume: null,
        source: 'part "P" #p {
  helix "Spring" #h1 { wire_radius = 1mm radius = 14mm pitch = 5mm turns = 2 segments_per_turn = 12 }
}'
      },
      {
        name: "thread",
        volume: null,
        source: 'part "P" #p {
  cylinder "Shank" #c1 { radius = 5mm from = 0mm to = 12mm }
  thread "Fine" #t1 { target = "c1" major_diameter = 10mm pitch = 1.5mm length = 4mm origin_z = 7mm cosmetic = false segments_per_turn = 12 }
  thread "Drawn" #t2 { target = "t1" major_diameter = 10mm pitch = 1.5mm length = 4mm cosmetic = true }
}'
      },
      {
        name: "double thread",
        volume: null,
        source: 'part "P" #p {
  cylinder "Shank" #c1 { radius = 5mm from = 0mm to = 10mm }
  thread "Double" #t1 {
    target = "c1" major_diameter = 10mm pitch = 1.5mm length = 3mm origin_z = 1mm
    starts = 2 lead_in_chamfer = 0.5mm cosmetic = false segments_per_turn = 8
  }
}'
      },
      {
        name: "datum plane on a face",
        volume: 60.0 * 40.0 * 20.0 + 100.0 * 6.0 - Math.PI * 9.0 * 26.0,
        source: 'part "P" #p {
  block "Base" #b1 { x = 60mm y = 40mm z = 20mm }
  datumPlane "Raised" #dp1 { support = "b1" face_axis = [0, 0, 1] offset = 6mm }
  sketch "Boss" #s1 { profile = "rectangle" width = 10mm height = 10mm datum_plane = "dp1" }
  extrude "Pad" #e1 { source = "s1" target = "b1" operation = "fuse" distance = 6mm direction = [0, 0, -1] }
  sketch "Bore" #s2 { profile = "circle" width = 3mm datum_plane = "dp1" }
  extrude "Through" #e2 { source = "s2" target = "e1" operation = "cut" through_all = true direction = [0, 0, -1] }
}'
      },
      {
        name: "centimetres",
        volume: 60.0 * 40.0 * 20.0 - Math.PI * 9.0 * 20.0 - 0.5 * 20.0 * 20.0 * Math.tan(5.0 * Math.PI / 180.0) * 40.0,
        source: 'part "P" #p {
  length_unit = "cm"
  block "Base" #b1 { x = 6cm y = 40mm z = 2cm }
  hole "Bore" #h1 { target = "b1" face_axis = [0, 0, 1] diameter = 6mm x = 5mm mode = "through-all" }
  draft "Taper" #d1 { source = "h1" face_axis = [1, 0, 0] face_name = "hxon-b1:box.+x" pull = [0, 0, 1] angle = 5deg }
}'
      },
      {
        name: "centimetre thread",
        volume: null,
        source: 'part "P" #p {
  length_unit = "cm"
  cylinder "Shank" #c1 { radius = 1cm from = 0mm to = 2cm }
  thread "Coarse" #t1 { target = "c1" major_diameter = 2cm pitch = 4mm length = 8mm origin_z = 6mm cosmetic = false segments_per_turn = 12 }
}'
      },
      {
        name: "deleted boss",
        volume: 60.0 * 40.0 * 10.0,
        source: 'part "P" #p {
  block "Base" #b1 { x = 60mm y = 40mm z = 10mm align = ["centre", "centre", "min"] }
  sketch "Round" #s1 { profile = "circle" width = 6mm z = 10mm }
  extrude "Boss" #e1 { source = "s1" target = "b1" operation = "fuse" distance = 8mm }
  hole "Bore" #h1 { target = "e1" face_axis = [0, 0, -1] diameter = 6mm x = 20mm mode = "through-all" }
  delete_face "No boss" #d1 { source = "h1" feature = "e1" }
  delete_face "No bore" #d2 { source = "d1" select = "hole" radius = 3mm }
}'
      },
      {
        name: "offset of a tapered block",
        // The walls come in by 5 mm each over 20 mm, so by 6 mm once the top is 4 mm higher.
        volume: frustum(40.0, 28.0, 24.0),
        source: 'part "P" #p {
  sketch "Foot" #s1 { profile = "rectangle" width = 40mm height = 40mm }
  sketch "Head" #s2 { profile = "rectangle" width = 30mm height = 30mm z = 20mm }
  loft "Taper" #l1 { sections = ["s1", "s2"] ruled = true }
  offset_face "Taller" #o1 { source = "l1" select = "top" distance = 4mm }
}'
      },
      {
        name: "offset of a drafted block",
        volume: 60.0 * 40.0 * 16.0 - 0.5 * 16.0 * 16.0 * Math.tan(8.0 * Math.PI / 180.0) * 40.0,
        source: 'part "P" #p {
  block "Blank" #b1 { x = 60mm y = 40mm z = 20mm }
  draft "Taper" #d1 { source = "b1" face_axis = [1, 0, 0] face_name = "hxon-b1:box.+x" pull = [0, 0, 1] angle = 8deg }
  offset_face "Lower" #o1 { source = "d1" faces = ["hxon-b1:box.+z"] distance = -4mm }
}'
      },
      {
        name: "variable fillet",
        volume: null,
        source: 'part "P" #p {
  block "Blank" #b1 { x = 40mm y = 30mm z = 20mm }
  fillet "Ease" #f1 {
    source = "b1" radius_start = 2mm radius_end = 6mm
    edge_axis = [0, 0, 1] edge_position = "max" edge_parallel = [1, 0, 0] expected_count = 2
    stop { at = 0.5 radius = 3mm }
  }
}'
      },
      {
        name: "full round",
        volume: fullRound(40.0, 6.0, 20.0),
        source: 'part "P" #p {
  block "Rib" #b1 { x = 40mm y = 6mm z = 20mm }
  fillet "Crown" #f1 { source = "b1" mode = "full_round" center_face = "hxon-b1:box.+z" }
}'
      },
      {
        name: "spine loft",
        volume: Math.PI * 36.0 * 60.0,
        source: 'part "P" #p {
  sketch "Foot" #a1 { profile = "circle" width = 6mm }
  sketch "Head" #a2 { profile = "circle" width = 6mm z = 60mm }
  constrained "Rail" #a3 {
    plane = "XZ" open_path = true
    point #20 { x = 0mm y = 0mm }
    point #21 { x = 12mm y = 20mm }
    point #22 { x = 12mm y = 40mm }
    point #23 { x = 0mm y = 60mm }
    line #30 { start = "20" end = "21" }
    line #31 { start = "21" end = "22" }
    line #32 { start = "22" end = "23" }
  }
  loft "Duct" #l1 { sections = ["a1", "a2"] spine = "a3" }
}'
      },
      {
        name: "centimetre edits",
        volume: 60.0 * 40.0 * 25.0,
        source: 'part "P" #p {
  length_unit = "cm"
  block "Base" #b1 { x = 6cm y = 40mm z = 2cm }
  hole "Bore" #h1 { target = "b1" face_axis = [0, 0, 1] diameter = 6mm mode = "through-all" }
  delete_face "No bore" #d1 { feature = "h1" }
  offset_face "Taller" #o1 { select = "top" distance = 5mm }
}'
      },
      {
        name: "sheet metal",
        // Two walls and a quarter bend from 2 mm to 4 mm, less the bore.
        volume: (80.0 + 25.0) * 50.0 * 2.0 + Math.PI * 0.25 * (16.0 - 4.0) * 50.0 - Math.PI * 9.0 * 2.0,
        source: 'part "P" #p {
  sketch "Base" #sb { profile = "rectangle" width = 80mm height = 50mm }
  sheetBase "Wall" #sh1 { source = "sb" material = "steel.mild" thickness = 2mm k_factor = 0.4 }
  sheetFlange "Right" #fl1 { source = "sh1" wall = 1 edge_id = "right" length = 25mm angle = 90deg radius = 2mm }
  hole "Bore" #h1 { target = "fl1" face_axis = [0, 0, -1] diameter = 6mm mode = "through-all" }
}'
      }
    ];
  }

  static function names(shape:Shape, kind:CadKit.ShapeKind):Array<String> {
    final found = shape.elementNames(kind).copy();
    found.sort((a, b) -> std.Comparison.compare(a, b));
    return found;
  }

  /** The first few names of `a` that `b` lacks. */
  static function missing(a:Array<String>, b:Array<String>):String {
    return a.filter(name -> !b.contains(name)).slice(0, 6).join(" ");
  }

  /** The FeatureGraph makes every solid of `source` as the document's own features do, with the same names. */
  static function checkpointParity(name:String, source:String, volume:Null<Float>, ?store:AssetStore,
      mmPerUnit:Float = 1.0):Void {
    final extensions = SheetHxon.extensions();
    final hxon = DocumentHxonSchema.open(source, Units.metricMm()).unwrap();
    final checkpoints = FeatureGraphCheckpoints.lower(hxon.binding, {
      documentNames: true,
      document: {extensions: extensions, assetStore: store}
    });
    defer checkpoints.close();
    check(checkpoints.graph != null, '$name lowers only ${checkpoints.featureIds().join(", ")}');
    final solids = checkpoints.documentShapes();

    final parsed = DocumentHxon.parse(source, null, null, null, extensions, store).unwrap();
    defer parsed.close();
    final document = parsed.document;
    final kept = [for (i in 0...document.featureCount()) shapeOf(document.featureAt(i)).volume()];
    // Without checkpoints every feature evaluates itself.
    for (i in 0...document.featureCount()) document.featureAt(i).dirty = true;
    document.recompute();
    // OCCT integrates a curved solid to about this in a small unit.
    final tolerance = mmPerUnit == 1.0 ? 1e-9 : 1e-8;
    for (i in 0...document.featureCount()) {
      final feature = document.featureAt(i);
      final own = shapeOf(feature);
      near(kept[i], own.volume());
      final tag = Document.tagOf(feature);
      if (own.subshapeCount(CadKit.ShapeKind.Solid) == 0) continue;
      final solid = solids.get(tag) ?? throw '$name: no checkpoint for $tag';
      check(Math.abs(solid.volume() - own.volume()) <= tolerance * own.volume(),
        '$name $tag volume ${solid.volume()} / ${own.volume()}');
      for (kind in [CadKit.ShapeKind.Face, CadKit.ShapeKind.Edge]) {
        final made = names(solid, kind);
        final expected = names(own, kind);
        check(made.join("\n") == expected.join("\n"), '$name $tag has ${made.length} of ${expected.length} names,'
          + ' extra: ${missing(made, expected)}; missing: ${missing(expected, made)}');
      }
    }
    if (volume != null) {
      final unit = mmPerUnit;
      final factor = unit * unit * unit;
      final actual = document.result().volume() * factor;
      check(Math.abs(actual - volume) <= 1e-7 * volume, '$name volume $actual / $volume');
    }
  }

  /** A part with an imported solid takes it from its STEP file, then goes on as any other. */
  static function importedCheckpoint():Void {
    final path = std.fs.Path.of(std.process.Environment.variable("TMPDIR") ?? "/tmp")
      .join('cadkit-checkpoint-${std.random.Random.fromEntropy().int(1000000000)}.step').toString();
    final blank = Shape.box(30, 20, 10);
    blank.exportStep(path);
    blank.close();
    defer std.fs.Files.delete(path).unwrap();
    final store = AssetStore.fromResolver((_library, _hash, _format) -> Ok(path), false);
    defer store.close();
    checkpointParity("import",
      'part "P" #p {
  import "Blank" #i1 { asset = "test" sha256 = "${PinnedAssetSmoke.digest(path)}" origin = [5, 0, 0] }
  hole "Bore" #h1 { target = "i1" face_axis = [0, 0, 1] diameter = 6mm mode = "through-all" }
  cylinder "Lug" #b1 { radius = 8mm from = 0mm to = 10mm }
  boolean "Whole" #u1 { operation = "fuse" first = "h1" second = "b1" }
}',
      null, store);
  }

  static function part(features:String):DocumentHxon
    return DocumentHxon.parse('part "P" #p {\n$features\n}').unwrap();

  static function volumeOf(features:String):Float {
    final made = part(features);
    defer made.close();
    valid(made.document.result());
    return made.document.result().volume();
  }

  static function shapedFillets():Void {
    function rounded(fields:String):Float return volumeOf('  block "Blank" #b1 { x = 40mm y = 30mm z = 20mm }
  fillet "Ease" #f1 {
    source = "b1" $fields
    edge_axis = [0, 0, 1] edge_position = "max" edge_parallel = [1, 0, 0] expected_count = 2
  }');
    final small = rounded("radius = 2mm");
    final large = rounded("radius = 6mm");
    final varied = rounded("radius_start = 2mm radius_end = 6mm");
    check(varied < small - 1.0 && varied > large + 1.0, 'variable fillet $varied is not between $large and $small');
    near(rounded("radius_start = 4mm radius_end = 4mm"), rounded("radius = 4mm"));
    near(volumeOf('  block "Rib" #b1 { x = 40mm y = 6mm z = 20mm }
  fillet "Crown" #f1 {
    source = "b1" mode = "full_round" center_face = "hxon-b1:box.+z"
    side_faces = ["hxon-b1:box.-y", "hxon-b1:box.+y"]
  }'),
      fullRound(40.0, 6.0, 20.0));
    for (fields in [
      "", "radius = 2mm radius_start = 1mm radius_end = 2mm", "radius_start = 2mm",
      'mode = "full_round" radius = 2mm center_face = "hxon-b1:box.+z"', 'radius = 2mm center_face = "hxon-b1:box.+z"'
    ]) {
      check(!DocumentHxon.parse('part "P" #p {
  block "Blank" #b1 { x = 40mm y = 30mm z = 20mm }
  fillet "Ease" #f1 { source = "b1" $fields }
}')
        .isOk(), 'a fillet with "$fields" is refused');
    }
  }

  static function spineLoft():Void {
    function duct(bend:Float):{volume:Float, x:Float} {
      final made =
        part('  sketch "Foot" #a1 { profile = "circle" width = 6mm }
  sketch "Head" #a2 { profile = "circle" width = 6mm z = 60mm }
  constrained "Rail" #a3 {
    plane = "XZ" open_path = true
    point #20 { x = 0mm y = 0mm }
    point #21 { x = ${bend}mm y = 30mm }
    point #22 { x = 0mm y = 60mm }
    line #30 { start = "20" end = "21" }
    line #31 { start = "21" end = "22" }
  }
  loft "Duct" #l1 { sections = ["a1", "a2"] spine = "a3" }');
      defer made.close();
      final solid = made.document.result();
      valid(solid);
      check(solid.subshapeCount(CadKit.ShapeKind.Solid) == 1, "a spine loft is one solid");
      return {volume: solid.volume(), x: solid.massProperties().centerOfMass.x};
    }
    final bent = duct(12.0);
    final straight = duct(0.0);
    check(Math.abs(straight.volume - Math.PI * 36.0 * 60.0) < 0.01, 'straight spine loft ${straight.volume}');
    check(Math.abs(straight.x) < 1e-4 && bent.x > 4.0 && bent.x < 12.0,
      'the spine moves the centroid from ${straight.x} to ${bent.x}');
    check(Math.abs(bent.volume - straight.volume) < 0.01, 'its cross-sections stay the same: ${bent.volume}');
  }

  /** An edited document is the same after a save, and evaluates on its own. */
  static function savedEdits():Void {
    for (made in checkpointParts()) {
      switch made.name {
        case "deleted boss", "offset of a tapered block", "variable fillet", "full round", "spine loft",
          "loft":
        default: continue;
      }
      final parsed = DocumentHxon.parse(made.source).unwrap();
      defer parsed.close();
      final reloaded = DocumentCodec.decode(DocumentCodec.encode(parsed.document));
      defer reloaded.close();
      near(reloaded.result().volume(), parsed.document.result().volume());
    }
  }

  static function brepEdits():Void {
    final before = CadKit.resourceCountsGetChecked();
    shapedFillets();
    spineLoft();
    savedEdits();
    final after = CadKit.resourceCountsGetChecked();
    check(after.get_shapeCount() == before.get_shapeCount()
      && after.get_operationCount() == before.get_operationCount(), "B-rep edits leak shapes");
  }

  static function documentCheckpoints():Void {
    final before = CadKit.resourceCountsGetChecked();
    final problems:Array<String> = [];
    for (part in checkpointParts()) {
      try checkpointParity(part.name, part.source, part.volume, null,
        part.name.startsWith("centimetre") ? 10.0 : 1.0) catch (error:Exception) problems.push(error.message);
    }
    try importedCheckpoint() catch (error:Exception) problems.push(error.message);
    check(problems.length == 0, problems.join("\n====\n"));
    final after = CadKit.resourceCountsGetChecked();
    check(after.get_shapeCount() == before.get_shapeCount()
      && after.get_operationCount() == before.get_operationCount(),
      'checkpoints leak ${after.get_shapeCount() - before.get_shapeCount()} shapes');
  }

  public static function run():Void {
    pocketWinding();
    documentCheckpoints();
    brepEdits();
    final document = Document();
    final disc = document.add(SketchFeature("circle", 2));
    final wire = document.add(WireFeature(disc));
    final top = document.add(PlaceFeature.offset(wire, 0, 0, 5));
    final loft = document.add(LoftFeature([wire, top]));
    final path = document.add(PolylineFeature([Vector(), Vector(0, 0, 5)]));
    final sweep = document.add(SweepFeature(disc, path));
    final offset = document.add(OffsetFeature(wire, 1));
    final target = document.add(SketchFeature("rectangle", 20, 20));
    final projected = document.add(ProjectFeature(top, target, Vector(0, 0, -1)));
    final box = document.add(BlockFeature.corner(10, 10, 10));
    final shell = document.add(ShellFeature(box,
      -1,
      SelectionRecipe("face", "plane", Vector.Z(), "max", Vector.Z(), 1)));
    document.add(ChamferFeature(box,
      0.5,
      null,
      null,
      SelectionRecipe("edge", "line", Vector.Z(), "all", Vector.Z(), 4)));
    document.recompute();
    near(shapeOf(loft).volume(), 20 * Math.PI);
    near(shapeOf(sweep).volume(), 20 * Math.PI);
    near(shapeOf(shell).volume(), 424);
    check(loft.provenance != null && sweep.provenance != null && offset.provenance != null && shell.provenance != null,
      "operation provenance");
    check(projected.provenance == null, "projection must not invent history");
    for (i in 0...document.featureCount()) valid(shapeOf(document.featureAt(i)));
    final offsetEdge = shapeOf(offset).subshape(CadKit.ShapeKind.Edge, 0);
    near(offsetEdge.edgeLength(), 6 * Math.PI);
    offsetEdge.close();
    final projectionEdge = shapeOf(projected).subshape(CadKit.ShapeKind.Edge, 0);
    near(projectionEdge.edgeLength(), 4 * Math.PI);
    projectionEdge.close();
    var transaction = document.beginTransaction();
    disc.width.set(3);
    path.coordinate(1, 2).set(7);
    top.z.set(6);
    shell.thickness.set(-2);
    transaction.commit();
    document.recompute();
    near(shapeOf(loft).volume(), 54 * Math.PI);
    near(shapeOf(sweep).volume(), 63 * Math.PI);
    near(shapeOf(shell).volume(), 712);
    check(document.undo(), "advanced undo");
    document.recompute();
    near(shapeOf(loft).volume(), 20 * Math.PI);
    check(document.redo(), "advanced redo");
    document.recompute();
    near(shapeOf(sweep).volume(), 63 * Math.PI);
    final serialized = DocumentCodec.encode(document);
    final loaded = DocumentCodec.decode(serialized);
    check(loaded.featureCount() == document.featureCount(), "feature graph roundtrip");
    for (i in 0...document.featureCount()) {
      final original = shapeOf(document.featureAt(i));
      final restored = shapeOf(loaded.featureAt(i));
      valid(restored);
      near(restored.area(), original.area());
      near(restored.volume(), original.volume());
    }
    loaded.close();
    final committed = shapeOf(loft);
    final committedDisc = shapeOf(disc);
    var failed = false;
    transaction = document.beginTransaction();
    disc.width.set(4);
    offset.distance.set(0);
    transaction.commit();
    try {
      document.recompute();
    } catch (error:Exception) {
      final failure = cast(error, RecomputeError);
      failed = failure.feature.toInt() == offset.id.toInt();
    }
    check(failed && committed == loft.currentShape() && committedDisc == disc.currentShape() && !committed.isClosed(),
      "failed recompute preserves committed shapes");
    near(committed.volume(), 54 * Math.PI);
    near(committedDisc.area(), 9 * Math.PI);
    check(document.undo(), "failed parameter undo");
    document.recompute();
    valid(shapeOf(offset));
    final ambiguous = SelectionRecipe("face", "plane", Vector.Z(), "all", Vector.Z(), 1);
    var reported = false;
    try {
      final values = ambiguous.resolve(shapeOf(box));
      for (value in values) value.close();
    } catch (error:Exception) {
      final failure = cast(error, ParametricError);
      reported = failure.referenceState == ReferenceState.Ambiguous;
    }
    check(reported, "ambiguous selector must fail explicitly");
    final missing = SelectionRecipe("edge", "circle", null, "all", Vector.Z(), 1);
    reported = false;
    try {
      final values = missing.resolve(shapeOf(box));
      for (value in values) value.close();
    } catch (error:Exception) {
      final failure = cast(error, ParametricError);
      reported = failure.referenceState == ReferenceState.Unresolved;
    }
    check(reported, "missing selector must fail explicitly");
    document.close();

    final splitDocument = Document();
    final splitBase = splitDocument.add(BlockFeature.corner(10, 10, 10));
    final splitTool = splitDocument.add(BlockFeature.corner(2, 20, 20));
    final splitPlacement = splitDocument.add(PlaceFeature.offset(splitTool, 20, -5, -5));
    final splitCut = splitDocument.add(BooleanFeature(splitBase, splitPlacement, BooleanOperation.Cut));
    final splitFinish = splitDocument.add(FilletFeature(splitCut,
      0.5,
      null,
      null,
      SelectionRecipe("edge", "line", Vector.Z(), "all", Vector.Z(), 4)));
    final booleanShell = splitDocument.add(ShellFeature(splitCut,
      -1,
      SelectionRecipe("face", "plane", Vector.Z(), "max", Vector.Z(), 1)));
    splitDocument.recompute();
    near(shapeOf(booleanShell).volume(), 424);
    final oldFinish = splitFinish.currentShape();
    splitPlacement.x.set(4);
    reported = false;
    try {
      splitDocument.recompute();
    } catch (error:Exception) {
      final failure = cast(error, RecomputeError);
      reported = failure.referenceState == ReferenceState.Ambiguous;
    }
    check(reported && oldFinish == splitFinish.currentShape(),
      "split topology must reject changed selection cardinality");
    check(splitDocument.undo(), "split undo");
    splitDocument.recompute();
    transaction = splitDocument.beginTransaction();
    splitTool.x.set(20);
    splitPlacement.x.set(-5);
    transaction.commit();
    reported = false;
    try {
      splitDocument.recompute();
    } catch (error:Exception) {
      final failure = cast(error, RecomputeError);
      reported = failure.referenceState == ReferenceState.Unresolved;
    }
    check(reported, "removed geometry must reject missing selections");
    check(splitDocument.undo(), "removed geometry undo");
    splitDocument.recompute();
    valid(shapeOf(splitFinish));
    splitDocument.close();

    final plate = EditableMountingPlate();
    near(shapeOf(plate.finish).volume(), plateVolume(80, 50));
    plate.resize(100, 60, 70, 40);
    near(shapeOf(plate.finish).volume(), plateVolume(100, 60));
    final holeFaces = shapeOf(plate.holes).faces();
    check(holeFaces.count() == 4, "grid face count");
    for (i in 0...holeFaces.count()) {
      final face = holeFaces.at(i);
      final center = face.center();
      near(Math.abs(center.get_x()), 35);
      near(Math.abs(center.get_y()), 20);
      face.close();
    }
    check(plate.document.undo(), "plate grouped undo");
    plate.document.recompute();
    near(plate.outline.width.value, 80);
    near(plate.holes.spacingX.value, 60);
    near(shapeOf(plate.finish).volume(), plateVolume(80, 50));
    check(plate.document.redo(), "plate grouped redo");
    plate.document.recompute();
    near(shapeOf(plate.finish).volume(), plateVolume(100, 60));
    final oldShape = plate.finish.currentShape();
    failed = false;
    try {
      plate.resize(-1, 60, 70, 40);
    } catch (_:Exception) {
      failed = true;
    }
    check(failed && plate.outline.width.value == 100 && oldShape == plate.finish.currentShape(),
      "failed edit rolls back parameters");
    final restored = DocumentCodec.decode(DocumentCodec.encode(plate.document));
    final restoredOutline = cast(restored.featureAt(0), SketchFeature);
    final restoredGrid = cast(restored.featureAt(2), GridFeature);
    final restoredFinish = cast(restored.featureAt(5), FilletFeature);
    check(restoredFinish.selection != null && restoredFinish.selection.expectedCount == 4,
      "selection recipe persistence");
    transaction = restored.beginTransaction();
    restoredOutline.width.set(120);
    restoredGrid.spacingX.set(90);
    transaction.commit();
    restored.recompute();
    near(shapeOf(restoredFinish).volume(), plateVolume(120, 60));
    check(restored.undo(), "loaded edit undo");
    restored.recompute();
    near(shapeOf(restoredFinish).volume(), plateVolume(100, 60));
    check(restored.redo(), "loaded edit redo");
    restored.recompute();
    near(shapeOf(restoredFinish).volume(), plateVolume(120, 60));
    restored.close();
    plate.close();
    // Serialized rules and dependencies must reject malformed input.
    failed = false;
    try {
      final bad = DocumentCodec.decode(serialized.replace('"position":"max"', '"position":"unknown"'));
      bad.close();
    } catch (_:Exception) {
      failed = true;
    }
    check(failed, "invalid serialized selector");
    failed = false;
    try {
      final bad = DocumentCodec.decode(serialized.replace('"sections":[2,3]', '"sections":[2,999]'));
      bad.close();
    } catch (_:Exception) {
      failed = true;
    }
    check(failed, "missing loft dependency");
  }
}
