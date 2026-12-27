import TrajectoryCore;
import motionkit.axis.MotionAxisBlueprint;
import motionkit.path.ArcSegment;
import motionkit.path.CornerBlender;
import motionkit.path.GeometricPath;
import motionkit.planner.AffinePathTiming;
import motionkit.planner.PathTimingBackend;
import motionkit.planner.ToppraPathTiming;
import motionkit.program.MotionOp;
import motionkit.program.MotionProgram;
import motionkit.robot.AxisKinematics;
import motionkit.robot.MotionSystemBlueprint;
import motionkit.robot.ProgramCompiler;
import motionkit.robot.StartTolerances;
import motionkit.testing.RouterContourFixture;
import motionkit.trajectory.ExecutionPlan;
import motionkit.trajectory.InputShaper;
import motionkit.trajectory.ValidationLimits;
import robotkit.model.Joint;
import robotkit.model.JointType;
import robotkit.model.Link;
import robotkit.model.RobotModel;
import std.Int64;
import std.fs.Files;
import std.json.Json;
import std.json.JsonObject;
import std.json.JsonValue;
import std.text.StringBuilder;

/** Source-timing ablation only. These variants are not executor policies and
 * do not claim that a hold or override can execute without its certificate.
 */
private class PublicationReserveAblation extends motionkit.robot.PublishedPathClockSettings {
  final mode:String;
  public function new(mode:String, width:Int, restart:Float) {
    super(0.001, width, 0.001, restart);
    if (mode != "none"
      && mode != "filter" && mode != "restart" && mode != "full") {
      throw "Unknown publication-reserve ablation";
    }
    this.mode = mode;
  }
  override public function planningDerivativeBounds():{first:Float, second:Float} {
    return switch mode {
      case "none":
        {first: 0.0, second: 0.0};
      case "filter":
        derivativeBounds();
      case "restart":
        var bounds = restartBounds();
        {
          first: bounds.acceleration, second: bounds.jerk
        };
      case _:
        super.planningDerivativeBounds();
    };
  }
}

private typedef SamplerConfig = {
  var backend:String;
  var clockAdmission:{accelerationStepMPerS2:Float, source:String};
  var entry:String;
  var shaping:{kind:String, frequencyHz:Float, dampingRatio:Float};
  var jerkX:Float;
  var jerkY:Float;
  var jerkZ:Float;
  var jerkSource:String;
  var dt:Float;
}

/** Offline FE excitation from the normal compiler, never an execution backend.
    The Cartesian fixture supplies stated axis bounds, not a selected drive model. */
class RouterContourSampler {
  /** Authored XY geometry for the existing modal-history CSV consumer. */
  static function describe(path:GeometricPath):Array<JsonValue> {
    return [for (piece in path.primitives) cadkit.parametric.DocumentCodec.toJsonValue(switch piece.kind() {
      case Line:
        var a = piece.pointAt(0), b = piece.pointAt(piece.length());
        {
          kind: "line", start: [a.x, a.y], end: [b.x, b.y]
        };
      case Arc:
        var arc = cast(piece, ArcSegment);
        {
          kind: "arc",
          center: [arc.center.x, arc.center.y], radius: arc.radius, startAngle: arc.startAngle,
          sweepAngle: arc.sweepAngle
        };
      default:
        throw "Router authored export requires lines and XY arcs";
    })];
  }

  static function number(raw:JsonObject, name:String):Float {
    var value = raw.field(name);
    var result:Null<Float> = value == null ? null : switch value {
      case Integer(v): v.toFloat();
      case Number(v): v;
      default: null;
    };
    if (result == null) throw 'Numeric field required: $name';
    if (!Math.isFinite(result)) throw 'Finite field required: $name';
    return result;
  }
  static function text(raw:JsonObject, name:String):String {
    var value = raw.field(name);
    var result:Null<String> = value == null ? null : switch value {
      case Text(s): s;
      default: null;
    };
    if (result == null) throw 'Text field required: $name';
    return result;
  }
  static function peakRssKiB():Int {
    for (line in Files.readText("/proc/self/status").unwrap().split("\n")) {
      if (line.startsWith("VmHWM:")) {
        var value = (switch Int.parse(line.substr(6).split("kB")[0].trim()) {
          case Ok(v): v;
          case Err(_): null;
        });
        if (value != null && value > 0) return value;
      }
    }
    throw "Linux compilation peak RSS is unavailable";
  }
  static function main():Void run(std.process.Environment.arguments());

  public static function run(args:Array<String>):Void {
    if (args.length != 2) throw "RouterContourSampler config.json output-prefix";
    var raw = Json.parse(Files.readText(args[0]).unwrap()).unwrap().asObject();
    if (raw == null) throw "Router contour config must be a JSON object";
    var control = raw.field("control");
    if (control != null && control != std.json.JsonValue.Null)
      throw "Controlled router histories require the published executor producer";
    var shapeVal = raw.field("shaping");
    var shape = shapeVal?.asObject();
    if (shape == null) throw "Explicit shaping configuration required";
    var admissionVal = raw.field("clockAdmission");
    var admission = admissionVal?.asObject();
    if (admission == null) throw "Explicit clock admission allocation required";
    var config:SamplerConfig = {
      clockAdmission: {
        accelerationStepMPerS2: number(admission, "accelerationStepMPerS2"),
        source: text(admission, "source")
      },
      shaping: {
        kind: text(shape, "kind"),
        frequencyHz: number(shape, "frequencyHz"),
        dampingRatio: number(shape, "dampingRatio")
      },
      backend: text(raw, "backend"),
      entry: text(raw, "entry"),
      dt: number(raw, "dt"),
      jerkX: number(raw, "jerkX"),
      jerkY: number(raw, "jerkY"),
      jerkZ: number(raw, "jerkZ"),
      jerkSource: text(raw, "jerkSource")
    };
    if (config.entry != "none" && config.entry != "rapid-x") throw "Unknown contour entry";
    if (config.backend != "affine" && config.backend != "toppra") throw "Unknown contour timing backend";
    if (config.shaping.kind != "none"
      && config.shaping.kind != "zv" && config.shaping.kind != "zvd") {
      throw "Unknown distance shaping policy";
    }
    if (config.shaping.kind == "none" && (config.shaping.frequencyHz != 0
      || config.shaping.dampingRatio != 0)) {
      throw "Unshaped policy must have zero shaping frequency/damping";
    }
    if (config.shaping.kind != "none" && config.backend != "affine") throw "Distance shaping requires affine timing";
    if (!Math.isFinite(config.dt) || config.dt <= 0 || config.dt > 0.001) throw "Use a positive timestep at most 1 ms";
    if (config.jerkSource == null
      || config.jerkSource.trim().length == 0) {
      throw "Explicit jerk provenance required";
    }
    if (config.clockAdmission.accelerationStepMPerS2 <= 0 || config.clockAdmission.source.trim().length
      == 0) {
      throw "Positive clock acceleration allocation and provenance required";
    }
    var jerks = [config.jerkX, config.jerkY, config.jerkZ];
    var ablation = std.process.Environment.variable("MOTIONKIT_ROUTER_RESERVE_ABLATION");
    var reserveSettings:Null<PublicationReserveAblation> = null;
    var driveJerks = jerks, driveSource = config.jerkSource, publicationSeconds = 10.0;
    if (ablation != null) {
      if (config.backend != "affine") throw "Publication ablation requires affine timing";
      driveJerks = [number(raw, "driveJerkX"), number(raw, "driveJerkY"), number(raw, "driveJerkZ")];
      driveSource = text(raw, "driveSource");
      var widthText = std.process.Environment.variable("MOTIONKIT_ROUTER_RESERVE_WIDTH"),
        restartText = std.process.Environment.variable("MOTIONKIT_ROUTER_RESTART_HORIZON"),
        windowText = std.process.Environment.variable("MOTIONKIT_ROUTER_PUBLICATION_SECONDS");
      var width:Null<Int> = widthText == null ? 60 : (switch Int.parse(widthText.trim()) {
        case Ok(v): (v:Null<Int>);
        case Err(_): null;
      });
      if (width == null) throw "Invalid diagnostic filter width";
      reserveSettings = new PublicationReserveAblation(ablation,
        width,
        restartText == null ? 1.0 : Float.parse(restartText.trim()).unwrapOr(Float.NaN));
      publicationSeconds = windowText == null ? 1.0 : Float.parse(windowText.trim()).unwrapOr(Float.NaN);
      if (!Math.isFinite(publicationSeconds) || publicationSeconds <= 0) throw "Invalid diagnostic publication window";
      for (value in driveJerks) {
        if (!Math.isFinite(value)
          || value <= 0) {
          throw "Explicit positive physical drive jerk required";
        }
      }
    }
    var model = new RobotModel("unmeasured-router-cartesian-timing-fixture");
    var links = [for (i in 0...4) model.addLink(new Link('link-$i'))];
    var axes:Array<MotionAxisBlueprint> = [];
    var ids = ["x", "y", "z"];
    var limits = new ValidationLimits(3, Int64.ofInt(1), Int64.ofInt(0));
    for (i in 0...3) {
      if (!Math.isFinite(jerks[i]) || jerks[i] <= 0) throw "Positive finite per-axis jerk required";
      var joint = model.addJoint(new Joint(ids[i], JointType.Prismatic, links[i], links[i + 1]));
      joint.axis = [i == 0 ? 1.0 : 0.0, i == 1 ? 1.0 : 0.0, i == 2 ? 1.0 : 0.0];
      joint.limits.lower = -0.5;
      joint.limits.upper = 3.5;
      joint.limits.velocity = 40 / 60;
      joint.limits.maxAcceleration = 3;
      joint.limits.setJerk(driveJerks[i], driveSource);
      axes.push(new MotionAxisBlueprint(ids[i], [ids[i]], -0.5, 3.5, 40 / 60, 3));
      limits.position(i, -0.5, 3.5);
      limits.velocity(i, 40 / 60);
      limits.acceleration(i, 3);
      limits.jerk(i, driveJerks[i]);
    }
    // Two independently rounded endpoints own one executor tick together.
    // Use the authored physical V/A in their respective units, rather than
    // claims finer than the 1 ns clock. Pointwise drive limits are unchanged.
    var executorContinuity = {
      resolutionNs: 1,
      positionStepM: (40 / 60) * 1e-9,
      velocityStepMPerS: 5.960464477539063e-8,
      clockVelocityStepMPerS: 3e-9,
      source: "C0: 1 ns at authored 40 m/min; C1: max(1 ns at 3 m/s², RKD6 binary32 c1 ULP at 40 m/min), unit actuator ratio"
    };
    limits.continuity(0, executorContinuity.positionStepM);
    limits.continuity(1, executorContinuity.velocityStepMPerS);
    if (config.backend == "affine") {
      limits.continuity(2, 1e-8);
      limits.admitClockSteps(new trajectorykit.validation.ClockStepAdmission(Int64.ofInt(4),
        Int64.ofInt(1),
        [for (id in ["x", "y", "z"]) id == "z" ? null : new trajectorykit.validation.ClockStepCoordinate(id,
        "m",
        config.clockAdmission.accelerationStepMPerS2,
        2.384185791015625e-7,
        config.clockAdmission.source
        + "; unit-ratio RKD6 binary32 c2 quantum at A<=3 m/s2; full endpoint arithmetic remains certified; computed/unmeasured fixture")]));
    }
    var solver = new AxisKinematics(MotionSystemBlueprint.fromRobotModel(model, axes));
    var backend:Null<PathTimingBackend> = config.backend == "toppra" ? new ToppraPathTiming() : null;
    if (config.shaping.kind != "none") {
      backend = new AffinePathTiming(1e-6,
        solver.affineMap(),
        InputShaper.named(config.shaping.kind, config.shaping.frequencyHz, config.shaping.dampingRatio).impulses);
    }
    var compiler = new ProgramCompiler(solver,
      limits,
      "work",
      [40 / 60, 40 / 60, 40 / 60],
      [3, 3, 3],
      jerks,
      [for (_ in 0...3) config.jerkSource],
      StartTolerances.uniform(3, 1e-8, 1e-6, 1e-6),
      backend,
      0.005,
      0.5,
      1e-6,
      1e-6,
      null,
      null,
      null,
      ["x", "y", "z"]) {
        maximumPathPlanSeconds = publicationSeconds,
        publicationClock = reserveSettings
      };
    var fixture = RouterContourFixture.build(config.entry);
    var authored = fixture.authored, motionGeometry = fixture.motion, blended = fixture.blended;
    var path = fixture.path, arcs = fixture.arcs, blends = fixture.blends, tolerance = RouterContourFixture.TOLERANCE;
    var program = new MotionProgram([MotionOp.FollowPath(path,
      "work",
      config.entry == "rapid-x" ? 40 / 60 : 20 / 60,
      [])]);
    var start = motionGeometry.pointAt(0),
      began = std.time.Clock.processCpuTime(),
      beganWall = std.time.Clock.unixTime();
    var compiled = compiler.compile(program, [start.x, start.y, start.z], Int64.ofInt(1));
    var planningCpu = std.time.Clock.processCpuTime() - began, planningWall = std.time.Clock.unixTime() - beganWall;
    var planningPeakRss = peakRssKiB();
    var plans:Array<ExecutionPlan> = [];
    var ends:Array<Float> = [], duration = 0.0, segments = 0;
    for (block in compiled.blocks) {
      for (plan in block.plans) {
        plans.push(plan);
        duration += plan.durationSeconds;
        ends.push(duration);
        segments += plan.segmentDurations().length();
        for (index in [TrajectoryCoreConstants.MK_CHECK_VELOCITY,
          TrajectoryCoreConstants.MK_CHECK_ACCELERATION]) {
          if (plan.report.checks[index].status
            != TrajectoryCoreConstants.MK_CHECK_PASSED) {
            throw 'Contour certificate $index missing: ${plan.report.checks[index].status}';
          }
        }
        var continuity = plan.report.checks[TrajectoryCoreConstants.MK_CHECK_CONTINUITY].status;
        // The aggregate report remains unchecked when TOPP-RA's C2 is unclaimed;
        // requested C0/C1 failures still reject ExecutionPlan.create above.
        if (continuity == TrajectoryCoreConstants.MK_CHECK_FAILED || (config.backend == "affine"
          && continuity != TrajectoryCoreConstants.MK_CHECK_PASSED)) {
          throw "Contour continuity certificate missing";
        }
        if (config.backend == "affine" && plan.report.checks[TrajectoryCoreConstants.MK_CHECK_JERK].status
          != TrajectoryCoreConstants.MK_CHECK_PASSED) {
          throw "Contour jerk certificate missing";
        }
      }
    }
    if (plans.length == 0) throw "Contour compiler emitted no plans";
    var output = new StringBuilder();
    output.append("t,x,y,vx,vy,ax,ay,jx,jy\n");
    var planIndex = 0, begin = 0.0, count = Math.ceil(duration / config.dt);
    var processStart = 0.0, foundEntry = config.entry == "none";
    function positionAt(time:Float):Array<Float> {
      var index = 0, offset = 0.0;
      while (index + 1 < plans.length && time > ends[index]) {
        offset = ends[index];
        index++;
      }
      return plans[index].evaluatePositions(Math.max(0, Math.min(plans[index].durationSeconds, time - offset)));
    }
    for (i in 0...(count + 1)) {
      var time = i == count ? duration : i * config.dt;
      while (planIndex + 1 < plans.length && time > ends[planIndex]) {
        begin = ends[planIndex];
        planIndex++;
      }
      var local = Math.max(0, Math.min(plans[planIndex].durationSeconds, time - begin));
      var state = plans[planIndex].evaluate(local);
      if (!foundEntry && state.positions[0] >= 0.01) {
        var lo = Math.ffloor(Math.max(0, time - config.dt) * 1e9), hi = Math.fceil(time * 1e9);
        while (hi - lo > 1) {
          var middle = Math.ffloor((lo + hi) / 2);
          if (positionAt(middle / 1e9)[0] >= 0.01) hi = middle;
          else lo = middle;
        }
        processStart = hi / 1e9;
        foundEntry = true;
      }
      output.append([
        time,
        state.positions[0],
        state.positions[1],
        state.velocities[0],
        state.velocities[1],
        state.accelerations[0],
        state.accelerations[1],
        state.jerks[0],
        state.jerks[1]
      ].join(",") + "\n");
    }
    if (!foundEntry) throw "Rapid entry did not reach the cutting contour";
    Files.writeText(args[1] + ".csv", output.toString()).unwrap();
    var metadata = {
      fixture: "notched-panel-circular-corners",
      units: "metres-seconds",
      config: config,
      physicalDriveJerk: driveJerks,
      physicalDriveJerkSource: driveSource,
      publicationAblation: reserveSettings == null ? null : {
        mode: ablation,
        widthPeriods: reserveSettings.widthPeriods,
        restartHorizonSeconds: reserveSettings.restartHorizonSeconds,
        windowSeconds: publicationSeconds,
        derivatives: reserveSettings.planningDerivativeBounds(),
        scope: "Source timing only; ablated reservations do not qualify executor hold/override"
      },
      executorContinuity: executorContinuity,
      geometry: describe(authored),
      processStartTimeS: processStart,
      entryDistanceM: config.entry == "rapid-x" ? 0.3 : 0.0,
      blendToleranceM: tolerance,
      geometryReserveM: tolerance * CornerBlender.GEOMETRY_SHARE,
      arcs: arcs,
      blends: blends,
      blendDiagnostics: blended.diagnostics,
      notes: compiled.notes,
      durationS: duration,
      planningCpuS: planningCpu,
      planningWallS: planningWall,
      planningPeakRssKiB: planningPeakRss,
      memoryScope: "Linux process VmHWM after compilation; includes VM startup, excludes CSV construction",
      cpuClock: "std.time.Clock.processCpuTime; sub-tick planning may report zero",
      plans: plans.length,
      segments: segments,
      certificates: [for (plan in plans) {
        checks: [for (index in 0...TrajectoryCoreConstants.MK_CHECK_COUNT) {
          kind: index, status: plan.report.checks[index].status, method: plan.report.checks[index].method,
          joint: plan.report.checks[index].joint, value: plan.report.checks[index].value,
          limit: plan.report.checks[index].limit, tolerance: plan.report.checks[index].tolerance
        }]
      }],
      jerkCertified: config.backend == "affine",
      hardware: "assumed class; no drive selected or measured; replace after SR6-C"
    };
    Files.writeText(args[1] + ".json", Json.print(materia.project.CanonicalJson.toJsonValue(metadata), "  ")).unwrap();
    compiled.dispose();
    println("ROUTER_CONTOUR " + Json.print(materia.project.CanonicalJson.toJsonValue(metadata)));
  }
}
