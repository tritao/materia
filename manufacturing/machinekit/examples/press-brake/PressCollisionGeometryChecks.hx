import cadkit.modeling.Vector;
import cadkit.sheetmetal.OutlineBoolean;
import cadkit.sheetmetal.SheetDemoParts;
import cadkit.sheetmetal.SheetMaterial;
import cadkit.sheetmetal.WallEdge;
import cadkit.sheetmetal.WallOutline;
import cadkit.sheetmetal.process.AirBending;
import cadkit.sheetmetal.process.ProcessBendRule;
import machinekit.pressbrake.ToolHorn;
import machinekit.pressbrake.ToolHornEnd;
import machinekit.pressbrake.ToolLayout;
import machinekit.pressbrake.ToolRow;
import machinekit.pressbrake.ToolSegment;
import machinekit.pressbrake.ToolStation;
import machinekit.pressbrake.ToolingCatalogue;
import machinekit.pressbrake.planning.BendOrientation;
import machinekit.pressbrake.planning.BendSetup;
import machinekit.pressbrake.planning.CoalPrismQuery;
import machinekit.pressbrake.planning.ConvexPrism;
import machinekit.pressbrake.planning.GaugeEdge;
import machinekit.pressbrake.planning.PressCollisionBody;
import machinekit.pressbrake.planning.PressCollisionGeometry;
import machinekit.pressbrake.planning.PressCollisionOwner;
import machinekit.pressbrake.planning.PressGeometry;
import machinekit.pressbrake.planning.PressSheetPose;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materialkit.sheetmetal.SheetDiagnosis;
import spatialkit.Vec2;

/** Independent press-frame material probes verify row placement, relief and evaluated sheet ownership. */
class PressCollisionGeometryChecks {
  static var checks:Int = 0;

  public static function main():Void run();

  static function check(value:Bool, label:String):Void {
    checks++;
    if (!value) throw label;
  }

  static function probe(point:Vector):ConvexPrism {
    var x = point.x, y = point.y, z = point.z, h = 0.001;
    return new ConvexPrism("probe", [
      new Vector(x - h, y - h, z - h),
      new Vector(x + h, y - h, z - h),
      new Vector(x + h, y + h, z - h),
      new Vector(x - h, y + h, z - h)
    ], new Vector(0, 0, 2 * h));
  }

  static function overlaps(bodies:Array<PressCollisionBody>, point:Vector):Bool {
    var query = new CoalPrismQuery(), target = probe(point);
    for (body in bodies) {
      for (piece in body.pieces()) {
        if (query.overlap(piece, target)) return true;
      }
    }
    return false;
  }

  static function member(bodies:Array<PressCollisionBody>, id:String):PressCollisionBody {
    for (body in bodies) {
      if (body.owner is MachineMember(name)) {
        if (name == id) return body;
      }
    }
    throw "Missing physical member " + id;
  }

  static function minimum(body:PressCollisionBody, axis:Int):Float {
    var result = Math.POSITIVE_INFINITY;
    for (piece in body.pieces()) {
      for (point in piece.vertices())
        result = Math.min(result, axis == 0 ? point.x : axis == 1 ? point.y : point.z);
    }
    return result;
  }

  static function volume(body:PressCollisionBody):Float {
    var result = 0.0;
    for (piece in body.pieces()) {
      var vertices = piece.vertices(), count = (vertices.length / 2).toInt(), area = new Vector();
      for (i in 0...count)
        area = area.add(vertices[i].subtract(vertices[0]).cross(vertices[(i + 1) % count].subtract(vertices[0])));
      result += Math.abs(area.dot(piece.extrusion)) / 2;
    }
    return result;
  }

  static function refusal(action:() -> Void):Void {
    try {
      action();
    } catch (failure:SheetDiagnosis) {
      check(failure.code == "press.collision-travel", "Named collision travel refusal");
      return;
    }
    throw "Expected collision travel refusal";
  }

  public static function run():Void {
    checks = 0;
    var punch = ToolingCatalogue.straight(), die = ToolingCatalogue.dies()[1];
    var station = new ToolStation("split", new ToolRow([
      new ToolSegment(Punch(punch), 100),
      new ToolSegment(Punch(punch), 50, new ToolHorn(ToolHornEnd.Left, 10, 25))
    ], [20]), new ToolRow([
      new ToolSegment(SingleV(die), 100),
      new ToolSegment(SingleV(die), 50)
    ], [30]), 700);
    var other = new ToolStation("neck", new ToolRow([new ToolSegment(Punch(ToolingCatalogue.gooseneck()), 100)], []),
      new ToolRow([new ToolSegment(SingleV(die), 100)], []), 1100);
    var layout = new ToolLayout(1600, [station, other]),
      geometry = PressGeometryChecksFixture.reference(layout, true, 30);
    var tools = PressCollisionGeometry.tools(geometry, 0), contact = geometry.station("split");
    check(tools.length == 6, "All segments from both installed stations participate");
    check(overlaps(tools, new Vector(-50, 0, contact.openTipHeight + 5)),
      "Punch material starts at installed bed offset");
    check(!overlaps(tools, new Vector(10, 0, contact.openTipHeight + 5)), "Punch gap remains empty");
    check(overlaps(tools, new Vector(25, 0, contact.openTipHeight + 5)), "Horn retains its working nose");
    check(!overlaps(tools, new Vector(25, 0, contact.openTipHeight + 50)), "Horn mounting relief remains empty");
    check(overlaps(tools, new Vector(35, 0, contact.openTipHeight + 50)), "Unrelieved segment material remains");
    check(overlaps(tools, new Vector(-50, 15, contact.dieTopHeight - 10)), "Die section uses top and bed datums");
    check(!overlaps(tools, new Vector(20, 15, contact.dieTopHeight - 10)), "Independent die gap remains empty");
    check(overlaps(tools, new Vector(40, 15, contact.dieTopHeight - 10)), "Die segment after gap is correctly placed");
    var neck = geometry.station("neck");
    check(!overlaps(tools, new Vector(350, 10, neck.openTipHeight + 50)), "Gooseneck concavity remains clear");
    check(overlaps(tools, new Vector(350, -10, neck.openTipHeight + 50)),
      "Adjacent station gooseneck web participates");
    var lowered = PressCollisionGeometry.tools(geometry, 80);
    check(overlaps(lowered, new Vector(-50, 0, contact.openTipHeight - 75)), "Punch follows physical ram travel");
    check(overlaps(lowered, new Vector(-50, 15, contact.dieTopHeight - 10)), "Die remains fixed during the stroke");
    check(!overlaps(tools, new Vector(-50, 0, contact.openTipHeight - 75)),
      "Open punch does not occupy lowered material");
    var punches = 0, dies = 0;
    for (body in tools) {
      switch body.owner {
        case Punch(id, index):
          punches++;
          check(index >= 0 && (id == "split" || id == "neck"), "Typed punch ownership");
        case Die(id, index):
          dies++;
          check(index >= 0 && (id == "split" || id == "neck"), "Typed die ownership");
        case _: throw "Wrong tool owner";
      }
      check(body.error == 0.01, "Tool conservative error is retained");
    }
    check(punches == 3 && dies == 3, "Independent row owners");
    var moving = PressCollisionGeometry.machineMembers(geometry, 80, 50, 20),
      initial = PressCollisionGeometry.machineMembers(geometry, 0, 0, 0);
    check(minimum(member(moving, "ram"), 2) == minimum(member(initial, "ram"), 2) - 80, "Ram envelope moves downward");
    check(minimum(member(moving, "fingerLeft"), 1) == minimum(member(initial, "fingerLeft"), 1) + 50,
      "Finger X moves toward backgauge");
    check(minimum(member(moving, "fingerLeft"), 2) == minimum(member(initial, "fingerLeft"), 2) + 20,
      "Finger R lifts physical envelope");
    check(minimum(member(moving, "fingerRight"), 0) == 20, "Manual lateral finger setup is retained");
    refusal(() -> {
      PressCollisionGeometry.tools(geometry, 101);
    });
    refusal(() -> {
      PressCollisionGeometry.machineMembers(geometry, 0, -1, 0);
    });
    refusal(() -> {
      PressCollisionGeometry.machineMembers(geometry, 0, 0, 121);
    });

    var press = new PressBrake(true, null, null, 30),
      actual = PressGeometry.of(press),
      installed = press.toolLayout.stations()[0];
    check(actual.installedTools == press.toolLayout, "Assembly owns installed tool specification");
    var actualMachine = PressCollisionGeometry.machineMembers(actual, 80, 50, 20), frame = member(actualMachine, "bed");
    check(!overlaps([frame], new Vector(825, 100, 950)), "Open frame throat is not replaced by a filled envelope");
    check(overlaps([frame], new Vector(825, 250, 950)), "Rear frame web remains material");
    check(overlaps([frame], new Vector(825, 100, 700)), "Lower frame web remains material");
    check(overlaps([frame], new Vector(825, 100, 1200)), "Upper frame web remains material");
    for (entry in press.components()) {
      if (entry.id == "bed") {
        var part = entry.component.geometry();
        var same = Math.abs(part.volume() - volume(frame)) < 1e-3;
        part.close();
        check(same, "Collision frame boxes preserve exact CAD weldment volume");
      }
    }
    check(minimum(frame, 2) == 0, "Frame bed plate stands on the floor");
    check(minimum(member(actualMachine, "gaugeX"), 1) == 260, "Backgauge carriage follows X only");
    check(minimum(member(actualMachine, "gaugeX"), 2) == 650, "Backgauge carriage does not follow R");
    check(!overlaps([member(actualMachine, "gaugeX")], new Vector(0, 300, 900)),
      "Space between the gauge uprights remains clear");
    check(overlaps([member(actualMachine, "gaugeX")], new Vector(200, 320, 900)),
      "Gauge upright material remains in collision geometry");
    for (entry in press.components()) {
      if (entry.id == "gaugeX") {
        var part = entry.component.geometry(),
          same = Math.abs(part.volume() - volume(member(actualMachine, "gaugeX"))) < 1e-3;
        part.close();
        check(same, "Gauge pieces preserve native CAD material volume");
      }
    }
    check(minimum(member(actualMachine, "gaugeR"), 2) == 810, "Backgauge lift follows physical R");
    check(minimum(member(actualMachine, "ramBracketLeft"), 2) == 1070, "Ram bracket follows physical downward stroke");
    var clampId = press.pressGeometryDatums().tools[0].punch + "-clamp";
    var clamp = member(actualMachine, clampId),
      homeClamp = member(PressCollisionGeometry.machineMembers(actual, 0, 50, 20), clampId);
    check(Math.abs(minimum(homeClamp, 2) - minimum(clamp, 2) - 80) < 1e-8,
      "Installed clamp follows the actual ram stroke");
    for (entry in press.components()) {
      if (entry.id == clampId) {
        var part = entry.component.geometry(), same = Math.abs(part.volume() - volume(clamp)) < 1e-6;
        part.close();
        check(same, "Installed clamp collision material preserves native CAD volume");
      }
    }
    check(overlaps([member(actualMachine, "supportLeft")], new Vector(-450, -240, 790)),
      "Fixed support participates in collision geometry");
    // Any newly mated geometry participates without extending a press-specific member list.
    press.addComponent("extra-probe", new PressCollisionProbe());
    press.addMate("extra-probe-mount", "fixed", "gaugeR", "fingerLeft", "extra-probe", "mount");
    var complete = PressGeometry.of(press), ids:Map<String, Bool> = [];
    for (body in PressCollisionGeometry.machineMembers(complete, 30, 70, 25, 60)) {
      switch body.owner {
        case MachineMember(id):
          check(!ids.exists(id), "Each physical machine member occurs once");
          ids.set(id, true);
        case _: throw "Machine geometry must retain member identities";
      }
    }
    for (entry in press.components()) {
      if (entry.component.hasGeometry() && !(entry.component is ToolSegment))
        check(ids.exists(entry.id), "Every geometric member participates: " + entry.id);
    }
    var extra0 = member(PressCollisionGeometry.machineMembers(complete, 0, 0, 0), "extra-probe");
    var extra1 = member(PressCollisionGeometry.machineMembers(complete, 30, 70, 25), "extra-probe");
    check(Math.abs(minimum(extra1, 1) - minimum(extra0, 1) - 70) < 1e-8, "New descendant inherits X motion");
    check(Math.abs(minimum(extra1, 2) - minimum(extra0, 2) - 25) < 1e-8, "New descendant inherits R motion");
    var depth0 = member(PressCollisionGeometry.machineMembers(complete, 0, 0, 0, 0), "depthStop");
    var depth1 = member(PressCollisionGeometry.machineMembers(complete, 0, 0, 0, 60), "depthStop");
    check(Math.abs(minimum(depth1, 2) - minimum(depth0, 2) + 60) < 1e-8,
      "Depth stop follows its own independent setting");
    var turned = PressGeometry.of(new RotatedPressGeometrySource(press));
    var turned0 = member(PressCollisionGeometry.machineMembers(turned, 0, 0, 0), "turned/extra-probe");
    var turned1 = member(PressCollisionGeometry.machineMembers(turned, 30, 70, 25), "turned/extra-probe");
    check(Math.abs(minimum(turned1, 1) - minimum(turned0, 1) + 70) < 1e-8,
      "Assembly rotation changes the X motion axis");
    check(Math.abs(minimum(turned1, 2) - minimum(turned0, 2) - 25) < 1e-8, "Assembly rotation retains the R axis");
    refusal(() -> {
      PressCollisionGeometry.machineMembers(complete, 0, 0, 0, 101);
    });
    var withoutR = PressGeometry.of(new PressBrake(false, null, null, 30));
    var absentR = true;
    for (body in PressCollisionGeometry.machineMembers(withoutR, 0, 0, 0)) {
      if (body.owner is MachineMember(id)) {
        if (id == "gaugeR") absentR = false;
      }
    }
    check(absentR, "Optional R hardware is absent when not installed");
    refusal(() -> {
      PressCollisionGeometry.machineMembers(withoutR, 0, 0, 1);
    });
    var stock = new SheetMaterial("collision-steel", 1.5, SheetDemoParts.kFactorsA(),
      new ProcessBendRule(installed.processTooling()), {uts: 400, yield: 250, youngs: 205000});
    var sheet = SheetDemoParts.p2(stock), root = sheet.walls()[0], bend = sheet.bends()[0];
    var hole = WallOutline.polygon([new Vec2(20, 50), new Vec2(30, 50), new Vec2(30, 70), new Vec2(20, 70)]);
    var cuts = OutlineBoolean.regions(root.outline, hole, "probe-hole");
    check(cuts.length == 1, "Sheet hole keeps one connected wall");
    sheet.updateWallMaterial(root.id, cuts[0]);
    var setup = new BendSetup(actual).plan(sheet, sheet.flat(), bend.id, installed,
      new BendOrientation(true, false, -10),
      new GaugeEdge(bend.wallB, new WallEdge(1)), new AirBending());
    var foreign = new ToolStation(installed.id,
      new ToolRow([new ToolSegment(Punch(ToolingCatalogue.acute()), 100)], []), installed.dies, installed.offset);
    var refused = false;
    try {
      new BendSetup(actual).plan(sheet, sheet.flat(), bend.id, foreign,
        new BendOrientation(true, false, -10), new GaugeEdge(bend.wallB, new WallEdge(1)), new AirBending());
    } catch (failure:SheetDiagnosis) {
      refused = failure.code == "press.station-not-installed";
    }
    check(refused, "An uninstalled specification cannot reuse a physical station identity");
    for (index in [0, 18, 36]) {
      var pose = setup.stroke()[index],
        bodies = PressCollisionGeometry.sheet(sheet, pose),
        walls:Array<PressCollisionBody> = [];
      check(bodies.length == sheet.walls().length + sheet.bends().length,
        "Every evaluated material owner participates");
      for (body in bodies) {
        switch body.owner {
          case SheetWall(id): if (id == root.id) walls.push(body);
          case SheetBend(_): check(body.error <= 0.01 + 1e-8, "Placed bend retains bounded curvature error");
          case _: throw "Wrong sheet owner";
        }
      }
      check(!overlaps(walls, pose.wall(root.id).plane.toWorld(new Vector(25, 60, -0.75))),
        "Placed wall hole remains clear through loaded stroke");
      check(overlaps(walls, pose.wall(root.id).plane.toWorld(new Vector(10, 60, -0.75))),
        "Placed wall material follows actual FK");
      var zones:Array<PressCollisionBody> = [];
      for (body in bodies) {
        if (body.owner is SheetBend(id)) {
          if (id == bend.id) zones.push(body);
        }
      }
      var zone = pose.evaluation.bend(bend.id);
      check(overlaps(zones, pose.placement.plane.toWorld(zone.point(0.3, 60, 0.75))),
        "Active bend pieces follow press placement");
    }
    var opposite = SheetDemoParts.p3(stock), negative = opposite.bends()[1];
    var prediction = new AirBending().predict(stock, installed.processTooling(), negative.angle, 120);
    for (fraction in [0.0, 0.5, 1.0]) {
      var pose = PressSheetPose.at(opposite, opposite.flat().set(negative.id, prediction.loadedAngle * fraction),
        negative.id, prediction, installed.processTooling(), actual.station(installed.id),
        new BendOrientation(false, true, -10));
      var bodies = PressCollisionGeometry.sheet(opposite, pose), active:Array<PressCollisionBody> = [];
      for (body in bodies) {
        if (body.owner is SheetBend(id)) {
          if (id == negative.id) active.push(body);
        }
      }
      check(overlaps(active, pose.placement.plane.toWorld(pose.evaluation.bend(negative.id).point(0.3, 60, 0.75))),
        "Negative bend material follows face-B-up placement through loaded stroke");
    }
    trace("Press collision geometry checks passed (" + checks + " assertions)");
  }
}

/** Deliberately added after press construction: collision discovery must follow the mate tree. */
private class PressCollisionProbe extends machinekit.component.MachineComponent {
  public function new() {
    super("COLLISION-PROBE", "Collision discovery probe", "steel", true);
    addConnector("mount", Mount, materia.assembly.AssemblyFrames.identity());
  }

  override public function hasGeometry():Bool return true;

  override public function record(b:cadkit.parametric.recording.DocumentBuilder,
      detail:machinekit.component.ComponentDetail):Null<cadkit.parametric.Feature>
    return b.label(b.boxBetween(-5, 5, -6, 6, 0, 14), "probe");
}

/** A 180-degree turn about Z preserves the bed X line, but reverses gauge travel in world Y. */
private class RotatedPressGeometrySource implements machinekit.pressbrake.planning.PressGeometrySource {
  final source:PressBrake;
  final assembly:machinekit.assembly.MachineAssembly;

  public function new(source:PressBrake) {
    this.source = source;
    assembly = new machinekit.assembly.MachineAssembly();
    assembly.include("turned", source, new AssemblyFrame(0, 0, 0, 0, 0, 1, 0));
  }

  public function pressAssembly():machinekit.assembly.MachineAssembly return assembly;
  public function pressProfile():machinekit.pressbrake.PressBrakeProfile return source.pressProfile();
  public function pressCapacityN():Float return source.pressCapacityN();
  public function pressToolLayout():ToolLayout return source.pressToolLayout();

  public function pressGeometryDatums():machinekit.pressbrake.planning.PressGeometryDatums {
    var d = source.pressGeometryDatums(), prefix = (id:String) -> "turned/" + id;
    return {
      bed: prefix(d.bed),
      ram: prefix(d.ram),
      throat: prefix(d.throat),
      fingers: d.fingers.map(prefix),
      ramJoint: prefix(d.ramJoint),
      depthJoint: prefix(d.depthJoint),
      gaugeXJoint: prefix(d.gaugeXJoint),
      gaugeRJoint: d.gaugeRJoint == null ? null : prefix(d.gaugeRJoint),
      topSwitch: prefix(d.topSwitch),
      fingerSwitches: d.fingerSwitches.map(prefix),
      tools: [for (t in d.tools) {
        station: t.station,
        punch: prefix(t.punch),
        die: prefix(t.die),
        punches: t.punches.map(prefix),
        dies: t.dies.map(prefix)
      }]
    };
  }
}
