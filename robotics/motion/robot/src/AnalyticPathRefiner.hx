package materia.motion.robot;

import MotionKitNative;
import materia.motion.kinematics.SixAxisConfiguration;
import materia.motion.path.OrientationPolicy;
import materia.motion.path.PoseMath;
import materia.motion.robot.CartesianCandidateSampler.LatticeCandidate;
import materia.motion.robot.ExternalAxisGrid.ExternalAxisRange;
import materia.motion.robot.StructuredLadder.LadderSelection;
import materia.robot.manipulation.KinematicGroup;
import materia.spatial.Quat;
import materia.spatial.Transform3;
import materia.spatial.Vec3;

/** Analytic refinement on one geometric branch. Branch-transition
 * segmentation is handled separately. */
class AnalyticPathRefiner {
  final group:KinematicGroup;
  final problem:CandidateProblem;
  final selection:LadderSelection;
  final sampler:Null<SerialCandidateSampler>;
  final cartesian:Null<CartesianCandidateSampler>;
  final numeric:Null<NumericBranchIk>;
  public final diagnostic:Null<String>;
  final branch:Int;
  var external:Array<RedundancyCurve>;
  final prescribedJoints:Array<Int>;
  final internalJoints:Array<Int>;
  var roll:RedundancyCurve;
  var swingX:RedundancyCurve;
  var swingY:RedundancyCurve;
  final freeCentre:Quat;
  /** The ladder's joint motion weights; the de-quantizing fit's joint-rate cost uses the same. */
  final weights:Null<Array<Float>>;
  /** The ladder's soft posture and orientation preferences, which the de-quantizing fit also minimizes. */
  final preferences:Null<JointPathPreferences>;
  var constrained:Bool = false;
  public function new(group:KinematicGroup,
      problem:CandidateProblem,
      selection:LadderSelection,
      ?weights:Array<Float>,
      ?preferences:JointPathPreferences) {
    if (group == null || problem == null || selection == null
      || selection.diagnostic != null || problem.samples.length < 2 || selection.candidates.length != problem.samples
      .length) {
      throw "Analytic refinement requires a complete selected path with at least two samples";
    }
    final isCartesian = problem.family == "XYZ" || problem.family == "XYZ+C" || problem.family == "XYZ+C+A";
    final isNumeric = problem.family == "numeric-fallback";
    if (!isNumeric && !isCartesian && problem.family != "EAIK") throw "Refinement requires a supported analytic family";
    this.group = group;
    this.problem = problem;
    this.selection = selection;
    if (weights != null && weights.length != group.group.count())
      throw "Refinement weights must match compiled joints";
    this.weights = weights?.copy();
    this.preferences = preferences;
    freeCentre = group.tcpPose(selection.candidates[0].q).rotation();
    sampler = isCartesian || isNumeric ? null : SerialCandidateSampler(group);
    final problemDiagnostic = problem.diagnostic;
    numeric = isNumeric ? NumericBranchIk(group,
      problemDiagnostic ?? "unsupported analytic family",
      problem.request.tolerance) : null;
    diagnostic = problem.diagnostic;
    cartesian = isCartesian ? CartesianCandidateSampler(group) : null;
    branch = selection.candidates[0].branch;
    final distances = [for (layer in problem.samples) layer.distance];
    for (c in selection.candidates) {
      if (!isNumeric
        && c.branch != branch) {
        throw "Refinement must split the route at geometric branch transitions";
      }
    }
    internalJoints = [];
    if (isNumeric) {
      final arm = [for (j in 0...group.group.count()) if (!group.external[j]) j];
      if (arm.length > 6) {
        final independent:Array<Int> = [];
        final jacobian = group.tcpJacobian(selection.candidates[0].q);
        for (j in arm) {
          final trial = independent.concat([j]);
          final columns = [for (row in 0...6) for (column in trial) jacobian[row * group.group.count() + column]];
          if (materia.kinematics.LinearAlgebra.rank(columns,
            6, trial.length, 1e-10) > independent.length) {
            independent.push(j);
          }
          if (independent.length == 6) break;
        }
        if (independent.length != 6) throw "Numeric refinement needs a regular six-dimensional task chart";
        for (j in arm) {
          if (!independent.contains(j)) internalJoints.push(j);
        }
        for (c in selection.candidates) {
          final matrix = group.tcpJacobian(c.q);
          final columns = [for (row in 0...6) for (j in independent) matrix[row * group.group.count() + j]];
          if (materia.kinematics.LinearAlgebra.rank(columns,
            6, 6, 1e-10) != 6) {
            throw "Numeric refinement must split at an internal redundancy chart transition";
          }
        }
      }
    }
    prescribedJoints = problem.externalJoints.concat(internalJoints);
    external = [for (j in prescribedJoints) RedundancySpline(distances, [for (c in selection.candidates) c.q[j]])];
    final rolls:Array<Float> = [];
    final xs:Array<Float> = [];
    final ys:Array<Float> = [];
    for (i in 0...selection.candidates.length) {
      final actual = group.tcpPose(selection.candidates[i].q);
      final layer = problem.samples[i];
      // Full orientation has no redundancy to smooth. Fitting IK residuals
      // would turn numerical pose error into artificial spline curvature.
      if (ToolFreedom.isFull(layer.freedom)) {
        rolls.push(0);
        xs.push(0);
        ys.push(0);
        continue;
      }
      final centre = OrientationLattice.centre(layer.target, layer.freedom);
      final reference = switch layer.freedom {
        case Free:
          freeCentre;
        default:
          Quat(centre.qx, centre.qy, centre.qz, centre.qw);
      };
      final relative = reference.conjugate().multiply(actual.rotation());
      final length = Math.sqrt(relative.z * relative.z + relative.w * relative.w);
      if (length < 1e-10) throw "Refinement roll is undefined at an antipodal tool axis";
      final spin = 2 * Math.atan2(relative.z, relative.w);
      final twist = Quat.fromAxisAngle(Vec3(0, 0, 1), spin);
      final swing = relative.multiply(twist.conjugate());
      final axis = swing.rotate(Vec3(0, 0, 1));
      final tilt = Math.atan2(Math.sqrt(axis.x * axis.x + axis.y * axis.y), axis.z);
      final azimuth = Math.atan2(axis.y, axis.x);
      rolls.push(spin);
      xs.push(tilt * Math.cos(azimuth));
      ys.push(tilt * Math.sin(azimuth));
    }
    roll = RedundancySpline(distances, rolls, 2 * Math.PI);
    swingX = RedundancySpline(distances, xs);
    swingY = RedundancySpline(distances, ys);
  }
  /** Fit one global banded QP so stopped sections share identical positions.
   * The ladder's route is quantized: the true optimum lies within half a
   * lattice cell of each selected value, so every coordinate stays in that
   * band while the ladder's own objective, linearized joint motion plus its
   * soft preferences, and curvature are minimized. Drive data, when the
   * process is timed, adds the drives' rate limits at the planned feed.
   * The arm is linearized at the route, and the bands are also its trust
   * region. Where the exact recheck fails between knots, that sample becomes
   * a knot. Where a knot's pose is unreachable, the linearization was trusted
   * too far and the bands are halved. Where a fit meets every pose but a
   * knot's rate breaks a drive limit, the arm is linearized again at that fit
   * (a sequential QP step). */
  public function constrain(tasks:Array<RefinementTarget>, sections:Array<{first:Int, last:Int}>):Void {
    if (constrained) return;
    final drives = problem.request.drives;
    var distances = [for (layer in problem.samples) layer.distance], n = distances.length;
    if (tasks == null || tasks.length != n) throw "Refinement tasks must align with the route";
    var orientation = false, tilt = false;
    if (problem.family == "EAIK" || numeric != null) {
      for (target in tasks) {
        switch target.freedom {
          case Free | Cone(_, _):
            orientation = true;
            tilt = true;
          case FreeAboutTool:
            orientation = true;
          default:
        }
      }
    }
    final orientationCount = if (orientation)(if (tilt) 3 else 1) else 0;
    final d = prescribedJoints.length + orientationCount;
    if (d == 0) {
      if (drives != null) {
        for (i in 0...n) {
          // A unique Cartesian curve cannot reshape its air motion. Its air
          // cap is enforced by physical timing, which may slow that motion.
          // The prescribed weld feed must still be feasible geometrically.
          if (!drives.fixedFeed[i]) continue;
          final task = tasks[i], q = selection.candidates[i].q;
          final violation = rateViolation(drives, i,
            refinedDerivatives(distances[i], q, task.pose, task.freedom, task.velocity, task.acceleration));
          if (violation != null) throw 'Process $violation';
        }
      }
      constrained = true;
      return;
    }
    var route = [for (j in 0...d) [for (i in 0...n) if (j < prescribedJoints.length) external[j].evaluate(distances[i])
      .value else if (j == prescribedJoints.length) roll.evaluate(distances[i]).value else if (j
      == prescribedJoints.length + 1) swingX.evaluate(distances[i]).value else swingY.evaluate(distances[i]).value]];
    final lower:Array<Float> = [], upper:Array<Float> = [], velocity:Array<Float> = [], acceleration:Array<Float> = [];
    for (j in prescribedJoints) {
      final limit = group.group.limitsOf(j);
      lower.push(limit.lower);
      upper.push(limit.upper);
      velocity.push(drives == null ? Math.POSITIVE_INFINITY : problem.request.velocity[j]);
      acceleration.push(drives == null ? Math.POSITIVE_INFINITY : drives.acceleration[j]);
    }
    if (orientation) {
      for (j in 0...orientationCount) {
        // Roll/swing are task charts, not new drives. Their physical velocity
        // and acceleration constraints come from the linearized arm rows below.
        lower.push(j == 0 ? -1e6 : -Math.PI);
        upper.push(j == 0 ? 1e6 : Math.PI);
        velocity.push(Math.POSITIVE_INFINITY);
        acceleration.push(Math.POSITIVE_INFINITY);
      }
    }
    final fullDistances = distances, fullTasks = tasks, fullRoute = route;
    final controls = [0],
      stops = [for (section in sections) section.first].concat([for (section in sections) section.last]);
    for (i in 1...n) {
      if (i == n - 1
        || stops.contains(i) || distances[i] - distances[controls[controls.length - 1]] >= 0.025) {
        controls.push(i);
      }
    }
    var controlDrives:Null<materia.motion.kinematics.PathDriveLimits> = null, bands:Array<Array<Float>> = [];
    function useControls():Void {
      distances = [for (i in controls) fullDistances[i]];
      tasks = [for (i in controls) fullTasks[i]];
      route = [for (row in fullRoute) [for (i in controls) row[i]]];
      n = controls.length;
      bands = quantization(controls, route);
      final currentDrives = drives;
      if (currentDrives == null) return;
      // A knot carries the fastest feed of the samples it stands for.
      final controlFeed:Array<Float> = [];
      final controlGradient:Array<Float> = [];
      for (i in 0...n) {
        final last = i + 1 < n ? controls[i + 1] : controls[i] + 1;
        var v = 0.0;
        var g = 0.0;
        for (k in controls[i]...last) {
          v = Math.max(v, currentDrives.feed[k]);
          g = Math.max(g, currentDrives.feedGradient[k]);
        }
        controlFeed.push(v);
        controlGradient.push(g);
      }
      controlDrives = materia.motion.kinematics.PathDriveLimits(currentDrives.acceleration,
        controlFeed,
        controlGradient);
    }
    useControls();
    function install(curves:Array<RedundancyCurve>):Void {
      external = curves.slice(0, prescribedJoints.length);
      if (orientation) {
        roll = curves[prescribedJoints.length];
        if (tilt) {
          swingX = curves[prescribedJoints.length + 1];
          swingY = curves[prescribedJoints.length + 2];
        }
      }
    }
    // The ladder's interpolating curves meet every sample exactly. They are
    // the first linearization point and stay installed unless a fit passes.
    var linearization = external.concat(if (orientation)(if (tilt) [roll, swingX, swingY] else [roll]) else []),
      steps = 0,
      trust = 1.0;
    while (true) {
      install(linearization);
      if ((#if wasm (null:Null<String>) #else std.process.Environment.variable("PROCESS_PATH_PROFILE") #end) == "1") {
        println("PROCESS_PATH_REFINEMENT "
          + std.json.Json.print(std.json.JsonValue.Object(std.json.JsonObject.of([
            std.json.JsonField("coordinates", std.json.JsonValue.Integer(std.Int64.ofInt(d))),
            std.json.JsonField("controlKnots", std.json.JsonValue.Integer(std.Int64.ofInt(n))),
            std.json.JsonField("exactKnots", std.json.JsonValue.Integer(std.Int64.ofInt(fullDistances.length))),
            std.json.JsonField("timed", std.json.JsonValue.Bool(drives != null))
          ]))));
      }
      final bounds:Array<MotionKitNative.mk_refinement_bound> = [],
        costs:Array<MotionKitNative.mk_refinement_cost> = [];
      for (i in 0...n) {
        final target = tasks[i],
          q = sample(distances[i],
            target.pose,
            target.freedom,
            selection.candidates[controls[i]].q,
            true).q;
        final values = [for (curve in linearization) curve.evaluate(distances[i])];
        final known = [for (_ in q) false];
        for (j in prescribedJoints) known[j] = true;
        final columns:Array<Array<Float>> = [], spins:Array<Array<Float>> = [];
        for (c in 0...d) {
          final first = [for (_ in q) 0.0], taskFirst = [for (_ in 0...6) 0.0];
          if (c < prescribedJoints.length) {
            first[prescribedJoints[c]] = 1;
          }
          else {
            final centre = OrientationLattice.centre(target.pose, target.freedom);
            final reference = switch target.freedom {
              case Free:
                freeCentre;
              default:
                Quat(centre.qx, centre.qy, centre.qz, centre.qw);
            };
            final offset = prescribedJoints.length;
            final motion = OrientationDifferential.refine(reference,
              [0.0, 0, 0],
              [0.0, 0, 0],
              materia.motion.robot.RedundancySpline.SplineSample(swingX.evaluate(distances[i]).value,
              c == offset + 1 ? 1 : 0,
              0),
              materia.motion.robot.RedundancySpline.SplineSample(swingY.evaluate(distances[i]).value,
              c == offset + 2 ? 1 : 0,
              0),
              materia.motion.robot.RedundancySpline.SplineSample(values[offset].value, c == offset ? 1 : 0, 0));
            for (axis in 0...3) taskFirst[axis + 3] = motion.velocity[axis];
          }
          spins.push(taskFirst.slice(3));
          columns.push(PathDifferential.solve(group,
            q,
            {velocity: taskFirst, acceleration: [0.0, 0, 0, 0, 0, 0]},
            {known: known, first: first, second: [for (_ in q) 0.0]}).first);
        }
        final actual = refinedDerivatives(distances[i],
          q,
          target.pose,
          target.freedom,
          target.velocity,
          target.acceleration);
        for (j in 0...q.length) {
          if (!group.external[j] && !prescribedJoints.contains(j)) {
            var coefficients = [for (column in columns) column[j]],
              bias = q[j],
              firstBias = actual.first[j],
              secondBias = actual.second[j];
            for (c in 0...d) {
              bias -= coefficients[c] * values[c].value;
              firstBias -= coefficients[c] * values[c].first;
              secondBias -= coefficients[c] * values[c].second;
            }
            final limit = group.group.limitsOf(j);
            if (limit.lower < limit.upper)
              bounds.push(ConstrainedRefinement.bound(i, coefficients, limit.lower - bias, limit.upper - bias));
            // The ladder's cost is time-like joint motion; this is its
            // continuous, linearized form on the arm joint's rate.
            costs.push(ConstrainedRefinement.cost(i, coefficients, -firstBias, rateWeight(j), 1));
            final preferred = preferences?.armPosture(j);
            if (preferred != null)
              costs.push(ConstrainedRefinement.cost(i, coefficients, preferred - bias, JointPathPreferences.PER_METRE));
            clearanceCosts(costs, i, coefficients, bias, preferences?.armClearance(j));
            if (drives == null || controlDrives == null) continue;
            final timing:materia.motion.kinematics.PathDriveLimits = controlDrives;
            // Linearization error is absorbed by a fifth of each drive limit;
            // the exact recheck below holds the full limit.
            final feed = timing.feed[i], vmax = problem.request.velocity[j] * LINEARIZED_SHARE / feed;
            bounds.push(ConstrainedRefinement.bound(i, coefficients, -vmax - firstBias, vmax - firstBias, 1));
            final available = timing.acceleration[j] * LINEARIZED_SHARE
              - problem.request.velocity[j] * timing.feedGradient[i];
            if (available <= 0) throw 'Refinement joint $j cannot sustain feed $feed';
            final amax = available / (feed * feed);
            bounds.push(ConstrainedRefinement.bound(i, coefficients, -amax - secondBias, amax - secondBias, 2));
          }
        }
        final pinned = [for (_ in 0...d) false];
        if (orientation) {
          for (c in prescribedJoints.length...d) {
            final fixed = ToolFreedom.isFull(target.freedom) || (c > prescribedJoints.length && switch target.freedom {
              case FreeAboutTool:
                true;
              default:
                false;
            });
            final unit = [for (_ in 0...d) 0.0];
            unit[c] = 1;
            if (fixed) {
              bounds.push(ConstrainedRefinement.bound(i, unit, 0, 0));
              bounds.push(ConstrainedRefinement.bound(i, unit, 0, 0, 1));
              pinned[c] = true;
            } else if (c > prescribedJoints.length) {
              if (target.freedom is Cone(_, angle)) {
                final box = angle / Math.sqrt(2);
                bounds.push(ConstrainedRefinement.bound(i, unit, -box, box));
              }
            }
          }
        }
        if (problem.pinnedStart && i == 0) {
          for (c in 0...d) {
            if (!pinned[c]) {
              final unit = [for (_ in 0...d) 0.0];
              unit[c] = 1;
              bounds.push(ConstrainedRefinement.bound(i, unit, route[c][0], route[c][0]));
            }
          }
        }
        final desired = preferences?.orientationAt(target.pose);
        if (desired != null) {
          // Orientation preference: the reached rotation turns by each
          // coordinate's angular rate, so its rotation-vector error is linear.
          final reached = group.tcpPose(q).rotation();
          final error = Quat(desired.qx, desired.qy, desired.qz, desired.qw).multiply(reached.conjugate());
          final sign = error.w < 0 ? -1.0 : 1.0,
            length = Math.sqrt(error.x * error.x + error.y * error.y + error.z * error.z);
          final factor = length > 1e-12 ? sign * 2 * Math.atan2(length, sign * error.w) / length : 2.0;
          final vector = [factor * error.x, factor * error.y, factor * error.z];
          for (axis in 0...3) {
            var coefficients = [for (c in 0...d) spins[c][axis]], aim = vector[axis];
            for (c in 0...d) aim += coefficients[c] * values[c].value;
            costs.push(ConstrainedRefinement.cost(i, coefficients, aim, JointPathPreferences.PER_METRE));
          }
        }
        for (c in 0...d) {
          final unit = [for (_ in 0...d) 0.0], half = trust * bands[c][i];
          unit[c] = 1;
          if (Math.isFinite(half))
            bounds.push(ConstrainedRefinement.bound(i, unit, route[c][i] - half, route[c][i] + half));
          // The route itself is only a vanishing tie-break, so the costs
          // alone shape the path inside the bands.
          costs.push(ConstrainedRefinement.cost(i, unit, route[c][i], ROUTE_WEIGHT));
          if (c < prescribedJoints.length) {
            final joint = prescribedJoints[c];
            costs.push(ConstrainedRefinement.cost(i, unit, 0, rateWeight(joint), 1));
            final preferred = preferences?.armPosture(joint);
            if (preferred != null)
              costs.push(ConstrainedRefinement.cost(i, unit, preferred, JointPathPreferences.PER_METRE));
            clearanceCosts(costs, i, unit, 0, preferences?.armClearance(joint));
          }
        }
      }
      final fit = ConstrainedRefinement.fit(distances,
        {lower: lower, upper: upper, velocity: velocity, acceleration: acceleration}, controlDrives, bounds, costs);
      install(fit);
      // The first unreachable pose, or else the first broken drive limit.
      var geometry:Null<String> = null, rate:Null<String> = null, failed = -1;
      for (i in 0...fullDistances.length) {
        final target = fullTasks[i];
        try {
          final q = sample(fullDistances[i],
            target.pose,
            target.freedom,
            selection.candidates[i].q,
            true).q;
          if (drives != null && rate == null) {
            rate = rateViolation(drives, i,
              refinedDerivatives(fullDistances[i], q, target.pose, target.freedom, target.velocity,
              target.acceleration));
            if (rate != null) failed = i;
          }
        } catch (error:Exception) {
          geometry = '$error';
          failed = i;
          break;
        }
      }
      if (geometry == null && rate == null) {
        constrained = true;
        return;
      }
      if (!controls.contains(failed)) {
        controls.push(failed);
        controls.sort((a, b) -> std.Comparison.compare(a, b));
        useControls();
        continue;
      }
      if (geometry != null && trust > MIN_TRUST) {
        trust /= 2;
        continue;
      }
      if (geometry != null || steps == MAX_LINEARIZATIONS) {
        install(linearization);
        throw 'Refinement recheck failed: ${geometry ?? rate}';
      }
      linearization = fit;
      steps++;
    }
  }

  /** The ladder's limit-clearance preference on one joint, linear in the
   * coordinates as `coefficients . x + bias`: each side costs only its shortfall. */
  static function clearanceCosts(costs:Array<MotionKitNative.mk_refinement_cost>,
      i:Int,
      coefficients:Array<Float>,
      bias:Float,
      clearance:Null<{lower:Float, upper:Float}>):Void {
    if (clearance == null) return;
    costs.push(ConstrainedRefinement.cost(i,
      coefficients,
      clearance.lower - bias,
      JointPathPreferences.PER_METRE * JointPathPreferences.CLEARANCE,
      0,
      MotionKitNativeConstants.MK_COST_BELOW_TARGET));
    costs.push(ConstrainedRefinement.cost(i,
      coefficients,
      clearance.upper - bias,
      JointPathPreferences.PER_METRE * JointPathPreferences.CLEARANCE,
      0,
      MotionKitNativeConstants.MK_COST_ABOVE_TARGET));
  }

  /** Smallest share of a half-cell band the linearization is trusted with. */
  static inline final MIN_TRUST = 1 / 64;
  /** Sequential QP steps after the first fit; each re-linearizes the arm at the last fit. */
  static inline final MAX_LINEARIZATIONS = 3;
  /** The share of each drive limit the linearized fit may use. */
  static inline final LINEARIZED_SHARE = 0.8;
  /** Vanishing pull towards the route; it only makes the fit unique. */
  static inline final ROUTE_WEIGHT = 1e-6;

  /** The first drive limit the refined rates break at sample `i`, if any. */
  function rateViolation(drives:materia.motion.kinematics.PathDriveLimits,
      i:Int,
      rates:materia.motion.robot.PathDifferential.JointDerivatives):Null<String> {
    final feed = drives.feed[i];
    final distance = problem.samples[i].distance;
    for (j in 0...rates.first.length) {
      final v = Math.abs(rates.first[j]) * feed;
      final a = Math.abs(rates.second[j]) * feed * feed + Math.abs(rates.first[j]) * drives.feedGradient[i] * feed;
      if (v > problem.request.velocity[j] * (1 + 1e-6) || a > drives.acceleration[j] * (1 + 1e-6)) {
        final sustainable = feed * Math.min(v == 0 ? Math.POSITIVE_INFINITY : problem.request.velocity[j] / v,
          a == 0 ? Math.POSITIVE_INFINITY : Math.sqrt(drives.acceleration[j] / a));
        return 'joint $j at distance $distance cannot sustain feed $feed; sustainable feed at most $sustainable';
      }
    }
    return null;
  }

  /** Half the lattice cell around each control knot's route value, per
   * refined coordinate; infinite where the coordinate is not quantized. */
  function quantization(controls:Array<Int>, route:Array<Array<Float>>):Array<Array<Float>> {
    final result:Array<Array<Float>> = [];
    final offset = prescribedJoints.length;
    final rings = problem.tiltCount - 1;
    for (c in 0...route.length) {
      result.push([for (k in 0...controls.length) {
        final i = controls[k], layer = problem.samples[i];
        if (c < problem.externalJoints.length) problem.externalCells[i][c] / 2;
        else if (c < offset) problem.request.maxJump[prescribedJoints[c]] / 2;
        // Coordinates the task fixes keep their own exact bounds.
        else if (ToolFreedom.isFull(layer.freedom)) Math.POSITIVE_INFINITY;
        else if (c == offset) problem.rollCount > 1 ? Math.PI / problem.rollCount : Math.POSITIVE_INFINITY;
        else switch layer.freedom {
          // Swing is a tilt-azimuth chart: half a ring radially plus half an
          // azimuth step along the ring through the route's tilt.
          case Cone(_, _) | Free:
            final ring = switch layer.freedom {
              case Cone(_, half):
                half / rings;
              default:
                Math.PI / rings;
            };
            final tilt = Math.sqrt(route[offset + 1][k] * route[offset + 1][k]
              + route[offset + 2][k] * route[offset + 2][k]);
            ring / 2 + tilt * Math.PI / problem.azimuthCount;
          default:
            Math.POSITIVE_INFINITY;
        }
      }]);
    }
    return result;
  }

  /** Squared form of the ladder's time-like motion cost, weight * |dq| / v. */
  function rateWeight(joint:Int):Float {
    final w = (weights == null ? 1.0 : weights[joint]) / problem.request.velocity[joint];
    return w * w;
  }
  public function externalState(index:Int, distance:Float):materia.motion.robot.RedundancySpline.SplineSample {
    if (index < 0 || index >= problem.externalJoints.length) throw "Unknown refinement external axis";
    return external[index].evaluate(distance);
  }
  /** Task rates must describe the refined TCP pose, including its smoothed
   * orientation. External redundancy rates come directly from the spline. */
  public function derivatives(distance:Float,
      q:Array<Float>,
      taskVelocity:Array<Float>,
      taskAcceleration:Array<Float>,
      freeToolAxis:Bool = false):materia.motion.robot.PathDifferential.JointDerivatives {
    if (q == null || q.length != group.group.count()) throw "Refined derivatives require the complete configuration";
    final known = [for (_ in q) false];
    final first = [for (_ in q) 0.0];
    final second = [for (_ in q) 0.0];
    for (i in 0...external.length) {
      final j = prescribedJoints[i];
      final state = external[i].evaluate(distance);
      if (!Math.isFinite(q[j])
        || Math.abs(q[j] - state.value) > 1e-8) {
        throw "Differential configuration differs from its redundancy spline";
      }
      known[j] = true;
      first[j] = state.first;
      second[j] = state.second;
    }
    return PathDifferential.solve(group,
      q,
      {velocity: taskVelocity, acceleration: taskAcceleration},
      {known: known, first: first, second: second},
      1e-6,
      freeToolAxis);
  }
  public function orientationMotion(distance:Float,
      target:Transform3,
      freedom:OrientationPolicy,
      centreOmega:Array<Float>,
      centreAlpha:Array<Float>):materia.motion.robot.OrientationDifferential.OrientationMotion {
    final centre = OrientationLattice.centre(target, freedom);
    if (freedom.match(Free)) {
      // Authored rotation is unconstrained. Its movement must not inject
      // angular rates or put the selected start at an artificial pole.
      return OrientationDifferential.refine(freeCentre,
        [0.0, 0.0, 0.0],
        [0.0, 0.0, 0.0],
        swingX.evaluate(distance),
        swingY.evaluate(distance),
        roll.evaluate(distance));
    }
    return OrientationDifferential.refine(Quat(centre.qx, centre.qy, centre.qz, centre.qw),
      centreOmega,
      centreAlpha,
      swingX.evaluate(distance),
      swingY.evaluate(distance),
      roll.evaluate(distance));
  }
  /** The supplied six-dimensional rates describe OrientationLattice.centre,
   * including any changing cone axis. Spline swing/roll rates are added here. */
  public function refinedDerivatives(distance:Float,
      q:Array<Float>,
      target:Transform3,
      freedom:OrientationPolicy,
      centreVelocity:Array<Float>,
      centreAcceleration:Array<Float>):materia.motion.robot.PathDifferential.JointDerivatives {
    if (centreVelocity == null || centreAcceleration == null || centreVelocity.length != 6
      || centreAcceleration.length != 6) {
      throw "Refined task derivatives need six-dimensional centre rates";
    }
    final motion = orientationMotion(distance, target, freedom, centreVelocity.slice(3), centreAcceleration.slice(3));
    return derivatives(distance,
      q,
      centreVelocity.slice(0, 3).concat(motion.velocity),
      centreAcceleration.slice(0, 3).concat(motion.acceleration),
      problem.family == "XYZ+C+A" && !ToolFreedom.isFull(freedom));
  }
  /** Produce the complete refined path for timing, preserving curvature on
   * both sides of a geometric knot. The provider supplies exact task data. */
  public function refinePath(distances:Array<Float>,
      task:(Float) -> RefinementTarget):materia.motion.planner.JointPathSamples {
    if (distances == null || distances.length < 2 || task == null || distances[0] != problem.samples[0].distance
      || distances[distances.length - 1] != problem.samples[problem.samples.length
      - 1].distance) {
      throw "Refined path must cover the complete selected path range";
    }
    return refineRange(distances, task, 0);
  }

  /** Refine a timing section of the globally selected route. Distances and
   * task coordinates remain global, so redundancy splines are shared across
   * stops. The section task supplies its own one-sided endpoint derivatives. */
  public function refineSection(distances:Array<Float>,
      task:(Float) -> RefinementTarget):materia.motion.planner.JointPathSamples {
    if (distances == null
      || distances.length < 2 || task == null) {
      throw "Refinement section requires at least two samples and its task";
    }
    var first = -1;
    var last = -1;
    for (i in 0...problem.samples.length) {
      if (problem.samples[i].distance == distances[0]) first = i;
      if (problem.samples[i].distance == distances[distances.length - 1]) last = i;
    }
    if (first < 0 || last <= first) throw "Refinement section endpoints must be selected route knots";
    return refineRange(distances, task, first);
  }

  function refineRange(distances:Array<Float>,
      task:(Float) -> RefinementTarget, firstSample:Int):materia.motion.planner.JointPathSamples {
    for (i in 0...distances.length) {
      if (!Math.isFinite(distances[i])
        || (i > 0 && distances[i] <= distances[i - 1])) {
        throw "Refined path distances must increase finitely";
      }
    }
    final positions:Array<Array<Float>> = [];
    final first:Array<Array<Float>> = [];
    final second:Array<Array<Float>> = [];
    final before:Array<Array<Float>> = [];
    var previous = selection.candidates[firstSample].q.copy();
    for (i in 0...distances.length) {
      final distance = distances[i];
      final target = task(distance);
      if (target == null) throw 'Missing refinement task at distance $distance';
      final candidate = sample(distance,
        target.pose, target.freedom, previous, i == 0 && !problem.pinnedStart);
      var q = candidate.q.copy();
      if (i == 0) {
        var same = true;
        for (j in 0...q.length) {
          if (Math.abs(q[j] - previous[j]) > 1e-7) same = false;
        }
        // A pinned start is where the machine is. CandidateProblem already
        // checked it meets the first task sample within tolerance; an exact
        // re-solve of the authored pose would move it by that residual.
        if (same || (firstSample == 0 && problem.pinnedStart)) q = previous.copy();
      }
      final rates = refinedDerivatives(distance, q, target.pose, target.freedom, target.velocity, target.acceleration);
      var sameCurvature = true;
      for (row in 0...6) {
        if (target.acceleration[row] != target.accelerationBefore[row]) sameCurvature = false;
      }
      final incoming = sameCurvature ? rates : refinedDerivatives(distance,
        q,
        target.pose,
        target.freedom,
        target.velocity,
        target.accelerationBefore);
      positions.push(q);
      first.push(rates.first);
      second.push(rates.second);
      before.push(incoming.second);
      previous = q;
    }
    return materia.motion.planner.JointPathSamples(distances, positions, first, second, before);
  }
  public function sample(distance:Float,
      target:Transform3,
      freedom:OrientationPolicy,
      ?seed:Array<Float>,
      allowRelocation:Bool = false):LatticeCandidate {
    if (target == null || freedom == null) throw "Refinement needs a target and task freedom";
    final q = seed?.copy() ?? selection.candidates[0].q.copy();
    if (q.length != group.group.count()) throw "Refinement seed must contain the complete group";
    final previous = q.copy();
    final ranges:Array<ExternalAxisRange> = [];
    for (i in 0...external.length) {
      final j = prescribedJoints[i];
      final value = external[i].evaluate(distance).value;
      final limits = group.group.limitsOf(j);
      if (value < limits.lower
        || value > limits.upper) {
        throw 'Refined external axis exceeds limits at distance $distance';
      }
      q[j] = value;
      if (group.external[j]) ranges.push(ExternalAxisRange(j, value, value, 1));
    }
    final rotation = orientationMotion(distance, target, freedom, [0.0, 0.0, 0.0], [0.0, 0.0, 0.0]).rotation;
    final refined = Transform3(target.x, target.y, target.z, rotation.x, rotation.y, rotation.z, rotation.w);
    if (ToolFreedom.orientationError(refined, target, freedom)
      > problem.request.tolerance.orientation) {
      throw 'Refined orientation exceeds task freedom at distance $distance';
    }
    var best:Null<LatticeCandidate> = null;
    var bestDistance = Math.POSITIVE_INFINITY;
    var candidates:Array<LatticeCandidate>;
    if (numeric != null) {
      // Numeric IDs identify seeds rather than geometric branches. Continue
      // the selected physical lift with one seed and the same jump guards.
      candidates = [for (c in numeric.branchesFromNeighbours(refined,
        [q],
        q,
        OrientationPolicy.Fixed,
        false,
        internalJoints)) LatticeCandidate(c.q,
        [for (_ in c.q) 0],
        [for (_ in problem.externalJoints) 0],
        {roll: 0, tilt: 0, azimuth: 0},
        {branch: c.branch, singular: 0, singularityKnown: false})];
    } else if (cartesian != null) {
      candidates = cartesian.sample(refined, q, OrientationPolicy.Fixed, 1, 1, 1);
    } else if (sampler != null) {
      candidates = sampler.sample(refined,
        q,
        OrientationPolicy.Fixed,
        ranges,
        {
          rollCount: 1,
          tiltRings: 1,
          azimuthCount: 1,
          maxJump: allowRelocation ? null : problem.request.maxJump
        });
    } else {
      throw "Analytic path refiner has no candidate sampler";
    }
    final configuration = problem.configuration;
    for (c in candidates) {
      if ((numeric != null || c.branch == branch)
        && (configuration == null || configuration.accepts(c.configuration))) {
        var d = 0.0;
        var legal = true;
        for (j in 0...q.length) {
          d += Math.abs(c.q[j] - q[j]);
          if (!allowRelocation && Math.abs(c.q[j] - previous[j]) > problem.request.maxJump[j] + 1e-12) legal = false;
        }
        if (legal && d < bestDistance) {
          best = c;
          bestDistance = d;
        }
      }
    }
    if (best == null) throw 'Selected analytic branch is unreachable or exceeds joint jumps at distance $distance';
    final checked = group.tcpPose(best.q);
    if (PoseMath.distance(checked, target) > problem.request.tolerance.position || ToolFreedom.orientationError(checked,
      target,
      freedom) > problem.request.tolerance.orientation) {
      throw 'Refined analytic pose exceeds task tolerance at distance $distance';
    }
    return best;
  }
}

/** Centre rates are six-dimensional spatial derivatives: linear then angular. */
class RefinementTarget {
  public final velocity:Array<Float>;
  public final acceleration:Array<Float>;
  public final accelerationBefore:Array<Float>;
  public function new(public final pose:Transform3,
      public final freedom:OrientationPolicy,
      velocity:Array<Float>,
      acceleration:Array<Float>,
      ?accelerationBefore:Array<Float>) {
    if (freedom == null || velocity == null
      || acceleration == null || velocity.length != 6 || acceleration.length != 6 || (accelerationBefore != null
      && accelerationBefore.length != 6)) {
      throw "Refinement targets require a pose and spatial derivatives";
    }
    this.velocity = velocity.copy();
    this.acceleration = acceleration.copy();
    this.accelerationBefore = accelerationBefore?.copy() ?? acceleration.copy();
    for (values in [this.velocity, this.acceleration, this.accelerationBefore]) {
      for (value in values) {
        if (!Math.isFinite(value)) throw "Refinement task derivatives must be finite";
      }
    }
  }
}
