import DirectModelingMcpTests.ok;
import McpServerTests.call;
import McpServerTests.jsonText;
import McpServerTests.refusal;
import McpServerTests.repoFile;
import haxeon.mcp.McpProtocol;
import std.fs.Files;
import std.fs.TempDir;
import std.json.JsonValue;
import std.test.Expect;

final RIG = 'assembly "Rig" #rig {\n'
  + '  length_unit = "mm"\n'
  + '  use "frame" { component = "machinekit:extrusion-frame" version = "1" }\n'
  + '  param "span" { value = 600mm export = true }\n'
  + '  component "Base" #frame {\n'
  + '    of = "frame"\n'
  + '    set "width" { value = param.span.value }\n'
  + '    set "depth" { value = 500mm }\n'
  + '    set "height" { value = 400mm }\n'
  + '  }\n'
  + '}\n';

final SHEET = 'part "Bracket" #sh0 {\n'
  + '  length_unit = "mm"\n'
  + '  constrained "Base" #s1 {\n'
  + '    plane = "XY"\n'
  + '    point #p1 { x = -40mm y = -25mm }\n'
  + '    point #p2 { x = 40mm y = -25mm }\n'
  + '    point #p3 { x = 40mm y = 25mm }\n'
  + '    point #p4 { x = -40mm y = 25mm }\n'
  + '    line #l1 { start = "p1" end = "p2" }\n'
  + '    line #l2 { start = "p2" end = "p3" }\n'
  + '    line #l3 { start = "p3" end = "p4" }\n'
  + '    line #l4 { start = "p4" end = "p1" }\n'
  + '  }\n'
  + '  sheetBase "Wall" #sb1 { source = #s1 material = "steel.mild" thickness = 2mm k_factor = 0.4 }\n'
  + '}\n';

/** Runs `body` on a fresh session, and checks that it leaves no kernel handle behind. */
function withoutLeaks(body:(McpProtocol) -> Void):Void {
  final before = CadKit.resourceCountsGetChecked();
  {
    final session = McpSession();
    defer session.dispose();
    body(session.protocol());
  }
  final after = CadKit.resourceCountsGetChecked();
  Expect.equal(after.get_shapeCount(), before.get_shapeCount());
  Expect.equal(after.get_meshCount(), before.get_meshCount());
  Expect.equal(after.get_operationCount(), before.get_operationCount());
}

function real(value:Null<JsonValue>):Float return value?.asNumber() ?? Math.NaN;

function word(value:Null<JsonValue>):String return value?.asText() ?? "";

function list(value:Null<JsonValue>):Array<JsonValue> return value?.asList() ?? [];

function byId(values:Null<JsonValue>, id:String):JsonValue {
  final found = list(values).find(item -> word(item.field("id")) == id);
  if (found == null) throw Exception('no entry "$id" in ${values?.toString()}');
  return found;
}

/** Runs one `blueprint.edit` on `source` and requires it to validate. */
function edited(server:McpProtocol, source:String, fields:String):JsonValue {
  final result = call(server, "blueprint.edit", '{"source":${jsonText(source)},$fields}');
  if (result.field("ok")?.asBool() != true) throw Exception('$fields: ${result.toString()}');
  return result;
}

@:test function inspectReportsEverySectionOfAMachineInOneCall():Void {
  final path = jsonText(repoFile("machines/xyz-stage/xyz-stage.assembly.hxon"));
  withoutLeaks(server -> {
    final report = call(server, "blueprint.inspect",
      '{"path":$path,"include":["summary","poses","mates","mass","bom","clashes","joints"]}');
    final summary = report.field("summary");
    Expect.equal(word(summary?.field("name")), "XYZ Stage");
    Expect.equal(real(summary?.field("resolvedCount")), 4.0);
    Expect.equal(real(summary?.field("unresolvedCount")), 0.0);
    Expect.equal(list(summary?.field("parameters")).length, 3);
    Expect.equal(list(summary?.field("diagnostics")).length, 0);

    final frame = byId(report.field("poses"), "frame");
    Expect.equal(word(frame.field("componentId")), "machinekit:extrusion-frame");
    Expect.equal(list(frame.field("positionMm")).length, 3);
    Expect.equal(list(frame.field("quaternion")).length, 4);
    Expect.that(real(frame.field("bounds")?.field("size")?.field("x")) > 500.0);

    final mates = list(report.field("mates"));
    Expect.equal(mates.length, 3);
    for (mate in mates) {
      Expect.equal(word(mate.field("from")?.field("status")), "ResolvedExact");
      Expect.equal(word(mate.field("to")?.field("status")), "ResolvedExact");
    }
    Expect.equal(real(byId(report.field("mates"), "m_x").field("dof")), 0.0);
    Expect.equal(real(byId(report.field("mates"), "j_x_axis").field("dof")), 1.0);

    final mass = report.field("mass");
    final total = real(mass?.field("totalMassKg"));
    Expect.that(total > 1.0);
    var summed = 0.0;
    for (item in list(mass?.field("occurrences"))) summed += real(item.field("massKg"));
    Expect.near(summed, total, 1e-6);
    Expect.equal(list(mass?.field("centerOfGravityMm")).length, 3);
    Expect.that(real(mass?.field("principalInertiaKgM2")?.at(0)) > 0.0);

    var lineMass = 0.0;
    var quantity = 0.0;
    for (line in list(report.field("bom")?.field("lines"))) {
      lineMass += real(line.field("totalMassKg"));
      quantity += real(line.field("quantity"));
    }
    Expect.equal(quantity, 4.0);
    Expect.near(lineMass, total, 1e-6);
    Expect.that(list(report.field("bom")?.field("purchasing")).length >= 3);

    Expect.that(report.field("clashes")?.field("ok")?.asBool() == true);
    Expect.equal(list(report.field("clashes")?.field("overlaps")).length, 0);
    Expect.equal(list(report.field("joints")).length, 2);
    Expect.equal(word(byId(report.field("joints"), "j_y_axis").field("unit")), "mm");

    // Left out, `include` gives summary, poses and mates.
    final brief = call(server, "blueprint.inspect", '{"path":$path}');
    Expect.equal(list(brief.field("poses")).length, 4);
    Expect.that(brief.field("mass")?.field("totalMassKg")?.asNumber() == null);
    Expect.equal(refusal(server, "blueprint.inspect", '{"path":$path,"include":["colour"]}'), "invalid_input");
    Expect.equal(refusal(server, "blueprint.inspect", '{"path":$path,"variant":"nothing"}'), "unknown_variant");
  });
}

@:test function inspectNamesAMissingPortAndAppliesAVariant():Void {
  final source = RIG.replace('  param "span"',
    '  variant "tall" #v_tall { of = "frame" set "height" { value = 1500mm } }\n  param "span"')
    .replace('set "height" { value = 400mm }\n', '\n')
    .replace('  component "Base" #frame {', '  component "Other" #other { of = "frame" }\n'
    + '  mate "Bad" #m_bad { from = "frame.nowhere" to = "other.base_center" kind = "fixed" }\n'
    + '  component "Base" #frame {');
  withoutLeaks(server -> {
    final plain = call(server, "blueprint.inspect", '{"source":${jsonText(source)}}');
    final end = byId(plain.field("mates"), "m_bad").field("from");
    Expect.equal(word(end?.field("status")), "Missing");
    Expect.equal(word(list(plain.field("summary")?.field("variants"))[0].field("label")), "tall");
    final tall = call(server, "blueprint.inspect", '{"source":${jsonText(source)},"variant":"tall"}');
    final height = real(byId(tall.field("poses"), "frame").field("bounds")?.field("size")?.field("z"));
    final usual = real(byId(plain.field("poses"), "frame").field("bounds")?.field("size")?.field("z"));
    Expect.that(height > usual + 400.0, 'variant height $height against $usual');
  });
}

@:test function editAppliesEveryModeToSourceAndToAFile():Void {
  final directory = ok(TempDir.create());
  defer directory.dispose();
  final path = '${directory.path}/rig.assembly.hxon';
  withoutLeaks(server -> {
    final steps = [
      '"mode":"insert","componentId":"machinekit:linear-stage","id":"stage","label":"Stage",'
        + '"positionMm":[0,0,600],"inputs":[{"name":"travel","value":"100mm"}]',
      '"mode":"add_mate","kind":"fixed","id":"m_stage","fromInstance":"frame","fromPort":"top_center",'
        + '"toInstance":"stage","toPort":"base_mount"',
      '"mode":"add_pattern","kind":"linear","sourceOccurrence":"frame","id":"row","count":2,"spacingMm":900,'
        + '"axis":[0,1,0]',
      '"mode":"set_param","name":"span","value":"700mm"',
      '"mode":"set_material","id":"stage","material":"stainless-304"'
    ];
    var source = RIG;
    ok(Files.writeText(path, RIG));
    for (step in steps) {
      final bySource = edited(server, source, step);
      final byPath = call(server, "blueprint.edit", '{"path":${jsonText(path)},"write":true,$step}');
      Expect.that(byPath.field("ok")?.asBool() == true);
      Expect.that(word(byPath.field("wrotePath")).endsWith("rig.assembly.hxon"));
      source = word(bySource.field("source"));
      Expect.equal(ok(Files.readText(path)), source);
      Expect.equal(word(byPath.field("source")), source);
    }
    Expect.that(source.contains("700mm") && source.contains("stainless-304"));

    final report = call(server, "blueprint.inspect", '{"path":${jsonText(path)},"include":["summary","mates"]}');
    // The frame, the stage and the patterned copy of the frame.
    Expect.equal(real(report.field("summary")?.field("resolvedCount")), 3.0);
    Expect.equal(word(byId(report.field("mates"), "m_stage").field("to")?.field("status")), "ResolvedExact");

    final patterns = [
      '"mode":"add_pattern","kind":"grid","sourceOccurrence":"frame","count":2,"spacingMm":900,'
        + '"count2":2,"spacing2Mm":900,"axis2":[0,0,1]',
      '"mode":"add_pattern","kind":"circular","sourceOccurrence":"frame","count":3,"centerMm":[2000,0,0],'
        + '"axis":[0,0,1]',
      '"mode":"add_pattern","kind":"mirror","sourceOccurrence":"frame","planeOriginMm":[2000,0,0],'
        + '"planeNormal":[1,0,0]'
    ];
    for (step in patterns) {
      _ = edited(server, RIG, step);
    }
    // Each remaining mate kind, between the frame and a stage that nothing else places.
    final loose = word(edited(server, RIG, steps[0]).field("source"));
    final ends = '"fromInstance":"frame","fromPort":"top_center","toInstance":"stage","toPort":"base_mount"';
    for (mate in [
      '"kind":"coaxial"',
      '"kind":"planar"',
      '"kind":"parallel"',
      '"kind":"perpendicular"',
      '"kind":"distance","offsetMm":25',
      '"kind":"angle","angleDeg":90',
      '"kind":"revolute","mateAxis":"z","min":-90,"max":90',
      '"kind":"prismatic","mateAxis":"x","min":-10,"max":10'
    ]) {
      final added = edited(server, loose, '"mode":"add_mate","id":"m_new",$ends,$mate');
      Expect.equal(word(added.field("id")), "m_new");
    }
  });
}

@:test function editRefusesForeignFieldsAndNeverWritesABrokenAssembly():Void {
  final directory = ok(TempDir.create());
  defer directory.dispose();
  final path = '${directory.path}/rig.assembly.hxon';
  ok(Files.writeText(path, RIG));
  withoutLeaks(server -> {
    final given = '"source":${jsonText(RIG)}';
    function refused(fields:String):String return refusal(server, "blueprint.edit", '{$given,$fields}');
    Expect.equal(refused('"mode":"set_param","name":"span","value":"1mm","material":"steel"'), "invalid_input");
    Expect.equal(refused('"mode":"set_param","name":"nothing","value":"1mm"'), "unknown_param");
    Expect.equal(refused('"mode":"set_material","id":"frame","material":"unobtainium"'), "unknown_material");
    Expect.equal(refused('"mode":"insert"'), "invalid_input");
    Expect.equal(refused('"mode":"insert","componentId":"machinekit:linear-stage","write":true'), "invalid_input");
    Expect.equal(refused('"mode":"add_pattern","kind":"mirror","sourceOccurrence":"frame","count":2'),
      "invalid_input");
    Expect.equal(refused('"mode":"add_mate","kind":"fixed","fromInstance":"frame","fromPort":"top_center",'
      + '"toInstance":"frame","toPort":"base_center","count":2'), "invalid_input");
    // The request schema turns away an unknown mode before the command runs.
    final unknown = server.handle('{"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":"blueprint.edit",'
      + '"arguments":{$given,"mode":"explode"}}}') ?? "";
    Expect.that(unknown.contains("must match the pattern"));

    final broken = call(server, "blueprint.edit", '{"path":${jsonText(path)},"write":true,"mode":"add_mate",'
      + '"kind":"parallel","fromInstance":"frame","fromPort":"nowhere","toInstance":"ghost","toPort":"x"}');
    Expect.that(broken.field("ok")?.asBool() == false);
    Expect.that(list(broken.field("diagnostics")).length > 0);
    Expect.that(broken.field("wrotePath")?.asText() == null);
    Expect.equal(ok(Files.readText(path)), RIG);
  });
}

@:test function cadExportWritesEveryFormatFromSource():Void {
  final directory = ok(TempDir.create());
  defer directory.dispose();
  final dir = directory.path.toString();
  final source = '"source":${jsonText(DirectModelingMcpTests.PLAIN_BLOCK)}';
  withoutLeaks(server -> {
    for (format in ["step", "stl", "svg_views"]) {
      final out = '$dir/plain.$format';
      final done = call(server, "cad.export", '{$source,"format":"$format","outputPath":${jsonText(out)}}');
      Expect.equal(real(done.field("byteSize")), ok(Files.metadata(out)).size.toInt() + 0.0);
      Expect.that(real(done.field("byteSize")) > 0.0);
      Expect.equal(refusal(server, "cad.export", '{$source,"format":"$format","outputPath":${jsonText(out)}}'),
        "file_exists");
    }
    final flat = '$dir/flat.dxf';
    _ = call(server, "cad.export", '{"source":${jsonText(SHEET)},"format":"flat_dxf","outputPath":${jsonText(flat)}}');
    Expect.that(ok(Files.readText(flat)).contains("SECTION"));
    final other = jsonText('$dir/other');
    Expect.equal(refusal(server, "cad.export", '{$source,"format":"flat_dxf","outputPath":$other}'),
      "not_sheet_metal");
    Expect.equal(refusal(server, "cad.export", '{$source,"format":"step","width":400,"outputPath":$other}'),
      "invalid_input");
    Expect.equal(refusal(server, "cad.export", '{$source,"format":"step","body":"lid","outputPath":$other}'),
      "unknown_body");
    Expect.equal(refusal(server, "cad.export", '{"format":"step","outputPath":$other}'), "no_document");
  });
}

@:test function blueprintExportWritesArtifactsFromSource():Void {
  final directory = ok(TempDir.create());
  defer directory.dispose();
  final dir = directory.path.toString();
  final machine = repoFile("machines/xyz-stage/xyz-stage.assembly.hxon");
  final given = '"source":${jsonText(ok(Files.readText(machine)))},"sourcePath":${jsonText(machine)}';
  withoutLeaks(server -> {
    for (format in ["bom_json", "bom_csv", "stl", "mjcf"]) {
      final out = '$dir/xyz.$format';
      final done = call(server, "blueprint.export", '{$given,"format":"$format","outputPath":${jsonText(out)}}');
      Expect.equal(word(done.field("outputPath")), out);
      Expect.that(ok(Files.metadata(out)).size.toInt() > 0);
    }
  });
}

@:test function blueprintExportDrawsAnExplodedAssembly():Void {
  final directory = ok(TempDir.create());
  defer directory.dispose();
  final dir = directory.path.toString();
  final machine = jsonText(repoFile("machines/xyz-stage/xyz-stage.assembly.hxon"));
  withoutLeaks(server -> {
    function drawn(name:String, format:String, fields:String):String {
      final out = '$dir/$name';
      _ = call(server, "blueprint.export",
        '{"path":$machine,"format":"$format","outputPath":${jsonText(out)}$fields}');
      return ok(Files.readText(out));
    }
    final exploded = ',"explode":0.6,"explodeMode":"mate_axis","autoBalloons":true';
    final svg = drawn("exploded.svg", "drawing_svg", exploded);
    Expect.that(svg.contains('data-style="explode-trail"') && svg.contains('stroke-dasharray="6 1.5 1.5 1.5"'));
    Expect.that(svg.contains("MASS (kg)"));
    Expect.that(svg.contains('data-style="balloon"'));
    Expect.that(!svg.contains('data-style="dimension"'));
    final dxf = drawn("exploded.dxf", "drawing_dxf", exploded);
    Expect.that(dxf.contains("0\nLINE\n8\nEXPLODE_TRAILS\n"));
    // Left out, the mode is the mate axis.
    Expect.equal(drawn("default.svg", "drawing_svg", ',"explode":0.6'), svg);
    Expect.that(drawn("radial.svg", "drawing_svg", ',"explode":0.6,"explodeMode":"radial"') != svg);

    final assembled = drawn("assembled.svg", "drawing_svg", "");
    Expect.that(!assembled.contains('data-style="explode-trail"') && assembled.contains('data-style="dimension"'));
    Expect.that(!drawn("plain.svg", "drawing_svg", ',"autoBalloons":false').contains('data-style="balloon"'));
  });
}
