package motionkit.robot;

import motionkit.kinematics.SixAxisConfiguration;

import motionkit.kinematics.PathRequest;
import motionkit.kinematics.Pose3;
import motionkit.path.OrientationPolicy;
import motionkit.path.PoseMath;
import motionkit.robot.CartesianCandidateSampler.LatticeCandidate;
import motionkit.robot.ExternalAxisGrid.ExternalAxisRange;
import robotkit.manipulation.KinematicGroup;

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
  public final rollRadius:Int;
  public final tiltRadius:Int;
  public final azimuthRadius:Int;

  /** Conservative forward reachability bounds. A state outside any joint's
   * predecessor envelope cannot belong to a legal complete route. */
  public function pruneUnreachableBounds():Void {
    for (index in 1...samples.length) {
      var previous = samples[index - 1].candidates;
      if (previous.length == 0) continue;
      var lower = previous[0].q.copy(), upper = lower.copy();
      for (candidate in previous) for (joint in 0...lower.length) {
        lower[joint] = Math.min(lower[joint], candidate.q[joint]);
        upper[joint] = Math.max(upper[joint], candidate.q[joint]);
      }
      var layer = samples[index].candidates, retained = 0;
      for (candidate in layer) {
        var legal = true;
        for (joint in 0...lower.length) if (candidate.q[joint] < lower[joint] - request.maxJump[joint] - 1e-12
          || candidate.q[joint] > upper[joint] + request.maxJump[joint] + 1e-12) legal = false;
        if (legal) layer[retained++] = candidate;
      }
      layer.truncate(retained);
    }
  }

  public function new(group:KinematicGroup,
      request:PathRequest,
      ?options:CandidateSamplingOptions,
      boundedConstruction:Bool = false) {
    if (group == null || request == null || request.startQ.length
      != group.group.count()) throw "Candidate problem requires a group and complete path request";
    var planningStart = ExternalAxisGrid.normalizeSeed(group, request.startQ);
    var settings = options == null ? new CandidateSamplingOptions() : options;
    this.request = request;
    this.pinnedStart = settings.pinStart;
    this.configuration = settings.configuration;
    rollCount = settings.rollCount;
    tiltCount = settings.tiltRings + 1;
    azimuthCount = settings.azimuthCount;
    for (i in 0...request.distances.length) {
      if (!Math.isFinite(request.distances[i])
        || request.distances[i] < 0 || (i > 0 && request.distances[i] <= request.distances[i - 1])
        || request.poses[i] == null) throw "Candidate path samples require increasing finite distances and poses";
    }
    for (i in 0...request.startQ.length) if (!Math.isFinite(request.startQ[i])
      || !Math.isFinite(request.maxJump[i]) || request.maxJump[i] <= 0 || !Math.isFinite(request.velocity[i])
      || request.velocity[i] <= 0) throw "Candidate path requires finite joints and positive jump/speed limits";
    var backend = BranchIk.of(group, request.tolerance);
    family = backend.family();
    externalJoints = Std.isOfType(backend,
      CartesianAnalyticIk) ? [] : [for (i in 0...group.group.count()) if (group.external[i]) i];
    var fallback:Null<NumericBranchIk> = Std.isOfType(backend, NumericBranchIk) ? cast backend : null;
    diagnostic = fallback == null ? null : fallback.diagnostic;
    var cart:Null<CartesianCandidateSampler> = Std.isOfType(backend,
      CartesianAnalyticIk) ? new CartesianCandidateSampler(group) : null;
    var serial:Null<SerialCandidateSampler> = cart == null
      && fallback == null ? new SerialCandidateSampler(group) : null;
    var profile = Sys.getEnv("PROCESS_PATH_PROFILE") == "1", began = profile ? Sys.time() : 0.0, lastReport = began;
    var queriesBefore = profile ? group.numericSolveCount() : 0, totalCandidates = 0;
    if (profile) Sys.println("PROCESS_PATH_BUILD_START "
      + std.json.Json.print(std.json.JsonValue.Object(std.json.JsonObject.of([
        new std.json.JsonField("family", std.json.JsonValue.Text(family)),
        new std.json.JsonField("diagnostic", std.json.JsonValue.Text(diagnostic)),
        new std.json.JsonField("samples", std.json.JsonValue.Integer(std.Int64.ofInt(request.poses.length))),
        new std.json.JsonField("externalAxes", std.json.JsonValue.Integer(std.Int64.ofInt(externalJoints.length))),
        new std.json.JsonField("pinnedStart", std.json.JsonValue.Bool(pinnedStart)),
        new std.json.JsonField("configuration",
          settings.configuration == null
          ? std.json.JsonValue.Null : std.json.JsonValue.Text(cast(settings.configuration,
          SixAxisConfiguration).label()))
      ]))));
    samples = [];
    var radius = [for (_ in externalJoints) 1],
      previousCells:Null<Array<ExternalSpacing>> = null,
      maxPoints = [for (_ in externalJoints) 1];
    var firstRing = Math.POSITIVE_INFINITY, wideCone = false;
    var initialPose = backend.forward(planningStart);
    var neighbours = [planningStart.copy()];
    for (index in 0...request.poses.length) {
      var target = request.poses[index], freedom = request.freedoms[index];
      var rule = settings.externalRule;
      var ranges = rule == null ? settings.externalRanges : rule(index, request.distances[index], target);
      if (ranges == null) throw "External rule must return ranges for every sample";
      var cells = [for (joint in externalJoints) ExternalSpacing.of(joint, ranges, planningStart)];
      for (e in 0...cells.length) {
        if (cells[e].points > maxPoints[e]) maxPoints[e] = cells[e].points;
        if (previousCells != null) {
          var r = cells[e].radiusFrom(previousCells[e], request.maxJump[externalJoints[e]]);
          if (r > radius[e]) radius[e] = r;
        }
      }
      previousCells = cells;
      switch freedom {
        case Cone(_, half):
          firstRing = Math.min(firstRing, half / settings.tiltRings);
          if (half > Math.PI / 2) wideCone = true;
        case Free:
          firstRing = Math.min(firstRing, Math.PI / settings.tiltRings);
          wideCone = true;
        default:
      }
      var samplingTarget = target, samplingFreedom = freedom;
      switch freedom {
        case Free:
          // Keep the unconstrained rotation lattice in one frame throughout
          // the path. Authored rotations remain available for state costs.
          samplingTarget = new Pose3(target.x,
            target.y,
            target.z,
            initialPose.qx,
            initialPose.qy,
            initialPose.qz,
            initialPose.qw);
        default:
      }
      var gridTarget = samplingTarget;
      if (index == 0 && settings.pinStart) {
        samplingTarget = initialPose;
        if (PoseMath.distance(samplingTarget, target) > request.tolerance.position
          || ToolFreedom.orientationError(samplingTarget,
          target,
          freedom) > request.tolerance.orientation) throw "Pinned start does not satisfy the first task sample";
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
        var pinnedJump = index == 0
          && settings.pinStart && boundedConstruction ? [for (_ in planningStart) 1e-7] : null;
        if (boundedConstruction && index > 0 && samples[index - 1].candidates.length > 0) {
          var previous = samples[index - 1].candidates;
          var lower = previous[0].q.copy(), upper = lower.copy();
          for (candidate in previous) for (j in 0...lower.length) {
            lower[j] = Math.min(lower[j], candidate.q[j]);
            upper[j] = Math.max(upper[j], candidate.q[j]);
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
          settings.rollCount,
          settings.tiltRings,
          settings.azimuthCount,
          pinnedJump,
          bounds);
      } else {
        candidates = [];
        // Reduced tasks use the same explicit orientation lattice as analytic
        // families. A reduced numeric solve per neighbour would invent new free
        // spins at every layer instead of sampling that declared finite lattice.
        var orientations = OrientationLattice.sample(samplingTarget,
          samplingFreedom,
          settings.rollCount,
          settings.tiltRings,
          settings.azimuthCount);
        for (cell in ExternalAxisGrid.sample(group,
          planningStart, ranges)) for (orientation in orientations)
          for (branch in fallback.branchesFromNeighbours(orientation.pose,
          neighbours,
          cell.q,
          OrientationPolicy.Fixed)) candidates.push(new LatticeCandidate(branch.q,
          [for (_ in branch.q) 0],
          cell.coordinates,
          orientation.roll,
          orientation.tilt,
          orientation.azimuth,
          branch.branch,
          0,
          false));
      }
      var configurationPin = settings.configuration;
      if (configurationPin != null) {
        var pin:SixAxisConfiguration = cast configurationPin;
        if (cart != null || fallback != null) throw "Configuration pin requires a labelled six-axis geometric backend";
        candidates = [for (candidate in candidates) if (pin.accepts(candidate.configuration)) candidate];
      }
      if (index == 0 && settings.pinStart) {
        var selected:Array<LatticeCandidate> = [];
        var initialCell:Null<motionkit.robot.OrientationLattice.OrientationCell> = null;
        if (!ToolFreedom.isFull(freedom)) {
          var nearest = Math.POSITIVE_INFINITY;
          for (cell in OrientationLattice.sample(gridTarget,
            freedom,
            settings.rollCount,
            settings.tiltRings,
            settings.azimuthCount)) {
            var angle = PoseMath.angle(samplingTarget, cell.pose);
            if (angle < nearest - 1e-12) {
              nearest = angle;
              initialCell = cell;
            }
          }
        }
        for (candidate in candidates) {
          var same = true;
          for (joint in 0...planningStart.length) if (Math.abs(candidate.q[joint] - planningStart[joint])
            > 1e-7) same = false;
          if (same && selected.length == 0) selected.push(new LatticeCandidate(planningStart.copy(),
            candidate.wraps.copy(),
            candidate.external.copy(),
            initialCell == null ? candidate.roll : initialCell.roll,
            initialCell == null ? candidate.tilt : initialCell.tilt,
            initialCell == null ? candidate.azimuth : initialCell.azimuth,
            candidate.branch,
            candidate.singular,
            candidate.singularityKnown,
            candidate.configuration));
        }
        candidates = selected;
      }
      samples.push(new CandidateLayer(request.distances[index], target, freedom, candidates));
      if (profile) {
        totalCandidates += candidates.length;
        var now = Sys.time();
        if (now - lastReport >= 1.0 || index == request.poses.length - 1) {
          Sys.println("PROCESS_PATH_BUILD_PROGRESS "
            + std.json.Json.print(std.json.JsonValue.Object(std.json.JsonObject.of([
              new std.json.JsonField("family", std.json.JsonValue.Text(family)),
              new std.json.JsonField("completedSamples", std.json.JsonValue.Integer(std.Int64.ofInt(index + 1))),
              new std.json.JsonField("samples", std.json.JsonValue.Integer(std.Int64.ofInt(request.poses.length))),
              new std.json.JsonField("candidates", std.json.JsonValue.Integer(std.Int64.ofInt(totalCandidates))),
              new std.json.JsonField("numericIkSolves",
                std.json.JsonValue.Integer(std.Int64.ofInt(group.numericSolveCount() - queriesBefore))),
              new std.json.JsonField("seconds", std.json.JsonValue.Number(now - began))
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
    for (e in 0...radius.length) if (radius[e] > maxPoints[e] - 1) radius[e] = Std.int(Math.max(1, maxPoints[e] - 1));
    externalRadius = radius;
    var budget = 0.0, indices = group.jointIndices();
    for (i in 0...indices.length) {
      var type = group.robot.joints[indices[i]].type;
      if (type == robotkit.model.JointType.Revolute || type == robotkit.model.JointType.Continuous)
        budget += request.maxJump[i];
    }
    rollRadius = rollCount > 1 ? Std.int(Math.max(1,
      Math.min(rollCount, Math.ceil(budget / (2 * Math.PI / rollCount) - 1e-9)))) : 1;
    tiltRadius = Math.isFinite(firstRing) && firstRing > 0 ? Std.int(Math.max(1,
      Math.min(tiltCount, Math.ceil(budget / firstRing - 1e-9)))) : 1;
    // Axes on one ring at colatitude t, d cells apart, are 2 asin(sin t sin(pi d/A))
    // apart; the first ring is the tightest. Past a right angle, use every azimuth.
    var azimuths = 1;
    if (azimuthCount > 1 && Math.isFinite(firstRing) && firstRing > 0) {
      if (wideCone) azimuths = azimuthCount;
      else for (d in 1...Std.int(azimuthCount / 2) + 1)
        if (2 * Math.asin(Math.min(1, Math.sin(firstRing) * Math.sin(Math.PI * d / azimuthCount))) <= budget + 1e-12)
          azimuths = d;
    }
    azimuthRadius = azimuths;
  }
}
class CandidateSamplingOptions {
  public final rollCount:Int;
  public final tiltRings:Int;
  public final azimuthCount:Int;
  public final pinStart:Bool;
  public final externalRanges:Array<ExternalAxisRange>;
  public final externalRule:Null<(Int, Float, Pose3) -> Array<ExternalAxisRange>>;
  public final configuration:Null<SixAxisConfiguration>;
  public function new(rollCount:Int = 12,
      tiltRings:Int = 3,
      azimuthCount:Int = 8,
      pinStart:Bool = true,
      ?externalRanges:Array<ExternalAxisRange>,
      ?externalRule:(Int, Float, Pose3) -> Array<ExternalAxisRange>,
      ?configuration:SixAxisConfiguration) {
    if (rollCount <= 0 || tiltRings <= 0 || azimuthCount <= 0) throw "Candidate lattice resolutions must be positive";
    this.rollCount = rollCount;
    this.tiltRings = tiltRings;
    this.azimuthCount = azimuthCount;
    this.pinStart = pinStart;
    this.externalRanges = externalRanges == null ? [] : externalRanges.copy();
    this.externalRule = externalRule;
    this.configuration = configuration;
  }
}
class CandidateLayer {
  public final distance:Float;
  public final target:Pose3;
  public final freedom:OrientationPolicy;
  public final candidates:Array<LatticeCandidate>;
  public function new(distance:Float, target:Pose3, freedom:OrientationPolicy, candidates:Array<LatticeCandidate>) {
    this.distance = distance;
    this.target = target;
    this.freedom = freedom;
    this.candidates = candidates;
  }
}

/** One external coordinate's grid at a sample: index k is lower + k * cell. */
class ExternalSpacing {
  public final lower:Float;
  public final cell:Float;
  public final points:Int;
  function new(lower:Float, cell:Float, points:Int) {
    this.lower = lower;
    this.cell = cell;
    this.points = points;
  }
  public static function of(joint:Int, ranges:Array<ExternalAxisRange>, seed:Array<Float>):ExternalSpacing {
    for (range in ranges) if (range.joint == joint)
      return new ExternalSpacing(range.lower,
      range.points > 1 ? (range.upper - range.lower) / (range.points - 1) : 0.0, range.points);
    return new ExternalSpacing(seed[joint], 0.0, 1);
  }
  /** Index distance that can hold a jump from `previous` to this grid. Pairs
   * further apart differ by more than the jump: `k` cells move a value at
   * least k times the smaller cell, less the origin shift and cell spread. */
  public function radiusFrom(previous:ExternalSpacing, jump:Float):Int {
    var step = points > 1 && previous.points > 1 ? Math.min(cell, previous.cell) : points > 1 ? cell : previous.cell;
    if (!(step > 0)) return 1;
    var spread = points > 1
      && previous.points > 1 ? Math.abs(cell - previous.cell) * (Math.max(points, previous.points) - 1) : 0.0;
    return Std.int(Math.max(1, Math.floor((jump + Math.abs(lower - previous.lower) + spread) / step + 1e-9)));
  }
}
