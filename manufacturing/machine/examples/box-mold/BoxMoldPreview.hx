import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.drawing.dxf.Drawing2D;
import materia.drawing.dxf.DrawingEntity;
import materia.drawing.dxf.Dxf;
import materia.drawing.dxf.Segment;
import materia.drawing.dxf.Svg;
import materia.machine.assembly.AssemblyPreview;
import materia.machine.assembly.MachineAssembly;
import materia.machine.tooling.BoxMoldCad;
import materia.machine.tooling.PanelDrawing;
import materia.machine.tooling.ToolingBlock;
import materia.machine.tooling.ToolingPanel;
import materia.project.SceneArtifact;
import materia.spatial.Vec2;
import materia.tooling.casting.CastingMoldPlanner;
import materia.tooling.casting.CoreSupport.CoreSupportKind;
import materia.tooling.panel.PanelCodec;

class BoxMoldPreview {
  static function meshes(a:MachineAssembly, dir:String, prefix:String):Void {
    final poses = a.solvedPoses();
    final rows:Array<{id:String, pose:Null<AssemblyFrame>, color:Array<Float>}> = [];
    for (row in a.components()) {
      final mesh = AssemblyPreview.part(row.id, row.id, row.component.geometry(), row.component.materialId);
      final stem = prefix + "-" + row.id;
      std.fs.Files.write(dir + "/" + stem + ".vertices", mesh.vertices).unwrap();
      std.fs.Files.write(dir + "/" + stem + ".indices", mesh.indices).unwrap();
      rows.push({id: stem, pose: poses.get(row.id), color: [mesh.red, mesh.green, mesh.blue]});
    }
    std.fs.Files.writeText(dir + "/" + prefix + "-meshes.json", materia.project.CanonicalJson.write(rows)).unwrap();
  }

  public static function main():Void {
    var thickness = 18.0;
    var turn = false;
    var bedCore = false;
    for (arg in std.process.Environment.arguments()) {
      if (arg.startsWith("--thickness=")) {
        thickness =
          Float.parse(arg.removePrefix("--thickness=").trim()).unwrapOr(Float.NaN);
      }
      if (arg == "--quarter-turn") turn = true;
      if (arg == "--bed-core") bedCore = true;
    }
    final p = CastingMoldPlanner.planSinglePocket(SinglePocketSetup.document(thickness,
      turn, bedCore));
    final report = BoxMoldCad.review(p);
    final cwd = std.fs.Files.workingDirectory().toString();
    var dir = std.fs.Files.metadata(cwd + "/manufacturing/machine").isOk()
      ? cwd + "/manufacturing/machine/examples/box-mold/build/review" : cwd + "/build/review";
    if (bedCore) dir += "-bed";
    std.fs.Files.createDirectory(dir).unwrap();
    std.fs.Files.writeText(dir + "/review.json",
      std.json.Json.print(materia.cad.parametric.DocumentCodec.toJsonValue({
        phase: 3,
        fingerprint: CastingMoldPlanner.fingerprint(p),
        geometry: report,
        qualification: "REVIEW ONLY: physical restraint, datum accuracy, anchorage, compaction, loads and handling pending",
        graphScope: "Assembly includes cores/inserts. Demolding begins after screw/clamp release and adhesive release; core support, EPS withdrawal/breakout and cured casting all participate. Straight translation sweeps only."
      }),
      "\t") + "\n").unwrap();
    for (m in p.panels.members.concat(p.supportPanels)) {
      final panel = m.panel;
      final base = PanelDrawing.drawing(panel);
      final entities = base.entities().copy();
      entities.push(Label(Text, Vec2(0, -22), 3, "REVIEW ONLY: physical qualification pending"));
      final drawing = Drawing2D(entities);
      std.fs.Files.writeText(dir + "/" + panel.id + ".svg", Svg.write(drawing)).unwrap();
      std.fs.Files.writeText(dir + "/" + panel.id + ".dxf", Dxf.write(drawing)).unwrap();
      std.fs.Files.writeText(dir + "/" + panel.id + ".panel.json", PanelCodec.encode(panel)).unwrap();
      final part = ToolingPanel.fromPlan(panel, "coated particleboard").geometry();
      part.shape.exportStep(dir + "/" + panel.id + ".step");
      part.close();
    }
    for (c in p.cores) {
      final b = c.layers[0].block;
      final component = ToolingBlock.fromBox(b, "EPS tooling");
      final part = component.geometry();
      part.shape.exportStep(dir + "/" + c.id + ".step");
      part.close();
      final record = materia.tooling.casting.MoldCores.singlePocketRecord(c, p.document.recipe);
      final recordObj = materia.casting.CastingRecordCodec.asObject(record);
      final entries = recordObj == null ? [] : [for (entry in recordObj) entry];
      entries.sort((left, right) -> std.Comparison.compare(left.name, right.name));
      final cutting = std.json.JsonValue.Object(std.json.JsonObject.of(entries));
      std.fs.Files.writeText(dir + "/" + c.id + ".cutting.json",
        std.json.Json.print(cutting, "\t") + "\n").unwrap();
      final lines = [
        Curve(Outline, Segment.line(Vec2(0, 0), Vec2(b.width, 0))),
        Curve(Outline, Segment.line(Vec2(b.width, 0), Vec2(b.width, b.height))),
        Curve(Outline, Segment.line(Vec2(b.width, b.height), Vec2(0, b.height))),
        Curve(Outline, Segment.line(Vec2(0, b.height), Vec2(0, 0))),
        Label(Text,
          Vec2(0, b.height + 8),
          3,
          c.id + " finished EPS profile; wire +Y, span " + b.depth + " mm; no kerf allowance"),
        Label(Text,
          Vec2(0, -8),
          3,
          "REVIEW ONLY; support " + c.support.kind + "; adhesive and thermal process pending")
      ];
      final foot = c.support.foot;
      if (foot != null) {
        final fb = foot.cutting.block;
        final fp = ToolingBlock.fromBox(fb, "EPS tooling").geometry();
        fp.shape.exportStep(dir + "/" + c.id + "-foot.step");
        fp.close();
        std.fs.Files.writeText(dir + "/" + c.id + "-foot.cutting.json",
          std.json.Json.print(materia.cad.parametric.DocumentCodec.toJsonValue(foot), "\t") + "\n").unwrap();
        final fd = Drawing2D([
          Curve(Outline, Segment.line(Vec2(0, 0), Vec2(fb.width, 0))),
          Curve(Outline, Segment.line(Vec2(fb.width, 0), Vec2(fb.width, fb.height))),
          Curve(Outline, Segment.line(Vec2(fb.width, fb.height), Vec2(0, fb.height))),
          Curve(Outline, Segment.line(Vec2(0, fb.height), Vec2(0, 0))),
          Label(Text,
            Vec2(0, fb.height + 8),
            3,
            c.id + " locating foot; wire +Y; span " + fb.depth + " mm; no kerf allowance"),
          Label(Text,
            Vec2(0, -8),
            3,
            "Glue lines above/below foot: " + c.support.adhesiveThickness + " mm each; qualification pending")
        ]);
        std.fs.Files.writeText(dir + "/" + c.id + "-foot.svg", Svg.write(fd)).unwrap();
        std.fs.Files.writeText(dir + "/" + c.id + "-foot.dxf", Dxf.write(fd)).unwrap();
      }
      final drawing = Drawing2D(lines);
      std.fs.Files.writeText(dir + "/" + c.id + ".svg", Svg.write(drawing)).unwrap();
      std.fs.Files.writeText(dir + "/" + c.id + ".dxf", Dxf.write(drawing)).unwrap();
    }
    final casting = BoxMoldCad.reconstructed(p);
    casting.shape.exportStep(dir + "/reconstructed-casting.step");
    casting.close();
    materia.machine.tooling.ToolingReleaseExport.write(p, materia.machine.tooling.FormerShopExport.build(p), dir);
    final assembled = BoxMoldCad.assembly(p);
    final saved = assembled.encode();
    MachineAssembly.decode(saved, materia.machine.tooling.ToolingComponents.registry()).validate();
    meshes(assembled, dir, "assembled");
    std.fs.Files.writeText(dir + "/mold.assembly.json", saved).unwrap();
    final baseScene = AssemblyPreview.scene(assembled, "box-mold");
    final scene:materia.project.SceneArtifact.SceneArtifactData = {
      extensions: baseScene.extensions,
      lengthUnit: baseScene.lengthUnit,
      metresPerUnit: baseScene.metresPerUnit,
      parts: baseScene.parts,
      assemblyDefinition: baseScene.assemblyDefinition,
      assemblyState: baseScene.assemblyState,
      presentation: materia.machine.tooling.ToolingPresentation.box(p, baseScene, report),
      recipeDocument: baseScene.recipeDocument,
      recipeDiagnostics: baseScene.recipeDiagnostics,
      machining: baseScene.machining,
      mobileBase: baseScene.mobileBase,
      missions: baseScene.missions,
      robotTools: baseScene.robotTools,
      robotSensors: baseScene.robotSensors,
      machineMotion: baseScene.machineMotion,
      controllers: baseScene.controllers,
      signals: baseScene.signals,
      project: baseScene.project,
      printing: baseScene.printing,
      wireCutting: baseScene.wireCutting
    };
    std.fs.Files.write(dir + "/mold.mtrg", SceneArtifact.encode(scene)).unwrap();
    std.fs.Files.writeText(dir + "/procedure.md",
      "# Box mold geometry review\n\nREVIEW ONLY. Physical qualification remains pending.\n\n"
      + "1. Measure stock and generate a fit coupon before manufacture. Follow release-system.md: seal exposed board faces, cure, apply the declared wax/PVA sequence and dry before any insert is fitted.\n"
      + "2. Keep insert bonding faces clean and uncoated. Locate the insert against qualified datums; clamp through clearance-only bed/support holes into its declared source steel thread. Use the planned engagement and end protection, and protect unused holes.\n"
      + "3. Prebond suspended EPS to its bridge/carrier before installation when used. Panel/core/insert installation order from continuous sweeps: "
      + report.assembly.assemblyOrder.join(" -> ")
      + ". Clamp the registered bridge pads to the wall tops when used; apply external closure clamps and qualify the selected core support and adhesive before filling.\n"
      + "4. Check resin/EPS/covering compatibility, cure limits, compaction and mold/bridge loads before pouring. These checks are pending.\n"
      + "5. After cure, release external closures, support bolts and the insert fixing screw. " + (bedCore
      ? "Release the foot-to-bed adhesive, remove the bed, then withdraw/break out the EPS through the bed opening.\n"
      : "Release the foam/carrier bond and support bolts, lift the permanently bonded bridge/carrier as one unit, then withdraw/break out EPS through the fill opening.\n")
      + "6. Geometric demolding order: " + report.demolding.removalOrder.join(" -> ")
      + ". The bed can translate downward, or the released casting can lift upward. Actual lifting points and equipment require handling qualification.\n")
      .unwrap();
    println("Box mold review: " + dir);
  }
}
