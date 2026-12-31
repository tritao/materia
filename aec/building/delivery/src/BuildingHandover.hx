package materia.building.delivery;

import materia.building.BuildingBudget;
import materia.building.BuildingVerify;
import materia.building.SiteBudget;
import materia.building.SiteCheck;
import materia.building.SiteDocument;
import materia.cabinetry.BuildingMillwork;
import materia.arch.DrawingSet;
import materia.arch.Plan;
import materia.arch.Sheets;
import materia.bim.IfcExporter;
import materia.cabinetry.BuildingMillwork.BuildingMillworkReport;
import materia.cabinetry.BuildingMillwork.CncExportOptions;
import materia.building.BuildingVerify.BuildingVerifyOptions;
import materia.building.BuildingVerify.BuildingVerifyResult;
import materia.drawing.Sheet;
import materia.drawing.SheetDxf;
import materia.drawing.SheetPdf;
import materia.drawing.SheetSvg;
import materia.drawing.ZipArchive.ZipEntry;
import materia.framing.authoring.FramingAuthoring;
import materia.framing.authoring.FramingPipeline;
import materia.framing.authoring.FramingPipeline.FramingPipelineResult;
import materia.supply.SupplyCatalog;
import std.bytes.Bytes;
import std.collections.ReadonlyArray;
import std.crypto.Sha256;
import std.fs.Files;
import std.fs.Path;
import std.text.StringBuilder;

/** One pure-data artifact produced by `BuildingHandover` (UTF-8 text or binary bytes). */
struct HandoverFile {
  public final path:String;
  public final mimeType:String;
  public final use:String;
  public final text:Null<String> = null;
  public final bytes:Null<Bytes> = null;

  /** True when the artifact carries binary bytes (e.g. PDF/A-2b) rather than UTF-8 text. */
  public function isBinary():Bool return bytes != null;

  /** Raw payload bytes suitable for PKZIP archiving or atomic disk output. */
  public function toBytes():Bytes return bytes ?? Bytes.ofString(text ?? "");

  /** Construct a UTF-8 text handover artifact. */
  public static function ofText(path:String, text:String, mimeType:String, use:String = ""):HandoverFile
    return HandoverFile(path, mimeType, use, text, null);

  /** Construct a binary handover artifact. */
  public static function ofBytes(path:String, bytes:Bytes, mimeType:String, use:String = ""):HandoverFile
    return HandoverFile(path, mimeType, use, null, bytes);
}

/** Configuration for `BuildingHandover.assemble`. */
struct HandoverOptions {
  /** Revision identifier; derived deterministically from document SHA-256 when empty. */
  public final revision:String = "";
  /** Optional `SupplyCatalog` for catalog-backed pricing. */
  public final catalog:Null<SupplyCatalog> = null;
  /** Optional CNC router export configuration (`dialect`, `bores`, `holdDown`, or custom `profile`). */
  public final cnc:CncExportOptions = CncExportOptions();
  /** Include combined multi-page PDF/A-2b `drawings.pdf`. */
  public final includePdf:Bool = true;
  /** Include individual per-sheet PDF/A-2b files under `sheets/<stem>.pdf`. */
  public final includePerSheetPdf:Bool = false;
  /** Include per-sheet vector SVG files under `sheets/<stem>.svg`. */
  public final includeSvg:Bool = false;
  /** Include per-sheet AutoCAD R12 DXF files under `sheets/<stem>.dxf` (and nested millwork DXFs). */
  public final includeDxf:Bool = true;
  /** Include pure-data IFC4 STEP `model.ifc`. */
  public final includeIfc:Bool = true;
  /** Include cabinetry/millwork analysis and export artifacts (`millwork/*` and optional `millwork/cnc/*`). */
  public final includeMillwork:Bool = true;
  /** Include reconciled `budget.csv` in the assembled file list. */
  public final includeBudgetCsv:Bool = true;
  /** Run `BuildingVerify.verifyPlan` and populate `result.verify`. */
  public final includeVerify:Bool = true;
  /** Fail immediately on any sheet layout/DXF/PDF issue instead of skipping invalid sheets. */
  public final strictSheets:Bool = false;
}

/** Configuration for `BuildingHandover.assembleSite`. */
struct SiteHandoverOptions {
  /** Revision identifier; derived deterministically from site + building sources when empty. */
  public final revision:String = "";
  /** Housing assembly pricing mode (`"self"` or `"hired"`). */
  public final option:String = "self";
  /** Optional `SupplyCatalog` for catalog-backed pricing. */
  public final catalog:Null<SupplyCatalog> = null;
  /** Run `BuildingVerify.verifySiteDocument` and populate `result.verify`. */
  public final includeVerify:Bool = true;
  /** Optional original site HXON source text to include as `site.hxon`. */
  public final sourceText:Null<String> = null;
}

/** Pure-data, in-memory building handover bundle shared by CLI, MCP, and `aec/web`. */
struct BuildingHandoverResult {
  public final revision:String;
  public final plan:Plan;
  public final pipeline:FramingPipelineResult;
  public final budget:BuildingBudget;
  public final verify:Null<BuildingVerifyResult>;
  public final millwork:BuildingMillworkReport;
  public final cncDialect:String;
  public final ifcText:Null<String>;
  public final sheets:ReadonlyArray<Sheet>;
  public final sheetStems:ReadonlyArray<String>;
  public final files:ReadonlyArray<HandoverFile>;

  /** Number of composed drawing sheets. */
  public function sheetCount():Int return sheets.length;

  /** Look up one assembled artifact by relative path. */
  public function file(path:String):Null<HandoverFile> return files.find(f -> f.path == path);

  /** Relative paths of all assembled artifacts in deterministic order. */
  public function filePaths():Array<String> return [for (f in files) f.path];

  /** Convert all assembled artifacts into in-memory PKZIP entries. */
  public function toZipEntries():Array<ZipEntry> return [for (f in files) ZipEntry(f.path, f.toBytes())];

  /** Render the combined multi-page PDF/A-2b document (`drawings.pdf`) in memory. */
  public function renderDrawingsPdf():Result<Bytes, String>
    return SheetPdf.render([for (p in sheets) p], plan.building.label);
}

/** Pure-data, in-memory multi-building site handover bundle shared by CLI, MCP, and `aec/web`. */
class SiteHandoverResult {
  public final files:ReadonlyArray<HandoverFile>;

  public function new(public final revision:String, public final siteCheck:SiteCheck,
      public final budget:SiteBudget, public final verify:Null<BuildingVerifyResult>,
      files:Array<HandoverFile>) {
    this.files = files;
  }

  /** Look up one assembled site artifact by relative path. */
  public function file(path:String):Null<HandoverFile> return files.find(f -> f.path == path);

  /** Relative paths of all assembled site artifacts in deterministic order. */
  public function filePaths():Array<String> return [for (f in files) f.path];

  /** Convert all assembled site artifacts into in-memory PKZIP entries. */
  public function toZipEntries():Array<ZipEntry> return [for (f in files) ZipEntry(f.path, f.toBytes())];
}

/**
 * Unified, pure-data, Wasm-GC-safe handover pipeline for buildings and multi-building sites.
 *
 * Single source of truth for:
 *   `FramingPipeline.run` -> `BuildingBudget.compute` -> `BuildingVerify.verifyPlan` ->
 *   `BuildingMillwork.analyze` (+ optional CNC G-code) -> `IfcExporter.exportBuilding` ->
 *   `DrawingSet.createDeliverySet` -> `Sheets.compose` -> `SheetDxf` / `SheetSvg` / `SheetPdf`.
 *
 * Consumed by disk-backed delivery packages (`BuildingPackage`, `BuildingCli`, `AecCommandHandler`)
 * and in-memory browser PKZIP handover bundles (`aec/web` `AecWebExports`).
 */
class BuildingHandover {
  /** Deterministic filename of the pure-data IFC4 STEP building model. */
  public static inline final ifcFileName:String = "model.ifc";

  /** Assemble all requested pure-data handover artifacts in memory for a single `Plan`. */
  public static function assemble(plan:Plan, ?options:HandoverOptions):Result<BuildingHandoverResult, String> {
    final opts = options ?? HandoverOptions();
    final domains = AecBuildingDefaults.domains();
    final resolvedProfile = try opts.cnc.resolveProfile();
    final resolvedDialect = resolvedProfile?.dialect ?? "";

    final rev = opts.revision.trim() != "" ? opts.revision.trim() : computeRevision(plan.binding.document.source);
    final attached = try FramingPipeline.attach(plan).mapErr(e -> 'Framing/MEP pipeline failed: $e');
    final withSheets = attached.binding.value.sheet.length > 0 ? attached
      : try DrawingSet.createDeliverySet(attached).mapErr(e -> 'Drawing set composition failed: $e');
    final pipe = try FramingPipeline.run(withSheets).mapErr(e -> 'Framing/MEP pipeline failed: $e');
    final sheeted = pipe.plan;
    final budget = try BuildingBudget.compute(sheeted, null, opts.catalog, null, rev, domains)
      .mapErr(e -> 'BuildingBudget failed: $e');
    final verifyRes:Null<BuildingVerifyResult> = if (opts.includeVerify) {
      final verifyOpts = opts.catalog != null ? BuildingVerifyOptions(catalog: opts.catalog) : null;
      try BuildingVerify.verifyPlan(sheeted, verifyOpts, domains).mapErr(e -> 'Verification failed: $e');
    } else {
      null;
    };
    final millwork = opts.includeMillwork
      ? BuildingMillwork.analyze(sheeted, framing: FramingAuthoring.extension()) : BuildingMillwork.empty();
    final ifcText:Null<String> = if (opts.includeIfc) {
      try IfcExporter.exportBuilding(sheeted.building).mapErr(e -> 'IFC4 export failed: $e');
    } else {
      null;
    };
    final ext = sheeted.framing ?? FramingPipeline.extension();

    final pages:Array<Sheet> = [];
    final sheetStems:Array<String> = [];
    final sheetFiles:Array<HandoverFile> = [];
    final usedNames:Map<String, Bool> = [];

    for (sheetDef in sheeted.binding.value.sheet) {
      final sid = sheetDef.header.id ?? "";
      if (!opts.strictSheets && sid == "") continue;
      final page = try Sheets.compose(sheeted, sid, null, ext)
        .mapErr(e -> 'Sheet ${sheetDef.number} failed: $e');
      final issue = page.problem();
      if (issue != "") {
        if (opts.strictSheets) return Err('Sheet ${sheetDef.number}: $issue');
        continue;
      }
      pages.push(page);
      final title = sheetDef.header.labels.length > 0 ? sheetDef.header.labels[0] : sid;
      final dxfName = uniqueSheetFileName(sheetDef.number, title, page.id, usedNames);
      final stem = dxfName.removeSuffix(".dxf");
      sheetStems.push(stem);
      if (opts.includeDxf) {
        switch SheetDxf.render(page) {
          case Ok(dxf):
            sheetFiles.push(HandoverFile.ofText('sheets/$dxfName', dxf, "application/dxf",
              'CAD R12 DXF for ${sheetDef.number} · $title'));
          case Err(reason):
            if (opts.strictSheets) return Err('Sheet ${sheetDef.number} DXF: $reason');
        }
      }
      if (opts.includeSvg) {
        final svg = try SheetSvg.render(page).mapErr(reason -> 'Sheet ${sheetDef.number} SVG: $reason');
        sheetFiles.push(HandoverFile.ofText('sheets/$stem.svg', svg, "image/svg+xml",
          'Vector SVG for ${sheetDef.number} · $title'));
      }
    }

    final files:Array<HandoverFile> = [];
    if (opts.includePdf && pages.length > 0) {
      switch SheetPdf.render(pages, sheeted.building.label) {
        case Ok(pdfBytes):
          files.push(HandoverFile.ofBytes("drawings.pdf", pdfBytes, "application/pdf",
            "All the sheets above (combined PDF/A-2b)"));
        case Err(reason):
          if (opts.strictSheets) return Err('PDF export failed: $reason');
      }
    }
    if (opts.includePerSheetPdf && pages.length > 0) {
      for (i in 0...pages.length) {
        final page = pages[i];
        final pdfTitle = '${sheeted.building.label} — ${page.id}';
        switch SheetPdf.render([page], pdfTitle) {
          case Ok(pdfBytes):
            files.push(HandoverFile.ofBytes('sheets/${sheetStems[i]}.pdf', pdfBytes, "application/pdf",
              'PDF/A-2b sheet for ${sheetStems[i]}'));
          case Err(reason):
            if (opts.strictSheets) return Err('Sheet ${sheetStems[i]} PDF: $reason');
        }
      }
    }
    for (sf in sheetFiles) files.push(sf);
    if (ifcText != null) {
      files.push(HandoverFile.ofText(ifcFileName, ifcText, "application/x-step",
        'Pure-data IFC4 STEP building model (${sheeted.building.label})'));
    }
    if (opts.includeBudgetCsv) {
      files.push(HandoverFile.ofText("budget.csv", budget.csv(), "text/csv",
        "Materials, waste and labour budget by category"));
    }
    if (opts.includeMillwork && millwork.hasMillwork()) {
      for (mf in BuildingMillwork.exportFiles(millwork, opts.cnc)) {
        if (!opts.includeDxf && mf.name.endsWith(".dxf")) continue;
        final fullPath = 'millwork/${mf.name}';
        files.push(HandoverFile.ofText(fullPath, mf.content, mf.mimeType, describeMillworkFile(mf.name)));
      }
    }

    return Ok(BuildingHandoverResult(revision: rev, plan: sheeted, pipeline: pipe, budget:, verify: verifyRes,
      millwork:, cncDialect: resolvedDialect, ifcText:, sheets: pages, sheetStems:, files:));
  }

  /**
   * Assemble pure-data handover artifacts in memory for a multi-building `SiteDocument`, which is priced and verified
   * with the domains it was loaded with.
   */
  public static function assembleSite(doc:SiteDocument,
      ?options:SiteHandoverOptions):Result<SiteHandoverResult, String> {
    final opts = options ?? SiteHandoverOptions();
    final rev = opts.revision.trim() != "" ? opts.revision.trim() : computeSiteRevision(doc);
    final siteCheck = SiteCheck.forDocument(doc);
    final siteBudget = try SiteBudget.compute(doc, {
      option: opts.option,
      revision: rev,
      catalog: opts.catalog
    }).mapErr(e -> 'SiteBudget failed: $e');
    final verifyRes:Null<BuildingVerifyResult> = if (opts.includeVerify) {
      final verifyOpts = opts.catalog != null ? BuildingVerifyOptions(catalog: opts.catalog) : null;
      try BuildingVerify.verifySiteDocument(doc, verifyOpts).mapErr(e -> 'Site verification failed: $e');
    } else {
      null;
    };
    final files:Array<HandoverFile> = [
      HandoverFile.ofText("budget.csv", siteBudget.csv(), "text/csv",
        "Per-building and site-wide budget and quantity rollup")
    ];
    final src = opts.sourceText;
    if (src != null) {
      files.push(HandoverFile.ofText("site.hxon", src, "text/plain", "Multi-building site HXON source"));
    }
    return Ok(SiteHandoverResult(rev, siteCheck, siteBudget, verifyRes, files));
  }

  /** Write a list of `HandoverFile` artifacts atomically under `directory`, creating nested subdirectories. */
  public static function writeFiles(directory:String, files:ReadonlyArray<HandoverFile>):Result<Array<String>, String> {
    final out = Path.of(directory);
    try ensureDirectory(out);
    final written:Array<String> = [];
    for (file in files) {
      final target = out.join(file.path);
      final parent = target.parent();
      if (parent != null) try ensureDirectory(parent);
      final binary = file.bytes;
      if (binary != null) {
        try Files.writeAtomic(target, binary).mapErr(e -> 'Cannot write ${file.path}: ${e.describe()}');
      } else {
        try Files.writeAtomicText(target, file.text ?? "")
          .mapErr(e -> 'Cannot write ${file.path}: ${e.describe()}');
      }
      written.push(target.toString());
    }
    return Ok(written);
  }

  /** Recursively ensure `dir` exists (works on host and Wasm virtual FS). */
  public static function ensureDirectory(dir:Path):Result<Void, String> {
    final dirStr = dir.toString();
    if (dirStr == "" || dirStr == "." || Files.metadata(dir).isOk()) return Ok();
    final parent = dir.parent();
    if (parent != null) {
      final parentStr = parent.toString();
      if (parentStr != "" && parentStr != dirStr && !Files.metadata(parent).isOk()) {
        try ensureDirectory(parent);
      }
    }
    return switch Files.createDirectory(dir) {
      case Ok(_): Ok();
      case Err(e):
        Files.metadata(dir).isOk() ? Ok() : Err('Cannot create $dirStr: ${e.describe()}');
    };
  }

  /** Deterministic SHA-256 revision stamp (`R-<10 hex>`) for a building source document. */
  public static function computeRevision(source:String):String {
    final digest = Sha256.digest(Bytes.ofString(source)).toHex();
    return "R-" + digest.slice(digest.startIndex(), digest.utf8Bytes().textIndex(10));
  }

  /** Deterministic SHA-256 revision stamp (`S-<10 hex>`) for a multi-building `SiteDocument`. */
  public static function computeSiteRevision(doc:SiteDocument):String {
    final buf = StringBuilder();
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

  /** Returns a safe `<number>-<slug>.dxf` filename for a drawing sheet. */
  public static function sheetFileName(number:String, title:String, fallbackId:String = "sheet"):String {
    final num = sanitizeToken(number, false);
    final slug = sanitizeToken(title, true);
    final stem = if (num != "" && slug != "") '$num-$slug' else if (num != "") num else if (slug != "") slug else {
      final fallback = sanitizeToken(fallbackId, true);
      fallback != "" ? fallback : "sheet";
    };
    return stem + ".dxf";
  }

  /** Returns a deduplicated `<number>-<slug>.dxf` filename across a sheet set. */
  public static function uniqueSheetFileName(number:String, title:String, fallbackId:String,
      used:Map<String, Bool>):String {
    final base = sheetFileName(number, title, fallbackId);
    if (!used.exists(base)) {
      used.set(base, true);
      return base;
    }
    final stem = base.splitOnceLast(".")?.before ?? base;
    final tag = sanitizeToken(fallbackId, true);
    var candidate = tag != "" ? '$stem-$tag.dxf' : '$stem-2.dxf';
    var n = 2;
    while (used.exists(candidate)) {
      candidate = '$stem-$n.dxf';
      n++;
    }
    used.set(candidate, true);
    return candidate;
  }

  /** Compute deduplicated filename stems (without extension) for composed sheets. */
  public static function sheetFileStems(plan:Plan, pages:ReadonlyArray<Sheet>):Array<String> {
    final defs = plan.binding.value.sheet;
    final usedNames:Map<String, Bool> = [];
    final stems:Array<String> = [];
    for (i in 0...pages.length) {
      final page = pages[i];
      final def = i < defs.length ? defs[i] : null;
      final num = def?.number ?? "";
      final title = def != null && def.header.labels.length > 0 ? def.header.labels[0] : "";
      stems.push(uniqueSheetFileName(num, title, page.id, usedNames).removeSuffix(".dxf"));
    }
    return stems;
  }

  static function describeMillworkFile(relName:String):String {
    return if (relName == "cut-list.csv") {
      "CNC millwork panel cut list with dimensions, grain, and edge banding";
    } else if (relName == "hardware-bom.csv") {
      "Millwork hardware BOM, edge-banding takeoff, and nested sheet stock counts";
    } else if (relName == "mep-audit.csv") {
      "Cabinetry-vs-MEP service clearance and coordination audit";
    } else if (relName == "part-labels.csv") {
      "Outfeed thermal part labels per nested sheet placement (dimensions, rotation, banding, bores, dados)";
    } else if (relName == "cnc/cnc-summary.csv") {
      "CNC router G-code program summary (cutouts, passes, cut length, cycle time)";
    } else if (relName.startsWith("cnc/") && relName.endsWith(".nc")) {
      'CNC router G-code program ($relName)';
    } else if (relName.endsWith(".dxf")) {
      'CNC nested panel cutting sheet ($relName R12 DXF)';
    } else {
      'Millwork artifact ($relName)';
    };
  }

  static function sanitizeToken(text:String, lowercase:Bool):String {
    final folded = (lowercase ? text.toLowerCase() : text)
      .replace("á", "a").replace("à", "a").replace("â", "a").replace("ã", "a").replace("ä", "a")
      .replace("Á", "A").replace("À", "A").replace("Â", "A").replace("Ã", "A").replace("Ä", "A")
      .replace("é", "e").replace("è", "e").replace("ê", "e").replace("ë", "e")
      .replace("É", "E").replace("È", "E").replace("Ê", "E").replace("Ë", "E")
      .replace("í", "i").replace("ì", "i").replace("î", "i").replace("ï", "i")
      .replace("Í", "I").replace("Ì", "I").replace("Î", "I").replace("Ï", "I")
      .replace("ó", "o").replace("ò", "o").replace("ô", "o").replace("õ", "o").replace("ö", "o")
      .replace("Ó", "O").replace("Ò", "O").replace("Ô", "O").replace("Õ", "O").replace("Ö", "O")
      .replace("ú", "u").replace("ù", "u").replace("û", "u").replace("ü", "u")
      .replace("Ú", "U").replace("Ù", "U").replace("Û", "U").replace("Ü", "U")
      .replace("ç", "c").replace("Ç", "C").replace("ñ", "n").replace("Ñ", "N");
    final out = StringBuilder();
    var lastDash = true;
    for (cp in folded.codePoints()) {
      final isAlnum = (cp >= "a".code && cp <= "z".code) || (cp >= "A".code && cp <= "Z".code)
        || (cp >= "0".code && cp <= "9".code);
      if (isAlnum) {
        out.append(String.fromCharCode(cp));
        lastDash = false;
      } else if (!lastDash) {
        out.append("-");
        lastDash = true;
      }
    }
    final raw = out.toString();
    return raw.endsWith("-") ? raw.slice(raw.startIndex(), raw.utf8Bytes().textIndex(raw.byteLength() - 1)) : raw;
  }
}
