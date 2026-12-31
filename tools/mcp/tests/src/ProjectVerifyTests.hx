import materia.component.Blueprint;
import materia.component.Blueprint.BlueprintFacet;
import materia.component.Blueprint.BlueprintFeature;
import materia.component.Blueprint.BlueprintPort;
import materia.component.Blueprint.BlueprintPose;
import materia.component.ComponentDescriptor;
import materia.component.ComponentRegistry;
import materia.cad.blueprint.commands.ExtensionCatalog;
import materia.cad.blueprint.commands.ExtensionCatalog.MateriaExtension;
import haxeon.mcp.McpProtocol;
import materia.extensions.MateriaExtensions;
import std.expression.Value;
import std.fs.Files;
import std.fs.TempDir;
import std.json.Json;
import std.json.JsonValue;
import std.test.Expect;

function verifyRepoFile(relative:String):String {
  for (prefix in ["", "../", "../../", "../../../"]) {
    final candidate = prefix + relative;
    if (Files.metadata(candidate).isOk()) return candidate;
  }
  throw Exception('Cannot locate repo fixture "$relative" from ${Files.workingDirectory()}');
}

function verifyJsonText(text:String):String return Json.print(Text(text));

function verifyMcpCall(server:McpProtocol, name:String, args:String):{
  isError:Bool,
  payload:JsonValue,
  errorCode:String
} {
  final answer =
    server.handle('{"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":"$name","arguments":$args}}');
  final result = Json.parse(answer ?? "").unwrap().field("result");
  final isErr = result?.field("isError")?.asBool() == true;
  final text = result?.field("content")?.at(0)?.field("text")?.asText() ?? "";
  final payload = Json.parse(text).unwrapOr(Null);
  final errorCode = result?.field("structuredContent")?.field("error")?.field("code")?.asText() ?? "";
  return {isError: isErr, payload: payload, errorCode: errorCode};
}

function assertZeroOcctLeaks(before:CadKit.ResourceCounts):Void {
  final after = CadKit.resourceCountsGetChecked();
  Expect.equal(after.get_shapeCount(), before.get_shapeCount());
  Expect.equal(after.get_meshCount(), before.get_meshCount());
  Expect.equal(after.get_operationCount(), before.get_operationCount());
}

private class PricedTestExtension implements MateriaExtension {
  public function new() {}

  public function id():String return "test.priced-block.ext";

  public function registerBlueprints(registry:ComponentRegistry):Result<Void, String> {
    final desc = ComponentDescriptor({
      id: "test.priced-block",
      label: "Priced Test Block",
      version: "1.0.0",
      sourceKind: Code
    }, [], [], (_inputs, _host) -> {
      final features = [
        BlueprintFeature("body", "box", [
          "x" => Value.Number(40.0, "length"),
          "y" => Value.Number(40.0, "length"),
          "z" => Value.Number(20.0, "length")
        ])
      ];
      final ports = [BlueprintPort.datum("base", "mount", BlueprintPose.identity())];
      final facets = [
        BlueprintFacet("machinekit.purchasing", [
          "partNumber" => Value.Text("TEST-BLK-40"),
          "description" => Value.Text("Priced Aluminum Test Block"),
          "manufacturer" => Value.Text("TestCo"),
          "mass" => Value.Number(1.25, "mass"),
          "unitCostUsd" => Value.Number(240.0, "")
        ])
      ];
      Ok(Blueprint("test.priced-block", "1.0.0", Blueprint.featuresBody(features), ports, facets, []));
    });
    return registry.register(desc);
  }
}

@:test function verifyGateAllFiveJobKindsAndBareAssemblyWithGeometryAndZeroLeaks():Void {
  final beforeCounts = CadKit.resourceCountsGetChecked();

  final targets = [
    {
      path: verifyRepoFile("machines/cnc-router/materia.project.hxon"),
      variant: "mount-plate",
      jobKind: "machining-job",
      expectJobs: 1
    },
    {
      path: verifyRepoFile("machines/printer/materia.project.hxon"),
      variant: "calibration-cube",
      jobKind: "print-job",
      expectJobs: 1
    },
    {
      path: verifyRepoFile("machines/foam-cutter/materia.project.hxon"),
      variant: "airfoil-cut",
      jobKind: "wirecut-job",
      expectJobs: 1
    },
    {
      path: verifyRepoFile("machines/robot-welder/materia.project.hxon"),
      variant: "seam-weld",
      jobKind: "robot-mission",
      expectJobs: 1
    },
    {
      path: verifyRepoFile("machines/press-brake/materia.project.hxon"),
      variant: "u-channel",
      jobKind: "press-brake-job",
      expectJobs: 1
    },
    {
      path: verifyRepoFile("machines/xyz-stage/materia.project.hxon"),
      variant: "",
      jobKind: "",
      expectJobs: 0
    }
  ];

  for (t in targets) {
    final raw = MateriaCli.execute(["verify", t.path]).unwrap();
    final json = Json.parse(raw).unwrap();
    Expect.equal(json.field("kind")?.asText() ?? "", "verify");
    Expect.that(json.field("passed")?.asBool() == true, '${t.path} passed');
    if (t.variant != "") {
      Expect.equal(json.field("variant")?.asText() ?? "", t.variant);
    }

    final summary = json.field("summary");
    Expect.equal(summary?.field("errors")?.asInteger()?.toInt() ?? -1, 0);
    Expect.equal(summary?.field("checks_passed")?.asInteger()?.toInt() ?? -1, 5);
    Expect.equal(summary?.field("checks_total")?.asInteger()?.toInt() ?? -1, 5);

    final checks = json.field("checks");
    final lock = checks?.field("lockfile");
    Expect.that(lock?.field("passed")?.asBool() == true);
    Expect.equal(lock?.field("status")?.asText() ?? "", "pinned");

    final geom = checks?.field("geometry");
    Expect.that(geom?.field("passed")?.asBool() == true);
    Expect.that(geom?.field("skipped")?.asBool() == false);
    final solids = geom?.field("solids")?.asInteger()?.toInt() ?? 0;
    Expect.that(solids > 0, '${t.path} compiled solids > 0');
    Expect.equal(geom?.field("valid_solids")?.asInteger()?.toInt() ?? -1, solids);
    Expect.equal(geom?.field("interferences")?.asInteger()?.toInt() ?? -1, 0);
    Expect.equal(geom?.field("sweep_collisions")?.asInteger()?.toInt() ?? -1, 0);
    Expect.that((geom?.field("total_volume_mm3")?.asNumber() ?? 0.0) > 0.0);
    Expect.equal(geom?.field("bounds_mm")?.asList()?.length ?? 0, 6);
    Expect.equal(geom?.field("size_mm")?.asList()?.length ?? 0, 3);

    final jobs = checks?.field("jobs");
    Expect.that(jobs?.field("passed")?.asBool() == true);
    Expect.equal(jobs?.field("count")?.asInteger()?.toInt() ?? -1, t.expectJobs);
    if (t.expectJobs > 0) {
      final atts = jobs?.field("attachments")?.asList() ?? [];
      Expect.equal(atts.length, t.expectJobs);
      Expect.equal(atts[0].field("kind")?.asText() ?? "", t.jobKind);
      Expect.that(atts[0].field("valid")?.asBool() == true);
    }

    final cycle = checks?.field("cycle_time");
    Expect.that(cycle?.field("passed")?.asBool() == true);
    final estSec = cycle?.field("estimated_seconds")?.asNumber() ?? -1.0;
    if (t.expectJobs > 0) {
      Expect.that(estSec > 0.0, '${t.path} estimated cycle time > 0 (got $estSec)');
    } else {
      Expect.near(estSec, 0.0, 1e-6);
    }

    final bom = checks?.field("bom");
    Expect.that(bom?.field("passed")?.asBool() == true);
    Expect.that((bom?.field("lines")?.asInteger()?.toInt() ?? 0) > 0);
    Expect.that((bom?.field("total_parts")?.asInteger()?.toInt() ?? 0) > 0);
    Expect.that((bom?.field("estimated_mass_kg")?.asNumber() ?? 0.0) > 0.0, '${t.path} mass > 0');
  }

  // Standalone .assembly.hxon verification + --human output formatting
  final xyzAsm = verifyRepoFile("machines/xyz-stage/xyz-stage.assembly.hxon");
  final asmRaw = MateriaCli.execute(["verify", xyzAsm]).unwrap();
  final asmJson = Json.parse(asmRaw).unwrap();
  Expect.that(asmJson.field("passed")?.asBool() == true);
  Expect.equal(asmJson.field("checks")?.field("lockfile")?.field("status")?.asText() ?? "", "pinned");
  Expect.that((asmJson.field("checks")?.field("geometry")?.field("solids")?.asInteger()?.toInt() ?? 0) > 0);

  final humanText = MateriaCli.execute(["verify", xyzAsm, "--skip-geometry", "--human"]).unwrap();
  Expect.that(humanText.startsWith("PASS "));
  Expect.that(humanText.contains("lockfile:"));
  Expect.that(humanText.contains("geometry:   skipped"));

  assertZeroOcctLeaks(beforeCounts);
}

@:test function verifyGateSkipGeometryAcrossAll20Adr006Machines():Void {
  final beforeCounts = CadKit.resourceCountsGetChecked();
  final machines = [
    "bench-mill",
    "cabinet-assembly",
    "cnc-router",
    "cobot-arm",
    "corexy",
    "foam-cutter",
    "gantry-picker",
    "gantry-welder",
    "machine-tending",
    "mobile-base",
    "overhead-arm",
    "picking-station",
    "press-brake",
    "printer",
    "robot-arm",
    "robot-screwdriver",
    "robot-welder",
    "sheet-router",
    "track-arm",
    "xyz-stage"
  ];
  Expect.equal(machines.length, 20);

  for (name in machines) {
    final projectPath = verifyRepoFile('machines/$name/materia.project.hxon');
    final raw = MateriaCli.execute(["verify", projectPath, "--skip-geometry"]).unwrap();
    final json = Json.parse(raw).unwrap();
    Expect.that(json.field("passed")?.asBool() == true, 'machine "$name" failed verify --skip-geometry: $raw');
    Expect.equal(json.field("summary")?.field("errors")?.asInteger()?.toInt() ?? -1, 0);
    Expect.equal(json.field("summary")?.field("checks_passed")?.asInteger()?.toInt() ?? -1, 5);
    Expect.equal(json.field("checks")?.field("lockfile")?.field("status")?.asText() ?? "", "pinned");
    Expect.that(json.field("checks")?.field("geometry")?.field("skipped")?.asBool() == true);
    Expect.that(json.field("checks")?.field("jobs")?.field("passed")?.asBool() == true);
    Expect.that((json.field("checks")?.field("bom")?.field("lines")?.asInteger()?.toInt() ?? 0) > 0);
  }

  assertZeroOcctLeaks(beforeCounts);
}

@:test function verifyGateRejectsBudgetEnvelopeAndLockfileDriftFailures():Void {
  final beforeCounts = CadKit.resourceCountsGetChecked();
  final cncProject = verifyRepoFile("machines/cnc-router/materia.project.hxon");

  // 1. --max-cycle-time 0.1 exceeded
  final cycleFail = MateriaCli.execute(["verify", cncProject, "--skip-geometry", "--max-cycle-time", "0.1"]);
  Expect.that(cycleFail.isErr());
  final cycleJson = Json.parse(switch cycleFail {
    case Err(msg): msg;
    case Ok(_): "";
  }).unwrap();
  Expect.that(cycleJson.field("passed")?.asBool() == false);
  Expect.that(cycleJson.field("checks")?.field("cycle_time")?.field("passed")?.asBool() == false);
  Expect.equal(cycleJson.field("summary")?.field("checks_passed")?.asInteger()?.toInt() ?? -1, 4);
  final cycleFindings = cycleJson.field("findings")?.asList() ?? [];
  Expect.that(cycleFindings.any(f -> (f.field("code")?.asText() ?? "") == "budget.cycle_time_exceeded"));

  // 2. --max-mass 0.001 exceeded
  final massFail = MateriaCli.execute(["verify", cncProject, "--skip-geometry", "--max-mass", "0.001"]);
  Expect.that(massFail.isErr());
  final massJson = Json.parse(switch massFail {
    case Err(msg): msg;
    case Ok(_): "";
  }).unwrap();
  Expect.that(massJson.field("passed")?.asBool() == false);
  Expect.that(massJson.field("checks")?.field("bom")?.field("passed")?.asBool() == false);
  final massFindings = massJson.field("findings")?.asList() ?? [];
  Expect.that(massFindings.any(f -> (f.field("code")?.asText() ?? "") == "budget.mass_exceeded"));

  // 3. --max-cost exceeded & passed on a component with explicit purchasing cost facet
  scoped var temp = TempDir.create().unwrap();
  final costAsmPath = temp.path.join("priced.assembly.hxon");
  final costAsmSource = [
    'assembly "Priced Cell" {',
    '  length_unit = "mm"',
    '  use "blk" { component = "test.priced-block" }',
    '  component "Block" #b1 { of = "blk" x = 0mm y = 0mm z = 0mm }',
    '}'
  ].join("\n");
  Files.writeText(costAsmPath, costAsmSource).unwrap();

  final customCatalog = MateriaExtensions.createBuiltin().withExtension(PricedTestExtension());

  final costFail = MateriaCli.execute(["verify", costAsmPath.toString(), "--max-cost", "100"], customCatalog);
  Expect.that(costFail.isErr());
  final costFailJson = Json.parse(switch costFail {
    case Err(msg): msg;
    case Ok(_): "";
  }).unwrap();
  Expect.that(costFailJson.field("passed")?.asBool() == false);
  Expect.that(costFailJson.field("checks")?.field("bom")?.field("passed")?.asBool() == false);
  Expect.near(costFailJson.field("checks")?.field("bom")?.field("estimated_cost_usd")?.asNumber() ?? 0.0, 240.0, 1e-3);
  final costFindings = costFailJson.field("findings")?.asList() ?? [];
  Expect.that(costFindings.any(f -> (f.field("code")?.asText() ?? "") == "budget.cost_exceeded"));

  final costPass = MateriaCli.execute(["verify", costAsmPath.toString(), "--max-cost", "300"], customCatalog);
  Expect.that(costPass.isOk());

  // 4. Out-of-envelope attached job rejected in isolated temp project
  final envDir = temp.path.join("envelope-fail");
  Files.createDirectory(envDir).unwrap();
  Files.createDirectory(envDir.join("parts")).unwrap();
  Files.createDirectory(envDir.join("jobs")).unwrap();
  Files.writeText(envDir.join("materia.project.hxon"),
    Files.readText(verifyRepoFile("machines/cnc-router/materia.project.hxon")).unwrap()).unwrap();
  Files.writeText(envDir.join("cnc-router.assembly.hxon"),
    Files.readText(verifyRepoFile("machines/cnc-router/cnc-router.assembly.hxon")).unwrap()).unwrap();
  Files.writeText(envDir.join("materia.lock.hxon"),
    Files.readText(verifyRepoFile("machines/cnc-router/materia.lock.hxon")).unwrap()).unwrap();
  Files.writeText(envDir.join("parts").join("nema-mount-plate.part.hxon"),
    Files.readText(verifyRepoFile("machines/cnc-router/parts/nema-mount-plate.part.hxon")).unwrap()).unwrap();
  final oversizedJob = Files.readText(verifyRepoFile("machines/cnc-router/jobs/mount-plate.job.hxon"))
    .unwrap()
    .replace("x = 120mm", "x = 1500mm");
  Files.writeText(envDir.join("jobs").join("mount-plate.job.hxon"), oversizedJob).unwrap();

  final envFail = MateriaCli.execute(["verify", envDir.join("materia.project.hxon").toString(), "--skip-geometry"]);
  Expect.that(envFail.isErr());
  final envJson = Json.parse(switch envFail {
    case Err(msg): msg;
    case Ok(_): "";
  }).unwrap();
  Expect.that(envJson.field("passed")?.asBool() == false);
  Expect.that(envJson.field("checks")?.field("jobs")?.field("passed")?.asBool() == false);
  final envFindings = envJson.field("findings")?.asList() ?? [];
  Expect.that(envFindings.any(f -> (f.field("check")?.asText() ?? "") == "jobs"
    && (f.field("message")?.asText() ?? "").contains("travel envelope exceeded")));

  // 5. Lockfile drift rejected in isolated temp assembly copy
  final driftDir = temp.path.join("lock-drift");
  Files.createDirectory(driftDir).unwrap();
  Files.writeText(driftDir.join("xyz-stage.assembly.hxon"),
    Files.readText(verifyRepoFile("machines/xyz-stage/xyz-stage.assembly.hxon")).unwrap()).unwrap();
  final origLock = Files.readText(verifyRepoFile("machines/xyz-stage/materia.lock.hxon")).unwrap();
  final tamperedLock = origLock.replace('blueprintSha256 = "', 'blueprintSha256 = "deadbeef');
  Expect.that(tamperedLock != origLock);
  Files.writeText(driftDir.join("materia.lock.hxon"), tamperedLock).unwrap();

  final driftFail = MateriaCli.execute([
    "verify",
    driftDir.join("xyz-stage.assembly.hxon").toString(),
    "--skip-geometry"
  ]);
  Expect.that(driftFail.isErr());
  final driftJson = Json.parse(switch driftFail {
    case Err(msg): msg;
    case Ok(_): "";
  }).unwrap();
  Expect.that(driftJson.field("passed")?.asBool() == false);
  Expect.that(driftJson.field("checks")?.field("lockfile")?.field("passed")?.asBool() == false);
  Expect.equal(driftJson.field("checks")?.field("lockfile")?.field("status")?.asText() ?? "", "drifted");
  final driftFindings = driftJson.field("findings")?.asList() ?? [];
  Expect.that(driftFindings.any(f -> (f.field("code")?.asText() ?? "") == "lockfile.drifted"));

  assertZeroOcctLeaks(beforeCounts);
}

@:test function verifyGateMcpRpcProjectVerifyMatchesCliAndHasZeroLeaks():Void {
  final beforeCounts = CadKit.resourceCountsGetChecked();
  final session = McpSession();
  defer session.dispose();
  final server = session.protocol();

  // 1. project.verify is registered in tools/list
  final listResp = server.handle('{"jsonrpc":"2.0","id":1,"method":"tools/list"}') ?? "";
  Expect.that(listResp.contains('"project.verify"'), "tools/list must expose project.verify");

  // 2. Passing full-geometry RPC calls on cnc-router & press-brake
  final cncPath = verifyRepoFile("machines/cnc-router/materia.project.hxon");
  final cncRes = verifyMcpCall(server, "project.verify", '{"path":${verifyJsonText(cncPath)}}');
  Expect.that(!cncRes.isError);
  Expect.equal(cncRes.payload.field("kind")?.asText() ?? "", "verify");
  Expect.that(cncRes.payload.field("passed")?.asBool() == true);
  Expect.equal(cncRes.payload.field("variant")?.asText() ?? "", "mount-plate");
  Expect.equal(cncRes.payload.field("summary")?.field("checks_passed")?.asInteger()?.toInt() ?? -1, 5);
  Expect.equal(cncRes.payload.field("checks")?.field("lockfile")?.field("status")?.asText() ?? "", "pinned");
  Expect.that((cncRes.payload.field("checks")?.field("geometry")?.field("solids")?.asInteger()?.toInt() ?? 0) > 0);
  Expect.equal(cncRes.payload.field("checks")?.field("geometry")?.field("interferences")?.asInteger()?.toInt() ?? -1,
    0);
  Expect.that((cncRes.payload.field("checks")?.field("cycle_time")?.field("estimated_seconds")?.asNumber() ?? 0.0)
    > 0.0);
  Expect.that((cncRes.payload.field("checks")?.field("bom")?.field("estimated_mass_kg")?.asNumber() ?? 0.0) > 0.0);

  final pressPath = verifyRepoFile("machines/press-brake/materia.project.hxon");
  final pressRes = verifyMcpCall(server, "project.verify", '{"path":${verifyJsonText(pressPath)}}');
  Expect.that(!pressRes.isError);
  Expect.that(pressRes.payload.field("passed")?.asBool() == true);
  Expect.equal(pressRes.payload.field("variant")?.asText() ?? "", "u-channel");

  // 3. Failing budget RPC call returns structured JSON report with passed=false (not transport error)
  final budgetFail = verifyMcpCall(server, "project.verify",
    '{"path":${verifyJsonText(cncPath)},"skip_geometry":true,"max_cycle_time_s":0.1,"max_mass_kg":0.001}');
  Expect.that(!budgetFail.isError);
  Expect.that(budgetFail.payload.field("passed")?.asBool() == false);
  Expect.equal(budgetFail.payload.field("summary")?.field("errors")?.asInteger()?.toInt() ?? -1, 2);
  Expect.that(budgetFail.payload.field("checks")?.field("cycle_time")?.field("passed")?.asBool() == false);
  Expect.that(budgetFail.payload.field("checks")?.field("bom")?.field("passed")?.asBool() == false);

  // 4. Invalid budget option returns structured CommandError
  final invalidBudget = verifyMcpCall(server, "project.verify",
    '{"path":${verifyJsonText(cncPath)},"skip_geometry":true,"max_mass_kg":-5}');
  Expect.that(invalidBudget.isError);
  Expect.equal(invalidBudget.errorCode, "invalid_budget");

  assertZeroOcctLeaks(beforeCounts);
}

function verifyErr(args:Array<String>):String {
  return switch MateriaCli.execute(args) {
    case Err(msg): msg;
    case Ok(out): throw Exception('${args.join(" ")} passed: $out');
  };
}

/** The status and the joined issues of one check in an AEC report. */
function aecCheck(report:JsonValue, name:String):{status:String, issues:String} {
  for (check in (report.field("checks")?.asList() ?? [])) {
    if (check.field("name")?.asText() == name) {
      final issues = [for (issue in (check.field("issues")?.asList() ?? [])) issue.asText() ?? ""];
      return {status: check.field("status")?.asText() ?? "", issues: issues.join("\n")};
    }
  }
  throw Exception('No check "$name"');
}

@:test function verifyGateCoversBuildingsAndSites():Void {
  // Casa Pátio T2, JSON
  final t2 = Json.parse(MateriaCli.execute([
    "verify",
    verifyRepoFile("aec/framing/examples/housing-t2.hxon")
  ]).unwrap()).unwrap();
  Expect.that(t2.field("passed")?.asBool() == true);
  Expect.equal(t2.field("kind")?.asText() ?? "", "building");
  Expect.equal(t2.field("checks")?.asList()?.length ?? 0, 5);
  final metrics = t2.field("metrics");
  Expect.equal(metrics?.field("building_count")?.asInteger()?.toInt() ?? 0, 1);
  Expect.that((metrics?.field("floor_area_m2")?.asNumber() ?? 0.0) > 0.0);
  Expect.that((metrics?.field("steel_kg")?.asNumber() ?? 0.0) > 0.0);
  Expect.that((metrics?.field("millwork_sheets")?.asInteger()?.toInt() ?? 0) > 0);
  Expect.that((metrics?.field("estimated_cost_eur")?.asNumber() ?? 0.0) > 0.0);

  // Casa Serra T3, for people
  final human = MateriaCli.execute([
    "verify",
    "--human",
    verifyRepoFile("aec/framing/examples/housing-two-storey-hip.hxon")
  ]).unwrap();
  Expect.that(human.startsWith("PASS "));
  for (name in ["architecture", "codes_pt", "framing", "millwork_mep", "budget"])
    Expect.that(human.contains('] $name:'), 'human report names $name');

  // A site, recognised by its root block
  final site = Json.parse(MateriaCli.execute([
    "verify",
    verifyRepoFile("aec/building/examples/plot-two-houses-warehouse.hxon")
  ]).unwrap()).unwrap();
  Expect.that(site.field("passed")?.asBool() == true);
  Expect.equal(site.field("kind")?.asText() ?? "", "site");
  Expect.equal(site.field("checks")?.asList()?.length ?? 0, 3);
  Expect.equal(site.field("metrics")?.field("building_count")?.asInteger()?.toInt() ?? 0, 3);
}

@:test function verifyGateEnforcesLimitsOnBuildingsAndSites():Void {
  final t2 = verifyRepoFile("aec/framing/examples/housing-t2.hxon");
  final site = verifyRepoFile("aec/building/examples/plot-two-houses-warehouse.hxon");
  final catalog = verifyRepoFile("core/supply/examples/supplies.hxon");

  final heavy = Json.parse(verifyErr(["verify", t2, "--max-mass", "1"])).unwrap();
  Expect.that(heavy.field("passed")?.asBool() == false);
  Expect.equal(aecCheck(heavy, "framing").status, "fail");
  Expect.that(aecCheck(heavy, "framing").issues.contains("max_steel_kg"));
  Expect.equal(aecCheck(heavy, "budget").status, "pass");

  final dear = Json.parse(verifyErr(["verify", t2, "--max-cost", "1", "--catalog", catalog])).unwrap();
  Expect.equal(aecCheck(dear, "budget").status, "fail");
  Expect.that(aecCheck(dear, "budget").issues.contains("max_cost"));
  Expect.that(MateriaCli.execute(["verify", t2, "--max-cost", "1000000", "--max-mass", "100000"]).isOk());

  final siteLimits = Json.parse(verifyErr(["verify", site, "--max-cost", "1", "--max-mass", "1"])).unwrap();
  Expect.equal(aecCheck(siteLimits, "site_urbanism").status, "pass");
  Expect.equal(aecCheck(siteLimits, "buildings").status, "fail");
  Expect.equal(aecCheck(siteLimits, "site_budget").status, "fail");

  // Casa Pátio T2 passes with rules left to decide, which strict mode does not accept.
  final strict = Json.parse(verifyErr(["verify", "--strict-warnings", t2])).unwrap();
  Expect.equal(aecCheck(strict, "codes_pt").status, "fail");
  Expect.that(!aecCheck(strict, "codes_pt").issues.contains("error: "));

  // A limit this gate cannot check is refused, and so is a document it does not know.
  Expect.that(verifyErr(["verify", t2, "--max-cycle-time", "10"]).contains("--max-cycle-time"));
  Expect.that(verifyErr(["verify", t2, "--max-cost", "-1"]).contains("--max-cost"));
  Expect.that(verifyErr([
    "verify",
    verifyRepoFile("machines/cnc-router/parts/nema-mount-plate.part.hxon")
  ]).contains("Unsupported file type"));
}
