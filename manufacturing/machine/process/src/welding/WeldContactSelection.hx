package materia.machine.process.welding;

import materia.cad.modeling.Vector;
import materia.machine.welding.WeldProbeGeometry;
import materia.machine.welding.WeldProbeGeometry.WeldProbeFace;
import materia.machine.welding.WeldProbeParkingBounds.WeldProbeRegionBounds;
import materia.machine.welding.WeldProbePatterns;
import materia.machine.welding.WeldProbePatterns.WeldProbeStage;
import materia.machine.welding.WeldProbeUncertainty;
import materia.machine.welding.WeldProbeUncertainty.WeldProbeObservedBounds;
import materia.project.SceneContactRegistration.SceneContactWork;
import materia.process.ContactProbeRunner;
import materia.process.ContactProbeRunner.ContactProbeRequest;
import materia.process.ProbeMotionPlanner;
import materia.process.ProbePosePlanner;
import materia.process.perception.ContactPoseEnvelope;
import materia.process.perception.ContactRegistrationPrecision;
import materia.process.perception.ContactRegistrationSequence;
import materia.process.perception.ContactRegistrationSequence.ContactRegistrationStage;
import materia.spatial.Transform3;
import materia.spatial.Vec3;
import std.bytes.BytesBuffer;

/** Bridge saved nominal CAD patches to measured registration and checked arm probe preparation. */
class WeldContactSelection {
  /** Small reserve above the standard 3 mm air-clearance minimum. */
  static inline final PROBE_AIR_STANDOFF = 0.0032;
  static inline final PROBE_PATCH_CLEARANCE_MM = 3.0;
  final geometry:WeldProbeGeometry;
  final prepare:ProbePosePlanner;
  final precision:ContactRegistrationPrecision;
  final contactToolPrefix:Null<String>;
  public function new(final job:SceneContactWork,
      planner:ProbeMotionPlanner,
      final positions:() -> Array<Float>,
      ?contactToolOccurrence:String,
      ?contactToolMember:String) {
    if (job == null
      || planner == null || positions == null) {
      throw "Contact selection needs a saved CAD job and observed arm joints";
    }
    var toolPrefix:Null<String> = contactToolMember;
    if (toolPrefix != null && toolPrefix == "") throw "Contact selection needs a non-empty exact CAD tool member";
    if (toolPrefix == null && contactToolOccurrence != null) {
      final split = contactToolOccurrence.splitOnceLast("/");
      if (split == null || split.before == "" || split.after == "")
        throw "Contact selection needs a tool connector occurrence below its collision body";
      toolPrefix = split.before;
    }
    contactToolPrefix = toolPrefix;
    geometry = WeldProbeGeometry.fromContactFaces(job.faces, 0.001);
    precision = ContactRegistrationPrecision([for (face in geometry.faces) if (face.target)
      for (edge in face.chords) for (point in edge) metres(point)]);
    prepare = ProbePosePlanner(planner);
  }
  static function metres(point:Vector):Vec3 return Vec3(point.x * 0.001, point.y * 0.001, point.z * 0.001);
  static function direction(point:Vector):Vec3 return Vec3(point.x, point.y, point.z);

  public function sequence(nominalRootWork:Transform3):ContactRegistrationSequence {
    final envelope = ContactPoseEnvelope(nominalRootWork,
      Vec3.fromArray(job.translation),
      Vec3.fromArray(job.rotation),
      job.measurementError);
    final savedStart = positions().copy();
    return ContactRegistrationSequence(envelope,
      (count, normals, current) -> selectFromEntries(count, normals, current, savedStart));
  }

  function screen(estimate:Transform3, start:Array<Float>,
      discover:Bool, lifts:Map<String, Float>):(WeldProbeFace, Vector, WeldProbeRegionBounds) -> Bool {
    if (discover) {
      // Screen nearby points with one inexpensive free-roll branch. Full
      // branch search and its motion/corridor proof belong to selected probes.
      return (face, point, bounds) -> {
        final lift = prepare.checkedApproachLift(estimate.transformPointVec(metres(point)),
          estimate.rotation().rotate(direction(face.normal)),
          bounds.normalTravel * 0.001,
          start,
          0.04,
          PROBE_AIR_STANDOFF);
        if (lift == null) return false;
        lifts.set(pointKey(geometry.faces.indexOf(face), point), lift);
        return true;
      };
    }
    return (face, point, bounds) -> {
      final lift = prepare.observedApproachLift(estimate.transformPointVec(metres(point)),
        estimate.rotation().rotate(direction(face.normal)),
        bounds.normalTravel * 0.001,
        start,
        0.01,
        PROBE_AIR_STANDOFF);
      if (lift == null) return false;
      lifts.set(pointKey(geometry.faces.indexOf(face), point), lift);
      return true;
    };
  }

  function bounds(envelope:ContactPoseEnvelope, estimate:Transform3):WeldProbeUncertainty {
    final regions = Map<String, WeldProbeRegionBounds>();
    return WeldProbeObservedBounds((face, point) -> {
      final key = pointKey(geometry.faces.indexOf(face), point);
      final cached = regions.get(key);
      if (cached != null) return cached;
      final observed = envelope.region(metres(point),
        direction(face.normal),
        direction(face.u),
        direction(face.v),
        estimate);
      final result = WeldProbeRegionBounds(observed.halfU * 1000,
        observed.halfV * 1000,
        observed.normalTravel * 1000,
        observed.tiltU,
        observed.tiltV);
      regions.set(key, result);
      return result;
    });
  }

  /** Plan from the measured terminal posture first, then a checked return to the saved start. */
  function selectFromEntries(count:Int,
      normals:Array<Vec3>, envelope:ContactPoseEnvelope, savedStart:Array<Float>):ContactRegistrationStage {
    final observed = positions();
    final entries = [observed];
    if (!sameJoints(observed, savedStart)) entries.push(savedStart.copy());
    final reasons:Array<String> = [];
    for (entry in entries) {
      try {
        if (!sameJoints(entry, observed)) prepare.motion.approachJoints(entry, observed);
        final stage = select(count, normals, envelope, entry);
        return ContactRegistrationStage(stage.normal, stage.offset, stage.probes, entry);
      } catch (error:Exception) reasons.push('$error');
    }
    throw 'No checked $count-contact stage from the measured posture or saved start: ${reasons.join("; ")}';
  }

  static function sameJoints(a:Array<Float>, b:Array<Float>):Bool {
    if (a == null || b == null || a.length != b.length) return false;
    for (i in 0...a.length) {
      if (Math.abs(a[i] - b[i]) > 1e-9) return false;
    }
    return true;
  }

  function select(count:Int,
      normals:Array<Vec3>, envelope:ContactPoseEnvelope, start:Array<Float>):ContactRegistrationStage {
    final estimate = envelope.estimate();
    final toolRadiusMm = contactToolPrefix
      == null ? 0.0 : materia.process.tool.ToolContactProfile.FRONT_RADIUS_METERS * 1000.0;
    // The envelope cannot change during this synchronous selection. Reuse exact
    // face/point bounds across ranking, reach screens and lattice refinement.
    final provider = bounds(envelope, estimate);
    final reasons:Array<String> = [];
    final reported = Map<String, Bool>();
    // At each resolution, try observed continuation before global discovery.
    // Geometric ranking is cheap; exact preparation proves each selected probe.
    for (divisions in [9, 17, 33]) {
      for (discover in [false, true]) {
        final previous = [for (normal in normals) Vector(normal.x, normal.y, normal.z)];
        final screenedLifts = Map<String, Float>();
        final possible = count == 2 ? screen(estimate, start, discover, screenedLifts) : null;
        final geometric = WeldProbePatterns.stages(geometry,
          count,
          previous,
          provider,
          {
            clearance: PROBE_PATCH_CLEARANCE_MM,
            divisions: divisions,
            possible: possible,
            approachClearance: toolRadiusMm
          });
        // Rank by geometric observability, then prove one face at a time.
        for (candidate in geometric) {
          var stages:Array<WeldProbeStage> = [candidate];
          if (count == 3) {
            // A geometrically broad triangle can include unreachable corners.
            // Rank a reachable triangle on this face first; the complete motion
            // proof still decides, and retains the geometric pattern as a fallback.
            final screened = WeldProbePatterns.stages(geometry,
              count,
              previous,
              provider,
              {
                clearance: PROBE_PATCH_CLEARANCE_MM,
                divisions: divisions,
                possible: screen(estimate, start, discover, screenedLifts),
                onlyFace: candidate.face,
                approachClearance: toolRadiusMm
              });
            final patterns = [for (pattern in screened) if (!samePattern(pattern, candidate)) pattern];
            patterns.push(candidate);
            stages = [];
            // The same observable triangle can leave the arm in very different
            // terminal postures depending on contact order. Try alternate orders
            // before moving on to another CAD face.
            final orders:Array<Array<Int>> = [[0, 2, 1], [1, 2, 0], [2, 1, 0]];
            for (pattern in patterns) {
              stages.push(pattern);
              final points = pattern.points;
              for (order in orders) {
                stages.push(WeldProbeStage(pattern.face,
                  [points[order[0]], points[order[1]], points[order[2]]],
                  pattern.approach,
                  pattern.score));
              }
            }
          }
          if (count == 1) {
            // Prove a bounded number of screen-positive points first. A failed screen is
            // only a ranking signal, so retain the geometric centre as a full-proof fallback.
            final screened = WeldProbePatterns.stages(geometry,
              count,
              previous,
              provider,
              {
                clearance: PROBE_PATCH_CLEARANCE_MM,
                divisions: divisions,
                possible: screen(estimate, start, discover, screenedLifts),
                onlyFace: candidate.face,
                approachClearance: toolRadiusMm
              });
            // The endpoint screen only ranks candidates; a checked route can still
            // reject the closest points. Try the full finite spread (at most eight
            // samples per face) before declaring that this plane has no reachable
            // contact, especially after live measurements shift the pose estimate.
            stages = [for (stage in screened) if (stage.screenPassed) stage];
            var geometricCovered = false;
            for (stage in stages) {
              if (samePattern(stage, candidate)) geometricCovered = true;
            }
            if (!geometricCovered) stages.push(candidate);
          }
          for (stage in stages) {
            try {
              final probes:Array<ContactProbeRequest> = [];
              final normal = direction(stage.face.normal);
              final error = precision.contactError([for (point in stage.points) metres(point)],
                normal,
                normals,
                job.measurementError);
              var from = start;
              for (point in stage.points) {
                final bounds = provider.region(stage.face, point);
                final rootPoint = estimate.transformPointVec(metres(point));
                final rootNormal = estimate.rotation().rotate(normal);
                final screenedLift = screenedLifts.get(pointKey(geometry.faces.indexOf(stage.face), point));
                final initialLift = screenedLift ?? 0.0;
                final poseOptions = {
                  airMargin: PROBE_AIR_STANDOFF,
                  rolls: 16,
                  initialLift: initialLift
                };
                final checked = discover ? prepare.prepare(rootPoint,
                  rootNormal,
                  bounds.normalTravel * 0.001,
                  from,
                  job.contactOffset,
                  poseOptions) : prepare.prepareObserved(rootPoint,
                  rootNormal,
                  bounds.normalTravel * 0.001,
                  from,
                  job.contactOffset,
                  poseOptions);
                final denominator = rootNormal.dot(checked.direction);
                if (Math.abs(denominator) < 1e-8) throw "Prepared sensing ray is tangent to its selected CAD plane";
                final planeTravel = rootNormal.dot(rootPoint.sub(checked.approach.translation())) / denominator;
                if (!Math.isFinite(planeTravel) || planeTravel <= 0 || planeTravel
                  > checked.distance + 1e-8) {
                  throw "Selected CAD contact plane lies outside its checked sensing corridor";
                }
                // A displaced surface can trigger touch before the nominal CAD plane.
                // Prove static clearance only up to the earliest possible touch;
                // measured sensing and its checked braking path own the remaining
                // interval. Stop the static sweep outside the tool's contact margin;
                // the runtime opens the named target window when that margin is reached.
                final checkedTravel = checked.precontactDistance(planeTravel,
                  bounds.normalTravel * 0.001) - materia.robot.collision.CollisionClearance.CONTACT_MARGIN;
                if (!(checkedTravel
                  > 0)) {
                  throw "Probe approach has no static clearance interval before its named contact window";
                }
                final approachJoints = checked.approachJoints;
                if (approachJoints == null) throw "Probe approach is missing joint configuration";
                final blocked = prepare.motion.sensingCorridorViolation(approachJoints,
                  checked.direction,
                  checkedTravel);
                if (blocked != null) {
                  throw 'Probe sensing corridor is blocked: ${blocked.a} against ${blocked.b}, '
                    + '${blocked.distance} m < ${blocked.required} m';
                }
                var request = checked.withPrecision(error, job.calibratedError, ContactProbeRunner.SEARCH_AGE_SECONDS);
                if (contactToolPrefix != null)
                  request = request.withContactWindow(contactToolPrefix, stage.face.member);
                probes.push(request);
                // Retreat restores this proved configuration before the next search begins.
                from = approachJoints;
              }
              return ContactRegistrationStage(normal, stage.face.offset() * 0.001, probes);
            } catch (error:Exception) {
              final key = stage.face.name() + (discover ? ":global" : ":observed");
              if (!reported.exists(key)) {
                reported.set(key, true);
                reasons.push('${stage.face.name()}: ${error}');
              }
            }
          }
        }
      }
    }
    throw reasons.length == 0
      ? 'No CAD patch contains the measured uncertainty with reachable clear configurations for $count contact probes'
      : 'No checked reachable $count-contact CAD stage: ${reasons.join("; ")}';
  }

  static function samePattern(a:WeldProbeStage, b:WeldProbeStage):Bool {
    if (a.face != b.face || a.points.length != b.points.length) return false;
    for (i in 0...a.points.length) {
      if (a.points[i].subtract(b.points[i]).length() > 1e-8) return false;
    }
    return true;
  }

  static function pointKey(face:Int, point:Vector):String {
    final output = BytesBuffer();
    output.addDouble(point.x);
    output.addDouble(point.y);
    output.addDouble(point.z);
    final bytes = output.getBytes();
    var result = face + ":";
    for (i in 0...24) result += bytes.get(i) + ":";
    return result;
  }
}
