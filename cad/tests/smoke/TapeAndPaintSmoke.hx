import app.core.ui.DraftInput.VcbCommand;
import app.core.ui.PerspectiveCamera;
import materia.cad.Shape;
import materia.cad.modeling.Vector;
import materia.cad.parametric.DocumentHxon;
import materia.cad.parametric.PreparedManifoldGraph;
import materia.cad.parametric.ShapeSnapIndex;
import materia.cad.parametric.ShapeSnapIndex.SnapReference;
import materia.cad.parametric.ShapeSnapIndex.SnapTarget;
import materia.cad.ui.HxonPartProject;
import materia.cad.ui.PartContextPopover;
import materia.cad.ui.PartHandles;
import materia.cad.ui.PartHandles.PartDragRay;
import materia.cad.ui.PartHandles.PartHandleSpec;
import materia.cad.ui.PartMaterialDropper;
import materia.cad.ui.PartProtractorTool;
import materia.cad.ui.PartTapeMeasureTool;
import haxeon.ui.core.UiEvent.UiModifier;
import haxeon.ui.core.UiKey;
import haxeon.ui.editing.EditorDocument;
import materia.project.authoring.AssemblyMassEvaluator;
import materia.project.authoring.PurePartComponent;
import materia.spatial.SpatialInference3D.SnapFeature;
import materia.spatial.Vec3;

/** Tracks S-6, S-8 and S-2: the tape measure and its guides, the paint bucket, and the push/pull and offset handles. */
class TapeAndPaintSmoke {
  static function check(condition:Bool, label:String):Void {
    if (!condition) throw Exception('TapeAndPaintSmoke failed: $label');
  }

  static function near(actual:Null<Float>, expected:Float, label:String, tolerance:Float = 1e-6):Void {
    if (actual == null || !Math.isFinite(actual) || Math.abs(actual - expected) > tolerance)
      throw Exception('TapeAndPaintSmoke failed: $label (expected $expected, got $actual)');
  }

  static function same(actual:Null<String>, expected:String, label:String):Void
    check(actual == expected, '$label (expected "$expected", got "$actual")');

  static function value<T>(result:Result<T, String>, label:String):T return switch result {
    case Ok(found): found;
    case Err(reason): throw Exception('TapeAndPaintSmoke failed: $label: $reason');
  };

  static function group(label:String, body:() -> Void):Void {
    final before = CadKit.resourceCountsGetChecked();
    body();
    final after = CadKit.resourceCountsGetChecked();
    check(after.get_shapeCount() == before.get_shapeCount(),
      '$label leaked shapes (${before.get_shapeCount()} -> ${after.get_shapeCount()})');
    check(after.get_meshCount() == before.get_meshCount(), '$label leaked meshes');
  }

  static inline final PLATE:String = 'part "Plate" #plate {\n  length_unit = "mm"\n'
    + '  block "Base" #b1 { x = 60mm y = 40mm z = 10mm align = ["min", "min", "min"] }\n'
    + '  hole "Bore" #h1 { target = "b1" face_axis = [0, 0, 1] x = 10mm y = 5mm diameter = 10mm through_all = true }\n}\n';

  static inline final WEDGE:String = 'part "Wedge" #wedge {\n  length_unit = "mm"\n'
    + '  block "Base" #b1 { x = 40mm y = 40mm z = 40mm align = ["min", "min", "min"] }\n'
    + '  chamfer "Slope" #c1 { distance = 10mm edge_position = "max" edge_axis = [0, 0, 1] expected_count = 4 }\n}\n';

  static inline final TWO_BODIES:String = 'part "Case" #case {\n  length_unit = "mm"\n  material = "abs-black"\n'
    + '  body "lid" #meta_lid { material = "brass" }\n'
    + '  block "Blank" #blank { x = 80mm y = 50mm z = 30mm }\n'
    + '  split "Parting" #cut { origin = [0, 0, 20] keep = "both" body = "lid" secondary_body = "base" }\n}\n';

  static function withPart(source:String, body:(HxonPartProject, StubPartScene, EditorDocument) -> Void):Void {
    final owner = EditorDocument("tape-and-paint");
    final opened = HxonPartProject.openWith(source, owner, (item, _, _) -> StubPartScene(item.id));
    defer opened.part.close();
    opened.scene.attachPart(opened.part);
    body(opened.part, opened.scene, owner);
  }

  static function solid(part:HxonPartProject):Shape
    return (part.current.partDocument ?? throw Exception("Missing part")).result();

  /** The face whose outward normal is `normal`, or with null the round one. */
  static function faceTo(part:HxonPartProject, ?normal:Vector):Int {
    final shape = solid(part);
    for (index in 0...shape.subshapeCount(CadKit.ShapeKind.Face)) {
      final face = shape.subshape(CadKit.ShapeKind.Face, index);
      defer face.close();
      final flat = face.surfaceKind() == CadKit.SurfaceKind.Plane;
      if (normal == null ? !flat : flat && Vector.fromNative(face.faceNormal()).dot(normal.normalized()) > 0.9999)
        return index;
    }
    throw Exception('No face to $normal');
  }

  /** What the tape finds looking at `at` along `dir`. */
  static function look(tool:PartTapeMeasureTool, at:Vec3, dir:Vec3, face:Int):SnapReference
    return tool.resolve(at.sub(dir.normalized().scale(500.0)), dir, face, 0.5)
      ?? throw Exception('The tape finds nothing at ${at.x}, ${at.y}, ${at.z}');

  static function tape(scene:StubPartScene):PartTapeMeasureTool {
    final tool = PartTapeMeasureTool.of(scene) ?? throw Exception("No tape measure");
    check(tool.begin() && tool.engaged, "the tape starts");
    return tool;
  }

  static final DOWN:Vec3 = Vec3(0.0, 0.0, -1.0);

  static function caliper():Void withPart(PLATE, (part, scene, _) -> {
    final tool = tape(scene);
    final top = faceTo(part, Vector.Z());
    final front = faceTo(part, Vector(0.0, -1.0, 0.0));
    final corner = look(tool, Vec3(0.1, 0.1, 10.0), DOWN, top);
    check(corner.target == Point, "a corner is a point");
    tool.pick(corner);
    tool.pick(look(tool, Vec3(60.1, 39.9, 10.0), DOWN, top));
    final across = tool.measurement() ?? throw Exception("No measurement");
    near(across.distanceMm, Math.sqrt(60.0 * 60.0 + 40.0 * 40.0), "distance between corners");
    near(across.dxMm, 60.0, "ΔX");
    near(across.dyMm, 40.0, "ΔY");
    near(across.dzMm, 0.0, "ΔZ");
    same(tool.readout(), "72.11 mm  (ΔX 60.0  ΔY 40.0  ΔZ 0.0)", "distance readout");
    // Measured backwards the components change sign.
    near(PartTapeMeasureTool.measure(look(tool, Vec3(60.0, 40.0, 10.0), DOWN, top), corner).dxMm, -60.0, "signed ΔX");
    final middle = look(tool, Vec3(30.1, 0.1, 10.0), DOWN, top);
    near(middle.point.x, 30.0, "an edge midpoint");
    same(PartTapeMeasureTool.format(PartTapeMeasureTool.measure(SnapReference(Point, Vec3(0.0, 0.0, 0.0), null, null,
      -1),
      SnapReference(Point, Vec3(30.0, 30.0, 0.0), null, null, -1))), "42.43 mm  (ΔX 30.0  ΔY 30.0  ΔZ 0.0)",
      "readout format");

    final topFace = look(tool, Vec3(45.0, 12.0, 10.0), DOWN, top);
    final frontFace = look(tool, Vec3(45.0, 0.0, 6.0), Vec3(0.0, 1.0, 0.0), front);
    check(topFace.target == Face && frontFace.target == Face, "faces");
    near(PartTapeMeasureTool.measure(topFace, frontFace).angleDeg, 90.0, "square faces");
    final bottom = look(tool, Vec3(20.0, 30.0, 0.0), Vec3(0.0, 0.0, 1.0), faceTo(part, Vector(0.0, 0.0, -1.0)));
    near(PartTapeMeasureTool.measure(topFace, bottom).distanceMm, 10.0, "parallel faces read their gap");
    final edge = look(tool, Vec3(15.0, 0.1, 10.0), DOWN, top);
    final side = look(tool, Vec3(0.1, 10.0, 10.0), DOWN, top);
    check(edge.target == Edge && side.target == Edge, "edges");
    near(PartTapeMeasureTool.measure(edge, side).angleDeg, 90.0, "square edges");
    near(PartTapeMeasureTool.measure(edge, topFace).angleDeg, 0.0, "an edge lying in a face");

    // The tape reads the part through its `ShapeSnapIndex`, which finds the same references from the ray alone.
    final index = ShapeSnapIndex(solid(part));
    final direct = index.pickReference(Vec3(45.0, 12.0, 500.0), DOWN, 0.5)?.reference;
    check(direct?.target == Face && direct?.faceIndex == top, "the index picks the face under a ray");

    final bore = tool.resolve(Vec3(0.0, 0.0, 500.0), DOWN, faceTo(part), 0.5) ?? throw Exception("No bore");
    check(bore.target == Round, "a bore is round");
    near(bore.point.z, 5.0, "the middle of the bore's axis");
    _ = tool.begin();
    tool.pick(bore);
    near(tool.measurement()?.diameterMm, 10.0, "bore diameter");
    near(tool.measurement()?.radiusMm, 5.0, "bore radius");
    same(tool.readout(), "Ø 10.00 mm", "diameter readout");
    // The bore's rim, pointed at on the circle itself.
    final rim = look(tool, bore.point.add(Vec3(3.0, 4.0, 5.0)), DOWN, top);
    check(rim.target == Round, "a circular edge is round");
    near(rim.radiusMm, 5.0, "rim radius");
    check(tool.escape() && tool.escape() && !tool.active, "Escape drops the measurement, then the tape");
  });

  static function slope():Void withPart(WEDGE, (part, scene, _) -> {
    final tool = tape(scene);
    final slope = faceTo(part, Vector(1.0, 0.0, 1.0));
    final sloped = look(tool, Vec3(35.0, 12.0, 35.0), Vec3(-1.0, 0.0, -1.0), slope);
    final top = look(tool, Vec3(12.0, 17.0, 40.0), DOWN, faceTo(part, Vector.Z()));
    check(sloped.target == Face && top.target == Face, "a slope and a flat");
    final reading = PartTapeMeasureTool.measure(top, sloped);
    near(reading.angleDeg, 45.0, "a chamfer's angle", 1e-4);
    check(PartTapeMeasureTool.format(reading).startsWith("45.0°"), "angle readout");
  });

  static function guides():Void withPart(PLATE, (part, scene, owner) -> {
    final tool = tape(scene);
    final top = faceTo(part, Vector.Z());
    check(tool.guideInferenceTargets().length == 0, "no guides at first");
    // Off the edge along X, dragged inward and then typed.
    check(tool.beginGuide(look(tool, Vec3(15.0, 0.1, 10.0), DOWN, top)), "a guide starts on an edge");
    check(tool.dragGuide(Vec3(15.0, 12.3, 500.0), DOWN, top, 0.5), "the guide follows");
    check(tool.typeGuideDistance("15mm"), "15mm is a distance");
    final along = tool.finishGuide() ?? throw Exception("No guide");
    near(along.origin.y, 15.0, "the guide lies inside the plate");
    near(Math.abs(along.direction.x), 1.0, "the guide runs along the edge");
    check(!tool.typeGuideDistance("soon"), "a word is no distance");
    // Off the edge along Y.
    check(tool.beginGuide(look(tool, Vec3(0.1, 10.0, 10.0), DOWN, top)), "a second guide starts");
    _ = tool.dragGuide(Vec3(18.0, 10.0, 500.0), DOWN, top, 0.5);
    check(tool.typeGuideDistance("20"), "a bare number is in the part's unit");
    _ = tool.finishGuide();
    check(tool.guides.length == 2, "two guides");
    function hasVertex(targets:Array<SnapFeature>, at:Vec3):Bool return targets.exists(target -> switch target {
      case Vertex(p): p.distanceTo(at) < 1e-9;
      default: false;
    });
    check(hasVertex(tool.guideInferenceTargets(), Vec3(20.0, 15.0, 10.0)), "the guides cross at a vertex");
    check(hasVertex(tool.guideInferenceTargets(), Vec3(20.0, 0.0, 10.0)), "a guide crosses the edge at a vertex");
    check(hasVertex(tool.guideInferenceTargets(0.001), Vec3(0.02, 0.015, 0.01)), "targets in metres");
    near(look(tool, Vec3(20.2, 15.1, 10.0), DOWN, top).point.x, 20.0, "the tape snaps to the crossing");
    check(PartTapeMeasureTool.targetsOf(scene).length == tool.guideInferenceTargets().length, "other tools see them");

    // Off the top face, by keyboard; Enter takes the distance and Enter again writes the plane.
    final before = part.current.source;
    check(tool.beginGuide(look(tool, Vec3(45.0, 12.0, 10.0), DOWN, top)), "a guide starts on a face");
    check(tool.setGuideOffset(4.0) && tool.key(UiKey.Value2, UiModifier.empty())
      && tool.key(UiKey.Value5, UiModifier.empty()) && tool.key(UiKey.Enter, UiModifier.empty()),
      "a typed plane distance");
    check(tool.guides.length == 3 && tool.canCommitDatumPlane(), "the plane guide waits");
    check(value(tool.commitGuideDatumPlane(), "datum plane"), "the datum plane is written");
    check(part.current.source.contains("datumPlane") && part.current.source.contains("offset = 25mm"),
      'an offset plane:\n${part.current.source}');
    final plane = part.current.partDocument?.datumPlane("dp1");
    near(plane?.origin?.z, 35.0, "the plane's height");
    check(tool.guides.length == 2, "the plane replaces its guide");
    check(owner.undo() && part.current.source == before && !owner.canUndo, "one undo takes the plane away");
    tool.clearGuides();
    check(tool.guides.length == 0 && tool.guideInferenceTargets().length == 0, "guides are cleared");
  });

  static function density(source:String):Float {
    final blueprint = value(value(PurePartComponent.describe("painted", source), "component").build(Map()),
      "blueprint");
    return AssemblyMassEvaluator.densityKgM3(blueprint, Map(), 1.0);
  }

  static function dropper():Void withPart(PLATE, (part, scene, owner) -> {
    final tool = PartMaterialDropper.of(scene) ?? throw Exception("No dropper");
    check(tool.begin(), "the dropper starts");
    final all = tool.swatches();
    check(all.length == materia.material.MaterialLibrary.all().length && all.length > 40, "every library material");
    for (category in PartMaterialDropper.categories()) check(tool.swatches(category).length > 0, 'some $category');
    final expected = [
      "aluminium" => "Metal",
      "stainless-304" => "Metal",
      "abs-black" => "Plastic",
      "carbon-fiber" => "Composite",
      "mdf" => "Wood",
      "rubber" => "Elastomer"
    ];
    for (id => category in expected) {
      check(tool.swatches(category).exists(item -> item.id == id), '$id is $category');
      check(!tool.swatches(category == "Metal" ? "Plastic" : "Metal").exists(item -> item.id == id), '$id only there');
    }
    final titanium = tool.swatches(null, "titanium");
    check(titanium.length == 1 && titanium[0].metallic > 0.5 && titanium[0].density > 4000.0, "a query finds titanium");
    check(tool.swatches("Plastic", "titanium").length == 0, "a query stays within its category");
    check(tool.swatches(null, "aluminum_6061").exists(item -> item.id == "aluminium"), "a query knows trade names");

    check(PartMaterialDropper.sampleMaterialFromPart(part) == null, "no material at first");
    final before = part.current.source;
    same(value(PartMaterialDropper.applyToPart(part, "aluminum_6061"), "aluminium"), "aluminium", "the ID written");
    same(part.current.partDocument?.part?.material, "aluminium", "the part's material");
    near(density(part.current.source), 2700.0, "aluminium density");
    same(PartMaterialDropper.sampleMaterialFromPart(part), "aluminium", "the eyedropper");
    final painted = part.current.source;
    same(value(PartMaterialDropper.applyToPart(part, "steel_304"), "steel"), "stainless-304", "the ID written");
    near(density(part.current.source), 8000.0, "stainless density");
    check(owner.undo() && part.current.source == painted, "one undo takes the steel off");
    check(owner.undo() && part.current.source == before && !owner.canUndo, "one more takes the aluminium off");
    check(!PartMaterialDropper.applyToPart(part, "unobtainium").isOk() && !owner.canUndo, "an unknown material");

    check(tool.choose("brass").isOk() && tool.click(faceTo(part, Vector.Z()), false), "a click paints");
    same(PartMaterialDropper.sampleMaterialFromPart(part), "brass", "the clicked material");
    _ = tool.choose("copper");
    check(tool.click(faceTo(part, Vector.Z()), true), "Alt-click picks up");
    same(tool.activeId, "brass", "the picked-up material");
    check(!tool.click(-1, false), "a click beside the part");
  });

  static function bodies():Void withPart(TWO_BODIES, (part, _, owner) -> {
    final before = part.current.source;
    function material(name:String):Null<String> return PartMaterialDropper.sampleMaterialFromPart(part, name);
    same(material("lid"), "brass", "the lid's own material");
    same(material("base"), "abs-black", "the base follows the part");
    check(PartMaterialDropper.applyToPart(part, "aluminum_6061", "lid").isOk(), "the lid is painted");
    same(material("lid"), "aluminium", "the lid's new material");
    same(material("base"), "abs-black", "the base keeps its material");
    check(PartMaterialDropper.applyToPart(part, "steel_304", "base").isOk(), "the base is painted");
    same(material("base"), "stainless-304", "the base's new material");
    same(material("lid"), "aluminium", "the lid keeps its material");
    same(part.current.partDocument?.part?.material, "abs-black", "the part keeps its material");
    near(materia.material.MaterialLibrary.densityKgPerM3(material("base")), 8000.0, "the base's density");
    check(!PartMaterialDropper.applyToPart(part, "brass", "handle").isOk(), "an unknown body");
    check(owner.undo() && owner.undo() && part.current.source == before && !owner.canUndo, "one undo for each body");
  });

  static function only(handles:PartHandles):PartHandleSpec {
    final all = handles.activeHandles();
    check(all.length == 1, 'one handle, got ${all.length}');
    return all[0];
  }

  static inline final WIDTH:Float = 1000.0;
  static inline final HEIGHT:Float = 800.0;

  /** Drags the open handle's tip by the screen distance of `mm` along its axis. */
  static function dragBy(handles:PartHandles, mm:Float, commit:Bool):Void {
    final camera = PerspectiveCamera();
    camera.setTarget(0.03, 0.02, 0.005, 0.4);
    final spec = only(handles);
    final o = spec.origin;
    final a = spec.axis;
    function at(along:Float):{x:Float, y:Float} {
      final p = camera.project(o[0] + a[0] * along, o[1] + a[1] * along, o[2] + a[2] * along, WIDTH, HEIGHT)
        ?? throw Exception("The handle is out of view");
      return {x: p.x, y: p.y};
    }
    final from = at(0.0);
    final near = at(0.001);
    final length = Math.sqrt((near.x - from.x) * (near.x - from.x) + (near.y - from.y) * (near.y - from.y));
    final gripX = from.x + (near.x - from.x) / length * 50.0;
    final gripY = from.y + (near.y - from.y) / length * 50.0;
    check(handles.begin(camera, WIDTH, HEIGHT, gripX, gripY), 'the ${spec.label} handle is grabbed');
    final to = at(mm * 0.001);
    handles.move(to.x - from.x, to.y - from.y);
    if (commit) handles.finish(true);
  }

  static function pushPullHandle():Void withPart(PLATE, (part, scene, owner) -> {
    final handles = PartHandles(part, scene);
    defer handles.dispose();
    scene.pick(faceTo(part, Vector.Z()));
    final whole = solid(part).volume();
    final area = 2400.0 - Math.PI * 25.0;
    check(part.beginPushPull(), "push/pull opens");
    final spec = only(handles);
    near(spec.origin[0], 0.03, "the handle stands at the middle of the face", 1e-9);
    near(spec.origin[1], 0.02, "the handle stands at the middle of the face", 1e-9);
    near(spec.origin[2], 0.01, "the handle stands on the face", 1e-9);
    near(spec.axis[2], 1.0, "the handle points along the normal");
    dragBy(handles, 8.0, false);
    final dragged = part.pushPullDraft?.signedDistanceMm ?? 0.0;
    near(dragged, 8.0, "the drag moves the face", 1.5);
    check(part.fastPreviewActive, "a drag previews on Manifold");
    near(scene.meshVolumeMm3(), whole + dragged * area, "the preview shows the pad", 100.0);
    check(handles.typeValue(UiKey.Value1) && handles.typeValue(UiKey.Value2), "typing during a drag");
    near(part.pushPullDraft?.signedDistanceMm, 12.0, "the typed distance");
    handles.finish(true);
    check(!part.fastPreviewActive, "a release previews exactly");
    same(PartContextPopover.liveStatus(part), "Push/Pull +12.0 mm (Pad)", "pad status");
    check(!only(handles).apply(-10.0, false, true), "cutting the whole plate away is refused");
    same(PartContextPopover.liveStatus(part), "Push/Pull -10.0 mm (Through Cut)", "through cut status");
    check(only(handles).apply(0.0, false, false), "back to nothing");
    near(scene.meshVolumeMm3(), whole, "the plate is whole again", 20.0);
    check(only(handles).apply(5.0, false, true), "a push");
    check(handles.flipHandle(), "the handle flips");
    near(part.pushPullDraft?.signedDistanceMm, -5.0, "the flipped distance");
    check(handles.beginInlineEdit() && handles.typeInlineKey(UiKey.Backspace), "a click on the value edits it");
    handles.cancelInline();
    check(only(handles).apply(-2.5, false, false) && part.applyFeature().isOk(), "a pocket is applied");
    near(solid(part).volume(), whole - 2.5 * area, "the pocket's volume", 1e-2);
    check(owner.undo() && !owner.canUndo, "one undo takes the pocket away");
  });

  static function flushDrag():Void withPart(PLATE, (part, scene, _) -> {
    final handles = PartHandles(part, scene);
    defer handles.dispose();
    scene.pick(faceTo(part, Vector.Z()));
    check(part.beginPushPull(), "push/pull opens");
    final follow = only(handles).follow ?? throw Exception("The handle does not follow the pointer");
    function ray(z:Float, candidates:Array<SnapFeature>):PartDragRay return PartDragRay(origin: Vec3(30.0, -500.0, z),
      dir: Vec3(0.0, 1.0, 0.0),
      startOrigin: Vec3(30.0, -500.0, 13.0),
      startDir: Vec3(0.0, 1.0, 0.0),
      startValue: 0.0,
      candidates:,
      toleranceMm: 0.5,
      gridMm: 0.1);
    near(follow(ray(20.0, [])), 7.0, "a drag is measured from where the arrow was grabbed");
    near(follow(ray(24.7, [Vertex(Vec3(30.0, 90.0, 25.0))])), 15.0, "a drag stops flush with a corner");
    same(PartContextPopover.liveStatus(part), "Push/Pull +15.0 mm (Pad, Flush)", "flush status");
    near(follow(ray(12.0, [Vertex(Vec3(0.0, 0.0, 10.0))])), -1.0, "the face's own corners do not hold it");
    part.cancelFeature();
  });

  static function faceOffsetHandle():Void withPart(PLATE, (part, scene, owner) -> {
    final handles = PartHandles(part, scene);
    defer handles.dispose();
    scene.pick(faceTo(part, Vector.Z()));
    check(part.beginFaceOffset(), "face offset opens");
    final spec = only(handles);
    near(Math.abs(spec.axis[1]), 1.0, "the handle points out of a long side");
    near(spec.origin[2], 0.01, "the handle lies on the face", 1e-9);
    dragBy(handles, -3.0, false);
    near(part.faceOffsetDraft?.signedOffsetMm, -3.0, "the drag moves the outline in", 0.6);
    check(part.fastPreviewActive, "a drag previews on Manifold");
    check(handles.typeValue(UiKey.Value2), "typing during a drag");
    near(part.faceOffsetDraft?.signedOffsetMm, -2.0, "a typed offset goes the way of the drag");
    same(PartContextPopover.liveStatus(part), "Face Offset -2.0 mm", "offset status");
    handles.finish(true);
    check(only(handles).apply(2.0, false, false), "an outward offset");
    near(part.faceOffsetDraft?.signedOffsetMm, 2.0, "outward");
    check(only(handles).apply(-2.0, false, false) && part.applyFeature().isOk(), "the offset is applied");
    check(part.current.source.contains("Face offset"), "the offset's sketch is written");
    check(owner.undo() && !owner.canUndo, "one undo takes it away");
  });

  /** A drag meshes circles with 20 segments, and a release with the full number. */
  static function lodPreview():Void {
    final op = CadKit.FeatureOp();
    op.set_opcode(PreparedManifoldGraph.OP_CYLINDER);
    op.set_target(PreparedManifoldGraph.NO_INPUT);
    op.set_tool(PreparedManifoldGraph.NO_INPUT);
    op.set_b(materia.cad.Geometry.vec3(0.0, 0.0, 1.0));
    op.set_p0(0.0);
    op.set_p1(10.0);
    op.set_p2(5.0);
    final graph = PreparedManifoldGraph({
      componentId: "lod",
      version: "1",
      hash: "lod",
      ops: [op],
      idToOpIndex: ["cylinder" => 0],
      profileXy: [],
      profileLoops: [],
      pathXyz: [],
      inputMeshXyz: [],
      inputMeshIndices: [],
      outputOpIndex: 0,
      flags: 0
    });
    function prism(segments:Int):Float return segments * 0.5 * 25.0 * Math.sin(2.0 * Math.PI / segments) * 10.0;
    near(value(graph.executePreview(), "preview").volume, prism(PreparedManifoldGraph.LOD_PREVIEW_SEGMENTS),
      "20 segments while dragging", 0.1);
    near(value(graph.execute(), "full").volume, prism(64), "64 segments otherwise", 0.1);
  }

  static inline final BLOCK:String = 'part "Tag" #tag {\n  length_unit = "mm"\n'
    + '  block "Base" #b1 { x = 60mm y = 40mm z = 10mm align = ["min", "min", "min"] }\n}\n';

  static function protractorMath():Void withPart(BLOCK, (part, scene, owner) -> {
    near(PartProtractorTool.parseAngle("45"), 45.0, "degrees");
    near(PartProtractorTool.parseAngle("-30deg"), -30.0, "negative degrees");
    near(PartProtractorTool.parseAngle("-15.5"), -15.5, "a decimal");
    near(PartProtractorTool.parseAngle("1:2"), 26.565051, "a 1:2 slope", 1e-5);
    near(PartProtractorTool.parseAngle("3:4"), 36.869898, "a 3:4 slope", 1e-5);
    near(PartProtractorTool.parseAngle("1:1"), 45.0, "a 1:1 slope");
    for (bad in ["25mm", "soon", "1:", "0:0", "1:2:3"]) check(PartProtractorTool.parseAngle(bad) == null, 'no "$bad"');
    same(PartProtractorTool.format(30.0), "30.0° · 1:1.73", "angle and slope");
    same(PartProtractorTool.format(45.0), "45.0°", "45 degrees");
    final repeated = PartProtractorTool.arrayAngles(VcbRepeat(5), 10.0);
    check(repeated.length == 5 && Math.abs(repeated[4] - 40.0) < 1e-9, "*5 repeats the angle");
    final divided = PartProtractorTool.arrayAngles(VcbDivide(5), 40.0);
    check(divided.length == 5 && Math.abs(divided[1] - 10.0) < 1e-9 && Math.abs(divided[4] - 40.0) < 1e-9,
      "/5 divides the angle");

    final tool = PartProtractorTool.of(scene) ?? throw Exception("No protractor");
    check(tool.begin() && tool.engaged, "the protractor starts");
    tool.hoverPlane(faceTo(part, Vector.Z()));
    tool.placePivot(Vec3(0.0, 0.0, 10.0));
    check(tool.setArm(Vec3(1.0, 0.0, 0.0)), "the arm is set");
    near(tool.angleTo(Vec3(5.0, 5.0, 10.0)), 45.0, "the swept angle");
    for (key in [UiKey.Value4, UiKey.Value5, UiKey.Enter]) check(tool.key(key, UiModifier.empty()), "typing");
    near(tool.angleDeg, 45.0, "the typed angle");
    check(tool.guides.length == 1, "one guide");
    check(tool.guideInferenceTargets().exists(target -> switch target {
      case Vertex(p): p.distanceTo(Vec3(40.0, 40.0, 10.0)) < 1e-6;
      default: false;
    }), "the guide ray crosses the far edge");
    check(PartTapeMeasureTool.targetsOf(scene).length == tool.guideInferenceTargets().length, "other tools see it");
    check(tool.typeValue("10") && tool.typeValue("/5"), "an angle, divided");
    check(tool.guides.length == 4 && Math.abs(tool.guides[0].angleDeg - 2.5) < 1e-9, "four guides past the arm");
    check(tool.typeValue("*5") && tool.guides.length == 4, "a count replaces the guides");
    check(tool.typeValue("30"), "back to one angle");

    final before = part.current.source;
    check(tool.key(UiKey.Enter, UiModifier.empty()), "Enter writes the plane");
    check(part.current.source.contains("datumPlane") && part.current.source.contains("threePoint"),
      'an angled plane:\n${part.current.source}');
    final plane = part.current.partDocument?.datumPlane("dp1") ?? throw Exception("No plane");
    near(Math.abs(plane.normal.x), 0.5, "tilted by the angle", 1e-5);
    near(Math.abs(plane.normal.y), Math.sqrt(3.0) / 2.0, "tilted by the angle", 1e-5);
    near(plane.origin.z, 10.0, "through the pivot");
    check(owner.undo() && part.current.source == before && !owner.canUndo, "one undo takes the plane away");

    final volume = solid(part).volume();
    tool.placePivot(Vec3(0.0, 0.0, 10.0));
    check(tool.setArm(Vec3(1.0, 0.0, 0.0)) && tool.setAngle(90.0), "a sweep");
    check(tool.commitPattern(VcbRepeat(3)).isOk(), "a circular pattern: " + tool.message);
    check(part.current.source.contains("circularPattern") && part.current.source.contains("datumAxis"),
      "the pattern is written");
    near(solid(part).volume(), 3.0 * volume, "three copies", 1e-3);
    check(owner.undo() && part.current.source == before && !owner.canUndo, "one undo takes the pattern away");
  });

  /** Writes lettering `depthMm` deep on the top face and checks the solid it leaves. */
  static function letter(label:String, depthMm:Float):Void withPart(BLOCK, (part, scene, owner) -> {
    final before = part.current.source;
    final volume = solid(part).volume();
    scene.pick(faceTo(part, Vector.Z()));
    check(part.beginEmbossText(), "lettering opens");
    final draft = part.embossDraft ?? throw Exception("No lettering draft");
    draft.label = label;
    draft.setDepth(depthMm);
    check(part.previewFeature() && part.applyFeature().isOk(), 'lettering applies: ${part.sketchMessage}');
    final shape = solid(part);
    final changed = shape.volume() - volume;
    check(changed * depthMm > 0.0 && Math.abs(changed) > 1.0, '$label changes the volume by $changed');
    check(shape.subshapeCount(CadKit.ShapeKind.Solid) == 1, "one solid");
    check(CadKit.shapeValidChecked(shape.borrowHandle()) != 0, "a watertight solid");
    final reopened = value(DocumentHxon.parse(part.current.source), "reopen");
    defer reopened.close();
    near(reopened.result().volume(), shape.volume(), "the same solid after a round trip", 1e-3);
    check(owner.undo() && part.current.source == before && !owner.canUndo, "one undo takes the lettering away");
  });

  static function emboss():Void letter("REV A", 1.0);

  static function engrave():Void letter("M6", -0.8);

  public static function run():Void {
    final failures:Array<String> = [];
    for (label => body in [
      "caliper" => caliper,
      "slope" => slope,
      "guides" => guides,
      "dropper" => dropper,
      "bodies" => bodies,
      "push/pull handle" => pushPullHandle,
      "flush drag" => flushDrag,
      "face offset handle" => faceOffsetHandle,
      "LOD preview" => lodPreview,
      "protractor" => protractorMath,
      "emboss" => emboss,
      "engrave" => engrave
    ]) {
      try group(label, body) catch (failure:Exception) failures.push('$label: ${failure.message}');
    }
    if (failures.length > 0) throw Exception(failures.join("\n"));
  }
}
