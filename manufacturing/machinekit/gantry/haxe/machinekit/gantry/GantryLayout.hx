package machinekit.gantry;

import cadkit.modeling.AssemblyState;
import machinekit.assembly.AxisBuilder;
import machinekit.gantry.GantryParts.GantryPlate;
import machinekit.gantry.GantryParts.GantryStiffenedPlate;
import machinekit.motion.AxisMotor;
import machinekit.motion.LinearRail;
import machinekit.motion.LinearRailBlock;
import machinekit.motion.MotorDriver;
import machinekit.motion.PowerSupply;
import machinekit.robotics.RobotFlange;
import materia.assembly.AssemblyFrames;
import materia.assembly.AssemblyRecord.AssemblyFrame;

/** Frame, rails, beam, carriages, head/flange, power supply, and cable-chain builders for `Gantry`. */
class GantryLayout {
  public static function buildStructure(gantry:Gantry,
      headDepth:Float,
      headRadius:Float):Void {
    var spec = gantry.spec;
    var axes = gantry.axes;
    var frame = spec.frameSection();
    var beam = spec.frameSection(true);
    var guide = LinearRailBlock.metric(spec.railProfile).spec;
    var guideY = spec.railProfileY == spec.railProfile ? guide : LinearRailBlock.metric(spec.railProfileY).spec;
    var flange = new RobotFlange(50);
    // The flange's rear rim must clear the column's projecting rail by 3 mm.
    var toolReach = Math.max(spec.toolReach,
      Math.max(flange.flangeDiameter / 2, headRadius) + 3 - (guide.blockHeight - guide.railHeight + 4));
    var railMargin = gantry.railMargin;
    gantry.group("Positioning gantry");
    var xGuideMargin = Math.max(Math.max(80, Math.max(frame.size / 2 + 66, 89)),
      guide.railEndMargin + guide.blockLength / 2 + 20);
    var guideOvertravel = (spec.frontGuides
      == null ? railMargin : xGuideMargin) - guide.railEndMargin - guide.blockLength / 2;
    var zDriveX = 40 + Math.max((AxisMotor.of(spec.motorPart("z")).face + 12) / 2, 30) + 12 + 3;
    if (spec.frontGuides != null) {
      zDriveX = Math.max(zDriveX,
        (spec.frontGuides.zRailSpacing + guide.railWidth + 40) / 2 + (AxisMotor.of(spec.motorPart("z")).face + 12) / 2
        + 3);
    }
    var sideRoom = Math.max(Math.max(spec.frontGuides == null ? railMargin : xGuideMargin,
      headRadius + frame.size / 2 + 3),
      zDriveX + Math.max((AxisMotor.of(spec.motorPart("z")).face + 12) / 2, 30) + frame.size / 2 + 3);
    var left = -sideRoom - spec.sideExtension - guideOvertravel;
    var right = spec.travelX + sideRoom + spec.sideExtension + guideOvertravel;
    // Keep the front crossmember ahead of the full vertical carriage sweep.
    var columnY = -(beam.size / 2 + frame.height / 2 + 40);
    var carriageFront = columnY - frame.height / 2 - guide.blockHeight - 8 - toolReach;
    var switchSpec = machinekit.motion.ProximitySwitch.catalog().get("GENERIC-INDUCTIVE-M8");
    var sensorFront = columnY
      - frame.height / 2 - guide.blockHeight - 3 - switchSpec.length - switchSpec.sensingDistance - 6;
    var flangeFront = columnY - frame.height / 2 - guide.blockHeight - 4 - toolReach
      - Math.max(flange.flangeDiameter / 2,
      headRadius);
    var front = Math.min(
      -railMargin,
      Math.min(flangeFront, Math.min(carriageFront, sensorFront)) - frame.size / 2 - 3 - guideOvertravel)
      - spec.frontExtension;
    var back = spec.travelY + railMargin;
    var frameZ = spec.travelZ + 350 + spec.frameLift + headDepth;
    var endAllowance = Math.max(frame.size / 2, AxisMotor.of(spec.motorPart("y")).shaftLength + 6);
    var up = [0.0, 0, 1], alongX = [1.0, 0, 0], alongY = [0.0, 1, 0];
    gantry.place("frameFront",
      frame.member(right - left - frame.size),
      AxisBuilder.orient(left + frame.size / 2, front, frameZ, up, alongX));
    gantry.attach("frameBack",
      frame.member(right - left - frame.size),
      AxisBuilder.orient(left + frame.size / 2, back, frameZ, up, alongX),
      "frameFront");
    for (side in [-1, 1]) {
      var name = side < 0 ? "Left" : "Right", x = side < 0 ? left : right;
      gantry.attach('frame$name',
        frame.member(back - front + 2 * endAllowance),
        AxisBuilder.orient(x, front - endAllowance, frameZ, up, alongY),
        "frameFront");
      if (!spec.tableMounted) {
        for (end in [0, 1]) {
          var id = 'post$name${end == 0 ? "Front" : "Back"}';
          gantry.attach(id,
            frame.member(frameZ - frame.height / 2),
            AxisBuilder.orient(x, end == 0 ? front : back, 0, [0.0, 1, 0], up),
            "frameFront");
        }
      }
    }
    var railYTop = frameZ + frame.height / 2 + spec.railPadHeight + guideY.railHeight;
    for (side in [-1, 1]) {
      var name = side < 0 ? "Left" : "Right", x = side < 0 ? left : right;
      if (spec.railPadHeight > 0) {
        var pad = new GantryPlate(gantry.drawing("railPadY" + name), "rail pad", frame.size,
          spec.travelY + 2 * railMargin,
          spec.railPadHeight);
        pad.setMaterial("steel");
        gantry.attach('railPadY$name',
          pad,
          AssemblyFrames.translation(x, spec.travelY / 2, frameZ + frame.height / 2),
          'frame$name');
      }
      gantry.attach('railY$name',
        LinearRail.metric(spec.railProfileY, spec.travelY + 2 * railMargin),
        AxisBuilder.orient(x, -railMargin, railYTop, up, alongY),
        'frame$name');
    }
    // One translational leader; the opposite guide is rigidly held by the beam.
    gantry.slide(axes[1],
      "railYLeft",
      "blockYLeft",
      LinearRailBlock.metric(spec.railProfileY),
      AxisBuilder.orient(left, spec.yBlockSpacing == 0 ? 0 : -spec.yBlockSpacing / 2, railYTop, up, alongY),
      {x: 0.0, y: 1.0, z: 0.0},
      spec.yBlockSpacing == 0 ? null : [AxisBuilder.orient(left, spec.yBlockSpacing / 2, railYTop, up, alongY)]);
    var feetZ = railYTop + guideY.blockHeight - guideY.railHeight;
    var footDepth = spec.yBlockSpacing == 0 ? spec.driveFootprint("y", 60) : Math.max(spec.driveFootprint("y", 60),
      spec.yBlockSpacing + guideY.blockLength);
    var footPlate = new GantryPlate(gantry.drawing("beamFoot"), "beam foot", spec.driveFootprint("y", 60), footDepth,
      spec.beamFootThickness);
    if (spec.beamFootMaterial != null) footPlate.setMaterial(spec.beamFootMaterial);
    gantry.attach("beamFootLeft", footPlate, AssemblyFrames.translation(left, 0, feetZ), "blockYLeft");
    var beamZ = feetZ + spec.beamFootThickness + beam.height / 2;
    gantry.attach("beam",
      beam.member(right - left + 2 * endAllowance),
      AxisBuilder.orient(left - endAllowance, 0, beamZ, up, alongX),
      "beamFootLeft");
    var rightFootPlate = new GantryPlate(gantry.drawing("beamFoot"), "beam foot", spec.driveFootprint("y", 60),
      footDepth,
      spec.beamFootThickness);
    if (spec.beamFootMaterial != null) rightFootPlate.setMaterial(spec.beamFootMaterial);
    gantry.attach("beamFootRight", rightFootPlate, AssemblyFrames.translation(right, 0, feetZ), "beam");
    gantry.attach("blockYRight",
      LinearRailBlock.metric(spec.railProfileY),
      AxisBuilder.orient(right, spec.yBlockSpacing == 0 ? 0 : -spec.yBlockSpacing / 2, railYTop, up, alongY),
      "beamFootRight");
    if (spec.yBlockSpacing > 0) {
      for (side in ["Left", "Right"]) {
        gantry.attach('blockY${side}Rear',
          LinearRailBlock.metric(spec.railProfileY),
          AxisBuilder.orient(side == "Left" ? left : right, spec.yBlockSpacing / 2, railYTop, up, alongY),
          'beamFoot$side');
      }
    }
    var xPlateZ:Float, columnLength:Float, zPlateY:Float, mountZero:AssemblyFrame;
    if (spec.frontGuides != null) {
      var layout = spec.frontGuides;
      if (layout.xRailSpacing > beam.height - 40) throw "X rail seats must fit the vertical beam face";
      if (layout.xBlockSpacing < guide.blockLength + 3 || layout.zBlockSpacing < guide.blockLength + 3
        || layout.zRailSpacing < guide.blockWidth + 3) {
        throw "Front guide blocks need physical separation";
      }
      var railY = -beam.size / 2 - guide.railHeight;
      var plateY = -beam.size / 2 - guide.blockHeight;
      var railLength = spec.travelX + 2 * xGuideMargin + layout.xBlockSpacing;
      for (row in 0...2) {
        var id = row == 0 ? "railX" : "railXLower", z = beamZ + (row == 0 ? 1 : -1) * layout.xRailSpacing / 2;
        gantry.attach(id,
          LinearRail.metric(spec.railProfile, railLength),
          AxisBuilder.orient(-xGuideMargin - layout.xBlockSpacing / 2, railY, z, [0.0, -1, 0], alongX),
          "beam");
      }
      var first = AxisBuilder.orient(-layout.xBlockSpacing / 2, railY, beamZ + layout.xRailSpacing / 2, [0.0, -1, 0],
        alongX);
      gantry.slide(axes[0],
        "railX",
        "blockX",
        LinearRailBlock.metric(spec.railProfile),
        first,
        {x: 1.0, y: 0.0, z: 0.0},
        [AxisBuilder.orient(layout.xBlockSpacing / 2, railY, first.z, [0.0, -1, 0], alongX)]);
      var plateWidth = Math.max(layout.xBlockSpacing + guide.blockLength + 30,
        layout.zRailSpacing + guide.blockWidth + 30);
      var guideOffset:Float = layout.zGuideOffset ?? 0;
      var lowerZ = beamZ + guideOffset;
      var upperZ = lowerZ + layout.zBlockSpacing;
      var bottom = Math.min(lowerZ - guide.blockLength / 2 - 30,
        beamZ - layout.xRailSpacing / 2 - guide.blockWidth / 2 - 30);
      var top = Math.max(beamZ + layout.xRailSpacing / 2 + guide.blockWidth / 2 + 30,
        upperZ + guide.blockLength / 2 + 30);
      gantry.attach("xCarriage",
        new GantryPlate(gantry.drawing("xCarriage"), "X carriage", plateWidth, top - bottom, layout.carriageThickness),
        AxisBuilder.orient(0, plateY, (bottom + top) / 2, [0.0, 0, 1], [0.0, -1, 0]),
        "blockX");
      for (row in 0...2) {
        for (side in 0...2) {
          if (row != 0 || side != 0) {
            var id = 'blockX${row}${side}';
            gantry.attach(id,
              LinearRailBlock.metric(spec.railProfile),
              AxisBuilder.orient((side == 0 ? -1 : 1) * layout.xBlockSpacing / 2,
              railY,
              beamZ + (row == 0 ? 1 : -1) * layout.xRailSpacing / 2,
              [0.0, -1, 0],
              alongX),
              "xCarriage");
          }
        }
      }
      var movingY = plateY - layout.carriageThickness - guide.blockHeight;
      var zRailY = movingY + guide.railHeight;
      var margin = guide.railEndMargin + guide.blockLength / 2 + 20;
      var railBottom = lowerZ - margin;
      columnLength = spec.travelZ + layout.zBlockSpacing + 2 * margin;
      var fixedBlocks:Array<AssemblyFrame> = [];
      for (side in 0...2) {
        for (row in 0...2) {
          var pose = AxisBuilder.orient((side == 0 ? -1 : 1) * layout.zRailSpacing / 2,
            zRailY,
            row == 0 ? lowerZ : upperZ,
            [0.0, 1, 0],
            up);
          var id = side == 0 && row == 0 ? "blockZ" : 'blockZ${side}${row}';
          gantry.attach(id, LinearRailBlock.metric(spec.railProfile), pose, "xCarriage");
          if (side == 0) fixedBlocks.push(pose);
        }
      }
      gantry.slideRail(axes[2],
        "xCarriage",
        "railZ",
        LinearRail.metric(spec.railProfile, columnLength),
        AxisBuilder.orient(-layout.zRailSpacing / 2, zRailY, railBottom, [0.0, 1, 0], up),
        {x: 0.0, y: 0.0, z: -1.0},
        fixedBlocks);
      var zWidth = layout.zRailSpacing + guide.railWidth + 40;
      var ribDepth = layout.zRibDepth, ribWidth = layout.zRibWidth, ribWall = layout.zRibWall;
      var zPlate:GantryPlate = (ribDepth == null || ribWidth == null
        || ribWall == null) ? new GantryPlate(gantry.drawing("zCarriage"),
        "Z carriage",
        zWidth,
        columnLength,
        layout.movingThickness) : new GantryStiffenedPlate(gantry.drawing("zCarriage"),
        zWidth,
        columnLength,
        layout.movingThickness,
        ribDepth,
        ribWidth,
        ribWall);
      gantry.attach("zCarriage",
        zPlate, AxisBuilder.orient(0, movingY, railBottom + columnLength / 2, [0.0, 0, 1], [0.0, -1, 0]), "railZ");
      gantry.attach("railZRight",
        LinearRail.metric(spec.railProfile, columnLength),
        AxisBuilder.orient(layout.zRailSpacing / 2, zRailY, railBottom, [0.0, 1, 0], up),
        "zCarriage");
      var shelfY = movingY - layout.movingThickness - 60, shelfZ = railBottom + 220;
      // Front-guide carriages expose a mounting datum on the vertical plate.
      // Router saddles mount here directly, without an open horizontal shelf.
      mountZero = AxisBuilder.orient(0, movingY - layout.movingThickness, shelfZ - flange.thickness, [0.0, 1, 0],
        [0.0, 0, -1]);
      xPlateZ = top;
      zPlateY = shelfY;
    } else {
      var railXTop = beamZ + beam.height / 2 + guide.railHeight;
      gantry.attach("railX",
        LinearRail.metric(spec.railProfile, spec.travelX + 2 * railMargin),
        AxisBuilder.orient(-railMargin, 0, railXTop, up, alongX),
        "beam");
      gantry.slide(axes[0],
        "railX",
        "blockX",
        LinearRailBlock.metric(spec.railProfile),
        AxisBuilder.orient(0, 0, railXTop, up, alongX),
        {x: 1.0, y: 0.0, z: 0.0});
      xPlateZ = railXTop + guide.blockHeight - guide.railHeight;
      // The Z column is in front of the beam, joined by the carriage's top plate.
      gantry.attach("xCarriage",
        new GantryPlate(gantry.drawing("xCarriage"), "X carriage", spec.driveFootprint("x", 80), -columnY + 80, 12),
        AssemblyFrames.translation(0, columnY / 2, xPlateZ),
        "blockX");
      columnLength = spec.travelZ + 2 * railMargin;
      gantry.attach("zColumn",
        frame.member(columnLength),
        AxisBuilder.orient(0, columnY, xPlateZ - columnLength, [0.0, 1, 0], up),
        "xCarriage");
      var railZFace = columnY - frame.height / 2 - guide.railHeight;
      gantry.attach("railZ",
        LinearRail.metric(spec.railProfile, columnLength),
        AxisBuilder.orient(0, railZFace, xPlateZ, [0.0, -1, 0], [0.0, 0, -1]),
        "zColumn");
      gantry.slide(axes[2],
        "railZ",
        "blockZ",
        LinearRailBlock.metric(spec.railProfile),
        AxisBuilder.orient(0, railZFace, xPlateZ - railMargin, [0.0, -1, 0], [0.0, 0, -1]),
        {x: 0.0, y: 0.0, z: -1.0});
      zPlateY = railZFace - (guide.blockHeight - guide.railHeight) - 4;
      var carriageHeight = 100.0;
      // Retain 3 mm of plate above the upper guide-block mounting row.
      var carriageDrop = carriageHeight - guide.blockHoleSpacingAlong / 2 - 3;
      gantry.attach("zCarriage",
        new GantryPlate(gantry.drawing("zCarriage"), "Z carriage", spec.driveFootprint("z", 80), 8 + toolReach,
        carriageHeight),
        AssemblyFrames.translation(0, zPlateY - toolReach / 2, xPlateZ - railMargin - carriageDrop),
        "blockZ");
      mountZero = AxisBuilder.orient(0,
        zPlateY - toolReach,
        xPlateZ - railMargin - carriageDrop - flange.thickness,
        [0.0, 1, 0],
        [0.0, 0, -1]);
    }
    var head = gantry.head;
    if (spec.frontGuides == null) gantry.attach("flange", flange, mountZero, "zCarriage");
    else if (head != null) throw "Front-guide output requires a plate-mounted tool";
    if (head == null) {
      gantry.flangeZero = mountZero;
      if (spec.frontGuides == null) {
        gantry.exposeConnector("toolFlange", "flange", "face");
      }
      else {
        gantry.seatAt("zCarriage", "toolMount", mountZero);
        gantry.exposeConnector("toolFlange", "zCarriage", "toolMount");
      }
    } else {
      gantry.include("head", head);
      gantry.addMate("head-mount", "fixed", "flange", "face", "head/mount", "mount");
      gantry.exposeConnector("toolFlange", "head/outputFlange", "face");
      var state = new AssemblyState(gantry.definition());
      gantry.headMountZero = state.worldPose("head/mount");
      gantry.flangeZero = state.worldPose("head/outputFlange");
    }
    var power = GantryDrives.axisPower(gantry), headRegen = head?.regenerativePower ?? 0.0;
    var sourceAmps = new machinekit.power.DcCurrent(Math.max(20,
      1.1 * (power.peak + 2 * headRegen) / spec.supplyVoltage.volts()));
    var requestedCurrent = spec.supplyCurrent;
    if (requestedCurrent != null) sourceAmps = requestedCurrent;
    if (!Math.isFinite(sourceAmps.amps()) || sourceAmps.amps()
      <= 0) {
      throw 'Invalid gantry source current ${sourceAmps.amps()}, request ${requestedCurrent}, peak ${power.peak}';
    }
    gantry.attach("powerSupply",
      new PowerSupply(spec.supplyVoltage,
      sourceAmps,
      (spec.dualY ? 4 : 3) + (head?.rotaryJoints?.length ?? 0),
      120,
      60,
      30,
      headRegen + power.regeneration),
      AssemblyFrames.translation(left - 180, front, 30),
      "frameFront");
    GantryDrives.buildDrive(gantry, axes[1], spec.driveY, "YLeft", "frameLeft", "beamFootLeft",
      [left - 70, 0.0, feetZ + 6], alongY);
    if (spec.dualY) {
      GantryDrives.buildDrive(gantry,
        axes[1],
        spec.driveY,
        "YRight",
        "frameRight",
        "beamFootRight",
        [right + 70, 0.0, feetZ + 6],
        alongY);
    }
    GantryDrives.buildDrive(gantry, axes[0],
      spec.driveX,
      "X",
      "beam",
      "xCarriage",
      [0.0, 70, spec.frontGuides == null ? xPlateZ + 6 : beamZ + 150],
      alongX);
    // Belt endpoints fit the column's full length; the clamp remains on the
    // carriage's upper edge. The screw nut and rack pinion sit 40 mm lower.
    var zDriveDrop = switch spec.driveZ {
      case Belt(_, _, _):
        0.0;
      case _:
        40.0;
    };
    // Leave the corner bracket's 12 mm arm outside the 80 mm carriage.
    GantryDrives.buildDrive(gantry, axes[2],
      spec.driveZ,
      "Z",
      spec.frontGuides == null ? "zColumn" : "xCarriage",
      "zCarriage",
      [zDriveX, zPlateY, xPlateZ - railMargin - zDriveDrop],
      [0.0, 0, -1]);
    if (head != null) {
      var drivers:Array<String> = [];
      for (joint in head.rotaryJoints) {
        var id = joint.id + "HeadDriver";
        gantry.attach(id,
          new MotorDriver("GENERIC-SERVO-AMP", head.driverPhaseCurrent),
          AssemblyFrames.translation(-railMargin - 180, -railMargin - 130 - 125 * gantry.driverIndex, 30),
          "frameFront");
        gantry.driverIndex++;
        gantry.connectPorts(id + "-power", "powerSupply", 'power${gantry.driverIndex}', id, "power");
        drivers.push(id);
      }
      head.bindDrives(gantry, "head", drivers);
    }
    GantrySwitches.buildSwitches(gantry, axes[1], "YLeft", "frameLeft", "beamFootLeft", 0, -1, alongY);
    if (spec.dualY) {
      GantrySwitches.buildSwitches(gantry, axes[1], "YRight", "frameRight", "beamFootRight", 0, 1,
        alongY);
    }
    GantrySwitches.buildSwitches(gantry, axes[0], "X", "beam", "xCarriage", 1, -1, alongX);
    GantrySwitches.buildSwitches(gantry, axes[2], "Z", spec.frontGuides == null ? "zColumn" : "xCarriage",
      "zCarriage", 0, -1, [0.0, 0, -1]);
    gantry.homeAfter("x", ["z"]);
    gantry.homeAfter("y", ["z"]);
    if (spec.cableChain != null) buildCableChains(gantry);
  }

  public static function buildCableChains(gantry:Gantry):Void {
    var spec = gantry.spec;
    var cableChain = spec.cableChain;
    if (cableChain == null) return;
    for (axis in ["y", "x"]) {
      var travel = axis == "y" ? spec.travelY : spec.travelX,
        carrier = axis == "y" ? "beam" : "xCarriage",
        fixed = axis == "y" ? "frameLeft" : "beam";
      var start = gantry.zeroPose(carrier), r = cableChain.n("bendRadius"), direction = gantry.axisDirection(axis);
      var offset = axis == "x" ? spec.cableChainOffsetX : spec.cableChainOffsetY;
      var origin = [
        start.x + offset.x + direction[0] * travel / 2,
        start.y + offset.y + direction[1] * travel / 2,
        start.z + offset.z - 2 * r
      ];
      var pose = AxisBuilder.orient(origin[0], origin[1], origin[2], direction, [0.0, 0, 1]);
      var room = gantry.axisOvertravel(axis);
      var member = "cableChain" + axis.toUpperCase(),
        values = cableChain.values().setNumber("travel",
          travel + 2 * room);
      var chain = new machinekit.motion.CableChain(values);
      var routed = new GantryCableChain(chain, fixed, carrier, axis, room);
      gantry.addMemberConnector(fixed,
        routed.endConnector,
        AssemblyFrames.compose(AssemblyFrames.inverse(gantry.zeroPose(fixed)), pose));
      gantry.addMemberConnector(carrier,
        routed.endConnector,
        AssemblyFrames.compose(AssemblyFrames.inverse(start), AssemblyFrames.compose(pose, chain.movingFrame(room))));
      gantry.attach(member, routed, pose, fixed);
      gantry.cableChainBindings.push({
        axis: axis,
        member: member,
        carrier: carrier,
        pose: pose,
        chain: chain,
        travel: travel,
        positionOffset: room
      });
    }
  }
}
