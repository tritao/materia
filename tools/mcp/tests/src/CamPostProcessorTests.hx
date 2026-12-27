import std.fs.Files;
import std.fs.Path;
import std.fs.TempDir;
import std.json.Json;
import std.json.JsonValue;
import std.test.Expect;

function camRepoFile(relative:String):String {
  for (prefix in ["", "../", "../../", "../../../"]) {
    final candidate = prefix + relative;
    if (Files.metadata(candidate).isOk()) return candidate;
  }
  throw Exception('Cannot locate repo fixture "$relative" from ${Files.workingDirectory()}');
}

function camJsonText(text:String):String return Json.print(Text(text));

function callExportCam(server:haxeon.mcp.McpProtocol, argsJson:String, refuses:Bool = false):JsonValue {
  final answer =
    server.handle('{"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":"project.export_cam","arguments":$argsJson}}');
  final result = Json.parse(answer ?? "").unwrap().field("result");
  if (result?.field("isError")?.asBool() != refuses) {
    throw Exception('project.export_cam $argsJson: $answer');
  }
  return Json.parse(result?.field("content")?.at(0)?.field("text")?.asText() ?? "").unwrapOr(Null);
}

@:test function cliExportsAllTenAdr006MachinesWithAutoAndExplicitFormats():Void {
  scoped var temp = TempDir.create("materia-c1-all10").unwrap();
  final outDir = Files.canonical(temp.path).unwrap().toString();

  final cases:Array<{
    machine:String,
    variant:String,
    expectedKind:String,
    expectedAutoFormat:String,
    expectedExt:String,
    explicitFormats:Array<String>,
    expectedTokens:Array<String>
  }> = [
    {
      machine: "cnc-router",
      variant: "mount-plate",
      expectedKind: "machining-job",
      expectedAutoFormat: "grbl",
      expectedExt: "nc",
      explicitFormats: ["grbl", "linuxcnc", "gcode"],
      expectedTokens: [
        "%",
        "G21 G90 G17 G94",
        "T1 M6",
        "M3 S16000",
        "T2 M6",
        "M3 S10000",
        "G83",
        "G80",
        "M5",
        "G53 G0 X0.000 Y0.000",
        "M30"
      ]
    },
    {
      machine: "printer",
      variant: "calibration-cube",
      expectedKind: "print-job",
      expectedAutoFormat: "klipper",
      expectedExt: "gcode",
      explicitFormats: ["klipper", "marlin", "gcode"],
      expectedTokens: [
        "; START_PRINT BED_TEMP=60 EXTRUDER_TEMP=210",
        "M140 S60",
        "M104 S210",
        "G28",
        "M190 S60",
        "M109 S210",
        "M83",
        "; LAYER:1 Z=0.200",
        "; LAYER:100 Z=20.000",
        "G1 X",
        "; END_PRINT",
        "M104 S0",
        "M140 S0",
        "M84"
      ]
    },
    {
      machine: "foam-cutter",
      variant: "airfoil-cut",
      expectedKind: "wirecut-job",
      expectedAutoFormat: "xyuv",
      expectedExt: "nc",
      explicitFormats: ["xyuv", "gcode"],
      expectedTokens: [
        "G21 G90 G94",
        "M3 S280",
        "G0 X0.000 Y60.000 U20.000 V60.000",
        "G1 X40.000 Y84.000 U55.000 V80.000 F240.0",
        "M5",
        "G0 X0.000 Y0.000 U0.000 V0.000",
        "M30"
      ]
    },
    {
      machine: "robot-welder",
      variant: "seam-weld",
      expectedKind: "robot-mission",
      expectedAutoFormat: "urscript",
      expectedExt: "script",
      explicitFormats: ["urscript"],
      expectedTokens: [
        "def dual_pass_fixture_seam_weld():",
        "Tool mode: welder",
        "movej(p[0.0000, 0.0000, 0.2000,",
        "movel(p[0.1800, -0.0800, 0.0150,",
        "set_digital_out(0, True)",
        "sleep(0.250)",
        "set_digital_out(0, False)",
        "end"
      ]
    },
    {
      machine: "robot-screwdriver",
      variant: "fastener-grid",
      expectedKind: "robot-mission",
      expectedAutoFormat: "urscript",
      expectedExt: "script",
      explicitFormats: ["urscript"],
      expectedTokens: [
        "def m4_4_point_fastener_grid():",
        "Tool mode: nutrunner",
        "Target torque: 2.40 Nm",
        "movel(p[-0.1200, -0.0800, 0.0100,",
        "set_digital_out(0, True)",
        "end"
      ]
    },
    {
      machine: "gantry-picker",
      variant: "bin-pick",
      expectedKind: "robot-mission",
      expectedAutoFormat: "urscript",
      expectedExt: "script",
      explicitFormats: ["urscript"],
      expectedTokens: [
        "def gantry_bin_pick_and_place_cycle():",
        "Tool mode: gripper",
        "set_payload(1.500)",
        "movel(p[-0.2200, -0.1400, -0.0900,",
        "set_digital_out(0, True)",
        "set_digital_out(0, False)",
        "end"
      ]
    },
    {
      machine: "picking-station",
      variant: "tray-sort",
      expectedKind: "robot-mission",
      expectedAutoFormat: "urscript",
      expectedExt: "script",
      explicitFormats: ["urscript"],
      expectedTokens: [
        "def euro_tote_tray_sort_cycle():",
        "Tool mode: gripper",
        "Joint targets: shuttle=120.00",
        "movel(p[-0.1800, 0.1200, 0.0400,",
        "end"
      ]
    },
    {
      machine: "mobile-base",
      variant: "aisle-patrol",
      expectedKind: "robot-mission",
      expectedAutoFormat: "urscript",
      expectedExt: "script",
      explicitFormats: ["urscript"],
      expectedTokens: [
        "def warehouse_aisle_patrol_loop():",
        "Tool mode: mobile",
        "movel(p[3.0000, 0.0000, 0.0000,",
        "sleep(0.200)",
        "end"
      ]
    },
    {
      machine: "machine-tending",
      variant: "cnc-tend",
      expectedKind: "robot-mission",
      expectedAutoFormat: "urscript",
      expectedExt: "script",
      explicitFormats: ["urscript"],
      expectedTokens: [
        "def cnc_billet_load_unload_cycle():",
        "Tool mode: tending",
        "set_digital_out(1, True)",
        "set_digital_out(1, False)",
        "end"
      ]
    },
    {
      machine: "press-brake",
      variant: "u-channel",
      expectedKind: "press-brake-job",
      expectedAutoFormat: "bend-csv",
      expectedExt: "csv",
      explicitFormats: ["bend-csv"],
      expectedTokens: [
        "station,label,angle_deg,bend_length_mm,v_die_mm,backgauge_x_mm,backgauge_r_mm,ram_stroke_mm,tonnage_t,material,thickness_mm",
        "1,Flange Bend 1 (90 deg),90.00,800.00,16.00,55.00,10.00,70.00,",
        "2,Flange Bend 2 (90 deg),90.00,800.00,16.00,110.00,22.00,70.00,",
        ",steel.mild,2.00"
      ]
    }
  ];

  for (entry in cases) {
    final projectPath = camRepoFile('machines/${entry.machine}/materia.project.hxon');
    final autoOut = Path.of(outDir).join('${entry.machine}-auto.${entry.expectedExt}').toString();
    final autoRes = Json.parse(MateriaCli.execute([
      "export",
      projectPath,
      "--variant",
      entry.variant,
      "--format",
      "auto",
      "-o",
      autoOut
    ]).unwrap()).unwrap();
    Expect.equal(autoRes.field("kind")?.asText() ?? "", entry.expectedKind);
    Expect.equal(autoRes.field("format")?.asText() ?? "", entry.expectedAutoFormat);
    Expect.equal(autoRes.field("extension")?.asText() ?? "", entry.expectedExt);
    Expect.equal(autoRes.field("output_path")?.asText() ?? "", autoOut);
    Expect.that(autoRes.field("valid")?.asBool() == true);
    Expect.that((autoRes.field("line_count")?.asInteger()?.toInt() ?? 0) > 5);
    Expect.that((autoRes.field("estimated_cycle_time_s")?.asNumber() ?? 0.0) > 0.0);

    final autoProgram = Files.readText(autoOut).unwrap();
    for (token in entry.expectedTokens) {
      Expect.that(autoProgram.contains(token));
    }

    for (fmt in entry.explicitFormats) {
      final fmtOut = Path.of(outDir).join('${entry.machine}-$fmt.out').toString();
      final fmtRes =
        Json.parse(MateriaCli.execute(["export", projectPath, "--format", fmt, "-o", fmtOut]).unwrap()).unwrap();
      Expect.equal(fmtRes.field("format")?.asText() ?? "", fmt);
      Expect.that(fmtRes.field("valid")?.asBool() == true);
      final text = Files.readText(fmtOut).unwrap();
      Expect.that(text.byteLength() > 20);
      if (fmt == "linuxcnc") {
        Expect.that(text.contains("G21 G90 G17 G94 G40 G49 G80 G54"));
      }
      if (fmt == "marlin") {
        Expect.that(!text.contains("START_PRINT") && text.contains("M140 S60") && text.contains("M104 S210"));
      }
    }
  }

  // Also verify standalone `.job.hxon` export directly with `-o`
  final standaloneJob = camRepoFile("machines/cnc-router/jobs/mount-plate.job.hxon");
  final standaloneOut = Path.of(outDir).join("standalone-mount-plate.ngc").toString();
  final standaloneRes = Json.parse(MateriaCli.execute([
    "export",
    standaloneJob,
    "--format",
    "linuxcnc",
    "-o",
    standaloneOut
  ]).unwrap()).unwrap();
  Expect.equal(standaloneRes.field("kind")?.asText() ?? "", "machining-job");
  Expect.equal(standaloneRes.field("format")?.asText() ?? "", "linuxcnc");
  Expect.that(Files.readText(standaloneOut).unwrap().contains("G21 G90 G17 G94 G40 G49 G80 G54"));
}

@:test function mcpProjectExportCamCoversAllFiveJobKinds():Void {
  scoped var temp = TempDir.create("materia-c1-mcp").unwrap();
  final outDir = Files.canonical(temp.path).unwrap().toString();

  final session = McpSession();
  defer session.dispose();
  final server = session.protocol();

  // Confirm project.export_cam is advertised in tools/list
  final listed = server.handle('{"jsonrpc":"2.0","id":1,"method":"tools/list"}') ?? "";
  Expect.that(listed.contains('"project.export_cam"'));

  final fiveKinds:Array<{path:String, variant:String, kind:String, format:String, needle:String}> = [
    {
      path: camRepoFile("machines/cnc-router/materia.project.hxon"),
      variant: "mount-plate",
      kind: "machining-job",
      format: "grbl",
      needle: "G21 G90 G17 G94"
    },
    {
      path: camRepoFile("machines/printer/materia.project.hxon"),
      variant: "calibration-cube",
      kind: "print-job",
      format: "klipper",
      needle: "START_PRINT"
    },
    {
      path: camRepoFile("machines/foam-cutter/materia.project.hxon"),
      variant: "airfoil-cut",
      kind: "wirecut-job",
      format: "xyuv",
      needle: "M3 S280"
    },
    {
      path: camRepoFile("machines/robot-welder/materia.project.hxon"),
      variant: "seam-weld",
      kind: "robot-mission",
      format: "urscript",
      needle: "def dual_pass_fixture_seam_weld():"
    },
    {
      path: camRepoFile("machines/press-brake/materia.project.hxon"),
      variant: "u-channel",
      kind: "press-brake-job",
      format: "bend-csv",
      needle: "station,label,angle_deg,"
    }
  ];

  for (entry in fiveKinds) {
    final outPath = Path.of(outDir).join('mcp-${entry.kind}.out').toString();
    final args =
      '{"path":${camJsonText(entry.path)},"variant":${camJsonText(entry.variant)},"format":"auto","output_path":${camJsonText(outPath)}}';
    final res = callExportCam(server, args);
    Expect.equal(res.field("kind")?.asText() ?? "", entry.kind);
    Expect.equal(res.field("format")?.asText() ?? "", entry.format);
    Expect.equal(res.field("output_path")?.asText() ?? "", outPath);
    Expect.that(res.field("valid")?.asBool() == true);
    Expect.that((res.field("line_count")?.asInteger()?.toInt() ?? 0) > 4);
    Expect.that((res.field("estimated_cycle_time_s")?.asNumber() ?? 0.0) > 0.0);
    Expect.that((res.field("preview_head")?.asText() ?? "").contains(entry.needle));
    Expect.that(Files.readText(outPath).unwrap().contains(entry.needle));
  }
}

@:test function flatDxfExportFromSheetMetalUBracketWithZeroOcctLeaks():Void {
  final beforeCounts = CadKit.resourceCountsGetChecked();
  scoped var temp = TempDir.create("materia-c1-sheet-dxf").unwrap();
  final dir = Files.canonical(temp.path).unwrap().toString();

  final uBracketSource = 'part "Sheet U-Bracket" #c1ub {\n'
    + '  length_unit = "mm"\n'
    + '  output = "h1"\n'
    + '  sketch "BaseRect" #sb { profile = "rectangle" width = 100mm height = 60mm plane = "XY" }\n'
    + '  sheetBase "BasePlate" #sh1 { source = #sb material = "steel.mild" thickness = 2mm k_factor = 0.4 }\n'
    + '  sheetFlange "LeftFlange" #fl1 { source = #sh1 wall = 1 edge_id = "left" length = 30mm angle = 90deg radius = 2mm }\n'
    + '  sheetFlange "RightFlange" #fl2 { source = #fl1 wall = 1 edge_id = "right" length = 30mm angle = 90deg radius = 2mm }\n'
    + '  sketch "CenterSlot" #ss { profile = "slot" length = 26mm width = 8mm plane = "XY" }\n'
    + '  sheetCut "SlotCut" #sc1 { source = #fl2 profile = #ss wall = 1 }\n'
    + '  hole "MountHole" #h1 { target = #sc1 diameter = 6mm x = 30mm y = 0mm face_axis = [0, 0, -1] face_position = "max" through_all = true }\n'
    + '}\n';
  final partPath = Path.of(dir).join("u-bracket.part.hxon").toString();
  Files.writeText(partPath, uBracketSource).unwrap();

  // 1. CLI `materia export <sheet.part.hxon> --format flat-dxf -o <out.dxf>`
  final cliDxfPath = Path.of(dir).join("u-bracket-cli.dxf").toString();
  final cliRes =
    Json.parse(MateriaCli.execute(["export", partPath, "--format", "flat-dxf", "-o", cliDxfPath]).unwrap()).unwrap();
  Expect.equal(cliRes.field("kind")?.asText() ?? "", "sheet-flat");
  Expect.equal(cliRes.field("format")?.asText() ?? "", "flat-dxf");
  Expect.equal(cliRes.field("output_path")?.asText() ?? "", cliDxfPath);
  Expect.that(cliRes.field("valid")?.asBool() == true);

  final cliDxf = Files.readText(cliDxfPath).unwrap();
  Expect.that(cliDxf.contains("OUTLINE"));
  Expect.that(cliDxf.contains("BEND_UP"));
  Expect.that(cliDxf.contains("CUTOUTS"));

  // 2. MCP `project.export_cam` with `format: "flat-dxf"`
  final mcpDxfPath = Path.of(dir).join("u-bracket-mcp.dxf").toString();
  final session = McpSession();
  defer session.dispose();
  final server = session.protocol();
  final mcpRes = callExportCam(server,
    '{"path":${camJsonText(partPath)},"format":"flat-dxf","output_path":${camJsonText(mcpDxfPath)}}');
  Expect.equal(mcpRes.field("kind")?.asText() ?? "", "sheet-flat");
  Expect.equal(mcpRes.field("format")?.asText() ?? "", "flat-dxf");
  Expect.that(mcpRes.field("valid")?.asBool() == true);
  final mcpDxf = Files.readText(mcpDxfPath).unwrap();
  Expect.that(mcpDxf.contains("OUTLINE") && mcpDxf.contains("BEND_UP") && mcpDxf.contains("CUTOUTS"));

  session.dispose();
  final afterCounts = CadKit.resourceCountsGetChecked();
  Expect.equal(afterCounts.get_shapeCount(), beforeCounts.get_shapeCount());
  Expect.equal(afterCounts.get_meshCount(), beforeCounts.get_meshCount());
  Expect.equal(afterCounts.get_operationCount(), beforeCounts.get_operationCount());
}

@:test function safetyGuardRefusesOutOfEnvelopeJobsAndMismatchedFormats():Void {
  scoped var temp = TempDir.create("materia-c1-safety").unwrap();
  final dir = Files.canonical(temp.path).unwrap().toString();

  // 1. Standalone job with cut depth exceeding stock thickness (invalid standalone)
  final badStandalonePath = Path.of(dir).join("overdepth.job.hxon").toString();
  final badStandaloneSource = 'machiningJob "Unsafe Deep Cut" {\n'
    + '  version = 1\n'
    + '  units = "mm"\n'
    + '  stock "Thin Plate" { material = "aluminum-6061" x = 100mm y = 100mm z = 5mm }\n'
    + '  tool "Endmill" #t1 { diameter = 6mm flutes = 3 rpm = 12000 }\n'
    + '  operation "Crash Cut" #op1 { kind = "profile" tool = #t1 feedrate = 800 depth = 25mm }\n'
    + '}\n';
  Files.writeText(badStandalonePath, badStandaloneSource).unwrap();
  final refusedOut1 = Path.of(dir).join("must-not-exist-1.nc").toString();
  Expect.that(MateriaCli.execute(["export", badStandalonePath, "--format", "grbl", "-o", refusedOut1]).isErr());
  Expect.that(Files.metadata(refusedOut1).isErr());

  // 2. Project attachment exceeding CNC router X/Y/Z axis travel envelope against real assembly!
  final cncAssemblyAbs =
    materia.project.HxonInput.absolutePath(camRepoFile("machines/cnc-router/cnc-router.assembly.hxon"));
  final oversizedJobPath = Path.of(dir).join("oversized.job.hxon").toString();
  final oversizedJobSource = 'machiningJob "Oversized Travel Violation" {\n'
    + '  version = 1\n'
    + '  units = "mm"\n'
    + '  machine { tool_port = "tool_tip" work_origin_port = "base" spindle_occurrence = "spindle" }\n'
    + '  axis "x" { joint = "j_x_axis" stage = "x_gantry" }\n'
    + '  axis "z" { joint = "j_z_axis" stage = "z_axis" }\n'
    + '  stock "Giant Slab" { material = "aluminum-6061" x = 2500mm y = 100mm z = 20mm }\n'
    + '  tool "Endmill" #t1 { diameter = 6mm flutes = 3 rpm = 16000 }\n'
    + '  operation "Face" #op1 { kind = "facing" tool = #t1 feedrate = 1000 depth = 2mm bounds_x = 2500mm bounds_y = 100mm }\n'
    + '}\n';
  Files.writeText(oversizedJobPath, oversizedJobSource).unwrap();

  final projectPath = Path.of(dir).join("materia.project.hxon").toString();
  final projectSource = 'project "Unsafe CNC Test" {\n'
    + '  version = 1\n'
    + '  default_variant = "unsafe"\n'
    + '  document "CNC" #root { kind = "assembly" source = ${camJsonText(cncAssemblyAbs)} }\n'
    + '  document "Oversized" #job { kind = "machining-job" source = "oversized.job.hxon" }\n'
    + '  variant "unsafe" { label = "Unsafe" root = #root documents = [#job] summary = "Out of envelope" }\n'
    + '}\n';
  Files.writeText(projectPath, projectSource).unwrap();

  final refusedOut2 = Path.of(dir).join("must-not-exist-2.nc").toString();
  final cliErr = MateriaCli.execute([
    "export",
    projectPath,
    "--variant",
    "unsafe",
    "--format",
    "auto",
    "-o",
    refusedOut2
  ]);
  Expect.that(cliErr.isErr());
  Expect.that(Files.metadata(refusedOut2).isErr());

  final session = McpSession();
  defer session.dispose();
  final server = session.protocol();
  _ = callExportCam(server,
    '{"path":${camJsonText(projectPath)},"variant":"unsafe","format":"auto","output_path":${camJsonText(refusedOut2)}}',
    true);
  Expect.that(Files.metadata(refusedOut2).isErr());

  // 3. Incompatible format for job kind is rejected cleanly
  final validCncProj = camRepoFile("machines/cnc-router/materia.project.hxon");
  Expect.that(MateriaCli.execute(["export", validCncProj, "--format", "urscript"]).isErr());
  _ = callExportCam(server, '{"path":${camJsonText(validCncProj)},"format":"bend-csv"}', true);
}
