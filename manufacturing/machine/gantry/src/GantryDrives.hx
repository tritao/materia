package materia.machine.gantry;

import materia.assembly.AssemblyFrames;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.machine.assembly.AxisBuilder;
import materia.machine.assembly.AxisBuilder.AxisSpec;
import materia.machine.component.ComponentValues;
import materia.machine.component.MachineComponent;
import materia.machine.gantry.GantryParts.GantryBeltClamp;
import materia.machine.gantry.GantryParts.GantryExtrusion;
import materia.machine.gantry.GantryParts.GantryIdlerPin;
import materia.machine.gantry.GantryParts.GantryNutMount;
import materia.machine.gantry.GantryParts.GantryPlate;
import materia.machine.gantry.GantrySpec.GantryDrive;
import materia.machine.motion.AxisMotor;
import materia.machine.motion.LeadScrew;
import materia.machine.motion.LeadScrewNut;
import materia.machine.motion.MotorDriver;
import materia.machine.motion.NemaStepper;
import materia.machine.motion.ScrewSupportUnit;
import materia.machine.motion.ShaftCoupling;
import materia.machine.motion.transmission.Rack;
import materia.machine.motion.transmission.RackGeometry;
import materia.machine.motion.transmission.SpurGear;
import materia.machine.motion.transmission.TimingBelt;
import materia.machine.motion.transmission.TimingPulley;

/** Fixed/moving members and world placement for a single gantry axis drive. */
typedef GantryDrivePlacement = {
  suffix:String,
  fixed:String,
  moving:String,
  origin:Array<Float>,
  direction:Array<Float>
}

/** Drive sizing, motor driver selection, screw/belt/rack drive builders for `Gantry`. */
class GantryDrives {
  public static function driverPart(gantry:Gantry, part:MachineComponent):MotorDriver {
    final spec = gantry.spec;
    final motor = part as? NemaStepper;
    if (motor != null) {
      final rating = motor.rating();
      if (rating == null) throw "Gantry stepper needs rated drive data";
      final family = rating.ratedCurrent <= 2 && spec.supplyVoltage.volts() <= 29 ? "GENERIC-TMC2209" : "GENERIC-DM542";
      return MotorDriver(family,
        materia.machine.control.power.PhaseRmsCurrent(Math.min(rating.ratedCurrent,
        family == "GENERIC-TMC2209" ? 2.0 : 3.0)),
        spec.microsteps);
    }
    final drive = part.motorDrive();
    if (drive == null) throw "Gantry motor has no drive ratings";
    final winding = drive.electricalRating();
    if (winding == null) throw "Servo needs a winding rating";
    final actuator = drive.actuator("sizing", "joint", spec.supplyVoltage.volts(), 0.5);
    final peak = actuator.peakTorque;
    if (peak == null) throw "Servo needs peak torque";
    final family = if (spec.supplyVoltage.volts() >= 450) "GENERIC-400V-SERVO-AMP"
      else if (spec.supplyVoltage.volts() >= 200) "GENERIC-AC-SERVO-AMP" else "GENERIC-LV-SERVO-AMP";
    return MotorDriver(family, materia.machine.control.power.PhaseRmsCurrent(peak / winding.torqueConstant));
  }

  public static function axisPower(gantry:Gantry):{peak:Float, regeneration:Float} {
    final spec = gantry.spec;
    var peak = 0.0, regeneration = 0.0;
    for (axis in ["x", "y", "z"]) {
      if (GantrySpec.isStepper(spec.motorFor(axis))) continue;
      final part = spec.motorPart(axis), drive = part.motorDrive();
      if (drive == null) continue;
      final winding = drive.electricalRating();
      if (winding == null) continue;
      final driver = driverPart(gantry, part),
        load = materia.machine.motion.ServoElectricalLoad(drive.actuator("sizing", "joint", spec.supplyVoltage.volts(),
          0.5),
          winding,
          driver);
      final count = axis == "y" && spec.dualY ? 2 : 1;
      peak += count * load.peakPower;
      regeneration += count * load.regenerativePower;
    }
    return {peak: peak, regeneration: regeneration};
  }

  public static function addDriver(gantry:Gantry, motorId:String):String {
    final id = motorId + "Driver";
    gantry.attach(id,
      driverPart(gantry, gantry.component(motorId)),
      AssemblyFrames.translation(-gantry.railMargin - 180, -gantry.railMargin - 130 - 125 * gantry.driverIndex, 30),
      "frameFront");
    gantry.driverIndex++;
    gantry.connectPorts(id + "-power", "powerSupply", 'power${gantry.driverIndex}', id, "power");
    return id;
  }

  public static function buildDrive(gantry:Gantry,
      axis:AxisSpec,
      drive:GantryDrive,
      placement:GantryDrivePlacement):Void {
    final suffix = placement.suffix;
    final fixed = placement.fixed;
    final moving = placement.moving;
    final origin = placement.origin.copy();
    final direction = placement.direction;
    final spec = gantry.spec;
    final railMargin = gantry.railMargin;
    final driverFor = (motorId:String) -> addDriver(gantry, motorId);
    var transverse:Array<Float> = direction[2] == 0 ? [0.0, 0, 1] : [1.0, 0, 0];
    // Mirror right-side transverse drives to keep the motor body outboard.
    final mirroredDrive = suffix == "YRight" && (switch drive {
      case Rack(_, _, _) | HelicalRack(_, _, _, _) | Belt(_, _, _):
        true;
      case _:
        false;
    });
    if (mirroredDrive) transverse = [for (value in transverse) -value];
    final normal = [
      direction[1] * transverse[2] - direction[2] * transverse[1],
      direction[2] * transverse[0] - direction[0] * transverse[2],
      direction[0] * transverse[1] - direction[1] * transverse[0]
    ];
    final motorId = "motor" + suffix;
    final selectedMotor = AxisMotor.of(spec.motorPart(axis.id));
    final reducer = spec.reducerFor(axis.id);
    final shaft = selectedMotor.shaftLength + (reducer == null
      ? 0 : reducer.n("length") + Gantry.MOTOR_PLATE_THICKNESS);
    function point(distance:Float):Array<Float> return [
      origin[0] + direction[0] * distance,
      origin[1] + direction[1] * distance,
      origin[2] + direction[2] * distance
    ];
    switch drive {
      case Screw(thread):
        final driveMargin = axis.id == "z" && spec.frontGuides != null ? 95.0 : railMargin;
        final ball = thread.family == materia.machine.motion.LeadScrewThread.LeadScrewThreadFamily.Ball;
        // A ball screw is a rolled SFU screw with its maker's standard ends: the coupling grips the turned coupling
        // end and the fixed BK support sits on the fixed journal, whose bore it matches.
        final model =
          'SFU${Math.round(thread.screwDiameter)}${("" + Math.round(thread.lead)).padStart(2, "0")}';
        if (ball && !materia.machine.motion.SfuDrawingScrew.models().contains(model))
          throw 'Ball screw $model has no published standard ends';
        final ends = ball ? materia.machine.motion.SfuFamilyData.ends(model) : null;
        final unit = ball ? ScrewSupportUnit.forScrew(thread.screwDiameter, true) : null;
        if (unit != null && ends != null && unit.boreDiameter
          != ends.journalDiameter) {
          throw '${unit.designation} does not fit the $model fixed journal';
        }
        final shaftEnd = ends?.couplingDiameter ?? thread.screwDiameter;
        final couplingEnd = ends?.couplingLength ?? Math.POSITIVE_INFINITY;
        var coupling = ShaftCoupling(selectedMotor.shaftDiameter, shaftEnd);
        // Short-shaft motors cannot bury a long sleeve inside their pilot or mounting plate; nor can it grip past the coupling end.
        if (ball) {
          final engagement = Math.min(Math.min(coupling.length / 2,
            shaft - Gantry.MOTOR_PLATE_THICKNESS - Gantry.DRIVE_CLEARANCE),
            couplingEnd);
          coupling = ShaftCoupling(selectedMotor.shaftDiameter, shaftEnd, null, 2 * engagement);
        }
        // The support's centre and far face from the screw start, and where the race (the nut's travel) begins.
        final journalStart = ends == null ? 0.0 : ends.couplingLength + ends.threadReliefLength;
        final supportCentre = ends == null ? 0.0 : (journalStart + ends.fixedEnd) / 2;
        final supportFar = unit == null ? 0.0 : supportCentre + unit.length / 2;
        final raceStart = ends == null ? 0.0 : Math.max(ends.fixedEnd, supportFar);
        // Keep the support's far face and the race start clear of the nut at the guide's full declared overtravel,
        // without reducing usable guide travel.
        var endRoom = 0.0;
        if (unit != null && !(axis.id == "z" && spec.frontGuides != null)) {
          final bounds = GantrySupports.mountBounds(gantry.component(moving), gantry.zeroPose(moving));
          var leading = Math.POSITIVE_INFINITY;
          for (x in [bounds.min[0], bounds.max[0]]) {
            for (y in [bounds.min[1], bounds.max[1]]) {
              for (z in [
                bounds.min[2],
                bounds.max[2]
              ]) {
                leading = Math.min(leading,
                  (x - origin[0]) * direction[0] + (y - origin[1]) * direction[1] + (z - origin[2]) * direction[2]);
              }
            }
          }
          // The switch trigger extends 3 mm beyond the carriage along travel (buildSwitches).
          leading -= gantry.axisOvertravel(axis.id) + 3;
          endRoom = Math.max(0, raceStart + Gantry.DRIVE_CLEARANCE - driveMargin - leading);
        }
        final start = point(-driveMargin - endRoom);
        final face = point(-driveMargin - endRoom - shaft);
        GantrySupports.mountMotor(gantry, motorId,
          fixed,
          AxisBuilder.orient(face[0], face[1], face[2], transverse, direction),
          reducer == null ? null : reducer.n("diameter") + 2);
        final screwId = "screw" + suffix;
        final screwLength = axis.upper + 2 * driveMargin + endRoom;
        final screw = ball ? materia.machine.motion.SfuDrawingScrew(model,
          screwLength, thread.rootDiameter()) : LeadScrew(thread,
          screwLength);
        gantry.driveScrew({
          axis: axis,
          id: screwId,
          motor: motorId,
          screw: screw,
          pose: AxisBuilder.orient(start[0], start[1], start[2], transverse, direction),
          along: direction,
          flangedNut: true,
          driverForMotor: driverFor,
          coupling: coupling,
          reducer: reducer
        });
        if (unit != null) {
          // The catalogue BK support on the fixed journal; its foot is carried back to the motor mounting plate.
          final bearing = point(-driveMargin - endRoom + supportCentre);
          final bearingPose = AxisBuilder.orient(bearing[0], bearing[1], bearing[2], transverse, direction);
          final motorPlate = gantry.component(motorId + "Plate") as? GantryPlate
            ?? throw Exception('Expected GantryPlate for "${motorId}Plate"');
          final foot = unit.connector("mount").frame.y;
          final thickness = motorPlate.height;
          final begin = point(-driveMargin - endRoom - shaft + thickness);
          final bracketLength = shaft - thickness + supportFar;
          final drop = reducer == null ? 0 : Math.max(0, reducer.n("diameter") / 2 + Gantry.DRIVE_CLEARANCE + foot);
          final bracketPose = AxisBuilder.orient(begin[0] + transverse[0] * (foot - thickness / 2 - drop),
            begin[1] + transverse[1] * (foot - thickness / 2 - drop),
            begin[2] + transverse[2] * (foot - thickness / 2 - drop),
            transverse,
            direction);
          final bracketId = screwId + "FixedBracket";
          gantry.attach(bracketId,
            GantryPlate(gantry.drawing(bracketId), "fixed bearing bracket", unit.width, thickness, bracketLength),
            bracketPose,
            motorId + "Plate");
          if (drop > 0) {
            final riser =
              AxisBuilder.orient(bearing[0] + transverse[0] * (foot - drop / 2) - direction[0] * unit.length / 2,
              bearing[1] + transverse[1] * (foot - drop / 2) - direction[1] * unit.length / 2,
              bearing[2] + transverse[2] * (foot - drop / 2) - direction[2] * unit.length / 2,
              transverse,
              direction);
            gantry.attach(bracketId + "Riser",
              GantryPlate(gantry.drawing(bracketId + "Riser"), "fixed bearing riser", unit.width, drop,
              unit.length),
              riser,
              bracketId);
          }
          gantry.attach(screwId + "Fixed", unit, bearingPose, bracketId);
        }
        final nut = gantry.component(screwId + "Nut") as? LeadScrewNut
          ?? throw Exception('Expected LeadScrewNut for "${screwId}Nut"');
        final faceDistance = nut.bodyLength + nut.flangeThickness;
        final nutFace = point(faceDistance);
        final mount = GantryNutMount(gantry.drawing(screwId + "NutMount"), nut);
        final size = mount.size;
        final localX = [
          transverse[1] * direction[2] - transverse[2] * direction[1],
          transverse[2] * direction[0] - transverse[0] * direction[2],
          transverse[0] * direction[1] - transverse[1] * direction[0]
        ];
        final centre = [
          nutFace[0] + direction[0] * GantryNutMount.THICKNESS / 2,
          nutFace[1] + direction[1] * GantryNutMount.THICKNESS / 2,
          nutFace[2] + direction[2] * GantryNutMount.THICKNESS / 2
        ];
        final radiusX = (Math.abs(localX[0])
          + Math.abs(transverse[0])) * size / 2 + Math.abs(direction[0]) * GantryNutMount.THICKNESS / 2;
        final radiusY = (Math.abs(localX[1])
          + Math.abs(transverse[1])) * size / 2 + Math.abs(direction[1]) * GantryNutMount.THICKNESS / 2;
        final supportZ = direction[2] == 0 ? gantry.zeroPose(moving).z : centre[2] - GantryNutMount.THICKNESS / 2;
        final parent = GantrySupports.supportBox(gantry, screwId + "NutSupport",
          moving,
          {
            point: centre,
            radiusX: radiusX,
            radiusY: radiusY,
            height: GantryNutMount.THICKNESS,
            z: supportZ
          });
        final mountPose = AxisBuilder.orient(nutFace[0], nutFace[1], nutFace[2], transverse, direction);
        gantry.attach(screwId + "NutMount", mount, mountPose, parent);
        gantry.mountNut(screwId, screwId + "NutMount", mountPose);
      case Belt(profile, teeth, width):
        // The clamp's 20 mm jaw must stop before the idler's 60 mm plate.
        final endRoom = Math.max(0, 30 + 10 + 3 - (railMargin - gantry.axisOvertravel(axis.id)));
        final start = point(-railMargin);
        final end = point(axis.upper + railMargin + endRoom);
        final face = [
          start[0] - normal[0] * (shaft - width),
          start[1] - normal[1] * (shaft - width),
          start[2] - normal[2] * (shaft - width)
        ];
        final motor = GantrySupports.mountMotor(gantry, motorId, fixed,
          AxisBuilder.orient(face[0], face[1], face[2], transverse, normal));
        final beltId = "belt" + suffix;
        final belt = TimingBelt.twoPulley(profile, teeth, teeth, axis.upper + 2 * railMargin + endRoom, width);
        final plane = AxisBuilder.orient(start[0], start[1], start[2], transverse, normal);
        final pulleyId = "pulley" + suffix;
        final idlerId = "idler" + suffix;
        gantry.twoPulleyAxis({axis: axis, beltId: beltId, belt: belt,
          beltPose: plane, beltParent: fixed, motorId: motorId, pulleyId: pulleyId, pulley: TimingPulley(profile,
          teeth,
          AxisMotor.of(motor).shaftDiameter,
          width), idlerId: idlerId, idler: TimingPulley(profile,
          teeth,
          AxisMotor.of(motor).shaftDiameter,
          width), idlerPose: AxisBuilder.orient(end[0],
          end[1],
          end[2],
          transverse,
          normal), about: normal, strand: 0,
          travelX: 1.0, travelY: 0.0, driverForMotor: driverFor, mountIdler: () -> {
            final mount = AxisBuilder.orient(end[0] - normal[0] * 6,
              end[1] - normal[1] * 6,
              end[2] - normal[2] * 6,
              transverse,
              normal);
            final plate = GantryPlate(gantry.drawing(idlerId + "Plate"), "idler mount", 60, 60, 6);
            final support = GantrySupports.supportMotor(gantry, idlerId + "Support", fixed, plate, mount, motor);
            gantry.attach(idlerId + "Plate", plate, mount, support);
            gantry.attach(idlerId + "Pin",
              GantryIdlerPin(gantry.drawing(idlerId + "Pin"), AxisMotor.of(motor).shaftDiameter, width),
              AxisBuilder.orient(end[0], end[1], end[2], transverse, normal),
              idlerId + "Plate");
            return idlerId + "Pin";
          }
        });
        final strand = belt.strands()[0];
        final clampPoint = AssemblyFrames.transformPoint(plane, railMargin, strand.startY, width / 2);
        final clampId = "clamp" + suffix;
        final clampParent = GantrySupports.supportClamp(gantry, clampId + "Support",
          moving,
          {
            point: [clampPoint.x, clampPoint.y, clampPoint.z],
            direction: direction,
            transverse: transverse,
            normal: normal,
            beltWidth: width
          });
        gantry.attach(clampId,
          GantryBeltClamp(gantry.drawing(clampId), width, belt.thickness),
          AssemblyFrame(clampPoint.x, clampPoint.y, clampPoint.z, plane.qx, plane.qy, plane.qz, plane.qw),
          clampParent);
        gantry.addBeltPath({
          belt: beltId,
          clamp: {instanceId: clampId, connectorName: "belt"},
          wraps: [
            {instanceId: pulleyId, connectorName: "attach-" + pulleyId},
            {instanceId: idlerId, connectorName: "attach-" + idlerId}
          ]
        });
      case Rack(moduleSize, teeth, width) | HelicalRack(moduleSize, teeth, width, _):
        final face = [
          origin[0] - normal[0] * (shaft - width),
          origin[1] - normal[1] * (shaft - width),
          origin[2] - normal[2] * (shaft - width)
        ];
        // Axial clearance for the guide-block skirts and web screw
        // heads. The longer cleat toe keeps the host bolts unchanged.
        if (spec.catalogueRackMount) {
          for (i in 0...3) {
            origin[i] -= 12.6 * normal[i];
            face[i] -= 12.6 * normal[i];
          }
        }
        final helix:Null<Float> = switch drive {
          case HelicalRack(_, _, _, angle):
            angle;
          case _:
            null;
        };
        final pinion:MachineComponent = helix == null ? SpurGear(moduleSize,
          teeth,
          width,
          SpurGear.STANDARD_PRESSURE_ANGLE,
          0,
          0,
          selectedMotor.shaftDiameter)
          : materia.machine.motion.transmission.HelicalPinion(ComponentValues().setNumber("normalModule",
          moduleSize).setInteger("teeth",
          teeth).setNumber("faceWidth",
          width).setNumber("helixAngle",
          helix).setToken("hand",
          spec.catalogueRackMount ? "left" : "right").setNumber("bore",
          selectedMotor.shaftDiameter));
        final wheel = RackGeometry.pinion(pinion);
        final pinionPose = AxisBuilder.orient(origin[0], origin[1], origin[2], transverse, normal);
        if (spec.catalogueRackMount) {
          if (spec.preload == null) throw "Catalogue router mount requires its physical preload carrier";
          final host = gantry.component(moving) as? GantryPlate
            ?? throw Exception('Expected GantryPlate for "$moving"');
          final hostPose = gantry.zeroPose(moving);
          final hostFace = axis.id == "y" ? AssemblyFrames.translation(hostPose.x - normal[0] * host.width / 2,
            hostPose.y,
            hostPose.z + host.height) : hostPose;
          materia.machine.structural.RadialPinionAssembly.build(gantry,
            {
              id: "pinion" + suffix,
              drawingNamespace: gantry.drawingNamespace,
              carrierPurchaseNumber: gantry.drawingNamespace + "-PINION-" + axis.id.toUpperCase() + "-CARRIER",
              motorId: motorId,
              hostId: moving
            },
            {
              motor: spec.motorPart(axis.id),
              oldFace: AxisBuilder.orient(face[0], face[1], face[2], transverse, normal),
              pinionCentre: AssemblyFrames.compose(pinionPose, AssemblyFrames.translation(0, 0, width / 2)),
              spec: spec.preload
            },
            {face: hostFace, topMount: axis.id == "y"});
        } else {
          GantrySupports.mountMotor(gantry, motorId,
            moving,
            AxisBuilder.orient(face[0], face[1], face[2], transverse, normal),
            Math.max(wheel.diameter + 2 * moduleSize, reducer?.n("diameter") ?? 0) + 2);
        }
        // driveRack places the rack under the pinion, phases a gap to the pinion's tooth and derives the sense.
        final rackPitch = Math.PI * wheel.moduleSize;
        final rackMargin = Math.ceil(Math.max(railMargin,
          gantry.axisOvertravel(axis.id) + 2 * rackPitch) / rackPitch) * rackPitch;
        final rackTeeth = Math.ceil((axis.upper + 2 * rackMargin) / rackPitch);

        var rackPart:MachineComponent = helix == null ? Rack(moduleSize,
          rackTeeth, width)
          : materia.machine.motion.transmission.HelicalRack(ComponentValues().setNumber("normalModule",
          moduleSize).setInteger("teeth",
          rackTeeth).setNumber("faceWidth",
          width).setNumber("helixAngle",
          helix));
        var rackMount:materia.machine.assembly.RackMount;
        if (spec.catalogueRackMount) {
          if (helix == null
            || Math.abs(moduleSize - 1.5) > 1e-9) {
            throw "Router mount requires its reviewed module-1.5 catalogue rack";
          }
          final sections = Math.ceil((axis.upper
            - axis.lower + 2 * gantry.axisOvertravel(axis.id) + 4 * rackPitch) / 500);
          final run = materia.machine.motion.transmission.GearRackRun(ComponentValues().setInteger("sections",
            sections).setNumber("finishPinDiameter",
            6));
          rackPart = run;
          final host = axis.id == "y" ? "railPad" + suffix : fixed;
          final tube = gantry.component(fixed) as? materia.machine.structural.RectTubeMember
            ?? throw Exception('Expected RectTubeMember for "$fixed"');
          var facePoint = AssemblyFrames.transformPoint(gantry.zeroPose(fixed), 0, tube.profile.height / 2, 0);
          if (host != fixed) {
            final pad = gantry.component(host) as? GantryPlate
              ?? throw Exception('Expected GantryPlate for "$host"');
            final top = AssemblyFrames.transformPoint(gantry.zeroPose(host), 0, 0, pad.height);
            facePoint = top;
          }
          final mountFace = AxisBuilder.orient(facePoint.x, facePoint.y, facePoint.z, [0.0, 0, 1], direction);
          // Y service comes from inside the table; X service comes
          // from the beam front, between its two rail rows.
          final serviceSide = suffix == "YRight" ? 1.0 : -1.0;
          final servicePoint = AssemblyFrames.transformPoint(gantry.zeroPose(fixed),
            serviceSide * tube.profile.width / 2,
            0, 0);
          final inward = AssemblyFrames.transformVector(gantry.zeroPose(fixed), -serviceSide, 0, 0);
          final serviceFace = AxisBuilder.orient(servicePoint.x,
            servicePoint.y,
            servicePoint.z,
            direction,
            [inward.x, inward.y, inward.z]);
          final built = materia.machine.structural.LinearRackMount.build(gantry,
            "rackMount" + suffix,
            {
              axis: axis,
              direction: direction,
              pinion: pinion,
              pinionPose: pinionPose,
              rack: run,
              rackId: "rack" + suffix
            },
            {
              host: host,
              tubeId: fixed,
              hostFace: mountFace,
              serviceFace: serviceFace
            });
          rackMount = built.mount;
        } else {
          final host = gantry.component(fixed);
          var hostWidth:Float;
          var hostHeight:Float;
          switch host {
            case p is GantryExtrusion:
              hostWidth = p.profile.size;
              hostHeight = p.profile.height;
            case p is materia.machine.structural.RectTubeMember:
              hostWidth = p.profile.width;
              hostHeight = p.profile.height;
            case _:
              throw "Rack gantry requires an explicitly dimensioned structural host";
          }
          rackMount = materia.machine.structural.SimpleRackMount.build(gantry,
            "rackSupport" + suffix,
            {
              axis: axis,
              direction: direction,
              pinion: pinion,
              pinionPose: pinionPose,
              rack: rackPart
            },
            {
              id: fixed,
              width: hostWidth,
              height: hostHeight,
              bridgeHeight: axis.id == "z" ? (gantry.component(moving) as? GantryPlate
                ?? throw Exception('Expected GantryPlate for "$moving"')).width / 2 + 10 : null
            });
        }
        gantry.rackMounts.set(fixed, rackMount);
        gantry.driveRack({
          axis: axis,
          id: "pinion" + suffix,
          motor: motorId,
          pinion: pinion,
          pose: pinionPose,
          rackMount: rackMount,
          rackId: "rack" + suffix,
          rack: rackPart,
          driverForMotor: driverFor,
          reducer: reducer,
          preload: spec.preload
        });
    }
  }
}
