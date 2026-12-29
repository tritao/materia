package materia.cad.sheetmetal;

import materia.cad.sheetmetal.FlatDomain.FlatOwner;
import materia.cad.sheetmetal.process.AirBending;
import materia.cad.sheetmetal.process.ProcessTooling;
import materia.material.sheetmetal.SheetDiagnosis;
import materia.spatial.Vec2;
import std.collections.ReadonlyArray;

/** Pure manufacturability checks retain exact offending geometry and explicit assumed rules. */
class SheetChecks {
  static function interior(flat:FlatPattern, point:Vec2):Bool {
    for (region in flat.regions()) {
      if (region.contains(point)) {
        for (loop in region.loops()) {
          for (edge in loop) {
            if (SegmentDistance.point(edge, point) <= 1e-8) return false;
          }
        }
        return true;
      }
    }
    return false;
  }
  public static function of(sheet:Sheet, ?tooling:ProcessTooling):SheetCheckReport {
    final flat = FlatPattern.of(sheet);
    final findings:Array<SheetFinding> = [];
    final domains = flat.domains();
    for (i in 0...domains.length) {
      for (j in (i + 1)...domains.length) {
        final regions = OutlineBoolean.intersection(domains[i].outline, domains[j].outline, "overlap");
        for (region in regions) {
          if (region.area() > 1e-8) {
            findings.push(SheetFinding(FlatOverlap,
              "Developed material overlaps between " + domains[i].identity() + " and " + domains[j].identity(),
              false,
              AreaMm2(region.area()),
              [Material(domains[i].owner, region), Material(domains[j].owner, region)]));
          }
        }
      }
    }
    final evaluated = sheet.evaluate(sheet.flat());
    for (flatBend in flat.bends()) {
      final bend = sheet.bend(flatBend.id);
      final guide = flatBend.guide;
      final marks:Array<SheetCheckGeometry> = [BendMark(bend.id, guide)];
      final minimumRadius = sheet.material.minRadiusRatio;
      if (minimumRadius != null
        && bend.radius < minimumRadius * sheet.thickness() - 1e-8) {
        findings.push(SheetFinding(SmallRadius,
          "Bend " + bend.id + " has an inner radius below the material minimum",
          false,
          DistanceMm(bend.radius, minimumRadius * sheet.thickness()),
          marks));
      }
      final grainLimit = Math.PI / 12;
      if (flat.material.grainAngle != null) {
        final angle = Math.acos(Math.min(1, Math.abs(guide.end.x - guide.start.x) / guide.length()));
        if (angle <= grainLimit + 1e-10) {
          findings.push(SheetFinding(AlongGrain,
            "Bend " + bend.id + " lies within 15 degrees of the rolling direction",
            false,
            AngleRadians(angle, grainLimit),
            marks));
        }
      }
      for (point in [guide.start, guide.end]) {
        if (interior(flat, point)) {
          findings.push(SheetFinding(MissingRelief,
            "Bend " + bend.id + " ends at (" + point.x + ", " + point.y
            + ") inside developed material without an opening",
            false,
            InteriorPoint(point),
            [BendMark(bend.id, guide), BendEnd(bend.id, point)]));
        }
      }
      final process = sheet.material.process;
      final opening = tooling != null ? tooling.vWidth : process?.tooling?.vWidth
        ?? AirBending.defaultOpening(sheet.thickness());
      // Machine feasibility is reported here, never while developing the flat pattern (R1).
      if (process != null && sheet.material.processRadiusApplies(bend.angle)) {
        final expected = process.innerRadius(sheet.material, bend.angle);
        if (Math.abs(bend.radius - expected) > 1e-8) {
          findings.push(SheetFinding(ProcessRadius,
            "Bend " + bend.id + " has an inner radius its tooling does not produce",
            true,
            ExpectedMm(bend.radius, expected),
            marks));
        }
        try {
          process.predict(sheet.material, bend.angle, bend.edgeA.span.length());
        } catch (refused:SheetDiagnosis) findings.push(SheetFinding(ProcessLimit,
          "Bend " + bend.id + " cannot be air bent with this tooling: " + refused.message,
          true,
          Refusal(refused),
          marks));
      }
      final minimum = AirBending.minimumFlange(opening);
      for (side in 0...2) {
        if (side == 1 && sheet.isRipped(bend.id)) {
          final geometry = marks.copy();
          for (domain in domains) {
            switch (domain.owner) {
              case Bend(id):
                if (id == bend.id) geometry.push(Material(domain.owner, domain.outline));
              case _:
                {}
            }
          }
          findings.push(SheetFinding(ShortFlange,
            "Ripped bend "
            + bend.id + " has no straight return beyond its curved strip for the assumed 0.7V tooling minimum",
            true,
            DistanceMm(0, minimum),
            geometry));
          continue;
        }
        final wall = sheet.wall(side == 0 ? bend.wallA : bend.wallB);
        final attachment = side == 0 ? bend.edgeA : bend.edgeB;
        final extent = FlangeDepth.minimum(wall.outline, attachment);
        if (extent < minimum - 1e-8) {
          final mapped = SheetProfile.transform(wall.outline, evaluated.wall(wall.id).plane, flat.plane);
          findings.push(SheetFinding(ShortFlange,
            "Wall " + wall.id + " at bend " + bend.id + " is shorter than the assumed 0.7V tooling minimum",
            true,
            DistanceMm(extent, minimum),
            [Material(FlatOwner.Wall(wall.id), mapped), BendMark(bend.id, guide)]));
        }
      }
      final clearance = 2.5 * sheet.thickness() + bend.radius;
      for (region in flat.regions()) {
        final loops = region.loops();
        for (i in 0...loops.length) {
          for (j in 0...loops[i].length) {
            final origin = region.origin(i, j);
            final candidate = switch (origin) {
              case Cut(_):
                true;
              case Relief(_):
                false;
              case Authored:
                i > 0;
            };
            if (!candidate) continue;
            final distance = SegmentDistance.toLine(loops[i][j], guide);
            if (distance < clearance - 1e-8) {
              findings.push(SheetFinding(CutNearBend,
                "Cut boundary is closer to bend " + bend.id + " than the assumed 2.5T + R clearance",
                true,
                DistanceMm(distance, clearance),
                [Boundary(region.identity(i, j), origin, loops[i][j]), BendMark(bend.id, guide)]));
            }
          }
        }
      }
    }
    return SheetCheckReport(flat, findings);
  }
}

/** Findings and their developed geometry share one immutable evaluation snapshot. */
class SheetCheckReport {
  final findingData:Array<SheetFinding>;
  public function new(public final flat:FlatPattern, findings:Array<SheetFinding>) {
    findingData = findings.copy();
  }
  public function findings():ReadonlyArray<SheetFinding> {
    return findingData;
  }
  public function has(kind:SheetCheckKind):Bool {
    for (finding in findingData) {
      if (finding.kind == kind) return true;
    }
    return false;
  }
}
