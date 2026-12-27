import cadkit.drawing.Drawing2D;
import cadkit.drawing.DrawingEntity;
import cadkit.drawing.Dxf;
import cadkit.drawing.Svg;
import cadkit.sheetmetal.Segment;
import machinekit.assembly.AssemblyPreview;
import machinekit.assembly.MachineAssembly;
import machinekit.tooling.BoxMoldCad;
import machinekit.tooling.PanelDrawing;
import machinekit.tooling.ToolingBlock;
import machinekit.tooling.ToolingPanel;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.project.SceneArtifact;
import materia.tooling.casting.CastingMoldPlanner;
import materia.tooling.casting.CoreSupport.CoreSupportKind;
import materia.tooling.panel.PanelCodec;
import spatialkit.Vec2;

class BoxMoldPreview {
  static function meshes(a:MachineAssembly, dir:String, prefix:String):Void {
    var poses = a.solvedPoses();
    var rows:Array<{id:String, pose:Null<AssemblyFrame>, color:Array<Float>}> = [];
    for (row in a.components()) {
      var mesh = AssemblyPreview.part(row.id, row.id, row.component.geometry(), row.component.materialId);
      var stem = prefix + "-" + row.id;
      std.fs.Files.write(dir + "/" + stem + ".vertices", mesh.vertices).unwrap();
      std.fs.Files.write(dir + "/" + stem + ".indices", mesh.indices).unwrap();
      rows.push({id: stem, pose: poses.get(row.id), color: [mesh.red, mesh.green, mesh.blue]});
    }
    std.fs.Files.writeText(dir + "/" + prefix + "-meshes.json", materia.project.CanonicalJson.write(rows)).unwrap();
  }

  public static function main():Void {
    var thickness = 18.0, turn = false, bedCore = false;
    for (arg in std.process.Environment.arguments()) {
      if (arg.startsWith("--thickness=")) {
        thickness =
          Float.parse(arg.removePrefix("--thickness=").trim()).unwrapOr(Float.NaN);
      }
      if (arg == "--quarter-turn") turn = true;
      if (arg == "--bed-core") bedCore = true;
    }
    var p = CastingMoldPlanner.planSinglePocket(SinglePocketSetup.document(thickness,
      turn, bedCore)),
      report = BoxMoldCad.review(p),
      cwd = std.fs.Files.workingDirectory().toString();
    var dir = std.fs.Files.metadata(cwd + "/manufacturing/machinekit").isOk()
      ? cwd + "/manufacturing/machinekit/examples/box-mold/build/review" : cwd + "/build/review";
    if (bedCore) dir += "-bed";
    std.fs.Files.createDirectory(dir).unwrap();
    std.fs.Files.writeText(dir + "/review.json",
      std.json.Json.print(cadkit.parametric.DocumentCodec.toJsonValue({
        phase: 3,
        fingerprint: CastingMoldPlanner.fingerprint(p),
        geometry: report,
        qualification: "REVIEW ONLY: physical restraint, datum accuracy, anchorage, compaction, loads and handling pending",
        graphScope: "Assembly includes cores/inserts. Demolding begins after screw/clamp release and adhesive release; core support, EPS withdrawal/breakout and cured casting all participate. Straight translation sweeps only."
      }),
      "\t") + "\n").unwrap();
    for (m in p.panels.members.concat(p.supportPanels)) {
      var panel = m.panel, base = PanelDrawing.drawing(panel), entities = base.entities().copy();
      entities.push(Label(Text, new Vec2(0, -22), 3, "REVIEW ONLY: physical qualification pending"));
      var drawing = new Drawing2D(entities);
      std.fs.Files.writeText(dir + "/" + panel.id + ".svg", Svg.write(drawing)).unwrap();
      std.fs.Files.writeText(dir + "/" + panel.id + ".dxf", Dxf.write(drawing)).unwrap();
      std.fs.Files.writeText(dir + "/" + panel.id + ".panel.json", PanelCodec.encode(panel)).unwrap();
      var part = ToolingPanel.fromPlan(panel, "coated particleboard").geometry();
      part.shape.exportStep(dir + "/" + panel.id + ".step");
      part.close();
    }
    for (c in p.cores) {
      var b = c.layers[0].block, component = ToolingBlock.fromBox(b, "EPS tooling");
      var part = component.geometry();
      part.shape.exportStep(dir + "/" + c.id + ".step");
      part.close();
      var record = materia.tooling.casting.MoldCores.singlePocketRecord(c, p.document.recipe);
      var recordObj = materia.casting.CastingRecordCodec.asObject(record);
      var entries = recordObj == null ? [] : [for (entry in recordObj) entry];
      entries.sort((left, right) -> std.Comparison.compare(left.name, right.name));
      var cutting = std.json.JsonValue.Object(std.json.JsonObject.of(entries));
      std.fs.Files.writeText(dir + "/" + c.id + ".cutting.json",
        std.json.Json.print(cutting, "\t") + "\n").unwrap();
      var lines = [
        Curve(Outline, Segment.line(new Vec2(0, 0), new Vec2(b.width, 0))),
        Curve(Outline, Segment.line(new Vec2(b.width, 0), new Vec2(b.width, b.height))),
        Curve(Outline, Segment.line(new Vec2(b.width, b.height), new Vec2(0, b.height))),
        Curve(Outline, Segment.line(new Vec2(0, b.height), new Vec2(0, 0))),
        Label(Text,
          new Vec2(0, b.height + 8),
          3,
          c.id + " finished EPS profile; wire +Y, span " + b.depth + " mm; no kerf allowance"),
        Label(Text,
          new Vec2(0, -8),
          3,
          "REVIEW ONLY; support " + c.support.kind + "; adhesive and thermal process pending")
      ];
      var foot = c.support.foot;
      if (foot != null) {
        var fb = foot.cutting.block, fp = ToolingBlock.fromBox(fb, "EPS tooling").geometry();
        fp.shape.exportStep(dir + "/" + c.id + "-foot.step");
        fp.close();
        std.fs.Files.writeText(dir + "/" + c.id + "-foot.cutting.json",
          std.json.Json.print(cadkit.parametric.DocumentCodec.toJsonValue(foot), "\t") + "\n").unwrap();
        var fd = new Drawing2D([
          Curve(Outline, Segment.line(new Vec2(0, 0), new Vec2(fb.width, 0))),
          Curve(Outline, Segment.line(new Vec2(fb.width, 0), new Vec2(fb.width, fb.height))),
          Curve(Outline, Segment.line(new Vec2(fb.width, fb.height), new Vec2(0, fb.height))),
          Curve(Outline, Segment.line(new Vec2(0, fb.height), new Vec2(0, 0))),
          Label(Text,
            new Vec2(0, fb.height + 8),
            3,
            c.id + " locating foot; wire +Y; span " + fb.depth + " mm; no kerf allowance"),
          Label(Text,
            new Vec2(0, -8),
            3,
            "Glue lines above/below foot: " + c.support.adhesiveThickness + " mm each; qualification pending")
        ]);
        std.fs.Files.writeText(dir + "/" + c.id + "-foot.svg", Svg.write(fd)).unwrap();
        std.fs.Files.writeText(dir + "/" + c.id + "-foot.dxf", Dxf.write(fd)).unwrap();
      }
      var drawing = new Drawing2D(lines);
      std.fs.Files.writeText(dir + "/" + c.id + ".svg", Svg.write(drawing)).unwrap();
      std.fs.Files.writeText(dir + "/" + c.id + ".dxf", Dxf.write(drawing)).unwrap();
    }
    var casting = BoxMoldCad.reconstructed(p);
    casting.shape.exportStep(dir + "/reconstructed-casting.step");
    casting.close();
    machinekit.tooling.ToolingReleaseExport.write(p, machinekit.tooling.FormerShopExport.build(p), dir);
    var assembled = BoxMoldCad.assembly(p), saved = assembled.encode();
    MachineAssembly.decode(saved, machinekit.tooling.ToolingComponents.registry()).validate();
    meshes(assembled, dir, "assembled");
    std.fs.Files.writeText(dir + "/mold.assembly.json", saved).unwrap();
    var baseScene = AssemblyPreview.scene(assembled, "box-mold");
    var scene:materia.project.SceneArtifact.SceneArtifactData = {
      sheets: baseScene.sheets,
      lengthUnit: baseScene.lengthUnit,
      metresPerUnit: baseScene.metresPerUnit,
      parts: baseScene.parts,
      assemblyDefinition: baseScene.assemblyDefinition,
      assemblyState: baseScene.assemblyState,
      presentation: machinekit.tooling.ToolingPresentation.box(p, baseScene, report),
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
