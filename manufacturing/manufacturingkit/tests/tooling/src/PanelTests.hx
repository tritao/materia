import materia.assembly.AssemblyFrames as F;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.casting.CastingProfile.CastingSegment;
import materia.casting.CastingProfileGeometry;
import materia.tooling.ToolingEnums.ContactFace;
import materia.tooling.ToolingEnums.MachiningSide;
import materia.tooling.panel.PanelAssemblyPlan;
import materia.tooling.panel.PanelAssemblyPlan.PanelPlacement;
import materia.tooling.panel.PanelCodec;
import materia.tooling.panel.PanelContours;
import materia.tooling.panel.PanelCoupon;
import materia.tooling.panel.PanelJoints;
import materia.tooling.panel.PanelJoints.PanelMatingFit;
import materia.tooling.panel.PanelPlan;
import materia.tooling.panel.PanelPlan.PanelOperation;
import materia.tooling.panel.PanelPlan.PanelOperationKind;

class PanelTests {
  static var count = 0;

  static function withFrameX(frame:AssemblyFrame, x:Float):AssemblyFrame return AssemblyFrame(x, frame.y, frame.z,
    frame.qx, frame.qy, frame.qz, frame.qw);

  static function withPlacement(p:PanelPlacement,
      ?pose:AssemblyFrame,
      ?withdrawal:{x:Float, y:Float, z:Float}):PanelPlacement return {
        panel: p.panel,
        pose: pose ?? p.pose,
        withdrawal: withdrawal ?? p.withdrawal
      };

  static function withOperation(op:PanelOperation,
      ?kind:PanelOperationKind,
      ?side:MachiningSide,
      ?setupId:String,
      ?toolDiameter:Float):PanelOperation return {
        id: op.id,
        kind: kind ?? op.kind,
        contour: op.contour,
        side: side ?? op.side,
        setupId: setupId ?? op.setupId,
        depth: op.depth,
        through: op.through,
        toolDiameter: toolDiameter ?? op.toolDiameter,
        reliefToolDiameter: op.reliefToolDiameter,
        accessVia: op.accessVia
      };

  static function withContactFace(panel:PanelPlan, contactFace:ContactFace):PanelPlan return {
    id: panel.id,
    revision: panel.revision,
    stock: panel.stock,
    operations: panel.operations,
    minimumLigament: panel.minimumLigament,
    contactFace: contactFace,
    contactOpenings: panel.contactOpenings,
    labelSide: panel.labelSide,
    labelX: panel.labelX,
    labelY: panel.labelY
  };

  static function withSegmentSweep(segment:CastingSegment, sweep:Float):CastingSegment return {
    kind: segment.kind,
    start: segment.start,
    end: segment.end,
    center: segment.center,
    sweep: sweep
  };

  static function withFitTabWidth(fit:PanelMatingFit, tabWidth:Float):PanelMatingFit return {
    fixedOperationId: fit.fixedOperationId,
    slotWidth: fit.slotWidth,
    slotThickness: fit.slotThickness,
    tabWidth: tabWidth,
    tabThickness: fit.tabThickness,
    tabCenter: fit.tabCenter,
    tabSectionY: fit.tabSectionY,
    reliefDiameter: fit.reliefDiameter
  };

  static function check(ok:Bool, label:String):Void {
    count++;
    if (!ok) throw label;
  }

  static function rejects(fn:() -> Void, expected:String):Void {
    var message = "";
    try {
      fn();
    } catch (e:Exception) {
      message = '$e';
    }
    check(message != "" && message.contains(expected), 'Expected $expected, got $message');
  }

  public static function run():Void {
    final uprightSlot = PanelContours.obround(12, 20, 3.2, 5.2);
    CastingProfileGeometry.validate(uprightSlot);
    final uprightBounds = CastingProfileGeometry.bounds(uprightSlot);
    check(Math.abs(uprightBounds.width - 3.2) + Math.abs(uprightBounds.height - 5.2) < 1e-7,
      "vertical locator slot retains exact extents");
    check(Math.abs(CastingProfileGeometry.area(uprightSlot) - (3.2 * 2 + Math.PI * 1.6 * 1.6)) < 1e-7,
      "vertical locator slot retains exact line/arc area");
    for (t in [17.6, 18.0, 18.3]) {
      final stock = PanelJoints.stock(t);
      final pair = PanelJoints.tabSlot({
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
      PanelAssemblyPlan.validate(PanelAssemblyPlan.pair(pair));
      for (p in [pair.fixed, pair.moving]) {
        check(PanelCodec.encode(PanelCodec.decode(PanelCodec.encode(p))) == PanelCodec.encode(p),
          "exact panel codec roundtrip");
        check(PanelContours.outside(p).length > 0, "exact outside operation");
      }
      final slot = pair.fixed.operations.filter(o -> o.id == "slot-0")[0];
      final bounds = CastingProfileGeometry.bounds(PanelContours.operation(slot));
      check(Math.abs(bounds.height - (t + 0.2 + 6)) < 1e-6, "measured stock controls slot and corner overcut");
      check(pair.moving.operations[0].contour.count(s -> s.kind == "arc") == 4,
        "root relief arcs in exact outside contour");
    }
    final stock = PanelJoints.stock(17.8);
    for (pair in [PanelJoints.rebate("rebate", stock), PanelJoints.pinBolt("pins", stock)]) {
      PanelAssemblyPlan.validate(PanelAssemblyPlan.pair(pair));
      check(PanelCodec.decode(PanelCodec.encode(pair.fixed)).id == pair.fixed.id, "joint panel recipes");
    }
    final coupon = PanelCoupon.make(stock, [0.1, 0.2, 0.3, 0.4]);
    check(coupon.receiver.operations.length == 5, "one outside and four coupon slot operations");
    rejects(() -> PanelCoupon.make(stock, [0.1, 0.1]), "Invalid or duplicate coupon clearance");
    final bad = PanelJoints.blank("bad", 100, 100, stock);
    bad.operations[0] = withOperation(bad.operations[0],
      cast("inferred", PanelOperationKind));
    rejects(() -> PanelCodec.copy(bad), "Unsupported panel operation kind");
    final circle = PanelContours.circle(20, 20, 10);
    CastingProfileGeometry.validate(circle);
    check(Math.abs(CastingProfileGeometry.area(circle) - Math.PI * 100) < 1e-7, "exact arc area");
    check(CastingProfileGeometry.inside(circle, 20, 20) && !CastingProfileGeometry.inside(circle, 40, 20),
      "exact circle containment");
    final relief = PanelContours.relievedRectangle(50, 50, 30, 20, 3);
    CastingProfileGeometry.validate(relief);
    check(Math.abs(CastingProfileGeometry.area(relief) - (600 + 3 * Math.PI * 9)) < 1e-6,
      "single relieved contour equals rectangle and exterior corner sectors");
    final mismatch = PanelJoints.pinBolt("wrong", stock);
    final plan = PanelAssemblyPlan.pair(mismatch);
    plan.members[1] = withPlacement(plan.members[1], withFrameX(plan.members[1].pose, plan.members[1].pose.x + 1));
    rejects(() -> PanelAssemblyPlan.validate(plan), "Misaligned or reversed joint");
    final valid = PanelAssemblyPlan.pair(mismatch);
    final independent = PanelAssemblyPlan.pair(mismatch);
    final w = independent.members[1].withdrawal;
    independent.members[1] = withPlacement(independent.members[1], null, {x: w.x, y: w.y, z: -1});
    check(independent.members[0].withdrawal.z == 1, "members own independent removal directions");
    rejects(() -> PanelAssemblyPlan.removalOrder(valid,
      [
        {movingId: mismatch.fixed.id, blockerId: mismatch.moving.id},
        {movingId: mismatch.moving.id, blockerId: mismatch.fixed.id}
      ]),
      "Cyclic panel blocking graph");
    final reversed = PanelAssemblyPlan.pair(mismatch);
    reversed.members[1] = withPlacement(reversed.members[1], F.compose(reversed.members[1].pose, F.turnY(Math.PI)));
    rejects(() -> PanelAssemblyPlan.validate(reversed), "Misaligned or reversed joint");
    final wrongSide = PanelJoints.blank("wrong-side", 100, 100, stock);
    wrongSide.operations[0] = withOperation(wrongSide.operations[0], null,
      cast("sideways", MachiningSide));
    rejects(() -> PanelCodec.encode(wrongSide), "Invalid machining side");
    final skin = withContactFace(PanelJoints.blank("contact", 100, 100, stock), ContactFace.PositiveZ);
    rejects(() -> PanelCodec.encode(skin), "Label zone on contact face");
    final wrongTool = PanelCodec.copy(coupon.receiver);
    for (i in 0...wrongTool.operations.length) {
      if (wrongTool.operations[i].kind == InsideProfile) {
        wrongTool.operations[i] = withOperation(wrongTool.operations[i], null, null, null, 8);
        break;
      }
    }
    rejects(() -> PanelCodec.encode(wrongTool), "Relief cutter must match operation tool");
    final arc = PanelCodec.copy(coupon.plug);
    for (i in 0...arc.operations[0].contour.length) {
      if (arc.operations[0].contour[i].kind == "arc") {
        // Keep all endpoints and neighboring segments valid; break only the arc.
        final broken = arc.operations[0].contour[i];
        arc.operations[0].contour[i] = withSegmentSweep(broken, broken.sweep + 0.1);
        break;
      }
    }
    rejects(() -> PanelCodec.encode(arc), "Invalid profile arc");
    final pocket = PanelJoints.blank("pocket", 100, 100, stock);
    pocket.operations.push(PanelJoints.operation("pocket",
      Pocket,
      PanelContours.circle(30, 30, 10),
      4,
      6, {
        side: MachiningSide.NegativeZ,
        through: false
      }));
    check(PanelCodec.decode(PanelCodec.encode(pocket)).operations.length == 2, "explicit back-side pocket and setup");
    pocket.operations[1] = withOperation(pocket.operations[1], null, null, "front");
    rejects(() -> PanelCodec.encode(pocket), "Setup contains opposite machining faces");
    rejects(() -> PanelJoints.rebate("thin", PanelJoints.stock(8)), "Rebate leaves insufficient shelf");
    rejects(() -> CastingProfileGeometry.validate(PanelContours.rectangle(0, 0, 1e200, 1e200)),
      "Profile contour must have finite positive CCW area");
    final diagonal = PanelJoints.pinBolt("diagonal",
      stock, {
        pinDiameter: 8,
        clearance: 0.2,
        secondaryTravel: 2,
        boltHole: 7,
        router: 6,
        ligament: 6,
        layout: {width: 220, height: 160, primary: {x: 40, y: 40}, secondary: {x: 140, y: 80}, bolt: {x: 90, y: 110}}
      });
    PanelAssemblyPlan.validate(PanelAssemblyPlan.pair(diagonal));
    check(diagonal.moving.operations.filter(o -> o.id == "secondary-pin")[0].contour[0].start.y
      != diagonal.moving.operations.filter(o -> o.id == "secondary-pin")[0].contour[0].end.y,
      "secondary relief follows arbitrary pin baseline");
    final narrow = PanelJoints.blank("narrow", 120, 120, stock);
    narrow.operations.push(PanelJoints.operation("slot",
      InsideProfile,
      PanelContours.obround(40, 40, 20, 5),
      stock.measuredThickness,
      6));
    rejects(() -> PanelCodec.encode(narrow), "Cutter does not fit slot");
    final sharp = PanelJoints.blank("sharp", 120, 120, stock);
    sharp.operations.push(PanelJoints.operation("square",
      Pocket,
      PanelContours.rectangle(30, 30, 20, 20),
      4,
      6, {
        side: MachiningSide.NegativeZ,
        through: false
      }));
    rejects(() -> PanelCodec.encode(sharp), "Cutter cannot cut sharp internal corner");
    rejects(() -> PanelJoints.pinBolt("oversized", stock, {
      pinDiameter: 4,
      clearance: 0.1,
      secondaryTravel: 2,
      boltHole: 7,
      router: 6
    }), "Cutter does not fit slot");
    final rebateLigament = PanelJoints.blank("rebate-ligament", 120, 120, stock);
    rebateLigament.operations.push(PanelJoints.operation("edge",
      Rebate,
      PanelContours.rectangle(0, 0, 10, 120),
      4,
      6, {
        side: MachiningSide.NegativeZ,
        through: false
      }));
    rebateLigament.operations.push(PanelJoints.operation("nearby",
      Pocket,
      PanelContours.circle(15, 40, 3),
      4,
      6, {
        side: MachiningSide.NegativeZ,
        through: false
      }));
    rejects(() -> PanelCodec.encode(rebateLigament), "Insufficient ligament between cuts");
    final reliefRadius = PanelJoints.blank("small-radius", 120, 120, stock);
    reliefRadius.operations.push(PanelJoints.operation("small-radius",
      Pocket,
      PanelContours.relievedRectangle(40, 40, 30, 20, 2),
      4,
      6, {
        side: MachiningSide.NegativeZ,
        through: false
      }));
    rejects(() -> PanelCodec.encode(reliefRadius), "Cutter exceeds internal radius");
    final smallArc = PanelJoints.blank("small-arc", 120, 120, stock);
    smallArc.operations.push(PanelJoints.operation("circle",
      Pocket,
      PanelContours.circle(40, 40, 2),
      4,
      6, {
        side: MachiningSide.NegativeZ,
        through: false
      }));
    rejects(() -> PanelCodec.encode(smallArc), "Cutter does not fit slot");
    final fit = PanelJoints.tabSlot({
      id: "fit",
      fixedStock: stock,
      movingStock: stock,
      fixedWidth: 200,
      fixedHeight: 150,
      movingWidth: 120,
      bodyHeight: 70,
      offsetX: 20,
      slotY: 80,
      tabs: [{center: 60.0, width: 30.0}],
      clearance: 0.2,
      routerDiameter: 6,
      minimumLigament: 6
    });
    fit.joint.fits[0] = withFitTabWidth(fit.joint.fits[0], fit.joint.fits[0].tabWidth + 1);
    rejects(() -> PanelAssemblyPlan.validate(PanelAssemblyPlan.pair(fit)), "Joint slot/tab dimensions disagree");
    rejects(() -> PanelJoints.validateClearance(0.2, 0.1, 0.1, 0.05),
      "Joint clearance below stock variation and allowances");
    final missing = materia.casting.CastingRecordCodec.withField(PanelJoints.blank("missing", 120, 120, stock),
      "contactOpenings", null);
    rejects(() -> PanelCodec.snapshot(missing), "Expected panel array contactOpenings");
    final nul = PanelJoints.blank("nul", 120, 120, stock);
    final nulJson = PanelCodec.encode(nul).split("birch plywood").join("board" + "\\u0000");
    rejects(() -> PanelCodec.decode(nulJson), "NUL");
    var cyclicMessage = "";
    try PanelAssemblyPlan.topological(["dependent", "a", "b"],
      [{movingId: "dependent", blockerId: "a"}, {movingId: "a", blockerId: "b"}, {movingId: "b", blockerId: "a"}])
    catch (e:Exception) cyclicMessage = '$e';
    check(cyclicMessage == "Cyclic panel blocking graph: a, b; edges: a -> b, b -> a",
      "cycle diagnostic excludes downstream dependents");
    println('PanelTests: $count assertions passed');
  }
}
