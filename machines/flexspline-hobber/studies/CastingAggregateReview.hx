import hobber.HobberSkeleton;
import materia.assembly.AssemblyFrames as F;
import materia.cad.modeling.Scope;
import materia.casting.Box3;
import materia.casting.BoxAlgebra;
import materia.machine.catalog.RepositoryRoot;
import materia.machine.tooling.CastingMoldCad;
import materia.machine.tooling.CastingWallReview;
import materia.machine.tooling.ToolingProcessExport;
import materia.project.FileAccess;
import materia.tooling.ToolingCodec;
import materia.tooling.casting.CastingMoldPlan;
import materia.tooling.process.CastingProcessAnalysis;

/** Source-only decision report. No source mutation, kit export or CAM run. */
class CastingAggregateReview {
  /** The bench mill's castings, which need no supplier CAD. */
  public static final MILL = ["base", "column"];

  /** The hobber's castings, sized from its pinned supplier screw supports. */
  public static final HOBBER = ["plinth", "hobber-column"];

  /** Review the castings named in `only`, or all of them. */
  public static function run(?outDir:String, ?only:Array<String>):Void {
    final out = outDir ?? RepositoryRoot.path("machines/flexspline-hobber/build/aggregate-review");
    materia.machine.tooling.ToolingFiles.directory(out);
    final selected = only ?? MILL.concat(HOBBER);
    for (id in selected) {
      if (!MILL.contains(id) && !HOBBER.contains(id)) throw "Unknown casting selector: " + id;
    }
    final frame = MillProject.smallFrame();
    final entries = [
      {id: "base", document: MillMoldSetup.document(frame), options: MillMoldSetup.options(frame)},
      {
        id: "column",
        document: MillMoldSetup.document(frame,
          CastingShopRecipe.BOARD_THICKNESS_MM,
          MillMoldSetup.MillMoldCasting.Column),
        options: MillMoldSetup.options(frame, MillMoldSetup.MillMoldCasting.Column)
      }
    ];
    if (selected.contains("plinth")) {
      final source = hobber.MineralCastBed(HobberSkeleton.reference());
      final document = HobberMoldSetup.document(source);
      entries.push({id: "plinth", document: document, options: HobberMoldSetup.options(document.input)});
    }
    if (selected.contains("hobber-column")) {
      final source = hobber.MineralCastColumn(HobberSkeleton.reference());
      final document = HobberMoldSetup.document(source,
        HobberMoldSetup.HobberMoldCasting.Column);
      entries.push({id: "hobber-column", document: document, options: HobberMoldSetup.options(document.input)});
    }
    final summary:Array<Any> = [];
    final allRows:Array<Array<String>> = [];
    final allWitnesses:Array<Array<String>> = [];
    for (entry in entries) {
      if (selected.contains(entry.id)) {
        println("START aggregate source " + entry.id);
        final plan = CastingMoldCad.plan(entry.document, entry.options);
        final spec = CastingShopRecipe.process(plan.document.recipe,
          "aggregate-source-review");
        final fabrication = CastingShopRecipe.fabrication();
        final process = CastingProcessAnalysis.analyze(plan,
          spec,
          fabrication.gravityMps2,
          fabrication,
          materia.machine.tooling.CastingFillAnalysis.fromPlan,
          CastingWallReview.fromPlan);
        final report = process.aggregate;
        final dir = out + "/" + entry.id;
        if (report == null) throw "Missing classified aggregate report";
        materia.machine.tooling.ToolingFiles.directory(dir);
        final rows = ToolingProcessExport.writeAggregate(plan, report, dir);
        if (allRows.length == 0) allRows.push(rows.groups[0]);
        for (index in 1...rows.groups.length) allRows.push(rows.groups[index]);
        if (allWitnesses.length == 0) allWitnesses.push(rows.witnesses[0]);
        for (index in 1...rows.witnesses.length) allWitnesses.push(rows.witnesses[index]);
        summary.push({
          id: entry.id,
          sourceFingerprint: report.sourceFingerprint,
          failingPairs: report.groups.count(group -> group.status
            == materia.tooling.ToolingDiagnostic.ToolingCheckStatus.Fail),
          classes: [for (kind in materia.tooling.process.AggregateGate.kinds()) {
            kind: kind, pairs: report.groups.count(group -> group.kind == kind),
            failingPairs: report.groups.count(group -> group.kind == kind
              && group.status == materia.tooling.ToolingDiagnostic.ToolingCheckStatus.Fail)
          }],
          validation: report.validation
        });
        if (entry.id == "base") aft(plan, frame, dir);
        println("DONE aggregate source " + entry.id + ": " + report.failures.length + " failing locations");
      }
    }
    FileAccess.writeText(out + "/summary.json", ToolingCodec.canonical(summary) + "\n");
    FileAccess.writeText(out + "/aggregate-groups.csv",
      materia.tooling.export.ToolingFabrication.csv(allRows));
    FileAccess.writeText(out + "/aggregate-witnesses.csv",
      materia.tooling.export.ToolingFabrication.csv(allWitnesses));
  }

  static function aft(plan:CastingMoldPlan, frame:BenchMillFrame, dir:String):Void {
    final scope = Scope();
    defer scope.close();
    final layout = frame.layout;
    final region:Box3 = {
      x: -layout.baseWidth / 2,
      y: layout.columnFront - layout.baseCentreY,
      z: 0,
      width: layout.baseWidth,
      depth: layout.rear - layout.columnFront,
      height: layout.baseHeight
    };
    final molded = scope.own(CastingMoldCad.source(plan));
    final inverse = F.inverse(plan.document.setup.sourceToMold);
    final source = scope.own(materia.machine.assembly.PosedParts.moved(molded, inverse));
    final clip = scope.own(materia.machine.tooling.ToolingBlock.placedBox(region));
    final actual = scope.own(source.intersect(clip));
    final cuts:Array<Box3> = [];
    for (obstacle in CastingWallReview.sourceObstacles(plan, scope)) {
      final b = obstacle.box;
      cuts.push(materia.tooling.casting.CastingMoldPlanner.box(b.width,
        b.depth,
        b.height,
        F.compose(inverse, F.translation(b.x + b.width / 2, b.y + b.depth / 2, b.z))));
    }
    // Obstacle bounds only propose a conservative inner certificate. A native
    // Boolean proves it is contained in the actual aft region before credit.
    final cells = BoxAlgebra.coalesce(BoxAlgebra.subtract([region], cuts));
    var best:Null<Box3> = null;
    var lower = 0.0;
    for (cell in cells) {
      final diameter = Math.min(cell.width, Math.min(cell.depth, cell.height));
      if (diameter > lower) {
        lower = diameter;
        best = cell;
      }
    }
    var difference = 0.0;
    if (best != null) {
      final inner = scope.own(materia.machine.tooling.ToolingBlock.placedBox(best));
      final outside = scope.own(inner.subtract(actual));
      difference = outside.volume();
      if (difference > 1e-5) throw "Aft section inner certificate is outside the actual casting";
    }
    final bounds = actual.shape.bounds();
    final low = bounds.get_min();
    final high = bounds.get_max();
    final upper = Math.min(high.get_x() - low.get_x(),
      Math.min(high.get_y() - low.get_y(), high.get_z() - low.get_z()));
    final spec = CastingShopRecipe.process(plan.document.recipe, "aft-section-review");
    final decision = CastingProcessAnalysis.sectionLimit(lower, upper, spec.compound.thickness);
    final check = materia.tooling.process.FillAnalysis.check("process.compound.aft-section",
      [plan.document.input.id],
      decision.status,
      "Certified aft inscribed-diameter interval " + lower + ".." + upper + " mm. " + decision.message,
      []);
    final record = {
      sourceFingerprint: materia.tooling.casting.CastingMoldPlanner.fingerprint(plan),
      sourceRegion: region,
      actualVolumeMm3: actual.volume(),
      diameterLowerMm: lower,
      diameterUpperMm: upper,
      innerBox: best,
      innerBoxOutsideVolumeMm3: difference,
      limit: materia.tooling.process.CastingProcessSpec.ProcessSpecs.thicknessRecord(spec.compound.thickness),
      validation: check,
      method: "Contained box supplies an inscribed-sphere lower bound; exact outer extents supply its upper bound. No non-box orthogonal/junction result is claimed."
    };
    FileAccess.writeText(dir + "/mill-base-aft-section.json", ToolingCodec.canonical(record) + "\n");
  }
}
