package machinekit.gantry;

import machinekit.assembly.AxisBuilder;
import machinekit.assembly.AxisBuilder.AxisSpec;
import machinekit.component.ComponentValues;
import machinekit.component.MachineComponent;
import machinekit.gantry.GantryParts.GantryBeltClamp;
import machinekit.gantry.GantryParts.GantryExtrusion;
import machinekit.gantry.GantryParts.GantryIdlerPin;
import machinekit.gantry.GantryParts.GantryNutMount;
import machinekit.gantry.GantryParts.GantryPlate;
import machinekit.gantry.GantrySpec.GantryDrive;
import machinekit.motion.AxisMotor;
import machinekit.motion.LeadScrew;
import machinekit.motion.LeadScrewNut;
import machinekit.motion.MotorDriver;
import machinekit.motion.NemaStepper;
import machinekit.motion.ScrewSupportUnit;
import machinekit.motion.ShaftCoupling;
import machinekit.transmission.Rack;
import machinekit.transmission.RackGeometry;
import machinekit.transmission.SpurGear;
import machinekit.transmission.TimingBelt;
import machinekit.transmission.TimingPulley;
import materia.assembly.AssemblyFrames;
import materia.assembly.AssemblyRecord.AssemblyFrame;

/** Drive sizing, motor driver selection, screw/belt/rack drive builders for `Gantry`. */
class GantryDrives {
  public static function driverPart(gantry:Gantry, part:MachineComponent):MotorDriver {
    var spec = gantry.spec;
    final motor = part as? NemaStepper;
    if (motor != null) {
      final rating = motor.rating();
      if (rating == null) throw "Gantry stepper needs rated drive data";
      var family = rating.ratedCurrent <= 2 && spec.supplyVoltage.volts() <= 29 ? "GENERIC-TMC2209" : "GENERIC-DM542";
      return new MotorDriver(family,
        new machinekit.power.PhaseRmsCurrent(Math.min(rating.ratedCurrent, family == "GENERIC-TMC2209" ? 2.0 : 3.0)),
        spec.microsteps);
    }
    var drive = part.motorDrive();
    if (drive == null) throw "Gantry motor has no drive ratings";
    var winding = drive.electricalRating();
    if (winding == null) throw "Servo needs a winding rating";
    var actuator = drive.actuator("sizing", "joint", spec.supplyVoltage.volts(), 0.5), peak = actuator.peakTorque;
    if (peak == null) throw "Servo needs peak torque";
    var family = spec.supplyVoltage.volts() >= 450
      ? "GENERIC-400V-SERVO-AMP" : spec.supplyVoltage.volts() >= 200 ? "GENERIC-AC-SERVO-AMP" : "GENERIC-LV-SERVO-AMP";
    return new MotorDriver(family, new machinekit.power.PhaseRmsCurrent(peak / winding.torqueConstant));
  }

  public static function axisPower(gantry:Gantry):{peak:Float, regeneration:Float} {
    var spec = gantry.spec;
    var peak = 0.0, regeneration = 0.0;
    for (axis in ["x", "y", "z"]) {
      if (GantrySpec.isStepper(spec.motorFor(axis))) continue;
      var part = spec.motorPart(axis), drive = part.motorDrive();
      if (drive == null) continue;
      var winding = drive.electricalRating();
      if (winding == null) continue;
      var driver = driverPart(gantry, part),
        load = new machinekit.motion.ServoElectricalLoad(drive.actuator("sizing", "joint", spec.supplyVoltage.volts(),
          0.5),
          winding,
          driver);
      var count = axis == "y" && spec.dualY ? 2 : 1;
      peak += count * load.peakPower;
      regeneration += count * load.regenerativePower;
    }
    return {peak: peak, regeneration: regeneration};
  }

  public static function addDriver(gantry:Gantry, motorId:String):String {
    var id = motorId + "Driver";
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
      suffix:String,
      fixed:String,
      moving:String,
      origin:Array<Float>,
      direction:Array<Float>):Void {
    var spec = gantry.spec;
    var railMargin = gantry.railMargin;
    var driverFor = (motorId:String) -> addDriver(gantry, motorId);
    var transverse:Array<Float> = direction[2] == 0 ? [0.0, 0, 1] : [1.0, 0, 0];
    // Mirror right-side transverse drives to keep the motor body outboard.
    var mirroredDrive = suffix == "YRight" && (switch drive {
      case Rack(_, _, _) | HelicalRack(_, _, _, _) | Belt(_, _, _):
        true;
      case _:
        false;
    });
    if (mirroredDrive) transverse = [for (value in transverse) -value];
    var normal = [
      direction[1] * transverse[2] - direction[2] * transverse[1],
      direction[2] * transverse[0] - direction[0] * transverse[2],
      direction[0] * transverse[1] - direction[1] * transverse[0]
    ];
    var motorId = "motor" + suffix;
    var selectedMotor = AxisMotor.of(spec.motorPart(axis.id)), reducer = spec.reducerFor(axis.id);
    var shaft = selectedMotor.shaftLength + (reducer == null ? 0 : reducer.n("length") + Gantry.MOTOR_PLATE_THICKNESS);
    function point(distance:Float):Array<Float> return [
      origin[0] + direction[0] * distance,
      origin[1] + direction[1] * distance,
      origin[2] + direction[2] * distance
    ];
    switch drive {
      case Screw(thread):
        var driveMargin = axis.id == "z" && spec.frontGuides != null ? 95.0 : railMargin;
        var ball = thread.family == machinekit.motion.LeadScrewThread.LeadScrewThreadFamily.Ball;
        // A ball screw is a rolled SFU screw with its maker's standard ends: the coupling grips the turned coupling
        // end and the fixed BK support sits on the fixed journal, whose bore it matches.
        var model =
          'SFU${Math.round(thread.screwDiameter)}${("" + Math.round(thread.lead)).padStart(2, "0")}';
        if (ball && !machinekit.motion.SfuDrawingScrew.models().contains(model))
          throw 'Ball screw $model has no published standard ends';
        var ends = ball ? machinekit.motion.SfuFamilyData.ends(model) : null;
        var unit = ball ? ScrewSupportUnit.forScrew(thread.screwDiameter, true) : null;
        if (unit != null && ends != null && unit.boreDiameter
          != ends.journalDiameter) {
          throw '${unit.designation} does not fit the $model fixed journal';
        }
        var shaftEnd = ends?.couplingDiameter ?? thread.screwDiameter;
        var couplingEnd = ends?.couplingLength ?? Math.POSITIVE_INFINITY;
        var coupling = new ShaftCoupling(selectedMotor.shaftDiameter, shaftEnd);
        // Short-shaft motors cannot bury a long sleeve inside their pilot or mounting plate; nor can it grip past the coupling end.
        if (ball) {
          var engagement = Math.min(Math.min(coupling.length / 2,
            shaft - Gantry.MOTOR_PLATE_THICKNESS - Gantry.DRIVE_CLEARANCE),
            couplingEnd);
          coupling = new ShaftCoupling(selectedMotor.shaftDiameter, shaftEnd, null, 2 * engagement);
        }
        // The support's centre and far face from the screw start, and where the race (the nut's travel) begins.
        var journalStart = ends == null ? 0.0 : ends.couplingLength + ends.threadReliefLength;
        var supportCentre = ends == null ? 0.0 : (journalStart + ends.fixedEnd) / 2;
        var supportFar = unit == null ? 0.0 : supportCentre + unit.length / 2;
        var raceStart = ends == null ? 0.0 : Math.max(ends.fixedEnd, supportFar);
        // Keep the support's far face and the race start clear of the nut at the guide's full declared overtravel,
        // without reducing usable guide travel.
        var endRoom = 0.0;
        if (unit != null && !(axis.id == "z" && spec.frontGuides != null)) {
          var bounds = GantrySupports.mountBounds(gantry.component(moving), gantry.zeroPose(moving));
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
        var start = point(-driveMargin - endRoom), face = point(-driveMargin - endRoom - shaft);
        GantrySupports.mountMotor(gantry, motorId,
          fixed,
          AxisBuilder.orient(face[0], face[1], face[2], transverse, direction),
          reducer == null ? null : reducer.n("diameter") + 2);
        var screwId = "screw" + suffix;
        var screwLength = axis.upper + 2 * driveMargin + endRoom;
        var screw = ball ? new machinekit.motion.SfuDrawingScrew(model,
          screwLength, thread.rootDiameter()) : new LeadScrew(thread,
          screwLength);
        gantry.driveScrew(axis,
          screwId,
          motorId,
          screw,
          AxisBuilder.orient(start[0], start[1], start[2], transverse, direction),
          direction,
          true,
          driverFor,
          coupling,
          reducer);
        if (unit != null) {
          // The catalogue BK support on the fixed journal; its foot is carried back to the motor mounting plate.
          var bearing = point(-driveMargin - endRoom + supportCentre);
          var bearingPose = AxisBuilder.orient(bearing[0], bearing[1], bearing[2], transverse, direction);
          var motorPlate = gantry.component(motorId + "Plate") as? GantryPlate
            ?? throw new Exception('Expected GantryPlate for "${motorId}Plate"');
          var foot = unit.connector("mount").frame.y;
          var thickness = motorPlate.height;
          var begin = point(-driveMargin - endRoom - shaft + thickness);
          var bracketLength = shaft - thickness + supportFar;
          var drop = reducer == null ? 0 : Math.max(0, reducer.n("diameter") / 2 + Gantry.DRIVE_CLEARANCE + foot);
          var bracketPose = AxisBuilder.orient(begin[0] + transverse[0] * (foot - thickness / 2 - drop),
            begin[1] + transverse[1] * (foot - thickness / 2 - drop),
            begin[2] + transverse[2] * (foot - thickness / 2 - drop),
            transverse,
            direction);
          var bracketId = screwId + "FixedBracket";
          gantry.attach(bracketId,
            new GantryPlate(gantry.drawing(bracketId), "fixed bearing bracket", unit.width, thickness, bracketLength),
            bracketPose,
            motorId + "Plate");
          if (drop > 0) {
            var riser =
              AxisBuilder.orient(bearing[0] + transverse[0] * (foot - drop / 2) - direction[0] * unit.length / 2,
              bearing[1] + transverse[1] * (foot - drop / 2) - direction[1] * unit.length / 2,
              bearing[2] + transverse[2] * (foot - drop / 2) - direction[2] * unit.length / 2,
              transverse,
              direction);
            gantry.attach(bracketId + "Riser",
              new GantryPlate(gantry.drawing(bracketId + "Riser"), "fixed bearing riser", unit.width, drop,
              unit.length),
              riser,
              bracketId);
          }
          gantry.attach(screwId + "Fixed", unit, bearingPose, bracketId);
        }
        var nut = gantry.component(screwId + "Nut") as? LeadScrewNut
          ?? throw new Exception('Expected LeadScrewNut for "${screwId}Nut"');
        var faceDistance = nut.bodyLength + nut.flangeThickness;
        var nutFace = point(faceDistance);
        var mount = new GantryNutMount(gantry.drawing(screwId + "NutMount"), nut);
        var size = mount.size;
        var localX = [
          transverse[1] * direction[2] - transverse[2] * direction[1],
          transverse[2] * direction[0] - transverse[0] * direction[2],
          transverse[0] * direction[1] - transverse[1] * direction[0]
        ];
        var centre = [
          nutFace[0] + direction[0] * GantryNutMount.THICKNESS / 2,
          nutFace[1] + direction[1] * GantryNutMount.THICKNESS / 2,
          nutFace[2] + direction[2] * GantryNutMount.THICKNESS / 2
        ];
        var radiusX = (Math.abs(localX[0])
          + Math.abs(transverse[0])) * size / 2 + Math.abs(direction[0]) * GantryNutMount.THICKNESS / 2;
        var radiusY = (Math.abs(localX[1])
          + Math.abs(transverse[1])) * size / 2 + Math.abs(direction[1]) * GantryNutMount.THICKNESS / 2;
        var supportZ = direction[2] == 0 ? gantry.zeroPose(moving).z : centre[2] - GantryNutMount.THICKNESS / 2;
        var parent = GantrySupports.supportBox(gantry, screwId + "NutSupport",
          moving,
          centre,
          radiusX,
          radiusY,
          GantryNutMount.THICKNESS,
          supportZ);
        var mountPose = AxisBuilder.orient(nutFace[0], nutFace[1], nutFace[2], transverse, direction);
        gantry.attach(screwId + "NutMount", mount, mountPose, parent);
        gantry.mountNut(screwId, screwId + "NutMount", mountPose);
      case Belt(profile, teeth, width):
        // The clamp's 20 mm jaw must stop before the idler's 60 mm plate.
        var endRoom = Math.max(0, 30 + 10 + 3 - (railMargin - gantry.axisOvertravel(axis.id)));
        var start = point(-railMargin), end = point(axis.upper + railMargin + endRoom);
        var face = [
          start[0] - normal[0] * (shaft - width),
          start[1] - normal[1] * (shaft - width),
          start[2] - normal[2] * (shaft - width)
        ];
        var motor = GantrySupports.mountMotor(gantry, motorId, fixed,
          AxisBuilder.orient(face[0], face[1], face[2], transverse, normal));
        var beltId = "belt" + suffix;
        var belt = TimingBelt.twoPulley(profile, teeth, teeth, axis.upper + 2 * railMargin + endRoom, width);
        var plane = AxisBuilder.orient(start[0], start[1], start[2], transverse, normal);
        var pulleyId = "pulley" + suffix, idlerId = "idler" + suffix;
        gantry.twoPulleyAxis({axis: axis, beltId: beltId, belt: belt,
          beltPose: plane, beltParent: fixed, motorId: motorId, pulleyId: pulleyId, pulley: new TimingPulley(profile,
          teeth,
          AxisMotor.of(motor).shaftDiameter,
          width), idlerId: idlerId, idler: new TimingPulley(profile,
          teeth,
          AxisMotor.of(motor).shaftDiameter,
          width), idlerPose: AxisBuilder.orient(end[0],
          end[1],
          end[2],
          transverse,
          normal), about: normal, strand: 0,
          travelX: 1.0, travelY: 0.0, driverForMotor: driverFor, mountIdler: () -> {
            var mount = AxisBuilder.orient(end[0] - normal[0] * 6,
              end[1] - normal[1] * 6,
              end[2] - normal[2] * 6,
              transverse,
              normal);
            var plate = new GantryPlate(gantry.drawing(idlerId + "Plate"), "idler mount", 60, 60, 6);
            var support = GantrySupports.supportMotor(gantry, idlerId + "Support", fixed, plate, mount, motor);
            gantry.attach(idlerId + "Plate", plate, mount, support);
            gantry.attach(idlerId + "Pin",
              new GantryIdlerPin(gantry.drawing(idlerId + "Pin"), AxisMotor.of(motor).shaftDiameter, width),
              AxisBuilder.orient(end[0], end[1], end[2], transverse, normal),
              idlerId + "Plate");
            return idlerId + "Pin";
          }
        });
        var strand = belt.strands()[0];
        var clampPoint = AssemblyFrames.transformPoint(plane, railMargin, strand.startY, width / 2);
        var clampId = "clamp" + suffix;
        var clampParent = GantrySupports.supportClamp(gantry, clampId + "Support",
          moving,
          [clampPoint.x, clampPoint.y, clampPoint.z],
          direction,
          transverse,
          normal,
          width);
        gantry.attach(clampId,
          new GantryBeltClamp(gantry.drawing(clampId), width, belt.thickness),
          new AssemblyFrame(clampPoint.x, clampPoint.y, clampPoint.z, plane.qx, plane.qy, plane.qz, plane.qw),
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
        var face = [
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
        var helix:Null<Float> = switch drive {
          case HelicalRack(_, _, _, angle):
            angle;
          case _:
            null;
        };
        var pinion:MachineComponent = helix == null ? new SpurGear(moduleSize,
          teeth,
          width,
          SpurGear.STANDARD_PRESSURE_ANGLE,
          0,
          0,
          selectedMotor.shaftDiameter)
          : new machinekit.transmission.HelicalPinion(new ComponentValues().setNumber("normalModule",
          moduleSize).setInteger("teeth",
          teeth).setNumber("faceWidth",
          width).setNumber("helixAngle",
          helix).setToken("hand",
          spec.catalogueRackMount ? "left" : "right").setNumber("bore",
          selectedMotor.shaftDiameter));
        var wheel = RackGeometry.pinion(pinion);
        var pinionPose = AxisBuilder.orient(origin[0], origin[1], origin[2], transverse, normal);
        if (spec.catalogueRackMount) {
          if (spec.preload == null) throw "Catalogue router mount requires its physical preload carrier";
          var host = gantry.component(moving) as? GantryPlate
            ?? throw new Exception('Expected GantryPlate for "$moving"');
          var hostPose = gantry.zeroPose(moving);
          var hostFace = axis.id == "y" ? AssemblyFrames.translation(hostPose.x - normal[0] * host.width / 2,
            hostPose.y,
            hostPose.z + host.height) : hostPose;
          machinekit.structural.RadialPinionAssembly.build(gantry,
            gantry.drawingNamespace,
            gantry.drawingNamespace + "-PINION-" + axis.id.toUpperCase() + "-CARRIER",
            "pinion" + suffix,
            motorId,
            moving,
            spec.motorPart(axis.id),
            AxisBuilder.orient(face[0], face[1], face[2], transverse, normal),
            AssemblyFrames.compose(pinionPose, AssemblyFrames.translation(0, 0, width / 2)),
            spec.preload,
            hostFace,
            axis.id == "y");
        } else {
          GantrySupports.mountMotor(gantry, motorId,
            moving,
            AxisBuilder.orient(face[0], face[1], face[2], transverse, normal),
            Math.max(wheel.diameter + 2 * moduleSize, reducer?.n("diameter") ?? 0) + 2);
        }
        // driveRack places the rack under the pinion, phases a gap to the pinion's tooth and derives the sense.
        var rackPitch = Math.PI * wheel.moduleSize;
        var rackMargin = Math.ceil(Math.max(railMargin,
          gantry.axisOvertravel(axis.id) + 2 * rackPitch) / rackPitch) * rackPitch;
        var rackTeeth = Math.ceil((axis.upper + 2 * rackMargin) / rackPitch);

        var rackPart:MachineComponent = helix == null ? new Rack(moduleSize,
          rackTeeth, width) : new machinekit.transmission.HelicalRack(new ComponentValues().setNumber("normalModule",
          moduleSize).setInteger("teeth",
          rackTeeth).setNumber("faceWidth",
          width).setNumber("helixAngle",
          helix));
        var rackMount:machinekit.assembly.RackMount;
        if (spec.catalogueRackMount) {
          if (helix == null
            || Math.abs(moduleSize - 1.5) > 1e-9) {
            throw "Router mount requires its reviewed module-1.5 catalogue rack";
          }
          var sections = Math.ceil((axis.upper
            - axis.lower + 2 * gantry.axisOvertravel(axis.id) + 4 * rackPitch) / 500);
          var run = new machinekit.transmission.GearRackRun(new ComponentValues().setInteger("sections",
            sections).setNumber("finishPinDiameter",
            6));
          rackPart = run;
          var host = axis.id == "y" ? "railPad" + suffix : fixed;
          var tube = gantry.component(fixed) as? machinekit.structural.RectTubeMember
            ?? throw new Exception('Expected RectTubeMember for "$fixed"');
          var facePoint = AssemblyFrames.transformPoint(gantry.zeroPose(fixed), 0, tube.profile.height / 2, 0);
          if (host != fixed) {
            var pad = gantry.component(host) as? GantryPlate
              ?? throw new Exception('Expected GantryPlate for "$host"');
            var top = AssemblyFrames.transformPoint(gantry.zeroPose(host), 0, 0, pad.height);
            facePoint = top;
          }
          var mountFace = AxisBuilder.orient(facePoint.x, facePoint.y, facePoint.z, [0.0, 0, 1], direction);
          // Y service comes from inside the table; X service comes
          // from the beam front, between its two rail rows.
          var serviceSide = suffix == "YRight" ? 1.0 : -1.0;
          var servicePoint = AssemblyFrames.transformPoint(gantry.zeroPose(fixed), serviceSide * tube.profile.width / 2,
            0, 0);
          var inward = AssemblyFrames.transformVector(gantry.zeroPose(fixed), -serviceSide, 0, 0);
          var serviceFace = AxisBuilder.orient(servicePoint.x,
            servicePoint.y,
            servicePoint.z,
            direction,
            [inward.x, inward.y, inward.z]);
          var built = machinekit.structural.LinearRackMount.build(gantry,
            "rackMount" + suffix,
            axis,
            direction,
            pinion,
            pinionPose,
            run,
            "rack" + suffix,
            host,
            fixed,
            mountFace,
            serviceFace);
          rackMount = built.mount;
        } else {
          var host = gantry.component(fixed), hostWidth:Float, hostHeight:Float;
          switch host {
            case p is GantryExtrusion:
              hostWidth = p.profile.size;
              hostHeight = p.profile.height;
            case p is machinekit.structural.RectTubeMember:
              hostWidth = p.profile.width;
              hostHeight = p.profile.height;
            case _:
              throw "Rack gantry requires an explicitly dimensioned structural host";
          }
          rackMount = machinekit.structural.SimpleRackMount.build(gantry,
            "rackSupport" + suffix,
            axis,
            direction,
            pinion,
            pinionPose,
            rackPart,
            fixed,
            hostWidth,
            hostHeight,
            axis.id == "z" ? (gantry.component(moving) as? GantryPlate
            ?? throw new Exception('Expected GantryPlate for "$moving"')).width / 2 + 10 : null);
        }
        gantry.rackMounts.set(fixed, rackMount);
        gantry.driveRack(axis,
          "pinion" + suffix,
          motorId,
          pinion,
          pinionPose,
          rackMount,
          "rack" + suffix,
          rackPart,
          driverFor,
          reducer,
          spec.preload);
    }
  }
}
