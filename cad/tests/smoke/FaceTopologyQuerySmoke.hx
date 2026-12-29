import haxeon.ui.editing.EditorDocument;
import materia.cad.Shape;
import materia.cad.parametric.FaceTopologyQuery;
import materia.cad.parametric.ShapeSnapIndex;
import materia.cad.ui.HxonDocumentSession;
import materia.cad.ui.HxonPartProject;
import materia.cad.ui.PartContextPopover;
import materia.cad.ui.PartFaceOffsetDraft;
import materia.cad.ui.PartFeatureDraft.PartFeatureInput;
import materia.cad.ui.PartPushPullDraft;
import materia.spatial.SpatialInference3D.SnapFeature;
import materia.spatial.Transform3;
import materia.spatial.Vec2;
import materia.spatial.Vec3;
import std.collections.ReadonlyArray;

/**
 * Track S-2: planar face profiles, wall thickness and 2D offsets from `FaceTopologyQuery`, and the push/pull and face offset
 * drafts built on them, each committed to `.part.hxon`, reopened and measured, with no native handle left behind.
 */
class FaceTopologyQuerySmoke {
  static function check(condition:Bool, label:String):Void {
    if (!condition) throw Exception('FaceTopologyQuerySmoke failed: $label');
  }

  static function near(actual:Null<Float>, expected:Float, label:String, tolerance:Float = 1e-4):Void {
    if (actual == null || !Math.isFinite(actual) || Math.abs(actual - expected) > tolerance)
      throw Exception('FaceTopologyQuerySmoke failed: $label (expected $expected, got $actual)');
  }

  static function group(label:String, body:() -> Void):Void {
    final before = CadKit.resourceCountsGetChecked();
    body();
    final after = CadKit.resourceCountsGetChecked();
    check(after.get_shapeCount() == before.get_shapeCount(),
      '$label leaked shapes (${before.get_shapeCount()} -> ${after.get_shapeCount()})');
    check(after.get_meshCount() == before.get_meshCount(), '$label leaked meshes');
    check(after.get_operationCount() == before.get_operationCount(), '$label leaked operations');
  }

  static function open(source:String):HxonDocumentSession return switch HxonDocumentSession.openPart(source) {
    case Ok(session): session;
    case Err(reason): throw Exception('$reason in\n$source');
  };

  static function solid(session:HxonDocumentSession):Shape
    return (session.partDocument ?? throw Exception("Missing part")).result();

  static function value<T>(result:Result<T, String>, label:String):T return switch result {
    case Ok(found): found;
    case Err(reason): throw Exception('FaceTopologyQuerySmoke failed: $label: $reason');
  };

  static function refused<T>(result:Result<T, String>, label:String):Void
    check(!result.isOk(), '$label should be refused');

  /** The flat face whose outward normal is ±Z and whose centre is at height `z`. */
  static function faceAt(shape:Shape, z:Float, up:Bool = true):Int {
    for (index in 0...shape.subshapeCount(CadKit.ShapeKind.Face)) {
      final face = shape.subshape(CadKit.ShapeKind.Face, index);
      defer face.close();
      if (face.surfaceKind() != CadKit.SurfaceKind.Plane) continue;
      if (face.faceNormal().get_z() * (up ? 1.0 : -1.0) > 0.999 && Math.abs(face.center().get_z() - z) < 1e-6)
        return index;
    }
    throw Exception('No flat face at z = $z');
  }

  static function profile(shape:Shape, index:Int):FaceProfileInfo
    return value(FaceTopologyQuery.extractFaceProfile(shape, ByIndex(index)), 'profile of face $index');

  /** The source `draft` commits, reopened and handed to `use`. */
  static function commit(session:HxonDocumentSession, draft:PartFeatureInput, label:String,
      use:(HxonDocumentSession, String) -> Void):Void {
    final before = session.source;
    final source = value(draft.candidate(session.partDocument ?? throw Exception("Missing part")), label);
    check(session.source == before, '$label leaves the open document alone');
    final saved = open(source);
    defer saved.dispose();
    check(CadKit.shapeValidChecked(solid(saved).borrowHandle()) != 0, '$label makes a valid solid');
    use(saved, source);
  }

  static function volume(session:HxonDocumentSession, draft:PartFeatureInput, expected:Float, label:String,
      ?contains:ReadonlyArray<String>):Void {
    commit(session, draft, label, (saved, source) -> {
      near(solid(saved).volume(), expected, '$label volume', 1e-2);
      for (text in contains ?? []) check(source.contains(text), '$label writes `$text`:\n$source');
    });
  }

  static inline final PLATE:String = 'part "Plate" #plate {\n  length_unit = "mm"\n'
    + '  // keep this comment\n'
    + '  block "Base" #b1 { x = 60mm y = 40mm z = 10mm align = ["min", "min", "min"] }\n'
    + '  hole "Bore" #h1 { target = "b1" face_axis = [0, 0, 1] x = 10mm y = 5mm diameter = 8mm through_all = true }\n}\n';

  static inline final TWO_STEPS:String = 'part "Steps" #steps {\n  length_unit = "mm"\n'
    + '  block "Base" #b1 { x = 60mm y = 40mm z = 10mm align = ["min", "min", "min"] }\n'
    + '  sketch "Foot" #s1 { profile = "rectangle" width = 20mm height = 20mm x = 15mm y = 20mm z = 10mm }\n'
    + '  extrude "Boss" #x1 { source = "s1" target = "b1" operation = "fuse" amount = 15mm }\n}\n';

  static function plateProfile():Void {
    final session = open(PLATE);
    defer session.dispose();
    final shape = solid(session);
    final index = faceAt(shape, 10.0);
    final top = profile(shape, index);
    near(top.oppositeFaceDistanceMm, 10.0, "plate wall thickness");
    check(top.clearBeyondOpposite, "nothing lies below the plate");
    near(top.areaMm2, 2400.0 - Math.PI * 16.0, "plate face area", 1e-3);
    check(top.outer.edges.length == 4 && !top.outer.edges.exists(edge -> !edge.curve.match(LineEdge)),
      "outer loop is four lines");
    near(FaceTopologyQuery.signedArea(top.outer.points), 2400.0, "outer loop runs counterclockwise");
    check(top.holes.length == 1 && top.holes[0].edges.length == 1, "one hole loop of one circle");
    switch top.holes[0].edges[0].curve {
      case CircleEdge(_, radius): near(radius, 4.0, "hole radius");
      case other: throw Exception('Expected a circle, got $other');
    }
    check(top.isExact && !top.outer.edges.exists(edge -> edge.elementName == null), "edges carry persistent names");
    near(top.normal.z, 1.0, "outward normal");
    near(top.toWorld(top.outer.points[0]).z, 10.0, "loop lies on the face");
    final name = top.elementName ?? throw Exception("The top face has no persistent name");
    final named = value(FaceTopologyQuery.extractFaceProfile(shape, ByName(name)), "profile by name");
    check(named.faceIndex == index && named.elementName == name, "name and index pick one face");
    near(FaceTopologyQuery.findOppositeFaceDistance(shape, ByIndex(faceAt(shape, 0.0, false))), 10.0,
      "thickness seen from below");
    refused(FaceTopologyQuery.extractFaceProfile(shape, ByName("no such face")), "an unknown face name");
    refused(FaceTopologyQuery.extractFaceProfile(shape, ByIndex(999)), "an unknown face index");
    for (at in 0...shape.subshapeCount(CadKit.ShapeKind.Face)) {
      final face = shape.subshape(CadKit.ShapeKind.Face, at);
      defer face.close();
      if (face.surfaceKind() != CadKit.SurfaceKind.Plane)
        refused(FaceTopologyQuery.extractFaceProfile(shape, ByIndex(at)), "a curved face");
    }
  }

  static function steppedPlate():Void {
    final session = open(TWO_STEPS);
    defer session.dispose();
    final shape = solid(session);
    near(profile(shape, faceAt(shape, 25.0)).oppositeFaceDistanceMm, 25.0, "thickness under the boss");
    near(profile(shape, faceAt(shape, 10.0)).oppositeFaceDistanceMm, 10.0, "thickness beside the boss");
    final scaled = value(FaceTopologyQuery.extractFaceProfile(shape, ByIndex(faceAt(shape, 25.0)), {mmPerUnit: 25.4}),
      "profile in inches");
    near(scaled.oppositeFaceDistanceMm, 635.0, "thickness in other units");
    near(scaled.areaMm2, 400.0 * 25.4 * 25.4, "area in other units", 1e-2);
  }

  static function polygonOffsets():Void {
    final box = [Vec2(0.0, 0.0), Vec2(40.0, 0.0), Vec2(40.0, 20.0), Vec2(0.0, 20.0)];
    function area(points:ReadonlyArray<Vec2>, offset:Float, label:String):Float
      return FaceTopologyQuery.signedArea(value(FaceTopologyQuery.offsetPolygon2D(points, offset), label));
    near(area(box, -3.0, "box inward"), 34.0 * 14.0, "box inward area", 1e-9);
    near(area(box, 3.0, "box outward"), 46.0 * 26.0, "box outward area", 1e-9);
    final clockwise = box.copy();
    clockwise.reverse();
    near(area(clockwise, -3.0, "clockwise inward"), -34.0 * 14.0, "clockwise loops keep their direction", 1e-9);
    refused(FaceTopologyQuery.offsetPolygon2D(box, -10.0), "a box offset to nothing");
    refused(FaceTopologyQuery.offsetPolygon2D(box, -25.0), "a box offset inside out");
    final angle = [
      Vec2(0.0, 0.0),
      Vec2(30.0, 0.0),
      Vec2(30.0, 10.0),
      Vec2(10.0, 10.0),
      Vec2(10.0, 30.0),
      Vec2(0.0, 30.0)
    ];
    near(area(angle, -2.0, "L inward"), 26.0 * 6.0 + 6.0 * 20.0, "L inward area", 1e-9);
    near(area(angle, 2.0, "L outward"), 34.0 * 14.0 + 14.0 * 20.0, "L outward area", 1e-9);
    refused(FaceTopologyQuery.offsetPolygon2D(angle, -5.0), "an L offset past its arms");
    // A slot mouth narrower than twice the offset closes up without any edge turning over.
    final slot = [
      Vec2(0.0, 0.0),
      Vec2(30.0, 0.0),
      Vec2(30.0, 30.0),
      Vec2(16.0, 30.0),
      Vec2(16.0, 20.0),
      Vec2(20.0, 20.0),
      Vec2(20.0, 10.0),
      Vec2(10.0, 10.0),
      Vec2(10.0, 20.0),
      Vec2(14.0, 20.0),
      Vec2(14.0, 30.0),
      Vec2(0.0, 30.0)
    ];
    check(FaceTopologyQuery.offsetPolygon2D(slot, 0.5).isOk(), "a slot keeps its mouth");
    refused(FaceTopologyQuery.offsetPolygon2D(slot, 1.5), "a slot whose mouth closes");
    final spike = value(FaceTopologyQuery.offsetPolygon2D([Vec2(0.0, 0.0), Vec2(100.0, 0.0), Vec2(0.0, 5.0)], 1.0),
      "sharp corner");
    check(spike.length == 4, "a sharp outward corner is bevelled");
    near(FaceTopologyQuery.signedDistance(box, Vec2(5.0, 10.0)), -5.0, "distance inside");
    near(FaceTopologyQuery.signedDistance(box, Vec2(43.0, 24.0)), 5.0, "distance outside");
  }

  /** A ray travelling along +Y through `at`. */
  static function drag(draft:PartPushPullDraft, z:Float, ?candidates:ReadonlyArray<SnapFeature>):Void
    draft.updateFromDragRay(Vec3(30.0, -500.0, z), Vec3(0.0, 1.0, 0.0), candidates ?? [], 0.5);

  static function pushPull():Void {
    final session = open(PLATE);
    defer session.dispose();
    final shape = solid(session);
    final face = 2400.0 - Math.PI * 16.0;
    final whole = shape.volume();
    final draft = value(PartPushPullDraft.open(session, faceAt(shape, 10.0)), "push/pull");
    refused(draft.candidate(session.partDocument ?? throw Exception("Missing part")), "a push/pull at rest");
    drag(draft, 17.0);
    near(draft.signedDistanceMm, 7.0, "outward drag");
    check(!draft.throughAll && draft.snapCue == null && draft.edit == null, "a free outward drag adds a pad");
    volume(session, draft, whole + 7.0 * face, "pad", [
      "// keep this comment",
      'operation = "pad"',
      "amount = 7",
      "face_name = ",
      "projectEdge #"
    ]);
    drag(draft, 6.0);
    volume(session, draft, whole - 4.0 * face, "pocket", ['operation = "pocket"', "amount = 4"]);
    drag(draft, 24.6, [SnapFeature.Vertex(Vec3(30.0, 90.0, 25.0))]);
    near(draft.signedDistanceMm, 15.0, "flush to a hovered corner", 1e-9);
    check(draft.snapCue == "Flush", "a flush drag says so");
    drag(draft, 1.5);
    check(draft.throughAll && draft.snapCue == "Through Cut", "a cut that nearly reaches the far side goes through");
    near(draft.signedDistanceMm, -10.0, "a through cut stops at the far side", 1e-9);
    refused(draft.candidate(session.partDocument ?? throw Exception("Missing part")), "cutting the whole part away");
    drag(draft, 1.5, [SnapFeature.Vertex(Vec3(30.0, 90.0, 1.5))]);
    check(!draft.throughAll && draft.snapCue == "Flush", "an exact flush height wins over the through cut");
    check(draft.typeDistance("-9mm") && !draft.throughAll, "a typed depth is exact");
    check(draft.typeDistance("-1cm") && draft.throughAll, "a typed depth of the full wall goes through");
    check(draft.typeDistance("2") && !draft.throughAll && !draft.typeDistance("*5"), "typed distances are lengths");
    near(draft.signedDistanceMm, 2.0, "typed distance");
  }

  static function throughCuts():Void {
    final session = open(TWO_STEPS);
    defer session.dispose();
    final draft = value(PartPushPullDraft.open(session, faceAt(solid(session), 25.0)), "boss push/pull");
    drag(draft, -3.0);
    check(draft.throughAll, "dragging past the far side goes through");
    volume(session, draft, 24000.0 - 400.0 * 10.0, "through cut", ["through_all = true", 'operation = "pocket"']);

    // A channel: cutting through its top flange must not touch the bottom one.
    final channel = open('part "Channel" #ch {\n  length_unit = "mm"\n'
      + '  block "Body" #b1 { x = 60mm y = 40mm z = 30mm align = ["min", "min", "min"] }\n'
      + '  sketch "Slot" #s1 { profile = "rectangle" plane = "XZ" width = 60mm height = 20mm x = 40mm y = 50mm z = 15mm }\n'
      + '  extrude "Gap" #x1 { source = "s1" target = "b1" operation = "cut" direction = [0, -1, 0] amount = 60mm }\n'
      + '  sketch "Pin" #s2 { profile = "rectangle" width = 10mm height = 10mm x = 40mm y = 20mm z = 30mm }\n'
      + '  extrude "Boss" #x2 { source = "s2" target = "x1" operation = "fuse" amount = 5mm }\n}\n');
    defer channel.dispose();
    final whole = solid(channel).volume();
    final flange = value(PartPushPullDraft.open(channel, faceAt(solid(channel), 35.0)), "flange push/pull");
    near(flange.face.profile.oppositeFaceDistanceMm, 10.0, "flange thickness");
    check(!flange.face.profile.clearBeyondOpposite && flange.cutThrough(),
      "the lower flange lies behind the upper one");
    volume(channel, flange, whole - 1000.0, "one-wall cut", ["amount = 10"]);
  }

  static function editInPlace():Void {
    final session = open(PLATE);
    defer session.dispose();
    final shape = solid(session);
    final face = 2400.0 - Math.PI * 16.0;
    final whole = shape.volume();
    final first = value(PartPushPullDraft.open(session, faceAt(shape, 10.0)), "first pull");
    first.setDistance(7.0);
    commit(session, first, "first pull", (padded, source) -> {
      final again = value(PartPushPullDraft.open(padded, faceAt(solid(padded), 17.0)), "second pull");
      check(again.edit?.id == first.targetId && again.targetId == first.targetId, "the pad's own cap edits the pad");
      again.setDistance(3.0);
      check(again.editsInPlace, "a deeper pad stays one feature");
      volume(padded, again, whole + 10.0 * face, "deeper pad", ["amount = 10"]);
      again.setDistance(-3.0);
      commit(padded, again, "shallower pad", (edited, text) -> {
        near(solid(edited).volume(), whole + 4.0 * face, "shallower pad volume", 1e-2);
        check(text.split("extrude ").length == source.split("extrude ").length, "no second extrusion");
      });
      again.setDistance(-9.0);
      check(!again.editsInPlace && again.targetId != first.targetId, "pushing past the pad's base adds a pocket");
      volume(padded, again, whole - 2.0 * face, "pocket past the pad", ['operation = "pocket"', "amount = 9"]);
    });
    first.setDistance(-4.0);
    commit(session, first, "pocket", (cut, _) -> {
      final floor = value(PartPushPullDraft.open(cut, faceAt(solid(cut), 6.0)), "pocket floor");
      floor.setDistance(1.0);
      check(floor.editsInPlace, "a pocket floor edits its pocket");
      volume(cut, floor, whole - 3.0 * face, "shallower pocket", ["amount = 3"]);
    });
  }

  /** The outline is drawn on projected edges, so widening the base widens the pad with it. */
  static function associativity():Void {
    final session = open(PLATE);
    defer session.dispose();
    final draft = value(PartPushPullDraft.open(session, faceAt(solid(session), 10.0)), "push/pull");
    draft.setDistance(5.0);
    commit(session, draft, "pad", (_, source) -> {
      final wider = open(source.replace("x = 60mm", "x = 80mm"));
      defer wider.dispose();
      near(solid(wider).volume(), (3200.0 - Math.PI * 16.0) * 15.0, "the pad follows its base", 1e-2);
    });
  }

  static function faceOffset():Void {
    final session = open(PLATE);
    defer session.dispose();
    final doc = session.partDocument ?? throw Exception("Missing part");
    final whole = solid(session).volume();
    final draft = value(PartFaceOffsetDraft.open(session, faceAt(solid(session), 10.0)), "face offset");
    refused(draft.candidate(doc), "an offset at rest");
    check(draft.updateFromDragRay(Vec3(4.0, 20.0, 200.0), Vec3(0.0, 0.0, -1.0), [], 0.5), "drag inward");
    near(draft.signedOffsetMm, -4.0, "the outline follows the cursor inward");
    check(draft.updateFromDragRay(Vec3(63.0, 20.0, 200.0), Vec3(0.0, 0.0, -1.0), [], 0.5), "drag outward");
    near(draft.signedOffsetMm, 3.0, "the outline follows the cursor outward");
    check(!draft.typeOffset("-20") && draft.contour == null, "an offset that swallows the face is refused");
    refused(draft.candidate(doc), "a collapsed offset");
    check(draft.typeOffset("-2.5") && draft.contourWorld().length == 4, "typed offset");
    commit(session, draft, "face offset", (saved, source) -> {
      near(solid(saved).volume(), whole, "an offset sketch leaves the solid alone", 1e-6);
      final close = source.findLast("}") ?? throw "missing closing brace";
      final recess = source.slice(source.startIndex(), close)
        + '  extrude "Recess" #x9 { source = "${draft.id}" operation = "pocket" amount = 4mm }\n}\n';
      final walled = open(recess);
      defer walled.dispose();
      near(solid(walled).volume(), whole - (55.0 * 35.0 - Math.PI * 16.0) * 4.0, "recess with 2.5 mm walls", 1e-2);
    });
  }

  /** A filleted outline offsets to concentric arcs, not to facets. */
  static function roundedFaces():Void {
    final session = open('part "Rounded" #r {\n  length_unit = "mm"\n'
      + '  block "Base" #b1 { x = 60mm y = 40mm z = 10mm align = ["min", "min", "min"] }\n'
      + '  fillet "Corners" #r1 { source = "b1" radius = 6mm edge_geometry = "line" edge_parallel = [0, 0, 1] '
      + 'expected_count = 4 }\n}\n');
    defer session.dispose();
    final shape = solid(session);
    final top = faceAt(shape, 10.0);
    final area = 2400.0 - (4.0 - Math.PI) * 36.0;
    final pull = value(PartPushPullDraft.open(session, top), "rounded push/pull");
    check(pull.face.profile.outer.edges.length == 8, "four lines and four arcs");
    pull.setDistance(5.0);
    volume(session, pull, area * 15.0, "rounded pad", ["arc #"]);
    final offset = value(PartFaceOffsetDraft.open(session, top), "rounded offset");
    check(offset.typeOffset("-2mm"), "rounded inward offset");
    commit(session, offset, "rounded offset", (_, source) -> {
      final close = source.findLast("}") ?? throw "missing closing brace";
      final walled = open(source.slice(source.startIndex(), close)
        + '  extrude "Recess" #x9 { source = "${offset.id}" operation = "pocket" amount = 4mm }\n}\n');
      defer walled.dispose();
      near(solid(walled).volume(), area * 10.0 - (56.0 * 36.0 - (4.0 - Math.PI) * 16.0) * 4.0, "rounded recess", 1e-2);
    });
    check(!offset.typeOffset("-6mm"), "an offset that swallows the corner arcs is refused");
  }

  /** The path a click takes: context bar, 60 fps preview, commit, undo. */
  static function liveGesture():Void {
    final owner = EditorDocument("push-pull");
    final opened = HxonPartProject.openWith(PLATE, owner, (item, _, _) -> StubPartScene(item.id));
    final part = opened.part;
    final scene = opened.scene;
    defer part.close();
    final face = 2400.0 - Math.PI * 16.0;
    final whole = solid(part.current).volume();
    function act(id:String):Bool return PartContextPopover.execute(scene, id);
    function offered(id:String):Bool
      return PartContextPopover.describe(scene)?.actions?.exists(action -> action.id == id) == true;

    scene.pick(faceAt(solid(part.current), 10.0));
    final actions = PartContextPopover.describe(scene)?.actions ?? [];
    check(actions.length > 2 && actions[0].id == "push-pull" && actions[0].primary && actions[0].shortcut == "P"
      && actions.count(action -> action.primary) == 1, "Push / Pull is the one primary action of a flat face");
    check(act("push-pull") && part.pushPullDraft != null && offered("live-apply"), "Push / Pull opens its draft");
    final draft = part.pushPullDraft ?? throw Exception("Missing push/pull draft");
    check(!part.applyFeature().isOk() && part.pushPullDraft == draft, "a push/pull at rest commits nothing");
    draft.setDistance(5.0);
    check(part.previewFeatureFast() && part.fastPreviewActive, "first fast tick");
    near(scene.meshVolumeMm3(), whole + 5.0 * face, "fast pad preview", 60.0);
    final cold = part.fastTemplateHits;
    draft.setDistance(8.0);
    check(part.previewFeatureFast() && part.fastTemplateHits == cold + 1, "later ticks reuse the template");
    near(scene.meshVolumeMm3(), whole + 8.0 * face, "warm pad preview", 60.0);
    draft.setDistance(-4.0);
    check(part.previewFeatureFast(), "crossing the face previews a cut");
    near(scene.meshVolumeMm3(), whole - 4.0 * face, "fast pocket preview", 60.0);
    check(part.exactFallbackCount == 0, "no tick fell back to the exact kernel");
    check(act("live-decrease") && act("live-apply") && part.featureDraft == null, "step and apply");
    near(solid(part.current).volume(), whole - 5.0 * face, "committed pocket", 1e-2);
    check(owner.undo(), "undo");
    check(part.current.source == PLATE, "one undo restores the file exactly");

    scene.pick(faceAt(solid(part.current), 10.0));
    check(act("offset-face") && part.faceOffsetDraft?.typeOffset("-3") == true, "Offset face opens its draft");
    check(part.previewFeatureFast() && part.fastPreviewActive && scene.meshVolumeMm3() < whole,
      "the offset outline is marked on the preview");
    check(act("live-apply"), "apply the offset");
    near(solid(part.current).volume(), whole, "an offset leaves the solid alone", 1e-6);
    check(part.beginExtrusion("pocket"), "the offset sketch is ready to extrude");
    check(act("live-cancel") && part.featureDraft == null, "cancel");
  }

  /** Corners, midpoints, planes and the bore of the plate, where it stands and placed elsewhere. */
  static function snapIndex():Void {
    final session = open(PLATE);
    defer session.dispose();
    final index = ShapeSnapIndex(solid(session));
    final all = index.allFeatures();
    function has(from:ReadonlyArray<SnapFeature>, wanted:(SnapFeature) -> Bool, label:String):Void
      check(from.exists(wanted), 'the index offers $label');
    function at(p:Vec3, x:Float, y:Float, z:Float):Bool return p.distanceTo(Vec3(x, y, z)) < 1e-6;
    for (corner in 0...8) {
      final x = corner & 1 != 0 ? 60.0 : 0.0;
      final y = corner & 2 != 0 ? 40.0 : 0.0;
      final z = corner & 4 != 0 ? 10.0 : 0.0;
      has(all, feature -> switch feature {
        case Vertex(p): at(p, x, y, z);
        default: false;
      }, 'the corner $x, $y, $z');
    }
    has(all, feature -> switch feature {
      case EdgeMidpoint(p, _, _): at(p, 30.0, 0.0, 10.0);
      default: false;
    }, "an edge midpoint");
    check(all.count(feature -> feature.match(FacePlane(_, _, _))) == 6, "six flat faces");
    has(all, feature -> switch feature {
      case FacePlane(p, normal, _): Math.abs(p.z - 10.0) < 1e-6 && normal.z > 0.999;
      default: false;
    },
      "the top plane");
    has(all, feature -> switch feature {
      case ArcCenter(p, axis, radius): at(p, 40.0, 25.0, 5.0)
        && Math.abs(Math.abs(axis.z) - 1.0) < 1e-9 && Math.abs(radius - 4.0) < 1e-6;
      default: false;
    }, "the middle of the bore");
    final upper = index.face(faceAt(solid(session), 10.0)) ?? throw Exception("No top face");
    check(upper.edges.length == 5 && upper.edges.count(edge -> edge.straight) == 4, "four sides and a rim");
    check(index.featuresNear(upper.index).count(feature -> feature.match(Vertex(_))) == 8, "a rim has no corner");
    check(index.allFeatures().length == all.length, "features are read once");

    // A quarter turn about Z, then a shift.
    final placed = index.featuresInFrame(Transform3.axisAngle(0.0, 0.0, 1.0, Math.PI * 0.5)
      .compose(Transform3.fromTranslation(0.0, 0.0, 100.0)));
    check(placed.length == all.length, "a placed solid offers as much");
    has(placed, feature -> switch feature {
      case Vertex(p): at(p, -40.0, 60.0, 110.0);
      default: false;
    }, "a placed corner");
    has(placed, feature -> switch feature {
      case FacePlane(p, normal, _): Math.abs(p.y - 60.0) < 1e-6 && normal.y > 0.999;
      default: false;
    },
      "a turned plane");
    has(placed, feature -> switch feature {
      case ArcCenter(p, _, radius): at(p, -25.0, 40.0, 105.0)
        && Math.abs(radius - 4.0) < 1e-6;
      default: false;
    }, "a placed bore");

    final down = Vec3(0.0, 0.0, -1.0);
    function picked(x:Float, y:Float):Null<ShapeSnapIndex.SnapPick>
      return index.pickReference(Vec3(x, y, 100.0), down, 0.5);
    check(picked(0.1, 0.1)?.reference?.target == Point && picked(30.1, 0.1)?.cue?.kind == Midpoint,
      "points come first");
    check(picked(15.0, 0.1)?.reference?.target == Edge, "then edges");
    final rim = picked(44.1, 25.0)?.reference;
    check(rim?.target == Round, "a rim is round");
    near(rim?.radiusMm, 4.0, "rim radius");
    final flat = picked(20.0, 12.0)?.reference;
    check(flat?.target == Face && flat?.faceIndex == faceAt(solid(session), 10.0), "the ray finds the face itself");
    check(picked(42.0, 25.0) == null && index.pickFace(Vec3(40.0, 25.0, 100.0), down) == -1, "a bore is open");
    near(value(index.faceProfile(faceAt(solid(session), 10.0)), "profile").areaMm2, 2400.0 - Math.PI * 16.0,
      "the face outline", 1e-3);
  }

  /** `ticks` fast previews of one draft, each as big as the exact solid and all but the first reusing the parent. */
  static function dragged(label:String, source:String, begin:(HxonPartProject, StubPartScene) -> Bool,
      ticks:Array<(HxonPartProject) -> Void>, tolerance:Float = 0.01):Void {
    final opened = HxonPartProject.openWith(source, EditorDocument(label), (item, _, _) -> StubPartScene(item.id));
    final part = opened.part;
    defer part.close();
    check(begin(part, opened.scene), '$label opens (${part.sketchMessage})');
    final shown:Array<{volume:Float, source:String}> = [];
    for (tick in ticks) {
      tick(part);
      check(part.previewFeatureFast() && part.fastPreviewActive, '$label previews on Manifold (${part.sketchMessage})');
      shown.push({volume: opened.scene.meshVolumeMm3(), source: part.featureDraft?.validSource ?? ""});
    }
    check(part.featureDraft?.pending == false, '$label leaves nothing pending that would clear the cache');
    check(part.exactFallbackCount == 0, '$label never falls back');
    check(part.fastTemplateHits >= ticks.length - 1, '$label reused ${part.fastTemplateHits} of ${ticks.length} ticks');
    for (i in 0...shown.length) {
      final exact = open(shown[i].source);
      defer exact.dispose();
      final volume = solid(exact).volume();
      near(shown[i].volume, volume, '$label tick $i against the exact solid', volume * tolerance);
    }
    check(part.applyFeature().isOk(), '$label commits');
  }

  static function step(part:HxonPartProject, id:String):Bool
    return part.beginFeature(part.timeline.map(item -> item.id).indexOf(id));

  static function top(part:HxonPartProject):Int return faceAt(solid(part.current), 10.0);

  static function livePreviews():Void {
    dragged("push/pull", PLATE, (part, scene) -> {
      scene.pick(top(part));
      part.beginPushPull();
    }, [for (distance in [5.0, 8.0, -4.0, -6.0]) part -> part.pushPullDraft?.setDistance(distance)]);
    dragged("through cut", TWO_STEPS, (part, scene) -> {
      scene.pick(faceAt(solid(part.current), 25.0));
      part.beginPushPull();
    }, [for (distance in [-3.0, -20.0]) part -> part.pushPullDraft?.setDistance(distance)]);
    final hole = (part:HxonPartProject) -> part.featureDraft?.hole ?? throw Exception("Missing hole draft");
    dragged("new hole", PLATE, (part, scene) -> {
      scene.pick(top(part), [-15.0, 0.0, 5.0]);
      part.beginHole();
    }, [part -> check(hole(part).setField("diameter", "6 mm"), "diameter"),
      part -> hole(part).throughAll = false,
      part -> {
        hole(part).style = "counterbore";
        check(hole(part).setField("counterbore_diameter", "10 mm") && hole(part).setField("counterbore_depth", "2 mm"),
          "counterbore");
      },
        part -> hole(part).setBoltCircle(16.0, 3)]);
    dragged("countersink", PLATE, (part, _) -> step(part, "h1"),
      [part -> check(hole(part).setField("diameter", "9 mm"), "diameter"),
      part -> {
        hole(part).style = "countersink";
        check(hole(part).setField("countersink_diameter", "14 mm"), "sink");
      }]);
    dragged("mirror", PLATE, (part, _) -> part.beginPlaneMirror("YZ", 60.0), [
      for (offset in ["60 mm", "65 mm"]) part -> part.mirrorDraft?.setInput(offset, true)
    ]);
    dragged("split", PLATE, (part, scene) -> {
      scene.pick(top(part));
      part.beginFaceSplit();
    }, [for (offset in ["-3 mm", "-6 mm"]) part -> part.splitDraft?.setInput(offset, "negative")]);
    dragged("rib", TWO_STEPS.replace("amount = 15mm", "amount = 4mm"), (part, scene) -> {
      scene.pick(faceAt(solid(part.current), 14.0));
      part.beginRib();
    }, [
      part -> part.ribDraft?.setInput("3 mm", "7 mm"),
      part -> part.ribDraft?.setInput("4 mm", "9 mm"),
      part -> part.ribDraft?.setInput("4 mm", "9 mm", "3 deg", "positive")
    ]);
    dragged("pocket below a fillet", FILLETED_POCKET, (part, _) -> step(part, "e2"), [
      for (depth in ["5 mm", "7 mm"]) part -> part.lengthDraft?.setInput(depth, false)
    ]);
  }

  static function sheetPreviews():Void {
    final free = (part:HxonPartProject) -> edgeAt(solid(part.current), 0.0, 25.0);
    dragged("flange", SHEET, (part, _) -> step(part, "fl1"), [
      for (length in ["30 mm", "35 mm"]) part -> part.sheetFlangeDraft?.setInput(length, "90 deg")
    ]);
    dragged("hem", SHEET, (part, _) -> part.beginSheetHem(free(part)), [
      for (length in ["10 mm", "12 mm"]) part -> part.sheetHemDraft?.setInput(length, false)
    ]);
    dragged("jog", SHEET, (part, _) -> part.beginSheetJog(free(part)), [for (offset in ["12 mm", "14 mm"]) part -> {
      final jog = part.sheetJogDraft;
      if (jog != null) jog.offsetText = offset;
    }]);
  }

  static function threadPreview():Void {
    final shaft =
      'part "Shaft" #shaft {\n  length_unit = "mm"\n  cylinder "Rod" #b1 { radius = 4mm from = 0mm to = 20mm }\n}\n';
    // Twenty segments take 1.6% off a round shaft.
    dragged("thread", shaft, (part, scene) -> {
      final index = ShapeSnapIndex(solid(part.current));
      for (i in 0...index.faceCount()) {
        if (index.face(i)?.cylinder != null) scene.pick(i);
      }
      part.beginThread();
      part.threadDraft != null;
    }, [for (length in ["3 mm", "4 mm"]) part -> part.threadDraft?.setInput(length)], 0.02);
  }

  static function cornerPreview():Void {
    final two = SHEET.replace('output = "fl1"', 'output = "fl2"').replace("radius = 2mm }\n}\n", "radius = 2mm }\n"
      + '  sheetFlange "Top" #fl2 { source = "fl1" wall = 1 edge_id = "sketch:l3" length = 25mm angle = 90deg radius = 2mm }\n}\n');
    dragged("corner relief", two, (part, _) -> {
      final edges = solid(part.current).subshapeCount(CadKit.ShapeKind.Edge);
      final corner = [for (i in 0...edges) if (part.canBeginSheetCorner(i)) i];
      corner.length > 0 && part.beginSheetCorner(corner[0]);
    }, [
      part -> part.sheetCornerDraft?.setInput("2.5 mm"),
      part -> part.sheetCornerDraft?.setInput("3 mm"),
      part -> part.sheetCornerDraft?.setInput("4 mm", "rectangular")
    ]);
  }

  /** The straight edge whose middle is nearest to `x`, `y` on the bottom of the sheet. */
  static function edgeAt(shape:Shape, x:Float, y:Float):Int {
    final edges = ShapeSnapIndex(shape).edges();
    var best = -1;
    var nearest = 2.0;
    for (i in 0...edges.length) {
      if (!edges[i].straight) continue;
      final distance = edges[i].start.lerp(edges[i].end, 0.5).distanceTo(Vec3(x, y, 0.0));
      if (distance >= nearest) continue;
      nearest = distance;
      best = i;
    }
    return best;
  }

  static function square(half:Float):String {
    final corners = [[-half, -half], [half, -half], [half, half], [-half, half]];
    return [for (i in 0...4) 'point #p${i + 1} { x = ${corners[i][0]}mm y = ${corners[i][1]}mm }'].join("\n") + "\n"
      + [for (i in 0...4) 'line #l${i + 1} { start = "p${i + 1}" end = "p${(i + 1) % 4 + 1}" }'].join("\n") + "\n";
  }

  static final FILLETED_POCKET:String = 'part "Filleted" #fp1 {\n  length_unit = "mm"\n'
    + '  block "Base" #b1 { x = 60mm y = 40mm z = 12mm }\n'
    + '  fillet "Top" #f1 { source = #b1 radius = 2mm edge_position = "max" edge_axis = [0, 0, 1] expected_count = 4 }\n'
    + '  constrained "Sketch" #s2 { support = #f1 face_axis = [0, 0, 1] face_position = "max"\n${square(6.0)}}\n'
    + '  extrude "Pocket" #e2 { source = #s2 operation = "pocket" amount = 4mm }\n}\n';

  static final SHEET:String = 'part "Sheet" #sheet {\n  length_unit = "mm"\n  output = "fl1"\n'
    + '  constrained "Base" #s1 {\n    plane = "XY"\n    point #p1 { x = 0mm y = 0mm }\n    point #p2 { x = 80mm y = 0mm }\n'
    + '    point #p3 { x = 80mm y = 50mm }\n    point #p4 { x = 0mm y = 50mm }\n    line #l1 { start = "p1" end = "p2" }\n'
    + '    line #l2 { start = "p2" end = "p3" }\n    line #l3 { start = "p3" end = "p4" }\n    line #l4 { start = "p4" end = "p1" }\n  }\n'
    + '  sheetBase "Sheet" #sh1 { source = "s1" material = "steel.mild" thickness = 2mm k_factor = 0.4 }\n'
    + '  sheetFlange "Right" #fl1 { source = "sh1" wall = 1 edge_id = "sketch:l2" length = 25mm angle = 90deg radius = 2mm }\n}\n';

  public static function run():Void {
    group("plate profile", plateProfile);
    group("stepped plate", steppedPlate);
    group("polygon offsets", polygonOffsets);
    group("push/pull", pushPull);
    group("through cuts", throughCuts);
    group("edit in place", editInPlace);
    group("associativity", associativity);
    group("face offset", faceOffset);
    group("rounded faces", roundedFaces);
    group("live gesture", liveGesture);
    group("snap index", snapIndex);
    group("live previews", livePreviews);
    group("sheet previews", sheetPreviews);
    group("thread preview", threadPreview);
    group("corner preview", cornerPreview);
  }
}
