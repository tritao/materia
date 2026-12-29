import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.cad.modeling.Vector;
import materia.cad.sheetmetal.OutlineBoolean;
import materia.cad.sheetmetal.SheetDemoParts;
import materia.cad.sheetmetal.SheetMaterial;
import materia.cad.sheetmetal.WallEdge;
import materia.cad.sheetmetal.WallOutline;
import materia.cad.sheetmetal.process.AirBending;
import materia.cad.sheetmetal.process.ProcessBendRule;
import materia.machine.pressbrake.ToolHorn;
import materia.machine.pressbrake.ToolHornEnd;
import materia.machine.pressbrake.ToolLayout;
import materia.machine.pressbrake.ToolRow;
import materia.machine.pressbrake.ToolSegment;
import materia.machine.pressbrake.ToolStation;
import materia.machine.pressbrake.ToolingCatalogue;
import materia.machine.pressbrake.planning.BendOrientation;
import materia.machine.pressbrake.planning.BendSetup;
import materia.machine.pressbrake.planning.CoalPrismQuery;
import materia.machine.pressbrake.planning.ConvexPrism;
import materia.machine.pressbrake.planning.GaugeEdge;
import materia.machine.pressbrake.planning.PressCollisionBody;
import materia.machine.pressbrake.planning.PressCollisionGeometry;
import materia.machine.pressbrake.planning.PressCollisionOwner;
import materia.machine.pressbrake.planning.PressGeometry;
import materia.machine.pressbrake.planning.PressSheetPose;
import materia.material.sheetmetal.SheetDiagnosis;
import materia.spatial.Vec2;

/** Independent press-frame material probes verify row placement, relief and evaluated sheet ownership. */
class PressCollisionGeometryChecks {
  static var checks:Int = 0;

  public static function main():Void run();

  static function check(value:Bool, label:String):Void {
    checks++;
    if (!value) throw label;
  }

  static function probe(point:Vector):ConvexPrism {
    final x = point.x;
    final y = point.y;
    final z = point.z;
    final h = 0.001;
    return ConvexPrism("probe", [
      Vector(x - h, y - h, z - h),
      Vector(x + h, y - h, z - h),
      Vector(x + h, y + h, z - h),
      Vector(x - h, y + h, z - h)
    ], Vector(0, 0, 2 * h));
  }

  static function overlaps(bodies:Array<PressCollisionBody>, point:Vector):Bool {
    final query = CoalPrismQuery();
    final target = probe(point);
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
        result = Math.min(result, if (axis == 0) point.x else if (axis == 1) point.y else point.z);
    }
    return result;
  }

  static function volume(body:PressCollisionBody):Float {
    var result = 0.0;
    for (piece in body.pieces()) {
      final vertices = piece.vertices();
      final count = (vertices.length / 2).toInt();
      var area = Vector();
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
    final punch = ToolingCatalogue.straight();
    final die = ToolingCatalogue.dies()[1];
    final station = ToolStation("split", ToolRow([
      ToolSegment(Punch(punch), 100),
      ToolSegment(Punch(punch), 50, ToolHorn(ToolHornEnd.Left, 10, 25))
    ], [20]), ToolRow([
      ToolSegment(SingleV(die), 100),
      ToolSegment(SingleV(die), 50)
    ], [30]), 700);
    final other = ToolStation("neck", ToolRow([ToolSegment(Punch(ToolingCatalogue.gooseneck()), 100)], []),
      ToolRow([ToolSegment(SingleV(die), 100)], []), 1100);
    final layout = ToolLayout(1600, [station, other]);
    final geometry = PressGeometryChecksFixture.reference(layout, true, 30);
    final tools = PressCollisionGeometry.tools(geometry, 0);
    final contact = geometry.station("split");
    check(tools.length == 6, "All segments from both installed stations participate");
    check(overlaps(tools, Vector(-50, 0, contact.openTipHeight + 5)),
      "Punch material starts at installed bed offset");
    check(!overlaps(tools, Vector(10, 0, contact.openTipHeight + 5)), "Punch gap remains empty");
    check(overlaps(tools, Vector(25, 0, contact.openTipHeight + 5)), "Horn retains its working nose");
    check(!overlaps(tools, Vector(25, 0, contact.openTipHeight + 50)), "Horn mounting relief remains empty");
    check(overlaps(tools, Vector(35, 0, contact.openTipHeight + 50)), "Unrelieved segment material remains");
    check(overlaps(tools, Vector(-50, 15, contact.dieTopHeight - 10)), "Die section uses top and bed datums");
    check(!overlaps(tools, Vector(20, 15, contact.dieTopHeight - 10)), "Independent die gap remains empty");
    check(overlaps(tools, Vector(40, 15, contact.dieTopHeight - 10)), "Die segment after gap is correctly placed");
    final neck = geometry.station("neck");
    check(!overlaps(tools, Vector(350, 10, neck.openTipHeight + 50)), "Gooseneck concavity remains clear");
    check(overlaps(tools, Vector(350, -10, neck.openTipHeight + 50)),
      "Adjacent station gooseneck web participates");
    final lowered = PressCollisionGeometry.tools(geometry, 80);
    check(overlaps(lowered, Vector(-50, 0, contact.openTipHeight - 75)), "Punch follows physical ram travel");
    check(overlaps(lowered, Vector(-50, 15, contact.dieTopHeight - 10)), "Die remains fixed during the stroke");
    check(!overlaps(tools, Vector(-50, 0, contact.openTipHeight - 75)),
      "Open punch does not occupy lowered material");
    var punches = 0;
    var dies = 0;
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
    final moving = PressCollisionGeometry.machineMembers(geometry, 80, 50, 20);
    final initial = PressCollisionGeometry.machineMembers(geometry, 0, 0, 0);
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

    final press = PressBrake(true, null, null, 30);
    final actual = PressGeometry.of(press);
    final installed = press.toolLayout.stations()[0];
    check(actual.installedTools == press.toolLayout, "Assembly owns installed tool specification");
    final actualMachine = PressCollisionGeometry.machineMembers(actual, 80, 50, 20);
    final frame = member(actualMachine, "bed");
    check(!overlaps([frame], Vector(825, 100, 950)), "Open frame throat is not replaced by a filled envelope");
    check(overlaps([frame], Vector(825, 250, 950)), "Rear frame web remains material");
    check(overlaps([frame], Vector(825, 100, 700)), "Lower frame web remains material");
    check(overlaps([frame], Vector(825, 100, 1200)), "Upper frame web remains material");
    for (entry in press.components()) {
      if (entry.id == "bed") {
        final part = entry.component.geometry();
        final same = Math.abs(part.volume() - volume(frame)) < 1e-3;
        part.close();
        check(same, "Collision frame boxes preserve exact CAD weldment volume");
      }
    }
    check(minimum(frame, 2) == 0, "Frame bed plate stands on the floor");
    check(minimum(member(actualMachine, "gaugeX"), 1) == 260, "Backgauge carriage follows X only");
    check(minimum(member(actualMachine, "gaugeX"), 2) == 650, "Backgauge carriage does not follow R");
    check(!overlaps([member(actualMachine, "gaugeX")], Vector(0, 300, 900)),
      "Space between the gauge uprights remains clear");
    check(overlaps([member(actualMachine, "gaugeX")], Vector(200, 320, 900)),
      "Gauge upright material remains in collision geometry");
    for (entry in press.components()) {
      if (entry.id == "gaugeX") {
        final part = entry.component.geometry();
        final same = Math.abs(part.volume() - volume(member(actualMachine, "gaugeX"))) < 1e-3;
        part.close();
        check(same, "Gauge pieces preserve native CAD material volume");
      }
    }
    check(minimum(member(actualMachine, "gaugeR"), 2) == 810, "Backgauge lift follows physical R");
    check(minimum(member(actualMachine, "ramBracketLeft"), 2) == 1070, "Ram bracket follows physical downward stroke");
    final clampId = press.pressGeometryDatums().tools[0].punch + "-clamp";
    final clamp = member(actualMachine, clampId);
    final homeClamp = member(PressCollisionGeometry.machineMembers(actual, 0, 50, 20), clampId);
    check(Math.abs(minimum(homeClamp, 2) - minimum(clamp, 2) - 80) < 1e-8,
      "Installed clamp follows the actual ram stroke");
    for (entry in press.components()) {
      if (entry.id == clampId) {
        final part = entry.component.geometry();
        final same = Math.abs(part.volume() - volume(clamp)) < 1e-6;
        part.close();
        check(same, "Installed clamp collision material preserves native CAD volume");
      }
    }
    check(overlaps([member(actualMachine, "supportLeft")], Vector(-450, -240, 790)),
      "Fixed support participates in collision geometry");
    // Any newly mated geometry participates without extending a press-specific member list.
    press.addComponent("extra-probe", PressCollisionProbe());
    press.addMate("extra-probe-mount", "fixed", "gaugeR", "fingerLeft", "extra-probe", "mount");
    final complete = PressGeometry.of(press);
    final ids:Map<String, Bool> = [];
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
    final extra0 = member(PressCollisionGeometry.machineMembers(complete, 0, 0, 0), "extra-probe");
    final extra1 = member(PressCollisionGeometry.machineMembers(complete, 30, 70, 25), "extra-probe");
    check(Math.abs(minimum(extra1, 1) - minimum(extra0, 1) - 70) < 1e-8, "New descendant inherits X motion");
    check(Math.abs(minimum(extra1, 2) - minimum(extra0, 2) - 25) < 1e-8, "New descendant inherits R motion");
    final depth0 = member(PressCollisionGeometry.machineMembers(complete, 0, 0, 0, 0), "depthStop");
    final depth1 = member(PressCollisionGeometry.machineMembers(complete, 0, 0, 0, 60), "depthStop");
    check(Math.abs(minimum(depth1, 2) - minimum(depth0, 2) + 60) < 1e-8,
      "Depth stop follows its own independent setting");
    final turned = PressGeometry.of(RotatedPressGeometrySource(press));
    final turned0 = member(PressCollisionGeometry.machineMembers(turned, 0, 0, 0), "turned/extra-probe");
    final turned1 = member(PressCollisionGeometry.machineMembers(turned, 30, 70, 25), "turned/extra-probe");
    check(Math.abs(minimum(turned1, 1) - minimum(turned0, 1) + 70) < 1e-8,
      "Assembly rotation changes the X motion axis");
    check(Math.abs(minimum(turned1, 2) - minimum(turned0, 2) - 25) < 1e-8, "Assembly rotation retains the R axis");
    refusal(() -> {
      PressCollisionGeometry.machineMembers(complete, 0, 0, 0, 101);
    });
    final withoutR = PressGeometry.of(PressBrake(false, null, null, 30));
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
    final stock = SheetMaterial("collision-steel", 1.5, {
      kFactors: SheetDemoParts.kFactorsA(),
      process: ProcessBendRule(installed.processTooling()),
      mechanical: {uts: 400, yield: 250, youngs: 205000}
    });
    final sheet = SheetDemoParts.p2(stock);
    final root = sheet.walls()[0];
    final bend = sheet.bends()[0];
    final hole = WallOutline.polygon([Vec2(20, 50), Vec2(30, 50), Vec2(30, 70), Vec2(20, 70)]);
    final cuts = OutlineBoolean.regions(root.outline, hole, "probe-hole");
    check(cuts.length == 1, "Sheet hole keeps one connected wall");
    sheet.updateWallMaterial(root.id, cuts[0]);
    final setup = BendSetup(actual).plan({
      sheet: sheet,
      state: sheet.flat(),
      bend: bend.id,
      station: installed,
      orientation: BendOrientation(true, false, -10),
      gaugeEdge: GaugeEdge(bend.wallB, WallEdge(1)),
      process: AirBending()
    });
    final foreign = ToolStation(installed.id,
      ToolRow([ToolSegment(Punch(ToolingCatalogue.acute()), 100)], []), installed.dies, installed.offset);
    var refused = false;
    try {
      BendSetup(actual).plan({
        sheet: sheet,
        state: sheet.flat(),
        bend: bend.id,
        station: foreign,
        orientation: BendOrientation(true, false, -10),
        gaugeEdge: GaugeEdge(bend.wallB, WallEdge(1)),
        process: AirBending()
      });
    } catch (failure:SheetDiagnosis) {
      refused = failure.code == "press.station-not-installed";
    }
    check(refused, "An uninstalled specification cannot reuse a physical station identity");
    for (index in [0, 18, 36]) {
      final pose = setup.stroke()[index];
      final bodies = PressCollisionGeometry.sheet(sheet, pose);
      final walls:Array<PressCollisionBody> = [];
      check(bodies.length == sheet.walls().length + sheet.bends().length,
        "Every evaluated material owner participates");
      for (body in bodies) {
        switch body.owner {
          case SheetWall(id): if (id == root.id) walls.push(body);
          case SheetBend(_): check(body.error <= 0.01 + 1e-8, "Placed bend retains bounded curvature error");
          case _: throw "Wrong sheet owner";
        }
      }
      check(!overlaps(walls, pose.wall(root.id).plane.toWorld(Vector(25, 60, -0.75))),
        "Placed wall hole remains clear through loaded stroke");
      check(overlaps(walls, pose.wall(root.id).plane.toWorld(Vector(10, 60, -0.75))),
        "Placed wall material follows actual FK");
      final zones:Array<PressCollisionBody> = [];
      for (body in bodies) {
        if (body.owner is SheetBend(id)) {
          if (id == bend.id) zones.push(body);
        }
      }
      final zone = pose.evaluation.bend(bend.id);
      check(overlaps(zones, pose.placement.plane.toWorld(zone.point(0.3, 60, 0.75))),
        "Active bend pieces follow press placement");
    }
    final opposite = SheetDemoParts.p3(stock);
    final negative = opposite.bends()[1];
    final prediction = AirBending().predict(stock, installed.processTooling(), negative.angle, 120);
    for (fraction in [0.0, 0.5, 1.0]) {
      final pose = PressSheetPose.at(opposite, opposite.flat().set(negative.id, prediction.loadedAngle * fraction),
        negative.id, prediction, installed.processTooling(), actual.station(installed.id),
        BendOrientation(false, true, -10));
      final bodies = PressCollisionGeometry.sheet(opposite, pose);
      final active:Array<PressCollisionBody> = [];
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
private class PressCollisionProbe extends materia.machine.component.MachineComponent {
  public function new() {
    super("COLLISION-PROBE", "Collision discovery probe", "steel", true);
    addConnector("mount", Mount, materia.assembly.AssemblyFrames.identity());
  }

  override public function hasGeometry():Bool return true;

  override public function record(b:materia.cad.parametric.recording.DocumentBuilder,
      detail:materia.machine.component.ComponentDetail):Null<materia.cad.parametric.Feature>
    return b.label(b.boxBetween(-5, 5, -6, 6, 0, 14), "probe");
}

/** A 180-degree turn about Z preserves the bed X line, but reverses gauge travel in world Y. */
private class RotatedPressGeometrySource implements materia.machine.pressbrake.planning.PressGeometrySource {
  final assembly:materia.machine.assembly.MachineAssembly;

  public function new(final source:PressBrake) {
    assembly = materia.machine.assembly.MachineAssembly();
    assembly.include("turned", source, AssemblyFrame(0, 0, 0, 0, 0, 1, 0));
  }

  public function pressAssembly():materia.machine.assembly.MachineAssembly return assembly;
  public function pressProfile():materia.machine.pressbrake.PressBrakeProfile return source.pressProfile();
  public function pressCapacityN():Float return source.pressCapacityN();
  public function pressToolLayout():ToolLayout return source.pressToolLayout();

  public function pressGeometryDatums():materia.machine.pressbrake.planning.PressGeometryDatums {
    final d = source.pressGeometryDatums();
    final prefix = (id:String) -> "turned/" + id;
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
