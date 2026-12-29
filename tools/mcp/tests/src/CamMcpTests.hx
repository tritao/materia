import DirectModelingMcpTests.ok;
import McpServerTests.call;
import McpServerTests.jsonText;
import McpServerTests.refusal;
import haxeon.mcp.McpProtocol;
import materia.cam.commands.CamJobAuthoring;
import std.fs.Files;
import std.fs.Path;
import std.fs.TempDir;
import std.json.JsonValue;
import std.test.Expect;

final SHEET_PANEL = 'part "Panel" #pn0 {\n'
  + '  length_unit = "mm"\n'
  + '  constrained "Base" #s1 {\n'
  + '    plane = "XY"\n'
  + '    point #p1 { x = 0mm y = 0mm }\n'
  + '    point #p2 { x = 150mm y = 0mm }\n'
  + '    point #p3 { x = 150mm y = 90mm }\n'
  + '    point #p4 { x = 0mm y = 90mm }\n'
  + '    line #l1 { start = "p1" end = "p2" }\n'
  + '    line #l2 { start = "p2" end = "p3" }\n'
  + '    line #l3 { start = "p3" end = "p4" }\n'
  + '    line #l4 { start = "p4" end = "p1" }\n'
  + '  }\n'
  + '  sheetBase "Wall" #sb1 { source = #s1 material = "steel.mild" thickness = 2mm k_factor = 0.4 }\n'
  + '}\n';

/** A block with a half round of radius 5 along X on its top. */
final CONTOURED_PART = 'part "Ridge" #a1 {\n'
  + '  length_unit = "mm"\n'
  + '  output = #b1\n'
  + '  block "Base" #k1 { x = 40mm y = 40mm z = 10mm align = ["centre", "centre", "min"] }\n'
  + '  cylinder "Round" #c1 { radius = 5mm from = -20mm to = 20mm axis = [1, 0, 0] origin_z = 10mm }\n'
  + '  boolean "Ridge" #b1 { operation = "fuse" first = "k1" second = "c1" }\n'
  + '}\n';

final CONTOURED_JOB = 'machiningJob "Ridge Milling" {\n'
  + '  version = 1\n'
  + '  units = "mm"\n'
  + '  part = "ridge.part.hxon"\n'
  + '  stock "Blank" { material = "aluminum-6061-t6" x = 44mm y = 44mm z = 16mm }\n'
  + '  setup { safe_z = 5mm }\n'
  + '  tool "6mm 3FL Carbide" #t1 { catalog = "endmill-6mm-3fl-carbide" }\n'
  + '  tool "6mm Ball" #t2 { catalog = "ballnose-6mm-2fl-carbide" }\n'
  + '  operation "Rough" #op_rough { kind = "waterline_rough" tool = #t1 stepdown = 3mm }\n'
  + '  operation "Surface" #op_surface { kind = "surface_parallel" tool = #t2 scallop = 0.05mm angle = 45deg }\n'
  + '}\n';

function camFixture(name:String):String {
  for (prefix in ["fixtures", "tools/mcp/tests/fixtures", "tests/fixtures"]) {
    final candidate = '$prefix/$name';
    if (Files.metadata(candidate).isOk())
      return Path.of(Files.workingDirectory()).join(candidate).toString();
  }
  throw Exception('Cannot locate fixture "$name" from ${Files.workingDirectory()}');
}

/** Runs `body` on a fresh `cam` session, or one of `domain`, and checks that it leaves no kernel handle behind. */
function withCam(body:(McpProtocol) -> Void, domain:String = "cam"):Void {
  final before = CadKit.resourceCountsGetChecked();
  {
    final session = McpSession();
    defer session.dispose();
    body(session.protocol([domain]));
  }
  final after = CadKit.resourceCountsGetChecked();
  Expect.equal(after.get_shapeCount(), before.get_shapeCount());
  Expect.equal(after.get_meshCount(), before.get_meshCount());
  Expect.equal(after.get_operationCount(), before.get_operationCount());
}

function camNumber(value:Null<JsonValue>):Float return value?.asNumber() ?? Math.NaN;

function camText(value:Null<JsonValue>):String return value?.asText() ?? "";

function camPassed(answer:JsonValue):Bool return answer.field("passed")?.asBool() ?? throw Exception("no passed");

function camList(value:Null<JsonValue>):Array<JsonValue> return value?.asList() ?? [];

function toolNamed(answer:JsonValue, id:String):JsonValue {
  for (tool in camList(answer.field("tools"))) {
    if (camText(tool.field("id")) == id) return tool;
  }
  throw Exception('no tool "$id"');
}

@:test function camListsToolsWithMaterialRecommendations():Void {
  withCam(server -> {
    final all = call(server, "cam.list_tools");
    Expect.equal(camList(all.field("tools")).length, 28);
    final aluminium = call(server, "cam.list_tools", '{"material":"aluminium","kind":"flat"}');
    final stainless = call(server, "cam.list_tools", '{"material":"stainless-304","kind":"flat"}');
    Expect.equal(camList(aluminium.field("tools")).length, 10);
    final soft = toolNamed(aluminium, "endmill-6mm-3fl-carbide").field("recommended");
    final hard = toolNamed(stainless, "endmill-6mm-3fl-carbide").field("recommended");
    Expect.that(camNumber(soft?.field("rpm")) > camNumber(hard?.field("rpm")));
    Expect.that(camNumber(soft?.field("feedMmPerMin")) > camNumber(hard?.field("feedMmPerMin")));
    Expect.equal(refusal(server, "cam.list_tools", '{"material":"unobtainium"}'), "unknown_material");
  });
}

@:test function camCompilesAJobAgainstItsPart():Void {
  final job = jsonText(camFixture("cam-mount-plate.job.hxon"));
  withCam(server -> {
    final done = call(server, "cam.compile_job", '{"path":$job,"includeGcode":true}');
    final operations = camList(done.field("operations"));
    Expect.equal(operations.length, 3);
    Expect.equal(camText(operations[0].field("kind")), "pocket");
    Expect.near(camNumber(operations[0].field("depthMm")), 4.0, 1e-6);
    Expect.equal(camNumber(operations[1].field("holeCount")), 4.0);
    Expect.near(camNumber(operations[2].field("depthMm")), 18.0, 1e-6);
    Expect.that(camNumber(done.field("totalCycleTimeSeconds")) > 0.0);
    Expect.that(camNumber(done.field("peakForceN")) > 0.0);
    Expect.that(camNumber(done.field("moveCount")) > 0.0);
    final gcode = camText(done.field("gcode"));
    Expect.equal(camNumber(done.field("gcodeLineCount")), gcode.split("\n").count(line -> line != "") + 0.0);
    Expect.that(gcode.contains("T2 M6"));
    final quiet = call(server, "cam.compile_job", '{"path":$job,"dialect":"grbl","includeGcode":true}');
    final grbl = camText(quiet.field("gcode"));
    Expect.that(!grbl.contains(" M6") && !grbl.contains("G64") && grbl.contains("M0 (load tool T2)"));
    Expect.equal(refusal(server, "cam.compile_job", "{}"), "invalid_input");
  });
}

@:test function camRejectsAFixtureInTheToolPath():Void {
  final source = ok(Files.readText(camFixture("cam-mount-plate.job.hxon")))
    .replace("x = [-90mm, -70mm]", "x = [-65mm, -55mm]");
  final part = ok(Files.readText(camFixture("cam-mount-plate.part.hxon")));
  withCam(server -> {
    final args = '{"source":${jsonText(source)},"partSource":${jsonText(part)}}';
    Expect.equal(refusal(server, "cam.compile_job", args), "compile_failed");
    final message = McpServerTests.problem(server, "cam.compile_job", args);
    Expect.that(message.contains("Clamp L") && message.contains("op_outline"));
  });
}

@:test function camVerifiesAJobByCuttingItsStock():Void {
  final job = jsonText(camFixture("cam-mount-plate.job.hxon"));
  withCam(server -> {
    final done = call(server, "cam.verify_job", '{"path":$job}');
    Expect.equal(camPassed(done), true);
    Expect.equal(camNumber(done.field("contactCount")), 0.0);
    Expect.equal(camList(done.field("gougingLines")).length, 0);
    Expect.equal(camList(done.field("operations")).length, 3);
    Expect.that(camNumber(done.field("removedVolumeMm3")) > 0.0);
    Expect.that(camNumber(done.field("totalCycleTimeSeconds")) > 0.0);
    Expect.that(camNumber(done.field("peakForceN")) > 0.0);
    Expect.that(camNumber(done.field("moveCount")) > 0.0);
    final grbl = call(server, "cam.verify_job", '{"path":$job,"dialect":"grbl"}');
    Expect.equal(camPassed(grbl), true);
    Expect.equal(refusal(server, "cam.verify_job", '{"path":$job,"resolutionMm":0.02}'), "verify_failed");
  });
}

@:test function camVerifiesA3dContouredJob():Void {
  withCam(server -> {
    final args = '{"source":${jsonText(CONTOURED_JOB)},"partSource":${jsonText(CONTOURED_PART)}}';
    final done = call(server, "cam.verify_job", args);
    Expect.equal(camNumber(done.field("contactCount")), 0.0);
    Expect.equal(camList(done.field("gougingLines")).length, 0);
    Expect.equal(camPassed(done), true);
    Expect.equal(camList(done.field("operations")).length, 2);
    Expect.that(camNumber(done.field("removedVolumeMm3")) > 0.0);
  });
}

@:test function camVerifyFindsAPocketCutTooDeep():Void {
  final source = ok(Files.readText(camFixture("cam-mount-plate.job.hxon")))
    .replace('face = "hxon-p1:end" }', 'face = "hxon-p1:end" depth = 6mm }');
  final part = ok(Files.readText(camFixture("cam-mount-plate.part.hxon")));
  withCam(server -> {
    final done = call(server, "cam.verify_job", '{"source":${jsonText(source)},"partSource":${jsonText(part)}}');
    Expect.equal(camPassed(done), false);
    // The 38.3 mm pocket, 2 mm below its floor.
    Expect.near(camNumber(done.field("gougeVolumeMm3")), 38.3 * 38.3 * 2, 150);
    Expect.that(camList(done.field("gougingLines")).length > 0);
  });
}

@:test function camAuthorsAFaceOperationThatVerifies():Void {
  final source = ok(Files.readText(camFixture("cam-mount-plate.job.hxon")));
  final part = ok(Files.readText(camFixture("cam-mount-plate.part.hxon")));
  final op = {
    id: "op_again",
    label: "Pilot \"again\"",
    kind: "pocket",
    toolId: "t1",
    faceName: "hxon-p1:end",
    stepdownMm: 2.0
  };
  final authored = ok(CamJobAuthoring.appendFaceOperation(source, op));
  Expect.that(CamJobAuthoring.appendFaceOperation(authored, op).isErr());
  Expect.that(CamJobAuthoring.appendFaceOperation(source,
    {id: "op_x", label: "X", kind: "pocket", toolId: "t9", faceName: "hxon-p1:end"}).isErr());
  withCam(server -> {
    final args = '{"source":${jsonText(authored)},"partSource":${jsonText(part)}}';
    final compiled = call(server, "cam.compile_job", args);
    final operations = camList(compiled.field("operations"));
    Expect.equal(operations.length, 4);
    Expect.equal(camText(operations[3].field("id")), "op_again");
    Expect.near(camNumber(operations[3].field("stepdownMm")), 2.0, 1e-9);
    Expect.equal(camPassed(call(server, "cam.verify_job", args)), true);
  });
}

@:test function camExportsLinuxCncGcode():Void {
  final directory = ok(TempDir.create("materia-cam"));
  defer directory.dispose();
  final output = '${directory.path.toString()}/plate.ngc';
  final args = '{"path":${jsonText(camFixture("cam-mount-plate.job.hxon"))},"outputPath":${jsonText(output)}}';
  withCam(server -> {
    final done = call(server, "cam.export_gcode", args);
    final gcode = ok(Files.readText(output));
    Expect.equal(camNumber(done.field("lineCount")), gcode.split("\n").count(line -> line != "") + 0.0);
    for (word in ["G0 ", "G1 ", "M3", "M5", "M2"]) Expect.that(gcode.contains(word));
    Expect.that(camNumber(done.field("totalCycleTimeSeconds")) > 0.0 && camNumber(done.field("peakForceN")) > 0.0);
    Expect.equal(refusal(server, "cam.export_gcode", args), "file_exists");
  });
}

@:test function projectExportCompilesAJobAgainstItsPart():Void {
  final directory = ok(TempDir.create("materia-project-cam"));
  defer directory.dispose();
  final output = '${directory.path.toString()}/plate.nc';
  final job = jsonText(camFixture("cam-mount-plate.job.hxon"));
  var expected = "";
  withCam(server -> expected = camText(call(server, "cam.compile_job",
    '{"path":$job,"dialect":"grbl","includeGcode":true}').field("gcode")));
  withCam(server -> {
    // The job leaves depths and feeds to CAM, so only a compile against its part can post it.
    final done = call(server, "project.export_cam", '{"path":$job,"output_path":${jsonText(output)}}');
    Expect.equal(camText(done.field("kind")), "machining-job");
    Expect.equal(camText(done.field("format")), "grbl");
    Expect.equal(camText(done.field("extension")), "nc");
    final gcode = ok(Files.readText(output));
    Expect.equal(gcode, expected);
    Expect.that(gcode.contains("M0 (load tool T2)"));
    Expect.equal(camNumber(done.field("line_count")), gcode.split("\n").count(line -> line != "") + 0.0);
    Expect.that(camNumber(done.field("estimated_cycle_time_s")) > 0.0);
    final linux = call(server, "project.export_cam", '{"path":$job,"format":"linuxcnc"}');
    Expect.equal(camText(linux.field("extension")), "ngc");
    Expect.equal(refusal(server, "project.export_cam", '{"path":$job,"format":"klipper"}'), "post_failed");
  }, "project");
}

@:test function camNestsSheetAndPlateBlanks():Void {
  final directory = ok(TempDir.create("materia-nest"));
  defer directory.dispose();
  final layout = '${directory.path.toString()}/layout.dxf';
  withCam(server -> {
    final parts = '[{"source":${jsonText(SHEET_PANEL)},"quantity":4},'
      + '{"source":${jsonText(BlueprintMcpWave2Tests.SHEET)},"quantity":3}]';
    final done = call(server, "cam.nest_sheet",
      '{"parts":$parts,"sheetWidthMm":600,"sheetHeightMm":400,"outputDxfPath":${jsonText(layout)}}');
    Expect.equal(camNumber(done.field("sheetsUsed")), 1.0);
    Expect.equal(camNumber(done.field("unplacedCount")), 0.0);
    Expect.equal(camList(done.field("placements")).length, 7);
    Expect.near(camNumber(done.field("utilizationPercent")), 100.0 * (4 * 150 * 90 + 3 * 80 * 50) / (600.0 * 400.0),
      0.1);
    Expect.that(ok(Files.readText(layout)).contains("SECTION"));

    // A plate keeps its through holes and leaves out its blind recess; its material gets a sheet of its own.
    final plate = jsonText(camFixture("cam-mount-plate.part.hxon"));
    final mixed = call(server, "cam.nest_sheet", '{"parts":[{"path":$plate,"quantity":2},'
      + '{"source":${jsonText(SHEET_PANEL)},"quantity":1}],"sheetWidthMm":300,"sheetHeightMm":200}');
    Expect.equal(camNumber(mixed.field("sheetsUsed")), 2.0);
    Expect.equal(camNumber(mixed.field("unplacedCount")), 0.0);
    final holes = 4 * Math.PI * 2.75 * 2.75;
    Expect.near(camNumber(mixed.field("utilizationPercent")),
      100.0 * (2 * (110 * 90 - holes) + 150 * 90) / (2 * 300.0 * 200.0), 0.2);

    final small = call(server, "cam.nest_sheet",
      '{"parts":[{"source":${jsonText(SHEET_PANEL)},"quantity":2}],"sheetWidthMm":100,"sheetHeightMm":100}');
    Expect.equal(camNumber(small.field("unplacedCount")), 2.0);
    Expect.equal(camNumber(small.field("sheetsUsed")), 0.0);
  });
}
