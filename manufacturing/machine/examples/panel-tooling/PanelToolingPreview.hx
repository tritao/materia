import materia.assembly.AssemblyDefinition.AssemblyVector;
import materia.assembly.AssemblyFrames as F;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.casting.CastingProfileGeometry;
import materia.drawing.dxf.Drawing2D;
import materia.drawing.dxf.DrawingEntity;
import materia.drawing.dxf.Dxf;
import materia.drawing.dxf.Svg;
import materia.machine.assembly.AssemblyPreview;
import materia.machine.assembly.MachineAssembly;
import materia.machine.component.ComponentValues;
import materia.machine.component.MachineComponent;
import materia.machine.component.PartRecordings;
import materia.machine.standard.FlatWasher;
import materia.machine.standard.HexNut;
import materia.machine.standard.SocketHeadCapScrew;
import materia.machine.tooling.PanelDrawing;
import materia.machine.tooling.PanelKit;
import materia.machine.tooling.SweptRemoval.RemovalReport;
import materia.machine.tooling.ToolingPanel;
import materia.machine.tooling.ToolingPin;
import materia.project.SceneArtifact;
import materia.spatial.Vec2;
import materia.tooling.panel.PanelAssemblyPlan;
import materia.tooling.panel.PanelCodec;
import materia.tooling.panel.PanelCoupon;
import materia.tooling.panel.PanelJoints;
import materia.tooling.panel.PanelJoints.PanelClosure;
import materia.tooling.panel.PanelJoints.PanelJointPair;
import materia.tooling.panel.PanelPlan;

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
      final entities = drawing.entities().copy();
      for (i in 0...clearances.length) {
        final op = p.operations.filter(o -> o.id == 'fit-$i')[0];
        final bounds = CastingProfileGeometry.bounds(op.contour);
        entities.push(Label(Text,
          Vec2(bounds.x + bounds.width / 2 - 12, bounds.y - 8),
          2.8,
          "C=" + clearances[i] + " mm"));
      }
      drawing = Drawing2D(entities);
    }
    std.fs.Files.writeText(dir + "/" + p.id + ".svg", Svg.write(drawing)).unwrap();
    std.fs.Files.writeText(dir + "/" + p.id + ".dxf", Dxf.write(drawing)).unwrap();
    std.fs.Files.writeText(dir + "/" + p.id + ".panel.json", PanelCodec.encode(p)).unwrap();
    final shape = ToolingPanel.fromPlan(p).geometry();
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
    final t = pair.fixed.stock.measuredThickness;
    final washer = FlatWasher.metric("M6");
    final nut = HexNut.metric("M6");
    final boltLength = 5 * Math.ceil((2 * t + 2 * washer.thickness + nut.height + 1) / 5);
    for (x in [40.0, 140.0]) {
      hardware(a,
        pair.fixed.id,
        x == 40 ? "primary-pin" : "secondary-pin",
        ToolingPin(ComponentValues().setNumber("diameter", 6).setNumber("length", 2 * t + 4)),
        F.translation(x, 35, -2),
        base);
    }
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
    for (arg in std.process.Environment.arguments()) {
      if (arg.startsWith("--thickness=")) {
        t =
          Float.parse(arg.substr(12).trim()).unwrapOr(Float.NaN);
      }
    }
    final stock = PanelJoints.stock(t);
    final cwd = std.fs.Files.workingDirectory().toString();
    final dir = std.fs.Files.metadata(cwd + "/manufacturing/machine").isOk()
      ? cwd + "/manufacturing/machine/examples/panel-tooling/build/review" : cwd + "/build/review";
    std.fs.Files.createDirectory(dir).unwrap();
    final keyed = PanelJoints.tabSlot({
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
    final pairs = [keyed, PanelJoints.rebate("rebate", stock), PanelJoints.pinBolt("pins", stock)];
    final assembled = MachineAssembly();
    final reports:Array<PanelPairReport> = [];
    assembled.group("Panel tooling");
    final offsets = Map<String, AssemblyVector>();
    for (i in 0...pairs.length) {
      final pair = pairs[i];
      final base = F.translation(i * 450, 0, 0);
      final plan = PanelAssemblyPlan.pair(pair, base);
      final report = PanelKit.check(plan);
      final kit = PanelKit.assembly(plan);
      final local = AssemblyPreview.scene(kit, pair.joint.id);
      final localDefinition = local.assemblyDefinition;
      if (localDefinition == null) throw "Panel kit preview lost its assembly definition";
      final record = PanelKit.presentation(plan, localDefinition);
      final cursor = materia.project.presentation.PresentationEvaluator.reset(record).withExplode(1);
      final poses = kit.solvedPoses();
      final frame = materia.project.presentation.PresentationEvaluator.evaluate(localDefinition,
        poses,
        record,
        cursor,
        "");
      for (offset in record.explode) {
        final id = offset.select.occurrence;
        final a = poses.get(id);
        final b = frame.poses.get(id);
        if (a == null || b == null) throw "Missing panel display pose";
        offsets.set(pair.joint.id + "/" + id, AssemblyVector(b.x - a.x, b.y - a.y, b.z - a.z));
      }
      if (pair.joint.id == "pins") {
        addPinHardware(kit, pair, base);
        final worldDriver = PartRecordings.evaluate(b -> b.placeFrame(b.cylinderZ(5, 2 * t + 10, 2 * t + 70, 90, 65),
          base));
        final worldWrench = PartRecordings.evaluate(b -> b.placeFrame(b.cylinderZ(8, -80, -10, 90, 65), base));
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
    final coupon = PanelCoupon.make(stock, [0.1, 0.2, 0.3, 0.4]);
    writePanel(dir, coupon.receiver, coupon.clearances);
    writePanel(dir, coupon.plug);
    var scene = AssemblyPreview.scene(assembled, "panel-joinery");
    final sceneDefinition = scene.assemblyDefinition;
    if (sceneDefinition == null) throw "Panel joinery preview lost its assembly definition";
    scene = {
      extensions: scene.extensions,
      lengthUnit: scene.lengthUnit,
      metresPerUnit: scene.metresPerUnit,
      parts: scene.parts,
      assemblyDefinition: scene.assemblyDefinition,
      assemblyState: scene.assemblyState,
      presentation: materia.machine.tooling.ToolingExplode.presentation(sceneDefinition,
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
    final saved = assembled.encode();
    MachineAssembly.decode(saved, materia.machine.tooling.ToolingComponents.registry()).validate();
    std.fs.Files.writeText(dir + "/panel-joinery.assembly.json", saved).unwrap();
    std.fs.Files.writeText(dir + "/review.json",
      std.json.Json.print(materia.cad.parametric.DocumentCodec.toJsonValue({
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
