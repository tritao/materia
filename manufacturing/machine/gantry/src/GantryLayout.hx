package materia.machine.gantry;

import materia.assembly.AssemblyFrames;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.cad.modeling.AssemblyState;
import materia.machine.assembly.AxisBuilder;
import materia.machine.gantry.GantryParts.GantryPlate;
import materia.machine.gantry.GantryParts.GantryStiffenedPlate;
import materia.machine.motion.AxisMotor;
import materia.machine.motion.LinearRail;
import materia.machine.motion.LinearRailBlock;
import materia.machine.motion.MotorDriver;
import materia.machine.motion.PowerSupply;
import materia.machine.robotics.RobotFlange;

/** Frame, rails, beam, carriages, head/flange, power supply, and cable-chain builders for `Gantry`. */
class GantryLayout {
  public static function buildStructure(gantry:Gantry,
      headDepth:Float,
      headRadius:Float):Void {
    final spec = gantry.spec;
    final axes = gantry.axes;
    final frame = spec.frameSection();
    final beam = spec.frameSection(true);
    final guide = LinearRailBlock.metric(spec.railProfile).spec;
    final guideY = spec.railProfileY == spec.railProfile ? guide : LinearRailBlock.metric(spec.railProfileY).spec;
    final flange = RobotFlange(50);
    // The flange's rear rim must clear the column's projecting rail by 3 mm.
    final toolReach = Math.max(spec.toolReach,
      Math.max(flange.flangeDiameter / 2, headRadius) + 3 - (guide.blockHeight - guide.railHeight + 4));
    final railMargin = gantry.railMargin;
    gantry.group("Positioning gantry");
    final xGuideMargin = Math.max(Math.max(80, Math.max(frame.size / 2 + 66, 89)),
      guide.railEndMargin + guide.blockLength / 2 + 20);
    final guideOvertravel = (spec.frontGuides
      == null ? railMargin : xGuideMargin) - guide.railEndMargin - guide.blockLength / 2;
    var zDriveX = 40 + Math.max((AxisMotor.of(spec.motorPart("z")).face + 12) / 2, 30) + 12 + 3;
    if (spec.frontGuides != null) {
      zDriveX = Math.max(zDriveX,
        (spec.frontGuides.zRailSpacing + guide.railWidth + 40) / 2 + (AxisMotor.of(spec.motorPart("z")).face + 12) / 2
        + 3);
    }
    final sideRoom = Math.max(Math.max(spec.frontGuides == null ? railMargin : xGuideMargin,
      headRadius + frame.size / 2 + 3),
      zDriveX + Math.max((AxisMotor.of(spec.motorPart("z")).face + 12) / 2, 30) + frame.size / 2 + 3);
    final left = -sideRoom - spec.sideExtension - guideOvertravel;
    final right = spec.travelX + sideRoom + spec.sideExtension + guideOvertravel;
    // Keep the front crossmember ahead of the full vertical carriage sweep.
    final columnY = -(beam.size / 2 + frame.height / 2 + 40);
    final carriageFront = columnY - frame.height / 2 - guide.blockHeight - 8 - toolReach;
    final switchSpec = materia.machine.motion.ProximitySwitch.catalog().get("GENERIC-INDUCTIVE-M8");
    final sensorFront = columnY
      - frame.height / 2 - guide.blockHeight - 3 - switchSpec.length - switchSpec.sensingDistance - 6;
    final flangeFront = columnY - frame.height / 2 - guide.blockHeight - 4 - toolReach
      - Math.max(flange.flangeDiameter / 2,
      headRadius);
    final front = Math.min(
      -railMargin,
      Math.min(flangeFront, Math.min(carriageFront, sensorFront)) - frame.size / 2 - 3 - guideOvertravel)
      - spec.frontExtension;
    final back = spec.travelY + railMargin;
    final frameZ = spec.travelZ + 350 + spec.frameLift + headDepth;
    final endAllowance = Math.max(frame.size / 2, AxisMotor.of(spec.motorPart("y")).shaftLength + 6);
    final up = [0.0, 0, 1];
    final alongX = [1.0, 0, 0];
    final alongY = [0.0, 1, 0];
    gantry.place("frameFront",
      frame.member(right - left - frame.size),
      AxisBuilder.orient(left + frame.size / 2, front, frameZ, up, alongX));
    gantry.attach("frameBack",
      frame.member(right - left - frame.size),
      AxisBuilder.orient(left + frame.size / 2, back, frameZ, up, alongX),
      "frameFront");
    for (side in [-1, 1]) {
      final name = side < 0 ? "Left" : "Right";
      final x = side < 0 ? left : right;
      gantry.attach('frame$name',
        frame.member(back - front + 2 * endAllowance),
        AxisBuilder.orient(x, front - endAllowance, frameZ, up, alongY),
        "frameFront");
      if (!spec.tableMounted) {
        for (end in [0, 1]) {
          final id = 'post$name${end == 0 ? "Front" : "Back"}';
          gantry.attach(id,
            frame.member(frameZ - frame.height / 2),
            AxisBuilder.orient(x, end == 0 ? front : back, 0, [0.0, 1, 0], up),
            "frameFront");
        }
      }
    }
    final railYTop = frameZ + frame.height / 2 + spec.railPadHeight + guideY.railHeight;
    for (side in [-1, 1]) {
      final name = side < 0 ? "Left" : "Right";
      final x = side < 0 ? left : right;
      if (spec.railPadHeight > 0) {
        final pad = GantryPlate(gantry.drawing("railPadY" + name), "rail pad", frame.size,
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
      spec.yBlockSpacing == 0 ? null : {
        additionalBlockPoses: [AxisBuilder.orient(left, spec.yBlockSpacing / 2, railYTop, up, alongY)]
      });
    final feetZ = railYTop + guideY.blockHeight - guideY.railHeight;
    final footDepth = spec.yBlockSpacing == 0 ? spec.driveFootprint("y", 60) : Math.max(spec.driveFootprint("y", 60),
      spec.yBlockSpacing + guideY.blockLength);
    final footPlate = GantryPlate(gantry.drawing("beamFoot"), "beam foot", spec.driveFootprint("y", 60), footDepth,
      spec.beamFootThickness);
    if (spec.beamFootMaterial != null) footPlate.setMaterial(spec.beamFootMaterial);
    gantry.attach("beamFootLeft", footPlate, AssemblyFrames.translation(left, 0, feetZ), "blockYLeft");
    final beamZ = feetZ + spec.beamFootThickness + beam.height / 2;
    gantry.attach("beam",
      beam.member(right - left + 2 * endAllowance),
      AxisBuilder.orient(left - endAllowance, 0, beamZ, up, alongX),
      "beamFootLeft");
    final rightFootPlate = GantryPlate(gantry.drawing("beamFoot"), "beam foot", spec.driveFootprint("y", 60),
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
    var xPlateZ:Float;
    var columnLength:Float;
    var zPlateY:Float;
    var mountZero:AssemblyFrame;
    if (spec.frontGuides != null) {
      final layout = spec.frontGuides;
      if (layout.xRailSpacing > beam.height - 40) throw "X rail seats must fit the vertical beam face";
      if (layout.xBlockSpacing < guide.blockLength + 3 || layout.zBlockSpacing < guide.blockLength + 3
        || layout.zRailSpacing < guide.blockWidth + 3) {
        throw "Front guide blocks need physical separation";
      }
      final railY = -beam.size / 2 - guide.railHeight;
      final plateY = -beam.size / 2 - guide.blockHeight;
      final railLength = spec.travelX + 2 * xGuideMargin + layout.xBlockSpacing;
      for (row in 0...2) {
        final id = row == 0 ? "railX" : "railXLower";
        final z = beamZ + (row == 0 ? 1 : -1) * layout.xRailSpacing / 2;
        gantry.attach(id,
          LinearRail.metric(spec.railProfile, railLength),
          AxisBuilder.orient(-xGuideMargin - layout.xBlockSpacing / 2, railY, z, [0.0, -1, 0], alongX),
          "beam");
      }
      final first = AxisBuilder.orient(-layout.xBlockSpacing / 2, railY, beamZ + layout.xRailSpacing / 2, [0.0, -1, 0],
        alongX);
      gantry.slide(axes[0],
        "railX",
        "blockX",
        LinearRailBlock.metric(spec.railProfile),
        first,
        {x: 1.0, y: 0.0, z: 0.0},
        {additionalBlockPoses: [AxisBuilder.orient(layout.xBlockSpacing / 2, railY, first.z, [0.0, -1, 0], alongX)]});
      final plateWidth = Math.max(layout.xBlockSpacing + guide.blockLength + 30,
        layout.zRailSpacing + guide.blockWidth + 30);
      final guideOffset:Float = layout.zGuideOffset ?? 0;
      final lowerZ = beamZ + guideOffset;
      final upperZ = lowerZ + layout.zBlockSpacing;
      final bottom = Math.min(lowerZ - guide.blockLength / 2 - 30,
        beamZ - layout.xRailSpacing / 2 - guide.blockWidth / 2 - 30);
      final top = Math.max(beamZ + layout.xRailSpacing / 2 + guide.blockWidth / 2 + 30,
        upperZ + guide.blockLength / 2 + 30);
      gantry.attach("xCarriage",
        GantryPlate(gantry.drawing("xCarriage"), "X carriage", plateWidth, top - bottom, layout.carriageThickness),
        AxisBuilder.orient(0, plateY, (bottom + top) / 2, [0.0, 0, 1], [0.0, -1, 0]),
        "blockX");
      for (row in 0...2) {
        for (side in 0...2) {
          if (row != 0 || side != 0) {
            final id = 'blockX${row}${side}';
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
      final movingY = plateY - layout.carriageThickness - guide.blockHeight;
      final zRailY = movingY + guide.railHeight;
      final margin = guide.railEndMargin + guide.blockLength / 2 + 20;
      final railBottom = lowerZ - margin;
      columnLength = spec.travelZ + layout.zBlockSpacing + 2 * margin;
      final fixedBlocks:Array<AssemblyFrame> = [];
      for (side in 0...2) {
        for (row in 0...2) {
          final pose = AxisBuilder.orient((side == 0 ? -1 : 1) * layout.zRailSpacing / 2,
            zRailY,
            row == 0 ? lowerZ : upperZ,
            [0.0, 1, 0],
            up);
          final id = side == 0 && row == 0 ? "blockZ" : 'blockZ${side}${row}';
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
      final zWidth = layout.zRailSpacing + guide.railWidth + 40;
      final ribDepth = layout.zRibDepth;
      final ribWidth = layout.zRibWidth;
      final ribWall = layout.zRibWall;
      final zPlate:GantryPlate = (ribDepth == null || ribWidth == null
        || ribWall == null) ? GantryPlate(gantry.drawing("zCarriage"),
        "Z carriage",
        zWidth,
        columnLength,
        layout.movingThickness) : GantryStiffenedPlate(gantry.drawing("zCarriage"),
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
      final shelfY = movingY - layout.movingThickness - 60;
      final shelfZ = railBottom + 220;
      // Front-guide carriages expose a mounting datum on the vertical plate.
      // Router saddles mount here directly, without an open horizontal shelf.
      mountZero = AxisBuilder.orient(0, movingY - layout.movingThickness, shelfZ - flange.thickness, [0.0, 1, 0],
        [0.0, 0, -1]);
      xPlateZ = top;
      zPlateY = shelfY;
    } else {
      final railXTop = beamZ + beam.height / 2 + guide.railHeight;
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
        GantryPlate(gantry.drawing("xCarriage"), "X carriage", spec.driveFootprint("x", 80), -columnY + 80, 12),
        AssemblyFrames.translation(0, columnY / 2, xPlateZ),
        "blockX");
      columnLength = spec.travelZ + 2 * railMargin;
      gantry.attach("zColumn",
        frame.member(columnLength),
        AxisBuilder.orient(0, columnY, xPlateZ - columnLength, [0.0, 1, 0], up),
        "xCarriage");
      final railZFace = columnY - frame.height / 2 - guide.railHeight;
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
      final carriageHeight = 100.0;
      // Retain 3 mm of plate above the upper guide-block mounting row.
      final carriageDrop = carriageHeight - guide.blockHoleSpacingAlong / 2 - 3;
      gantry.attach("zCarriage",
        GantryPlate(gantry.drawing("zCarriage"), "Z carriage", spec.driveFootprint("z", 80), 8 + toolReach,
        carriageHeight),
        AssemblyFrames.translation(0, zPlateY - toolReach / 2, xPlateZ - railMargin - carriageDrop),
        "blockZ");
      mountZero = AxisBuilder.orient(0,
        zPlateY - toolReach,
        xPlateZ - railMargin - carriageDrop - flange.thickness,
        [0.0, 1, 0],
        [0.0, 0, -1]);
    }
    final head = gantry.head;
    if (spec.frontGuides == null) gantry.attach("flange", flange, mountZero, "zCarriage");
    else if (head != null) throw "Front-guide output requires a plate-mounted tool";
    if (head == null) {
      gantry.setFlangeZero(mountZero);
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
      final state = AssemblyState(gantry.definition());
      gantry.headMountZero = state.worldPose("head/mount");
      gantry.setFlangeZero(state.worldPose("head/outputFlange"));
    }
    final power = GantryDrives.axisPower(gantry);
    final headRegen = head?.regenerativePower ?? 0.0;
    var sourceAmps = materia.machine.control.power.DcCurrent(Math.max(20,
      1.1 * (power.peak + 2 * headRegen) / spec.supplyVoltage.volts()));
    final requestedCurrent = spec.supplyCurrent;
    if (requestedCurrent != null) sourceAmps = requestedCurrent;
    if (!Math.isFinite(sourceAmps.amps()) || sourceAmps.amps()
      <= 0) {
      throw 'Invalid gantry source current ${sourceAmps.amps()}, request ${requestedCurrent}, peak ${power.peak}';
    }
    gantry.attach("powerSupply",
      PowerSupply(spec.supplyVoltage,
      sourceAmps,
      (spec.dualY ? 4 : 3) + (head?.rotaryJoints?.length ?? 0),
      120,
      60,
      30,
      headRegen + power.regeneration),
      AssemblyFrames.translation(left - 180, front, 30),
      "frameFront");
    GantryDrives.buildDrive(gantry, axes[1], spec.driveY, {
      suffix: "YLeft",
      fixed: "frameLeft",
      moving: "beamFootLeft",
      origin: [left - 70, 0.0, feetZ + 6],
      direction: alongY
    });
    if (spec.dualY) {
      GantryDrives.buildDrive(gantry,
        axes[1],
        spec.driveY,
        {
          suffix: "YRight",
          fixed: "frameRight",
          moving: "beamFootRight",
          origin: [right + 70, 0.0, feetZ + 6],
          direction: alongY
        });
    }
    GantryDrives.buildDrive(gantry, axes[0],
      spec.driveX,
      {
        suffix: "X",
        fixed: "beam",
        moving: "xCarriage",
        origin: [0.0, 70, spec.frontGuides == null ? xPlateZ + 6 : beamZ + 150],
        direction: alongX
      });
    // Belt endpoints fit the column's full length; the clamp remains on the
    // carriage's upper edge. The screw nut and rack pinion sit 40 mm lower.
    final zDriveDrop = switch spec.driveZ {
      case Belt(_, _, _):
        0.0;
      case _:
        40.0;
    };
    // Leave the corner bracket's 12 mm arm outside the 80 mm carriage.
    GantryDrives.buildDrive(gantry, axes[2],
      spec.driveZ,
      {
        suffix: "Z",
        fixed: spec.frontGuides == null ? "zColumn" : "xCarriage",
        moving: "zCarriage",
        origin: [zDriveX, zPlateY, xPlateZ - railMargin - zDriveDrop],
        direction: [0.0, 0, -1]
      });
    if (head != null) {
      final drivers:Array<String> = [];
      for (joint in head.rotaryJoints) {
        final id = joint.id + "HeadDriver";
        gantry.attach(id,
          MotorDriver("GENERIC-SERVO-AMP", head.driverPhaseCurrent),
          AssemblyFrames.translation(-railMargin - 180, -railMargin - 130 - 125 * gantry.driverIndex, 30),
          "frameFront");
        gantry.driverIndex++;
        gantry.connectPorts(id + "-power", "powerSupply", 'power${gantry.driverIndex}', id, "power");
        drivers.push(id);
      }
      head.bindDrives(gantry, "head", drivers);
    }
    GantrySwitches.buildSwitches(gantry, axes[1], {
      suffix: "YLeft",
      fixed: "frameLeft",
      moving: "beamFootLeft",
      outboardAxis: 0,
      sign: -1,
      direction: alongY
    });
    if (spec.dualY) {
      GantrySwitches.buildSwitches(gantry, axes[1], {
        suffix: "YRight",
        fixed: "frameRight",
        moving: "beamFootRight",
        outboardAxis: 0,
        sign: 1,
        direction: alongY
      });
    }
    GantrySwitches.buildSwitches(gantry, axes[0], {
      suffix: "X",
      fixed: "beam",
      moving: "xCarriage",
      outboardAxis: 1,
      sign: -1,
      direction: alongX
    });
    GantrySwitches.buildSwitches(gantry, axes[2], {
      suffix: "Z",
      fixed: spec.frontGuides == null ? "zColumn" : "xCarriage",
      moving: "zCarriage",
      outboardAxis: 0,
      sign: -1,
      direction: [0.0, 0, -1]
    });
    gantry.homeAfter("x", ["z"]);
    gantry.homeAfter("y", ["z"]);
    if (spec.cableChain != null) buildCableChains(gantry);
  }

  public static function buildCableChains(gantry:Gantry):Void {
    final spec = gantry.spec;
    final cableChain = spec.cableChain;
    if (cableChain == null) return;
    for (axis in ["y", "x"]) {
      final travel = axis == "y" ? spec.travelY : spec.travelX;
      final carrier = axis == "y" ? "beam" : "xCarriage";
      final fixed = axis == "y" ? "frameLeft" : "beam";
      final start = gantry.zeroPose(carrier);
      final r = cableChain.n("bendRadius");
      final direction = gantry.axisDirection(axis);
      final offset = axis == "x" ? spec.cableChainOffsetX : spec.cableChainOffsetY;
      final origin = [
        start.x + offset.x + direction[0] * travel / 2,
        start.y + offset.y + direction[1] * travel / 2,
        start.z + offset.z - 2 * r
      ];
      final pose = AxisBuilder.orient(origin[0], origin[1], origin[2], direction, [0.0, 0, 1]);
      final room = gantry.axisOvertravel(axis);
      final member = "cableChain" + axis.toUpperCase();
      final values = cableChain.values().setNumber("travel",
        travel + 2 * room);
      final chain = materia.machine.motion.CableChain(values);
      final routed = GantryCableChain(chain, fixed, carrier, axis, room);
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
