package materia.component.commands;

import materia.cad.Shape;
import materia.cad.modeling.Part;
import materia.cad.parametric.BlueprintCompiler;
import materia.cad.parametric.BlueprintCompiler.CompiledBlueprint;
import materia.cad.parametric.BlueprintIntegrity;
import materia.cad.parametric.PlacementFrames;
import materia.component.Blueprint.BlueprintPose;
import materia.component.ComponentRegistry;
import materia.component.MassBudget;
import materia.component.MassBudget.BodyMassProps;
import materia.component.MassBudget.InertiaTensor6;
import materia.component.commands.BlueprintCommandService;
import materia.component.commands.BlueprintMotionRender.BlueprintMotionKeyframe;
import materia.component.commands.BlueprintMotionRender.BlueprintMotionRenderOptions;
import materia.component.commands.BlueprintMotionRender.BlueprintMotionRenderResult;
import materia.image.ShadedMeshRenderer.ShadedMeshRenderBackend;
import materia.project.authoring.AssemblyMassEvaluator;
import materia.project.authoring.ComponentAssembly.AssemblyMate;
import materia.project.authoring.ComponentAssembly.EvaluatedAssembly;
import materia.spatial.Vec3;

/** One swept joint and the travel it is sampled over. */
internal struct SweepJoint {
  public final key:String;
  public final mate:AssemblyMate;
  public final prismatic:Bool;
  public final min:Float;
  public final max:Float;
}

/** An axis-aligned box in millimetres. */
internal struct SweepBox {
  public final minX:Float;
  public final minY:Float;
  public final minZ:Float;
  public final maxX:Float;
  public final maxY:Float;
  public final maxZ:Float;

  public function union(o:SweepBox):SweepBox
    return SweepBox(Math.min(minX, o.minX), Math.min(minY, o.minY), Math.min(minZ, o.minZ), Math.max(maxX, o.maxX),
      Math.max(maxY, o.maxY), Math.max(maxZ, o.maxZ));

  public function overlaps(o:SweepBox):Bool
    return minX <= o.maxX && o.minX <= maxX && minY <= o.maxY && o.minY <= maxY && minZ <= o.maxZ && o.minZ <= maxZ;

  /** The axis-aligned box around this one after `pose`; exact for translations and right-angle turns. */
  public function posed(pose:BlueprintPose):SweepBox {
    var out:Null<SweepBox> = null;
    for (corner in 0...8) {
      final p = pose.transformPoint((corner & 1) == 0 ? minX : maxX, (corner & 2) == 0 ? minY : maxY,
        (corner & 4) == 0 ? minZ : maxZ);
      final point = SweepBox(p.x, p.y, p.z, p.x, p.y, p.z);
      out = out == null ? point : out.union(point);
    }
    return out ?? this;
  }

  public function toBounds():BlueprintBounds
    return BlueprintBounds(BlueprintVec3(minX.roundTo(3), minY.roundTo(3), minZ.roundTo(3)),
      BlueprintVec3(maxX.roundTo(3), maxY.roundTo(3), maxZ.roundTo(3)),
      BlueprintVec3((maxX - minX).roundTo(3), (maxY - minY).roundTo(3), (maxZ - minZ).roundTo(3)));
}

/** What is measured once per occurrence. The compiled solid is borrowed. */
internal struct SweepBody {
  public final id:String;
  public final compiled:CompiledBlueprint;
  public final localBounds:SweepBox;
  public final mass:BodyMassProps;
}

/** A colliding pair, accumulated over the samples. */
private final class ClashRecord {
  public var worstVolume:Float = 0.0;
  public var worstQ:Array<Float> = [];
  public var count:Int = 0;
  public var atHome:Bool = false;

  public function new(public final a:String, public final b:String, public final firstQ:Array<Float>) {}
}

/** A driven joint as one of its drivers feels it. */
internal struct Reflection {
  public final mate:AssemblyMate;
  /** The occurrences the driven joint itself carries. */
  public final moved:Array<String>;
  public final massKg:Float;
  /** Driven travel per driver travel in SI units (m or rad per m or rad), through the whole chain of couplings. */
  public final gain:Float;
}

/** One joint's load at one pose: the part that is there at rest, and the mass or inertia to accelerate. */
internal struct PoseLoad {
  public final still:Float;
  public final inertia:Float;
  /** Signed force or torque along the joint axis that holds the moved parts against gravity. */
  public final hold:Float;
  /** Sliding friction, which opposes motion. */
  public final friction:Float;
}

/** A kinematic mate that has its own actuator, with every name a request may call it by. */
internal struct DriverMate {
  public final key:String;
  public final mate:AssemblyMate;
  public final names:Array<String>;
}

/** The largest loads of one joint so far. */
internal final class LoadRecord {
  public var staticLoad:Float = 0.0;
  public var peakLoad:Float = -1.0;
  public var worstQ:Array<Float> = [];

  /**
   * `moved` and `massKg` cover everything the actuator moves; `own` is what its joint carries with the driven
   * joints held still, and `reflections` are the driven joints it works through couplings.
   */
  public function new(public final moved:Array<String>, public final massKg:Float, public final own:Array<String>,
      public final ownMassKg:Float, public final reflections:Array<Reflection>) {}
}

internal typedef SweepSettings = {
  final linearAccel:Float;
  final angularAccel:Float;
  final friction:Float;
}

/**
 * The kinematic motion sweep behind `blueprint.sweep_motion` and the editor's "Sweep Motion" command. Poses are
 * solved from pure data over solids compiled once by the caller; every posed shape is closed before `run` returns.
 *
 * Results describe the sampled poses only: a collision or extreme that lies between two samples is not seen.
 * Joints inside flexible sub-assemblies stay where they are.
 *
 * A coupled joint is not sized itself. Its load is reflected onto each driver by virtual work: with a gain `k` of
 * driven travel per driver travel, the driver holds `|k|` times its static load and accelerates `k^2` times its
 * mass or inertia. Loads add in magnitude, so joints that balance each other are not credited for it.
 */
final class BlueprintMotionSweep {
  public static inline final GRAVITY_MS2 = 9.81;
  static inline final DEFAULT_STEPS = 5;
  static inline final DEFAULT_MAX_SAMPLES = 64;
  static inline final DEFAULT_LINEAR_ACCEL = 2.0;
  static inline final DEFAULT_ANGULAR_ACCEL = 5.0;
  static inline final DEFAULT_FRICTION = 0.15;

  /** Sweeps `assembly`, borrowing one compiled solid per occurrence from `compiledByOcc`. */
  public static function run(assembly:EvaluatedAssembly, registry:ComponentRegistry,
      compiledByOcc:Map<String, CompiledBlueprint>, request:BlueprintSweepMotionRequest,
      ?path:String, ?renderBackend:ShadedMeshRenderBackend):Result<BlueprintSweepMotionResult, String> {
    final solved = try solveTopology(assembly, compiledByOcc);
    final warnings:Array<String> = [];
    final joints = try sweptJoints(solved, request, warnings);
    final bodies = try measure(solved, registry, compiledByOcc);
    final settings:SweepSettings = {
      linearAccel: request.linearAccelMs2 ?? DEFAULT_LINEAR_ACCEL,
      angularAccel: request.angularAccelRadS2 ?? DEFAULT_ANGULAR_ACCEL,
      friction: request.frictionCoeff ?? DEFAULT_FRICTION
    };
    for (value in [settings.linearAccel, settings.angularAccel, settings.friction]) {
      if (!Math.isFinite(value) || value < 0.0)
        return Err("Accelerations and friction must be finite and not negative");
    }
    final samples = schedule(joints, request, warnings);

    final loads = try loadRecords(solved, registry, joints, bodies, warnings);

    final allowed = allowedVolumes(solved);
    final ids = [for (occ in solved.resolved) occ.id];
    final envelopes = Map<String, SweepBox>();
    final sharedVolumes = Map<String, Float>();
    final clashes = Map<String, ClashRecord>();
    final clashOrder:Array<ClashRecord> = [];

    for (sample in 0...samples.length) {
      final q = samples[sample];
      final posed = try solved.withJointValues(overrides(joints, q), registry);
      final poses = Map<String, BlueprintPose>();
      for (occ in posed.resolved) {
        if (!occ.pose.isValid()) return Err('Occurrence #${occ.id} has an invalid pose');
        poses.set(occ.id, occ.pose);
      }

      final boxes = Map<String, SweepBox>();
      for (id in ids) {
        final body = bodies.get(id);
        final pose = poses.get(id);
        if (body == null || pose == null) continue;
        final box = body.localBounds.posed(pose);
        boxes.set(id, box);
        final held = envelopes.get(id);
        envelopes.set(id, held == null ? box : held.union(box));
      }

      for (found in interference(ids, bodies, poses, boxes, allowed, sharedVolumes)) {
        final key = '${found.a}|${found.b}';
        var record = clashes.get(key);
        if (record == null) {
          record = ClashRecord(found.a, found.b, q);
          clashes.set(key, record);
          clashOrder.push(record);
        }
        record.count++;
        if (sample == 0) record.atHome = true;
        if (found.volume > record.worstVolume) {
          record.worstVolume = found.volume;
          record.worstQ = q;
        }
      }

      for (i in 0...joints.length) accumulateLoad(joints[i], loads[i], posed, bodies, settings, q);
    }

    var envelope:Null<SweepBox> = null;
    final occurrenceEnvelopes:Array<BlueprintOccurrenceEnvelope> = [];
    for (id in ids) {
      final box = envelopes.get(id);
      if (box == null) continue;
      envelope = envelope == null ? box : envelope.union(box);
      occurrenceEnvelopes.push(BlueprintOccurrenceEnvelope(id, box.toBounds()));
    }

    var midStroke = 0;
    final dynamicClashes:Array<BlueprintDynamicClash> = [];
    for (record in clashOrder) {
      if (!record.atHome) midStroke++;
      dynamicClashes.push(BlueprintDynamicClash(record.a, record.b, coordinates(joints, record.firstQ),
        coordinates(joints, record.worstQ), record.worstVolume.roundTo(3), record.count, !record.atHome));
    }

    final actuatorLoads:Array<BlueprintActuatorLoadInfo> = [];
    for (i in 0...joints.length) {
      final joint = joints[i];
      final load = loads[i];
      actuatorLoads.push(BlueprintActuatorLoadInfo(joint.key, joint.mate.kind, joint.prismatic ? "mm" : "deg",
        load.massKg.roundTo(6), load.moved, load.staticLoad.roundTo(6), Math.max(load.peakLoad, 0.0).roundTo(6),
        joint.prismatic ? "N" : "N*m", coordinates(joints, load.worstQ)));
    }

    var writtenRenderPath:Null<String> = null;
    final renderOut = request.renderOutputPath;
    if (renderOut != null) {
      final frameCount = (request.renderFrames ?? 4).clamp(2, 8);
      final keyframes = try sampleSweepKeyframes(solved, registry, joints, bodies, allowed, sharedVolumes,
        frameCount);
      final renderOpts:BlueprintMotionRenderOptions = {
        width: request.renderWidth,
        height: request.renderHeight,
        perspective: request.perspective,
        backend: request.backend
      };
      _ = try BlueprintMotionRender.renderFilmstripPng(solved, id -> compiledByOcc.get(id), keyframes, renderOut,
        renderOpts, renderBackend);
      writtenRenderPath = renderOut;
    }

    return Ok(BlueprintSweepMotionResult("component_assembly", path, dynamicClashes.length == 0, solved.name,
      samples.length, joints.length, envelope?.toBounds(), occurrenceEnvelopes, dynamicClashes, midStroke,
      actuatorLoads, warnings, writtenRenderPath));
  }

  /**
   * Sample `frameCount` (clamped to `2..8`) evenly spaced poses across all bounded driver joints,
   * highlight any interfering occurrences in alert red, and write a horizontal filmstrip PNG.
   */
  public static function renderFilmstrip(assembly:EvaluatedAssembly, registry:ComponentRegistry,
      compiledByOcc:Map<String, CompiledBlueprint>, outputPath:String, frameCount:Int,
      ?options:BlueprintMotionRenderOptions,
      ?renderBackend:ShadedMeshRenderBackend):Result<{
        render:BlueprintMotionRenderResult,
        jointCount:Int,
        clashCount:Int
      }, String> {
    final solved = try solveTopology(assembly, compiledByOcc);
    final warnings:Array<String> = [];
    final joints = try sweptJoints(solved, BlueprintSweepMotionRequest(), warnings);
    final bodies = try measure(solved, registry, compiledByOcc);
    final allowed = allowedVolumes(solved);
    final sharedVolumes = Map<String, Float>();
    final clamped = frameCount.clamp(2, 8);
    final keyframes = try sampleSweepKeyframes(solved, registry, joints, bodies, allowed, sharedVolumes, clamped);
    var clashCount = 0;
    for (kf in keyframes) {
      if (kf.clashingIds != null && kf.clashingIds.length > 0) clashCount++;
    }
    final rendered = try BlueprintMotionRender.renderFilmstripPng(solved, id -> compiledByOcc.get(id), keyframes,
      outputPath, options, renderBackend);
    return Ok({render: rendered, jointCount: joints.length, clashCount: clashCount});
  }

  static function sampleSweepKeyframes(assembly:EvaluatedAssembly, registry:ComponentRegistry,
      joints:Array<SweepJoint>, bodies:Map<String, SweepBody>, allowed:Map<String, Float>,
      sharedVolumes:Map<String, Float>,
      frameCount:Int):Result<Array<BlueprintMotionKeyframe>, String> {
    final ids = [for (occ in assembly.resolved) occ.id];
    final count = joints.length == 0 ? 1 : frameCount;
    final keyframes:Array<BlueprintMotionKeyframe> = [];
    for (k in 0...count) {
      final t = count <= 1 ? 0.0 : k / (count - 1);
      final q = [for (joint in joints) joint.min + (joint.max - joint.min) * t];
      final posed = try assembly.withJointValues(overrides(joints, q), registry);
      final poses = Map<String, BlueprintPose>();
      final boxes = Map<String, SweepBox>();
      for (occ in posed.resolved) {
        if (!occ.pose.isValid()) return Err('Occurrence #${occ.id} has an invalid pose');
        poses.set(occ.id, occ.pose);
        final body = bodies.get(occ.id);
        if (body != null) boxes.set(occ.id, body.localBounds.posed(occ.pose));
      }
      final clashingSet = Map<String, Bool>();
      final clashingIds:Array<String> = [];
      for (found in interference(ids, bodies, poses, boxes, allowed, sharedVolumes)) {
        if (!clashingSet.exists(found.a)) {
          clashingSet.set(found.a, true);
          clashingIds.push(found.a);
        }
        if (!clashingSet.exists(found.b)) {
          clashingSet.set(found.b, true);
          clashingIds.push(found.b);
        }
      }
      keyframes.push({
        label: 'q=${Math.round(t * 100)}%',
        poses: poses,
        clashingIds: clashingIds.length > 0 ? clashingIds : null
      });
    }
    return Ok(keyframes);
  }

  /** `assembly` with the mates that wait for compiled port frames solved. */
  internal static function solveTopology(assembly:EvaluatedAssembly,
      compiledByOcc:Map<String, CompiledBlueprint>):Result<EvaluatedAssembly, String> {
    if (assembly.pendingTopologyMates.length == 0) return Ok(assembly);
    final ports = BlueprintAssemblyExport.collectBodyPorts(assembly, id -> compiledByOcc.get(id));
    return assembly.resolveWithPortFrames(ports);
  }

  /** The kinematic mates that no coupling drives, in authored order. */
  internal static function driverMates(assembly:EvaluatedAssembly):Array<DriverMate> {
    final out:Array<DriverMate> = [];
    for (mate in assembly.mates) {
      if (!mate.isKinematic()) continue;
      final target = mate.to.splitOnce(".")?.before?.trim() ?? "";
      final fallback = target != "" ? target : mate.label.trim();
      final key = mate.id ?? fallback;
      final names = [key, target, mate.label];
      // A driven joint follows its drivers, which carry its load; see `reflectCouplings`.
      if (assembly.couples.any(c -> names.contains(c.driven))) continue;
      out.push(DriverMate(key, mate, names));
    }
    return out;
  }

  /** What each joint moves and works through couplings, found by nudging it from home. */
  internal static function loadRecords(assembly:EvaluatedAssembly, registry:ComponentRegistry,
      joints:Array<SweepJoint>, bodies:Map<String, SweepBody>,
      warnings:Array<String>):Result<Array<LoadRecord>, String> {
    final homeQ = [for (joint in joints) joint.mate.home];
    final homePoses = try posesAt(assembly, registry, joints, homeQ);
    final reflections = reflectCouplings(assembly, joints, bodies, warnings);
    final loads:Array<LoadRecord> = [];
    for (i in 0...joints.length) {
      final nudged = homeQ.copy();
      nudged[i] += 1.0;
      var moved = movedOccurrences(homePoses, try posesAt(assembly, registry, joints, nudged), assembly);
      var own = moved;
      // A nudge also moves what the driven joints carry, which the driver's own axis must not be charged with.
      if (reflections[i].length > 0) {
        own = carried(assembly, joints[i].mate);
        final all = Map<String, Bool>();
        for (id in own) all.set(id, true);
        for (reflection in reflections[i]) {
          for (id in reflection.moved) all.set(id, true);
        }
        moved = [for (occ in assembly.resolved) if (all.exists(occ.id)) occ.id];
      }
      if (moved.length == 0) warnings.push('Joint "${joints[i].key}" moves nothing');
      loads.push(LoadRecord(moved, massOf(moved, bodies), own, massOf(own, bodies), reflections[i]));
    }
    return Ok(loads);
  }

  /** The kinematic mates that have their own actuator, with their travel. */
  static function sweptJoints(assembly:EvaluatedAssembly, request:BlueprintSweepMotionRequest,
      warnings:Array<String>):Result<Array<SweepJoint>, String> {
    final ranges = request.jointRanges ?? [];
    final used = Map<String, Bool>();
    final joints:Array<SweepJoint> = [];
    for (driver in driverMates(assembly)) {
      final mate = driver.mate;
      final key = driver.key;
      final names = driver.names;
      final kind = mate.kind.trim().toLowerCase();
      final prismatic = kind == "prismatic";
      final reach = switch kind {
        case "prismatic": 50.0;
        case "continuous": 180.0;
        default: 90.0;
      };
      final range = ranges.find(r -> names.contains(r.joint));
      var min = -reach;
      var max = reach;
      if (range != null) {
        used.set(range.joint, true);
        min = range.min;
        max = range.max;
      } else {
        if (mate.min == null || mate.max == null) {
          warnings.push('Joint "$key" has no full limits; swept with a default for the missing end');
        }
        min = mate.min ?? Math.min(-reach, mate.max ?? 0.0);
        max = mate.max ?? Math.max(reach, mate.min ?? 0.0);
      }
      if (!Math.isFinite(min) || !Math.isFinite(max) || max < min) {
        return Err('Joint "$key" has an invalid range [$min, $max]');
      }
      joints.push(SweepJoint(key, mate, prismatic, min, max));
    }
    for (range in ranges) {
      if (!used.exists(range.joint)) return Err('jointRanges names no sweepable joint "${range.joint}"');
    }
    for (occ in assembly.resolved) {
      if (occ.flexible) warnings.push('Joints inside flexible sub-assembly #${occ.id} are not swept');
    }
    if (joints.length == 0) warnings.push("No kinematic joint: only the home pose was checked");
    return Ok(joints);
  }

  /**
   * Joint coordinates to sample, home first. Travel ends and corners come before interior steps, so that a low
   * `maxSamples` coarsens the sweep instead of dropping its extremes.
   */
  static function schedule(joints:Array<SweepJoint>, request:BlueprintSweepMotionRequest,
      warnings:Array<String>):Array<Array<Float>> {
    final steps = (request.stepsPerJoint ?? DEFAULT_STEPS).clamp(2, 25);
    final limit = (request.maxSamples ?? DEFAULT_MAX_SAMPLES).clamp(1, 4096);
    final home = [for (joint in joints) joint.mate.home];
    final out:Array<Array<Float>> = [];
    final seen = Map<String, Bool>();
    var dropped = 0;
    function add(q:Array<Float>):Void {
      final key = [for (v in q) '${v.roundTo(6)}'].join(",");
      if (seen.exists(key)) return;
      seen.set(key, true);
      if (out.length < limit) out.push(q) else dropped++;
    }
    function addStep(step:Int):Void {
      for (i in 0...joints.length) {
        final joint = joints[i];
        final q = home.copy();
        // The last step is the limit itself, free of rounding.
        q[i] = step == steps - 1 ? joint.max : joint.min + (joint.max - joint.min) * step / (steps - 1);
        add(q);
      }
    }
    add(home);
    addStep(0);
    addStep(steps - 1);
    if ((request.includeCorners ?? true) && joints.length >= 2 && joints.length <= 4) {
      for (corner in 0...(1 << joints.length)) {
        add([for (i in 0...joints.length)(corner & (1 << i)) == 0 ? joints[i].min : joints[i].max]);
      }
    }
    for (step in 1...steps - 1) addStep(step);
    if (dropped > 0) warnings.push('maxSamples=$limit left $dropped poses unsampled');
    return out;
  }

  internal static function measure(assembly:EvaluatedAssembly, registry:ComponentRegistry,
      compiledByOcc:Map<String, CompiledBlueprint>):Result<Map<String, SweepBody>, String> {
    final exact = Map<String, BodyMassProps>();
    for (occ in assembly.resolved) {
      final solid = compiledByOcc.get(occ.id);
      // A sub-assembly is weighed child by child, so its compound has no entry of its own.
      if (solid == null || !(occ.blueprint?.isPart() ?? false)) continue;
      final properties = solid.part.shape.massProperties();
      final center = properties.centerOfMass;
      final inertia = properties.inertia;
      exact.set(occ.id, BodyMassProps.solid(properties.volume, Vec3(center.x, center.y, center.z),
        InertiaTensor6(inertia.xx, inertia.yy, inertia.zz, inertia.xy, inertia.xz, inertia.yz)));
    }
    final out = Map<String, SweepBody>();
    for (occ in assembly.resolved) {
      final compiled = compiledByOcc.get(occ.id);
      if (compiled == null) return Err('Occurrence #${occ.id} has no compiled solid');
      final box = compiled.part.shape.bounds();
      final low = box.get_min();
      final high = box.get_max();
      out.set(occ.id, SweepBody(occ.id, compiled,
        SweepBox(low.get_x(), low.get_y(), low.get_z(), high.get_x(), high.get_y(), high.get_z()),
        AssemblyMassEvaluator.evaluateOccurrence(occ, registry, {exact: exact}).asBody()));
    }
    return Ok(out);
  }

  /** For each swept joint, the driven joints it works through `assembly.couples`, directly or through a chain. */
  internal static function reflectCouplings(assembly:EvaluatedAssembly, joints:Array<SweepJoint>,
      bodies:Map<String, SweepBody>, warnings:Array<String>):Array<Array<Reflection>> {
    final mates = Map<String, AssemblyMate>();
    for (mate in assembly.mates) {
      if (mate.isKinematic()) mates.set(jointKey(mate), mate);
    }
    final independent = Map<String, Int>();
    for (i in 0...joints.length) independent.set(jointKey(joints[i].mate), i);
    // Metres per mm or radians per degree.
    function unit(mate:AssemblyMate):Float
      return mate.kind.trim().toLowerCase() == "prismatic" ? MassBudget.M_PER_MM : Math.PI / 180.0;

    final out:Array<Array<Reflection>> = [for (_ in joints) []];
    final solved = Map<String, Map<Int, Float>>();
    final visiting = Map<String, Bool>();
    // The travel of `key` per travel of each swept joint, in SI units.
    function gains(key:String):Map<Int, Float> {
      final known = solved.get(key);
      if (known != null) return known;
      final result = Map<Int, Float>();
      final own = independent.get(key);
      if (own != null) {
        result.set(own, 1.0);
        return result;
      }
      final couple = assembly.couples.find(c -> c.driven == key);
      final driven = mates.get(key);
      if (couple == null || driven == null) {
        warnings.push('A coupling names the missing joint "$key"; its load is not reflected');
        return result;
      }
      if (visiting.exists(key)) {
        warnings.push('The coupling of joint "$key" forms a cycle; its load is not reflected');
        return result;
      }
      visiting.set(key, true);
      for (term in couple.terms) {
        final driver = mates.get(term.joint);
        if (driver == null) {
          warnings.push('A coupling names the missing joint "${term.joint}"; its load is not reflected');
          continue;
        }
        final step = term.ratio * unit(driven) / unit(driver);
        for (i => gain in gains(term.joint)) result.set(i, (result.get(i) ?? 0.0) + step * gain);
      }
      visiting.remove(key);
      solved.set(key, result);
      return result;
    }

    for (couple in assembly.couples) {
      final mate = mates.get(couple.driven);
      if (mate == null) {
        warnings.push('A coupling names the missing joint "${couple.driven}"; its load is not reflected');
        continue;
      }
      final moved = carried(assembly, mate);
      final massKg = massOf(moved, bodies);
      for (i => gain in gains(couple.driven)) {
        if (gain != 0.0) out[i].push(Reflection(mate, moved, massKg, gain));
      }
    }
    return out;
  }

  /** The key a coupling knows a mate by. */
  internal static function jointKey(mate:AssemblyMate):String {
    final id = mate.id?.trim() ?? "";
    if (id != "") return id;
    final target = mate.to.splitOnce(".")?.before?.trim() ?? "";
    return target != "" ? target : mate.label.trim();
  }

  /**
   * The occurrences `mate` moves while every other joint holds still: its child, everything mated on from there,
   * and their pattern instances. Read from the mate graph, since a driven joint cannot be posed on its own.
   */
  static function carried(assembly:EvaluatedAssembly, mate:AssemblyMate):Array<String> {
    final parent = mate.from.splitOnce(".")?.before?.trim() ?? "";
    final child = mate.to.splitOnce(".")?.before?.trim() ?? "";
    final held = Map<String, Bool>();
    final queue:Array<String> = [];
    function take(id:String):Void {
      if (id == "" || id == parent || held.exists(id)) return;
      held.set(id, true);
      queue.push(id);
    }
    take(child);
    var head = 0;
    while (head < queue.length) {
      final current = queue[head++];
      for (other in assembly.mates) {
        final a = other.from.splitOnce(".")?.before?.trim() ?? "";
        final b = other.to.splitOnce(".")?.before?.trim() ?? "";
        if (a == current) take(b);
        // A fixed mate holds its two parts together whichever way round it is written.
        else if (b == current && other.kind.trim().toLowerCase() == "fixed") take(a);
      }
    }
    return [
      for (occ in assembly.resolved)
        if (held.exists(occ.id) || (occ.isPatternInstance && held.exists(occ.sourceOccurrenceId ?? ""))) occ.id
    ];
  }

  static function massOf(ids:Array<String>, bodies:Map<String, SweepBody>):Float {
    var total = 0.0;
    for (id in ids) total += bodies.get(id)?.mass?.massKg ?? 0.0;
    return total;
  }

  internal static function overrides(joints:Array<SweepJoint>, q:Array<Float>):Map<String, Float> {
    final out = Map<String, Float>();
    for (i in 0...joints.length) out.set(joints[i].key, q[i]);
    return out;
  }

  internal static function coordinates(joints:Array<SweepJoint>, q:Array<Float>):Array<BlueprintJointCoordinate>
    return [for (i in 0...q.length) BlueprintJointCoordinate(joints[i].key, q[i].roundTo(6))];

  internal static function posesAt(assembly:EvaluatedAssembly, registry:ComponentRegistry, joints:Array<SweepJoint>,
      q:Array<Float>):Result<Map<String, BlueprintPose>, String> {
    final posed = try assembly.withJointValues(overrides(joints, q), registry);
    final out = Map<String, BlueprintPose>();
    for (occ in posed.resolved) out.set(occ.id, occ.pose);
    return Ok(out);
  }

  static function movedOccurrences(before:Map<String, BlueprintPose>, after:Map<String, BlueprintPose>,
      assembly:EvaluatedAssembly):Array<String> {
    final out:Array<String> = [];
    for (occ in assembly.resolved) {
      final a = before.get(occ.id);
      final b = after.get(occ.id);
      if (a != null && b != null && !a.closeTo(b, 1e-4, 1e-6)) out.push(occ.id);
    }
    return out;
  }

  /** Volume two mated occurrences may share, by the same rules as `BlueprintIntegrity`. */
  internal static function allowedVolumes(assembly:EvaluatedAssembly):Map<String, Float> {
    final out = Map<String, Float>();
    for (mate in assembly.mates) {
      final a = mate.from.splitOnce(".")?.before?.trim();
      final b = mate.to.splitOnce(".")?.before?.trim();
      if (a == null || b == null || a == b) continue;
      final volume = switch mate.kind.trim().toLowerCase() {
        case "mesh", "gear", "rack": BlueprintIntegrity.DEFAULT_MESH_OVERLAP_LIMIT;
        case "thread", "process", "interference": Math.POSITIVE_INFINITY;
        default: continue;
      };
      out.set('$a|$b', volume);
      out.set('$b|$a', volume);
    }
    return out;
  }

  /**
   * The pairs that interfere at one pose. Boxes are compared first; the exact common volume is computed only for
   * overlapping boxes, and once per relative placement of a pair (`sharedVolumes`).
   */
  internal static function interference(ids:Array<String>, bodies:Map<String, SweepBody>,
      poses:Map<String, BlueprintPose>,
      boxes:Map<String, SweepBox>, allowed:Map<String, Float>,
      sharedVolumes:Map<String, Float>):Array<{
        a:String,
        b:String,
        volume:Float
      }> {
    final placed = Map<String, Part>();
    defer {
      for (part in placed) part.close();
    }
    function place(id:String, body:SweepBody, pose:BlueprintPose):Part {
      final held = placed.get(id);
      if (held != null) return held;
      final shape:Shape = PlacementFrames.fromAssemblyFrame(BlueprintCompiler.poseToFrame(pose)).location
        .apply(body.compiled.part.shape);
      final part = Part(shape);
      placed.set(id, part);
      return part;
    }

    final out:Array<{a:String, b:String, volume:Float}> = [];
    for (i in 0...ids.length) {
      for (j in i + 1...ids.length) {
        final a = ids[i];
        final b = ids[j];
        final boxA = boxes.get(a);
        final boxB = boxes.get(b);
        final bodyA = bodies.get(a);
        final bodyB = bodies.get(b);
        final poseA = poses.get(a);
        final poseB = poses.get(b);
        if (boxA == null || boxB == null || bodyA == null || bodyB == null || poseA == null || poseB == null) continue;
        if (!boxA.overlaps(boxB)) continue;
        final key = '$a|$b|${relativeKey(poseA, poseB)}';
        var shared = sharedVolumes.get(key);
        if (shared == null) {
          shared = place(a, bodyA, poseA).intersectionVolume(place(b, bodyB, poseB));
          sharedVolumes.set(key, shared);
        }
        final limit = Math.max(allowed.get('$a|$b') ?? 0.0, BlueprintIntegrity.DEFAULT_OVERLAP_LIMIT);
        if (shared > limit) out.push({a: a, b: b, volume: shared});
      }
    }
    return out;
  }

  /** `b` as seen from `a`, rounded so that pairs that move together compare equal. */
  static function relativeKey(a:BlueprintPose, b:BlueprintPose):String {
    final values:Array<Float> = [];
    function see(x:Float, y:Float, z:Float):Void {
      values.push(x * a.xx + y * a.xy + z * a.xz);
      values.push(x * a.yx + y * a.yy + z * a.yz);
      values.push(x * a.zx + y * a.zy + z * a.zz);
    }
    see(b.ox - a.ox, b.oy - a.oy, b.oz - a.oz);
    see(b.xx, b.xy, b.xz);
    see(b.yx, b.yy, b.yz);
    see(b.zx, b.zy, b.zz);
    // Adding zero folds -0 into 0.
    return [for (v in values) '${v.roundTo(6) + 0.0}'].join(",");
  }

  /** The world frame of a joint, found as the forward-kinematics solver finds it. */
  static function jointFrame(mate:AssemblyMate, poses:Map<String, BlueprintPose>,
      bodies:Map<String, SweepBody>):Null<BlueprintPose> {
    final from = mate.from.splitOnce(".");
    final to = mate.to.splitOnce(".");
    if (from == null || to == null) return null;
    final parentId = from.before.trim();
    final childId = to.before.trim();
    final parent = poses.get(parentId);
    final child = poses.get(childId);
    if (parent == null || child == null) return null;
    final parentPort = bodies.get(parentId)?.compiled?.ports?.get(from.after.trim());
    if (parentPort != null) return parent.compose(parentPort.pose);
    final childPort = bodies.get(childId)?.compiled?.ports?.get(to.after.trim());
    if (childPort != null) return child.compose(childPort.pose);
    return BlueprintPose(child.ox, child.oy, child.oz, parent.xx, parent.xy, parent.xz, parent.yx, parent.yy,
      parent.yz, parent.zx, parent.zy, parent.zz);
  }

  static function accumulateLoad(joint:SweepJoint, load:LoadRecord, posed:EvaluatedAssembly,
      bodies:Map<String, SweepBody>, settings:SweepSettings, q:Array<Float>):Void {
    final poses = Map<String, BlueprintPose>();
    for (occ in posed.resolved) poses.set(occ.id, occ.pose);

    final own = poseLoad(joint.mate, load.own, load.ownMassKg, poses, bodies, settings);
    var staticLoad = own.still;
    var inertia = own.inertia;
    for (reflection in load.reflections) {
      final driven = poseLoad(reflection.mate, reflection.moved, reflection.massKg, poses, bodies, settings);
      staticLoad += Math.abs(reflection.gain) * driven.still;
      // Once for the driven joint's acceleration, once for reflecting its force.
      inertia += reflection.gain * reflection.gain * driven.inertia;
    }
    final inertial = inertia * (joint.prismatic ? settings.linearAccel : settings.angularAccel);

    load.staticLoad = Math.max(load.staticLoad, staticLoad);
    // The margin keeps the first of equal poses, not whichever rounds highest.
    if (staticLoad + inertial > load.peakLoad + 1e-9) {
      load.peakLoad = staticLoad + inertial;
      load.worstQ = q;
    }
  }

  /** The load `mate` sees from the occurrences it moves: N and kg when prismatic, N*m and kg*m^2 otherwise. */
  internal static function poseLoad(mate:AssemblyMate, moved:Array<String>, massKg:Float,
      poses:Map<String, BlueprintPose>,
      bodies:Map<String, SweepBody>, settings:SweepSettings):PoseLoad {
    final frame = jointFrame(mate, poses, bodies);
    if (frame == null) return PoseLoad(0.0, 0.0, 0.0, 0.0);
    final direction = frame.transformVector(mate.axisX, mate.axisY, mate.axisZ);
    final raw = Vec3(direction.x, direction.y, direction.z);
    if (raw.length() <= 1e-9) return PoseLoad(0.0, 0.0, 0.0, 0.0);
    final axis = raw.normalized();
    final gravity = Vec3(0.0, 0.0, -GRAVITY_MS2);

    if (mate.kind.trim().toLowerCase() == "prismatic") {
      final along = gravity.dot(axis);
      final across = gravity.sub(axis.scale(along)).length();
      return PoseLoad(massKg * (Math.abs(along) + settings.friction * across), massKg, -massKg * along,
        massKg * settings.friction * across);
    }
    final pivot = Vec3(frame.ox, frame.oy, frame.oz);
    var torque = 0.0;
    var inertia = 0.0;
    for (id in moved) {
      final body = bodies.get(id);
      final pose = poses.get(id);
      if (body == null || pose == null) continue;
      final mass = body.mass.massKg;
      final local = body.mass.localCogMm;
      final center = pose.transformPoint(local.x, local.y, local.z);
      final arm = Vec3(center.x, center.y, center.z).sub(pivot).scale(MassBudget.M_PER_MM);
      torque += arm.cross(gravity.scale(mass)).dot(axis);
      final perpendicular = arm.sub(axis.scale(arm.dot(axis))).length();
      // The joint axis in the body's own frame, so the body's tensor needs no rotating.
      final n = [
        axis.x * pose.xx + axis.y * pose.xy + axis.z * pose.xz,
        axis.x * pose.yx + axis.y * pose.yy + axis.z * pose.yz,
        axis.x * pose.zx + axis.y * pose.zy + axis.z * pose.zz
      ];
      final tensor = body.mass.localInertiaKgM2.toRowMajor();
      for (r in 0...3) {
        for (c in 0...3) inertia += n[r] * tensor[r * 3 + c] * n[c];
      }
      inertia += mass * perpendicular * perpendicular;
    }
    return PoseLoad(Math.abs(torque), inertia, -torque, 0.0);
  }
}
