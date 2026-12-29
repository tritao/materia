package materia.motion.robot;

import materia.motion.kinematics.PathRequest;
import materia.motion.kinematics.SixAxisConfiguration;
import materia.motion.path.OrientationPolicy;
import materia.motion.path.PoseMath;
import materia.motion.robot.CartesianCandidateSampler.LatticeCandidate;
import materia.motion.robot.ExternalAxisGrid.ExternalAxisRange;
import materia.robot.manipulation.KinematicGroup;
import materia.spatial.Transform3;

/** Candidate ladder construction; discrete selection and timing are separate. */
class CandidateProblem {
  public final request:PathRequest;
  public final family:String;
  public final diagnostic:Null<String>;
  public final samples:Array<CandidateLayer>;
  public final externalJoints:Array<Int>;
  public final pinnedStart:Bool;
  /** Hard branch/lift constraint, also applied to refinement re-solves. */
  public final configuration:Null<SixAxisConfiguration>;
  public final rollCount:Int;
  public final tiltCount:Int;
  public final azimuthCount:Int;
  /**
   * Lattice cells a same-branch ladder edge may move per sample, per external
   * coordinate and for roll, tilt and azimuth. They follow from the joint jumps
   * the search already enforces, so the lattice never excludes a pair the exact
   * jump check would accept:
   * - an external coordinate is a joint: its value moves at most its jump,
   *   plus any shift of a per-sample range between the two samples;
   * - two configurations within their jumps differ in tool orientation by at
   *   most the sum of the revolute jumps, because composed rotations add at
   *   most their angles; each orientation cell's rotation divides that budget.
   */
  public final externalRadius:Array<Int>;
  /** Each sample's lattice cell per external coordinate; zero where it holds. */
  public final externalCells:Array<Array<Float>>;
  public final rollRadius:Int;
  public final tiltRadius:Int;
  public final azimuthRadius:Int;

  /**
   * Where the redundancy goes if the path is followed with the least
   * weighted, time-like joint motion: a weighted damped least-squares
   * continuation from the start, solving only the task's hard rows. A grid
   * fixed in joint space makes a smoothly moving external axis a staircase,
   * which the arm would absorb at every step. Centring each sample's external
   * grids here makes one grid index a smooth motion, so the grid only
   * measures departures from it.
   */
  static function continuation(group:KinematicGroup,
      request:PathRequest,
      start:Array<Float>,
      weights:Null<Array<Float>>,
      pinned:Bool):Array<Array<Float>> {
    final n = start.length;
    final q = start.copy();
    final result:Array<Array<Float>> = [];
    final columns = [for (j in 0...n) j];
    // Columns in time units: a cheap axis is a long lever.
    final scale = [for (j in 0...n) request.velocity[j] / Math.max(1e-3, weights == null ? 1.0 : weights[j])];
    for (i in 0...request.poses.length) {
      final target = request.poses[i];
      final goal = materia.spatial.Quat(target.qx, target.qy, target.qz, target.qw);
      // A pinned start anchors the first grid itself, so it is on it. A free
      // start's first pose is solved fully, so the anchors are continuous
      // from the first sample: lattices only align across samples whose
      // anchors move less than a joint jump.
      if (i > 0 || !pinned) {
        for (_ in 0...(i == 0 ? 100 : 20)) {
          final actual = group.tcpPose(q);
          final p = actual.translation();
          final r = actual.rotation();
          final error = goal.multiply(r.conjugate());
          final sign = error.w < 0 ? -1.0 : 1.0;
          final length = Math.sqrt(error.x * error.x + error.y * error.y + error.z * error.z);
          final factor = length > 1e-12 ? sign * 2 * Math.atan2(length, sign * error.w) / length : 2.0;
          final residual = [
            target.x - p.x,
            target.y - p.y,
            target.z - p.z,
            factor * error.x,
            factor * error.y,
            factor * error.z
          ];
          final rows = ToolFreedom.twistRows(actual, request.freedoms[i]);
          final jacobian = group.tcpJacobian(q);
          final reduced:Array<Float> = [];
          final task:Array<Float> = [];
          for (row in rows) {
            var value = 0.0;
            for (a in 0...6) value += row[a] * residual[a];
            task.push(value);
            for (j in 0...n) {
              var c = 0.0;
              for (a in 0...6) c += row[a] * jacobian[a * n + j];
              reduced.push(c * scale[j]);
            }
          }
          final step = materia.kinematics.LinearAlgebra.dampedRowStep(reduced, rows.length, n, columns, task, 1e-3);
          if (step == null) break;
          var moved = 0.0;
          for (j in 0...n) {
            final delta = Math.max(-request.maxJump[j], Math.min(request.maxJump[j], step[j] * scale[j]));
            final limits = group.group.limitsOf(j);
            q[j] += delta;
            if (limits.lower < limits.upper) q[j] = Math.max(limits.lower, Math.min(limits.upper, q[j]));
            moved = Math.max(moved, Math.abs(delta));
          }
          if (moved < 1e-9) break;
        }
      }
      result.push(q.copy());
    }
    return result;
  }

  /** A pose's spin about the target's lattice centre tool axis; null at an antipodal axis. */
  static function spinOf(target:Transform3, freedom:OrientationPolicy, predicted:Transform3):Null<Float> {
    final centre = OrientationLattice.centre(target, freedom);
    final relative = materia.spatial.Quat(centre.qx, centre.qy, centre.qz, centre.qw).conjugate()
      .multiply(materia.spatial.Quat(predicted.qx, predicted.qy, predicted.qz, predicted.qw));
    return relative.z * relative.z + relative.w * relative.w < 1e-20 ? null : 2 * Math.atan2(relative.z, relative.w);
  }

  /** The authored target turned about its own tool axis, which keeps a hard axis exactly. */
  static function spun(target:Transform3, spin:Float):Transform3 {
    final turned = materia.spatial.Quat(target.qx, target.qy, target.qz, target.qw)
      .multiply(materia.spatial.Quat.fromAxisAngle(materia.spatial.Vec3(0, 0, 1), spin));
    return Transform3(target.x, target.y, target.z, turned.x, turned.y, turned.z, turned.w);
  }

  /** `ranges`, plus a full-range grid around `seed` for every external axis it leaves out. */
  static function searchedRanges(group:KinematicGroup,
      ranges:Array<ExternalAxisRange>,
      seed:Array<Float>,
      jump:Array<Float>):Array<ExternalAxisRange> {
    final result = ranges.copy();
    for (joint in 0...group.group.count()) {
      if (group.external[joint]) {
        var named = false;
        for (range in ranges) {
          if (range.joint == joint) named = true;
        }
        if (named) continue;
        final limits = group.group.limitsOf(joint);
        var lower = limits.lower;
        var upper = limits.upper;
        if (!(lower < upper) || !Math.isFinite(lower) || !Math.isFinite(upper)) {
          final type = group.robot.joints[group.jointIndices()[joint]].type;
          if (type != materia.robot.model.JointType.Revolute && type != materia.robot.model.JointType.Continuous)
            throw 'External axis $joint has no finite planning range to search';
          lower = seed[joint] - Math.PI;
          upper = seed[joint] + Math.PI;
        }
        // Anchor the grid at the seed, half a jump apart; the first sample's
        // seed is the start, so a pinned start is a lattice point. The limits
        // bound it.
        final step = jump[joint] * 0.5;
        final from = seed[joint];
        var below = Math.floor((from - lower) / step + 1e-9);
        var above = Math.floor((upper - from) / step + 1e-9);
        if (below < 0) below = 0;
        if (above < 0) above = 0;
        result.push(below + above == 0 ? ExternalAxisRange(joint, from, from, 1) : ExternalAxisRange(joint,
          from - below * step, from + above * step, below + above + 1));
      }
    }
    return result;
  }

  /** Conservative forward reachability bounds. A state outside any joint's
   * predecessor envelope cannot belong to a legal complete route. */
  public function pruneUnreachableBounds():Void {
    for (index in 1...samples.length) {
      final previous = samples[index - 1].candidates;
      if (previous.length == 0) continue;
      final lower = previous[0].q.copy();
      final upper = lower.copy();
      for (candidate in previous) {
        for (joint in 0...lower.length) {
          lower[joint] = Math.min(lower[joint], candidate.q[joint]);
          upper[joint] = Math.max(upper[joint], candidate.q[joint]);
        }
      }
      final layer = samples[index].candidates;
      var retained = 0;
      for (candidate in layer) {
        var legal = true;
        for (joint in 0...lower.length) {
          if (candidate.q[joint] < lower[joint] - request.maxJump[joint] - 1e-12
            || candidate.q[joint] > upper[joint] + request.maxJump[joint] + 1e-12) {
            legal = false;
          }
        }
        if (legal) layer[retained++] = candidate;
      }
      layer.truncate(retained);
    }
  }

  /** `weights` are the search's joint motion weights; searched external grids
   * follow them. `spinPreference` gives the preferred tool orientation at a
   * target, which centres a free spin's lattice. */
  public function new(group:KinematicGroup,
      request:PathRequest,
      ?options:CandidateSamplingOptions,
      boundedConstruction:Bool = false,
      ?weights:Array<Float>,
      ?spinPreference:(Transform3) -> Null<Transform3>) {
    if (group == null || request == null || request.startQ.length
      != group.group.count()) {
      throw "Candidate problem requires a group and complete path request";
    }
    final planningStart = ExternalAxisGrid.normalizeSeed(group, request.startQ);
    final settings = options ?? CandidateSamplingOptions();
    this.request = request;
    this.pinnedStart = settings.pinStart;
    this.configuration = settings.configuration;
    rollCount = settings.rollCount;
    tiltCount = settings.tiltRings + 1;
    azimuthCount = settings.azimuthCount;
    for (i in 0...request.distances.length) {
      if (!Math.isFinite(request.distances[i])
        || request.distances[i] < 0 || (i > 0 && request.distances[i] <= request.distances[i - 1])
        || request.poses[i] == null) {
        throw "Candidate path samples require increasing finite distances and poses";
      }
    }
    for (i in 0...request.startQ.length) {
      if (!Math.isFinite(request.startQ[i])
        || !Math.isFinite(request.maxJump[i]) || request.maxJump[i] <= 0 || !Math.isFinite(request.velocity[i])
        || request.velocity[i] <= 0) {
        throw "Candidate path requires finite joints and positive jump/speed limits";
      }
    }
    final backend = BranchIk.of(group, request.tolerance);
    family = backend.family();
    externalJoints = (backend is CartesianAnalyticIk)
      ? [] : [for (i in 0...group.group.count()) if (group.external[i]) i];
    final fallback = backend as? NumericBranchIk;
    diagnostic = fallback?.diagnostic;
    final cart:Null<CartesianCandidateSampler> = (backend is CartesianAnalyticIk)
      ? CartesianCandidateSampler(group) : null;
    final serial:Null<SerialCandidateSampler> = (cart == null
      && fallback == null) ? SerialCandidateSampler(group) : null;
    final profile = (#if wasm (null:Null<String>) #else std.process.Environment.variable("PROCESS_PATH_PROFILE") #end)
      == "1";
    final began = profile ? std.time.Clock.unixTime() : 0.0;
    var lastReport = began;
    final queriesBefore = profile ? group.numericSolveCount() : 0;
    var totalCandidates = 0;
    if (profile) {
      println("PROCESS_PATH_BUILD_START "
        + std.json.Json.print(std.json.JsonValue.Object(std.json.JsonObject.of([
          std.json.JsonField("family", std.json.JsonValue.Text(family)),
          std.json.JsonField("diagnostic",
            diagnostic == null ? std.json.JsonValue.Null : std.json.JsonValue.Text(diagnostic)),
          std.json.JsonField("samples", std.json.JsonValue.Integer(std.Int64.ofInt(request.poses.length))),
          std.json.JsonField("externalAxes", std.json.JsonValue.Integer(std.Int64.ofInt(externalJoints.length))),
          std.json.JsonField("pinnedStart", std.json.JsonValue.Bool(pinnedStart)),
          std.json.JsonField("configuration",
            settings.configuration == null
            ? std.json.JsonValue.Null : std.json.JsonValue.Text(settings.configuration.label()))
        ]))));
    }
    samples = [];
    externalCells = [];
    final radius = [for (_ in externalJoints) 1];
    var previousCells:Null<Array<ExternalSpacing>> = null;
    final maxPoints = [for (_ in externalJoints) 1];
    var firstRing = Math.POSITIVE_INFINITY;
    var wideCone = false;
    final initialPose = backend.forward(planningStart);
    var neighbours = [planningStart.copy()];
    final searched = settings.searchExternals && externalJoints.length > 0;
    final anchors = searched ? continuation(group, request, planningStart, weights, settings.pinStart) : null;
    for (index in 0...request.poses.length) {
      final target = request.poses[index];
      final freedom = request.freedoms[index];
      final rule = settings.externalRule;
      var ranges = rule == null ? settings.externalRanges : rule(index, request.distances[index], target);
      if (ranges == null) throw "External rule must return ranges for every sample";
      if (anchors != null && searched) ranges = searchedRanges(group, ranges, anchors[index], request.maxJump);
      final cells = [for (joint in externalJoints) ExternalSpacing.of(joint, ranges, planningStart)];
      for (e in 0...cells.length) {
        if (cells[e].points > maxPoints[e]) maxPoints[e] = cells[e].points;
        if (previousCells != null) {
          final r = cells[e].radiusFrom(previousCells[e], request.maxJump[externalJoints[e]]);
          if (r > radius[e]) radius[e] = r;
        }
      }
      previousCells = cells;
      externalCells.push([for (cell in cells) cell.cell]);
      switch freedom {
        case Cone(_, half):
          firstRing = Math.min(firstRing, half / settings.tiltRings);
          if (half > Math.PI / 2) wideCone = true;
        case Free:
          firstRing = Math.min(firstRing, Math.PI / settings.tiltRings);
          wideCone = true;
        default:
      }
      // Authored rotations inside the task's freedom remain available for
      // state costs. A fully free rotation lattice covers SO(3) in the
      // start's frame throughout the path.
      var samplingTarget = switch freedom {
        case Free:
          Transform3(target.x,
            target.y,
            target.z,
            initialPose.qx,
            initialPose.qy,
            initialPose.qz,
            initialPose.qw);
        // A free spin about a hard tool axis is centred on the preferred
        // spin: the process states where it wants the tool, and the lattice
        // measures departures from that. Without one, the authored spin.
        case FreeAboutTool | Cone(_, _) if (spinPreference != null):
          final preferred = spinPreference(target);
          final spin = preferred == null ? null : spinOf(target, freedom, preferred);
          spin == null ? target : spun(target, spin);
        default:
          target;
      };
      var samplingFreedom = freedom;
      final gridTarget = samplingTarget;
      if (index == 0 && settings.pinStart) {
        samplingTarget = initialPose;
        if (PoseMath.distance(samplingTarget, target) > request.tolerance.position
          || ToolFreedom.orientationError(samplingTarget,
          target,
          freedom) > request.tolerance.orientation) {
          throw "Pinned start does not satisfy the first task sample";
        }
        // The start's exact spin must not depend on a discretized cone/roll grid.
        samplingFreedom = OrientationPolicy.Fixed;
      }
      var candidates:Array<LatticeCandidate>;
      if (cart != null) {
        if (ranges.length > 0) throw "Standalone Cartesian candidate group has no external ranges";
        candidates = cart.sample(samplingTarget,
          planningStart,
          samplingFreedom,
          settings.rollCount,
          settings.tiltRings,
          settings.azimuthCount);
      } else if (serial != null) {
        var bounds:Null<{lower:Array<Float>, upper:Array<Float>}> = null;
        final pinnedJump = (index == 0
          && settings.pinStart && boundedConstruction) ? [for (_ in planningStart) 1e-7] : null;
        if (boundedConstruction && index > 0 && samples[index - 1].candidates.length > 0) {
          final previous = samples[index - 1].candidates;
          final lower = previous[0].q.copy();
          final upper = lower.copy();
          for (candidate in previous) {
            for (j in 0...lower.length) {
              lower[j] = Math.min(lower[j], candidate.q[j]);
              upper[j] = Math.max(upper[j], candidate.q[j]);
            }
          }
          for (j in 0...lower.length) {
            lower[j] -= request.maxJump[j] + 1e-12;
            upper[j] += request.maxJump[j] + 1e-12;
          }
          bounds = {lower: lower, upper: upper};
        }
        candidates = serial.sample(samplingTarget,
          planningStart,
          samplingFreedom,
          ranges,
          {
            rollCount: settings.rollCount,
            tiltRings: settings.tiltRings,
            azimuthCount: settings.azimuthCount,
            maxJump: pinnedJump,
            jointBounds: bounds
          });
      } else if (fallback != null) {
        candidates = [];
        // Reduced tasks use the same explicit orientation lattice as analytic
        // families. A reduced numeric solve per neighbour would invent new free
        // spins at every layer instead of sampling that declared finite lattice.
        final orientations = OrientationLattice.sample(samplingTarget,
          samplingFreedom,
          settings.rollCount,
          settings.tiltRings,
          settings.azimuthCount);
        for (cell in ExternalAxisGrid.sample(group,
          planningStart, ranges)) {
          for (orientation in orientations) {
            for (branch in fallback.branchesFromNeighbours(orientation.pose,
              neighbours,
              cell.q,
              OrientationPolicy.Fixed)) {
              candidates.push(LatticeCandidate(branch.q,
                [for (_ in branch.q) 0],
                cell.coordinates,
                {roll: orientation.roll, tilt: orientation.tilt, azimuth: orientation.azimuth},
                {branch: branch.branch, singular: 0, singularityKnown: false}));
            }
          }
        }
      } else {
        throw "Candidate problem has no backend sampler";
      }
      final configurationPin = settings.configuration;
      if (configurationPin != null) {
        final pin = configurationPin;
        if (cart != null || fallback != null) throw "Configuration pin requires a labelled six-axis geometric backend";
        candidates = [for (candidate in candidates) if (pin.accepts(candidate.configuration)) candidate];
      }
      if (index == 0 && settings.pinStart) {
        final selected:Array<LatticeCandidate> = [];
        var initialCell:Null<materia.motion.robot.OrientationLattice.OrientationCell> = null;
        if (!ToolFreedom.isFull(freedom)) {
          var nearest = Math.POSITIVE_INFINITY;
          for (cell in OrientationLattice.sample(gridTarget,
            freedom,
            settings.rollCount,
            settings.tiltRings,
            settings.azimuthCount)) {
            final angle = PoseMath.angle(samplingTarget, cell.pose);
            if (angle < nearest - 1e-12) {
              nearest = angle;
              initialCell = cell;
            }
          }
        }
        for (candidate in candidates) {
          var same = true;
          for (joint in 0...planningStart.length) {
            if (Math.abs(candidate.q[joint] - planningStart[joint])
              > 1e-7) {
              same = false;
            }
          }
          if (same && selected.length == 0) {
            selected.push(LatticeCandidate(planningStart.copy(),
              candidate.wraps.copy(),
              candidate.external.copy(),
              {
                roll: initialCell?.roll ?? candidate.roll,
                tilt: initialCell?.tilt ?? candidate.tilt,
                azimuth: initialCell?.azimuth ?? candidate.azimuth
              },
              {
                branch: candidate.branch,
                singular: candidate.singular,
                singularityKnown: candidate.singularityKnown,
                configuration: candidate.configuration
              }));
          }
        }
        candidates = selected;
      }
      samples.push(CandidateLayer(request.distances[index], target, freedom, candidates, gridTarget));
      if (profile) {
        totalCandidates += candidates.length;
        final now = std.time.Clock.unixTime();
        if (now - lastReport >= 1.0 || index == request.poses.length - 1) {
          println("PROCESS_PATH_BUILD_PROGRESS "
            + std.json.Json.print(std.json.JsonValue.Object(std.json.JsonObject.of([
              std.json.JsonField("family", std.json.JsonValue.Text(family)),
              std.json.JsonField("completedSamples", std.json.JsonValue.Integer(std.Int64.ofInt(index + 1))),
              std.json.JsonField("samples", std.json.JsonValue.Integer(std.Int64.ofInt(request.poses.length))),
              std.json.JsonField("candidates", std.json.JsonValue.Integer(std.Int64.ofInt(totalCandidates))),
              std.json.JsonField("numericIkSolves",
                std.json.JsonValue.Integer(std.Int64.ofInt(group.numericSolveCount() - queriesBefore))),
              std.json.JsonField("seconds", std.json.JsonValue.Number(now - began))
            ]))));
          lastReport = now;
        }
      }
      // Only the explicit numerical fallback consumes predecessor seeds.
      // Analytic sampling uses its declared complete native lattice instead.
      if (fallback != null) {
        neighbours = [for (candidate in candidates) candidate.q.copy()];
        if (neighbours.length == 0) neighbours = [planningStart.copy()];
      }
    }
    for (e in 0...radius.length) {
      if (radius[e] > maxPoints[e] - 1) radius[e] = Math.max(1, maxPoints[e] - 1).toInt();
    }
    externalRadius = radius;
    var budget = 0.0;
    final indices = group.jointIndices();
    for (i in 0...indices.length) {
      final type = group.robot.joints[indices[i]].type;
      if (type == materia.robot.model.JointType.Revolute || type == materia.robot.model.JointType.Continuous)
        budget += request.maxJump[i];
    }
    rollRadius = rollCount > 1 ? Math.max(1,
      Math.min(rollCount, Math.ceil(budget / (2 * Math.PI / rollCount) - 1e-9))).toInt() : 1;
    tiltRadius = Math.isFinite(firstRing) && firstRing > 0 ? Math.max(1,
      Math.min(tiltCount, Math.ceil(budget / firstRing - 1e-9))).toInt() : 1;
    // Axes on one ring at colatitude t, d cells apart, are 2 asin(sin t sin(pi d/A))
    // apart; the first ring is the tightest. Past a right angle, use every azimuth.
    var azimuths = 1;
    if (azimuthCount > 1 && Math.isFinite(firstRing) && firstRing > 0) {
      if (wideCone) azimuths = azimuthCount;
      else for (d in 1...(azimuthCount / 2).toInt() + 1) {
        if (2 * Math.asin(Math.min(1, Math.sin(firstRing) * Math.sin(Math.PI * d / azimuthCount))) <= budget + 1e-12)
          azimuths = d;
      }
    }
    azimuthRadius = azimuths;
  }
}
/** External-axis sampling ranges/rules and optional six-axis configuration pin. */
typedef CandidateExternalOptions = {
  ?externalRanges:Array<ExternalAxisRange>,
  ?externalRule:(Int, Float, Transform3) -> Array<ExternalAxisRange>,
  ?configuration:SixAxisConfiguration,
  ?searchExternals:Bool
}

class CandidateSamplingOptions {
  public final externalRanges:Array<ExternalAxisRange>;
  public final externalRule:Null<(Int, Float, Transform3) -> Array<ExternalAxisRange>>;
  public final configuration:Null<SixAxisConfiguration>;
  /**
   * What an external axis without an explicit range does: false holds it at
   * the seed (station-holding moves); true searches its whole planning range
   * on a grid half its per-sample jump apart, or one turn for an unlimited
   * rotary axis, anchored at each sample on the least-motion continuation
   * from the start. A prismatic axis without finite limits needs a range.
   */
  public final searchExternals:Bool;
  public function new(public final rollCount:Int = 12,
      public final tiltRings:Int = 3,
      public final azimuthCount:Int = 8,
      public final pinStart:Bool = true,
      ?external:CandidateExternalOptions) {
    if (rollCount <= 0 || tiltRings <= 0 || azimuthCount <= 0) throw "Candidate lattice resolutions must be positive";
    this.externalRanges = external?.externalRanges?.copy() ?? [];
    this.externalRule = external?.externalRule;
    this.configuration = external?.configuration;
    this.searchExternals = external?.searchExternals ?? false;
  }
  /** The same options with a different pinned start. */
  public function withPinStart(pin:Bool):CandidateSamplingOptions
    return CandidateSamplingOptions(rollCount,
      tiltRings,
      azimuthCount,
      pin,
      {
        externalRanges: externalRanges,
        externalRule: externalRule,
        configuration: configuration,
        searchExternals: searchExternals
      });
  /** The same options with a configuration pin. */
  public function withConfiguration(pin:Null<SixAxisConfiguration>):CandidateSamplingOptions
    return CandidateSamplingOptions(rollCount,
      tiltRings,
      azimuthCount,
      pinStart,
      {
        externalRanges: externalRanges,
        externalRule: externalRule,
        configuration: pin,
        searchExternals: searchExternals
      });
}
class CandidateLayer {
  /** The orientation lattice's centre: the target, turned to the predicted
   * spin about a hard tool axis or into the start's frame for a free task. */
  public final lattice:Transform3;
  public function new(public final distance:Float,
      public final target:Transform3,
      public final freedom:OrientationPolicy,
      public final candidates:Array<LatticeCandidate>,
      lattice:Transform3) {
    this.lattice = lattice;
  }
}

/** One external coordinate's grid at a sample: index k is lower + k * cell. */
class ExternalSpacing {
  function new(public final lower:Float, public final cell:Float, public final points:Int) {}
  public static function of(joint:Int, ranges:Array<ExternalAxisRange>, seed:Array<Float>):ExternalSpacing {
    for (range in ranges) {
      if (range.joint == joint) {
        return ExternalSpacing(range.lower,
          range.points > 1 ? (range.upper - range.lower) / (range.points - 1) : 0.0, range.points);
      }
    }
    return ExternalSpacing(seed[joint], 0.0, 1);
  }
  /** Index distance that can hold a jump from `previous` to this grid. Pairs
   * further apart differ by more than the jump: `k` cells move a value at
   * least k times the smaller cell, less the origin shift and cell spread. */
  public function radiusFrom(previous:ExternalSpacing, jump:Float):Int {
    final step = if (points > 1 && previous.points > 1) Math.min(cell,
      previous.cell) else if (points > 1) cell else previous.cell;
    if (!(step > 0)) return 1;
    final spread = (points > 1
      && previous.points > 1) ? Math.abs(cell - previous.cell) * (Math.max(points, previous.points) - 1) : 0.0;
    return Math.max(1, Math.floor((jump + Math.abs(lower - previous.lower) + spread) / step + 1e-9)).toInt();
  }
}
