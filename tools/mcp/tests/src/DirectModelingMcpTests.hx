import McpServerTests.call;
import McpServerTests.jsonText;
import McpServerTests.refusal;
import haxeon.mcp.McpProtocol;
import materia.cad.commands.CadCommandHandler;
import materia.cad.commands.CadCommandService.CadHxonInput;
import materia.cad.commands.CadCommandTypes.EditFaceRequest;
import materia.cad.commands.CadCommandTypes.InspectRequest;
import materia.cad.parametric.Document;
import materia.cad.parametric.DocumentHxonSchema.HxonPart;
import materia.cad.parametric.Feature;
import materia.cad.parametric.PartHxonExtension;
import std.document.Block;
import std.expression.Evaluator;
import std.fs.Files;
import std.fs.TempDir;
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

/** One section of `cad.inspect`, asked for with the other arguments in `fields`. */
function section(server:McpProtocol, name:String, key:String, fields:String = ""):JsonValue {
  final rest = fields == "" ? "" : ',$fields';
  return call(server, "cad.inspect", '{"include":["$name"]$rest}').field(key) ?? Null;
}

function faces(server:McpProtocol, fields:String = ""):JsonValue return section(server, "faces", "faces", fields);

function bodies(server:McpProtocol):JsonValue return section(server, "bodies", "bodies");

function manifold(server:McpProtocol):JsonValue return section(server, "manifold", "manifold");

/** Calls `cad.edit_face` in `mode` with the other arguments in `fields`. */
function edit(server:McpProtocol, mode:String, fields:String):JsonValue
  return call(server, "cad.edit_face", '{"mode":"$mode",$fields}');

function editRefusal(server:McpProtocol, mode:String, fields:String = ""):String {
  final rest = fields == "" ? "" : ',$fields';
  return refusal(server, "cad.edit_face", '{"mode":"$mode"$rest}');
}

function volume(server:McpProtocol):Float return number(bodies(server).field("bodies")?.at(0)?.field("volumeMm3"));

function volumeChange(done:JsonValue):Float
  return number(done.field("volumeAfterMm3")) - number(done.field("volumeBeforeMm3"));

@:test function inspectFacesNamesFacesAndMeasuresWallsAndBores():Void {
  withPart(BORED_BLOCK, server -> {
    final all = faces(server);
    Expect.equal(number(all.field("total")), 7.0);
    final top = zFace(all, 1.0);
    Expect.that(text(top.field("name")).contains("hxon-b1"));
    Expect.that(text(top.field("readableLabel")) != "");
    Expect.near(number(top.field("oppositeWallThicknessMm")), 10.0, 1e-6);
    Expect.near(number(top.field("areaMm2")), 1200.0 - BORE_AREA, 1e-6);
    Expect.equal(number(top.field("loopCount")), 2.0);
    final bores = faces(server, '"faceKind":"cylinder"');
    Expect.equal(number(bores.field("total")), 1.0);
    final bore = items(bores.field("faces"))[0];
    Expect.near(number(bore.field("diameterMm")), 8.0, 1e-6);
    Expect.near(Math.abs(number(bore.field("axis")?.at(2))), 1.0, 1e-6);
    // Inspecting other source leaves the open part alone.
    final other = faces(server, '"source":${jsonText(PLAIN_BLOCK)},"limit":2');
    Expect.equal(number(other.field("total")), 6.0);
    Expect.equal(items(other.field("faces")).length, 2);
    Expect.equal(number(faces(server).field("total")), 7.0);
  });
}

@:test function pushPullPadsAndPocketsByExactVolumesAndUndoes():Void {
  withPart(BORED_BLOCK, server -> {
    final top = text(zFace(faces(server), 1.0).field("name"));
    final area = 1200.0 - BORE_AREA;
    final pad = edit(server, "push_pull", '"face":${jsonText(top)},"deltaMm":10');
    Expect.equal(text(pad.field("operation")), "pad");
    Expect.near(volumeChange(pad), area * 10.0, 1e-3);
    Expect.that(text(pad.field("source")).contains("extrude"));
    _ = call(server, "cad.undo");
    Expect.near(volume(server), area * 10.0, 1e-3);
    final pocket = edit(server, "push_pull", '"face":${jsonText(top)},"deltaMm":-5');
    Expect.equal(text(pocket.field("operation")), "pocket");
    Expect.near(volumeChange(pocket), -area * 5.0, 1e-3);
    final floor = text(zFace(faces(server), 1.0).field("name"));
    Expect.equal(editRefusal(server, "push_pull", '"face":${jsonText(floor)},"deltaMm":-9'), "invalid_edit");
    Expect.equal(editRefusal(server, "push_pull", '"face":"nothing","deltaMm":1'), "unknown_face");
    final bore = items(faces(server, '"faceKind":"cylinder"').field("faces"))[0];
    Expect.equal(editRefusal(server, "push_pull", '"faceIndex":${number(bore.field("index"))},"deltaMm":1'),
      "not_planar");
    Expect.near(volume(server), area * 5.0, 1e-3);
  });
}

@:test function offsetFaceCutsAnInsetRecessWhoseFloorPushesThrough():Void {
  withPart(PLAIN_BLOCK, server -> {
    final top = text(zFace(faces(server), 1.0).field("name"));
    final recess = edit(server, "offset_sketch", '"face":${jsonText(top)},"offsetMm":-3,"extrudeMm":-10');
    Expect.that(text(recess.field("sketchId")) != "" && text(recess.field("extrudeId")) != "");
    final kept = 40.0 * 30.0 * 20.0 - 34.0 * 24.0 * 10.0;
    Expect.near(number(recess.field("volumeAfterMm3")), kept, 1e-3);
    var floor = "";
    for (face in items(faces(server, '"faceKind":"plane"').field("faces"))) {
      if (Math.abs(number(face.field("areaMm2")) - 34.0 * 24.0) < 1e-6 && number(face.field("normal")?.at(2)) > 0.5)
        floor = text(face.field("name"));
    }
    final through = edit(server, "push_pull", '"face":${jsonText(floor)},"deltaMm":-25');
    Expect.equal(text(through.field("operation")), "through_cut");
    Expect.near(number(through.field("deltaMm")), -10.0, 1e-6);
    Expect.near(number(through.field("volumeAfterMm3")), kept - 34.0 * 24.0 * 10.0, 1e-3);
    Expect.that(text(through.field("source")).contains("through_all"));
    // Without a depth only the sketch is added.
    final side = text(zFace(faces(server), -1.0).field("name"));
    final sketch = edit(server, "offset_sketch", '"face":${jsonText(side)},"offsetMm":-1');
    Expect.that(sketch.field("extrudeId")?.asText() == null);
    Expect.near(number(sketch.field("volumeAfterMm3")), number(through.field("volumeAfterMm3")), 1e-3);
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
    // At one density the two halves weigh and turn as the whole box does.
    final whole = section(server, "mass", "mass", '"density":1000');
    Expect.near(number(whole.field("volumeMm3")), 120000.0, 1e-3);
    Expect.near(number(whole.field("massKg")), 0.12, 1e-9);
    Expect.near(number(whole.field("centerOfMassMm")?.field("z")), 15.0, 1e-6);
    Expect.near(number(whole.field("inertia")?.field("xx")), 0.12 * (0.05 * 0.05 + 0.03 * 0.03) / 12, 1e-12);
    Expect.near(number(whole.field("inertia")?.field("zz")), 0.12 * (0.08 * 0.08 + 0.05 * 0.05) / 12, 1e-12);

    final before = bodies(server);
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

    final lidFaces = faces(server, '"body":"lid"');
    final top = zFace(lidFaces, 1.0);
    Expect.near(number(top.field("oppositeWallThicknessMm")), 10.0, 1e-6);
    final pad = edit(server, "push_pull", '"face":${jsonText(text(top.field("name")))},"deltaMm":2,"body":"lid"');
    Expect.near(volumeChange(pad), 80.0 * 50.0 * 2.0, 1e-3);
    final after = bodies(server);
    Expect.near(number(body(after, "lid").field("volumeMm3")), 48000.0, 1e-3);
    Expect.near(number(body(after, "base").field("volumeMm3")), 80000.0, 1e-3);
    // The second half of a split has no block of its own to attach a sketch to.
    final bottom = text(zFace(faces(server, '"body":"base"'), -1.0).field("name"));
    Expect.equal(editRefusal(server, "push_pull", '"face":${jsonText(bottom)},"deltaMm":1,"body":"base"'),
      "unsupported_body");
  });
}

@:test function manifoldFacesAreAttributedToAuthoredFeatures():Void {
  withPart(BORED_BLOCK, server -> {
    final first = manifold(server);
    Expect.that(first.field("lowered")?.asBool() == true && first.field("watertight")?.asBool() == true);
    Expect.equal(number(first.field("skippedBrepOps")), 0.0);
    Expect.equal(number(first.field("featureFaceCounts")?.field("b1")), 6.0);
    Expect.equal(number(first.field("featureFaceCounts")?.field("h1")), 1.0);
    final again = manifold(server);
    Expect.that(number(again.field("reusedOps")) > 0.0);
    final top = text(zFace(faces(server), 1.0).field("name"));
    final pad = edit(server, "push_pull", '"face":${jsonText(top)},"deltaMm":10');
    final padded = manifold(server);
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
    final done = edit(server, "delete_face", '"select":"hole"');
    Expect.near(number(done.field("volumeBeforeMm3")), (1200.0 - BORE_AREA) * 10.0, 1e-3);
    Expect.near(number(done.field("volumeAfterMm3")), 12000.0, 1e-3);
    Expect.equal(number(done.field("faceCountBefore")), 7.0);
    Expect.equal(number(done.field("faceCountAfter")), 6.0);
    Expect.that(text(done.field("source")).contains("delete_face"));
    Expect.near(volume(server), 12000.0, 1e-3);
    _ = call(server, "cad.undo");
    final bore = items(faces(server, '"faceKind":"cylinder"').field("faces"))[0];
    final byIndex = edit(server, "delete_face", '"faceIndices":[${number(bore.field("index"))}]');
    Expect.near(number(byIndex.field("volumeAfterMm3")), 12000.0, 1e-3);
    Expect.equal(editRefusal(server, "delete_face"), "invalid_input");
    Expect.equal(editRefusal(server, "delete_face", '"faces":["nothing"]'), "unknown_face");
  });
}

final DRAFTED_BLOCK = 'part "Drafted" #p0 {\n'
  + '  length_unit = "mm"\n'
  + '  block "Blank" #b1 { x = 60mm y = 40mm z = 20mm }\n'
  + '  draft "Taper" #d1 { source = "b1" face_axis = [1, 0, 0] face_name = "hxon-b1:box.+x" pull = [0, 0, 1] angle = 8deg }\n'
  + '}\n';

@:test function offsetFaceBrepStretchesADraftedWallWithTheTop():Void {
  withPart(DRAFTED_BLOCK, server -> {
    final top = text(zFace(faces(server), 1.0).field("name"));
    final done = edit(server, "offset_brep", '"faces":[${jsonText(top)}],"distanceMm":-4');
    final kept = 60.0 * 40.0 * 16.0 - 0.5 * 16.0 * 16.0 * Math.tan(8.0 * Math.PI / 180.0) * 40.0;
    Expect.near(number(done.field("volumeAfterMm3")), kept, 1e-3);
    Expect.that(text(done.field("source")).contains("offset_face"));
    Expect.equal(editRefusal(server, "offset_brep", '"select":"top","distanceMm":0'), "invalid_input");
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
    for (item in items(section(server, "topology", "topology", '"limit":32').field("edges"))) {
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
      final done = edit(server, "fillet_shaped", '"edges":[${jsonText(edge)}],$fields');
      Expect.that(text(done.field("source")).contains("fillet"));
      final after = number(done.field("volumeAfterMm3"));
      _ = call(server, "cad.undo");
      return after;
    }
    final small = rounded('"radiusStartMm":2,"radiusEndMm":2');
    final large = rounded('"radiusStartMm":6,"radiusEndMm":6');
    final varied = rounded('"radiusStartMm":2,"radiusEndMm":6,"stops":[{"at":0.5,"radiusMm":3}]');
    Expect.that(varied < small - 1.0 && varied > large + 1.0);
    Expect.equal(editRefusal(server, "fillet_shaped", '"radiusStartMm":2'), "invalid_input");
  });
  withPart(RIB, server -> {
    final top = text(zFace(faces(server), 1.0).field("name"));
    final done = edit(server, "fillet_shaped", '"filletMode":"full_round","centerFace":${jsonText(top)}');
    // The top 3 mm of the 6 mm rib become a half round.
    Expect.near(number(done.field("volumeAfterMm3")), 40.0 * (6.0 * 17.0 + Math.PI * 4.5), 1e-3);
  });
}

/** Counts compiles: the part compiler asks every extension for its block kinds once per compile. */
private class CompileCounter implements PartHxonExtension {
  public var compiles = 0;

  public function new() {}

  public function id():String return "test.compile-counter";

  public function blockKinds():Array<String> {
    compiles++;
    return [];
  }

  public function compileBlock(kind:String, path:String, block:Block, part:HxonPart, doc:Document, mmPerUnit:Float,
      compileRef:(key:String, owner:String) -> Feature):Null<PartHxonBuildResult> return null;

  public function baseSolid(feature:Feature):Null<Feature> return null;

  public function isEditableField(kind:String, fieldName:String):Bool return false;

  public function applyDirtyParameters(kind:String, prefix:String, feature:Feature, evaluator:Evaluator,
      mmPerUnit:Float):Void {}
}

/** The value of a result that has to have succeeded. */
function ok<T, E>(result:Result<T, E>):T return switch result {
  case Ok(value): value;
  case Err(error): throw Exception('Refused: $error');
}

/** The name of the face of `source` whose outward normal points along `z`, read without opening it. */
function faceAlongZ(server:McpProtocol, source:String, z:Float):String
  return text(zFace(faces(server, '"source":${jsonText(source)}'), z).field("name"));

/** The arguments of each `cad.edit_face` mode, and the part each applies to. */
function faceEdits(server:McpProtocol):Array<{source:String, fields:String, volumeMm3:Float}> {
  final plainTop = jsonText(faceAlongZ(server, PLAIN_BLOCK, 1.0));
  final draftedTop = jsonText(faceAlongZ(server, DRAFTED_BLOCK, 1.0));
  final ribTop = jsonText(faceAlongZ(server, RIB, 1.0));
  final stretched = 60.0 * 40.0 * 16.0 - 0.5 * 16.0 * 16.0 * Math.tan(8.0 * Math.PI / 180.0) * 40.0;
  return [
    {source: PLAIN_BLOCK, fields: '"mode":"push_pull","face":$plainTop,"deltaMm":5', volumeMm3: 30000.0},
    {
      source: PLAIN_BLOCK,
      fields: '"mode":"offset_sketch","face":$plainTop,"offsetMm":-3,"extrudeMm":-10',
      volumeMm3: 24000.0 - 34.0 * 24.0 * 10.0
    },
    {source: DRAFTED_BLOCK, fields: '"mode":"offset_brep","faces":[$draftedTop],"distanceMm":-4', volumeMm3: stretched},
    {source: BORED_BLOCK, fields: '"mode":"delete_face","select":"hole"', volumeMm3: 12000.0},
    {
      source: RIB,
      fields: '"mode":"fillet_shaped","centerFace":$ribTop',
      volumeMm3: 40.0 * (6.0 * 17.0 + Math.PI * 4.5)
    }
  ];
}

@:test function inspectReportsAPartByPathOrSourceWithoutOpeningIt():Void {
  final directory = ok(TempDir.create());
  defer directory.dispose();
  final path = '${directory.path}/plain.part.hxon';
  ok(Files.writeText(path, PLAIN_BLOCK));
  final every = '"include":["summary","bounds","mass","topology","faces","bodies","manifold","fast_preview"]';
  withPart(BORED_BLOCK, server -> {
    for (given in ['"source":${jsonText(PLAIN_BLOCK)}', '"path":${jsonText(path)}']) {
      final report = call(server, "cad.inspect", '{$given,$every}');
      Expect.near(number(report.field("boundsMm")?.field("size")?.field("z")), 20.0, 1e-6);
      Expect.near(number(report.field("mass")?.field("volumeMm3")), 24000.0, 1e-3);
      Expect.equal(number(report.field("topology")?.field("faceCount")), 6.0);
      Expect.equal(number(report.field("faces")?.field("total")), 6.0);
      Expect.equal(items(report.field("bodies")?.field("bodies")).length, 1);
      Expect.that(report.field("manifold")?.field("watertight")?.asBool() == true);
      Expect.equal(text(report.field("summary")?.field("partLabel")), "Plain");
      Expect.that(report.field("fastPreview")?.field("lowered")?.asBool() == true);
    }
    // Left out, `include` gives bounds, bodies and faces of the open part.
    final open = call(server, "cad.inspect");
    Expect.equal(number(open.field("faces")?.field("total")), 7.0);
    Expect.that(open.field("topology")?.field("faceCount")?.asNumber() == null);
    Expect.equal(refusal(server, "cad.inspect", '{"include":["colour"]}'), "invalid_input");
    Expect.equal(refusal(server, "cad.inspect", '{"path":${jsonText(path)},"source":"x"}'), "invalid_input");
  });
  // No part has to be open.
  final session = McpSession();
  defer session.dispose();
  final report = call(session.protocol(["cad"]), "cad.inspect", '{"path":${jsonText(path)}}');
  Expect.equal(number(report.field("faces")?.field("total")), 6.0);
  Expect.that(session.cad.hxonDocument == null);
}

@:test function editFaceEditsAGivenPartInEveryModeAndLeavesTheOpenOne():Void {
  final directory = ok(TempDir.create());
  defer directory.dispose();
  final path = '${directory.path}/edited.part.hxon';
  withPart(RIB, server -> {
    final openSource = text(call(server, "cad.read_hxon").field("source"));
    for (edit in faceEdits(server)) {
      final bySource = call(server, "cad.edit_face", '{"source":${jsonText(edit.source)},${edit.fields}}');
      Expect.near(number(bySource.field("volumeAfterMm3")), edit.volumeMm3, 1e-3);
      Expect.that(bySource.field("written")?.asBool() == false);
      ok(Files.writeText(path, edit.source));
      final byPath = call(server, "cad.edit_face", '{"path":${jsonText(path)},"write":true,${edit.fields}}');
      Expect.that(byPath.field("written")?.asBool() == true);
      Expect.equal(ok(Files.readText(path)), text(byPath.field("source")));
      Expect.equal(text(byPath.field("source")), text(bySource.field("source")));
    }
    Expect.equal(text(call(server, "cad.read_hxon").field("source")), openSource);
    Expect.equal(refusal(server, "cad.undo"), "nothing_to_undo");
    final source = jsonText(PLAIN_BLOCK);
    Expect.equal(refusal(server, "cad.edit_face",
      '{"mode":"delete_face","source":$source,"select":"top","write":true}'),
      "invalid_input");
    Expect.equal(refusal(server, "cad.edit_face", '{"mode":"push_pull","source":$source,"faceIndex":0}'),
      "invalid_input");
    Expect.equal(refusal(server, "cad.edit_face", '{"mode":"delete_face","distanceMm":1,"select":"top"}'),
      "invalid_input");
    Expect.equal(editRefusal(server, "delete_face", '"select":"top","radiusStartMm":1'), "invalid_input");
    Expect.equal(editRefusal(server, "fillet_shaped", '"faceIndex":0'), "invalid_input");
  });
}

@:test function editFaceOnTheOpenPartIsOneUndoStepInEveryMode():Void {
  final session = McpSession();
  defer session.dispose();
  for (edit in faceEdits(session.protocol(["cad"]))) {
    withPart(edit.source, server -> {
      final done = call(server, "cad.edit_face", '{${edit.fields}}');
      Expect.near(volume(server), edit.volumeMm3, 1e-3);
      Expect.equal(text(call(server, "cad.read_hxon").field("source")), text(done.field("source")));
      _ = call(server, "cad.undo");
      Expect.equal(text(call(server, "cad.read_hxon").field("source")), edit.source);
      Expect.equal(refusal(server, "cad.undo"), "nothing_to_undo");
    });
  }
}

@:test function aDirectEditCompilesThePartOnce():Void {
  final before = CadKit.resourceCountsGetChecked();
  {
    final counter = CompileCounter();
    final cad = CadCommandHandler(null, null, [counter]);
    defer cad.dispose();
    _ = ok(cad.openHxon(CadHxonInput(null, PLAIN_BLOCK)));
    final listed = ok(cad.inspect(InspectRequest(include: ["faces"]))).faces?.faces ?? [];
    final top = listed.find(face -> (face.normal ?? [0.0, 0.0, 0.0])[2] > 0.5)?.name;
    counter.compiles = 0;
    _ = ok(cad.editFace(EditFaceRequest("push_pull", face: top, deltaMm: 5.0)));
    Expect.equal(counter.compiles, 1);
  }
  final after = CadKit.resourceCountsGetChecked();
  Expect.equal(after.get_shapeCount(), before.get_shapeCount());
  Expect.equal(after.get_operationCount(), before.get_operationCount());
}
