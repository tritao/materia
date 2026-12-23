import cadkit.drawing.Drawing2D;
import cadkit.drawing.DrawingEntity;
import cadkit.drawing.Dxf;
import cadkit.drawing.Svg;
import cadkit.modeling.Part;
import machinekit.assembly.AssemblyPreview;
import machinekit.assembly.MachineAssembly;
import machinekit.assembly.PosedParts;
import machinekit.component.ComponentValues;
import machinekit.component.MachineComponent;
import machinekit.standard.FlatWasher;
import machinekit.standard.HexNut;
import machinekit.standard.SocketHeadCapScrew;
import machinekit.tooling.PanelDrawing;
import machinekit.tooling.PanelKit;
import machinekit.tooling.SweptRemoval.RemovalReport;
import machinekit.tooling.ToolingPanel;
import machinekit.tooling.ToolingPin;
import materia.assembly.AssemblyDefinition.AssemblyVector;
import materia.assembly.AssemblyFrames as F;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.casting.CastingProfileGeometry;
import materia.project.SceneArtifact;
import materia.tooling.panel.PanelAssemblyPlan;
import materia.tooling.panel.PanelCodec;
import materia.tooling.panel.PanelCoupon;
import materia.tooling.panel.PanelJoints;
import materia.tooling.panel.PanelJoints.PanelClosure;
import materia.tooling.panel.PanelJoints.PanelJointPair;
import materia.tooling.panel.PanelPlan;
import spatialkit.Vec2;

/** One joint of `review.json`: its blocking report and the panels it was made from. */
private typedef PanelPairReport = {
  id:String,
  report:RemovalReport,
  closure:PanelClosure,
  panelFingerprints:Array<{id:String, sha256:String}>,
  note:String
}

/** Generic joinery demonstrator: no mill or casting-specific dependencies. */
class PanelToolingPreview {
  static function writePanel(dir:String, p:PanelPlan, ?clearances:Array<Float>):Void {
    var drawing = PanelDrawing.drawing(p);
    if (clearances != null) {
      var entities = drawing.entities();
      for (i in 0...clearances.length) {
        var op = p.operations.filter(o -> o.id == 'fit-$i')[0], bounds = CastingProfileGeometry.bounds(op.contour);
        entities.push(Label(Text,
          new Vec2(bounds.x + bounds.width / 2 - 12, bounds.y - 8),
          2.8,
          "C=" + clearances[i] + " mm"));
      }
      drawing = new Drawing2D(entities);
    }
    std.fs.Files.writeText(dir + "/" + p.id + ".svg", Svg.write(drawing)).unwrap();
    std.fs.Files.writeText(dir + "/" + p.id + ".dxf", Dxf.write(drawing)).unwrap();
    std.fs.Files.writeText(dir + "/" + p.id + ".panel.json", PanelCodec.encode(p)).unwrap();
    var shape = ToolingPanel.fromPlan(p).geometry();
    defer shape.close();
    shape.shape.exportStep(dir + "/" + p.id + ".step");
  }
  static function hardware(a:MachineAssembly,
      root:String,
      id:String,
      part:MachineComponent,
      local:AssemblyFrame,
      base:AssemblyFrame):Void {
    a.addComponent(id, part, F.compose(base, local));
    a.addMemberConnector(root, id + "-seat", local);
    a.addMemberConnector(id, "tooling-seat", F.identity());
    a.addMate(id + "-fixed", "fixed", root, id + "-seat", id, "tooling-seat");
  }
  static function addPinHardware(a:MachineAssembly, pair:PanelJointPair, base:AssemblyFrame):Void {
    var t = pair.fixed.stock.measuredThickness, washer = FlatWasher.metric("M6"), nut = HexNut.metric("M6");
    var boltLength = 5 * Math.ceil((2 * t + 2 * washer.thickness + nut.height + 1) / 5);
    for (x in [40.0, 140.0]) hardware(a,
      pair.fixed.id,
      x == 40 ? "primary-pin" : "secondary-pin",
      new ToolingPin(new ComponentValues().setNumber("diameter", 6).setNumber("length", 2 * t + 4)),
      F.translation(x, 35, -2),
      base);
    hardware(a,
      pair.fixed.id,
      "bolt",
      SocketHeadCapScrew.metric("M6", boltLength),
      F.translation(90, 65, 2 * t + washer.thickness),
      base);
    hardware(a, pair.fixed.id, "top-washer", washer, F.translation(90, 65, 2 * t), base);
    hardware(a,
      pair.fixed.id, "bottom-washer", FlatWasher.metric("M6"), F.translation(90, 65, -washer.thickness), base);
    hardware(a, pair.fixed.id, "nut", nut, F.translation(90, 65, -washer.thickness - nut.height), base);
  }
  public static function main():Void {
    var t = 18.0;
    for (arg in std.process.Environment.arguments()) if (arg.startsWith("--thickness=")) t =
      Float.parse(arg.substr(12).trim()).unwrapOr(Float.NaN);
    var stock = PanelJoints.stock(t), cwd = std.fs.Files.workingDirectory().toString();
    var dir = std.fs.Files.metadata(cwd + "/manufacturing/machinekit").isOk()
      ? cwd + "/manufacturing/machinekit/examples/panel-tooling/build/review" : cwd + "/build/review";
    std.fs.Files.createDirectory(dir).unwrap();
    var keyed = PanelJoints.tabSlot({
      id: "keyed",
      fixedStock: stock,
      movingStock: stock,
      fixedWidth: 320,
      fixedHeight: 220,
      movingWidth: 280,
      bodyHeight: 100,
      offsetX: 20,
      slotY: 150,
      tabs: [{center: 55.0, width: 30.0}, {center: 210.0, width: 44.0}],
      clearance: 0.2,
      routerDiameter: 6,
      minimumLigament: 6
    },
      true);
    var pairs = [keyed, PanelJoints.rebate("rebate", stock), PanelJoints.pinBolt("pins", stock)];
    var assembled = new MachineAssembly();
    var reports:Array<PanelPairReport> = [];
    assembled.group("Panel tooling");
    var offsets = new Map<String, materia.assembly.AssemblyDefinition.AssemblyVector>();
    for (i in 0...pairs.length) {
      var pair = pairs[i],
        base = F.translation(i * 450, 0, 0),
        plan = PanelAssemblyPlan.pair(pair, base),
        report = PanelKit.check(plan);
      var kit = PanelKit.assembly(plan);
      var local = AssemblyPreview.scene(kit, pair.joint.id);
      var localDefinition = local.assemblyDefinition;
      if (localDefinition == null) throw "Panel kit preview lost its assembly definition";
      var record = PanelKit.presentation(plan, localDefinition);
      var cursor = materia.presentation.PresentationEvaluator.reset(record).withExplode(1);
      var poses = kit.solvedPoses();
      var frame = materia.presentation.PresentationEvaluator.evaluate(localDefinition,
        poses,
        record,
        cursor,
        "");
      for (offset in record.explode) {
        var id = offset.select.occurrence, a = poses.get(id), b = frame.poses.get(id);
        if (a == null || b == null) throw "Missing panel display pose";
        offsets.set(pair.joint.id + "/" + id, new AssemblyVector(b.x - a.x, b.y - a.y, b.z - a.z));
      }
      if (pair.joint.id == "pins") {
        addPinHardware(kit, pair, base);
        var driver = Part.cylinderSpan(5, 2 * t + 10, 2 * t + 70, 90, 65),
          wrench = Part.cylinderSpan(8,
            -80,
            -10,
            90,
            65);
        var worldDriver = PosedParts.moved(driver, base), worldWrench = PosedParts.moved(wrench, base);
        driver.close();
        wrench.close();
        defer {
          worldDriver.close();
          worldWrench.close();
        }
        PanelKit.checkToolAccess(plan,
          [{id: "bolt-driver", clearance: worldDriver}, {id: "nut-wrench", clearance: worldWrench}]);
      }
      assembled.include(pair.joint.id, kit);
      writePanel(dir, pair.fixed);
      writePanel(dir, pair.moving);
      reports.push({
        id: pair.joint.id,
        report: report,
        closure: pair.joint.closure,
        panelFingerprints: [
          {id: pair.fixed.id, sha256: PanelCodec.fingerprint(pair.fixed)},
          {id: pair.moving.id, sha256: PanelCodec.fingerprint(pair.moving)}
        ],
        note: "Blocking report covers panels after loose closure hardware is removed; threads are semantic."
      });
    }
    var coupon = PanelCoupon.make(stock, [0.1, 0.2, 0.3, 0.4]);
    writePanel(dir, coupon.receiver, coupon.clearances);
    writePanel(dir, coupon.plug);
    var scene = AssemblyPreview.scene(assembled, "panel-joinery");
    var sceneDefinition = scene.assemblyDefinition;
    if (sceneDefinition == null) throw "Panel joinery preview lost its assembly definition";
    scene = {
      sheets: scene.sheets,
      lengthUnit: scene.lengthUnit,
      metresPerUnit: scene.metresPerUnit,
      parts: scene.parts,
      assemblyDefinition: scene.assemblyDefinition,
      assemblyState: scene.assemblyState,
      presentation: machinekit.tooling.ToolingExplode.presentation(sceneDefinition,
        "panel-tooling",
        offsets),
      recipeDocument: scene.recipeDocument,
      recipeDiagnostics: scene.recipeDiagnostics,
      machining: scene.machining,
      mobileBase: scene.mobileBase,
      missions: scene.missions,
      robotTools: scene.robotTools,
      robotSensors: scene.robotSensors,
      machineMotion: scene.machineMotion,
      controllers: scene.controllers,
      signals: scene.signals,
      project: scene.project,
      printing: scene.printing,
      wireCutting: scene.wireCutting
    };
    std.fs.Files.write(dir + "/panel-joinery.mtrg", SceneArtifact.encode(scene)).unwrap();
    var saved = assembled.encode();
    MachineAssembly.decode(saved).validate();
    std.fs.Files.writeText(dir + "/panel-joinery.assembly.json", saved).unwrap();
    std.fs.Files.writeText(dir + "/review.json",
      std.json.Json.print(cadkit.parametric.DocumentCodec.toJsonValue({
        phase: 2,
        stock: stock,
        panels: reports,
        couponClearances: coupon.clearances,
        qualification: "Geometry review and calibration specimens; physical fit, material and load qualification pending."
      }),
      "\t") + "\n").unwrap();
    println("Panel tooling review: " + dir);
  }
}
