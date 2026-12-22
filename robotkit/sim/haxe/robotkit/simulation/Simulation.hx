package robotkit.simulation;

import NativeKitSim;
import RobotKitRuntime;
import RobotKitSimKit;
import collisionkit.CollisionGeometry;
import nativekit.sim.MotionType;
import nativekit.sim.SimFrame;
import nativekit.sim.SimSession;
import robotkit.model.CollisionShape;
import robotkit.model.CollisionShape.ShapeContact;
import robotkit.runtime.HomingSideControl;
import robotkit.runtime.NativeRuntimeEndpoint;
import robotkit.runtime.RobotContact;
import robotkit.runtime.RobotRuntime;
import robotkit.runtime.RobotRuntimeBlueprint;
import robotkit.runtime.VirtualDeviceOptions;
import spatialkit.Pose2;
import spatialkit.Transform3;
import spatialkit.Vec3;
import std.Int64;

private typedef StepObserverEntry = {id:Int, observer:SimulationStepObserver};

/**
 * The robots taking part in one SimKit session.
 *
 * The session's owner (Simulation.inSession()'s caller) advances it, alongside
 * its props and people, and controls its clock (step, start, stop, reset) and
 * its environment (session objects and actors) directly.
 *
 * The object creates RobotRuntime handles but remains their simulation owner:
 * callers should submit through those handles and advance the session once per
 * tick. It is intentionally separate from SimulatedRobot, which is only a
 * live Robot adapter for RobotWorld.
 */
class Simulation implements std.Disposable {
  final owner:Ownedrk_simulation;
  final robots:Array<RobotRuntime> = [];
  final robotBlueprints:Array<RobotRuntimeBlueprint> = [];
  final stepObservers:Array<StepObserverEntry> = [];
  final switchObservers:Map<Int, SimulatedSwitchSensorAdapter> = new Map();
  final powerUpOffsets:Map<Int, Array<Float>> = new Map();
  final powerUpSideDrives:Map<Int, Array<Int>> = new Map();
  var nextStepObserverId = 1;
  public final fixedTimestepSeconds:Float;
  /** The session this simulation joined. */
  final session:SimSession;
  /** Runs this simulation's step observers after each session tick. */
  var sessionObserverId:Int = 0;
  var sessionResetObserverId:Int = 0;
  final fixedTimestepNs:Int64;
  var sourceTimeNs:Int64 = Int64.ofInt(0);
  var disposed:Bool = false;

  /** Attaches robots to a stopped session the caller owns, steps, and outlives. */
  public function new(session:SimSession) {
    this.session = session;
    fixedTimestepSeconds = session.fixedTimestep();
    fixedTimestepNs = Int64.fromFloat(Math.max(1, Math.round(fixedTimestepSeconds * 1e9)));
    var attached = RobotKitSimKit.rk_simulation_create_in_session(session.nativeHandle());
    check(attached.status, "simulation.createInSession");
    owner = attached.out_simulation;
    sessionObserverId = session.addStepObserver(afterStep);
    sessionResetObserverId = session.addResetObserver(() -> {
      for (runtime in robots) SimulationEndpoints.beginEpoch(runtime.endpoint);
    });
  }

  /** Attaches robots to a stopped session the caller owns, steps, and outlives. */
  var space:Null<SimulationSpace> = null;

  /** Attaches robots and lets their drives configure the owned physics world. */
  public static function inSpace(space:SimulationSpace):Simulation {
    var result = new Simulation(space.session);
    result.space = space;
    return result;
  }

  public static function inSession(session:SimSession):Simulation return new Simulation(session);

  /** Robot poses from a frame captured from the session. */
  public function presentFrame(frame:SimFrame):SimulationPresentationSnapshot {
    ensureLive();
    var result = RobotKitSimKit.rk_simulation_present_frame(owner.borrow(), frame.nativeHandle());
    check(result.status, "simulation.presentFrame");
    try {
      return new SimulationPresentationSnapshot(result.out_presentation);
    } catch (error:Exception) {
      result.out_presentation.close();
      throw error;
    }
  }

  /** Adds topology before the first start or step. */
  public function addRobot(blueprint:RobotRuntimeBlueprint,
      ?initialPose:Pose2,
      ?virtualDevice:VirtualDeviceOptions,
      ?tool:Array<CollisionShape>,
      ?toolLink:Int,
      ?toolMargin:Float,
      ?toolGap:Float):RobotRuntime {
    return addRobotWithPose(blueprint,
      initialPose == null ? null : makePose([initialPose.x, initialPose.y, 0.0],
      [0.0, 0.0, Math.sin(initialPose.yaw * 0.5), Math.cos(initialPose.yaw * 0.5)]),
      virtualDevice,
      null,
      null,
      tool,
      toolLink,
      toolMargin,
      toolGap);
  }

  /** Adds a robot with a resettable 3D pose. Tool padding defaults to a proximity
   * gap; pass toolMargin to make it physical.
   */
  public function addRobotAtPose(blueprint:RobotRuntimeBlueprint,
      position:Array<Float>,
      rotation:Array<Float>,
      ?virtualDevice:VirtualDeviceOptions,
      ?linkCollisionBoxes:Array<Null<Array<Float>>>,
      ?closures:Array<SimulationClosure>,
      ?tool:Array<CollisionShape>,
      ?toolLink:Int,
      ?toolMargin:Float,
      ?toolGap:Float,
      holdAtRest:Bool = false,
      ?linkExcludes:Array<Int>,
      ?restContactGroup:Int64):RobotRuntime {
    if (position == null || position.length != 3 || rotation == null || rotation.length
      != 4) throw "Simulation.addRobotAtPose requires a three-component position and four-component rotation";
    return addRobotWithPose(blueprint,
      makePose(position, rotation),
      virtualDevice,
      linkCollisionBoxes,
      closures,
      tool,
      toolLink,
      toolMargin,
      toolGap,
      holdAtRest,
      linkExcludes,
      restContactGroup);
  }

  function addRobotWithPose(blueprint:RobotRuntimeBlueprint,
      initialPose:Null<rk_simulation_pose>,
      ?virtualDevice:VirtualDeviceOptions,
      ?linkCollisionBoxes:Array<Null<Array<Float>>>,
      ?closures:Array<SimulationClosure>,
      ?tool:Array<CollisionShape>,
      ?toolLink:Int,
      ?toolMargin:Float,
      ?toolGap:Float,
      holdAtRest:Bool = false,
      ?linkExcludes:Array<Int>,
      ?restContactGroup:Int64):RobotRuntime {
    ensureLive();
    if (blueprint == null) throw "Simulation requires a robot blueprint";
    if (virtualDevice == null && blueprint.switches.length > 0) SimulatedSwitchSensorAdapter.bindingIndices(blueprint);
    var currentSpace = space;
    if (currentSpace != null) {
      currentSpace.requireDrives(blueprint);
      if (virtualDevice
        != null) for (actuator in virtualDevice.actuators) currentSpace.requireInterval(actuator.holdInterval());
      currentSpace.requireStops(blueprint);
      for (shape in blueprint.linkCollisionShapes) {
        var surface = shape.shape.surface;
        if (surface != null) currentSpace.requireContact(surface);
      }
      for (pair in blueprint.contactPairs) currentSpace.requireContact(pair.surface);
    }
    var robotDesc:Null<rk_simulation_robot_desc> = null;
    var interpolatePosition = currentSpace != null && currentSpace.backend == SimulationSpace.MUJOCO
      && virtualDevice == null;
    if (initialPose != null
      || virtualDevice != null || blueprint.cylinderDrives.length > 0 || blueprint.velocityDrives.length > 0
      || blueprint.brakePhysics.length > 0 || restContactGroup != null || linkExcludes != null || interpolatePosition) {
      robotDesc = new rk_simulation_robot_desc();
      robotDesc.set_struct_size(rk_simulation_robot_desc.byteSize());
      if (interpolatePosition)
        robotDesc.set_flags(robotDesc.get_flags() | RobotKitSimKitConstants.RK_SIMULATION_ROBOT_INTERPOLATE_POSITION);
      if (restContactGroup != null) robotDesc.set_rest_contact_group(restContactGroup);
      robotDesc.set_initial_pose(initialPose == null ? makePose([0.0, 0.0, 0.0], [0.0, 0.0, 0.0, 1.0]) : initialPose);
      if (virtualDevice != null) {
        if (blueprint.jointCount > 64 || virtualDevice.actuators.length > 64
          || virtualDevice.controller.length != 32
          || !std.regex.Regex.compile("^[0-9a-fA-F]{32}$").unwrap().isMatch(virtualDevice.controller)
          || (virtualDevice.stepsPerUnit.length != 0 && virtualDevice.stepsPerUnit.length
          != blueprint.jointCount)) throw "Simulation virtual device configuration is invalid";
        if (virtualDevice.peripheralParameters.length > 64) throw "Too many virtual peripheral parameters";
        var externalMask = 0;
        for (slot in virtualDevice.externalSensorSlots) {
          if (slot < 0 || slot >= 8) throw "Virtual external sensor slot is out of range";
          externalMask |= 1 << slot;
        }
        robotDesc.set_virtual_external_sensor_mask(externalMask);
        robotDesc.set_virtual_peripheral_kind(virtualDevice.peripheralKind);
        robotDesc.set_virtual_peripheral_parameter_count(virtualDevice.peripheralParameters.length);
        for (i in 0...virtualDevice.peripheralParameters.length) robotDesc.set_virtual_peripheral_parameters(i,
          virtualDevice.peripheralParameters[i]);
        robotDesc.set_virtual_device_enabled(1);
        robotDesc.set_virtual_device_profile(virtualDevice.profile);
        robotDesc.set_virtual_device_tick_hz(virtualDevice.tickHz);
        robotDesc.set_virtual_device_step_tick_hz(virtualDevice.stepTickHz);
        robotDesc.set_virtual_device_offset_ticks(virtualDevice.offsetTicks);
        robotDesc.set_virtual_device_drift_ppm(virtualDevice.driftPpm);
        robotDesc.set_virtual_device_baud(virtualDevice.baud);
        robotDesc.set_virtual_device_latency_ns(virtualDevice.latencyNs);
        robotDesc.set_virtual_device_jitter_ns(virtualDevice.jitterNs);
        robotDesc.set_virtual_device_drop_rate(virtualDevice.frameDropRate);
        robotDesc.set_virtual_device_corruption_rate(virtualDevice.corruptionRate);
        robotDesc.set_virtual_device_seed(virtualDevice.seed);
        for (i in 0...blueprint.jointCount) robotDesc.set_virtual_device_steps_per_unit(i,
          virtualDevice.stepsPerUnit.length == 0 ? 1000.0 : virtualDevice.stepsPerUnit[i]);
        for (i in 0...16) {
          var byteValue = (switch Int.parse(virtualDevice.controller.substr(i * 2, 2).trim(), 16) {
            case Ok(v): v;
            case Err(_): null;
          });
          if (byteValue == null) throw "Simulation virtual device controller id is invalid";
          robotDesc.set_virtual_device_controller(i, byteValue);
        }
        robotDesc.set_virtual_device_target_error(virtualDevice.targetError);
        robotDesc.set_virtual_device_clock_bound_ns(virtualDevice.clockBoundNs);
        robotDesc.set_virtual_device_link_loss_timeout_ns(virtualDevice.linkLossTimeoutNs);
        if (virtualDevice.inputs.length > 64 || (virtualDevice.inputs.length > 0 && virtualDevice.profile
          != 1)) throw "Physical virtual switches require the full device profile and at most 64 inputs";
        robotDesc.set_virtual_device_input_count(virtualDevice.inputs.length);
        var inputIds = new Map<String, Bool>();
        for (i in 0...virtualDevice.inputs.length) {
          var input = virtualDevice.inputs[i];
          if (input.actuator < 0 || input.actuator >= virtualDevice.actuators.length
            || input.switchId.length == 0 || input.switchId.length > 63
            || inputIds.exists(input.switchId)) throw "Virtual input requires a unique switch ID and a wired actuator";
          inputIds.set(input.switchId, true);
          robotDesc.set_virtual_device_input_actuator(i, input.actuator);
          robotDesc.set_virtual_device_input_active_high(i, input.activeHigh ? 1 : 0);
          robotDesc.set_virtual_device_input_active_above(i, input.activeAbove ? 1 : 0);
          robotDesc.set_virtual_device_input_threshold_steps(i, input.thresholdSteps);
          for (byte in 0...input.switchId.length) robotDesc.set_virtual_device_input_switch_ids(i * 64 + byte,
            input.switchId.charCodeAt(byte));
        }
        robotDesc.set_virtual_device_actuator_count(virtualDevice.actuators.length);
        robotDesc.set_virtual_device_feedback_count(virtualDevice.actuators.length);
        for (i in 0...virtualDevice.actuators.length) {
          var actuator = virtualDevice.actuators[i];
          if (actuator.jointIndex >= blueprint.jointCount) throw "Virtual actuator references an unknown joint";
          robotDesc.set_virtual_device_actuator_joint(i, actuator.jointIndex);
          robotDesc.set_virtual_device_actuator_ratio(i, actuator.ratio);
          robotDesc.set_virtual_device_actuator_offset(i, actuator.offset);
          robotDesc.set_virtual_device_feedback_joint(i,
            actuator.feedbackJointIndex < 0 ? 255 : actuator.feedbackJointIndex);
          robotDesc.set_virtual_device_feedback_ratio(i, actuator.feedbackRatio);
          robotDesc.set_virtual_device_feedback_offset(i, actuator.feedbackOffset);
          robotDesc.set_virtual_device_actuator_steps_per_unit(i, actuator.stepsPerUnit);
          robotDesc.set_virtual_device_actuator_min_step_ticks(i, actuator.minStepTicks);
          robotDesc.set_virtual_device_actuator_direction_setup_ticks(i, actuator.directionSetupTicks);
          robotDesc.set_virtual_device_actuator_skew_bound(i, actuator.skewBound);
          robotDesc.set_virtual_device_actuator_hold_stiffness(i, actuator.holdStiffness);
          robotDesc.set_virtual_device_actuator_hold_damping(i, actuator.holdDamping());
          for (byte in 0...actuator.id.length) robotDesc.set_virtual_device_actuator_ids(i * 64 + byte,
            actuator.id.charCodeAt(byte));
        }
      }
    }
    if (blueprint.cylinderDrives.length > 0) {
      var desc = requireRobotDescription(robotDesc);
      desc.set_cylinder_drive_count(blueprint.cylinderDrives.length);
      for (index in 0...blueprint.cylinderDrives.length) {
        var drive = blueprint.cylinderDrives[index];
        var channelA = -1, channelB = -1;
        for (channelIndex in 0...blueprint.channels.length) {
          var channel = blueprint.channels[channelIndex];
          var isDigital = switch channel.safeValue {
            case Digital(_):
              true;
            case _:
              false;
          };
          if (!isDigital) continue;
          if (channel.id == drive.channelA) channelA = channelIndex;
          if (drive.channelB != null && channel.id == drive.channelB) channelB = channelIndex;
        }
        if (channelA < 0 || (drive.channelB != null
          && channelB < 0)) throw 'Cylinder drive on joint ${drive.joint} references an undeclared digital coil';
        var native = new rk_simulation_cylinder_drive();
        native.set_joint(drive.joint);
        native.set_channel_a(channelA);
        native.set_channel_b(drive.channelB == null ? -1 : channelB);
        native.set_normally_to_a(drive.normallyToA ? 1 : 0);
        var control = switch drive.control {
          case PressureEffort:
            RkCylinderControl.PressureEffort;
          case PressureHeld:
            RkCylinderControl.PressureHeld;
          case FlowLimited:
            RkCylinderControl.FlowLimited;
        };
        // The struct carries the control law as a fixed-width u32.
        native.set_control(control.rawValue);
        native.set_extension_force(drive.extensionForce);
        native.set_retraction_force(drive.retractionForce);
        native.set_extend_sign(drive.extendSign);
        native.set_rated_speed(drive.ratedSpeed);
        native.set_stroke(drive.stroke);
        native.set_approach_speed(drive.approachSpeed);
        native.set_working_speed(drive.workingSpeed);
        native.set_return_speed(drive.returnSpeed);
        native.set_change_point(drive.changePoint);
        native.set_retracted_position(drive.retractedPosition);
        desc.set_cylinder_drives(index, native);
      }
    }
    if (blueprint.velocityDrives.length > 0) {
      var desc = requireRobotDescription(robotDesc);
      desc.set_velocity_drive_count(blueprint.velocityDrives.length);
      for (index in 0...blueprint.velocityDrives.length) {
        var drive = blueprint.velocityDrives[index];
        var speedChannel = -1, directionChannel = -1;
        for (channelIndex in 0...blueprint.channels.length) {
          var channel = blueprint.channels[channelIndex];
          var isAnalog = switch channel.safeValue {
            case Analog(_):
              true;
            case _:
              false;
          };
          if (!isAnalog) continue;
          if (channel.id == drive.speedChannel) speedChannel = channelIndex;
          if (channel.id == drive.directionChannel) directionChannel = channelIndex;
        }
        if (speedChannel < 0
          || directionChannel < 0) throw 'Velocity drive on joint ${drive.joint} references undeclared analog channels';
        var native = new rk_simulation_velocity_drive();
        native.set_joint(drive.joint);
        native.set_speed_channel(speedChannel);
        native.set_direction_channel(directionChannel);
        native.set_radians_per_speed_unit(drive.radiansPerSpeedUnit);
        native.set_max_effort(drive.maxEffort);
        native.set_max_rate(drive.maxRate);
        desc.set_velocity_drives(index, native);
      }
    }
    if (blueprint.brakePhysics.length
      != blueprint.brakes.length) throw "Every brake interlock requires one physical brake";
    if (blueprint.brakePhysics.length > 0) {
      var desc = requireRobotDescription(robotDesc);
      desc.set_brake_count(blueprint.brakePhysics.length);
      for (index in 0...blueprint.brakePhysics.length) {
        var brake = blueprint.brakePhysics[index];
        var matched = false;
        for (control in blueprint.brakes) if (control.joint == brake.joint) matched = true;
        if (!matched) throw "Physical brake has no controller interlock";
        for (earlier in 0...index) if (blueprint.brakePhysics[earlier].joint
          == brake.joint) throw "Duplicate physical brake joint";
        var native = new rk_simulation_brake();
        native.set_joint(brake.joint);
        native.set_holding_effort(brake.holdingEffort);
        native.set_release_delay(brake.releaseDelay);
        native.set_application_delay(brake.applicationDelay);
        desc.set_brakes(index, native);
      }
    }
    if (linkCollisionBoxes != null) {
      if (linkCollisionBoxes.length
        != blueprint.linkCount) throw "Simulation link collision boxes must match the link count";
      if (robotDesc == null) {
        robotDesc = new rk_simulation_robot_desc();
        robotDesc.set_struct_size(rk_simulation_robot_desc.byteSize());
      }
      for (link in 0...linkCollisionBoxes.length) {
        var bounds = linkCollisionBoxes[link];
        if (bounds == null) continue;
        if (bounds.length != 3) throw "Simulation link collision box needs three extents";
        for (axis in 0...3) {
          if (!Math.isFinite(bounds[axis])
            || bounds[axis] <= 0.0) throw "Simulation link collision extents must be finite and positive";
          robotDesc.set_collision_half_extents(link * 3 + axis, bounds[axis]);
        }
      }
    }
    if (closures != null && closures.length > 0) {
      if (closures.length > 64) throw "Simulation supports at most 64 assembly closures";
      if (robotDesc == null) {
        robotDesc = new rk_simulation_robot_desc();
        robotDesc.set_struct_size(rk_simulation_robot_desc.byteSize());
      }
      robotDesc.set_closure_count(closures.length);
      for (index in 0...closures.length) {
        var source = closures[index];
        if (source.parentLink < 0 || source.childLink < 0 || source.parentLink >= blueprint.linkCount
          || source.childLink >= blueprint.linkCount || source.anchorParent.length != 3
          || source.axisParent.length != 3) throw "Simulation closure has invalid links or geometry";
        var native = new rk_simulation_closure_desc();
        native.set_parent_link(source.parentLink);
        native.set_child_link(source.childLink);
        native.set_type(source.type);
        for (axis in 0...3) {
          native.set_anchor_parent(axis, source.anchorParent[axis]);
          native.set_axis_parent(axis, source.axisParent[axis]);
        }
        robotDesc.set_closures(index, native);
      }
    }
    function nativeShape(shape:CollisionShape, link:Int):rk_simulation_link_shape {
      var invalid = shape.validate();
      if (invalid != null) throw invalid;
      var native = new rk_simulation_link_shape();
      native.set_link(link);
      var size:Array<Float> = switch shape.geometry {
        case CollisionGeometry.Box(x, y, z):
          native.set_type(RobotKitSimKitConstants.RK_LINK_SHAPE_BOX);
          [x, y, z];
        case CollisionGeometry.Sphere(radius):
          native.set_type(RobotKitSimKitConstants.RK_LINK_SHAPE_SPHERE);
          [radius];
        case CollisionGeometry.Capsule(radius, half):
          native.set_type(RobotKitSimKitConstants.RK_LINK_SHAPE_CAPSULE);
          [radius, half];
        case CollisionGeometry.Cylinder(radius, half):
          native.set_type(RobotKitSimKitConstants.RK_LINK_SHAPE_CYLINDER);
          [radius, half];
        case Convex(points):
          if (points.length < 12
            || points.length > 192 || points.length % 3 != 0) throw "Simulation convex shape needs 4..64 vertices";
          native.set_type(RobotKitSimKitConstants.RK_LINK_SHAPE_CONVEX);
          native.set_vertex_count((points.length / 3).toInt());
          for (i in 0...points.length) native.set_vertices(i, points[i]);
          [];
        case _:
          throw "Scene geometry is not accepted on a link";
      };
      for (axis in 0...size.length) native.set_size(axis, size[axis]);
      for (axis in 0...3) native.set_position(axis, shape.position[axis]);
      for (axis in 0...4) native.set_rotation(axis, shape.rotation[axis]);
      var surface = shape.surface;
      if (surface != null) {
        for (axis in 0...3) native.set_friction(axis, surface.friction[axis]);
        native.set_friction_dimensions(surface.frictionDimensions);
        native.set_contact_time_constant(surface.contactTimeConstant);
        native.set_contact_damping_ratio(surface.contactDampingRatio);
      }
      native.set_contact_filter(switch shape.contact {
        case Layers:
          0;
        case PairsOnly:
          1;
        case PairsAndEnvironment:
          2;
      });
      return native;
    }
    if (tool != null && tool.length > 0) {
      if (tool.length > 16) throw "Simulation tool supports at most 16 shapes";
      var link = toolLink == null ? blueprint.linkCount - 1 : toolLink;
      if (link < 0 || link >= blueprint.linkCount) throw "Simulation tool link is outside the robot";
      var margin = toolMargin == null ? 0.0 : toolMargin;
      if (!Math.isFinite(margin) || margin < 0) throw "Simulation tool margin is invalid";
      if (robotDesc == null) {
        robotDesc = new rk_simulation_robot_desc();
        robotDesc.set_struct_size(rk_simulation_robot_desc.byteSize());
      }
      robotDesc.set_tool_link_index(link);
      robotDesc.set_tool_shape_count(tool.length);
      robotDesc.set_tool_margin(margin);
      for (index in 0...tool.length) {
        var shape = tool[index];
        if (shape == null) throw "Simulation tool shapes cannot contain null";
        var invalid = shape.validate();
        if (invalid != null) throw invalid;
        // Preserve the existing tool box's convex contact representation.
        var transported = switch shape.geometry {
          case Box(x, y, z):
            var points = [for (i in 0...8) for (a in 0...3)((i & (1
              << a)) == 0 ? -1 : 1) * (a == 0 ? x : a == 1 ? y : z)];
            var convex = new CollisionShape(Convex(points), shape.position, shape.rotation);
            convex.surface = shape.surface;
            convex.contact = shape.contact;
            convex;
          case _:
            shape;
        };
        var gap = toolGap == null ? shape.inflation : toolGap;
        if (!Math.isFinite(gap) || gap < 0) throw "Simulation tool gap is invalid";
        robotDesc.set_tool_shape_gap(index, gap);
        robotDesc.set_tool_shapes(index, nativeShape(transported, link));
      }
    }
    var shapes = blueprint.linkCollisionShapes;
    var extraHulls:Array<rk_simulation_link_hull> = [];
    if (shapes.length > 0) {
      var packed = SimulationCollisionPacking.packWithOverflow(shapes,
        blueprint.contactPairs,
        RobotKitSimKitConstants.RK_MAX_LINK_SHAPES);
      if (robotDesc == null) {
        robotDesc = new rk_simulation_robot_desc();
        robotDesc.set_struct_size(rk_simulation_robot_desc.byteSize());
      }
      robotDesc.set_link_shape_count(packed.shapes.length);
      for (index in 0...packed.shapes.length) {
        var source = shapes[packed.shapes[index]];
        var invalid = source.shape.validate();
        if (invalid != null) throw invalid;
        var native = nativeShape(source.shape, source.link);
        robotDesc.set_link_shapes(index, native);
      }
      var inlineHullCount = Math.min(packed.hulls.length, RobotKitSimKitConstants.RK_MAX_LINK_HULLS).toInt();
      robotDesc.set_link_hull_count(inlineHullCount);
      for (index in 0...packed.hulls.length) {
        var source = shapes[packed.hulls[index]], shape = source.shape;
        var invalid = shape.validate();
        if (invalid != null) throw invalid;
        var hull = new rk_simulation_link_hull(), vertices = shape.convexVertices();
        hull.set_link(source.link);
        hull.set_vertex_count((vertices.length / 3).toInt());
        for (coordinate in 0...vertices.length) hull.set_vertices(coordinate, vertices[coordinate]);
        var surface = shape.surface;
        if (surface != null) {
          for (axis in 0...3) hull.set_friction(axis, surface.friction[axis]);
          hull.set_friction_dimensions(surface.frictionDimensions);
          hull.set_contact_time_constant(surface.contactTimeConstant);
          hull.set_contact_damping_ratio(surface.contactDampingRatio);
        }
        hull.set_contact_filter(switch shape.contact {
          case Layers:
            0;
          case PairsOnly:
            1;
          case PairsAndEnvironment:
            2;
        });
        if (index < inlineHullCount) robotDesc.set_link_hulls(index, hull);
        else extraHulls.push(hull);
      }
      var pairs = blueprint.contactPairs;
      if (pairs.length > RobotKitSimKitConstants.RK_MAX_CONTACT_PAIRS)
        throw 'Simulation supports at most ${RobotKitSimKitConstants.RK_MAX_CONTACT_PAIRS} contact pairs';
      robotDesc.set_contact_pair_count(pairs.length);
      for (index in 0...pairs.length) {
        var pair = pairs[index];
        var native = new rk_simulation_contact_pair();
        native.set_shape_a(packed.shapeMap[pair.shapeA]);
        native.set_shape_b(packed.shapeMap[pair.shapeB]);
        for (axis in 0...3) native.set_friction(axis, pair.surface.friction[axis]);
        native.set_friction_dimensions(pair.surface.frictionDimensions);
        native.set_contact_time_constant(pair.surface.contactTimeConstant);
        native.set_contact_damping_ratio(pair.surface.contactDampingRatio);
        robotDesc.set_contact_pairs(index, native);
      }
    }
    // Joints hold the designed pose until commanded, like servos enabled at power-on.
    if (holdAtRest) {
      if (robotDesc == null) {
        robotDesc = new rk_simulation_robot_desc();
        robotDesc.set_struct_size(rk_simulation_robot_desc.byteSize());
      }
      var desc = requireRobotDescription(robotDesc);
      desc.set_flags(desc.get_flags() | RobotKitSimKitConstants.RK_SIMULATION_ROBOT_HOLD_AT_REST);
    }
    // The links exclude exactly these pairs (link indices, two per pair) from each other: a collision
    // description's allowed pairs (collisionkit COLLISION.md CL3b).
    if (linkExcludes != null) {
      if (linkExcludes.length % 2 != 0 || linkExcludes.length > 2 * RobotKitSimKitConstants.RK_MAX_LINK_EXCLUDES)
        throw 'Simulation link excludes are pairs, at most ${RobotKitSimKitConstants.RK_MAX_LINK_EXCLUDES}';
      if (robotDesc == null) {
        robotDesc = new rk_simulation_robot_desc();
        robotDesc.set_struct_size(rk_simulation_robot_desc.byteSize());
      }
      var desc = requireRobotDescription(robotDesc);
      for (link in linkExcludes) if (link < 0
        || link >= blueprint.linkCount) throw "Simulation link exclude names an unknown link";
      desc.set_link_exclude_count((linkExcludes.length / 2).toInt());
      for (index in 0...linkExcludes.length) desc.set_link_excludes(index, linkExcludes[index]);
      desc.set_flags(desc.get_flags() | RobotKitSimKitConstants.RK_SIMULATION_ROBOT_EXPLICIT_EXCLUDES);
    }
    // Validate descriptor capacity before adding a robot, so a malformed law leaves no partial robot.
    for (coupling in blueprint.couplings) if (coupling.stiffnessLaw != null) {
      if (coupling.stiffnessLaw.length > NativeKitSimConstants.NKSIM_MAX_COMPLIANCE_SPRINGS)
        throw "Simulation compliance has too many parallel springs";
      for (spring in coupling.stiffnessLaw) if (spring.coordinates.length
        > NativeKitSimConstants.NKSIM_MAX_COMPLIANCE_COORDINATES)
        throw "Simulation compliance has too many coordinates per spring";
    }
    var result = RobotKitSimKit.rk_simulation_add_robot_with_hulls(owner.borrow(), blueprint.nativeValue(), robotDesc,
      extraHulls);
    check(result.status, "simulation.addRobot");
    for (coupling in blueprint.couplings) if (coupling.stiffnessLaw != null) {
      var springs = coupling.stiffnessLaw;
      var law = new rk_simulation_coupling_law_desc();
      law.set_struct_size(rk_simulation_coupling_law_desc.byteSize());
      law.set_leader(coupling.leader);
      law.set_follower(coupling.follower);
      law.set_spring_count(springs.length);
      for (index in 0...springs.length) {
        var spring = springs[index];
        law.set_compliance(index, spring.compliance);
        law.set_coordinate_count(index, spring.coordinates.length);
        for (c in 0...spring.coordinates.length) {
          law.set_coordinate_joint(index * NativeKitSimConstants.NKSIM_MAX_COMPLIANCE_COORDINATES + c,
            spring.coordinates[c].joint);
          law.set_gradient(index * NativeKitSimConstants.NKSIM_MAX_COMPLIANCE_COORDINATES + c,
            spring.coordinates[c].coefficient);
        }
      }
      check(RobotKitSimKit.rk_simulation_set_coupling_law(owner.borrow(), robots.length, law),
        "simulation.setCouplingLaw");
    }
    var runtime:Null<RobotRuntime> = null;
    var capture = () -> {
      var bound = runtime;
      return bound == null ? [] : robotContacts(bound);
    };
    var endpoint = virtualDevice == null ? SimulationEndpoints.simulation(result.out_runtime,
      capture) : SimulationEndpoints.virtualDevice(result.out_runtime,
      capture);
    var createdRuntime = RobotRuntime.create(blueprint, endpoint);
    runtime = createdRuntime;
    robots.push(createdRuntime);
    robotBlueprints.push(blueprint);
    // Native simulation samples actual physics coordinates, including applied slip.
    // Virtual-device inputs are supplied by the device protocol rather than host synthesis.
    if (virtualDevice == null && blueprint.switches.length > 0) {
      var observedRuntime:RobotRuntime = createdRuntime;
      var switches = new SimulatedSwitchSensorAdapter(blueprint,
        observedRuntime,
        positions -> observedRuntime.copyPhysicalPositionsInto(positions));
      addStepObserver(switches);
      switchObservers.set(robots.length - 1, switches);
    }
    return createdRuntime;
  }

  /** Contacts for a runtime attached to this simulation. */
  public function ownsRobot(runtime:RobotRuntime):Bool {
    ensureLive();
    return runtime != null && robots.indexOf(runtime) >= 0;
  }

  /** MuJoCo provides solved contact wrenches; the deterministic backend does not model them. */
  public function supportsContactWrenches():Bool return space != null && space.backend == SimulationSpace.MUJOCO;

  public function robotContacts(runtime:RobotRuntime):Array<RobotContact> {
    ensureLive();
    if (runtime == null || robots.indexOf(runtime) < 0) throw "Runtime does not belong to this simulation";
    var capture = RobotKitSimKit.rk_simulation_capture_robot_contacts(owner.borrow(),
      (cast runtime.endpoint:NativeRuntimeEndpoint).nativeHandle());
    check(capture.status, "simulation.robotContacts");
    var contacts:Array<RobotContact> = [];
    var list = capture.out_list;
    try {
      var countResult = RobotKitSimKit.rk_robot_contact_list_count(list.borrow());
      check(countResult.status, "simulation.robotContacts.count");
      var stepResult = RobotKitSimKit.rk_robot_contact_list_step_index(list.borrow());
      check(stepResult.status, "simulation.robotContacts.stepIndex");
      for (index in 0...countResult.out_count) {
        var value = new rk_robot_contact();
        value.set_struct_size(rk_robot_contact.byteSize());
        var result = RobotKitSimKit.rk_robot_contact_list_get(list.borrow(), index, value);
        check(result.status, "simulation.robotContact");
        value = result.out_contact;
        contacts.push({
          linkIndex: value.get_link_index(),
          toolPieceIndex: value.get_tool_piece_index(),
          otherPieceIndex: value.get_other_piece_index(),
          otherObject: value.get_other_object().rawValue,
          distance: value.get_distance(),
          position: new Vec3(value.get_position(0), value.get_position(1), value.get_position(2)),
          normal: new Vec3(value.get_normal(0), value.get_normal(1), value.get_normal(2)),
          wrenchValid: value.get_wrench_valid() != 0,
          force: new Vec3(value.get_force_on_link(0), value.get_force_on_link(1), value.get_force_on_link(2)),
          torque: new Vec3(value.get_torque_on_link(0), value.get_torque_on_link(1), value.get_torque_on_link(2)),
          carriedObject: value.get_carried_object().rawValue,
          active: value.get_active() != 0,
          stepIndex: stepResult.out_step_index,
          otherKind: cast value.get_other_kind(),
          otherRobot: value.get_other_robot(),
          otherLink: value.get_other_link()
        });
      }
    } catch (error:Exception) {
      list.close();
      throw error;
    }
    list.close();
    return contacts;
  }

  /** Logical source time for explicitly stepped sensors. It stays monotonic
   * across physics resets so published frames remain ordered. */
  public function sourceTimestampNs():Int64 return sourceTimeNs;

  public function addStepObserver(observer:SimulationStepObserver):Int {
    ensureLive();
    if (observer == null) throw "Simulation step observer is required";
    var id = nextStepObserverId++;
    stepObservers.push({id: id, observer: observer});
    return id;
  }

  public function removeStepObserver(id:Int):Void {
    for (index in 0...stepObservers.length) if (stepObservers[index].id == id) {
      stepObservers.splice(index, 1);
      return;
    }
  }

  /**
   * Runs step observers after each session tick, keeping the monotonically
   * increasing simulation source time explicitly stepped sensors read.
   */
  function afterStep():Void {
    sourceTimeNs = Int64.add(sourceTimeNs, fixedTimestepNs);
    for (entry in stepObservers.copy()) {
      var registered = false;
      for (current in stepObservers) if (current.id == entry.id) registered = true;
      if (registered) entry.observer.afterSimulationStep(sourceTimeNs);
    }
  }

  /** A virtual link is ready only after its device observation and clock qualification. */
  public function virtualDeviceReady(robotIndex:Int):Bool {
    ensureLive();
    var call = RobotKitSimKit.rk_simulation_virtual_device_ready(owner.borrow(), robotIndex);
    check(call.status, "simulation.virtualDeviceReady");
    return call.out_ready != 0;
  }

  /** Deliver device stop before the simulation clock is frozen. */
  public function stopVirtualDevice(robotIndex:Int):Void {
    ensureLive();
    check(RobotKitSimKit.rk_simulation_stop_virtual_device(owner.borrow(), robotIndex), "simulation.stopVirtualDevice");
  }

  /** Supplies a board-defined numeric input; the explicit peripheral kind owns the input index. */
  public function setVirtualDeviceInput(robotIndex:Int, kind:Int, input:Int, value:Float):Void {
    ensureLive();
    check(RobotKitSimKit.rk_simulation_set_virtual_device_input(owner.borrow(), robotIndex, kind, input, value),
      "simulation.setVirtualDeviceInput");
  }

  /** Latest device sample; sequence zero means no observation has arrived yet. */
  public function virtualDeviceSensor(robotIndex:Int, slot:Int):rk_simulation_device_sensor {
    ensureLive();
    var value = new rk_simulation_device_sensor();
    check(RobotKitSimKit.rk_simulation_get_virtual_device_sensor(owner.borrow(), robotIndex, slot, value).status,
      "simulation.virtualDeviceSensor");
    return value;
  }

  /** Actual physics joint sample, with its own completed-snapshot clock. */
  public function jointSample(robotIndex:Int, joint:Int):rk_simulation_joint_sample {
    ensureLive();
    var value = new rk_simulation_joint_sample();
    check(RobotKitSimKit.rk_simulation_get_joint_sample(owner.borrow(), robotIndex, joint, value).status,
      "simulation.jointSample");
    return value;
  }

  /** GPIO/analog output already executed by the virtual board. */
  public function virtualDeviceChannel(robotIndex:Int, channel:Int):Float {
    ensureLive();
    var call = RobotKitSimKit.rk_simulation_get_virtual_device_channel(owner.borrow(), robotIndex, channel);
    check(call.status, "simulation.virtualDeviceChannel");
    return call.out_value;
  }

  /** Injects a virtual RKD6 link loss or reconnects the link. */
  public function cutVirtualDeviceLink(robotIndex:Int, cut:Bool):Void {
    ensureLive();
    if (robotIndex < 0 || robotIndex >= robots.length) throw "Simulation virtual-device robot index is out of range";
    check(RobotKitSimKit.rk_simulation_cut_virtual_device_link(owner.borrow(), robotIndex, cut ? 1 : 0),
      "simulation.cutVirtualDeviceLink");
  }

  /** Restores one robot's initial body pose and runtime state. The session
   * must be stopped. */
  public function resetRobot(robotIndex:Int):Void {
    ensureLive();
    check(RobotKitSimKit.rk_simulation_reset_robot(owner.borrow(), robotIndex), "simulation.resetRobot");

    SimulationEndpoints.beginEpoch(robots[robotIndex].endpoint);

    var offsets = powerUpOffsets.get(robotIndex);
    if (offsets != null) {
      var drives = powerUpSideDrives.get(robotIndex);
      if (drives == null) setPowerUpOffsets(robotIndex, offsets);
      else setPowerUpSides(robotIndex, offsets, drives);
    }
    robots[robotIndex].afterNativeReset();
    var switches = switchObservers.get(robotIndex);
    if (switches != null) switches.reset();

  }

  /**
   * Puts one robot joint `offset` (joint units) behind its commanded position from the next command
   * on, as a stepper that lost steps is, until reset. A joint's coupled joints need the matching
   * offsets. Accepted while the simulation runs.
   */
  /** Configure a stopped cold/reset robot's physical power-up pose and unknown counter origin.
   * Full coupling-consistent joint vector in SI units; later lost steps use setJointSlip. */
  public function setPowerUpOffsets(robotIndex:Int, offsets:Array<Float>):Void {
    ensureLive();
    if (offsets == null) throw "Power-up offsets require a full joint vector";
    check(RobotKitSimKit.rk_simulation_set_power_up_offsets(owner.borrow(), robotIndex, offsets),
      "simulation.setPowerUpOffsets");
    powerUpOffsets.set(robotIndex, offsets.copy());
    powerUpSideDrives.remove(robotIndex);
  }

  /** Cold placement including explicit motor-side racking; retain it across robot reset. */
  public function setPowerUpSides(robotIndex:Int, offsets:Array<Float>, drives:Array<Int>):Void {
    ensureLive();
    if (offsets == null || drives == null
      || drives.length == 0) throw "Side startup placement requires offsets and explicit motor followers";
    check(RobotKitSimKit.rk_simulation_set_power_up_sides(owner.borrow(), robotIndex, offsets, drives),
      "simulation.setPowerUpSides");
    powerUpOffsets.set(robotIndex, offsets.copy());
    powerUpSideDrives.set(robotIndex, drives.copy());
  }

  public function setJointSlip(robotIndex:Int, joint:Int, offset:Float):Void {
    ensureLive();
    check(RobotKitSimKit.rk_simulation_set_joint_slip(owner.borrow(), robotIndex, joint, offset),
      "simulation.setJointSlip");
  }

  /** Sets upstream cylinder pressure over its rating. Declared load checks can retain port pressure; robot resets retain the cell's supply pressure. */
  public function setCylinderPressureRatio(robotIndex:Int, drive:Int, ratio:Float):Void {
    ensureLive();
    if (!Math.isFinite(ratio) || ratio < 0) throw "Cylinder pressure ratio must be finite and not negative";
    check(RobotKitSimKit.rk_simulation_set_cylinder_pressure_ratio(owner.borrow(), robotIndex, drive, ratio),
      "simulation.setCylinderPressureRatio");
  }

  /** Hold one motor-side shaft at a physical SI position while its leader continues.
   * Release retains follower slip. The homing owner must release on every exit path. */
  public function setSquaringHold(robotIndex:Int, joint:Int, active:Bool, position:Float):Void {
    ensureLive();
    if (!Math.isFinite(position)) throw "Squaring hold requires a finite physical shaft position";
    check(RobotKitSimKit.rk_simulation_set_squaring_hold(owner.borrow(), robotIndex, joint, active ? 1 : 0, position),
      "simulation.setSquaringHold");
  }

  /** Create a side controller tied to the runtime owned at this robot index. */
  public function homingSides(robotIndex:Int):HomingSideControl {
    ensureLive();
    if (robotIndex < 0 || robotIndex >= robots.length) throw "Unknown homing robot index";
    return new SimulatedHomingSides(this, robotIndex, robots[robotIndex], robotBlueprints[robotIndex]);
  }

  /** Teleports one robot base while leaving the shared clock untouched. The
   * session must be stopped. */
  public function teleportRobot(robotIndex:Int, position:Array<Float>, ?rotation:Array<Float>):Void {
    ensureLive();
    if (position == null || position.length != 3) throw "Simulation.teleportRobot requires a three-component position";
    var pose = makePose(position, rotation);
    check(RobotKitSimKit.rk_simulation_teleport_robot(owner.borrow(), robotIndex, pose), "simulation.teleportRobot");
  }

  /**
   * Moves one robot's kinematic base to a pose that takes effect on the next
   * tick. Unlike teleportRobot, this keeps a realtime clock running, keeps
   * sensor history, and does not change the pose restored by reset or
   * resetRobot. The base's velocity over the tick is the motion from its
   * previous pose, so the IMU measures consecutive drives as continuous
   * motion. Use it to drive a base every tick; use placeRobotBase for a jump.
   */
  public function driveRobotBase(robotIndex:Int, position:Array<Float>, ?rotation:Array<Float>):Void {
    ensureLive();
    if (position == null || position.length != 3) throw "Simulation.driveRobotBase requires a three-component position";
    var pose = makePose(position, rotation);
    check(RobotKitSimKit.rk_simulation_drive_robot_base(owner.borrow(), robotIndex, pose), "simulation.driveRobotBase");
  }

  /**
   * Jumps one robot's base to a pose for the next tick without stopping a
   * realtime clock, resetting sensors, or changing the reset pose. The base
   * keeps its body-frame velocity through the jump, so the IMU sees no spike,
   * and a differential-drive plant continues from the new pose.
   */
  public function placeRobotBase(robotIndex:Int, position:Array<Float>, ?rotation:Array<Float>):Void {
    ensureLive();
    if (position == null || position.length != 3) throw "Simulation.placeRobotBase requires a three-component position";
    var pose = makePose(position, rotation);
    check(RobotKitSimKit.rk_simulation_place_robot_base(owner.borrow(), robotIndex, pose), "simulation.placeRobotBase");
  }

  /**
   * Couples one robot's wheel velocity targets to its kinematic base. Each
   * tick the base rolls by the wheel targets the robot applied for that tick
   * (after runtime clamping, zero after any stop), before physics advances,
   * whatever submitted them. Joint indices are robot joint indices; lengths
   * are metres. A wheel's direction is -1 when a positive joint rate rolls it
   * backward. The plant starts from the base's current pose.
   */
  public function setDifferentialDrive(robotIndex:Int,
      leftWheelJoint:Int,
      rightWheelJoint:Int,
      wheelRadius:Float,
      trackWidth:Float,
      leftDirection:Int = 1,
      rightDirection:Int = 1):Void {
    ensureLive();
    if (leftWheelJoint < 0 || rightWheelJoint < 0) throw "Simulation.setDifferentialDrive requires wheel joint indices";
    var desc = new rk_simulation_differential_drive_desc();
    desc.set_struct_size(rk_simulation_differential_drive_desc.byteSize());
    desc.set_left_wheel_joint(leftWheelJoint);
    desc.set_right_wheel_joint(rightWheelJoint);
    desc.set_wheel_radius(wheelRadius);
    desc.set_track_width(trackWidth);
    if (Math.abs(leftDirection) != 1
      || Math.abs(rightDirection) != 1) throw "Simulation.setDifferentialDrive wheel directions must be 1 or -1";
    desc.set_reversed_wheels((leftDirection < 0 ? RobotKitSimKitConstants.RK_DRIVE_REVERSED_LEFT
      : 0) | (rightDirection < 0 ? RobotKitSimKitConstants.RK_DRIVE_REVERSED_RIGHT : 0));
    check(RobotKitSimKit.rk_simulation_set_differential_drive(owner.borrow(), robotIndex, desc),
      "simulation.setDifferentialDrive");
  }

  /** Removes a robot's differential-drive coupling; the base stays in place. */
  public function clearDifferentialDrive(robotIndex:Int):Void {
    ensureLive();
    check(RobotKitSimKit.rk_simulation_clear_differential_drive(owner.borrow(), robotIndex),
      "simulation.clearDifferentialDrive");
  }

  /**
   * Reads a robot's differential-drive plant after the latest tick: its
   * planar pose (yaw unwrapped) and the wheel rates the robot applied.
   */
  public function differentialDriveState(robotIndex:Int):SimulationDifferentialDriveState {
    ensureLive();
    var state = new rk_simulation_differential_drive_state();
    state.set_struct_size(rk_simulation_differential_drive_state.byteSize());
    var result = RobotKitSimKit.rk_simulation_get_differential_drive_state(owner.borrow(), robotIndex, state);
    check(result.status, "simulation.differentialDriveState");
    return {
      enabled: state.get_enabled() != 0,
      x: state.get_x(),
      y: state.get_y(),
      yaw: state.get_yaw(),
      height: state.get_height(),
      leftWheelRate: state.get_left_wheel_rate(),
      rightWheelRate: state.get_right_wheel_rate()
    };
  }

  /**
   * Couples one robot's three omni-wheel velocity targets to its kinematic
   * base, like setDifferentialDrive but decoding a full planar body twist, so
   * the base can strafe. `wheelAngles` are the wheels' mount angles about +Z
   * from the base's x axis; see rk_simulation_set_omni_drive.
   */
  public function setOmniDrive(robotIndex:Int,
      wheelJoints:Array<Int>,
      wheelAngles:Array<Float>,
      wheelRadius:Float,
      baseRadius:Float):Void {
    ensureLive();
    if (wheelJoints == null || wheelJoints.length != 3 || wheelAngles == null
      || wheelAngles.length != 3) throw "Simulation.setOmniDrive requires three wheel joints and three wheel angles";
    for (joint in wheelJoints) if (joint < 0) throw "Simulation.setOmniDrive requires wheel joint indices";
    var desc = new rk_simulation_omni_drive_desc();
    desc.set_struct_size(rk_simulation_omni_drive_desc.byteSize());
    for (index in 0...3) {
      desc.set_wheel_joints(index, wheelJoints[index]);
      desc.set_wheel_angles(index, wheelAngles[index]);
    }
    desc.set_wheel_radius(wheelRadius);
    desc.set_base_radius(baseRadius);
    check(RobotKitSimKit.rk_simulation_set_omni_drive(owner.borrow(), robotIndex, desc), "simulation.setOmniDrive");
  }

  /** Removes a robot's omni-wheel coupling; the base stays in place. */
  public function clearOmniDrive(robotIndex:Int):Void {
    ensureLive();
    check(RobotKitSimKit.rk_simulation_clear_omni_drive(owner.borrow(), robotIndex), "simulation.clearOmniDrive");
  }

  /**
   * Reads a robot's omni-wheel plant after the latest tick: its planar pose
   * (yaw unwrapped) and the three wheel rates the robot applied.
   */
  public function omniDriveState(robotIndex:Int):SimulationOmniDriveState {
    ensureLive();
    var state = new rk_simulation_omni_drive_state();
    state.set_struct_size(rk_simulation_omni_drive_state.byteSize());
    var result = RobotKitSimKit.rk_simulation_get_omni_drive_state(owner.borrow(), robotIndex, state);
    check(result.status, "simulation.omniDriveState");
    return {
      enabled: state.get_enabled() != 0,
      x: state.get_x(),
      y: state.get_y(),
      yaw: state.get_yaw(),
      height: state.get_height(),
      wheelRates: [for (index in 0...3) state.get_wheel_rates(index)]
    };
  }

  /**
   * Places a robot's joints, in joint order, as a pose to start from (such as
   * a standing keyframe) while the simulation is stopped. Velocities become
   * zero; reset returns joints to zero.
   */
  public function setJointPositions(robotIndex:Int, positions:Array<Float>):Void {
    ensureLive();
    check(RobotKitSimKit.rk_simulation_set_joint_positions(owner.borrow(), robotIndex, positions),
      "simulation.setJointPositions");
  }

  /** Drives a process-owned tool coordinate between ticks, preserving other joint commands. */
  /**
   * Makes a process-owned tool joint a passive spring resting at `restPosition`, with `stiffness` and `damping` in the
   * joint's units (see `rk_simulation_spring_process_joint`).
   */
  public function springProcessJoint(robotIndex:Int,
      joint:Int, restPosition:Float, stiffness:Float, damping:Float):Void {
    ensureLive();
    check(RobotKitSimKit.rk_simulation_spring_process_joint(owner.borrow(),
      robotIndex,
      joint,
      restPosition,
      stiffness,
      damping),
      "simulation.springProcessJoint");
  }

  /** `maxEffort` is the controller's limit for this command, within the joint's rating; zero applies the rating. */
  /** Model-based bias for simulated position/trajectory servo control. Direct servo commands carry their own bias. */
  public function setServoFeedforward(robotIndex:Int, joint:Int, effort:Float):Void {
    ensureLive();
    check(RobotKitSimKit.rk_simulation_set_servo_feedforward(owner.borrow(), robotIndex, joint, effort),
      "simulation.setServoFeedforward");
  }

  public function driveProcessJoint(robotIndex:Int,
      joint:Int, position:Float, velocity:Float, maxEffort:Float = 0):Void {
    ensureLive();
    check(RobotKitSimKit.rk_simulation_drive_process_joint(owner.borrow(),
      robotIndex, joint, position, velocity, maxEffort),
      "simulation.driveProcessJoint");
  }

  /**
   * Pushes a robot's base for the next tick: a world-frame force (N) and
   * torque (N m) at its centre of mass. Repeat every tick to push for longer.
   */
  public function applyRobotForce(robotIndex:Int, force:Array<Float>, ?torque:Array<Float>):Void {
    ensureLive();
    var moment = torque == null ? [0.0, 0.0, 0.0] : torque;
    if (force == null || force.length != 3
      || moment.length != 3) throw "Simulation.applyRobotForce requires three-component force and torque";
    var wrench = new rk_simulation_wrench();
    wrench.set_struct_size(rk_simulation_wrench.byteSize());
    for (axis in 0...3) {
      wrench.set_force(axis, force[axis]);
      wrench.set_torque(axis, moment[axis]);
    }
    check(RobotKitSimKit.rk_simulation_apply_robot_force(owner.borrow(), robotIndex, wrench),
      "simulation.applyRobotForce");
  }

  /** Reads one robot base pose without mutating physics or the editable model. */
  public function robotPose(robotIndex:Int):{position:Array<Float>, rotation:Array<Float>} {
    ensureLive();
    var pose = new rk_simulation_pose();
    pose.set_struct_size(rk_simulation_pose.byteSize());
    var result = RobotKitSimKit.rk_simulation_get_robot_pose(owner.borrow(), robotIndex, pose);
    check(result.status, "simulation.getRobotPose");
    return {
      position: [for (index in 0...3) pose.get_position(index)],
      rotation: [for (index in 0...4) pose.get_rotation(index)]
    };
  }

  /**
   * Reads one robot base's world-frame twist: linear in metres per second,
   * angular in radians per second. A floating base reports its free motion.
   */
  public function robotBaseVelocity(robotIndex:Int):{linear:Array<Float>, angular:Array<Float>} {
    ensureLive();
    var twist = new rk_simulation_twist();
    twist.set_struct_size(rk_simulation_twist.byteSize());
    var result = RobotKitSimKit.rk_simulation_get_robot_base_velocity(owner.borrow(), robotIndex, twist);
    check(result.status, "simulation.getRobotBaseVelocity");
    return {
      linear: [for (index in 0...3) twist.get_linear(index)],
      angular: [for (index in 0...3) twist.get_angular(index)]
    };
  }

  /**
   * The physics body that carries a robot link, to use as the carrier when a session object is held by
   * that link (`SimSession.holdObject`), for instance a workpiece gripped by a suction cup.
   */
  public function linkBody(robotIndex:Int, linkIndex:Int):nksim_body {
    ensureLive();
    var result = RobotKitSimKit.rk_simulation_get_link_body(owner.borrow(), robotIndex, linkIndex);
    check(result.status, "simulation.linkBody");
    return result.out_body;
  }

  /** Releases the host between ticks so the next explicit step recompiles a changed joint topology. */
  public function stopForTopologyChange():Void {
    ensureLive();
    session.stop();
  }

  /**
   * Threads a dynamic screw into its member's body on a helical joint at their measured poses, turned by one robot
   * revolute joint through a socket (see `rk_simulation_object_screw_desc`). World point and unit advance axis;
   * `lead` in metres per positive turn about it.
   */
  public function createObjectScrewJoint(robotIndex:Int,
      spindleJointIndex:Int,
      member:nksim_body,
      screw:nativekit.sim.SimObject,
      axisPoint:Array<Float>,
      axis:Array<Float>,
      lead:Float,
      lowerLimit:Float,
      upperLimit:Float,
      socketRatio:Float,
      threadStiffness:Float,
      threadDampingRatio:Float,
      advanceArmature:Float):nksim_joint {
    ensureLive();
    if (screw == null || screw.motion != MotionType.Dynamic || axisPoint == null || axisPoint.length != 3
      || axis == null || axis.length != 3) throw "Screw joint needs a dynamic session screw and a world thread axis";
    var desc = new rk_simulation_object_screw_desc();
    desc.set_struct_size(rk_simulation_object_screw_desc.byteSize());
    desc.set_robot_index(robotIndex);
    desc.set_spindle_joint_index(spindleJointIndex);
    desc.set_member_body(member);
    desc.set_screw_body(session.objectBody(screw));
    for (index in 0...3) {
      desc.set_axis_point(index, axisPoint[index]);
      desc.set_axis(index, axis[index]);
    }
    desc.set_lead(lead);
    desc.set_lower_limit(lowerLimit);
    desc.set_upper_limit(upperLimit);
    desc.set_socket_ratio(socketRatio);
    desc.set_thread_stiffness(threadStiffness);
    desc.set_thread_damping_ratio(threadDampingRatio);
    desc.set_advance_armature(advanceArmature);
    var result = RobotKitSimKit.rk_simulation_create_object_screw_joint(owner.borrow(), desc);
    check(result.status, "simulation.createObjectScrewJoint");
    return result.out_joint;
  }

  /**
   * Attaches a dynamic CAD body to a robot link at its current measured pose.
   * The physics host must be stopped between ticks; destroy the returned joint
   * at the next docked release to preserve the body's live pose and mass.
   */
  public function createObjectFixedFollower(robotIndex:Int,
      parentLinkIndex:Int, follower:nativekit.sim.SimObject):nksim_joint {
    ensureLive();
    if (follower == null
      || follower.motion != MotionType.Dynamic) throw "Fixed object follower needs a dynamic session object";
    var result = RobotKitSimKit.rk_simulation_create_object_fixed_follower(owner.borrow(),
      robotIndex,
      parentLinkIndex,
      session.objectBody(follower));
    check(result.status, "simulation.createObjectFixedFollower");
    return result.out_joint;
  }

  /** Physically fastens two session objects at their measured pose while stopped.
   * The session owns the connection and removes it on reset. */
  public function createObjectMeasuredFixedJoint(parent:nativekit.sim.SimObject,
      child:nativekit.sim.SimObject):nativekit.sim.SimFixedJoint {
    ensureLive();
    if (parent == null || child == null
      || child.motion != MotionType.Dynamic) throw "Measured object fastening needs a parent and dynamic child";
    return session.createMeasuredFixedJoint(parent, child);
  }

  /** Removes one runtime-created object joint while the physics host is stopped. */
  public function destroyObjectJoint(joint:nksim_joint):Void {
    ensureLive();
    check(RobotKitSimKit.rk_simulation_destroy_object_joint(owner.borrow(), joint), "simulation.destroyObjectJoint");
  }

  /** Attach a floating articulated robot root to another robot link without snapping.
   * The host must be stopped between ticks; a child runtime can have only one mount.
   */
  public function createRobotFixedFollower(parentRobotIndex:Int,
      parentLinkIndex:Int,
      childRobotIndex:Int,
      childRootLinkIndex:Int):nksim_joint {
    ensureLive();
    var result = RobotKitSimKit.rk_simulation_create_robot_fixed_follower(owner.borrow(),
      parentRobotIndex,
      parentLinkIndex,
      childRobotIndex,
      childRootLinkIndex);
    check(result.status, "simulation.createRobotFixedFollower");
    return result.out_joint;
  }

  /** Attach a floating articulated tool root to a session body, such as its fixed CAD dock, at a stopped tick boundary. */
  public function createRobotBodyFixedFollower(parent:nativekit.sim.SimObject,
      childRobotIndex:Int,
      childRootLinkIndex:Int):nksim_joint {
    ensureLive();
    if (parent == null) throw "Robot body follower needs a session object as its parent";
    var result = RobotKitSimKit.rk_simulation_create_robot_body_fixed_follower(owner.borrow(),
      session.objectBody(parent),
      childRobotIndex,
      childRootLinkIndex);
    check(result.status, "simulation.createRobotBodyFixedFollower");
    return result.out_joint;
  }

  /** Release an articulated robot mount at a stopped tick boundary, preserving the child's live pose. */
  public function destroyRobotJoint(joint:nksim_joint):Void {
    ensureLive();
    check(RobotKitSimKit.rk_simulation_destroy_robot_joint(owner.borrow(), joint), "simulation.destroyRobotJoint");
  }

  /** A physical mount and its two body poses from one snapshot, including its original clock. */
  public function observeRobotMount(childRobotIndex:Int):RobotMountObservation {
    ensureLive();
    var observed = new rk_simulation_robot_mount_observation();
    observed.set_struct_size(rk_simulation_robot_mount_observation.byteSize());
    check(RobotKitSimKit.rk_simulation_observe_robot_mount(owner.borrow(), childRobotIndex, observed).status,
      "simulation.observeRobotMount");
    var parent = observed.get_parent_pose();
    var root = observed.get_root_pose();
    var parentRobotIndex:Null<Int> = observed.get_parent_robot_index() == 0xffffffff
      ? null : cast observed.get_parent_robot_index();
    return {
      mounted: observed.get_mounted() != 0,
      parentRobotIndex: parentRobotIndex,
      rootLinkIndex: cast observed.get_child_root_link_index(),
      joint: observed.get_joint(),
      parentBody: observed.get_parent_body(),
      parentPose: {
        position: [for (i in 0...3) parent.get_position(i)],
        rotation: [for (i in 0...4) parent.get_rotation(i)]
      },
      rootPose: {
        position: [for (i in 0...3) root.get_position(i)],
        rotation: [for (i in 0...4) root.get_rotation(i)]
      },
      simulationTime: observed.get_simulation_time(),
      stepIndex: observed.get_step_index()
    };
  }

  /** The native body carrying an environment object, or zero while free. */
  public function objectCarrier(object:nativekit.sim.SimObject):nksim_body {
    ensureLive();
    return session.objectCarrier(object);
  }

  /** Where a session object is now. */
  public function objectPose(object:nativekit.sim.SimObject):Transform3 {
    ensureLive();
    var frame = session.capture();
    try {
      var pose = frame.objectPose(object);
      frame.dispose();
      return pose;
    } catch (failure:Exception) {
      frame.dispose();
      throw failure;
    }
  }

  /** Carries a session object on a robot link at `relative`, its pose in the link's frame, until released. */
  public function holdObjectOnLink(object:nativekit.sim.SimObject,
      robotIndex:Int,
      linkIndex:Int,
      relative:Transform3):Void {
    ensureLive();
    session.holdObject(object, linkBody(robotIndex, linkIndex), relative);
    check(RobotKitSimKit.rk_simulation_bind_object_to_link(owner.borrow(), object.handle, robotIndex, linkIndex),
      "simulation.bindObjectToLink");
  }

  /** Lets go of a session object some link carries. */
  public function releaseObject(object:nativekit.sim.SimObject):Void {
    ensureLive();
    session.releaseObject(object);
    unbindObjectFromLink(object);
  }

  /** Stops attributing a session object's contact load to its former robot carrier. */
  public function unbindObjectFromLink(object:nativekit.sim.SimObject):Void {
    ensureLive();
    if (object == null) throw "A carried-object binding needs an object";
    check(RobotKitSimKit.rk_simulation_unbind_object(owner.borrow(), object.handle), "simulation.unbindObjectFromLink");
  }

  /** Retains a part in an identified environment object's body frame. */
  public function holdObjectOnObject(object:nativekit.sim.SimObject,
      carrier:nativekit.sim.SimObject,
      relative:Transform3):Void {
    ensureLive();
    session.holdObjectOnObject(object, carrier, relative);
  }

  /** The physics body belonging to an identified environment object. */
  public function objectBody(object:nativekit.sim.SimObject):nksim_body {
    ensureLive();
    return session.objectBody(object);
  }

  /** Reads an articulated link pose without mutating the simulation. */
  public function linkPose(robotIndex:Int, linkIndex:Int):{position:Array<Float>, rotation:Array<Float>} {
    ensureLive();
    var pose = new rk_simulation_pose();
    pose.set_struct_size(rk_simulation_pose.byteSize());
    var result = RobotKitSimKit.rk_simulation_get_link_pose(owner.borrow(), robotIndex, linkIndex, pose);
    check(result.status, "simulation.getLinkPose");
    return poseValue(pose);
  }

  /** Excludes one robot link from one free scene object for this session's physics. */
  public function excludeContactPair(robotIndex:Int, linkIndex:Int, object:nativekit.sim.SimObject):Void {
    ensureLive();
    if (object == null) throw "A contact exclusion needs a free object";
    var result = RobotKitSimKit.rk_simulation_get_link_body(owner.borrow(), robotIndex, linkIndex);
    check(result.status, "simulation.getLinkBodyForContactExclusion");
    session.excludeObjectContactPair(result.out_body, object);
  }

  /** Copies every presentation body pose under one native simulation lock. */
  public function capturePresentation():SimulationPresentationSnapshot {
    ensureLive();
    var result = RobotKitSimKit.rk_simulation_capture_presentation(owner.borrow());
    check(result.status, "simulation.capturePresentation");
    try {
      return new SimulationPresentationSnapshot(result.out_presentation);
    } catch (error:Exception) {
      result.out_presentation.close();
      throw error;
    }
  }

  static function poseValue(pose:rk_simulation_pose):{position:Array<Float>, rotation:Array<Float>} return {
    position: [for (index in 0...3) pose.get_position(index)],
    rotation: [for (index in 0...4) pose.get_rotation(index)]
  };

  static function requireRobotDescription(value:Null<rk_simulation_robot_desc>):rk_simulation_robot_desc {
    if (value == null) throw "Simulation robot description was not allocated";
    return value;
  }

  public function stepIndex():Int64 {
    var value = readClock();
    return value.get_step_index();
  }

  public function simulationTime():Float {
    var value = readClock();
    return value.get_simulation_time();
  }

  public function dispose():Void {
    if (disposed) return;
    session.removeStepObserver(sessionObserverId);
    session.removeResetObserver(sessionResetObserverId);
    stepObservers.truncate(0);
    switchObservers.clear();
    powerUpOffsets.clear();
    powerUpSideDrives.clear();
    for (runtime in robots) runtime.dispose();
    robots.truncate(0);
    robotBlueprints.truncate(0);
    owner.close();
    disposed = true;
  }

  /**
   * RobotKit's status for the robot fault that failed the latest tick, such
   * as RK_ERROR_LIMIT, or RK_OK. The session that stepped reports only that a
   * participant failed.
   */
  public function rejection():Int {
    ensureLive();
    var value = RobotKitSimKit.rk_simulation_get_rejection(owner.borrow());
    check(value.status, "simulation.rejection");
    return value.out_result;
  }

  function readClock():rk_simulation_clock {
    ensureLive();
    var value = new rk_simulation_clock();
    value.set_struct_size(rk_simulation_clock.byteSize());
    var result = RobotKitSimKit.rk_simulation_get_clock(owner.borrow(), value);
    check(result.status, "simulation.getClock");
    return value;
  }

  function ensureLive():Void {
    if (disposed) throw "RobotKit simulation has been disposed";
  }

  function makePose(position:Array<Float>, ?rotation:Array<Float>):rk_simulation_pose {
    var pose = new rk_simulation_pose();
    pose.set_struct_size(rk_simulation_pose.byteSize());
    for (index in 0...3) pose.set_position(index, position[index]);
    var chosen = rotation == null ? [0.0, 0.0, 0.0, 1.0] : rotation;
    if (chosen.length != 4) throw "Simulation pose rotation requires four components";
    for (index in 0...4) pose.set_rotation(index, chosen[index]);
    return pose;
  }

  static function check(status:Int, operation:String):Void {
    if (status != RobotKitRuntimeConstants.RK_OK) throw '$operation failed with RobotKit status $status';
  }
}

/** Omni-wheel plant state; see Simulation.omniDriveState. */
typedef SimulationOmniDriveState = {enabled:Bool, x:Float, y:Float, yaw:Float, height:Float, wheelRates:Array<Float>};

/** Differential-drive plant state; see Simulation.differentialDriveState. */
typedef SimulationDifferentialDriveState = {
  enabled:Bool,
  x:Float,
  y:Float,
  yaw:Float,
  height:Float,
  leftWheelRate:Float,
  rightWheelRate:Float
};

/**
 * Solver choices for a session's world (SimWorldOptions.integrator and
 * frictionCone, as SimulationSpace and SimulationHarness take them), matching
 * SimKit's integrator and friction-cone values.
 */
class SimulationSolver {
  public static inline final DEFAULT = 0;
  public static inline final EULER = 1;
  public static inline final IMPLICIT_FAST = 2;
  public static inline final RK4 = 3;
  public static inline final PYRAMIDAL_CONE = 1;
  public static inline final ELLIPTIC_CONE = 2;
}
