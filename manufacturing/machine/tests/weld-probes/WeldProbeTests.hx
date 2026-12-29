import materia.cad.modeling.Part;
import materia.cad.modeling.Vector;
import materia.machine.component.PartRecordings;
import materia.machine.testing.MobileWelderCellFixture;
import materia.machine.welding.WeldProbeGeometry;
import materia.machine.welding.WeldProbeParkingBounds;
import materia.machine.welding.WeldProbeParkingBounds.WeldProbeRegionBounds;
import materia.machine.welding.WeldProbePatterns;
import materia.machine.welding.WeldProbeUncertainty.WeldProbeObservedBounds;
import materia.assembly.AssemblyFrames;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.process.perception.ContactPoseEnvelope;
import materia.process.perception.ContactRegistration;
import materia.process.perception.ContactRegistration.PlaneContact;
import materia.spatial.Quat;
import materia.spatial.Transform3;
import materia.spatial.Vec3;

class WeldProbeTests {
  static var checks = 0;
  static function check(ok:Bool, reason:String):Void {
    checks++;
    if (!ok) throw reason;
  }
  static function metres(point:Vector):Vec3 return Vec3(point.x * 0.001, point.y * 0.001, point.z * 0.001);
  static function direction(point:Vector):Vec3 return Vec3(point.x, point.y, point.z);
  static function observedBounds(envelope:ContactPoseEnvelope):WeldProbeObservedBounds {
    final estimate = envelope.estimate();
    return WeldProbeObservedBounds((face, point) -> {
      final bound = envelope.region(metres(point),
        direction(face.normal),
        direction(face.u),
        direction(face.v),
        estimate);
      return WeldProbeRegionBounds(bound.halfU * 1000,
        bound.halfV * 1000,
        bound.normalTravel * 1000,
        bound.tiltU,
        bound.tiltV);
    });
  }
  public static function main():Void {
    final pierced = PartRecordings.evaluate(b -> b.subtract(b.block(100, 80, 10), b.block(20, 20, 20)));
    final parts:Map<String, Part> = Map();
    parts.set("plate", pierced);
    var geometry = WeldProbeGeometry.of(parts, ["plate"]);
    final tops = [for (face in geometry.faces) if (face.normal.z > 0.9) face];
    check(tops.length == 1, "A planar pierced CAD plate supplies one top patch");
    var top = tops[0];
    check(!top.contains(Vector(0, 0, 10)), "CAD holes are excluded from touch regions");
    check(top.contains(Vector(30, 0, 10), 5), "Material away from the hole is a usable patch");
    check(!top.contains(Vector(11, 0, 10), 2), "Inset excludes hole boundaries");
    check(!top.contains(Vector(49, 0, 10), 2), "Inset excludes outer boundaries");
    check(top.containsRegion(Vector(30, 0, 10), 5, 5, 2), "A complete uncertainty region can stay inside material");
    check(!top.containsRegion(Vector(15, 0, 10), 25, 30, 0),
      "A region enclosing a hole is rejected even with material at all corners");
    check(!top.containsRegion(Vector(30, 0, 10), 5, 25, 0), "A region crossing the outside boundary is rejected");
    final curved = PartRecordings.evaluate(b -> b.cylinder(10, 20));
    final curvedParts:Map<String, Part> = Map();
    curvedParts.set("curved", curved);
    var rejected = false;
    try WeldProbeGeometry.of(curvedParts, ["curved"]) catch (_:Exception) rejected = true;
    check(rejected, "Unsupported curved geometry is rejected rather than silently omitted from visibility");
    curved.close();
    final root = AssemblyFrames.translation(0, -1700, 10);
    final uncertainty = WeldProbeParkingBounds(root, Vector(20, 20, 0), 2 * Math.PI / 180);
    final region = uncertainty.region(top, Vector(30, 0, 10));
    check(region.normalTravel < 1e-9, "Planar parking error does not invent vertical uncertainty");
    check(Math.max(region.halfU, region.halfV) > 70, "Parking yaw includes the CAD-derived chassis lever arm");
    check(!uncertainty.fits(top, Vector(30, 0, 10), 1), "A narrow patch cannot accept the full parking envelope");
    final noError = WeldProbeParkingBounds(root, Vector(), 0);
    check(noError.fits(top, Vector(30, 0, 10), 1),
      "A zero uncertainty envelope reduces to the nominal material patch");
    final samples = top.samples(9, 2);
    check(samples.length > 10, "Probe samples derive from actual face bounds");
    for (point in samples) check(top.contains(point, 2), "Every generated sample remains within its CAD patch");
    final clamp = PartRecordings.evaluate(b -> b.translate(b.block(10, 10, 20), 30, 0, 10));
    parts.set("clamp", clamp);
    geometry = WeldProbeGeometry.of(parts, ["plate"]);
    top = [for (face in geometry.faces) if (face.member == "plate" && face.normal.z > 0.9) face][0];
    check(!geometry.exposed(top, Vector(30, 0, 10), 30), "A mating clamp blocks a nominal probe ray");
    check(geometry.exposed(top, Vector(-30, 0, 10), 30), "An unobstructed probe ray stays usable");
    check(!geometry.exposedRegion(top, Vector(30, 15, 10), 12, 5, 30),
      "An off-centre clamp masks the uncertain region even when its centre ray is clear");
    check(geometry.exposedRegion(top, Vector(-30, 0, 10), 5, 5, 30), "A clear full approach region remains usable");
    for (face in geometry.faces) {
      if (face.member == "clamp") {
        check(!face.target,
          "Fixture geometry is not a registration target");
      }
    }
    clamp.close();
    pierced.close();

    final cell = MobileWelderCellFixture();
    final weldment = cell.weldment();
    final poses = cell.solvedPoses();
    final work = WeldProbeGeometry.findIn(cell, weldment, poses, ["table", "clamp"]);
    final useful = [for (face in work.faces) if (face.target) face];
    final savedFaces = work.contactFaces(0.001);
    materia.project.SceneContactRegistration.validate({
      frame: weldment.reference,
      nominal: AssemblyFrames.identity(),
      translation: [0.02, 0.02, 0.0],
      rotation: [0.0, 0.0, 2 * Math.PI / 180],
      measurementError: 0.00001,
      calibratedError: 0.000002,
      contactOffset: 0.0005,
      faces: savedFaces
    },
      [for (face in work.faces) face.member].concat([weldment.reference]));
    final reconstructed = WeldProbeGeometry.fromContactFaces(savedFaces, 0.001);
    check(reconstructed.faces.length == work.faces.length,
      "Saved nominal CAD faces preserve fixtures and registration targets");
    for (i in 0...work.faces.length) {
      final original = work.faces[i];
      final copy = reconstructed.faces[i];
      check(original.name() == copy.name() && original.target == copy.target
        && original.centre.subtract(copy.centre).length() < 1e-7 && original.chords.length == copy.chords.length,
        "Saved contact geometry preserves CAD identity, units and contours");
      for (point in original.samples(5, 1)) {
        check(copy.contains(point, 1),
          "Reconstructed contact geometry accepts the same CAD material samples");
      }
    }
    check(useful.length >= 12, "Actual mobile weldment supplies polygonal contact patches");
    final chassis = AssemblyFrames.translation(-500, -1700, 0);
    final envelope = WeldProbeParkingBounds(chassis, Vector(20, 20, 0), 2 * Math.PI / 180);
    final nominalInverse = AssemblyFrames.inverse(chassis);
    for (face in useful) {
      final p = face.centre;
      final bound = envelope.region(face, p);
      for (x in [-20.0, 20.0]) {
        for (y in [-20.0, 20.0]) {
          for (i in 0...17) {
            final angle = (i / 16 * 4 - 2) * Math.PI / 180;
            final error:AssemblyFrame = AssemblyFrame(x, y, 0, 0, 0, Math.sin(angle / 2),
              Math.cos(angle / 2));
            final changed = AssemblyFrames.compose(chassis, AssemblyFrames.compose(error, nominalInverse));
            final actual = AssemblyFrames.transformPoint(changed, p.x, p.y, p.z);
            final out = AssemblyFrames.transformVector(changed, face.normal.x, face.normal.y, face.normal.z);
            final outward = Vector(out.x, out.y, out.z);
            final at = Vector(actual.x, actual.y, actual.z);
            final travel = (face.offset() - face.normal.dot(at)) / face.normal.dot(outward);
            final delta = at.add(outward.scale(travel)).subtract(p);
            check(Math.abs(delta.dot(face.u)) <= bound.halfU + 1e-7
              && Math.abs(delta.dot(face.v)) <= bound.halfV + 1e-7 && Math.abs(travel) <= bound.normalTravel + 1e-7,
              "Continuous parking bounds enclose the displaced probe-plane intersection");
          }
        }
      }
    }
    final firstStages = WeldProbePatterns.stages(work, 3, [], envelope);
    check(WeldProbePatterns.stages(work, 3, [], envelope,
      {clearance: 3, divisions: 9, possible: (_, _, _) -> false}).length == 0,
      "A contact pattern cannot reuse points excluded by arm configuration screening");
    check(firstStages.length > 0, "Actual CAD supplies first-plane patterns under the complete parking envelope");
    for (stage in firstStages) {
      check(stage.points.length == 3, "First-plane patterns contain three contacts");
      check(stage.points[1].subtract(stage.points[0]).cross(stage.points[2].subtract(stage.points[0])).length() > 1,
        "First-plane contacts are noncollinear");
      for (point in stage.points) {
        check(envelope.fits(stage.face, point, 3),
          "Each first contact contains the full parking uncertainty");
      }
    }
    // Later stages use a measured feasible set, never a fabricated zero-error parking pose.
    final nominalWork = Transform3.from(Vec3(0.5, 1.7, 0), Quat.identity());
    final measuredEnvelope = ContactPoseEnvelope(nominalWork,
      Vec3(0.02, 0.02, 0),
      Vec3(0, 0, 2 * Math.PI / 180),
      0.00001);
    final parkingError = Transform3.from(Vec3(0.011, -0.014, 0), Quat.fromRollPitchYaw(0, 0, 0.025));
    final measuredWork = parkingError.inverse().compose(nominalWork);
    final measuredContacts:Array<PlaneContact> = [];
    final measuredNormals:Array<Vector> = [];
    for (count in [3, 2, 1]) {
      final provider = observedBounds(measuredEnvelope);
      final options = WeldProbePatterns.stages(work, count, measuredNormals, provider, {clearance: 3, divisions: 9});
      check(options.length > 0, 'Measured uncertainty permits a CAD-derived $count-contact stage');
      final stage = options[0];
      for (point in stage.points) {
        final bound = provider.region(stage.face, point);
        final normal = direction(stage.face.normal);
        final command = measuredEnvelope.estimate().transformPointVec(metres(point));
        final ray = measuredWork.inverse().rotation().rotate(measuredEnvelope.estimate().rotation().rotate(normal));
        final located = measuredWork.inverse().transformPointVec(command);
        final distance = (stage.face.offset() * 0.001 - normal.dot(located)) / normal.dot(ray);
        final delta = located.add(ray.scale(distance)).sub(metres(point));
        check(Math.abs(delta.dot(direction(stage.face.u))) * 1000 <= bound.halfU + 1e-6
          && Math.abs(delta.dot(direction(stage.face.v))) * 1000 <= bound.halfV + 1e-6
          && Math.abs(distance) * 1000 <= bound.normalTravel + 1e-6,
          "Measured CAD region encloses the physical probe intersection after recentering");
        measuredContacts.push(PlaneContact(normal,
          stage.face.offset() * 0.001,
          measuredWork.transformPointVec(metres(point))));
      }
      measuredNormals.push(stage.face.normal);
      measuredEnvelope.refine(measuredContacts, 4096, 32);
    }
    final measuredFit = ContactRegistration.fit(measuredContacts, nominalWork);
    check(measuredFit.accepted && measuredFit.rank == 6,
      "Measured-bound CAD stages yield a fully observable registration");
    final reduced = WeldProbeParkingBounds(chassis, Vector(), 0);
    final firstNormal = firstStages[0].face.normal;
    final secondStages = WeldProbePatterns.stages(work, 2, [firstNormal], reduced);
    check(secondStages.length > 0, "Independent second-plane patterns are available after uncertainty is reduced");
    for (stage in secondStages) {
      check(Math.abs(stage.points[1].subtract(stage.points[0]).dot(firstNormal.cross(stage.face.normal))) >= 3,
        "Second-plane contacts observe the remaining rotational component");
    }
    final tripleChecks = Map<String, Int>();
    final lazyTriples = WeldProbePatterns.stages(work,
      3, [], reduced, {clearance: 3,
      divisions: 9,
      possible: (face, _, _) -> {
        final prior = tripleChecks.get(face.name());
        tripleChecks.set(face.name(), prior == null ? 1 : prior + 1);
        return true;
      }
    });
    final geometricTriples = WeldProbePatterns.stages(work, 3, [], reduced, {clearance: 3, divisions: 9});
    check(lazyTriples.length == geometricTriples.length && lazyTriples.length > 0,
      "Lazy breadth selection retains every geometric three-contact stage");
    for (tested in tripleChecks) {
      check(tested >= 3 && tested <= 6,
        "Reachable broad patterns screen at most six unique ranked points per face");
    }
    for (index in 0...lazyTriples.length) {
      check(lazyTriples[index].face.name() == geometricTriples[index].face.name()
        && lazyTriples[index].score == geometricTriples[index].score,
        "Lazy breadth selection preserves stage scores and order");
      for (point in 0...3) {
        check(lazyTriples[index].points[point].subtract(geometricTriples[index].points[point]).length() < 1e-10,
          "Lazy breadth selection preserves each farthest-point choice");
      }
    }
    final screenedPoints = Map<String, Bool>();
    final repeatedScreenings = [0];
    final rejectedTriples = WeldProbePatterns.stages(work,
      3, [], reduced, {clearance: 3,
      divisions: 9,
      possible: (face, point, _) -> {
        final key = face.name() + ":" + point.x + ":" + point.y + ":" + point.z;
        if (screenedPoints.exists(key)) repeatedScreenings[0]++;
        screenedPoints.set(key, true);
        return false;
      }
    });
    check(rejectedTriples.length == 0 && screenedPoints.size() > 0 && repeatedScreenings[0] == 0,
      "Rejected lattice points are screened only once during farthest-point selection");
    final mixedScreenings = Map<String, Bool>();
    final mixedScreeningCount = [0];
    final mixedTriples = WeldProbePatterns.stages(work,
      3, [], reduced, {clearance: 3,
      divisions: 9,
      possible: (face, point, _) -> {
        final key = face.name() + ":" + point.x + ":" + point.y + ":" + point.z;
        final reachable = mixedScreeningCount[0]++ % 3 != 0;
        mixedScreenings.set(key, reachable);
        return reachable;
      }
    });
    check(mixedTriples.length > 0, "Mixed reachability still yields a checked three-contact stage");
    for (stage in mixedTriples) {
      for (point in stage.points) {
        final key = stage.face.name() + ":" + point.x + ":" + point.y + ":" + point.z;
        check(mixedScreenings.exists(key) && mixedScreenings.get(key) == true,
          "Three-contact stages contain only points whose own reachability check passed");
      }
    }
    final oneFaceChecks = [0];
    final oneFace = WeldProbePatterns.stages(work, 3, [], reduced, {clearance: 3,
      divisions: 9,
      possible: (face, _, _) -> {
        oneFaceChecks[0]++;
        check(face == geometricTriples[0].face, "Single-face screening never solves unused faces");
        return true;
      },
        onlyFace: geometricTriples[0].face});
    check(oneFace.length == 1
      && oneFace[0].score == geometricTriples[0].score && oneFaceChecks[0] >= 3 && oneFaceChecks[0] <= 6,
      "Demand-driven screening preserves the selected geometric stage");
    final pairChecks = Map<String, Int>();
    final directPairs = WeldProbePatterns.stages(work,
      2, [firstNormal], reduced, {clearance: 3,
      divisions: 9,
      possible: (face, _, _) -> {
        final prior = pairChecks.get(face.name());
        pairChecks.set(face.name(), prior == null ? 1 : prior + 1);
        return true;
      }
    });
    final unfilteredPairs = WeldProbePatterns.stages(work, 2, [firstNormal], reduced, {clearance: 3, divisions: 9});
    check(directPairs.length > 0, "Reachable extrema yield second-plane stages");
    for (tested in pairChecks) {
      check(tested >= 2 && tested <= 4,
        "Two-contact selection screens only a bounded set of reachable extrema");
    }
    final pairsPerFace = Map<String, Int>();
    for (pair in directPairs) {
      final prior = pairsPerFace.get(pair.face.name());
      pairsPerFace.set(pair.face.name(), prior == null ? 1 : prior + 1);
    }
    var hasAlternative = false;
    for (count in pairsPerFace) {
      if (count > 1 && count <= 4) hasAlternative = true;
    }
    check(hasAlternative, "A face retains bounded alternate two-contact patterns after its widest pair");
    for (index in 0...directPairs.length) {
      check(directPairs[index].face.name() == unfilteredPairs[index].face.name()
        && directPairs[index].score == unfilteredPairs[index].score
        && directPairs[index].points[0].subtract(unfilteredPairs[index].points[0]).length() < 1e-10
        && directPairs[index].points[1].subtract(unfilteredPairs[index].points[1]).length() < 1e-10,
        "Lazy extrema retain the broadest pair and stage ordering");
    }
    final rejectedExtrema = Map<String, Bool>();
    final alternativePairs = WeldProbePatterns.stages(work,
      2, [firstNormal], reduced, {clearance: 3,
      divisions: 9,
      possible: (face, _, _) -> {
        if (rejectedExtrema.exists(face.name())) return true;
        rejectedExtrema.set(face.name(), true);
        return false;
      }
    });
    check(alternativePairs.length > 0 && alternativePairs.length <= directPairs.length,
      "An unreachable extreme still permits a bounded alternate reachable pair");
    check(WeldProbePatterns.stages(work, 2, [firstNormal], reduced, {
      clearance: 3,
      divisions: 9,
      possible: (_, _, _) -> false
    }).length == 0,
      "An entirely unreachable second plane is rejected");
    final thirdStages = WeldProbePatterns.stages(work, 1, [firstNormal, secondStages[0].face.normal], reduced);
    check(thirdStages.length > 0, "Third-plane candidates complete the independent three-plane basis");
    final screenings = [0];
    final nearestStages = WeldProbePatterns.stages(work, 1, [firstNormal, secondStages[0].face.normal], reduced,
      {clearance: 3,
      divisions: 9,
      possible: (_, _, _) -> {
        screenings[0]++;
        return true;
      }
    });
    final unscreenedStages = WeldProbePatterns.stages(work, 1, [firstNormal, secondStages[0].face.normal], reduced,
      {clearance: 3, divisions: 9});
    check(screenings[0] == nearestStages.length
      && nearestStages.length >= unscreenedStages.length && nearestStages.length <= unscreenedStages.length * 8,
      "Single-contact selection screens a bounded spread on every eligible face");
    for (stage in unscreenedStages) {
      var nearest = false;
      for (candidate in nearestStages) {
        if (candidate.face == stage.face
          && candidate.points[0].subtract(stage.points[0]).length() < 1e-10) {
          nearest = true;
        }
      }
      check(nearest, "Bounded single-contact screening retains the geometric nearest point");
    }
    final previousDistance = Map<String, Float>();
    final afterRejection = WeldProbePatterns.stages(work, 1, [firstNormal, secondStages[0].face.normal], reduced,
      {clearance: 3,
      divisions: 9,
      possible: (face, point, _) -> {
        final delta = point.subtract(face.centre), square = delta.dot(delta);
        final prior = previousDistance.get(face.name());
        previousDistance.set(face.name(), square);
        if (prior == null) return false;
        check(square >= prior, "Single-contact screen samples move outward across the face");
        return true;
      }
    });
    check(afterRejection.length == nearestStages.length,
      "Bounded single-contact alternatives remain available after screen misses");
    final missed = [0];
    final screenMisses = WeldProbePatterns.stages(work, 1, [firstNormal, secondStages[0].face.normal], reduced,
      {clearance: 3,
      divisions: 9,
      possible: (_, _, _) -> {
        missed[0]++;
        return false;
      }
    });
    check(screenMisses.length > 0 && missed[0] == screenMisses.length
      && screenMisses.length <= unscreenedStages.length * 8,
      "Screen misses retain only a bounded set of CAD candidates for full checked planning");
    for (stage in thirdStages) {
      check(Math.abs(firstNormal.cross(secondStages[0].face.normal).dot(stage.face.normal))
        > 1e-3,
        "Third-plane normals observe the remaining translation");
    }
    final actual = Transform3.from(Vec3(0.02, -0.02, 0), Quat.fromRollPitchYaw(0, 0, 2 * Math.PI / 180));
    final observations:Array<PlaneContact> = [];
    for (stage in [firstStages[0], secondStages[0], thirdStages[0]]) {
      for (point in stage.points) {
        final normal = stage.face.normal;
        observations.push(PlaneContact(Vec3(normal.x, normal.y, normal.z),
          stage.face.offset() * 0.001,
          actual.transformPointVec(Vec3(point.x * 0.001, point.y * 0.001, point.z * 0.001))));
      }
    }
    final fitted = ContactRegistration.fit(observations, Transform3.identity());
    check(fitted.accepted && fitted.rank == 6, "The CAD-selected 3-2-1 contacts observe all six rigid pose components");
    final testPoint = Vec3(0.4, -0.1, 0.05);
    check(fitted.require().transformPointVec(testPoint).sub(actual.transformPointVec(testPoint)).norm() < 1e-7,
      "CAD-selected contact constraints recover a displaced rigid work frame");
    var exposed = 0;
    for (face in useful) {
      for (point in face.samples(5, 1)) {
        if (work.exposed(face, point, 100)) exposed++;
      }
    }
    check(exposed > 20, "The actual workpiece has exposed CAD-derived contact samples");
    final displaced:Map<String, AssemblyFrame> = Map();
    final shift:AssemblyFrame = AssemblyFrame(12, -8, 3, 0, 0, Math.sin(0.3 / 2),
      Math.cos(0.3 / 2));
    for (id => value in poses) displaced.set(id, AssemblyFrames.compose(shift, value));
    final moved = WeldProbeGeometry.findIn(cell, weldment, displaced, ["table", "clamp"]);
    check(moved.faces.length == work.faces.length, "Global displacement preserves contact-patch count");
    for (i in 0...work.faces.length) {
      check(moved.faces[i].name() == work.faces[i].name(), "CAD face identity is deterministic");
      check(moved.faces[i].centre.subtract(work.faces[i].centre).length() < 1e-7,
        "Registration geometry remains in the nominal weldment reference frame");
    }
    println('Weld probe CAD geometry: $checks assertions passed, $exposed exposed samples');
  }
}
