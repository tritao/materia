package materia.motion.program;

import materia.motion.event.EventValueTools;

/** Ordered motion request with structural validation and a copied operation list. */
class MotionProgram {
  public final ops:Array<MotionOp>;
  /** Hard geometric configuration and optional physical turns for the complete program. */
  public final configuration:Null<materia.motion.kinematics.SixAxisConfiguration>;

  public function new(ops:Array<MotionOp>, ?configuration:materia.motion.kinematics.SixAxisConfiguration) {
    final error = validate(ops);
    if (error != null) throw error;
    this.ops = ops.copy();
    this.configuration = configuration == null
      ? null : materia.motion.kinematics.SixAxisConfiguration(configuration.shoulder,
      configuration.elbow,
      configuration.wrist,
      configuration.turns);
  }

  /** Returns the first structural error, including the operation index. */
  public static function validate(ops:Array<MotionOp>):Null<String> {
    if (ops == null || ops.length == 0) return "Motion program needs at least one operation";
    for (index in 0...ops.length) {
      final op = ops[index];
      if (op == null) return 'Motion program op $index is null';
      final error = validateOp(op, index, ops);
      if (error != null) return error;
    }
    return null;
  }

  static function validateOp(op:MotionOp, index:Int, ops:Array<MotionOp>):Null<String> {
    return switch op {
      case MoveJ(target, limits, blend):
        final targetError = validateTarget(target, index);
        if (targetError != null) targetError;
        else if (limits == null) 'Motion program op $index needs motion limits';
        else validateBlend(blend, index, ops);
      case MoveL(pose, frameId, feed, blend, _):
        if (pose == null) 'Motion program op $index needs a line endpoint pose';
        else if (!hasId(frameId)) 'Motion program op $index needs a frame ID';
        else if (!validPositive(feed)) 'Motion program op $index feed must be finite and positive';
        else validateBlend(blend, index, ops);
      case MoveC(via, end, frameId, feed, blend, _):
        if (via == null || end == null) 'Motion program op $index needs circular via and end poses';
        else if (!hasId(frameId)) 'Motion program op $index needs a frame ID';
        else if (!validPositive(feed)) 'Motion program op $index feed must be finite and positive';
        else validateBlend(blend, index, ops);
      case FollowPath(path, frameId, timing, events):
        if (path == null) 'Motion program op $index needs an authored path';
        else if (!hasId(frameId)) 'Motion program op $index needs a frame ID';
        else if (!validPositive(timing)) 'Motion program op $index path feed timing must be finite and positive';
        else validateEvents(events, path.length(), index);
      case Dwell(seconds):
        if (!validPositive(seconds)) 'Motion program op $index dwell must be finite and positive';
        else null;
      case SetOutput(channel, value):
        if (!hasId(channel)) 'Motion program op $index needs an output channel ID';
        else valueError(value, 'Motion program op $index output value');
      case WaitInput(channel, predicate, timeoutSeconds):
        if (!hasId(channel)) 'Motion program op $index needs an input channel ID';
        else if (predicate == null) 'Motion program op $index needs an input predicate';
        else if (timeoutSeconds != null
          && !validPositive(timeoutSeconds)) {
          'Motion program op $index timeout must be finite and positive';
        }
        else {
          validatePredicate(predicate, index);
        }
    };
  }

  static function validateTarget(target:MoveTarget, index:Int):Null<String> {
    if (target == null) return 'Motion program op $index needs a move target';
    return switch target {
      case JointTarget(joints):
        if (joints == null || joints.length == 0) 'Motion program op $index joint target must be non-empty';
        else if (!allFinite(joints)) 'Motion program op $index joint target must be finite';
        else null;
      case JointPosition(joint, position):
        if (joint < 0 || !Math.isFinite(position))
          'Motion program op $index joint position needs a valid joint and finite position';
        else null;
      case JointOffset(joint, delta):
        if (joint < 0 || !Math.isFinite(delta)
          || delta == 0.0) {
          'Motion program op $index joint offset needs a joint and a nonzero finite distance';
        }
        else {
          null;
        }
      case PoseTarget(pose, frameId, configurationHint):
        if (pose == null) 'Motion program op $index needs a target pose';
        else if (!hasId(frameId)) 'Motion program op $index pose target needs a frame ID';
        else if (configurationHint != null && (configurationHint.length == 0
          || !allFinite(configurationHint))) {
          'Motion program op $index configuration hint must be non-empty and finite';
        }
        else {
          null;
        }
    };
  }

  static function validateBlend(blend:Blend, index:Int, ops:Array<MotionOp>):Null<String> {
    if (blend == null) return 'Motion program op $index needs a blend policy';
    return switch blend {
      case ExactStop:
        null;
      case ToleranceBlend(metres):
        if (!validPositive(metres)) 'Motion program op $index blend tolerance must be finite and positive';
        else if (index + 1 >= ops.length
          || !isMove(ops[index + 1])) {
          'Motion program op $index tolerance blend requires consecutive moves';
        }
        else {
          null;
        }
      case FlyBy:
        if (index + 1 >= ops.length || !plannedJointMove(ops[index]) || !plannedJointMove(ops[index
          + 1])) {
          'Motion program op $index fly-by joins a planned joint move to the next one';
        }
        else {
          null;
        }
    };
  }

  static function validateEvents(events:Array<materia.motion.event.PathEvent>, pathLength:Float,
      index:Int):Null<String> {
    if (!Math.isFinite(pathLength)
      || pathLength < 0.0) {
      return 'Motion program op $index path length must be finite and non-negative';
    }
    if (events == null) return 'Motion program op $index needs a path-event list';
    var previous = -1.0;
    for (event in events) {
      if (event == null) return 'Motion program op $index contains a null path event';
      if (event.distance < previous) return 'Motion program op $index path events must be sorted by distance';
      if (event.distance > pathLength) return 'Motion program op $index path event lies beyond the path length';
      previous = event.distance;
    }
    return null;
  }

  static function validatePredicate(predicate:InputPredicate, index:Int):Null<String> return switch predicate {
    case Equals(value):
      valueError(value, 'Motion program op $index input predicate');
  };

  static function valueError(value:materia.motion.event.EventValue, label:String):Null<String> {
    try {
      EventValueTools.validate(value, label);
      return null;
    } catch (error:Exception) {
      return '$error';
    }
  }

  static function plannedJointMove(op:MotionOp):Bool {
    if (op == null) return false;
    return switch op {
      case MoveJ(JointTarget(_), options, _):
        options != null && options.planned;
      case _:
        false;
    };
  }

  static function isMove(op:MotionOp):Bool {
    if (op == null) return false;
    return switch op {
      case MoveJ(_, _, _), MoveL(_, _, _, _), MoveC(_, _, _, _, _), FollowPath(_, _, _, _):
        true;
      case _:
        false;
    };
  }

  static function hasId(value:String):Bool return value != null && value.trim() != "";

  static function validPositive(value:Float):Bool return Math.isFinite(value) && value > 0.0;

  static function allFinite(values:Array<Float>):Bool {
    for (value in values) {
      if (!Math.isFinite(value)) return false;
    }
    return true;
  }
}
