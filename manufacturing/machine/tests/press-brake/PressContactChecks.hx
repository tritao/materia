import materia.cad.modeling.Location;
import materia.cad.modeling.Plane;
import materia.cad.modeling.Vector;
import materia.cad.sheetmetal.SheetBuilder;
import materia.cad.sheetmetal.SheetDemoParts;
import materia.cad.sheetmetal.SheetMaterial;
import materia.cad.sheetmetal.WallOutline;
import materia.cad.sheetmetal.process.AirBending;
import materia.cad.sheetmetal.process.ProcessBendRule;
import materia.drawing.dxf.Segment;
import materia.machine.pressbrake.ToolContactPrism;
import materia.machine.pressbrake.ToolHorn;
import materia.machine.pressbrake.ToolHornEnd;
import materia.machine.pressbrake.ToolProfiles;
import materia.machine.pressbrake.ToolSegment;
import materia.machine.pressbrake.ToolingCatalogue;
import materia.machine.pressbrake.planning.BendOrientation;
import materia.machine.pressbrake.planning.CoalPrismQuery;
import materia.machine.pressbrake.planning.ConvexPrism;
import materia.machine.pressbrake.planning.PressBendPrismQuery;
import materia.machine.pressbrake.planning.PressBendSection;
import materia.machine.pressbrake.planning.PressCollisionBody;
import materia.machine.pressbrake.planning.PressCollisionGeometry;
import materia.machine.pressbrake.planning.PressContactQuery;
import materia.machine.pressbrake.planning.PressGeometry;
import materia.machine.pressbrake.planning.PressMaterialQuery;
import materia.machine.pressbrake.planning.PressPrismSection;
import materia.machine.pressbrake.planning.PressSectionQuery;
import materia.machine.pressbrake.planning.PressSheetPose;
import materia.machine.pressbrake.planning.PressToolContact;
import materia.spatial.Vec2;
import std.collections.ReadonlyArray;

/** Exact rounded sections distinguish intended contact from physical material penetration. */
class PressContactChecks {
  static var checks:Int = 0;

  public static function main():Void run();

  static function check(value:Bool, label:String):Void {
    checks++;
    if (!value) throw label;
  }

  static function rect(x:Float, y:Float, w:Float, h:Float):WallOutline
    return WallOutline.polygon([Vec2(x, y), Vec2(x + w, y), Vec2(x + w, y + h), Vec2(x, y + h)]);

  static function circle(x:Float, y:Float, radius:Float):WallOutline
    return WallOutline([Segment.arc(Vec2(x, y), radius, 0, 2 * Math.PI)]);

  static function probe(point:Vector):ConvexPrism {
    final r = 0.001;
    return ConvexPrism("material-probe", [
      Vector(point.x - r, point.y - r, point.z - r),
      Vector(point.x + r, point.y - r, point.z - r),
      Vector(point.x + r, point.y + r, point.z - r),
      Vector(point.x - r, point.y + r, point.z - r)
    ], Vector(0, 0, 2 * r));
  }

  static function polygon(points:ReadonlyArray<materia.machine.pressbrake.ToolProfilePoint>):WallOutline
    return WallOutline.polygon([for (point in points) Vec2(point.y, point.z)]);

  static function nativeVolume(segment:ToolSegment):Void {
    var expected = 0.0;
    for (prism in segment.contactPrisms()) expected += prism.section.area() * (prism.end - prism.start);
    final part = segment.geometry();
    final actual = part.volume();
    part.close();
    check(Math.abs(actual - expected) <= Math.max(1e-6, actual * 1e-9),
      "Exact contact material matches CAD volume for " + ToolProfiles.identity(segment.profile));
  }

  public static function run():Void {
    checks = 0;
    final query = PressSectionQuery();
    final a = rect(0, 0, 10, 10);
    check(query.overlap(a, a), "Identical material sections overlap");
    check(!query.overlap(a, rect(10, 0, 2, 10)), "Shared boundary has no material overlap");
    check(!query.overlap(a, rect(10, 10, 2, 2)), "Shared corner has no material overlap");
    check(query.overlap(a, rect(9.999, 3, 2, 2)), "Small positive planar penetration is detected");
    check(!query.overlap(a, rect(10.001, 3, 2, 2)), "Small planar separation remains clear");
    check(query.overlap(a, rect(3, 3, 1, 1)), "Containment has material overlap");
    final disk = circle(0, 0, 3);
    check(!query.overlap(disk, rect(3, -0.1, 1, 0.2)), "Exact line/circle tangency is clear");
    check(query.overlap(disk, rect(2.999, -0.1, 1, 0.2)), "Line/circle penetration is detected");
    check(!query.overlap(disk, circle(6, 0, 3)), "Circle/circle tangency is clear");
    check(query.overlap(disk, circle(5.999, 0, 3)), "Thin circle/circle material lens is detected");
    final ring = WallOutline([Segment.arc(Vec2(0, 0), 5, 0, 2 * Math.PI)],
      [[Segment.arc(Vec2(0, 0), 2, 0, -2 * Math.PI)]]);
    check(!query.overlap(ring, circle(0, 0, 0.5)), "A section hole stays empty");
    check(query.overlap(ring, rect(2.5, -0.1, 0.1, 0.2)), "Material beside a section hole remains");
    final strip = query.projection(ring, -0.1, 0.1);
    check(strip.length == 4 && strip[1] < -1.99 && strip[2] > 1.99,
      "Projection retains a hole spanning the selected strip");
    check(query.projection(ring, -4, 4).length == 2, "Projection includes material elsewhere along a wider strip");

    for (profile in ToolProfiles.catalogueProfiles()) nativeVolume(ToolSegment(profile, 100));
    for (punch in ToolingCatalogue.punches()) {
      nativeVolume(ToolSegment(Punch(punch), 100, ToolHorn(ToolHornEnd.Left, 20, 25)));
      nativeVolume(ToolSegment(Punch(punch), 100, ToolHorn(ToolHornEnd.Right, 20, 25)));
    }
    for (end in [ToolHornEnd.Left, ToolHornEnd.Right])
      nativeVolume(ToolSegment(Punch(ToolingCatalogue.straight()), 50, ToolHorn(end, 25, 1)));
    final punch = ToolingCatalogue.straight();
    final flat = rect(-1, -1, 2, 1);
    check(!query.overlap(punch.contactSection(), flat), "Exact punch nose merely touches flat stock");
    check(query.overlap(polygon(punch.collisionSection(0.01).points()), flat),
      "Fixture independently exposes false conservative nose penetration");
    final die = ToolingCatalogue.dies()[1];
    final beta = 40 * Math.PI / 180;
    final center = Vec2(6 - Math.sin(beta), -1 + Math.cos(beta));
    final tangent = Vec2(Math.cos(beta), Math.sin(beta));
    final normal = Vec2(-Math.sin(beta), Math.cos(beta));
    final wall = WallOutline.polygon([
      Vec2(center.x - 3 * tangent.x, center.y - 3 * tangent.y),
      Vec2(center.x + 3 * tangent.x, center.y + 3 * tangent.y),
      Vec2(center.x + 3 * tangent.x + 1.5 * normal.x, center.y + 3 * tangent.y + 1.5 * normal.y),
      Vec2(center.x - 3 * tangent.x + 1.5 * normal.x, center.y - 3 * tangent.y + 1.5 * normal.y)
    ]);
    check(!query.overlap(die.contactSection(), wall), "Exact rounded shoulder merely touches its tangent stock plane");
    check(query.overlap(polygon(die.collisionSection(0.01).points()), wall),
      "Fixture exposes conservative shoulder penetration");

    final rod = ConvexPrism("skew-rod",
      [Vector(0, 0, 0), Vector(10, 10, 0), Vector(10, 11, 0), Vector(0, 1, 0)], Vector(0, 0, 1));
    final section = PressPrismSection.of(rod, 0, 1);
    check(section != null && Math.abs(section.area() - 2) < 1e-8,
      "Prism projection is clipped to the actual tool bed interval");
    check(section != null && !query.overlap(section, rect(9, 0.4, 0.1, 0.1)),
      "Clipped projection does not fill distant unoccupied material");
    check(PressPrismSection.of(rod, 10, 11) == null, "Bed endpoint contact has no positive extrusion overlap");
    final skew = ConvexPrism("clipped-short-bevel",
      [Vector(0, 0, 0), Vector(1, 1, 0), Vector(2, 1, 1), Vector(1, 0, 1)], Vector(1, -1, -1));
    for (epsilon in [1e-7, 5e-10]) {
      final clipped = PressPrismSection.of(skew, 2 - epsilon, 3);
      check(clipped != null && Math.abs(clipped.area() - 1.5) < 1e-6,
        "A clipped corner with a short bevel retains its section");
      if (clipped == null) throw "Missing short-bevel section";
      for (point in [
        Vec2(1, 1),
        Vec2(1 - epsilon, 1),
        Vec2(1, 1 - epsilon),
        Vec2(0, -1),
        Vec2(-epsilon, -1),
        Vec2(epsilon, -1 + epsilon),
        Vec2(-1, 0),
        Vec2(-1, -epsilon),
        Vec2(-1 + epsilon, epsilon)
      ]) {
        for (edge in clipped.loops()[0]) {
          final dx = edge.end.x - edge.start.x;
          final dy = edge.end.y - edge.start.y;
          check((dx * (point.y - edge.start.y) - dy * (point.x - edge.start.x)) / edge.length() >= -1e-12,
            "Short-bevel cleanup conservatively contains every clipped corner");
        }
      }
    }

    final press = PressBrake(true, null, null, 30);
    final geometry = PressGeometry.of(press);
    final station = press.toolLayout.stations()[0];
    final tooling = station.processTooling();
    final physical = geometry.station(station.id);
    final contactQuery = PressContactQuery();
    final bendQuery = PressBendPrismQuery();
    final materialQuery = PressMaterialQuery(CoalPrismQuery());
    final stock = SheetMaterial("exact-contact-steel", 1.5, {
      kFactors: SheetDemoParts.kFactorsA(),
      process: ProcessBendRule(tooling),
      mechanical: {uts: 400, yield: 250, youngs: 205000}
    });
    for (sign in [1.0, -1.0]) {
      final part = SheetBuilder(stock);
      final sheet = part.sheet;
      final root = part.wall(WallOutline.rectangle(60, 100));
      part.flange(root, 1, 40, sign * Math.PI / 2, stock.defaultRadius(sign * Math.PI / 2));
      final bend = sheet.bends()[0];
      final prediction = AirBending().predict(stock, tooling, bend.angle, 100);
      var endpoint:Null<PressSheetPose> = null;
      for (i in 0...37) {
        final pose = PressSheetPose.at(sheet, sheet.flat().set(bend.id, prediction.loadedAngle * i / 36), bend.id,
          prediction, tooling, physical, BendOrientation(sign > 0, sign < 0, -10));
        endpoint = pose;
        final travel = physical.ramTravel(pose.depth);
        final bodies = PressCollisionGeometry.sheet(sheet, pose);
        final tools = PressCollisionGeometry.toolContacts(geometry, travel);
        for (body in bodies) {
          for (tool in tools) {
            check(contactQuery.overlap(sheet, pose, body, tool) == false,
              "Both bend signs clear physical tool material through the entire loaded stroke");
          }
        }
        final cap = PressBendSection.of(bend, pose.evaluation.bend(bend.id), pose.placement, -100, 100);
        if (cap == null || cap.length != 1) throw "Missing full-width bend cap";
        final zone = pose.evaluation.bend(bend.id);
        var expected = zone.allowance * zone.thickness;
        final materialPoint = pose.placement.plane.toWorld(zone.point(0.5, 50, 0.75));
        for (body in bodies) {
          final far = PressCollisionBody(MachineMember("far-probe"), [probe(Vector(1e6, 1e6, 1e6))], 0.1);
          check(materialQuery.overlap(sheet, pose, body, far) == false,
            "Approximation error still permits certified distant clearance");
          switch body.owner {
            case SheetBend(_):
              final exact = PressCollisionBody(MachineMember("interior-probe"), [probe(materialPoint)], 0);
              check(materialQuery.overlap(sheet, pose, body, exact) == true,
                "Exact bend refinement proves a machine material collision");
              final uncertain = PressCollisionBody(MachineMember("approximate-probe"), [probe(materialPoint)], 0.1);
              check(materialQuery.overlap(sheet, pose, body, uncertain) == null,
                "Approximate overlap is unresolved rather than an invented physical collision");
            case SheetWall(_):
              final exact = PressCollisionBody(MachineMember("wall-copy"), body.pieces(), 0);
              check(materialQuery.overlap(sheet, pose, body, exact) == true,
                "Exact wall pieces prove positive machine material overlap");
              final approximate = PressCollisionBody(MachineMember("bounded-wall-copy"), body.pieces(), 0.01);
              check(materialQuery.overlap(sheet, pose, body, approximate) == true,
                "Inset material proves collision despite a declared boundary error");
            case _:
          }
        }
        check(bendQuery.overlap(bend, zone, pose.placement, probe(materialPoint)) == true,
          "Exact bend query detects interior material through flat and loaded strokes");
        final outside = pose.placement.plane.toWorld(zone.point(0.5, 0, 0.75))
          .add(pose.placement.direction(zone.frame.direction(Vector(0, 110, 0))));
        check(bendQuery.overlap(bend, zone, pose.placement, probe(outside)) == false,
          "Exact bend query clips the finite axis rather than extending it indefinitely");
        final rotated = Location(Plane(Vector(17, 23, 31), Vector(0, 1, 0), Vector(0, 0, 1)))
          .compose(pose.placement);
        check(bendQuery.overlap(bend, zone, rotated, probe(rotated.plane.toWorld(zone.point(0.5, 50, 0.75)))) == true,
          "A previously formed bend may have an axis perpendicular to the tool bed");
        if (zone.angle != 0) {
          final cavity = rotated.plane.toWorld(zone.axis().add(zone.frame.direction(Vector(0, 50, 0))));
          check(bendQuery.overlap(bend, zone, rotated, probe(cavity)) == false,
            "The curved bend's empty interior is not filled by its convex envelope");
        }
        if (zone.angle != 0)
          expected = Math.abs(zone.angle) * zone.thickness * (zone.curvedInnerRadius() + zone.thickness / 2);
        check(Math.abs(cap[0].area() - expected) < 1e-6, "Independent exact annular-sector material area");
      }
      if (endpoint == null) throw "Missing loaded endpoint";
      final loaded = endpoint;
      final travel = physical.ramTravel(loaded.depth);
      final bodies = PressCollisionGeometry.sheet(sheet, loaded);
      var penetrated = false;
      for (body in bodies) {
        for (tool in PressCollisionGeometry.toolContacts(geometry, travel + 0.2)) {
          if (contactQuery.overlap(sheet, loaded, body, tool) == true) penetrated = true;
        }
      }
      check(penetrated, "Overclosed punch is a real material collision, not excused as intended contact");
      var highDie = false;
      for (body in bodies) {
        for (tool in PressCollisionGeometry.toolContacts(geometry, travel)) {
          if (tool.owner is Die(_,
            _)) {
            final raised = PressToolContact(tool.owner, [for (prism in tool.prisms()) prism.placed(0, 0, 0.2)]);
            if (contactQuery.overlap(sheet, loaded, body, raised) == true) highDie = true;
          }
        }
      }
      check(highDie, "Raised die intersects actual stock and is diagnosed as material overlap");
      final allowance = sheet.bendAllowance(bend);
      sheet.cutBend(bend.id, rect(allowance * 0.4, 40, allowance * 0.2, 20), "exact-contact-hole");
      check(bendQuery.overlap(sheet.bend(bend.id), loaded.evaluation.bend(bend.id), loaded.placement,
        probe(Vector())) == null, "Cut bends explicitly require the query retaining along-axis variation");
      final cutBodies = PressCollisionGeometry.sheet(sheet, loaded);
      final materialPoint = loaded.placement.plane.toWorld(loaded.evaluation.bend(bend.id).point(0.5, 50, 0.75));
      final holeProbe = PressToolContact(Punch("probe", 0), [
        ToolContactPrism(rect(materialPoint.y - 0.001, materialPoint.z - 0.001, 0.002, 0.002),
          materialPoint.x - 0.01, materialPoint.x + 0.01)
      ]);
      final wideProbe = PressToolContact(Punch("probe", 0), [
        ToolContactPrism(rect(materialPoint.y - 0.001, materialPoint.z - 0.001, 0.002, 0.002), -100, 100)
      ]);
      for (body in cutBodies) {
        if (body.owner is SheetBend(_)) {
          check(contactQuery.overlap(sheet, loaded, body, holeProbe) == false,
            "Exact bend projection preserves a developed hole inside the tool interval");
          check(contactQuery.overlap(sheet, loaded, body, wideProbe) == true,
            "Material outside the cut along a wider tool interval participates");
        }
      }
    }
    trace("Press contact checks passed (" + checks + " assertions)");
  }
}
