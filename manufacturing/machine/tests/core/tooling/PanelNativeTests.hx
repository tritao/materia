import materia.assembly.AssemblyFrames as F;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.cad.modeling.Vector;
import materia.casting.CastingProfileGeometry;
import materia.drawing.dxf.DrawingEntity;
import materia.drawing.dxf.Dxf;
import materia.drawing.dxf.Svg;
import materia.machine.assembly.MachineAssembly;
import materia.machine.tooling.PanelDrawing;
import materia.machine.tooling.PanelKit;
import materia.machine.tooling.SweptRemoval;
import materia.machine.tooling.ToolingPanel;
import materia.tooling.ToolingEnums.MachiningSide;
import materia.tooling.panel.PanelAssemblyPlan;
import materia.tooling.panel.PanelCodec;
import materia.tooling.panel.PanelContours;
import materia.tooling.panel.PanelCoupon;
import materia.tooling.panel.PanelJoints;
import materia.tooling.panel.PanelPlan.PanelOperationKind;

class PanelNativeTests {
  static var count = 0;

  static function check(ok:Bool, label:String):Void {
    count++;
    if (!ok) throw label;
  }

  static function near(a:Float, b:Float, label:String):Void check(Math.abs(a - b) < 1e-4, '$label: $a vs $b');

  static function rejects(fn:() -> Void, expected:String):Void {
    var message = "";
    try fn() catch (e:Exception) message = '$e';
    check(message.contains(expected) && message.length > 0, 'Expected $expected, got $message');
  }

  public static function run():Void {
    final stock = PanelJoints.stock(17.8);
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
    });
    final pairs = [
      keyed,
      PanelJoints.rebate("rebate", stock),
      PanelJoints.pinBolt("pins", stock),
      PanelJoints.pinBolt("diagonal",
        stock, {
          pinDiameter: 8,
          clearance: 0.2,
          secondaryTravel: 2,
          boltHole: 7,
          router: 6,
          ligament: 6,
          layout: {width: 220, height: 160, primary: {x: 40, y: 40}, secondary: {x: 140, y: 80}, bolt: {x: 90, y: 110}}
        })
    ];
    for (pair in pairs) {
      println("Checking exact panel pair: " + pair.joint.id);
      for (p in [pair.fixed, pair.moving]) {
        final component = ToolingPanel.fromPlan(p);
        final solid = component.geometry();
        check(solid.valid() && solid.solidCount() == 1, "connected valid panel solid");
        var expected = 0.0;
        for (op in p.operations) {
          expected += (op.kind
            == OutsideProfile ? 1 : -1) * CastingProfileGeometry.area(PanelContours.operation(op)) * op.depth;
        }
        near(solid.volume(), expected, "CAD uses exact operation areas and depths");
        solid.close();
        final drawing = PanelDrawing.drawing(p);
        var curveCount = 0;
        for (e in drawing.entities()) {
          if (e is Curve(_, _)) {
            curveCount++;
          }
        }
        var expectedCount = 0;
        for (op in p.operations) expectedCount += PanelContours.operation(op).length;
        check(curveCount == expectedCount, "drawing curves match CAD operation records");
        final svg = Svg.write(drawing);
        final dxf = Dxf.write(drawing);
        for (op in p.operations) {
          final layer = (op.kind:String).toUpperCase().split("-").join("_");
          check(svg.contains('id="' + layer + '"') && dxf.contains(layer), "SVG/DXF operation layer");
        }
        if (p.operations.any(o -> o.contour.any(s -> s.kind == "arc"))) {
          check(svg.contains("<path") && dxf.contains("ARC"),
            "exact arcs in both existing writers");
        }
        final recipe = component.componentType();
        if (recipe == null) throw "Missing panel recipe";
        final rebuilt = materia.machine.tooling.ToolingComponents.registry().byId(recipe.id).create(component.values());
        final restored = rebuilt.geometry();
        final source = ToolingPanel.fromPlan(p).geometry();
        final missing = source.subtractAll([restored]);
        final excess = restored.subtractAll([source]);
        near(missing.volume() + excess.volume(), 0, "recipe symmetric difference");
        missing.close();
        excess.close();
        source.close();
        restored.close();
        check(rebuilt.designation == component.designation && rebuilt.materialSpec() == component.materialSpec(),
          "part identity and material survive recipe");
        for (connector in component.connectors()) {
          final actual = rebuilt.connector(connector.name);
          final delta = F.compose(F.inverse(connector.frame), actual.frame);
          check(actual.role == connector.role && Math.abs(delta.x) + Math.abs(delta.y)
            + Math.abs(delta.z) + Math.abs(delta.qx) + Math.abs(delta.qy) + Math.abs(delta.qz) < 1e-8,
            "connector frame and role survive recipe");
        }
      }
      final plan = PanelAssemblyPlan.pair(pair);
      final report = PanelKit.check(plan);
      check(report.removalOrder.indexOf(pair.moving.id) < report.removalOrder.indexOf(pair.fixed.id),
        "geometric blocking order");
      final saved = PanelKit.assembly(plan).encode();
      final restored = MachineAssembly.decode(saved, materia.machine.tooling.ToolingComponents.registry());
      check(restored.components().length == 2, "panel assembly reconstruction");
      final restoredPose = restored.solvedPoses().get(pair.moving.id);
      if (restoredPose == null) throw "Missing restored pose";
      near(restoredPose.z, plan.members[1].pose.z, "assembly placement survives reconstruction");
      final definition = materia.machine.assembly.AssemblyPreview.scene(restored,
        "panel-presentation").assemblyDefinition;
      if (definition == null) throw "Missing panel presentation definition";
      final presentation = PanelKit.presentation(plan, definition);
      final cursor = materia.project.presentation.PresentationEvaluator.reset(presentation).withExplode(1);
      final shown = materia.project.presentation.PresentationEvaluator.evaluate(definition,
        restored.solvedPoses(),
        presentation,
        cursor,
        "");
      check(presentation.explode.length == 2, "Both panels have explode offsets");
      check(restored.encode() == saved, "Presentation evaluation preserves the jointed engineering recipe");
      final first = shown.poses.get(pair.fixed.id);
      final second = shown.poses.get(pair.moving.id);
      if (first == null || second == null) throw "Missing exploded panel poses";
      check(Math.abs(first.x - plan.members[0].pose.x)
        + Math.abs(first.y - plan.members[0].pose.y) + Math.abs(first.z - plan.members[0].pose.z) > 1,
        "Explode displaces the fixed panel for review without deleting its joint");
    }
    final floor = PanelJoints.blank("fixture-floor", 120, 120, stock);
    final seat = PanelJoints.operation("seat",
      Pocket,
      PanelContours.relievedRectangle(50, 50, 40, 40, 3),
      8,
      6, {
        side: MachiningSide.PositiveZ,
        through: false,
        relief: 6
      });
    final baseFixing = PanelJoints.operation("fixing", Drill, PanelContours.circle(50, 50, 3.5),
      stock.measuredThickness,
      7);
    final fixing:materia.tooling.panel.PanelPlan.PanelOperation = {
      id: baseFixing.id,
      kind: baseFixing.kind,
      contour: baseFixing.contour,
      side: baseFixing.side,
      setupId: baseFixing.setupId,
      depth: baseFixing.depth,
      through: baseFixing.through,
      toolDiameter: baseFixing.toolDiameter,
      reliefToolDiameter: baseFixing.reliefToolDiameter,
      accessVia: seat.id
    };
    floor.operations.push(seat);
    floor.operations.push(fixing);
    final floorSolid = ToolingPanel.fromPlan(floor).geometry();
    near(floorSolid.volume(),
      120 * 120 * stock.measuredThickness
      - CastingProfileGeometry.area(seat.contour) * 8 - Math.PI * 3.5 * 3.5 * (stock.measuredThickness - 8),
      "drill through pocket floor removes shared air once");
    floorSolid.close();
    floor.operations[floor.operations.length - 1] = {
      id: fixing.id,
      kind: fixing.kind,
      contour: fixing.contour,
      side: fixing.side,
      setupId: fixing.setupId,
      depth: fixing.depth,
      through: fixing.through,
      toolDiameter: fixing.toolDiameter,
      reliefToolDiameter: fixing.reliefToolDiameter,
      accessVia: "missing"
    };
    rejects(() -> PanelCodec.encode(floor), "Unknown operation access pocket");
    // Include the physical pins; panel-only pairs cannot test pin blocking.
    final panelCache = materia.machine.assembly.PosedParts();
    defer panelCache.close();
    for (zeroClearance in [false, true]) {
      final pair = PanelJoints.pinBolt("physical-pins", stock);
      final localLower = ToolingPanel.fromPlan(pair.fixed).geometry();
      final upper = panelCache.posed(ToolingPanel.fromPlan(pair.moving),
        PanelJoints.movingPose(pair.joint, F.identity()));
      final diameter = zeroClearance ? 6.15 : 6.0;
      final primary = materia.machine.component.PartRecordings.evaluate(b -> b.cylinderZ(diameter / 2, 0,
        2 * stock.measuredThickness, 40, 35));
      final secondary = materia.machine.component.PartRecordings.evaluate(b -> b.cylinderZ(diameter / 2, 0,
        2 * stock.measuredThickness, 140, 35));
      final members:Array<materia.machine.tooling.SweptRemoval.RemovalMember> = [
        {id: pair.fixed.id, part: localLower, direction: Vector(0, 0, -1)},
        {id: pair.moving.id, part: upper, direction: Vector.X()},
        {id: "primary-pin", part: primary, direction: Vector.Z()},
        {id: "secondary-pin", part: secondary, direction: Vector.Z()}
      ];
      final report = SweptRemoval.analyze(members);
      final edges = [for (e in report.blocking) e.movingId + "->" + e.blockerId];
      check(edges.join(",") == pair.moving.id + "->primary-pin," + pair.moving.id + "->secondary-pin",
        "physical pin pair exact blocking edges, including sliding contact");
      members.reverse();
      final permuted = SweptRemoval.analyze(members);
      check(materia.project.CanonicalJson.write(report) == materia.project.CanonicalJson.write(permuted),
        "member permutation preserves complete removal report");
      localLower.close();
      upper.close();
      primary.close();
      secondary.close();
    }
    final a = materia.machine.component.PartRecordings.evaluate(b -> b.block(10, 10, 10));
    final b = materia.machine.component.PartRecordings.evaluate(b -> b.translate(b.block(10, 10, 10), 50, 0, 0));
    final endpoint = a.translated(Vector(100, 0, 0));
    final hit = endpoint.intersect(b);
    near(hit.volume(), 0, "endpoint-only check misses middle obstacle");
    hit.close();
    endpoint.close();
    final report = SweptRemoval.analyze([
      {id: "A", part: a, direction: Vector.X()},
      {id: "B", part: b, direction: Vector.Z()}
    ]);
    check(report.blocking.count(e -> e.movingId == "A" && e.blockerId == "B") == 1,
      "swept volume catches middle obstacle");
    final endB = b.translated(Vector(-report.travelMm, 0, 0));
    final endHit = endB.intersect(a);
    near(endHit.volume(), 0, "both trapped-case endpoints are clear");
    endHit.close();
    endB.close();
    rejects(() -> SweptRemoval.analyze([
      {id: "A", part: a, direction: Vector.X()},
      {id: "B", part: b, direction: Vector.X().scale(-1)}
    ]),
      "A, B");
    a.close();
    b.close();
    final cylinder = materia.machine.component.PartRecordings.evaluate(doc -> doc.cylinder(5, 8));
    final sweep = SweptRemoval.sweep(cylinder, Vector(20, 0, 0));
    near(sweep.volume(), (Math.PI * 25 + 200) * 8, "exact cylinder translation sweep");
    sweep.close();
    cylinder.close();
    final tube = materia.machine.component.PartRecordings.evaluate(doc -> doc.subtract(doc.cylinder(10, 10),
      doc.cylinder(4, 10)));
    final pin = materia.machine.component.PartRecordings.evaluate(doc -> doc.cylinderZ(3, -20, -10));
    final pinSweep = SweptRemoval.sweep(pin, Vector(0, 0, 50));
    final clearance = pinSweep.intersect(tube);
    near(clearance.volume(), 0, "exact sweep preserves an open bore that a bounding box would block");
    clearance.close();
    pinSweep.close();
    pin.close();
    tube.close();
    final baseReversed = PanelAssemblyPlan.pair(keyed);
    final baseFlip = F.turnY(Math.PI);
    final flip:AssemblyFrame = AssemblyFrame(280, baseFlip.y, stock.measuredThickness,
      baseFlip.qx, baseFlip.qy, baseFlip.qz, baseFlip.qw);
    final revM1 = baseReversed.members[1];
    final revMembers = baseReversed.members.copy();
    revMembers[1] = {
      panel: revM1.panel,
      pose: F.compose(revM1.pose, flip),
      withdrawal: revM1.withdrawal
    };
    final reversed:materia.tooling.panel.PanelAssemblyPlan.PanelAssemblyRecord = {
      id: baseReversed.id,
      members: revMembers,
      joints: []
    };
    rejects(() -> PanelKit.check(reversed), "Initial overlap");
    final pinPlan = PanelAssemblyPlan.pair(pairs[2]);
    final driver = materia.machine.component.PartRecordings.evaluate(doc -> doc.cylinderZ(5,
      2 * stock.measuredThickness + 10,
      2 * stock.measuredThickness + 70, 90, 65));
    PanelKit.checkToolAccess(pinPlan, [{id: "bolt-driver", clearance: driver}]);
    driver.close();
    final blocked = materia.machine.component.PartRecordings.evaluate(doc -> doc.translate(doc.block(20, 20, 10), 60,
      30,
      stock.measuredThickness + 2));
    rejects(() -> PanelKit.checkToolAccess(pinPlan, [{id: "blocked-driver", clearance: blocked}]),
      "Blocked tool access");
    blocked.close();
    final pocket = PanelJoints.blank("two-sided", 100, 100, stock);
    pocket.operations.push(PanelJoints.operation("pocket",
      Pocket,
      PanelContours.circle(30, 30, 10),
      4,
      6, {
        side: MachiningSide.PositiveZ,
        through: false
      }));
    final shape = ToolingPanel.fromPlan(pocket).geometry();
    near(shape.volume(), 100 * 100 * 17.8 - Math.PI * 100 * 4, "explicit blind pocket depth");
    shape.close();
    final po1 = pocket.operations[1];
    pocket.operations[1] = {
      id: po1.id,
      kind: po1.kind,
      contour: po1.contour,
      side: MachiningSide.NegativeZ,
      setupId: "back",
      depth: po1.depth,
      through: po1.through,
      toolDiameter: po1.toolDiameter,
      reliefToolDiameter: po1.reliefToolDiameter,
      accessVia: po1.accessVia
    };
    final back = ToolingPanel.fromPlan(pocket).geometry();
    final probe = materia.machine.component.PartRecordings.evaluate(doc -> doc.cylinderZ(3, 0.1, 3.9, 30, 30));
    final bottom = back.intersect(probe);
    near(bottom.volume(), 0, "negative-side pocket opens on the bottom face");
    bottom.close();
    probe.close();
    back.close();
    final coupon = PanelCoupon.make(stock, [0.1, 0.2, 0.3, 0.4]);
    for (p in [coupon.receiver, coupon.plug]) {
      final couponShape = ToolingPanel.fromPlan(p).geometry();
      check(couponShape.valid(), "coupon CAD");
      couponShape.close();
      check(Dxf.write(PanelDrawing.drawing(p)).contains("ARC"), "coupon DXF retains relief arcs");
    }
    println('PanelNativeTests: $count assertions passed');
  }
}
