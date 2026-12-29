package materia.project;

import materia.assembly.AssemblyDefinition;
import materia.assembly.AssemblyDefinitionFlattener;
import materia.project.SceneArtifactSuction.SuctionModels;
import materia.project.artifact.SceneArtifactToolTypes;
import materia.project.artifact.SceneArtifactTypes;
import materia.spatial.LengthUnit;

/** Validation routines for `SceneArtifact` robot tools, sensors, and mobile bases. */
class SceneArtifactRobotValidator {
  static function pneumaticDoubleSolenoid(cylinder:Null<materia.assembly.AssemblyDefinition.AssemblyCylinderDrive>):Bool {
    if (cylinder == null || cylinder.channelB == null) return false;
    return switch cylinder.control {
      case Pneumatic(_, _, _): true;
      case Hydraulic(_, _, _, _): false;
    };
  }

  internal static function validateRobotTools(tools:Array<SceneArtifactRobotTool>, data:SceneArtifactData):Void {
    function fail(detail:String):Void throw 'Scene artifact robot tool $detail';
    final definition = data.assemblyDefinition;
    if (definition == null) {
      fail("needs the robot's assembly definition");
      return;
    }
    final flat = AssemblyDefinitionFlattener.flattenView(definition);
    final channels = Map<String, Bool>();
    final torches = Map<String, Int>();
    final drivers = Map<String, Int>();
    function count(counts:Map<String, Int>, owner:String):Int {
      final next = (counts.exists(owner) ? counts.get(owner) : 0) + 1;
      counts.set(owner, next);
      return next;
    }
    for (tool in tools) {
      if (tool == null || (tool.kind != "suction" && tool.kind != "gripper" && tool.kind != "torch"
        && tool.kind != "screwdriver")) {
        fail('kind "${tool?.kind}" is unknown');
      }
      final contact = tool.contact;
      final occurrence = contact == null
        ? [] : [for (item in flat.occurrences) if (item.id == contact.occurrence) item];
      if (occurrence.length != 1) fail("touches with no occurrence of the assembly");
      var found = false;
      for (component in flat.definitions) {
        if (component.id
          == occurrence[0].definition) {
          for (connector in component.connectors) {
            if (connector.name
              == contact.connector) {
              found = true;
            }
          }
        }
      }
      if (!found) fail('has no contact connector "${contact.connector}" on "${contact.occurrence}"');
      if (tool.members == null || tool.members.length == 0 || !tool.members.contains(contact.occurrence)) {
        fail("needs its exact CAD tool members, including the contact occurrence");
      }
      final memberIds = Map<String, Bool>();
      for (member in tool.members) {
        if (memberIds.exists(member) || [for (item in flat.occurrences) if (item.id
          == member) item].length != 1) {
          fail('has an invalid or repeated CAD tool member "$member"');
        }
        memberIds.set(member, true);
      }
      if (tool.channel == null
        || tool.channel == "" || channels.exists(tool.channel)) {
        fail("needs a channel of its own");
      }
      channels.set(tool.channel, true);
      // The tool belongs to the robot controller whose arm carries it: a joint that controller drives lies on
      // the tool's path to the assembly root.
      if (data.controllers == null) {
        if (tool.controller
          != null) {
          fail('"${contact.occurrence}" names controller "${tool.controller}" in a scene without controllers');
        }
      } else {
        final owners = [for (candidate in data.controllers) if (candidate.id == tool.controller) candidate];
        if (owners.length != 1
          || owners[0].kind != Robot) {
          fail('"${contact.occurrence}" names no robot controller "${tool.controller}"');
        }
        if (SceneArtifactValidator.toolController(data, tool) != tool.controller)
          fail('"${contact.occurrence}" is not carried by an arm of controller "${tool.controller}"');
      }
      if (tool.sensor != null && tool.sensor == "") fail("has an empty sensor name");
      if (tool.kind != "screwdriver" && tool.screwdriver != null) fail("has screwdriver data on another tool kind");
      if (tool.kind == "screwdriver") {
        function driverProblem(detail:String):Void fail('"${contact.occurrence}" $detail');
        if (count(drivers,
          tool.controller ?? "") > 1 || tool.torch != null || tool.gripper != null
          || tool.sensor == null) {
          driverProblem("needs one screwdriver, a sensor and no other process description");
        }
        final driver = tool.screwdriver;
        if (driver == null) {
          driverProblem("has no screwdriver description");
          return;
        }
        if (driver.bitMember == null || !memberIds.exists(driver.bitMember))
          driverProblem('needs its exact screwdriver bit member, "${driver.bitMember}"');
        final bitMounts = [for (joint in flat.joints) if (joint.type == "fixed"
          && ((joint.parent == contact.occurrence && joint.child == driver.bitMember)
          || (joint.child == contact.occurrence && joint.parent == driver.bitMember))) joint];
        if (bitMounts.length
          != 1) {
          driverProblem('needs its bit member "${driver.bitMember}" fixed directly to the spindle');
        }
        if (driver.bit == null || (switch driver.bit.kind {
          case "hex-socket" | "hexalobular" | "cross" | "hex-head" | "slot": false;
          default: true;
        }) || driver.bit.size == null || driver.bit.size == "") {
          driverProblem("has an invalid bit drive");
        }
        if (driver.bit.kind != "hexalobular") {
          final size = Float.parse(driver.bit.size.trim()).unwrapOr(Float.NaN);
          if (!SceneArtifactValidator.finite(size) || '$size' != driver.bit.size
            || (driver.bit.kind == "cross" ? size < 0
            || size != Math.floor(size) : size <= 0)) {
            driverProblem("has an invalid numeric bit size");
          }
        }
        for (value in [driver.maxTorque, driver.maxSpeed, driver.strokeMm, driver.springRate]) {
          if (!SceneArtifactValidator.finite(value)
            || value <= 0) {
            driverProblem("needs finite positive capacity, stroke and spring rate");
          }
        }
        for (name in [driver.directionChannel, driver.programChannel, driver.vacuumChannel]) {
          if (name == null
            || name == "" || channels.exists(name)) {
            driverProblem("needs distinct driver channels");
          }
          channels.set(name, true);
        }
        final feed = [for (joint in flat.joints) if (joint.id == driver.feedJoint && joint.type == "prismatic") joint];
        final spindle = [for (joint in flat.joints) if (joint.id == driver.spindleJoint
          && joint.type == "continuous") joint];
        if (feed.length != 1 || spindle.length != 1 || spindle[0].child != contact.occurrence || spindle[0].parent
          != feed[0].child) {
          driverProblem("needs its real feed and spindle joints on the contact chain");
        }
        final limits = feed[0].limits;
        final millimetresPerUnit = LengthUnit.metresPerUnit(flat.lengthUnit ?? "mm") * 1000;
        if (limits == null || limits.lower == null || limits.upper == null
          || Math.abs((limits.upper - limits.lower) * millimetresPerUnit - driver.strokeMm)
          > 1e-6) {
          driverProblem("feed limits disagree with its stated stroke");
        }
        final rotation = spindle[0].limits;
        if (rotation == null || rotation.velocity == null || rotation.effort == null
          || Math.abs(rotation.velocity - driver.maxSpeed) > 1e-6 || Math.abs(rotation.effort
          - driver.maxTorque) > 1e-6) {
          driverProblem("spindle limits disagree with its stated capacity");
        }
        if (limits.effort == null || Math.abs(limits.effort - driver.springRate * driver.strokeMm)
          > 1e-6) {
          driverProblem("feed effort disagrees with its spring at full stroke");
        }
        final encoders = flat.encoders ?? [];
        if ([for (encoder in encoders) if (encoder.id == driver.strokeEncoder
          && encoder.joint == driver.feedJoint) encoder].length != 1) {
          driverProblem("needs its feed stroke encoder");
        }
        continue;
      }
      if (tool.kind == "suction") {
        if (tool.torch != null || tool.gripper != null) fail("is a suction tool with another tool description");
        SuctionModels.validate(tool.suction);
        final cups = tool.suctionContacts;
        if (cups == null || cups.length == 0) {
          fail("needs its actual suction cup contacts");
        }
        else {
          final cupIds = Map<String, Bool>();
          for (cup in cups) {
            if (cup == null || !memberIds.exists(cup.occurrence)) {
              fail("has a cup outside its mounted tool");
            }
            else {
              final key = cup.occurrence + "/" + cup.connector;
              if (cupIds.exists(key)) fail("repeats a suction cup contact");
              cupIds.set(key, true);
              final cupOccurrence = [for (item in flat.occurrences) if (item.id == cup.occurrence) item];
              var connected = false;
              for (component in flat.definitions) {
                if (component.id
                  == cupOccurrence[0].definition) {
                  for (connector in component.connectors) {
                    if (connector.name
                      == cup.connector) {
                      connected = true;
                    }
                  }
                }
              }
              if (!connected) fail("has a cup without its CAD contact connector");
            }
          }
        }
        continue;
      }
      if (tool.suction != null || tool.suctionContacts != null) fail("has suction assumptions on another tool kind");
      if (tool.kind == "gripper") {
        if (tool.torch != null) fail("is a gripper with a torch description");
        if (tool.sensor == null) fail("has no jaw-state sensor");
        final gripper = tool.gripper;
        if (gripper == null) {
          fail("is a gripper with no jaw description");
          return;
        }
        if (!SceneArtifactValidator.finite(gripper.minimumPartWidthMm)
          || !SceneArtifactValidator.finite(gripper.nominalPartWidthMm)
          || !SceneArtifactValidator.finite(gripper.maximumPartWidthMm)
          || !SceneArtifactValidator.finite(gripper.fingerLengthMm)
          || !SceneArtifactValidator.finite(gripper.fingerPadFrictionCoefficient)
          || !(gripper.fingerPadFrictionCoefficient > 0)
          || !SceneArtifactValidator.finite(gripper.fingerPadTorsionalFrictionMm)
          || !(gripper.fingerPadTorsionalFrictionMm > 0)
          || !(gripper.minimumPartWidthMm > 0) || gripper.minimumPartWidthMm > gripper.nominalPartWidthMm
          || gripper.nominalPartWidthMm > gripper.maximumPartWidthMm
          || !(gripper.fingerLengthMm > 0)) {
          fail("has invalid jaw width or finger reach data");
        }
        if (gripper.padMembers == null || gripper.padMembers.length == 0 || gripper.envelopeMembers == null
          || gripper.envelopeMembers.length == 0) {
          fail("needs named CAD pads and its gripper envelope");
        }
        for (member in gripper.envelopeMembers) {
          if (!memberIds.exists(member))
            fail('gripper envelope member "$member" is outside its mounted tool');
        }
        for (member in gripper.padMembers) {
          if (!gripper.envelopeMembers.contains(member)) {
            fail('gripper pad "$member" is outside its envelope');
          }
        }
        final sensors = flat.sensors ?? [];
        final foundSwitch = [for (sensor in sensors) if (sensor.id == tool.sensor
          && sensor.kind == "joint_switch") sensor];
        if (foundSwitch.length != 1) fail('has no physical joint switch "${tool.sensor}"');
        final actuators = flat.actuators ?? [];
        final cylinders = [for (actuator in actuators) if (actuator.joint == foundSwitch[0].joint
          && pneumaticDoubleSolenoid(actuator.cylinder)) actuator];
        if (cylinders.length
          != 1) {
          fail('has no unique double-solenoid cylinder on jaw switch joint "${foundSwitch[0].joint}"');
        }
        continue;
      }
      // A torch is worked on three channels and reports on one sensor; the weld circuit closes through its work.
      final welder = tool.torch;
      if (welder == null) {
        fail("is a torch with no welder description");
        return;
      }
      if (tool.sensor == null) fail("is a torch with no weld sensor");
      if (count(torches,
        tool.controller ?? "") > 1) {
        fail("is a second torch: the robot welds with one");
      }
      for (name in [welder.wireSpeedChannel, welder.voltageChannel]) {
        if (name == null
          || name == "" || channels.exists(name)) {
          fail("needs wire speed and voltage channels of its own");
        }
        channels.set(name, true);
      }
      if (welder.groundedWork == null || welder.groundedWork.length
        == 0) {
        fail("is a torch with no grounded work: the arc has nothing to return through");
      }
      final grounded = Map<String, Bool>();
      for (id in welder.groundedWork) {
        if (grounded.exists(id) || [for (item in flat.occurrences) if (item.id == id) item].length
          != 1) {
          fail('names grounded work "$id", which is not a distinct occurrence of the assembly');
        }
        grounded.set(id, true);
      }
      if (!(SceneArtifactValidator.finite(welder.maxCurrentA)
        && welder.maxCurrentA > 0 && welder.maxCurrentA <= 2000)) {
        fail("needs a supply rating between 0 and 2000 A");
      }
      if (!(SceneArtifactValidator.finite(welder.efficiency)
        && welder.efficiency > 0 && welder.efficiency <= 1)) {
        fail("needs a supply efficiency in (0, 1]");
      }
      if (!(SceneArtifactValidator.finite(welder.wireDiameterMm)
        && welder.wireDiameterMm >= 0.5 && welder.wireDiameterMm <= 4.0)) {
        fail("needs a wire between 0.5 and 4 mm");
      }
      if (!(SceneArtifactValidator.finite(welder.stickoutMm)
        && welder.stickoutMm > 0 && welder.stickoutMm <= 50)) {
        fail("needs a stickout between 0 and 50 mm");
      }
      if (!(SceneArtifactValidator.finite(welder.maxWireSpeedMPerMin) && welder.maxWireSpeedMPerMin >= 1
        && welder.maxWireSpeedMPerMin <= 60)) {
        fail("needs a top wire speed between 1 and 60 m/min");
      }
      if (!(SceneArtifactValidator.finite(welder.depositionEfficiency) && welder.depositionEfficiency > 0.3
        && welder.depositionEfficiency <= 1)) {
        fail("needs a deposition efficiency between 0.3 and 1");
      }
    }
  }

  internal static function validateRobotSensors(sensors:Array<SceneArtifactRobotSensor>, data:SceneArtifactData):Void {
    function fail(detail:String):Void throw 'Scene artifact robot sensor $detail';
    final definition = data.assemblyDefinition;
    if (definition == null) {
      fail("needs the robot's assembly definition");
      return;
    }
    final flat = AssemblyDefinitionFlattener.flattenView(definition);
    final ids = Map<String, Bool>();
    for (sensor in sensors) {
      if (sensor == null || (sensor.kind != "lidar" && sensor.kind != "camera" && sensor.kind != "laser"
        && sensor.kind != "tool_contact" && sensor.kind != "force_torque")) {
        fail('kind "${sensor?.kind}" is unknown');
      }
      if (sensor.id == null || sensor.id == "" || ids.exists(sensor.id)) fail("needs an id of its own");
      ids.set(sensor.id, true);
      final mount = sensor.mount;
      final occurrence = mount == null ? [] : [for (item in flat.occurrences) if (item.id == mount.occurrence) item];
      if (occurrence.length != 1) fail('"${sensor.id}" is mounted on no occurrence of the assembly');
      var found = false;
      for (component in flat.definitions) {
        if (component.id
          == occurrence[0].definition) {
          for (connector in component.connectors) {
            if (connector.name
              == mount.connector) {
              found = true;
            }
          }
        }
      }
      if (!found) fail('"${sensor.id}" has no mount connector "${mount.connector}" on "${mount.occurrence}"');
      if (sensor.kind == "lidar" || sensor.kind == "camera" || sensor.kind == "laser") {
        final rate = sensor.updateRate;
        if (rate == null || !SceneArtifactValidator.finite(rate)
          || rate <= 0) {
          fail('"${sensor.id}" needs a positive rate');
        }
      }
      final lidar = sensor.lidar;
      final camera = sensor.camera;
      final laser = sensor.laser;
      if ((sensor.kind == "lidar") != (lidar != null) || (sensor.kind == "camera") != (camera != null)
        || (sensor.kind == "laser") != (laser != null)) {
        fail('"${sensor.id}" needs exactly the model of its kind');
      }
      if (lidar != null) {
        if (lidar.rayCount < 2 || lidar.rayCount > 360) fail('"${sensor.id}" needs 2 to 360 rays');
        if (!SceneArtifactValidator.finite(lidar.maxRange)
          || lidar.maxRange <= 0) {
          fail('"${sensor.id}" needs a positive range');
        }
      }
      if (camera != null) {
        if (camera.width < 1 || camera.height < 1 || camera.width > 8192
          || camera.height > 8192) {
          fail('"${sensor.id}" needs an image of 1 to 8192 pixels a side');
        }
        if (!SceneArtifactValidator.finite(camera.fx) || camera.fx <= 0 || !SceneArtifactValidator.finite(camera.fy)
          || camera.fy <= 0
          || !SceneArtifactValidator.finite(camera.cx) || !SceneArtifactValidator.finite(camera.cy)) {
          fail('"${sensor.id}" needs finite intrinsics with positive focal lengths');
        }
        if (!SceneArtifactValidator.finite(camera.nearPlane) || camera.nearPlane <= 0
          || !SceneArtifactValidator.finite(camera.farPlane)
          || camera.farPlane <= camera.nearPlane) {
          fail('"${sensor.id}" needs a positive near plane before its far plane');
        }
        for (value in [
          camera.imageNoise,
          camera.depthNoiseConstant,
          camera.depthNoiseQuadratic,
          camera.depthQuantization
        ]) {
          if (!SceneArtifactValidator.finite(value)
            || value < 0) {
            fail('"${sensor.id}" needs finite, non-negative noise');
          }
        }
      }
      if (laser != null) {
        if (laser.width < 2 || laser.height < 2 || laser.width > (536870911 / laser.height).toInt()
          || !SceneArtifactValidator.finite(laser.fovY) || laser.fovY <= 0 || laser.fovY >= Math.PI
          || !SceneArtifactValidator.finite(laser.nearMeters) || laser.nearMeters <= 0
          || !SceneArtifactValidator.finite(laser.farMeters)
          || laser.farMeters <= laser.nearMeters || !SceneArtifactValidator.finite(laser.sheetOffsetMeters)
          || !SceneArtifactValidator.finite(laser.maxSurfaceStepMeters) || laser.maxSurfaceStepMeters <= 0
          || !SceneArtifactValidator.finite(laser.deliveryLatencySeconds) || laser.deliveryLatencySeconds < 0) {
          fail("laser calibration has invalid dimensions, projection or timing");
        }
        function unit(value:Null<Array<Float>>):Bool {
          if (value == null || value.length != 3) return false;
          var squared = 0.0;
          for (item in value) {
            if (!SceneArtifactValidator.finite(item)) return false;
            squared += item * item;
          }
          return Math.abs(squared - 1) <= 1e-6;
        }
        if (!unit(laser.sheetNormal) || !unit(laser.transverseAxis)) fail("laser sheet axes must be unit vectors");
        var dot = 0.0;
        for (index in 0...3) dot += laser.sheetNormal[index] * laser.transverseAxis[index];
        if (Math.abs(dot) > 1e-6) fail("laser transverse axis must lie in its sheet");
      }
      if (sensor.kind != "lidar" && sensor.kind != "camera" && sensor.kind != "laser" && sensor.updateRate != null)
        fail('"${sensor.id}" contact or force/torque source cannot carry scan settings');
    }
  }

  internal static function validateMobileBase(base:SceneArtifactMobileBase, definition:Null<AssemblyDefinition>):Void {
    function fail(detail:String):Void throw 'Scene artifact mobile base $detail';
    if (definition == null) {
      fail("needs the robot's assembly definition");
      return;
    }
    final flat = AssemblyDefinitionFlattener.flattenView(definition);
    final prefix = base.robot == null ? "" : base.robot + "/";
    if (base.robot != null && [for (item in flat.occurrences) if (item.id.startsWith(prefix)) item].length == 0)
      fail('robot "${base.robot}" has no occurrences');
    for (wheel in [base.leftWheel, base.rightWheel]) {
      final joint = [for (joint in flat.joints) if (joint.id == wheel) joint];
      if (joint.length != 1) fail('wheel "$wheel" is not a joint');
      final type = '${joint[0].type}';
      if (type != "continuous" && type != "revolute") fail('wheel "$wheel" is a $type joint, not a rotary one');
      if (!joint[0].child.startsWith(prefix)) fail('wheel "$wheel" is not part of the robot');
    }
    if (base.origin != null && !SceneArtifactValidator.finiteFloorPose(base.origin)) fail("needs a finite origin");
    if (base.leftWheel == base.rightWheel) fail("needs two different wheels");
    for (value in [
      base.wheelRadius,
      base.trackWidth,
      base.maxLinearSpeed,
      base.maxAngularSpeed,
      base.maxLinearAcceleration,
      base.maxAngularAcceleration
    ]) {
      if (!SceneArtifactValidator.finite(value) || value <= 0) fail("needs positive dimensions and limits");
    }
    final length = base.footprintLength;
    final width = base.footprintWidth;
    if ((length == null) != (width == null)) fail("needs both footprint sides or neither");
    if (length != null && width != null) {
      if (!SceneArtifactValidator.finite(length) || length <= 0 || !SceneArtifactValidator.finite(width)
        || width <= 0) {
        fail("needs a positive footprint");
      }
    }
    if (base.energy != null) {
      final energy = base.energy;
      final occurrences = Map<String, Bool>();
      for (item in flat.occurrences) occurrences.set(item.id, true);
      for (name in [energy.batteryOccurrence, energy.chargerOccurrence]) {
        if (name == null
          || name == "" || !occurrences.exists(name)) {
          fail('energy profile names no occurrence "$name"');
        }
      }
      if (!SceneArtifactValidator.finite(energy.initialChargeFraction) || energy.initialChargeFraction < 0
        || energy.initialChargeFraction > 1) {
        fail("needs a valid initial charge fraction");
      }
      for (value in [
        energy.nominalVolts,
        energy.capacityWh,
        energy.fullVoltage,
        energy.emptyVoltage,
        energy.cutoffVoltage,
        energy.internalResistanceOhms,
        energy.maxDischargeCurrentA,
        energy.maxChargePowerW,
        energy.inverterContinuousWatts,
        energy.computerLoadWatts,
        energy.chargerPowerWatts
      ]) {
        if (!SceneArtifactValidator.finite(value)
          || value <= 0) {
          fail("needs positive battery, load and charger ratings");
        }
      }
      for (value in [
        energy.chargeEfficiency,
        energy.inverterEfficiency,
        energy.armSupplyEfficiency,
        energy.driveSupplyEfficiency,
        energy.computerSupplyEfficiency,
        energy.armDriveEfficiency,
        energy.driveMotorEfficiency,
        energy.driveGearEfficiency
      ]) {
        if (!SceneArtifactValidator.finite(value) || value <= 0
          || value > 1) {
          fail("needs conversion efficiencies in (0, 1]");
        }
      }
      if (!(energy.emptyVoltage < energy.nominalVolts && energy.nominalVolts < energy.fullVoltage
        && energy.emptyVoltage < energy.cutoffVoltage && energy.cutoffVoltage < energy.fullVoltage)
        || !SceneArtifactValidator.finiteFloorPose(energy.dockPose)) {
        fail("has an invalid voltage curve or dock pose");
      }
      if (!SceneArtifactValidator.finite(energy.dockPositionToleranceMeters)
        || energy.dockPositionToleranceMeters <= 0 || energy.dockPositionToleranceMeters > 0.18
        || !SceneArtifactValidator.finite(energy.dockHeadingToleranceRadians) || energy.dockHeadingToleranceRadians <= 0
        || energy.dockHeadingToleranceRadians >= Math.PI / 2) {
        fail("has invalid charging-contact alignment tolerances");
      }
    }
  }
}
