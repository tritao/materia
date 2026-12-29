import materia.tooling.casting.CastingMoldPlanner;

class MillMoldPreview {
  /** Both source-project mold variants use the same setup and native planner as exports. */
  public static function scene(frame:BenchMillFrame, casting:MillMoldSetup.MillMoldCasting):std.bytes.Bytes {
    final document = MillMoldSetup.document(frame, CastingShopRecipe.BOARD_THICKNESS_MM, casting);
    final plan = materia.machine.tooling.CastingMoldCad.plan(document, MillMoldSetup.options(frame, casting));
    return materia.machine.tooling.CastingMoldExport.artifact(plan);
  }

  public static function main():Void {
    final frame = MillProject.smallFrame();
    final casting:MillMoldSetup.MillMoldCasting = std.process.Environment.arguments().contains("--column")
      ? MillMoldSetup.MillMoldCasting.Column : MillMoldSetup.MillMoldCasting.Base;
    final input = MillMoldSetup.input(frame,
      casting);
    final stem = casting == MillMoldSetup.MillMoldCasting.Column ? "column" : "base";
    final document = MillMoldSetup.document(frame, CastingShopRecipe.BOARD_THICKNESS_MM, casting);
    final options = MillMoldSetup.options(frame, casting);
    if (std.process.Environment.arguments().contains("--fabrication")) {
      MillFabricationPreview.write(document,
        options,
        casting == MillMoldSetup.MillMoldCasting.Column ? frame.column : frame.base,
        stem,
        "mill-" + stem + "-process-review");
      return;
    }
    final cwd = std.fs.Files.workingDirectory().toString();
    final root = std.fs.Files.metadata(cwd + "/manufacturing/machine").isOk()
      ? cwd + "/manufacturing/machine/tests/bench-mill" : cwd;
    final dir = root + "/build/tooling/" + stem;
    std.fs.Files.createDirectory(root + "/build/tooling").unwrap();
    std.fs.Files.createDirectory(dir).unwrap();
    CastingMoldPlanner.setGeometry(materia.machine.tooling.NativeCastingMoldKernel());
    final sourceReview = CastingMoldPlanner.assess(document, options);
    if (sourceReview.plan == null) {
      final reportDir = root + "/build/tooling/" + stem + "-source-assessment/" + sourceReview.sourceFingerprint;
      materia.machine.tooling.ToolingFiles.directory(reportDir);
      std.fs.Files.writeText(reportDir + "/source-document.json",
        materia.tooling.ToolingCodec.encode(document)).unwrap();
      std.fs.Files.writeText(reportDir + "/source-assessment.json",
        std.json.Json.print(materia.cad.parametric.DocumentCodec.toJsonValue(sourceReview), "\t") + "\n").unwrap();
      println("Unsupported source geometry: " + reportDir + "; no current mold geometry was generated.");
      return;
    }
    final plan:materia.tooling.casting.CastingMoldPlan = sourceReview.plan;
    final assessment = materia.machine.tooling.CastingMoldCad.assess(plan);
    final review = assessment.geometry;
    if (review == null) {
      final reportDir = root + "/build/tooling/" + stem + "-source-assessment/" + sourceReview.sourceFingerprint;
      materia.machine.tooling.ToolingFiles.directory(reportDir);
      std.fs.Files.writeText(reportDir + "/review.json",
        std.json.Json.print(materia.cad.parametric.DocumentCodec.toJsonValue({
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
      std.json.Json.print(materia.cad.parametric.DocumentCodec.toJsonValue(review), "\t") + "\n").unwrap();
    if (casting == MillMoldSetup.MillMoldCasting.Base
      && std.process.Environment.arguments().contains("--checks")) {
      MillMoldChecks.run(frame,
        plan,
        review);
    }
    materia.machine.tooling.CastingMoldExport.write(plan, dir, review);
    println(stem + " mold plan: "
      + plan.cores.length + " cores, " + plan.formers.length + " formers, " + plan.fixtures.length + " datum fixtures");
  }
}
