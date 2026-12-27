import materia.tooling.casting.CastingMoldPlanner;

class MillMoldPreview {
  /** Both source-project mold variants use the same setup and native planner as exports. */
  public static function scene(frame:BenchMillFrame, casting:MillMoldSetup.MillMoldCasting):std.bytes.Bytes {
    var document = MillMoldSetup.document(frame, CastingShopRecipe.BOARD_THICKNESS_MM, casting);
    var plan = machinekit.tooling.CastingMoldCad.plan(document, MillMoldSetup.options(frame, casting));
    return machinekit.tooling.CastingMoldExport.artifact(plan);
  }

  public static function main():Void {
    var frame = MillProject.smallFrame();
    var casting:MillMoldSetup.MillMoldCasting = std.process.Environment.arguments().contains("--column")
      ? MillMoldSetup.MillMoldCasting.Column : MillMoldSetup.MillMoldCasting.Base;
    var input = MillMoldSetup.input(frame,
      casting),
      stem = casting == MillMoldSetup.MillMoldCasting.Column ? "column" : "base";
    var document = MillMoldSetup.document(frame, CastingShopRecipe.BOARD_THICKNESS_MM, casting);
    var options = MillMoldSetup.options(frame, casting);
    if (std.process.Environment.arguments().contains("--fabrication")) {
      MillFabricationPreview.write(document,
        options,
        casting == MillMoldSetup.MillMoldCasting.Column ? frame.column : frame.base,
        stem,
        "mill-" + stem + "-process-review");
      return;
    }
    var cwd = std.fs.Files.workingDirectory().toString(),
      root = std.fs.Files.metadata(cwd + "/manufacturing/machinekit").isOk()
        ? cwd + "/manufacturing/machinekit/examples/bench-mill" : cwd;
    var dir = root + "/build/tooling/" + stem;
    std.fs.Files.createDirectory(root + "/build/tooling").unwrap();
    std.fs.Files.createDirectory(dir).unwrap();
    CastingMoldPlanner.setGeometry(new machinekit.tooling.NativeCastingMoldKernel());
    var sourceReview = CastingMoldPlanner.assess(document, options);
    if (sourceReview.plan == null) {
      var reportDir = root + "/build/tooling/" + stem + "-source-assessment/" + sourceReview.sourceFingerprint;
      machinekit.tooling.ToolingFiles.directory(reportDir);
      std.fs.Files.writeText(reportDir + "/source-document.json",
        materia.tooling.ToolingCodec.encode(document)).unwrap();
      std.fs.Files.writeText(reportDir + "/source-assessment.json",
        std.json.Json.print(cadkit.parametric.DocumentCodec.toJsonValue(sourceReview), "\t") + "\n").unwrap();
      println("Unsupported source geometry: " + reportDir + "; no current mold geometry was generated.");
      return;
    }
    var plan:materia.tooling.casting.CastingMoldPlan = sourceReview.plan;
    var assessment = machinekit.tooling.CastingMoldCad.assess(plan), review = assessment.geometry;
    if (review == null) {
      var reportDir = root + "/build/tooling/" + stem + "-source-assessment/" + sourceReview.sourceFingerprint;
      machinekit.tooling.ToolingFiles.directory(reportDir);
      std.fs.Files.writeText(reportDir + "/review.json",
        std.json.Json.print(cadkit.parametric.DocumentCodec.toJsonValue({
          validation: plan.validation,
          diagnostics: assessment.diagnostics.items,
          fabrication: plan.fabrication
        }),
        "\t")).unwrap();
      println("Unsupported tooling strategy: " + reportDir + "; no current mold geometry was generated.");
      return;
    }
    std.fs.Files.writeText(dir + "/source-input.json", materia.tooling.ToolingCodec.canonical(input) + "\n").unwrap();
    std.fs.Files.writeText(dir + "/review.json",
      std.json.Json.print(cadkit.parametric.DocumentCodec.toJsonValue(review), "\t") + "\n").unwrap();
    if (casting == MillMoldSetup.MillMoldCasting.Base
      && std.process.Environment.arguments().contains("--checks")) {
      MillMoldChecks.run(frame,
        plan,
        review);
    }
    machinekit.tooling.CastingMoldExport.write(plan, dir, review);
    println(stem + " mold plan: "
      + plan.cores.length + " cores, " + plan.formers.length + " formers, " + plan.fixtures.length + " datum fixtures");
  }
}
