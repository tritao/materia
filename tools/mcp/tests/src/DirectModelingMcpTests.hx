import McpServerTests.call;
import McpServerTests.jsonText;
import McpServerTests.refusal;
import haxeon.mcp.McpProtocol;
import std.json.JsonValue;
import std.test.Expect;

final BORED_BLOCK = 'part "Bored" #p0 {\n'
  + '  length_unit = "mm"\n'
  + '  block "Blank" #b1 { x = 40mm y = 30mm z = 10mm }\n'
  + '  hole "Bore" #h1 { target = "b1" diameter = 8mm face_axis = [0, 0, 1] face_position = "max" }\n'
  + '}\n';

final PLAIN_BLOCK = 'part "Plain" #p0 {\n'
  + '  length_unit = "mm"\n'
  + '  block "Blank" #b1 { x = 40mm y = 30mm z = 20mm }\n'
  + '}\n';

final ENCLOSURE = 'part "Enclosure" #enc {\n'
  + '  length_unit = "mm"\n'
  + '  material = "aluminum"\n'
  + '  body "lid" #meta_lid { material = "aluminum" }\n'
  + '  block "Blank" #blank { x = 80mm y = 50mm z = 30mm }\n'
  + '  split "Parting" #cut { origin = [0, 0, 20] keep = "both" body = "lid" secondary_body = "base" }\n'
  + '}\n';

final BORE_AREA = Math.PI * 16.0;

/** Runs `body` on a fresh session with `source` open, and checks that it leaves no kernel handle behind. */
function withPart(source:String, body:(McpProtocol) -> Void):Void {
  final before = CadKit.resourceCountsGetChecked();
  {
    final session = McpSession();
    defer session.dispose();
    final server = session.protocol(["cad"]);
    _ = call(server, "cad.open_hxon", '{"source":${jsonText(source)}}');
    body(server);
  }
  final after = CadKit.resourceCountsGetChecked();
  Expect.equal(after.get_shapeCount(), before.get_shapeCount());
  Expect.equal(after.get_meshCount(), before.get_meshCount());
  Expect.equal(after.get_operationCount(), before.get_operationCount());
}

function number(value:Null<JsonValue>):Float return value?.asNumber() ?? Math.NaN;

function text(value:Null<JsonValue>):String return value?.asText() ?? "";

function items(value:Null<JsonValue>):Array<JsonValue> return value?.asList() ?? [];

/** The flat face of `faces` whose outward normal points along `z`. */
function zFace(faces:JsonValue, z:Float):JsonValue {
  for (face in items(faces.field("faces"))) {
    if (text(face.field("kind")) == "plane" && Math.abs(number(face.field("normal")?.at(2)) - z) < 1e-6) return face;
  }
  throw Exception('no face with normal z = $z in ${faces.toString()}');
}

function volume(server:McpProtocol):Float
  return number(call(server, "cad.inspect_bodies").field("bodies")?.at(0)?.field("volumeMm3"));

@:test function inspectFacesNamesFacesAndMeasuresWallsAndBores():Void {
  withPart(BORED_BLOCK, server -> {
    final all = call(server, "cad.inspect_faces");
    Expect.equal(number(all.field("total")), 7.0);
    final top = zFace(all, 1.0);
    Expect.that(text(top.field("name")).contains("hxon-b1"));
    Expect.that(text(top.field("readableLabel")) != "");
    Expect.near(number(top.field("oppositeWallThicknessMm")), 10.0, 1e-6);
    Expect.near(number(top.field("areaMm2")), 1200.0 - BORE_AREA, 1e-6);
    Expect.equal(number(top.field("loopCount")), 2.0);
    final bores = call(server, "cad.inspect_faces", '{"kind":"cylinder"}');
    Expect.equal(number(bores.field("total")), 1.0);
    final bore = items(bores.field("faces"))[0];
    Expect.near(number(bore.field("diameterMm")), 8.0, 1e-6);
    Expect.near(Math.abs(number(bore.field("axis")?.at(2))), 1.0, 1e-6);
    // Inspecting other source leaves the open part alone.
    final other = call(server, "cad.inspect_faces", '{"source":${jsonText(PLAIN_BLOCK)},"limit":2}');
    Expect.equal(number(other.field("total")), 6.0);
    Expect.equal(items(other.field("faces")).length, 2);
    Expect.equal(number(call(server, "cad.inspect_faces").field("total")), 7.0);
  });
}

@:test function pushPullPadsAndPocketsByExactVolumesAndUndoes():Void {
  withPart(BORED_BLOCK, server -> {
    final top = text(zFace(call(server, "cad.inspect_faces"), 1.0).field("name"));
    final area = 1200.0 - BORE_AREA;
    final pad = call(server, "cad.push_pull", '{"face":${jsonText(top)},"deltaMm":10}');
    Expect.equal(text(pad.field("mode")), "pad");
    Expect.near(number(pad.field("deltaVolumeMm3")), area * 10.0, 1e-3);
    Expect.that(text(pad.field("source")).contains("extrude"));
    _ = call(server, "cad.undo");
    Expect.near(volume(server), area * 10.0, 1e-3);
    final pocket = call(server, "cad.push_pull", '{"face":${jsonText(top)},"deltaMm":-5}');
    Expect.equal(text(pocket.field("mode")), "pocket");
    Expect.near(number(pocket.field("deltaVolumeMm3")), -area * 5.0, 1e-3);
    final floor = text(zFace(call(server, "cad.inspect_faces"), 1.0).field("name"));
    Expect.equal(refusal(server, "cad.push_pull", '{"face":${jsonText(floor)},"deltaMm":-9}'), "invalid_edit");
    Expect.equal(refusal(server, "cad.push_pull", '{"face":"nothing","deltaMm":1}'), "unknown_face");
    final bore = items(call(server, "cad.inspect_faces", '{"kind":"cylinder"}').field("faces"))[0];
    Expect.equal(refusal(server, "cad.push_pull", '{"faceIndex":${number(bore.field("index"))},"deltaMm":1}'),
      "not_planar");
    Expect.near(volume(server), area * 5.0, 1e-3);
  });
}

@:test function offsetFaceCutsAnInsetRecessWhoseFloorPushesThrough():Void {
  withPart(PLAIN_BLOCK, server -> {
    final top = text(zFace(call(server, "cad.inspect_faces"), 1.0).field("name"));
    final recess = call(server, "cad.offset_face", '{"face":${jsonText(top)},"offsetMm":-3,"extrudeMm":-10}');
    Expect.that(text(recess.field("sketchId")) != "" && text(recess.field("extrudeId")) != "");
    final kept = 40.0 * 30.0 * 20.0 - 34.0 * 24.0 * 10.0;
    Expect.near(number(recess.field("volumeMm3")), kept, 1e-3);
    var floor = "";
    for (face in items(call(server, "cad.inspect_faces", '{"kind":"plane"}').field("faces"))) {
      if (Math.abs(number(face.field("areaMm2")) - 34.0 * 24.0) < 1e-6 && number(face.field("normal")?.at(2)) > 0.5)
        floor = text(face.field("name"));
    }
    final through = call(server, "cad.push_pull", '{"face":${jsonText(floor)},"deltaMm":-25}');
    Expect.equal(text(through.field("mode")), "through_cut");
    Expect.near(number(through.field("deltaMm")), -10.0, 1e-6);
    Expect.near(number(through.field("volumeAfterMm3")), kept - 34.0 * 24.0 * 10.0, 1e-3);
    Expect.that(text(through.field("source")).contains("through_all"));
    // Without a depth only the sketch is added.
    final side = text(zFace(call(server, "cad.inspect_faces"), -1.0).field("name"));
    final sketch = call(server, "cad.offset_face", '{"face":${jsonText(side)},"offsetMm":-1}');
    Expect.that(sketch.field("extrudeId")?.asText() == null);
    Expect.near(number(sketch.field("volumeMm3")), number(through.field("volumeAfterMm3")), 1e-3);
  });
}

@:test function bodiesOfASplitPartChangeMaterialAndMass():Void {
  withPart(ENCLOSURE, server -> {
    function body(list:JsonValue, name:String):JsonValue {
      for (item in items(list.field("bodies"))) {
        if (text(item.field("name")) == name) return item;
      }
      throw Exception('no body $name in ${list.toString()}');
    }
    final before = call(server, "cad.inspect_bodies");
    Expect.near(number(body(before, "base").field("volumeMm3")), 80000.0, 1e-3);
    Expect.near(number(body(before, "lid").field("volumeMm3")), 40000.0, 1e-3);
    Expect.near(number(body(before, "lid").field("massKg")), 40000.0 * 2700.0 * 1e-9, 1e-9);
    Expect.near(number(before.field("totalMassKg")), 120000.0 * 2700.0 * 1e-9, 1e-9);

    final lid = call(server, "cad.set_material", '{"material":"stainless-304","body":"lid"}');
    Expect.near(number(body(lid.field("bodies") ?? Null, "lid").field("densityKgPerM3")), 8000.0, 1e-9);
    Expect.near(number(body(lid.field("bodies") ?? Null, "base").field("densityKgPerM3")), 2700.0, 1e-9);
    // The base has no block of its own yet.
    final both = call(server, "cad.set_material", '{"material":"stainless-304","body":"base"}');
    Expect.near(number(both.field("bodies")?.field("totalMassKg")), 120000.0 * 8000.0 * 1e-9, 1e-9);
    Expect.equal(refusal(server, "cad.set_material", '{"material":"unobtainium"}'), "unknown_material");
    Expect.equal(refusal(server, "cad.set_material", '{"material":"stainless-304","body":"hinge"}'), "unknown_body");

    final lidFaces = call(server, "cad.inspect_faces", '{"body":"lid"}');
    final top = zFace(lidFaces, 1.0);
    Expect.near(number(top.field("oppositeWallThicknessMm")), 10.0, 1e-6);
    final pad = call(server, "cad.push_pull",
      '{"face":${jsonText(text(top.field("name")))},"deltaMm":2,"body":"lid"}');
    Expect.near(number(pad.field("deltaVolumeMm3")), 80.0 * 50.0 * 2.0, 1e-3);
    final after = call(server, "cad.inspect_bodies");
    Expect.near(number(body(after, "lid").field("volumeMm3")), 48000.0, 1e-3);
    Expect.near(number(body(after, "base").field("volumeMm3")), 80000.0, 1e-3);
    // The second half of a split has no block of its own to attach a sketch to.
    final bottom = text(zFace(call(server, "cad.inspect_faces", '{"body":"base"}'), -1.0).field("name"));
    Expect.equal(refusal(server, "cad.push_pull", '{"face":${jsonText(bottom)},"deltaMm":1,"body":"base"}'),
      "unsupported_body");
  });
}

@:test function manifoldFacesAreAttributedToAuthoredFeatures():Void {
  withPart(BORED_BLOCK, server -> {
    final first = call(server, "cad.query_manifold_features");
    Expect.that(first.field("lowered")?.asBool() == true && first.field("watertight")?.asBool() == true);
    Expect.equal(number(first.field("skippedBrepOps")), 0.0);
    Expect.equal(number(first.field("featureFaceCounts")?.field("b1")), 6.0);
    Expect.equal(number(first.field("featureFaceCounts")?.field("h1")), 1.0);
    final again = call(server, "cad.query_manifold_features");
    Expect.that(number(again.field("reusedOps")) > 0.0);
    final top = text(zFace(call(server, "cad.inspect_faces"), 1.0).field("name"));
    final pad = call(server, "cad.push_pull", '{"face":${jsonText(top)},"deltaMm":10}');
    final padded = call(server, "cad.query_manifold_features");
    Expect.that(padded.field("watertight")?.asBool() == true);
    Expect.equal(number(padded.field("skippedBrepOps")), 0.0);
    Expect.that(number(padded.field("featureFaceCounts")?.field("b2")) > 0.0);
    Expect.that(!(padded.field("featureFaceCounts")?.toString() ?? "").contains("__"));
    Expect.near(number(padded.field("volumeMm3")), number(pad.field("volumeAfterMm3")),
      number(pad.field("volumeAfterMm3")) * 0.005);
  });
}

@:test function deleteFaceRemovesAHoleAndRestoresTheBlock():Void {
  withPart(BORED_BLOCK, server -> {
    final done = call(server, "cad.delete_face", '{"select":"hole"}');
    Expect.near(number(done.field("volumeBeforeMm3")), (1200.0 - BORE_AREA) * 10.0, 1e-3);
    Expect.near(number(done.field("volumeAfterMm3")), 12000.0, 1e-3);
    Expect.equal(number(done.field("faceCountBefore")), 7.0);
    Expect.equal(number(done.field("faceCountAfter")), 6.0);
    Expect.that(text(done.field("source")).contains("delete_face"));
    Expect.near(volume(server), 12000.0, 1e-3);
    _ = call(server, "cad.undo");
    final bore = items(call(server, "cad.inspect_faces", '{"kind":"cylinder"}').field("faces"))[0];
    final byIndex = call(server, "cad.delete_face", '{"faceIndices":[${number(bore.field("index"))}]}');
    Expect.near(number(byIndex.field("volumeAfterMm3")), 12000.0, 1e-3);
    Expect.equal(refusal(server, "cad.delete_face", "{}"), "invalid_input");
    Expect.equal(refusal(server, "cad.delete_face", '{"faces":["nothing"]}'), "unknown_face");
  });
}

final DRAFTED_BLOCK = 'part "Drafted" #p0 {\n'
  + '  length_unit = "mm"\n'
  + '  block "Blank" #b1 { x = 60mm y = 40mm z = 20mm }\n'
  + '  draft "Taper" #d1 { source = "b1" face_axis = [1, 0, 0] face_name = "hxon-b1:box.+x" pull = [0, 0, 1] angle = 8deg }\n'
  + '}\n';

@:test function offsetFaceBrepStretchesADraftedWallWithTheTop():Void {
  withPart(DRAFTED_BLOCK, server -> {
    final top = text(zFace(call(server, "cad.inspect_faces"), 1.0).field("name"));
    final done = call(server, "cad.offset_face_brep", '{"faces":[${jsonText(top)}],"distanceMm":-4}');
    final kept = 60.0 * 40.0 * 16.0 - 0.5 * 16.0 * 16.0 * Math.tan(8.0 * Math.PI / 180.0) * 40.0;
    Expect.near(number(done.field("volumeAfterMm3")), kept, 1e-3);
    Expect.that(text(done.field("source")).contains("offset_face"));
    Expect.equal(refusal(server, "cad.offset_face_brep", '{"select":"top","distanceMm":0}'), "invalid_input");
  });
}

final RIB = 'part "Rib" #p0 {\n'
  + '  length_unit = "mm"\n'
  + '  block "Rib" #b1 { x = 40mm y = 6mm z = 20mm }\n'
  + '}\n';

@:test function filletShapedVariesARadiusAndRoundsARibTop():Void {
  withPart(PLAIN_BLOCK, server -> {
    // The top edge along X that lies furthest in +Y.
    var edge = "";
    var best = Math.NEGATIVE_INFINITY;
    for (item in items(call(server, "cad.inspect_topology", '{"maxEdges":64}').field("edges"))) {
      final middle = item.field("midpoint");
      if (Math.abs(number(item.field("tangent")?.field("x"))) < 0.9) continue;
      final reach = number(middle?.field("z")) * 1000.0 + number(middle?.field("y"));
      if (reach > best) {
        best = reach;
        edge = text(item.field("name"));
      }
    }
    Expect.that(edge != "");
    function rounded(fields:String):Float {
      final done = call(server, "cad.fillet_shaped", '{"edges":[${jsonText(edge)}],$fields}');
      Expect.that(text(done.field("source")).contains("fillet"));
      final after = number(done.field("volumeAfterMm3"));
      _ = call(server, "cad.undo");
      return after;
    }
    final small = rounded('"radiusStartMm":2,"radiusEndMm":2');
    final large = rounded('"radiusStartMm":6,"radiusEndMm":6');
    final varied = rounded('"radiusStartMm":2,"radiusEndMm":6,"stops":[{"at":0.5,"radiusMm":3}]');
    Expect.that(varied < small - 1.0 && varied > large + 1.0);
    Expect.equal(refusal(server, "cad.fillet_shaped", '{"radiusStartMm":2}'), "invalid_input");
  });
  withPart(RIB, server -> {
    final top = text(zFace(call(server, "cad.inspect_faces"), 1.0).field("name"));
    final done = call(server, "cad.fillet_shaped", '{"mode":"full_round","centerFace":${jsonText(top)}}');
    // The top 3 mm of the 6 mm rib become a half round.
    Expect.near(number(done.field("volumeAfterMm3")), 40.0 * (6.0 * 17.0 + Math.PI * 4.5), 1e-3);
  });
}
