package robotkit.navigation;

import robotkit.autonomy.mobile.MobileBase;
import robotkit.core.RobotSnapshot;
import robotkit.core.StopMode;
import robotkit.localization.Localization;
import robotkit.localization.LocalizationQuality;
import robotkit.localization.LocalizationState;
import robotkit.mobile.Twist2;
import spatialkit.Pose2;
import std.collections.ReadonlyArray;

/** Application-frequency pure-pursuit path follower over localization and MobileBase. */
class Navigation {
  public final base:MobileBase;
  public final localization:Localization;
  public final lookaheadDistance:Float;
  /** Additional lookahead seconds; distance grows with the recent commanded speed. */
  public final lookaheadTime:Float;
  public final cruiseSpeed:Float;
  public final maxAngularSpeed:Float;
  public final maxLateralAcceleration:Float;
  public final allowReverse:Bool;
  public private(set) var status:NavigationStatus = Idle;
  /**
   * Driving forward, a drive that can turn in place does so first when the route's lookahead point
   * lies more than this far off its heading, in radians, instead of sweeping a wide arc: leaving a
   * goal that faces a wall, an arc would run into it. Infinity always follows the arc.
   */
  public var rotateToHeadingAngle:Float = Math.PI / 4;
  public private(set) var progressDistance:Float = 0.0;
  /** Signed cross-track error, positive to the left of the path direction. */
  public private(set) var crossTrackError:Float = 0.0;

  var currentPath:Null<Path> = null;
  var currentSpeedLimits:Array<PathSpeedLimit> = [];
  var currentTrajectory:Null<Trajectory> = null;
  var lastProjectionPose:Null<Pose2> = null;
  var currentGoal:Null<NavigationGoal> = null;
  var commandedLinearSpeed:Float = 0.0;
  /**
   * Following a path, the robot has once come within the goal's position tolerance. From then on it
   * only turns in place to the goal heading, so rolling on while it brakes cannot send it back to
   * the path and past the goal.
   */
  var positionReached = false;
  var trajectoryElapsedSeconds:Float = 0.0;
  var commandFilter:Null<(Twist2) -> Twist2> = null;

  public function new(base:MobileBase,
      localization:Localization,
      lookaheadDistance:Float = 0.5,
      cruiseSpeed:Float = 0.5,
      maxAngularSpeed:Float = 1.0,
      allowReverse:Bool = true,
      lookaheadTime:Float = 0.0,
      maxLateralAcceleration:Float = 1.0) {
    if (base == null || localization == null || !Math.isFinite(lookaheadDistance)
      || lookaheadDistance <= 0.0 || !Math.isFinite(cruiseSpeed) || cruiseSpeed <= 0.0
      || !Math.isFinite(maxAngularSpeed) || maxAngularSpeed <= 0.0 || !Math.isFinite(lookaheadTime)
      || lookaheadTime < 0.0 || !Math.isFinite(maxLateralAcceleration) || maxLateralAcceleration
      <= 0.0) {
      throw "Navigation requires mobile and localization services with positive limits";
    }
    this.base = base;
    this.localization = localization;
    this.lookaheadDistance = lookaheadDistance;
    this.lookaheadTime = lookaheadTime;
    this.cruiseSpeed = cruiseSpeed;
    this.maxAngularSpeed = maxAngularSpeed;
    this.maxLateralAcceleration = maxLateralAcceleration;
    this.allowReverse = allowReverse;
  }

  /**
   * Starts following a framed polyline; the final waypoint supplies the
   * default goal. Use startDistance to resume on a path after its first pose.
   */
  public function follow(path:Path,
      ?goal:NavigationGoal, ?speedLimits:ReadonlyArray<PathSpeedLimit>, ?startDistance:Float):Void {
    if (path == null) throw "Navigation.follow requires a path";
    if (startDistance != null && (!Math.isFinite(startDistance) || startDistance < 0.0
      || startDistance > path.length)) {
      throw "Navigation start distance must be finite and lie on the path";
    }
    var target = goal ?? new NavigationGoal(path.goal(), path.frameId);
    if (target.frameId != path.frameId) throw "Navigation goal and path frames must match";
    var configuredSpeedLimits:Array<PathSpeedLimit> = speedLimits?.copy() ?? [];
    var previousEnd = 0.0;
    for (limit in configuredSpeedLimits) {
      if (limit == null || limit.startDistanceMeters < previousEnd - 1e-9 || limit.endDistanceMeters
        > path.length + 1e-9) {
        throw "Navigation path speed limits must be ordered and fit within the path";
      }
      previousEnd = limit.endDistanceMeters;
    }
    var initialProgress = startDistance ?? 0.0;
    var initialEstimate:Null<LocalizationState> = localization.state();
    if (startDistance == null && initialEstimate != null && initialEstimate.referenceFrame == path.frameId) {
      var start = path.start();
      var offsetX = initialEstimate.pose.x - start.x;
      var offsetY = initialEstimate.pose.y - start.y;
      var distanceFromStart = Math.sqrt(offsetX * offsetX + offsetY * offsetY);
      if (distanceFromStart > lookaheadDistance) {
        initialProgress = path.project(initialEstimate.pose,
          0.0).distanceAlongPath;
      }
    }
    currentPath = path;
    currentSpeedLimits = configuredSpeedLimits;
    currentTrajectory = null;
    currentGoal = target;
    progressDistance = initialProgress;
    positionReached = false;
    lastProjectionPose = (initialEstimate == null
      || initialEstimate.referenceFrame != path.frameId) ? null : new Pose2(initialEstimate.pose.x,
      initialEstimate.pose.y,
      initialEstimate.pose.yaw);
    crossTrackError = 0.0;
    commandedLinearSpeed = 0.0;
    status = Following;
  }

  /** Starts tracking a time-parameterized trajectory with pose feedback. */
  public function followTrajectory(trajectory:Trajectory, ?goal:NavigationGoal):Void {
    if (trajectory == null) throw "Navigation.followTrajectory requires a trajectory";
    var target = goal ?? new NavigationGoal(trajectory.goal(), trajectory.frameId);
    if (target.frameId != trajectory.frameId) throw "Navigation goal and trajectory frames must match";
    currentPath = null;
    currentSpeedLimits = [];
    currentTrajectory = trajectory;
    currentGoal = target;
    lastProjectionPose = null;
    trajectoryElapsedSeconds = 0.0;
    positionReached = false;
    progressDistance = 0.0;
    crossTrackError = 0.0;
    commandedLinearSpeed = 0.0;
    status = Following;
  }

  /** Consumes one robot observation, updates localization, and advances the controller. */
  public function updateObservation(snapshot:RobotSnapshot, durationSeconds:Float):NavigationStatus {
    if (!isFollowing()) return status;
    try {
      localization.update(snapshot);
    } catch (error:Exception) {
      return fail('$error');
    }
    return update(durationSeconds);
  }

  /** Runs one control iteration using the localization service's latest state. */
  public function update(durationSeconds:Float):NavigationStatus {
    if (!isFollowing()) return status;
    if (!Math.isFinite(durationSeconds)
      || durationSeconds <= 0.0) {
      return fail("Navigation update duration must be finite and positive");
    }
    var state = localization.state();
    if (state == null) return fail("Navigation has no localization state");
    if (switch state.quality {
      case LocalizationQuality.Invalid:
        true;
      case _:
        false;
    }) {
      return fail("Localization quality is invalid");
    }
    var goal = currentGoal;
    if (goal == null) return fail("Navigation has no active goal");
    var trajectory = currentTrajectory;
    var path = currentPath;
    var frameId:String;
    if (trajectory != null) frameId = trajectory.frameId;
    else if (path != null) frameId = path.frameId;
    else return fail("Navigation has no active path");
    if (state.referenceFrame != frameId || state.referenceFrame
      != goal.frameId) {
      return fail('Navigation frame mismatch: state=${state.referenceFrame}, target=$frameId');
    }

    var dx = goal.pose.x - state.pose.x;
    var dy = goal.pose.y - state.pose.y;
    var goalDistance = Math.sqrt(dx * dx + dy * dy);
    var headingError = Pose2.wrapAngle(goal.pose.yaw - state.pose.yaw);
    // Within the tolerance it keeps closing in while the goal still lies ahead in its direction of
    // travel, and latches once it is close (a quarter of the tolerance), has gone past, or has stopped:
    // braking can carry it on, but must not send it back along the path.
    if (currentTrajectory == null && goalDistance <= goal.positionTolerance && !positionReached) {
      var ahead = (goal.pose.x
        - state.pose.x) * Math.cos(state.pose.yaw) + (goal.pose.y - state.pose.y) * Math.sin(state.pose.yaw);
      var travel = commandedLinearSpeed;
      if (goalDistance <= 0.25 * goal.positionTolerance
        || Math.abs(travel) < 1e-3 || ahead * travel <= 0.0) {
        positionReached = true;
      }
    }
    if ((goalDistance <= goal.positionTolerance
      || positionReached) && Math.abs(headingError) <= goal.headingTolerance) {
      base.stop(StopMode.Normal);
      status = Succeeded;
      return status;
    }
    if (trajectory != null) {
      if (goalDistance <= goal.positionTolerance && trajectoryElapsedSeconds >= trajectory.durationSeconds) {
        if (!base.driveModel
          .supportsInPlaceRotation()) {
          return fail("Drive model cannot align final heading in place; include a final approach in the path");
        }
        var angular = headingError * 2.0;
        if (angular > maxAngularSpeed) angular = maxAngularSpeed;
        if (angular < -maxAngularSpeed) angular = -maxAngularSpeed;
        return command(new Twist2(0.0, angular), durationSeconds);
      }
      return updateTrajectory(state, trajectory, durationSeconds);
    }

    if (positionReached) {
      if (!base.driveModel
        .supportsInPlaceRotation()) {
        return fail("Drive model cannot align final heading in place; include a final approach in the path");
      }
      var angular = headingError * 2.0;
      if (angular > maxAngularSpeed) angular = maxAngularSpeed;
      if (angular < -maxAngularSpeed) angular = -maxAngularSpeed;
      return command(new Twist2(0.0, angular), durationSeconds);
    }

    if (path == null) return fail("Navigation has no active path");
    if (lastProjectionPose == null && progressDistance == 0.0) {
      var start = path.start();
      var startX = state.pose.x - start.x;
      var startY = state.pose.y - start.y;
      if (Math.sqrt(startX * startX + startY * startY) > lookaheadDistance) {
        progressDistance =
          path.project(state.pose,
          0.0).distanceAlongPath;
      }
    }
    var maxProgressAdvance = 0.05;
    var previousPose = lastProjectionPose;
    if (previousPose != null) {
      var movedX = state.pose.x - previousPose.x;
      var movedY = state.pose.y - previousPose.y;
      var observedTravel = Math.sqrt(movedX * movedX + movedY * movedY);
      maxProgressAdvance = Math.max(maxProgressAdvance, observedTravel * 1.5 + 0.02);
    }
    var maximumProgress = Math.min(path.length, progressDistance + maxProgressAdvance);
    var projection = path.project(state.pose, progressDistance, maximumProgress);
    lastProjectionPose = new Pose2(state.pose.x, state.pose.y, state.pose.yaw);
    progressDistance = projection.distanceAlongPath;
    crossTrackError = projection.crossTrackError;
    var lookahead = Math.max(lookaheadDistance, Math.abs(commandedLinearSpeed) * lookaheadTime);
    var atPathEnd = progressDistance >= path.length - 1e-9;
    var target = atPathEnd && goalDistance > goal.positionTolerance ? goal.pose : path.poseAt(Math.min(path.length,
      progressDistance + lookahead));
    var localTarget = target.relativeTo(state.pose);
    var distanceSquared = localTarget.x * localTarget.x + localTarget.y * localTarget.y;
    if (distanceSquared < 1e-9) return fail("Path lookahead collapsed at the robot pose");
    var curvature = 2.0 * localTarget.y / distanceSquared;
    var bearing = Math.atan2(localTarget.y, localTarget.x);
    var pathHeading = projection.pose.yaw;
    var pathDirection = Math.cos(Pose2.wrapAngle(projection.tangentYaw - pathHeading));
    var direction = allowReverse && pathDirection < 0.0 ? -1.0 : 1.0;
    if (atPathEnd && goalDistance > goal.positionTolerance && localTarget.x < -1e-6) {
      // Off the final segment, a goal behind the body is a lateral tracking
      // error that a differential base can close by turning and driving
      // forward. Reserve the overshoot rejection for the final path corridor.
      if (!allowReverse && (Math.abs(crossTrackError) <= goal.positionTolerance || !base.driveModel
        .supportsInPlaceRotation())) {
        return fail('Navigation passed the path end and reverse motion is disabled; pose=(${state.pose.x}, ${state.pose.y}, ${state.pose.yaw}), goalDistance=$goalDistance, localTarget=(${localTarget.x}, ${localTarget.y}), tangent=${projection.tangentYaw}, crossTrack=$crossTrackError, speed=$commandedLinearSpeed');
      }
      if (allowReverse) direction = -1.0;
    }
    // Brake to stop at the goal itself, not at the edge of its tolerance: the base keeps rolling while
    // it decelerates at its limit. The straight line to the goal is never longer than the route left,
    // and the route left can read long while projection progress lags the robot, so brake for the
    // shorter: stopping in time, and slowing early only within a braking distance of the goal. Past
    // the path's end only the goal distance is left.
    if (direction > 0.0 && Math.abs(bearing) > rotateToHeadingAngle && base.driveModel.supportsInPlaceRotation()) {
      var turn = bearing * 2.0;
      if (turn > maxAngularSpeed) turn = maxAngularSpeed;
      if (turn < -maxAngularSpeed) turn = -maxAngularSpeed;
      return command(new Twist2(0.0, turn), durationSeconds);
    }
    var remainingDistance = atPathEnd ? goalDistance : Math.min(path.length - progressDistance, goalDistance);
    var speed = Math.min(Math.min(cruiseSpeed, base.motionLimits.maxLinearSpeed),
      Math.sqrt(2.0 * base.motionLimits.maxLinearAcceleration * remainingDistance));
    for (limit in currentSpeedLimits) {
      if (progressDistance >= limit.startDistanceMeters - 1e-9 && progressDistance <= limit.endDistanceMeters + 1e-9) {
        speed = Math.min(speed, limit.maximumSpeedMetersPerSecond);
      } else if (progressDistance < limit.startDistanceMeters) {
        var distanceToLimit = limit.startDistanceMeters - progressDistance;
        var brakingSpeed = Math.sqrt(limit.maximumSpeedMetersPerSecond
          * limit.maximumSpeedMetersPerSecond + 2.0 * base.motionLimits.maxLinearAcceleration * distanceToLimit);
        speed = Math.min(speed, brakingSpeed);
      }
    }
    if (Math.abs(curvature) > 1e-9) {
      speed = Math.min(speed, maxAngularSpeed / Math.abs(curvature));
      speed = Math.min(speed, Math.sqrt(maxLateralAcceleration / Math.abs(curvature)));
    }
    speed = Math.min(speed, base.pathSpeed(curvature));
    var linearSpeed = direction * speed;
    var angularRate = linearSpeed * curvature;
    if (angularRate > maxAngularSpeed) angularRate = maxAngularSpeed;
    if (angularRate < -maxAngularSpeed) angularRate = -maxAngularSpeed;
    return command(new Twist2(linearSpeed, angularRate), durationSeconds);
  }

  public function cancel():Void {
    if (isFollowing()) {
      base.stop(StopMode.Normal);
      commandedLinearSpeed = 0.0;
      trajectoryElapsedSeconds = 0.0;
      status = Cancelled;
    }
  }

  /** Installs a final command filter used by operational motion guards. */
  public function setCommandFilter(filter:Null<(Twist2) -> Twist2>):Void {
    commandFilter = filter;
  }

  /** Whether a command filter is currently owned by an operational layer. */
  public function hasCommandFilter():Bool return commandFilter != null;

  public function reset():Void {
    if (isFollowing()) base.stop(StopMode.Normal);
    currentPath = null;
    currentSpeedLimits = [];
    currentTrajectory = null;
    currentGoal = null;
    lastProjectionPose = null;
    progressDistance = 0.0;
    crossTrackError = 0.0;
    commandedLinearSpeed = 0.0;
    trajectoryElapsedSeconds = 0.0;
    status = Idle;
  }

  function updateTrajectory(state:LocalizationState, trajectory:Trajectory, durationSeconds:Float):NavigationStatus {
    trajectoryElapsedSeconds = Math.min(trajectory.durationSeconds, trajectoryElapsedSeconds + durationSeconds);
    var target = trajectory.sampleAt(trajectoryElapsedSeconds);
    var localTarget = target.pose.relativeTo(state.pose);
    var distanceSquared = localTarget.x * localTarget.x + localTarget.y * localTarget.y;
    var linear = target.twist.linear + 1.5 * localTarget.x;
    if (linear > Math.min(cruiseSpeed, base.motionLimits.maxLinearSpeed)) {
      linear = Math.min(cruiseSpeed,
        base.motionLimits.maxLinearSpeed);
    }
    if (linear < -Math.min(cruiseSpeed, base.motionLimits.maxLinearSpeed)) {
      linear = -Math.min(cruiseSpeed,
        base.motionLimits.maxLinearSpeed);
    }
    var angular = target.twist.angular + 2.0 * linear * localTarget.y / Math.max(distanceSquared,
      1e-6) + 2.0 * Pose2.wrapAngle(target.pose.yaw - state.pose.yaw);
    if (angular > maxAngularSpeed) angular = maxAngularSpeed;
    if (angular < -maxAngularSpeed) angular = -maxAngularSpeed;
    return command(new Twist2(linear, angular), durationSeconds);
  }

  function command(twist:Twist2, durationSeconds:Float):NavigationStatus {
    try {
      var filtered = commandFilter == null ? twist : commandFilter(twist);
      if (filtered == null) throw "Navigation command filter returned no command";
      var accepted = base.command(filtered, durationSeconds);
      commandedLinearSpeed = accepted.linear;
      return status;
    } catch (error:Exception) {
      return fail('$error');
    }
  }

  function fail(message:String):NavigationStatus {
    try base.stop(StopMode.Normal) catch (_:Exception) {}
    commandedLinearSpeed = 0.0;
    status = Failed(message == null || message == "" ? "Navigation failed" : message);
    return status;
  }

  function isFollowing():Bool return switch status {
    case Following:
      true;
    case _:
      false;
  };
}
