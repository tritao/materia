package materia.machine.tooling;

import materia.casting.CastingInput;
import materia.casting.CastingInput.CastingTextInput;
import materia.casting.InsertOrigin.InsertGeometryBasis;
import materia.project.FileAccess;
import materia.project.JsonText;
import materia.tooling.ToolingCodec;
import materia.tooling.ToolingDiagnostic.ToolingCheckStatus;
import materia.tooling.ToolingValidation;
import materia.tooling.ToolingValidation.ToolingReadiness;
import materia.tooling.casting.CastingMoldPlan;
import materia.tooling.export.ToolingFabrication.FabricationPlan;
import materia.tooling.export.ToolingManifest;
import materia.tooling.process.CastingProcessSpec;
import std.text.StringBuilder;

typedef MissingToolingInput = {
  var reason:String;
  var checks:Array<String>;
  var artifacts:Array<String>;
}

/** Deterministic inventory of a freshly generated directory, excluding this manifest itself. */
class ToolingPackageManifest {
  static function fingerprint(manifestObj:std.json.JsonObject):String {
    final fields = [for (entry in manifestObj) if (entry.name != "packageFingerprint") entry];
    return ToolingCodec.digest(std.json.JsonValue.Object(std.json.JsonObject.of(fields)));
  }

  static function digest(bytes:std.bytes.Bytes):String {
    final value = std.crypto.Sha256.digest(bytes);
    final hex = StringBuilder();
    for (i in 0...value.length) hex.append(std.text.Format.hex(value.get(i), 2));
    return hex.toString();
  }

  public static function write(dir:String,
      f:FabricationPlan,
      checks:Array<ToolingValidation>,
      plan:CastingMoldPlan,
      ?process:CastingProcessSpec):Void {
    var records:Array<ToolingArtifact> = [];
    function visit(relative:String):Void {
      final names = [for (_e in FileAccess.list(dir + (relative == "" ? "" : "/" + relative))) _e.name];
      std.Comparison.sort(names);
      for (name in names) {
        final path = relative == "" ? name : relative + "/" + name;
        if (path == "manifest.json" || path == "README.md" || path == "START-HERE.md") continue;
        if ((switch std.fs.Files.metadata(dir + "/" + path) {
          case Ok(_m): _m.isDirectory();
          case Err(_): false;
        })) {
          visit(path);
        }
        else {
          if (path.endsWith(".step")) reproducibleStep(dir + "/" + path);
          final bytes = FileAccess.read(dir + "/" + path);
          records.push({path: path, bytes: bytes.length, sha256: digest(bytes)});
        }
      }
    }
    final all:Array<ToolingValidation> = [];
    final byRule:Map<String, ToolingValidation> = [];
    for (check in f.validation.concat(checks)) {
      final existing = byRule.get(check.rule);
      if (existing != null) {
        if (ToolingCodec.canonical(existing)
          != ToolingCodec.canonical(check)) {
          throw "Conflicting fabrication validation: " + check.rule;
        }
        continue;
      }
      byRule.set(check.rule, check);
      all.push(check);
    }
    all.sort((a, b) -> std.Comparison.compare(a.rule, b.rule));
    final seen = Map<String, Bool>();
    for (check in all) {
      if (seen.exists(check.rule)) throw "Duplicate fabrication rule";
      seen.set(check.rule, true);
    }
    FileAccess.writeText(dir + "/fabrication-validation.json", ToolingCodec.canonical(all) + "\n");
    // The detailed report participates in the single hash inventory.
    records = [];
    visit("");
    final missing = missingInputs(plan, f, all, process);
    final status = statusText(all, missing, [for (record in records) record.path]);
    for (name in ["README.md", "START-HERE.md"]) {
      final text = (name == "README.md" ? "# Mold kit status\n\n" : "# Start here\n\n") + status;
      FileAccess.writeText(dir + "/" + name, text);
      final bytes = FileAccess.read(dir + "/" + name);
      records.push({path: name, bytes: bytes.length, sha256: digest(bytes)});
    }
    records.sort((a, b) -> std.Comparison.compare(a.path, b.path));
    final draft:ToolingManifest = {
      format: "materia.tooling-manifest",
      version: 16,
      phase: 5,
      lengthUnit: materia.tooling.ToolingEnums.ToolingLengthUnit.Millimetres,
      sourceFingerprint: f.sourceFingerprint,
      fabricationFingerprint: f.fingerprint,
      packageFingerprint: "",
      files: records,
      fabrication: ToolingReadiness.evaluate(all),
      validation: "fabrication-validation.json",
      replacementGroups: f.replacementGroups
    };
    final manifest:ToolingManifest = {
      format: draft.format,
      version: draft.version,
      phase: draft.phase,
      lengthUnit: draft.lengthUnit,
      sourceFingerprint: draft.sourceFingerprint,
      fabricationFingerprint: draft.fabricationFingerprint,
      packageFingerprint: fingerprint(materia.casting.CastingRecordCodec
        .requireObject(materia.project.CanonicalJson.toJsonValue(draft), "manifest")),
      files: draft.files,
      fabrication: draft.fabrication,
      validation: draft.validation,
      replacementGroups: draft.replacementGroups
    };
    FileAccess.writeText(dir + "/manifest.json", ToolingCodec.canonical(manifest) + "\n");
  }

  /** Presentation only: collect typed unresolved values and their existing Pending
   * dependencies. This does not rerun checks or change their status/readiness. */
  public static function missingInputs(plan:CastingMoldPlan,
      f:FabricationPlan,
      checks:Array<ToolingValidation>,
      ?process:CastingProcessSpec):Array<MissingToolingInput> {
    final groups:Map<String, MissingToolingInput> = [];
    function add(reason:String, prefixes:Array<String>, artifacts:Array<String>, ?owner:String, ?suffix:String):Void {
      final blocked = checks.filter(check -> {
        final ownerId = owner, ruleSuffix = suffix;
        return check.status == Pending
          && (ownerId == null || check.affectedIds.contains(ownerId))
          && (ruleSuffix == null || check.rule.endsWith(ruleSuffix))
          && prefixes.any(prefix -> check.rule == prefix
          || (prefix.endsWith(".") && check.rule.startsWith(prefix)));
      });
      if (blocked.length == 0) return;
      var group = groups.get(reason);
      if (group == null) {
        group = {reason: reason, checks: [], artifacts: []};
        groups.set(reason, group);
      }
      for (check in blocked) {
        if (!group.checks.contains(check.rule)) group.checks.push(check.rule);
      }
      for (artifact in artifacts) {
        if (!group.artifacts.contains(artifact)) group.artifacts.push(artifact);
      }
    }
    function number(value:CastingInput, prefixes:Array<String>, artifacts:Array<String>, ?owner:String):Void {
      if (value is Unresolved(reason)) {
        add(reason, prefixes, artifacts, owner);
      }
    }
    function text(value:CastingTextInput, prefixes:Array<String>, artifacts:Array<String>, ?owner:String):Void {
      if (value is Unresolved(reason)) {
        add(reason, prefixes, artifacts, owner);
      }
    }
    final insertFiles = ["insert-manufacturing", "insert-", "fixture-", "datum-", "fabrication-validation.json"];
    final input = plan.document.input;
    for (requirement in input.interfaces) {
      number(requirement.finishingProcessErrorMm,
        ["tooling.fixture.budget." + input.id + "." + requirement.id],
        insertFiles,
        input.id);
    }
    for (insert in input.inserts) {
      for (requirement in insert.interfaces) {
        number(requirement.finishingProcessErrorMm,
          ["tooling.fixture.budget." + insert.id + "." + requirement.id],
          insertFiles,
          insert.id);
      }
      switch insert.origin {
        case Fabricated(manufacturing):
          text(manufacturing.processReference, ["fabrication.insert.plan."], insertFiles, insert.id);
          if (manufacturing.blank.match(Unselected)) {
            add("Insert blank stock and part-to-stock placement",
              ["fabrication.insert.blank."],
              insertFiles,
              insert.id);
          }
          for (mount in manufacturing.mountingRequirements) {
            final rules = [materia.tooling.casting.InsertManufacturingPlan.mountingRule(insert.id, mount.holeId)];
            text(mount.clearanceReference, rules, insertFiles, insert.id);
            final b = mount.budget;
            for (value in [
              b.clearanceDiameterMm,
              b.placementOffsetMm,
              b.placementAngleRad,
              b.assemblyAdjustmentMm,
              b.cureBowMm,
              b.machiningErrorMm,
              b.pitchAccumulationMm,
              b.requiredMarginMm
            ]) {
              number(value,
                rules,
                insertFiles,
                insert.id);
            }
          }
        case Catalogue(product):
          if (product.geometryBasis == NominalStudy) {
            add("Verified catalogue insert geometry: " + product.manufacturer + " " + product.reference,
              ["tooling.insert."],
              insertFiles,
              insert.id);
          }
      }
      if (insert.anchorage is Bolted(_, anchors)) {
        for (anchor in anchors) {
          if (anchor.locking is RetainingCompound(reference)) {
            text(reference,
              ["tooling.insert.anchorage." + insert.id + "." + anchor.id + ".locking"],
              ["insert-anchorage", "fabrication-validation.json"],
              insert.id);
          }
        }
      }
    }
    final context = input.interfaceContext;
    if (context != null) {
      for (occurrence in context.relationships) {
        final metrology = occurrence.relationship.metrology;
        final rule = ["tooling.relationship.metrology-budget."
          + std.crypto.Sha256.digest(std.bytes.Bytes.ofString(occurrence.id)).toHex()];
        text(metrology.instrumentReference, rule, ["replication-", "interface-", "fabrication-validation.json"]);
        number(metrology.uncertaintyMm, rule, ["replication-", "interface-", "fabrication-validation.json"]);
      }
    }
    if (f.spec.mixBearingStressMPa == null) {
      add("Cured mix bearing strength",
        ["tooling.insert.anchorage."],
        ["insert-anchorage", "fabrication-validation.json"],
        null,
        ".capacity.bearing");
    }
    if (f.spec.mixTensileStrengthMPa == null) {
      add("Cured mix tensile strength",
        ["tooling.insert.anchorage."],
        ["insert-anchorage", "fabrication-validation.json"],
        null,
        ".capacity.cone");
    }
    if (process != null) {
      final compoundRules = ["process.compound."];
      final processFiles = ["pour-", "process-", "castability-", "fabrication-validation.json"];
      text(process.compound.reference, compoundRules, processFiles);
      number(process.compound.maximumMassPerLiftKg, compoundRules, processFiles);
      if (process.compound.thickness is Unresolved(reason)) {
        add(reason, compoundRules, processFiles);
      }
      if (process.mixComposition == null) {
        add("Mix ingredients and weight fractions",
          ["process.pour.mix-quantities"],
          processFiles);
      }
      if (process.mixer == null) {
        add("Mixer capacity, mixing/transfer times and working time",
          ["process.pour.batch-schedule"],
          processFiles);
      }
      if (process.maximumAirEscapeWidthMm == null) {
        add("Permitted air-escape width",
          ["process.fill.air-escape-width"],
          ["fill-", "fabrication-validation.json"]);
      }
    }
    // Existing physical-evidence checks have named dependencies, not guessed
    // values or reflected nullable field names. Source changes stay separate.
    add("Machine, measured tools, fixtures and work-coordinate qualification",
      ["fabrication.cam.", "fabrication.fixture-machining."],
      ["cam-", ".ngc", "machining-instructions.md"]);
    add("Board/grip, pocket-jig, machining and contact-face sealing trial",
      ["fabrication.former-machining."],
      ["former-", "machining-instructions.md"]);
    add("Compaction method and measured peak pressure",
      ["fabrication.loads.compaction", "anchorage-compaction"],
      ["load-", "fabrication-validation.json"]);
    add("Insert anchorage pull-out/shear coupon",
      ["tooling.insert.anchorage."],
      ["insert-anchorage", "fabrication-validation.json"],
      null,
      ".capacity");
    add("Closure, brace, restraint and support load-path capacity evidence",
      [
        "fabrication.braces",
        "fabrication.fasteners",
        "fabrication.core-restraint.",
        "fabrication.rigid-restraint.",
        "fabrication.support-loadpath.",
        "closure-loads"
      ],
      ["load-", "hardware", "fabrication-validation.json"]);
    add("Resin, EPS, adhesive and release-system compatibility evidence",
      ["fabrication.materials.compatibility", "materials-process"],
      ["material", "fabrication-validation.json"]);
    add("Insert inspection results and drawing release",
      ["fabrication.insert.inspection.", "fabrication.insert.final-inspection.", "fabrication.insert.drawing."],
      insertFiles);
    add("Datum accuracy, fixing, hole protection and post-cure removal evidence",
      ["tooling.fixture.attachment.", "insert-fixtures"],
      insertFiles);
    for (unit in plan.coreUnits) {
      add("EPS breakup and extraction trial",
        ["process.castability.release." + unit.featureId],
        ["core-", "castability-", "fabrication-validation.json"]);
    }
    add("Handling equipment, measured mass/CoM and flip procedure",
      ["tooling.handling.flip"],
      ["handling", "fabrication-validation.json"]);
    add("Native reconstruction and sequence review",
      ["fabrication.geometry-and-sequence"],
      ["fabrication-validation.json"]);
    final result = [for (group in groups) group];
    for (group in result) {
      std.Comparison.sort(group.checks);
      std.Comparison.sort(group.artifacts);
    }
    result.sort((a, b) -> std.Comparison.compare(a.reason, b.reason));
    return result;
  }

  static function markdown(text:String):String {
    return text.replace("\r", " ").replace("\n", " ").replace("`", "'");
  }

  /** A display selector names the exact shared rule segments. Instance records
   * stay in the detailed report rather than being repeated in the opening list. */
  static function selectors(ids:Array<String>):Array<String> {
    final families:Map<String, Array<String>> = [];
    for (id in ids) {
      final key = id.split(".").slice(0, 2).join(".");
      var family = families.get(key);
      if (family == null) {
        family = [];
        families.set(key, family);
      }
      family.push(id);
    }
    final result:Array<String> = [];
    for (family in families) {
      std.Comparison.sort(family);
      if (family.length == 1) {
        result.push("`" + family[0] + "` (1 check)");
        continue;
      }
      final rows = [for (id in family) id.split(".")];
      final first = rows[0];
      var head = 0;
      var tail = 0;
      while (head < first.length
        && !rows.any(row -> row.length <= head || row[head] != first[head])) {
        head++;
      }
      while (tail < first.length - head && !rows.any(row -> row.length <= head + tail
        || row[row.length - tail - 1] != first[first.length - tail - 1])) {
        tail++;
      }
      var parts = first.slice(0, head);
      parts.push("*");
      if (tail > 0) parts = parts.concat(first.slice(first.length - tail));
      result.push("`" + parts.join(".") + "` (" + family.length + " checks)");
    }
    std.Comparison.sort(result);
    return result;
  }

  public static function statusText(checks:Array<ToolingValidation>,
      missing:Array<MissingToolingInput>,
      files:Array<String>):String {
    final output = StringBuilder();
    final covered:Map<String, Bool> = [];
    output.append("## Missing inputs and evidence\n\n");
    output.append("These inputs block qualification and release of the linked review artifacts. Rule selectors below summarize the instance IDs in [the detailed report](fabrication-validation.json); no instance record or check status is removed.\n\n");
    if (missing.length == 0) output.append("No unresolved inputs block the recorded checks.\n\n");
    for (input in missing) {
      output.append("- **" + markdown(input.reason) + "**\n");
      output.append("  Blocks checks: " + selectors(input.checks).join(", ") + ".\n");
      final artifacts = files.filter(file -> input.artifacts.any(prefix -> file.startsWith(prefix)
        || file.endsWith(prefix)));
      std.Comparison.sort(artifacts);
      final links = artifacts.length <= 4 ? [for (file in artifacts) "[" + file + "](" + file + ")"].join(", ")
        : artifacts.length + " files in [the inventory](manifest.json), selected by "
        + [for (prefix in input.artifacts) "`" + prefix + "`"].join(", ");
      output.append("  Blocks artifact release: " + (artifacts.length == 0 ? "see the detailed report" : links)
        + ".\n\n");
      for (id in input.checks) covered.set(id, true);
    }
    final readiness = ToolingReadiness.evaluate(checks);
    output.append("## Recorded kit status\n\n");
    output.append("Fabrication ready: **" + (readiness.ready ? "yes"
      : "no") + "**. " + checks.count(row -> row.status == Pass) + " Pass / " + checks.count(row -> row.status
      == Pending) + " Pending / " + checks.count(row -> row.status
      == Unsupported) + " Unsupported / " + checks.count(row -> row.status == Fail) + " Fail.\n\n");
    for (check in checks) {
      if (check.status
        == Fail) {
        output.append("- **Fail** `" + check.rule + "`: " + markdown(check.message) + "\n");
      }
    }
    output.append("\nSource actions and other unresolved checks remain in [the detailed report](fabrication-validation.json). They are not replaced by the input summary.\n\n");
    for (status in [Pending, Unsupported]) {
      final ids = [for (check in checks) if (check.status == status && !covered.exists(check.rule)) check.rule];
      if (ids.length > 0) output.append("- " + status + ": " + selectors(ids).join(", ") + ".\n");
    }
    return output.toString();
  }

  /** Normalize only the generated STEP timestamp, never its geometry. */
  static function reproducibleStep(path:String):Void {
    final s = FileAccess.readText(path);
    final prefix = "FILE_NAME('Open CASCADE Shape Model','";
    final header = s.splitOnce(prefix);
    if (header == null) throw "Generated STEP has an unsupported header";
    final rest = header.after.splitOnce("'");
    if (rest == null) throw "Generated STEP has an invalid header";
    final normalized = header.before + prefix + "1970-01-01T00:00:00'" + rest.after;
    if (normalized != s) FileAccess.writeText(path, normalized);
  }

  static function readValidation(raw:std.json.JsonValue):Array<ToolingValidation> {
    final rows = raw.asList();
    if (rows == null) throw "Invalid tooling validation records";
    final result:Array<ToolingValidation> = [];
    function strings(value:Array<std.json.JsonValue>):Array<String> {
      return [for (entry in value) {
        final text = entry.asText();
        if (text == null) throw "Invalid tooling validation text";
        text;
      }];
    }
    for (rowValue in rows) {
      final row = materia.casting.CastingRecordCodec.requireObject(rowValue, "tooling validation");
      materia.casting.CastingRecordCodec.jsonFields(row,
        ["rule", "affectedIds", "status", "severity", "message", "evidence"]);
      final status:ToolingCheckStatus =
        switch materia.casting.CastingRecordCodec.jsonString(row,
        "status") {
          case "pass":
            materia.tooling.ToolingDiagnostic.ToolingCheckStatus.Pass;
          case "pending":
            materia.tooling.ToolingDiagnostic.ToolingCheckStatus.Pending;
          case "fail":
            materia.tooling.ToolingDiagnostic.ToolingCheckStatus.Fail;
          case "unsupported":
            materia.tooling.ToolingDiagnostic.ToolingCheckStatus.Unsupported;
          default:
            throw "Invalid tooling validation status";
        };
      final severity:materia.tooling.ToolingDiagnostic.ToolingSeverity =
        switch materia.casting.CastingRecordCodec.jsonString(row,
        "severity") {
          case "info":
            materia.tooling.ToolingDiagnostic.ToolingSeverity.Info;
          case "warning":
            materia.tooling.ToolingDiagnostic.ToolingSeverity.Warning;
          case "error":
            materia.tooling.ToolingDiagnostic.ToolingSeverity.Error;
          default:
            throw "Invalid tooling validation severity";
        };
      final check:ToolingValidation = {
        rule: materia.casting.CastingRecordCodec.jsonString(row, "rule"),
        affectedIds: strings(materia.casting.CastingRecordCodec.jsonArray(row, "affectedIds")),
        status: status,
        severity: severity,
        message: materia.casting.CastingRecordCodec.jsonString(row, "message"),
        evidence: strings(materia.casting.CastingRecordCodec.jsonArray(row, "evidence"))
      };
      ToolingReadiness.validate(check);
      result.push(check);
    }
    return result;
  }

  public static function verify(dir:String):Void {
    final manifestValue = JsonText.parse(FileAccess.readText(dir + "/manifest.json"), dir + "/manifest.json");
    final manifestObj = manifestValue.asObject();
    final keys = [
      "format",
      "version",
      "phase",
      "lengthUnit",
      "sourceFingerprint",
      "fabricationFingerprint",
      "packageFingerprint",
      "files",
      "fabrication",
      "validation",
      "replacementGroups"
    ];
    if (manifestObj == null) throw "Unsupported tooling manifest";
    for (entry in manifestObj) {
      if (!keys.contains(entry.name)) throw "Unknown tooling manifest field";
    }
    for (key in keys) {
      if (!manifestObj.has(key)) throw "Missing tooling manifest field";
    }
    if (manifestObj.string("format") != "materia.tooling-manifest" || manifestObj.int("version") != 16)
      throw "Unsupported tooling manifest";
    final files = manifestObj.array("files");
    if (files == null) throw "Invalid tooling manifest files";
    var previous = "";
    final validationName = manifestObj.string("validation");
    var validationCount = 0;
    for (entry in files) {
      final file = entry.asObject();
      final name = file?.string("path");
      if (file == null || name == null) throw "Invalid tooling manifest path/order";
      if (name == "" || name.contains("\\") || name == "manifest.json"
        || std.Comparison.compare(previous,
        name) >= 0) {
        throw "Invalid tooling manifest path/order";
      }
      for (part in name.split("/")) {
        if (part == ""
          || part == "." || part == "..") {
          throw "Invalid tooling manifest path";
        }
      }
      previous = name;
      final path = dir + "/" + name;
      if (!std.fs.Files.metadata(path).isOk() || (switch std.fs.Files.metadata(path) {
        case Ok(_m): _m.isDirectory();
        case Err(_): false;
      })) {
        throw "Missing tooling artifact: " + name;
      }
      final bytes = FileAccess.read(path);
      if (bytes.length != file.int("bytes") || digest(bytes) != file.string("sha256"))
        throw "Tooling artifact hash differs: " + name;
      if (name == validationName) validationCount++;
    }
    if (validationName != "fabrication-validation.json" || validationCount != 1)
      throw "Missing hashed fabrication validation report";
    readValidation(JsonText.parse(FileAccess.readText(dir + "/" + validationName), dir + "/" + validationName));
    final expected = fingerprint(manifestObj);
    if (expected != manifestObj.string("packageFingerprint")) throw "Tooling package fingerprint differs";
  }
}
