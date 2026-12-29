package materia.robot.simulation;

import NativeKitSim;
import RobotKitRuntime;
import RobotKitSimKit;
import materia.collision.CollisionGeometry;
import materia.robot.core.HexDigits;
import materia.robot.model.CollisionShape;
import materia.robot.runtime.RobotRuntimeBlueprint;
import materia.robot.runtime.VirtualDeviceOptions;
import std.Int64;
import std.thread.Mutex;

/** Optional device, collision, closure, tool, and hold settings when adding a robot to a simulation. */
typedef AddRobotOptions = {
  ?virtualDevice:VirtualDeviceOptions,
  ?linkCollisionBoxes:Array<Null<Array<Float>>>,
  ?closures:Array<SimulationClosure>,
  ?tool:Array<CollisionShape>,
  ?toolLink:Int,
  ?toolMargin:Float,
  ?toolGap:Float,
  ?holdAtRest:Bool,
  ?linkExcludes:Array<Int>,
  ?restContactGroup:Int64
}

/**
 * Builds native `rk_simulation_robot_desc` descriptors, overflow convex hulls,
 * and coupling stiffness laws for `Simulation.addRobotWithPose`.
 */
class SimulationRobotDescBuilder {
  /**
   * `rk_simulation_robot_desc` is >1 MB because of inline link-shape/hull/exclude
   * tables, and `rk_simulation_add_robot_with_hulls` only reads it synchronously.
   * Reuse one zero-initialized scratch struct under its mutex, resetting every
   * count/header field and clearing any array slots dirtied by the prior call.
   */
  @:processWide("shared native scratch description, used only under its mutex")
  static final shared = SharedDescription();

  static function resetScratch(desc:rk_simulation_robot_desc):Void {
    desc.set_struct_size(rk_simulation_robot_desc.byteSize());
    desc.set_flags(0);
    desc.set_initial_pose(shared.zeroPose);
    desc.set_rest_contact_group(Int64.ofInt(0));
    desc.set_virtual_device_enabled(0);
    desc.set_virtual_device_profile(0);
    desc.set_virtual_device_actuator_count(0);
    desc.set_virtual_device_input_count(0);
    desc.set_virtual_device_feedback_count(0);
    desc.set_virtual_peripheral_kind(0);
    desc.set_virtual_peripheral_parameter_count(0);
    desc.set_virtual_external_sensor_mask(0);
    desc.set_closure_count(0);
    desc.set_tool_link_index(0);
    desc.set_tool_margin(0.0);
    desc.set_tool_shape_count(0);
    desc.set_link_shape_count(0);
    desc.set_contact_pair_count(0);
    desc.set_link_hull_count(0);
    desc.set_cylinder_drive_count(0);
    desc.set_velocity_drive_count(0);
    desc.set_brake_count(0);
    desc.set_link_exclude_count(0);
    if (shared.prevVirtualDevice) {
      for (i in 0...16) desc.set_virtual_device_controller(i, 0);
      for (i in 0...64) {
        desc.set_virtual_device_steps_per_unit(i, 0.0);
        desc.set_virtual_device_actuator_hold_stiffness(i, 0.0);
        desc.set_virtual_device_actuator_hold_damping(i, 0.0);
      }
      shared.prevVirtualDevice = false;
    }
    if (shared.prevCollisionBoxLinks > 0) {
      for (i in 0...(shared.prevCollisionBoxLinks * 3)) desc.set_collision_half_extents(i, 0.0);
      shared.prevCollisionBoxLinks = 0;
    }
  }

  /**
   * Holds the scratch mutex around `fn`, which receives the reset description. `build` fills that same
   * description, so call it only from inside `fn`, and do not let it outlive the call.
   */
  internal static function withScratch<T>(fn:rk_simulation_robot_desc->T):T {
    shared.mutex.acquire();
    defer shared.mutex.release();
    resetScratch(shared.desc);
    return fn(shared.desc);
  }

  internal static function build(blueprint:RobotRuntimeBlueprint,
      initialPose:Null<rk_simulation_pose>,
      ?options:AddRobotOptions,
      interpolatePosition:Bool = false):{
        desc:Null<rk_simulation_robot_desc>,
        extraHulls:Array<rk_simulation_link_hull>
      } {
    final virtualDevice = options?.virtualDevice;
    final linkCollisionBoxes = options?.linkCollisionBoxes;
    final closures = options?.closures;
    final tool = options?.tool;
    final toolLink = options?.toolLink;
    final toolMargin = options?.toolMargin;
    final toolGap = options?.toolGap;
    final holdAtRest = options?.holdAtRest ?? false;
    final linkExcludes = options?.linkExcludes;
    final restContactGroup = options?.restContactGroup;
    var robotDesc:Null<rk_simulation_robot_desc> = null;
    if (initialPose != null
      || virtualDevice != null || blueprint.cylinderDrives.length > 0 || blueprint.velocityDrives.length > 0
      || blueprint.brakePhysics.length > 0 || restContactGroup != null || linkExcludes != null || interpolatePosition) {
      robotDesc = ensureDescription(null);
      if (interpolatePosition)
        robotDesc.set_flags(robotDesc.get_flags() | RobotKitSimKitConstants.RK_SIMULATION_ROBOT_INTERPOLATE_POSITION);
      if (restContactGroup != null) robotDesc.set_rest_contact_group(restContactGroup);
      robotDesc.set_initial_pose(initialPose ?? makePose([0.0, 0.0, 0.0], [0.0, 0.0, 0.0, 1.0]));
      if (virtualDevice != null) {
        shared.prevVirtualDevice = true;
        fillVirtualDevice(robotDesc, blueprint, virtualDevice);
      }
    }
    if (blueprint.cylinderDrives.length > 0) fillCylinderDrives(requireRobotDescription(robotDesc), blueprint);
    if (blueprint.velocityDrives.length > 0) fillVelocityDrives(requireRobotDescription(robotDesc), blueprint);
    if (blueprint.brakePhysics.length
      != blueprint.brakes.length) {
      throw "Every brake interlock requires one physical brake";
    }
    if (blueprint.brakePhysics.length > 0) fillBrakes(requireRobotDescription(robotDesc), blueprint);
    if (linkCollisionBoxes != null) {
      robotDesc = ensureDescription(robotDesc);
      shared.prevCollisionBoxLinks = linkCollisionBoxes.length;
      fillCollisionBoxes(robotDesc, blueprint, linkCollisionBoxes);
    }
    if (closures != null && closures.length > 0) {
      robotDesc = ensureDescription(robotDesc);
      fillClosures(robotDesc, blueprint, closures);
    }
    if (tool != null && tool.length > 0) {
      robotDesc = ensureDescription(robotDesc);
      fillTool(robotDesc, blueprint, tool, toolLink, toolMargin, toolGap);
    }
    final extraHulls:Array<rk_simulation_link_hull> = [];
    if (blueprint.linkCollisionShapes.length > 0) {
      robotDesc = ensureDescription(robotDesc);
      fillLinkShapes(robotDesc, blueprint, extraHulls);
    }
    // Joints hold the designed pose until commanded, like servos enabled at power-on.
    if (holdAtRest) {
      robotDesc = ensureDescription(robotDesc);
      final desc = requireRobotDescription(robotDesc);
      desc.set_flags(desc.get_flags() | RobotKitSimKitConstants.RK_SIMULATION_ROBOT_HOLD_AT_REST);
    }
    // The links exclude exactly these pairs (link indices, two per pair) from each other: a collision
    // description's allowed pairs (materia-collision COLLISION.md CL3b).
    if (linkExcludes != null) {
      robotDesc = ensureDescription(robotDesc);
      fillLinkExcludes(requireRobotDescription(robotDesc), blueprint, linkExcludes);
    }
    return {desc: robotDesc, extraHulls: extraHulls};
  }

  static function ensureDescription(existing:Null<rk_simulation_robot_desc>):rk_simulation_robot_desc {
    if (existing != null) return existing;
    return shared.desc;
  }

  static function requireRobotDescription(value:Null<rk_simulation_robot_desc>):rk_simulation_robot_desc {
    if (value == null) throw "Simulation robot description was not allocated";
    return value;
  }

  static function fillVirtualDevice(robotDesc:rk_simulation_robot_desc,
      blueprint:RobotRuntimeBlueprint,
      virtualDevice:VirtualDeviceOptions):Void {
    if (blueprint.jointCount > 64 || virtualDevice.actuators.length > 64
      || !HexDigits.matches(virtualDevice.controller, 32)
      || (virtualDevice.stepsPerUnit.length != 0 && virtualDevice.stepsPerUnit.length
      != blueprint.jointCount)) {
      throw "Simulation virtual device configuration is invalid";
    }
    if (virtualDevice.peripheralParameters.length > 64) throw "Too many virtual peripheral parameters";
    var externalMask = 0;
    for (slot in virtualDevice.externalSensorSlots) {
      if (slot < 0 || slot >= 8) throw "Virtual external sensor slot is out of range";
      externalMask |= 1 << slot;
    }
    robotDesc.set_virtual_external_sensor_mask(externalMask);
    robotDesc.set_virtual_peripheral_kind(virtualDevice.peripheralKind);
    robotDesc.set_virtual_peripheral_parameter_count(virtualDevice.peripheralParameters.length);
    for (i in 0...virtualDevice.peripheralParameters.length) {
      robotDesc.set_virtual_peripheral_parameters(i,
        virtualDevice.peripheralParameters[i]);
    }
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
    for (i in 0...blueprint.jointCount) {
      robotDesc.set_virtual_device_steps_per_unit(i,
        virtualDevice.stepsPerUnit.length == 0 ? 1000.0 : virtualDevice.stepsPerUnit[i]);
    }
    final controllerBytes = virtualDevice.controller.utf8Bytes();
    for (i in 0...16) {
      final pair = virtualDevice.controller.slice(controllerBytes.textIndex(i * 2),
        controllerBytes.textIndex(i * 2 + 2));
      final byteValue = (switch Int.parse(pair.trim(), 16) {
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
      != 1)) {
      throw "Physical virtual switches require the full device profile and at most 64 inputs";
    }
    robotDesc.set_virtual_device_input_count(virtualDevice.inputs.length);
    final inputIds = Map<String, Bool>();
    for (i in 0...virtualDevice.inputs.length) {
      final input = virtualDevice.inputs[i];
      final switchIdBytes = input.switchId.utf8Bytes();
      if (input.actuator < 0 || input.actuator >= virtualDevice.actuators.length
        || switchIdBytes.length == 0 || switchIdBytes.length > 63
        || inputIds.exists(input.switchId)) {
        throw "Virtual input requires a unique switch ID and a wired actuator";
      }
      inputIds.set(input.switchId, true);
      robotDesc.set_virtual_device_input_actuator(i, input.actuator);
      robotDesc.set_virtual_device_input_active_high(i, input.activeHigh ? 1 : 0);
      robotDesc.set_virtual_device_input_active_above(i, input.activeAbove ? 1 : 0);
      robotDesc.set_virtual_device_input_threshold_steps(i, input.thresholdSteps);
      for (byte in 0...switchIdBytes.length) {
        robotDesc.set_virtual_device_input_switch_ids(i * 64 + byte,
          switchIdBytes.get(byte));
      }
      if (switchIdBytes.length < 64) robotDesc.set_virtual_device_input_switch_ids(i * 64 + switchIdBytes.length, 0);
    }
    robotDesc.set_virtual_device_actuator_count(virtualDevice.actuators.length);
    robotDesc.set_virtual_device_feedback_count(virtualDevice.actuators.length);
    for (i in 0...virtualDevice.actuators.length) {
      final actuator = virtualDevice.actuators[i];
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
      final actuatorIdBytes = actuator.id.utf8Bytes();
      for (byte in 0...actuatorIdBytes.length) {
        robotDesc.set_virtual_device_actuator_ids(i * 64 + byte,
          actuatorIdBytes.get(byte));
      }
      if (actuatorIdBytes.length < 64) robotDesc.set_virtual_device_actuator_ids(i * 64 + actuatorIdBytes.length, 0);
    }
  }

  static function fillCylinderDrives(desc:rk_simulation_robot_desc, blueprint:RobotRuntimeBlueprint):Void {
    desc.set_cylinder_drive_count(blueprint.cylinderDrives.length);
    for (index in 0...blueprint.cylinderDrives.length) {
      final drive = blueprint.cylinderDrives[index];
      var channelA = -1;
      var channelB = -1;
      for (channelIndex in 0...blueprint.channels.length) {
        final channel = blueprint.channels[channelIndex];
        final isDigital = switch channel.safeValue {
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
        && channelB < 0)) {
        throw 'Cylinder drive on joint ${drive.joint} references an undeclared digital coil';
      }
      final native = new rk_simulation_cylinder_drive();
      native.set_joint(drive.joint);
      native.set_channel_a(channelA);
      native.set_channel_b(drive.channelB == null ? -1 : channelB);
      native.set_normally_to_a(drive.normallyToA ? 1 : 0);
      final control = switch drive.control {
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

  static function fillVelocityDrives(desc:rk_simulation_robot_desc, blueprint:RobotRuntimeBlueprint):Void {
    desc.set_velocity_drive_count(blueprint.velocityDrives.length);
    for (index in 0...blueprint.velocityDrives.length) {
      final drive = blueprint.velocityDrives[index];
      var speedChannel = -1;
      var directionChannel = -1;
      for (channelIndex in 0...blueprint.channels.length) {
        final channel = blueprint.channels[channelIndex];
        final isAnalog = switch channel.safeValue {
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
        || directionChannel < 0) {
        throw 'Velocity drive on joint ${drive.joint} references undeclared analog channels';
      }
      final native = new rk_simulation_velocity_drive();
      native.set_joint(drive.joint);
      native.set_speed_channel(speedChannel);
      native.set_direction_channel(directionChannel);
      native.set_radians_per_speed_unit(drive.radiansPerSpeedUnit);
      native.set_max_effort(drive.maxEffort);
      native.set_max_rate(drive.maxRate);
      desc.set_velocity_drives(index, native);
    }
  }

  static function fillBrakes(desc:rk_simulation_robot_desc, blueprint:RobotRuntimeBlueprint):Void {
    desc.set_brake_count(blueprint.brakePhysics.length);
    for (index in 0...blueprint.brakePhysics.length) {
      final brake = blueprint.brakePhysics[index];
      var matched = false;
      for (control in blueprint.brakes) {
        if (control.joint == brake.joint) matched = true;
      }
      if (!matched) throw "Physical brake has no controller interlock";
      for (earlier in 0...index) {
        if (blueprint.brakePhysics[earlier].joint
          == brake.joint) {
          throw "Duplicate physical brake joint";
        }
      }
      final native = new rk_simulation_brake();
      native.set_joint(brake.joint);
      native.set_holding_effort(brake.holdingEffort);
      native.set_release_delay(brake.releaseDelay);
      native.set_application_delay(brake.applicationDelay);
      desc.set_brakes(index, native);
    }
  }

  static function fillCollisionBoxes(robotDesc:rk_simulation_robot_desc,
      blueprint:RobotRuntimeBlueprint,
      linkCollisionBoxes:Array<Null<Array<Float>>>):Void {
    if (linkCollisionBoxes.length
      != blueprint.linkCount) {
      throw "Simulation link collision boxes must match the link count";
    }
    for (link in 0...linkCollisionBoxes.length) {
      final bounds = linkCollisionBoxes[link];
      if (bounds == null) continue;
      if (bounds.length != 3) throw "Simulation link collision box needs three extents";
      for (axis in 0...3) {
        if (!Math.isFinite(bounds[axis])
          || bounds[axis] <= 0.0) {
          throw "Simulation link collision extents must be finite and positive";
        }
        robotDesc.set_collision_half_extents(link * 3 + axis, bounds[axis]);
      }
    }
  }

  static function fillClosures(robotDesc:rk_simulation_robot_desc,
      blueprint:RobotRuntimeBlueprint,
      closures:Array<SimulationClosure>):Void {
    if (closures.length > 64) throw "Simulation supports at most 64 assembly closures";
    robotDesc.set_closure_count(closures.length);
    for (index in 0...closures.length) {
      final source = closures[index];
      if (source.parentLink < 0 || source.childLink < 0 || source.parentLink >= blueprint.linkCount
        || source.childLink >= blueprint.linkCount || source.anchorParent.length != 3
        || source.axisParent.length != 3) {
        throw "Simulation closure has invalid links or geometry";
      }
      final native = new rk_simulation_closure_desc();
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

  static function nativeShape(shape:CollisionShape, link:Int):rk_simulation_link_shape {
    final invalid = shape.validate();
    if (invalid != null) throw invalid;
    final native = new rk_simulation_link_shape();
    native.set_link(link);
    final size:Array<Float> = switch shape.geometry {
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
          || points.length > 192 || points.length % 3 != 0) {
          throw "Simulation convex shape needs 4..64 vertices";
        }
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
    final surface = shape.surface;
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

  static function fillTool(robotDesc:rk_simulation_robot_desc,
      blueprint:RobotRuntimeBlueprint,
      tool:Array<CollisionShape>,
      toolLink:Null<Int>,
      toolMargin:Null<Float>,
      toolGap:Null<Float>):Void {
    if (tool.length > 16) throw "Simulation tool supports at most 16 shapes";
    final link = toolLink ?? blueprint.linkCount - 1;
    if (link < 0 || link >= blueprint.linkCount) throw "Simulation tool link is outside the robot";
    final margin = toolMargin ?? 0.0;
    if (!Math.isFinite(margin) || margin < 0) throw "Simulation tool margin is invalid";
    robotDesc.set_tool_link_index(link);
    robotDesc.set_tool_shape_count(tool.length);
    robotDesc.set_tool_margin(margin);
    for (index in 0...tool.length) {
      final shape = tool[index];
      if (shape == null) throw "Simulation tool shapes cannot contain null";
      final invalid = shape.validate();
      if (invalid != null) throw invalid;
      // Preserve the existing tool box's convex contact representation.
      final transported = switch shape.geometry {
        case Box(x, y, z):
          final points = [for (i in 0...8) for (a in 0...3)(if ((i & (1
            << a)) == 0) -1 else 1) * (if (a == 0) x else if (a == 1) y else z)];
          final convex = CollisionShape(Convex(points), shape.position, shape.rotation) {
            surface = shape.surface,
            contact = shape.contact
          };
          convex;
        case _:
          shape;
      };
      final gap = toolGap ?? shape.inflation;
      if (!Math.isFinite(gap) || gap < 0) throw "Simulation tool gap is invalid";
      robotDesc.set_tool_shape_gap(index, gap);
      robotDesc.set_tool_shapes(index, nativeShape(transported, link));
    }
  }

  static function fillLinkShapes(robotDesc:rk_simulation_robot_desc,
      blueprint:RobotRuntimeBlueprint,
      extraHulls:Array<rk_simulation_link_hull>):Void {
    final shapes = blueprint.linkCollisionShapes;
    final packed = SimulationCollisionPacking.packWithOverflow(shapes,
      blueprint.contactPairs,
      RobotKitSimKitConstants.RK_MAX_LINK_SHAPES);
    robotDesc.set_link_shape_count(packed.shapes.length);
    for (index in 0...packed.shapes.length) {
      final source = shapes[packed.shapes[index]];
      final invalid = source.shape.validate();
      if (invalid != null) throw invalid;
      robotDesc.set_link_shapes(index, nativeShape(source.shape, source.link));
    }
    final inlineHullCount = Math.min(packed.hulls.length, RobotKitSimKitConstants.RK_MAX_LINK_HULLS).toInt();
    robotDesc.set_link_hull_count(inlineHullCount);
    for (index in 0...packed.hulls.length) {
      final source = shapes[packed.hulls[index]];
      final shape = source.shape;
      final invalid = shape.validate();
      if (invalid != null) throw invalid;
      final hull = new rk_simulation_link_hull();
      final vertices = shape.convexVertices();
      hull.set_link(source.link);
      hull.set_vertex_count((vertices.length / 3).toInt());
      for (coordinate in 0...vertices.length) hull.set_vertices(coordinate, vertices[coordinate]);
      final surface = shape.surface;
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
    final pairs = blueprint.contactPairs;
    if (pairs.length > RobotKitSimKitConstants.RK_MAX_CONTACT_PAIRS)
      throw 'Simulation supports at most ${RobotKitSimKitConstants.RK_MAX_CONTACT_PAIRS} contact pairs';
    robotDesc.set_contact_pair_count(pairs.length);
    for (index in 0...pairs.length) {
      final pair = pairs[index];
      final native = new rk_simulation_contact_pair();
      native.set_shape_a(packed.shapeMap[pair.shapeA]);
      native.set_shape_b(packed.shapeMap[pair.shapeB]);
      for (axis in 0...3) native.set_friction(axis, pair.surface.friction[axis]);
      native.set_friction_dimensions(pair.surface.frictionDimensions);
      native.set_contact_time_constant(pair.surface.contactTimeConstant);
      native.set_contact_damping_ratio(pair.surface.contactDampingRatio);
      robotDesc.set_contact_pairs(index, native);
    }
  }

  static function fillLinkExcludes(desc:rk_simulation_robot_desc,
      blueprint:RobotRuntimeBlueprint,
      linkExcludes:Array<Int>):Void {
    if (linkExcludes.length % 2 != 0 || linkExcludes.length > 2 * RobotKitSimKitConstants.RK_MAX_LINK_EXCLUDES)
      throw 'Simulation link excludes are pairs, at most ${RobotKitSimKitConstants.RK_MAX_LINK_EXCLUDES}';
    for (link in linkExcludes) {
      if (link < 0
        || link >= blueprint.linkCount) {
        throw "Simulation link exclude names an unknown link";
      }
    }
    desc.set_link_exclude_count((linkExcludes.length / 2).toInt());
    for (index in 0...linkExcludes.length) desc.set_link_excludes(index, linkExcludes[index]);
    desc.set_flags(desc.get_flags() | RobotKitSimKitConstants.RK_SIMULATION_ROBOT_EXPLICIT_EXCLUDES);
  }

  internal static function validateCouplingLaws(blueprint:RobotRuntimeBlueprint):Void {
    // Validate descriptor capacity before adding a robot, so a malformed law leaves no partial robot.
    for (coupling in blueprint.couplings) {
      if (coupling.stiffnessLaw != null) {
        if (coupling.stiffnessLaw.length > NativeKitSimConstants.NKSIM_MAX_COMPLIANCE_SPRINGS)
          throw "Simulation compliance has too many parallel springs";
        for (spring in coupling.stiffnessLaw) {
          if (spring.coordinates.length
            > NativeKitSimConstants.NKSIM_MAX_COMPLIANCE_COORDINATES) {
            throw "Simulation compliance has too many coordinates per spring";
          }
        }
      }
    }
  }

  internal static function hasCouplingLaws(blueprint:RobotRuntimeBlueprint):Bool {
    for (coupling in blueprint.couplings) {
      if (coupling.stiffnessLaw != null) return true;
    }
    return false;
  }

  internal static function applyCouplingLaws(owner:Ownedrk_simulation,
      robotIndex:Int,
      blueprint:RobotRuntimeBlueprint):Void {
    for (coupling in blueprint.couplings) {
      if (coupling.stiffnessLaw != null) {
        final springs = coupling.stiffnessLaw;
        final law = new rk_simulation_coupling_law_desc();
        law.set_struct_size(rk_simulation_coupling_law_desc.byteSize());
        law.set_leader(coupling.leader);
        law.set_follower(coupling.follower);
        law.set_spring_count(springs.length);
        for (index in 0...springs.length) {
          final spring = springs[index];
          law.set_compliance(index, spring.compliance);
          law.set_coordinate_count(index, spring.coordinates.length);
          for (c in 0...spring.coordinates.length) {
            law.set_coordinate_joint(index * NativeKitSimConstants.NKSIM_MAX_COMPLIANCE_COORDINATES + c,
              spring.coordinates[c].joint);
            law.set_gradient(index * NativeKitSimConstants.NKSIM_MAX_COMPLIANCE_COORDINATES + c,
              spring.coordinates[c].coefficient);
          }
        }
        Simulation.check(RobotKitSimKit.rk_simulation_set_coupling_law(owner.borrow(), robotIndex, law),
          "simulation.setCouplingLaw");
      }
    }
  }

  internal static function makePose(position:Array<Float>, ?rotation:Array<Float>):rk_simulation_pose {
    final pose = new rk_simulation_pose();
    pose.set_struct_size(rk_simulation_pose.byteSize());
    for (index in 0...3) pose.set_position(index, position[index]);
    final chosen = rotation ?? [0.0, 0.0, 0.0, 1.0];
    if (chosen.length != 4) throw "Simulation pose rotation requires four components";
    for (index in 0...4) pose.set_rotation(index, chosen[index]);
    return pose;
  }

  internal static function poseValue(pose:rk_simulation_pose):{position:Array<Float>, rotation:Array<Float>} return {
    position: [for (index in 0...3) pose.get_position(index)],
    rotation: [for (index in 0...4) pose.get_rotation(index)]
  };
}

/** The one scratch description, what the last call left in it, and the mutex that guards both. */
private class SharedDescription {
  public final mutex = Mutex();
  public final desc = new rk_simulation_robot_desc();
  /** A zeroed pose: with `struct_size == 0` native code keeps default placement when no pose is supplied. */
  public final zeroPose = new rk_simulation_pose();
  public var prevVirtualDevice = false;
  public var prevCollisionBoxLinks = 0;

  public function new() zeroPose.set_struct_size(0);
}
