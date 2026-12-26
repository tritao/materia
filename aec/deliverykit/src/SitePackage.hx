package deliverykit;

import std.bytes.Bytes;
import std.collections.ReadonlyArray;
import std.crypto.Sha256;
import std.fs.Files;
import std.fs.Path;
import std.text.Numbers;
import std.text.StringBuilder;
import supplykit.SupplyPlan;

/** One file written as part of a multi-building site review package. */
struct SitePackageFile {
  public final name:String;
  public final use:String;
  public final text:String;
}

/** Per-building check outcome inside a SitePackage. */
struct BuildingCheckSummary {
  public final id:String;
  public final label:String;
  public final applicable:Bool;
  public final problemCount:Int;
  public final brief:String;
  public final report:String;
}

/** Resolved in-memory multi-building site package ready to inspect or write to disk. */
class SitePackageResult {
  public final revision:String;
  public final siteCheck:SiteCheck;
  public final buildingChecks:ReadonlyArray<BuildingCheckSummary>;
  public final budget:SiteBudget;
  public final files:ReadonlyArray<SitePackageFile>;

  public function new(revision:String, siteCheck:SiteCheck, buildingChecks:Array<BuildingCheckSummary>,
      budget:SiteBudget, files:Array<SitePackageFile>) {
    this.revision = revision;
    this.siteCheck = siteCheck;
    this.buildingChecks = buildingChecks;
    this.budget = budget;
    this.files = files;
  }

  public function file(name:String):Null<SitePackageFile> return files.find(f -> f.name == name);

  public function totalProblems():Int {
    var count = siteCheck.problems.length;
    for (b in buildingChecks) count += b.problemCount;
    return count;
  }
}

/** Multi-building site review package: runs SiteCheck, per-building HouseCheck where applicable, and SiteBudget. */
class SitePackage {
  static function __init__():Void framingkit.authoring.FramingAuthoring.register();

  /** Build the package files in memory from an already loaded SiteDocument. */
  public static function build(doc:SiteDocument, option:String = "self",
      revision:String = ""):Result<SitePackageResult, String> {
    final rev = revision.trim() != "" ? revision.trim() : computeRevision(doc);
    final siteCheck = SiteCheck.forDocument(doc);
    final buildingChecks:Array<BuildingCheckSummary> = [];

    for (placed in doc.site.buildings) {
      final plan = doc.plans.get(placed.id);
      if (plan == null) return Err('Missing loaded plan for building #${placed.id}');
      switch HousingMeasures.read(plan) {
        case Ok(_):
          final check = try HouseCheck.read(plan);
          buildingChecks.push(new BuildingCheckSummary(placed.id, placed.displayLabel(), true, check.problems.length,
            check.brief(placed.id), check.report()));
        case Err(_):
          final msg = 'skipped  ${placed.id}: non-housing building (general geometry checked at site level)';
          buildingChecks.push(new BuildingCheckSummary(placed.id, placed.displayLabel(), false, 0, msg, msg));
      }
    }

    final budget = try SiteBudget.compute(doc, option:, revision: rev);
    final checkText = renderCheckReport(siteCheck, buildingChecks);
    final budgetCsv = budget.csv();
    final accountingCsv = budget.account.csv();
    final earthworksCsv = budget.earthworksCsv();

    final dataFiles = [
      new SitePackageFile("site-check.txt", "Site setbacks, conflicts, earthworks, drainage, and house checks",
        checkText),
      new SitePackageFile("site-budget.csv", "Per-building and site-wide budget and quantity rollup", budgetCsv),
      new SitePackageFile("site-accounting.csv", "Unified QuantityAccount with per-building prefixes", accountingCsv),
      new SitePackageFile("earthworks.csv", "Whole-site earthwork stages, net balance, and platform areas",
        earthworksCsv)
    ];
    final indexText = renderIndex(doc, rev, siteCheck, buildingChecks, budget, dataFiles);
    final allFiles = [new SitePackageFile("index.md", "Site package overview and file register", indexText)]
      .concat(dataFiles);

    return Ok(new SitePackageResult(rev, siteCheck, buildingChecks, budget, allFiles));
  }

  /** Load a site HXON document from disk, build the package, and write every file to `directory`. */
  public static function write(sitePath:String, directory:String, option:String = "self"):Result<String, String> {
    final source = try Files.readText(sitePath).mapErr(e -> 'Cannot read $sitePath: ${e.describe()}');
    final doc = try SiteDocument.load(sitePath);
    final digest = Sha256.digest(Bytes.ofString(source)).toHex();
    final revision = "S-" + digest.slice(digest.startIndex(), digest.utf8Bytes().textIndex(10));
    final pack = try build(doc, option, revision);
    final out = Path.of(directory);
    if (!Files.metadata(out).isOk())
      try Files.createDirectory(out).mapErr(e -> 'Cannot create $directory: ${e.describe()}');
    for (f in pack.files) try save(out, f.name, f.text);
    final issues = pack.totalProblems();
    final status = issues == 0 ? "0 problems" : '$issues problems';
    return Ok('$revision: ${doc.site.buildings.length} buildings, ${pack.files.length} files in $directory ($status)');
  }

  static function computeRevision(doc:SiteDocument):String {
    final buf = new StringBuilder();
    buf.append(doc.site.id);
    buf.append("|");
    buf.append(doc.site.label);
    for (placed in doc.site.buildings) {
      buf.append("|");
      buf.append(placed.id);
      buf.append("@");
      buf.append('${placed.x},${placed.y},${placed.elevation},${placed.rotationDeg}');
      final plan = doc.plans.get(placed.id);
      if (plan != null) {
        buf.append(":");
        final planDigest = Sha256.digest(Bytes.ofString(plan.binding.document.source)).toHex();
        buf.append(planDigest.slice(planDigest.startIndex(), planDigest.utf8Bytes().textIndex(8)));
      }
    }
    final siteDigest = Sha256.digest(Bytes.ofString(buf.toString())).toHex();
    return "S-" + siteDigest.slice(siteDigest.startIndex(), siteDigest.utf8Bytes().textIndex(10));
  }

  static function renderCheckReport(siteCheck:SiteCheck, buildingChecks:Array<BuildingCheckSummary>):String {
    final out = new StringBuilder();
    out.append(siteCheck.report());
    out.append("\n");
    for (b in buildingChecks) {
      out.append('\n--- Building: ${b.label} (#${b.id}) ---\n');
      out.append(b.report);
      out.append("\n");
    }
    return out.toString();
  }

  static function renderIndex(doc:SiteDocument, revision:String, siteCheck:SiteCheck,
      buildingChecks:Array<BuildingCheckSummary>, budget:SiteBudget, files:Array<SitePackageFile>):String {
    final out = new StringBuilder();
    out.append('# ${SupplyPlan.cell(doc.site.label)}\n\n');
    out.append('**Revision $revision · multi-building site package (${budget.option} option)**\n\n');
    final plot = siteCheck.plotAreaM2;
    if (plot != null) {
      final cov = siteCheck.coveragePercent ?? 0.0;
      final far = siteCheck.floorAreaRatio ?? 0.0;
      out.append('Plot ${Numbers.fixed(plot, 1)} m² · ${doc.site.buildings.length} buildings · '
        + 'footprint ${Numbers.fixed(siteCheck.totalFootprintM2, 1)} m² (${Numbers.fixed(cov, 1)}% coverage) · '
        + 'floor ${Numbers.fixed(siteCheck.totalFloorAreaM2, 1)} m² (FAR ${Numbers.fixed(far, 2)}).\n\n');
    } else {
      out.append('${doc.site.buildings.length} buildings · '
        + 'footprint ${Numbers.fixed(siteCheck.totalFootprintM2, 1)} m² · '
        + 'floor ${Numbers.fixed(siteCheck.totalFloorAreaM2, 1)} m².\n\n');
    }

    out.append("## Buildings & checks\n\n");
    out.append("| ID | Building | Kind | Footprint m² | Floor m² | Self EUR | Hired EUR | Check |\n");
    out.append("| --- | --- | --- | ---: | ---: | ---: | ---: | --- |\n");
    for (i in 0...budget.buildings.length) {
      final b = budget.buildings[i];
      final chk = buildingChecks[i];
      final state = !chk.applicable ? "general" : chk.problemCount == 0 ? "ok" : '${chk.problemCount} problems';
      out.append('| ${b.id} | ${SupplyPlan.cell(b.label)} | ${b.kind.rawValue} | '
        + '${Numbers.fixed(b.footprintM2, 1)} | ${Numbers.fixed(b.floorAreaM2, 1)} | '
        + '${SupplyPlan.euros(b.selfHouseEur)} | ${SupplyPlan.euros(b.hiredHouseEur)} | $state |\n');
    }
    out.append('| **Total** | | | **${Numbers.fixed(budget.totalFootprintM2, 1)}** | '
      + '**${Numbers.fixed(budget.totalFloorAreaM2, 1)}** | **${SupplyPlan.euros(budget.totalSelfEur)}** | '
      + '**${SupplyPlan.euros(budget.totalHiredEur)}** | '
      + '${siteCheck.problems.length == 0 ? "site clear" : '${siteCheck.problems.length} site problems'} |\n\n');

    out.append("## Files\n\n");
    out.append("| File | Use |\n");
    out.append("| --- | --- |\n");
    out.append("| index.md | This summary |\n");
    for (f in files) out.append('| ${f.name} | ${f.use} |\n');
    return out.toString();
  }

  static function save(directory:Path, name:String, text:String):Result<Void, String>
    return Files.writeAtomicText(directory.join(name), text).mapErr(e -> 'Cannot write $name: ${e.describe()}');
}
