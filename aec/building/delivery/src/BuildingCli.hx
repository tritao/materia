package materia.building.delivery;

import materia.arch.DrawingSet;
import materia.arch.Plan;
import materia.arch.SheetExport;
import materia.bim.IfcExporter;
import materia.building.BuildingBudget;
import materia.building.BuildingBudget.BuildingBudgetConfig;
import materia.building.BuildingBudget.BuildingBudgetRates;
import materia.building.BuildingCheck;
import materia.building.HousingCost;
import materia.building.HousingCost.HousingPrices;
import materia.building.HousingFitout;
import materia.building.HousingMeasures;
import materia.building.HousingOpenings;
import materia.building.HousingSupplies;
import materia.building.KitLockfile;
import materia.building.SiteBudget;
import materia.building.SiteCheck;
import materia.building.SiteDocument;
import materia.building.WallLiningBudget;
import materia.building.WallLiningBudget.LayerLabourRates;
import materia.building.WallLiningBudget.WallLiningConfig;
import materia.cabinetry.BuildingMillwork;
import materia.cabinetry.BuildingMillwork.CncExportOptions;
import materia.cabinetry.BuildingMillwork.CncHoldDownMode;
import materia.framing.ShopPanels.ShopPanel;
import materia.framing.authoring.FramingPipeline;
import materia.mep.MepAuthoring;
import materia.project.authoring.ComponentAssembly;
import std.bytes.Bytes;
import std.collections.ReadonlyArray;
import std.document.Document;
import std.document.DocumentVariant;
import std.fs.Files;
import std.fs.Path;
#if !wasm
import std.process.Environment;
#end
import materia.supply.ShipmentPlan;
import materia.supply.SupplyCatalog;
import materia.supply.SupplyPlan;
import std.time.DateTime;

/** CLI command dispatcher for house checks, takeoffs, packages, and manufacturing reports. */
class BuildingCli {
  /** Default canonical houses checked by `--check-all` when no explicit paths are supplied. */
  public static final defaultHouses:ReadonlyArray<String> = [
    "housing-t1.hxon",
    "housing-t2.hxon",
    "housing-t3.hxon",
    "housing-t2-z-roof.hxon",
    "housing-t2-workshop.hxon",
    "housing-two-storey-hip.hxon"
  ];

  /** Resolves `defaultHouses` against either the current examples directory or the repository root. */
  public static function defaultHousePaths():Array<String> {
    final base = Files.metadata(defaultHouses[0]).isOk() ? "." : "aec/framing/examples";
    return [for (name in defaultHouses) base == "." ? name : Path.of(base).join(name).toString()];
  }

  /** Every command accepts a complete house or a variant of one. */
  public static function loadHouse(path:String):Result<Plan, String> {
    final variant = try DocumentVariant.load(path);
    return variant == null ? FramingPipeline.loadFile(path, AecBuildingDefaults.extensions())
      : FramingPipeline.load(variant.source, AecBuildingDefaults.extensions());
  }

  static function readText(path:String):Result<String, String> {
    return Files.readText(path).mapErr(error -> 'Cannot read $path: ${error.describe()}');
  }

  static function exitFailure(reason:String):Result<Void, String> {
    #if wasm
    return Err(reason);
    #else
    Environment.exit(1);
    return Ok();
    #end
  }

  static function parseFloat(value:String, label:String):Result<Float, String> {
    return Float.parse(value).mapErr(error -> 'Invalid $label "$value": $error');
  }

  static function parseInt(value:String, label:String):Result<Int, String> {
    return Int.parse(value).mapErr(error -> 'Invalid $label "$value": $error');
  }

  /** Houses built from shared files break together, so one that cannot be read must not hide the rest. */
  public static function checkAll(paths:Array<String>):Bool {
    var failed = 0;
    for (path in paths) {
      final name = Path.of(path).name();
      switch readCheck(path) {
        case Ok(check):
          println(check.brief(name));
          if (check.problems.length > 0) failed++;
        case Err(reason):
          println('PROBLEM  $name: $reason');
          failed++;
      }
    }
    println(failed == 0
      ? 'All ${paths.length} houses are clear.' : '$failed of ${paths.length} houses need attention.');
    return failed == 0;
  }

  static function readCheck(path:String):Result<BuildingCheck, String> {
    try {
      return BuildingCheck.read(try loadHouse(path), domains: AecBuildingDefaults.domains());
    } catch (error:Exception) return Err(error.message);
  }

  static function productionLimits(options:Array<String>):Result<materia.framing.ProductionPlan.ProductionLimits, String> {
    final values:Map<String, Float> = [];
    for (arg in options) {
      final pair = arg.split("=");
      if (pair.length != 2
        || (switch pair[0] {
          case "deck" | "payload" | "short" | "long" | "kerf" | "trim" | "startup" | "extra": false;
          default: true;
        })
          || values.exists(pair[0])) {
        return Err('Unknown or duplicate production option "$arg"');
      }
      values.set(pair[0], try parseFloat(pair[1], pair[0]));
    }
    final defaults = materia.framing.ProductionPlan.ProductionLimits();
    return Ok(materia.framing.ProductionPlan.ProductionLimits(values.get("deck") ?? defaults.deck,
      values.get("payload") ?? defaults.payload, values.get("short") ?? defaults.shortBar,
      values.get("long") ?? defaults.longBar, values.get("kerf") ?? defaults.kerf,
      values.get("trim") ?? defaults.trim, values.get("startup") ?? defaults.startLoss,
      values.get("extra") ?? defaults.extra));
  }

  static function assembly(args:Array<String>):Result<Void, String> {
    if (args.length < 2) return Err("Usage: --assembly|--kit-list|--kit-labels building.hxon [key=value ...]");
    final guide = args[0] == "--wall-guide" || args[0] == "--wall-fixings";
    if (guide && args.length < 3) return Err("Expected building.hxon wall_id [key=value ...]");
    final prod:Array<String> = [];
    final opts:Map<String, String> = [];
    for (arg in args.slice(guide ? 3 : 2)) {
      final pair = arg.split("=");
      if ((switch pair[0] {
        case "kitKg" | "kitCount" | "kitSpan" | "revision": false;
        default: true;
      })) {
        prod.push(arg);
      }
      else {
        if (pair.length != 2 || opts.exists(pair[0])) return Err('Invalid kit option "$arg"');
        opts.set(pair[0], pair[1]);
      }
    }
    final defaults = materia.framing.AssemblyPlan.KitLimits();
    final kitKg = try parseFloat(opts.get("kitKg") ?? '${defaults.mass}', "kitKg");
    final kitCount = try parseInt(opts.get("kitCount") ?? '${defaults.count}', "kitCount");
    final kitSpan = try parseFloat(opts.get("kitSpan") ?? '${defaults.span}', "kitSpan");
    final limits = materia.framing.AssemblyPlan.KitLimits(kitKg, kitCount, kitSpan,
      opts.get("revision") ?? defaults.revision);
    final building = (try loadHouse(args[1])).building;
    final plan = materia.framing.AssemblyPlan(materia.framing.ResolvedFraming(building), limits,
      try productionLimits(prod));
    if (guide) {
      final sheet = materia.framing.WallGuide(plan, args[2]);
      print(args[0] == "--wall-guide" ? sheet.html() : sheet.csv());
      return Ok();
    }
    print(switch args[0] {
      case "--house-manual": materia.framing.HouseManual(plan).html();
      case "--house-fixings": materia.framing.HouseManual(plan).csv();
      case "--kit-list": plan.register();
      case "--kit-labels": materia.framing.AssemblyReport.labels(plan);
      default: materia.framing.AssemblyReport.read(plan);
    });
    return Ok();
  }

  static function isAssemblyDocument(source:String):Bool {
    return switch Document.parse(source) {
      case Ok(doc): doc.roots.length == 1 && doc.roots[0].kind == "assembly";
      case Err(_): false;
    };
  }

  static function lockKit(args:Array<String>):Result<Void, String> {
    if (args.length != 2 && args.length != 3)
      return Err("Usage: --lock-kit building-or-assembly.hxon [output.lock.hxon]");
    final source = try readText(args[1]);
    final reg = KitLockfile.defaultRegistry(AecBuildingDefaults.domains());
    final lockText = if (isAssemblyDocument(source)) {
      final evaluated = try ComponentAssembly.open(source, reg);
      try KitLockfile.captureAssembly(evaluated);
    } else {
      final plan = try loadHouse(args[1]);
      try KitLockfile.capturePlan(plan, reg, AecBuildingDefaults.domains());
    };
    if (args.length == 3) {
      _ = try Files.writeAtomic(args[2], Bytes.ofString(lockText))
        .mapErr(error -> 'Cannot write ${args[2]}: ${error.describe()}');
      println('Wrote lockfile to ${args[2]}');
    } else {
      print(lockText);
    }
    return Ok();
  }

  static function checkLock(args:Array<String>):Result<Void, String> {
    if (args.length != 3)
      return Err("Usage: --check-lock building-or-assembly.hxon lockfile.lock.hxon");
    final source = try readText(args[1]);
    final lockSource = try readText(args[2]);
    final reg = KitLockfile.defaultRegistry(AecBuildingDefaults.domains());
    final report = if (isAssemblyDocument(source)) {
      final evaluated = try ComponentAssembly.open(source, reg);
      try KitLockfile.verifyAssembly(evaluated, lockSource);
    } else {
      final plan = try loadHouse(args[1]);
      try KitLockfile.verifyPlan(plan, lockSource, reg, AecBuildingDefaults.domains());
    };
    print(report.report());
    if (!report.clean) return exitFailure("Lockfile verification failed");
    return Ok();
  }

  static function wallBudget(args:Array<String>):Result<Void, String> {
    final positional:Array<String> = [];
    final opts = Map<String, String>();
    var asCsv = false;
    for (arg in args.slice(1)) {
      if (arg == "--csv") {
        asCsv = true;
      } else if (arg == "--summary") {
        asCsv = false;
      } else if (arg.contains("=")) {
        final pair = arg.split("=");
        if (pair.length != 2 || (switch pair[0] {
          case "install" | "tape" | "paint" | "waste" | "vat" | "date": false;
          default: true;
        })
          || opts.exists(pair[0])) {
          return Err('Unknown or duplicate wall-budget option "$arg"');
        }
        opts.set(pair[0], pair[1]);
      } else {
        positional.push(arg);
      }
    }
    if (positional.length != 1 && positional.length != 2)
      return Err("Usage: --wall-budget [supplies.hxon] building.hxon [--csv|--summary] [install=N tape=N paint=N waste=N vat=N date=YYYY-MM-DD]");

    final defaults = LayerLabourRates();
    final install = try parseFloat(opts.get("install") ?? '${defaults.installPerM2}', "install");
    final tape = try parseFloat(opts.get("tape") ?? '${defaults.tapeAndJointPerM2}', "tape");
    final paint = try parseFloat(opts.get("paint") ?? '${defaults.paintPerM2}', "paint");
    final waste = try parseFloat(opts.get("waste") ?? "10", "waste");
    final vat = try parseFloat(opts.get("vat") ?? "23", "vat");
    final dateText = opts.get("date");
    final date = dateText != null
      ? try DateTime.parseIso(dateText).mapErr(error -> 'Invalid date "$dateText": $error') : DateTime.now();

    final catalog:Null<SupplyCatalog> = positional.length == 2
      ? try SupplyCatalog.load(try readText(positional[0]), path -> readText(path), positional[0]) : null;
    final buildingPath = positional.length == 2 ? positional[1] : positional[0];
    final plan = try loadHouse(buildingPath);
    final cfg = WallLiningConfig({
      rates: LayerLabourRates(install, tape, paint),
      cutWastePercent: waste,
      labourVatPercent: vat
    });
    final budget = try WallLiningBudget.compute(plan, cfg, catalog, date);
    print(asCsv ? budget.csv() : budget.summary());
    return Ok();
  }

  static function buildingBudget(args:Array<String>):Result<Void, String> {
    final positional:Array<String> = [];
    final opts = Map<String, String>();
    var asCsv = false;
    for (arg in args.slice(1)) {
      if (arg == "--csv") {
        asCsv = true;
      } else if (arg == "--summary") {
        asCsv = false;
      } else if (arg.contains("=")) {
        final pair = arg.split("=");
        if (pair.length != 2 || (switch pair[0] {
          case "vat" | "date": false;
          default: true;
        }) || opts.exists(pair[0])) {
          return Err('Unknown or duplicate budget option "$arg"');
        }
        opts.set(pair[0], pair[1]);
      } else {
        positional.push(arg);
      }
    }
    if (positional.length != 1 && positional.length != 2)
      return Err("Usage: --budget [supplies.hxon] building.hxon [--csv|--summary] [vat=N date=YYYY-MM-DD]");

    final vat = try parseFloat(opts.get("vat") ?? "23", "vat");
    final dateText = opts.get("date");
    final date = dateText != null
      ? try DateTime.parseIso(dateText).mapErr(error -> 'Invalid date "$dateText": $error') : DateTime.now();

    final catalog:Null<SupplyCatalog> = positional.length == 2
      ? try SupplyCatalog.load(try readText(positional[0]), path -> readText(path), positional[0]) : null;
    final buildingPath = positional.length == 2 ? positional[1] : positional[0];
    final plan = try loadHouse(buildingPath);
    final rates = BuildingBudgetRates(vatPercent: vat);
    final cfg = BuildingBudgetConfig(rates);
    final budget = try BuildingBudget.compute(plan, cfg, catalog, date, domains: AecBuildingDefaults.domains());
    print(asCsv ? budget.csv() : budget.summary());
    return Ok();
  }

  static function siteBudget(args:Array<String>):Result<Void, String> {
    final positional:Array<String> = [];
    var asCsv = false;
    var option = "self";
    for (arg in args.slice(1)) {
      if (arg == "--csv") {
        asCsv = true;
      } else if (arg == "--summary") {
        asCsv = false;
      } else if (arg == "self" || arg == "hired") {
        option = arg;
      } else {
        positional.push(arg);
      }
    }
    if (positional.length != 1)
      return Err("Usage: --site-budget site.hxon [--csv|--summary] [self|hired]");
    final doc = try SiteDocument.load(positional[0], AecBuildingDefaults.domains());
    final budget = try SiteBudget.compute(doc, {option: option});
    print(asCsv ? budget.csv() : budget.summary());
    return Ok();
  }

  static function exportIfc(args:Array<String>):Result<Void, String> {
    if (args.length != 2 && args.length != 3)
      return Err("Usage: --ifc building.hxon [output.ifc]");
    final plan = try loadHouse(args[1]);
    if (args.length == 2) {
      print(try IfcExporter.exportBuilding(plan.building));
      return Ok();
    }
    final destination = args[2];
    final parent = Path.of(destination).parent();
    if (parent != null) {
      final dir:Path = parent;
      if (!Files.metadata(dir).isOk())
        try Files.createDirectory(dir).mapErr(e -> 'Cannot create ${dir.toString()}: ${e.describe()}');
    }
    try IfcExporter.saveBuilding(plan.building, destination);
    println('Wrote IFC4 model to $destination');
    return Ok();
  }

  static function exportDxf(args:Array<String>):Result<Void, String> {
    if (args.length != 3 && args.length != 4)
      return Err("Usage: --dxf building.hxon output-dir-or-file.dxf [sheet-id-or-number]");
    final loaded = try loadHouse(args[1]);
    final plan = loaded.binding.value.sheet.length > 0 ? loaded : try DrawingSet.createDeliverySet(loaded);
    final sheets = plan.binding.value.sheet;
    if (sheets.length == 0) return Err("No sheets to export");
    final destination = args[2];
    final toFile = destination.toLowerCase().endsWith(".dxf");

    if (args.length == 4) {
      final query = args[3].trim();
      final queryLower = query.toLowerCase();
      final match = sheets.find(s -> (s.header.id ?? "") == query || s.number.toLowerCase() == queryLower);
      if (match == null) return Err('Unknown sheet "$query"');
      final sheetId = match.header.id ?? "";
      if (toFile) {
        try SheetExport.dxf(plan, sheetId, destination);
        println('Wrote ${match.number} to $destination');
      } else {
        final outDir = Path.of(destination);
        if (!Files.metadata(outDir).isOk())
          try Files.createDirectory(outDir).mapErr(e -> 'Cannot create $destination: ${e.describe()}');
        final fileName = BuildingPackage.sheetFileName(match.number, match.header.labels[0], sheetId);
        final target = outDir.join(fileName).toString();
        try SheetExport.dxf(plan, sheetId, target);
        println('Wrote ${match.number} to $target');
      }
      return Ok();
    }

    if (toFile) {
      if (sheets.length != 1)
        return Err('Multiple sheets (${sheets.length}) available; pass an output directory for the full set or specify a sheet ID/number');
      final only = sheets[0];
      try SheetExport.dxf(plan, only.header.id ?? "", destination);
      println('Wrote ${only.number} to $destination');
      return Ok();
    }

    final outDir = Path.of(destination);
    if (!Files.metadata(outDir).isOk())
      try Files.createDirectory(outDir).mapErr(e -> 'Cannot create $destination: ${e.describe()}');
    final used:Map<String, Bool> = [];
    for (s in sheets) {
      final id = s.header.id ?? "";
      final name = BuildingPackage.uniqueSheetFileName(s.number, s.header.labels[0], id, used);
      try SheetExport.dxf(plan, id, outDir.join(name).toString());
    }
    println('Wrote ${sheets.length} DXF sheets to $destination');
    return Ok();
  }

  static function parseCncArgs(args:Array<String>):Result<{
    positional:Array<String>,
    cnc:CncExportOptions
  }, String> {
    final positional:Array<String> = [];
    var cncDialect = "";
    var cncBores = false;
    var cncHoldDown = CncHoldDownMode.Tabs;
    var explicitHoldDown = false;
    var i = 1;
    while (i < args.length) {
      final arg = args[i];
      if (arg == "--cnc") {
        if (i + 1 < args.length && !args[i + 1].startsWith("-")
          && BuildingMillwork.validateCncDialect(args[i + 1]).isOk()) {
          cncDialect = try BuildingMillwork.validateCncDialect(args[i + 1]);
          i += 2;
        } else {
          cncDialect = "grbl";
          i++;
        }
      } else if (arg.startsWith("--cnc=")) {
        cncDialect = try BuildingMillwork.validateCncDialect(arg.removePrefix("--cnc="));
        i++;
      } else if (arg == "--cnc-bores") {
        cncBores = true;
        i++;
      } else if (arg == "--cnc-hold-down") {
        if (i + 1 >= args.length) {
          return Err('Missing value for --cnc-hold-down (expected "tabs", "onion-skin", or "none")');
        }
        cncHoldDown = try BuildingMillwork.parseCncHoldDown(args[i + 1]);
        explicitHoldDown = true;
        i += 2;
      } else if (arg.startsWith("--cnc-hold-down=")) {
        cncHoldDown = try BuildingMillwork.parseCncHoldDown(arg.removePrefix("--cnc-hold-down="));
        explicitHoldDown = true;
        i++;
      } else {
        positional.push(arg);
        i++;
      }
    }
    if ((cncBores || explicitHoldDown) && cncDialect == "") cncDialect = "grbl";
    final cnc = CncExportOptions(dialect: cncDialect, bores: cncBores, holdDown: cncHoldDown);
    _ = try cnc.resolveProfile();
    return Ok({positional: positional, cnc: cnc});
  }

  static function exportPackage(args:Array<String>):Result<Void, String> {
    final parsed = try parseCncArgs(args);
    if (parsed.positional.length != 2)
      return Err("Usage: --package building.hxon output-directory [--cnc[=grbl|linuxcnc|fanuc]] [--cnc-bores] [--cnc-hold-down <tabs|onion-skin|none>]");
    println(try BuildingPackage.write(parsed.positional[0], parsed.positional[1], parsed.cnc));
    return Ok();
  }

  static function exportMillwork(args:Array<String>):Result<Void, String> {
    final parsed = try parseCncArgs(args);
    final positional = parsed.positional;
    final cnc = parsed.cnc;
    if (positional.length != 1 && positional.length != 2)
      return Err("Usage: --millwork building.hxon [output-dir] [--cnc[=grbl|linuxcnc|fanuc]] [--cnc-bores] [--cnc-hold-down <tabs|onion-skin|none>]");
    final plan = try loadHouse(positional[0]);
    final report = BuildingMillwork.analyze(plan, mep: MepAuthoring.extension());
    if (positional.length == 1) {
      println(BuildingMillwork.summaryMarkdown(report));
      if (report.hasMillwork()) {
        print(BuildingMillwork.cutListCsv(report));
        print(BuildingMillwork.hardwareBomCsv(report));
        if (report.mepIssues.length > 0) print(BuildingMillwork.mepAuditCsv(report));
        final profile = try cnc.resolveProfile();
        if (profile != null) {
          final programs = BuildingMillwork.sheetCncPrograms(report, profile);
          if (programs.length > 0) print(BuildingMillwork.cncSummaryCsv(programs));
        }
      }
      return Ok();
    }
    final outDir = Path.of(positional[1]);
    try BuildingHandover.ensureDirectory(outDir);
    final files = BuildingMillwork.exportFiles(report, cnc);
    for (file in files) {
      final dest = outDir.join(file.name);
      final parent = dest.parent();
      if (parent != null) try BuildingHandover.ensureDirectory(parent);
      try Files.writeAtomicText(dest, file.content)
        .mapErr(e -> 'Cannot write ${dest.toString()}: ${e.describe()}');
    }
    final cncTag = if (!cnc.enabled()) {
      "";
    } else {
      final parts = [cnc.dialect];
      if (cnc.bores) parts.push("bores");
      if (cnc.holdDown != CncHoldDownMode.Tabs) parts.push(cnc.holdDown.rawValue);
      ', CNC=${parts.join("+")}';
    };
    println(files.length == 0
      ? "No millwork units found; no files written."
      : 'Wrote ${files.length} millwork files to ${positional[1]} (${report.units.length} units, '
      + '${report.sheetCount()} nested sheets, ${report.mepErrorCount()} MEP errors, '
      + '${report.mepWarningCount()} warnings$cncTag)');
    return Ok();
  }

  public static function dispatch(rawArgs:Array<String>, defaultSource:String = ""):Result<Void, String> {
    final args = rawArgs.copy();
    if (args.length > 0 && args[0] == "--installation") {
      if (args.length != 2) return Err("Usage: --installation building.hxon");
      final plan = try loadHouse(args[1]);
      print(materia.framing.OpeningInstallation.csv(plan.building));
      return Ok();
    }
    if (args.length > 0 && args[0] == "--rainwater") {
      if (args.length != 2) return Err("Usage: --rainwater building.hxon");
      final plan = try loadHouse(args[1]);
      print(try materia.arch.RainwaterReview.csv(plan, materia.codes.pt.Rainfall.regionA()));
      return Ok();
    }
    if (args.length > 0 && args[0] == "--roof-moisture") {
      if (args.length != 2) return Err("Usage: --roof-moisture building.hxon");
      final plan = try loadHouse(args[1]);
      print(try materia.arch.RoofMoistureReview.csv(plan));
      return Ok();
    }
    if (args.length > 0 && args[0] == "--heat-loads") {
      if (args.length != 2) return Err("Usage: --heat-loads building.hxon");
      print((try materia.arch.HeatLoadReview.read(try loadHouse(args[1]),
        materia.codes.pt.OesteClimate.design())).csv());
      return Ok();
    }
    if (args.length > 0 && args[0] == "--check") {
      if (args.length != 2 && args.length != 3) return Err("Usage: --check building.hxon [before.hxon]");
      final before = args.length == 3 ? try loadHouse(args[2]) : null;
      final check = try BuildingCheck.read(try loadHouse(args[1]), before, AecBuildingDefaults.domains());
      println(check.report());
      if (check.problems.length > 0) return exitFailure('House check found ${check.problems.length} problem(s)');
      return Ok();
    }
    if (args.length > 0 && args[0] == "--check-all") {
      final paths = args.length < 2 ? defaultHousePaths() : args.slice(1);
      if (!checkAll(paths)) return exitFailure("One or more houses need attention");
      return Ok();
    }
    if (args.length > 0 && args[0] == "--check-site") {
      if (args.length != 2) return Err("Usage: --check-site site.hxon");
      final doc = try SiteDocument.load(args[1], AecBuildingDefaults.domains());
      final check = SiteCheck.forDocument(doc);
      println(check.report());
      if (check.problems.length > 0) return exitFailure('Site check found ${check.problems.length} problem(s)');
      return Ok();
    }
    if (args.length > 0 && args[0] == "--site-budget") {
      return siteBudget(args);
    }
    if (args.length > 0 && args[0] == "--site-package") {
      if (args.length != 3 && args.length != 4)
        return Err("Usage: --site-package site.hxon output-directory [self|hired]");
      final option = args.length == 4 ? args[3] : "self";
      println(try SitePackage.write(args[1], args[2], option));
      return Ok();
    }
    if (args.length > 0 && args[0] == "--package") {
      return exportPackage(args);
    }
    if (args.length > 0 && args[0] == "--dxf") {
      return exportDxf(args);
    }
    if (args.length > 0 && args[0] == "--ifc") {
      return exportIfc(args);
    }
    if (args.length > 0 && args[0] == "--millwork") {
      return exportMillwork(args);
    }
    if (args.length > 0 && args[0] == "--lock-kit") {
      return lockKit(args);
    }
    if (args.length > 0 && args[0] == "--check-lock") {
      return checkLock(args);
    }
    if (args.length > 0 && args[0] == "--wall-budget") {
      return wallBudget(args);
    }
    if (args.length > 0 && args[0] == "--budget") {
      return buildingBudget(args);
    }
    if (args.length > 0 && args[0] == "--accounting") {
      if (args.length != 2 && args.length != 3) return Err("Usage: --accounting building.hxon [self|hired]");
      final plan = try loadHouse(args[1]);
      final option = args.length == 3 ? args[2] : "self";
      final budget = try BuildingBudget.compute(plan, domains: AecBuildingDefaults.domains());
      final rateSheet = budget.rateSheet;
      final account = rateSheet != null ? try HousingAccounting.read(plan, rateSheet, option:) : budget.account;
      print(account.csv());
      return Ok();
    }
    if (args.length > 0 && args[0] == "--submission-pt") {
      if (args.length != 3 && args.length != 4)
        return Err("Usage: --submission-pt building.hxon new-directory [details.txt]");
      final detailsText = args.length == 4 ? try readText(args[3]) : "";
      final details = try materia.codes.pt.SubmissionDetails.parse(detailsText);
      final submission = try materia.codes.pt.Submission.create(try loadHouse(args[1]), details);
      println(try submission.write(args[2]));
      return Ok();
    }
    if (args.length > 0 && args[0] == "--shop-panels") {
      if (args.length != 2) return Err("Usage: --shop-panels building.hxon");
      final frame = materia.framing.ResolvedFraming((try loadHouse(args[1])).building);
      print(ShopPanel.csv(try ShopPanel.all(frame), materia.framing.ShopPanels.LorryLimits()));
      return Ok();
    }
    if (args.length > 0 && args[0] == "--deck-raft") {
      if (args.length != 2) return Err("Usage: --deck-raft building.hxon");
      final plan = try loadHouse(args[1]);
      print(materia.framing.DeckRaftReview.csv(plan.building));
      return Ok();
    }
    if (args.length > 0
      && (switch args[0] {
        case "--assembly" | "--kit-list" | "--kit-labels" | "--wall-guide" | "--wall-fixings" | "--house-manual"
          | "--house-fixings": true;
        default: false;
      })) {
      return assembly(args);
    }
    if (args.length > 0 && (switch args[0] {
      case "--production" | "--batch-plan": true;
      default: false;
    })) {
      if (args.length < 2) return Err("Usage: --production|--batch-plan building.hxon [key=value ...]");
      final limits = try productionLimits(args.slice(2));
      final building = (try loadHouse(args[1])).building;
      final audit = materia.framing.ManufacturingAudit.resolve(materia.framing.ResolvedFraming(building));
      final plan = materia.framing.ProductionPlan(audit, limits);
      print(args[0] == "--batch-plan" ? plan.schedule() : materia.framing.ProductionReport.read(building.label, plan));
      return Ok();
    }
    if (args.length > 0 && (switch args[0] {
      case "--manufacturing" | "--part-register" | "--standardisation" | "--steel": true;
      default: false;
    })) {
      if (args.length != 2 && args.length != 3)
        return Err("Usage: --manufacturing|--part-register|--standardisation|--steel building.hxon [window_mm]");
      final plan = try loadHouse(args[1]);
      final window = args.length == 3 ? try parseFloat(args[2], "window_mm") : 15.0;
      final frame = materia.framing.ResolvedFraming(plan.building);
      if (args[0] == "--manufacturing") {
        print(materia.framing.ManufacturingReport.read(frame, window));
        return Ok();
      }
      final audit = materia.framing.ManufacturingAudit.resolve(frame, window);
      print(switch args[0] {
        case "--part-register": audit.register();
        case "--steel": materia.framing.SteelReconciliation(audit).csv();
        default: audit.comparisons();
      });
      return Ok();
    }
    if (args.length > 0 && args[0] == "--costs") {
      args.shift();
      final custom = args.length > 0 && args[0] == "--prices";
      if (custom) args.shift();
      if (args.length < (custom ? 2 : 1) || args.length > (custom ? 3 : 2))
        return Err("Usage: --costs [--prices catalogue.tsv] baseline.hxon [variant.hxon]");
      final priceText = custom ? try readText(args.shift() ?? "") : HousingPrices.defaults();
      final prices = try HousingPrices.parse(priceText);
      function loadMeasures(path:String):Result<HousingMeasures, String> {
        return HousingTakeoff.read(try loadHouse(path));
      }
      final base = try loadMeasures(args[0]);
      final current = args.length == 1 ? base : try loadMeasures(args[1]);
      print(HousingCost(current, prices).csv(base));
      return Ok();
    }
    if (args.length > 0 && (switch args[0] {
      case "--shopping" | "--offers" | "--comparison" | "--shipments": true;
      default: false;
    })) {
      final command = args[0];
      final dated = args.length > 2 && !args[args.length - 1].endsWith(".hxon");
      final date = dated
        ? try DateTime.parseIso(args.pop() ?? "").mapErr(error -> 'Invalid date: $error') : DateTime.now();
      if (args.length != 3 && !(command == "--shopping" && args.length == 2)) {
        return Err("Usage: --shopping|--offers|--comparison|--shipments supplies.hxon building.hxon [date]\n"
          + "       --shopping equipment.hxon [date]");
      }
      final catalog = try SupplyCatalog.load(try readText(args[1]), path -> readText(path), args[1]);
      if (args.length == 2) {
        print((try SupplyPlan.read(catalog, null, date)).shoppingList());
        return Ok();
      }
      final building = try loadHouse(args[2]);
      final house = try HousingSupplies.fromPlan(building, AecBuildingDefaults.domains());
      final plan = try SupplyPlan.read(catalog, house, date);
      print(switch command {
        case "--shopping": plan.shoppingList();
        case "--offers", "--comparison": try house.comparison(plan);
        default: ShipmentPlan.report(try ShipmentPlan.read(plan));
      });
      return Ok();
    }
    final fitout = args.remove("--fitout");
    final insulation = args.remove("--floor-insulation");
    final floor = args.remove("--floor-outlines");
    final boards = args.remove("--wall-boards");
    final panels = args.remove("--roof-panels");
    final containment = args.remove("--containment");
    final electrical = args.remove("--electrical");
    final services = args.remove("--services");
    final clashes = args.remove("--service-clashes");
    final lots = args.remove("--opening-lots");
    final openings = args.remove("--openings");
    final detail = args.remove("--base-detail");
    final machining = args.remove("--machining");
    final takeoff = args.remove("--takeoff");
    if (detail && (args.length != 2 || machining || takeoff))
      return Err("Usage: --base-detail wall-id building.hxon");
    final wall = detail ? args.shift() : "";
    final plan = args.length == 0
      ? try FramingPipeline.load(defaultSource, AecBuildingDefaults.extensions()) : try loadHouse(args[0]);
    if (fitout) {
      print(try HousingFitout(plan.building).csv());
      return Ok();
    }
    if (insulation) {
      print(try HousingFloor.cuts(plan));
      return Ok();
    }
    if (floor) {
      print(HousingFloor.csv(plan));
      return Ok();
    }
    if (boards) {
      print(try HousingBoards.csv(plan));
      return Ok();
    }
    if (panels) {
      final layout = (try HousingTakeoff.read(plan)).panels;
      if (layout == null) return Err("Choose a catalogue sandwich-panel roof");
      print(layout.csv());
      return Ok();
    }
    if (containment) {
      print(materia.arch.ServiceReview(try materia.arch.ServiceLayout.resolve(plan)).csv());
      return Ok();
    }
    if (electrical) {
      print(materia.arch.ElectricalLayout.csv(plan));
      return Ok();
    }
    if (clashes) {
      print(try materia.arch.ServiceReview.clashCsv(plan));
      return Ok();
    }
    if (services) {
      print(materia.arch.ServiceLayout.csv(plan));
      return Ok();
    }
    if (lots) {
      print(HousingOpenings.csv(plan));
      return Ok();
    }
    if (openings) {
      print(materia.arch.OpeningSchedule.supplierCsv(plan));
      return Ok();
    }
    final building = plan.building;
    print(if (detail) materia.framing.RaftDetail.svg(materia.framing.ResolvedFraming(building),
      wall ?? "") else if (takeoff) materia.framing.WallSheathing.takeoff(building) else if (machining)
      materia.framing.SteelFraming.machiningSchedule(building) else materia.framing.SteelFraming.cutList(building));
    return Ok();
  }

  public static function run(rawArgs:Array<String>, defaultSource:String = ""):Void {
    if (dispatch(rawArgs, defaultSource) is Err(message)) throw Exception(message);
  }
}
