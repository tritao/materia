package materia.project.drawing;

import materia.assembly.AssemblyFrames;
import materia.assembly.AssemblyRecord.AssemblyFrame;

/** How an exploded view displaces its parts. */
enum ExplodeMode:String {
  Radial = "radial";
  MateAxis = "mate_axis";
  Steps = "steps";
}

/** One authored displacement of one or more occurrences. `direction` need not be unit length. */
struct ExplodeStep {
  public final label:String;
  /** Occurrence IDs, or component IDs to move every instance of a component. */
  public final occurrences:Array<String>;
  public final directionX:Float;
  public final directionY:Float;
  public final directionZ:Float;
  public final distanceMm:Float;
  /** Sequence index; lower steps move first. */
  public final step:Int = 1;
}

/** The mate that holds one occurrence on its parent, with the joint axis in world axes. */
struct MateExplodeHint {
  public final occurrenceId:String;
  public final parentOccurrenceId:String;
  public final axisX:Float;
  public final axisY:Float;
  public final axisZ:Float;
  /** Mates between this occurrence and the root of its chain. */
  public final depth:Int = 1;
}

/** One straight piece of the path a part takes from its assembled to its exploded position, in model units. */
struct ExplosionTrailSegment {
  public final fromX:Float;
  public final fromY:Float;
  public final fromZ:Float;
  public final toX:Float;
  public final toY:Float;
  public final toZ:Float;
  public final occurrenceId:String;
  public final itemNumber:String;
}

/** One posed part to explode. The anchor is the world point its trail follows, usually the bounding-box centre. */
struct ExplodeSubject {
  public final occurrenceId:String;
  public final componentId:String;
  public final itemNumber:String;
  public final frame:AssemblyFrame;
  public final anchorX:Float;
  public final anchorY:Float;
  public final anchorZ:Float;
  /** World bounds, used to size mate-axis separation. */
  public final minX:Float;
  public final minY:Float;
  public final minZ:Float;
  public final maxX:Float;
  public final maxY:Float;
  public final maxZ:Float;
}

/** Explode settings for one assembly view. */
struct AssemblyExplodeOptions {
  public final mode:ExplodeMode = ExplodeMode.Radial;
  /** Radial and mate-axis separation, 0 (assembled) to 1. */
  public final factor:Float = 0.0;
  public final steps:Array<ExplodeStep> = [];
  public final mates:Array<MateExplodeHint> = [];
  /** Model units in one millimetre, for step distances. */
  public final unitsPerMm:Float = 1.0;
}

/** Exploded frames and translations, in the order of the subjects, and the trails that join them. */
struct AssemblyExplodePlan {
  public final frames:Array<AssemblyFrame>;
  public final offsets:Array<Array<Float>>;
  public final trails:Array<ExplosionTrailSegment>;
  /** Step targets that name no subject. */
  public final unmatched:Array<String>;
}

/**
 * Layer-2 math of exploded assembly views. `Steps` applies authored displacements; `MateAxis` slides every mated
 * part off its parent along the mate axis (unmated parts separate radially); `Radial` pushes every part away from
 * the mean of the part origins. A mode without its inputs falls back to `Radial`.
 */
class AssemblyExplodePlanner {
  static inline final EPSILON = 1e-6;
  static inline final MIN_SPAN = 40.0;

  public static function plan(subjects:Array<ExplodeSubject>, options:AssemblyExplodeOptions):AssemblyExplodePlan {
    final offsets = [for (_ in subjects) [0.0, 0.0, 0.0]];
    final trails:Array<ExplosionTrailSegment> = [];
    final unmatched:Array<String> = [];
    if (options.mode == ExplodeMode.Steps && options.steps.length > 0) {
      applySteps(subjects, options, offsets, trails, unmatched);
    } else if (options.factor > EPSILON && subjects.length > 1) {
      final radial = radialOffsets(subjects, options.factor);
      final mated = options.mode == ExplodeMode.MateAxis && options.mates.length > 0
        ? mateOffsets(subjects, options) : null;
      for (i in 0...subjects.length) {
        offsets[i] = mated?.get(subjects[i].occurrenceId) ?? radial[i];
        appendTrail(trails, subjects[i], [0.0, 0.0, 0.0], offsets[i]);
      }
    }
    final frames = [
      for (i in 0...subjects.length)
        AssemblyFrames.withTranslation(subjects[i].frame, subjects[i].frame.x + offsets[i][0],
        subjects[i].frame.y + offsets[i][1], subjects[i].frame.z + offsets[i][2])
    ];
    return AssemblyExplodePlan(frames, offsets, trails, unmatched);
  }

  static function appendTrail(trails:Array<ExplosionTrailSegment>, subject:ExplodeSubject, from:Array<Float>,
      to:Array<Float>):Void {
    final dx = to[0] - from[0];
    final dy = to[1] - from[1];
    final dz = to[2] - from[2];
    if (dx * dx + dy * dy + dz * dz <= EPSILON * EPSILON) return;
    trails.push(ExplosionTrailSegment(subject.anchorX + from[0], subject.anchorY + from[1], subject.anchorZ + from[2],
      subject.anchorX + to[0], subject.anchorY + to[1], subject.anchorZ + to[2], subject.occurrenceId,
      subject.itemNumber));
  }

  static function applySteps(subjects:Array<ExplodeSubject>, options:AssemblyExplodeOptions,
      offsets:Array<Array<Float>>, trails:Array<ExplosionTrailSegment>, unmatched:Array<String>):Void {
    // Authored order breaks ties between equal step indices.
    final order = [for (i in 0...options.steps.length) i];
    order.sort((a, b) -> {
      final byStep = std.Comparison.compare(options.steps[a].step, options.steps[b].step);
      return byStep != 0 ? byStep : std.Comparison.compare(a, b);
    });
    for (index in order) {
      final step = options.steps[index];
      final length = Math.sqrt(step.directionX * step.directionX + step.directionY * step.directionY
        + step.directionZ * step.directionZ);
      if (!(length > EPSILON)) continue;
      final scale = step.distanceMm * options.unitsPerMm / length;
      final moved = Map<Int, Bool>();
      for (target in step.occurrences) {
        var hits = [for (i in 0...subjects.length) if (subjects[i].occurrenceId == target) i];
        if (hits.length == 0) hits = [for (i in 0...subjects.length) if (subjects[i].componentId == target) i];
        if (hits.length == 0) unmatched.push(target);
        for (i in hits) {
          if (moved.exists(i)) continue;
          moved.set(i, true);
          final from = offsets[i];
          final to = [
            from[0] + step.directionX * scale,
            from[1] + step.directionY * scale,
            from[2] + step.directionZ * scale
          ];
          appendTrail(trails, subjects[i], from, to);
          offsets[i] = to;
        }
      }
    }
  }

  static function radialOffsets(subjects:Array<ExplodeSubject>, factor:Float):Array<Array<Float>> {
    final n = subjects.length;
    var cx = 0.0;
    var cy = 0.0;
    var cz = 0.0;
    final low = [Math.POSITIVE_INFINITY, Math.POSITIVE_INFINITY, Math.POSITIVE_INFINITY];
    final high = [Math.NEGATIVE_INFINITY, Math.NEGATIVE_INFINITY, Math.NEGATIVE_INFINITY];
    for (subject in subjects) {
      final f = subject.frame;
      cx += f.x;
      cy += f.y;
      cz += f.z;
      final origin = [f.x, f.y, f.z];
      for (axis in 0...3) {
        low[axis] = Math.min(low[axis], origin[axis]);
        high[axis] = Math.max(high[axis], origin[axis]);
      }
    }
    cx /= n;
    cy /= n;
    cz /= n;
    final span = diagonal(low, high);
    return [for (i in 0...n) {
      final f = subjects[i].frame;
      var dx = f.x - cx;
      var dy = f.y - cy;
      var dz = f.z - cz;
      final d = Math.sqrt(dx * dx + dy * dy + dz * dz);
      if (d < 1e-4) {
        dx = 0.0;
        dy = 0.0;
        dz = (i - (n - 1) * 0.5) * (span * 0.35);
      } else {
        final push = (d * 0.65 + span * 0.15) / d;
        dx *= push;
        dy *= push;
        dz *= push;
      }
      [dx * factor, dy * factor, dz * factor];
    }];
  }

  static function diagonal(low:Array<Float>, high:Array<Float>):Float
    return Math.max(MIN_SPAN, Math.sqrt((high[0] - low[0]) * (high[0] - low[0])
      + (high[1] - low[1]) * (high[1] - low[1]) + (high[2] - low[2]) * (high[2] - low[2])));

  /**
   * Offsets of every occurrence on a mate, either end: a child moves `factor * span` further than its parent, away
   * from it along the axis, and the root of a chain stays put.
   */
  static function mateOffsets(subjects:Array<ExplodeSubject>,
      options:AssemblyExplodeOptions):Map<String, Array<Float>> {
    final byId = Map<String, ExplodeSubject>();
    final low = [Math.POSITIVE_INFINITY, Math.POSITIVE_INFINITY, Math.POSITIVE_INFINITY];
    final high = [Math.NEGATIVE_INFINITY, Math.NEGATIVE_INFINITY, Math.NEGATIVE_INFINITY];
    for (subject in subjects) {
      byId.set(subject.occurrenceId, subject);
      final min = [subject.minX, subject.minY, subject.minZ];
      final max = [subject.maxX, subject.maxY, subject.maxZ];
      for (axis in 0...3) {
        low[axis] = Math.min(low[axis], min[axis]);
        high[axis] = Math.max(high[axis], max[axis]);
      }
    }
    final gap = options.factor * diagonal(low, high);
    final hints = Map<String, MateExplodeHint>();
    for (hint in options.mates) {
      if (hint.occurrenceId != hint.parentOccurrenceId && !hints.exists(hint.occurrenceId)) {
        hints.set(hint.occurrenceId, hint);
      }
    }

    final done = Map<String, Array<Float>>();
    final visiting = Map<String, Bool>();
    function resolve(id:String):Array<Float> {
      final known = done.get(id);
      if (known != null) return known;
      final hint = hints.get(id);
      var offset = [0.0, 0.0, 0.0];
      if (hint != null && !visiting.exists(id)) {
        visiting.set(id, true);
        final length = Math.sqrt(hint.axisX * hint.axisX + hint.axisY * hint.axisY + hint.axisZ * hint.axisZ);
        final child = byId.get(id);
        final parent = byId.get(hint.parentOccurrenceId);
        if (child != null && length > EPSILON) {
          // A parent that is not drawn still counts towards the distance.
          final inherited = parent == null ? [0.0, 0.0, 0.0] : resolve(hint.parentOccurrenceId);
          final travel = parent == null ? gap * Math.max(1, hint.depth) : gap;
          var sign = 1.0;
          if (parent != null) {
            final along = (child.anchorX - parent.anchorX) * hint.axisX
              + (child.anchorY - parent.anchorY) * hint.axisY + (child.anchorZ - parent.anchorZ) * hint.axisZ;
            if (along < -EPSILON) sign = -1.0;
          }
          final scale = sign * travel / length;
          offset = [
            inherited[0] + hint.axisX * scale,
            inherited[1] + hint.axisY * scale,
            inherited[2] + hint.axisZ * scale
          ];
        }
        visiting.remove(id);
      }
      done.set(id, offset);
      return offset;
    }

    final out = Map<String, Array<Float>>();
    final parents = Map<String, Bool>();
    for (hint in options.mates) parents.set(hint.parentOccurrenceId, true);
    for (subject in subjects) {
      final id = subject.occurrenceId;
      if (hints.exists(id) || parents.exists(id)) out.set(id, resolve(id));
    }
    return out;
  }
}
