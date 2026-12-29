import DrillTapTooling.DrillTapToolPart;
import materia.assembly.AssemblyFrames as F;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.cad.modeling.Part;
import materia.machine.assembly.MachineAssembly;
import materia.machine.assembly.PosedParts;
import materia.machine.component.MachineComponent;
import materia.machine.control.power.AcMains.AcMainsSystem;
import materia.machine.milling.MillCapacityLayout;
import materia.machine.milling.MillDirectSpindle;
import materia.machine.milling.MillDrawbarLayout;
import materia.machine.milling.MillDriveCabinet;
import materia.machine.milling.MillGuidedXDrive;
import materia.machine.milling.MillGuidedYDrive;
import materia.machine.milling.MillIndexer;
import materia.machine.milling.MillPanel;
import materia.machine.milling.MillSpindleServo;
import materia.machine.milling.MillSupportedScrewDrive;
import materia.machine.milling.MillToolTurret;
import materia.machine.milling.MillZAxis;
import materia.machine.milling.MillZCounterbalance;
import materia.machine.milling.MillingComponents;

/** DT2 checks for the drill-tap configuration: the capacity study's poses, guide margins, swept envelopes, service
 * access and persistence with the 4th axis and Op 1 bar on the table, then every housing feature with its real tools.
 */
class DrillTapStudy {
  static var assertions = 0;
  /** Op 2 draw bolt through the bore stack and its washer on the rear-cavity ceiling. */
  static inline final DRAW_BOLT:Float = 12;
  static inline final DRAW_WASHER:Float = 50;
  /** The cabinet's DC bus: the three axes' simultaneous peak, and the shunt for their braking. */
  static inline final SUPPLY_AMPS:Float = 80;
  static inline final SHUNT_WATTS:Float = 20000;

  static function check(ok:Bool, label:String):Void {
    assertions++;
    if (!ok) throw label;
  }

  static function carried(id:String):Bool return id.startsWith("fourthAxis/") || id == "workpiece";

  public static function work():MillCapacityStudy.CapacityWork
    return {
      carried: carried,
      tooling: ["tool", "holder"],
      exact: [for (rider in MillGuidedYDrive.riders()) for (on in ["xyStage/screwY", "frame/base/casting"])
        {moving: "xyStage/" + rider, on: on}]
    };

  /** The capacity mill with the 4th axis on its table slot and the Op 1 bar between chuck and tailstock. */
  public static function build(l:DrillTapLayout):MachineAssembly {
    final a = MillCapacityStudy.build(l.capacity, false, stage -> {
      MillGuidedXDrive.install(stage, l.xDrive);
      MillGuidedYDrive.install(stage, l.yDrive, l.capacity.frame.front, l.capacity.frame.baseHeight);
    });
    a.include("fourthAxis", MillIndexer(l.indexer.values(), l.tailstockSpan, true, ReferenceHousing.BAR / 2));
    a.addMemberConnector("xyStage/table", "fourthAxisSeat", F.axial(l.faceplateX, l.axisY, l.capacity.tableThickness));
    a.addMate("fourth-axis-on-table", Fixed, "xyStage/table", "fourthAxisSeat", "fourthAxis/body", "mount");
    final bar = ReferenceHousing.BAR;
    a.addComponent("workpiece", MillPanel(ReferenceHousing.BAR_LENGTH, bar, bar, "aluminium 6061"));
    a.addMemberConnector("fourthAxis/chuck", "barSeat", F.axial(l.op1Along, 0, -bar / 2));
    a.addMate("bar-in-chuck", Fixed, "fourthAxis/chuck", "barSeat", "workpiece", "mount");
    // Turret on the column side, its pocket plane at the top of the working stroke; the tools park in pockets 1-13.
    final turret = MillToolTurret(l.turret);
    final column = requirePose(a.solvedPoses(), "frame/column/casting");
    a.include("turret", turret);
    a.addMemberConnector("frame/column/casting", "turretSeat", F.compose(F.inverse(column),
      F.axial(l.turretPivotX, l.capacity.spindleY + l.turretPivotY, l.capacity.tableTop + l.capacity.noseMax)));
    a.addMate("turret-on-column", Fixed, "frame/column/casting", "turretSeat", "turret/bracket", "mount");
    var k = 1;
    for (tool in l.tooling.tools) {
      final id = 'turretTool${tool.id}';
      a.addComponent(id, DrillTapToolPart.of(tool));
      a.addMate('$id-in-pocket', Fixed, "turret/disc", 'pocket${k++}', id, "gauge");
    }
    installDrives(l, a);
    installCounterbalance(a);
    return a;
  }

  /** The axis servos as drive records (DT8): EL7-EC amplifiers in the cabinet on the floor, each servo turning its screw
   * and read by its own encoder, and the rotary's servo turning A through its worm. The amplifier's limit is what the motor's peak torque takes; the bus is the rectified
   * line of the 230 V three-phase the 220 V-class drives take. The spindle waits for DT11's named motor and drive. */
  static function requirePose(poses:Map<String, AssemblyFrame>, id:String):AssemblyFrame {
    final pose = poses.get(id);
    if (pose == null) throw 'Missing solved pose $id';
    return pose;
  }

  static function requirePart(parts:Map<String, MachineComponent>, id:String):MachineComponent {
    final part = parts.get(id);
    if (part == null) throw 'Missing component $id';
    return part;
  }

  static function installDrives(_l:DrillTapLayout, a:MachineAssembly):Void {
    final servos:Array<{id:String, motor:String, joint:String, ?gearbox:String}> = [
      {id: "servoX", motor: "xyStage/motorX", joint: "xyStage/screwX-turn"},
      {id: "servoY", motor: "xyStage/motorY", joint: "xyStage/screwY-turn"},
      {id: "servoZ", motor: "zAxis/motor", joint: "zAxis/screw-turn"},
      // The rotary's own servo turns A through its worm.
      {id: "servoA", motor: "fourthAxis/body", joint: "fourthAxis/A", gearbox: "fourthAxis/worm"}
    ];
    final members = a.components();
    final amplifiers:Array<MillDriveCabinet.MillAmplifier> = [for (s in servos) {
      final drive = members.filter(row -> row.id == s.motor)[0].component.motorDrive();
      if (drive == null) throw 'Missing motor drive ${s.motor}';
      final motor = cast(drive, materia.machine.motion.ServoMotor);
      final winding = motor.electricalRating();
      if (winding == null) throw '${s.motor} has no published winding';
      final w:materia.machine.motion.ServoElectricalRating = winding;
      {
        id: s.id + "Amplifier", designation: DrillTapLayout.AMPLIFIER,
        current: materia.machine.control.power.PhaseRmsCurrent(motor.rating.peakTorque / w.torqueConstant)
      };
    }];
    final mains = materia.machine.control.power.AcMains(ThreePhase, materia.machine.control.power.AcRmsVoltage(230),
      50);
    final cabinet = MillDriveCabinet(mains, materia.machine.control.power.DcCurrent(SUPPLY_AMPS), SHUNT_WATTS,
      amplifiers,
      DrillTapLayout.cabinetValues());
    a.include("cabinet", cabinet);
    final base = requirePose(a.solvedPoses(), "frame/base/casting");
    a.addMemberConnector("frame/base/casting", "cabinetSeat", F.compose(F.inverse(base), DrillTapLayout.cabinetPose()));
    a.addMate("cabinet-on-floor", Fixed, "frame/base/casting", "cabinetSeat", "cabinet/body", "mount");
    a.exposePort("mains", "cabinet/supply", "mains");
    for (s in servos) {
      a.addMotor(s.id, s.joint, s.motor, 'cabinet/${s.id}Amplifier', 0.5, {gearbox: s.gearbox});
      // The axes read their servos' own encoders; the rotary's sits behind the worm, in the bought unit.
      if (s.gearbox == null) a.addEncoder(s.id + "Encoder", s.joint, s.motor, s.id);
    }
  }

  /** The Z counterbalance's air (DT3): shop air through the service unit on the cabinet's outer side wall, a precision
   * relieving regulator set so the two cylinders' rod sides carry the moving Z mass, and a tee to both barrels. The
   * cylinders are counterbalances on Z, so the Z servo holds only what the regulator's 1 kPa setting step leaves. */
  static function installCounterbalance(a:MachineAssembly):Void {
    final lifted = MillAxisSizing.movingMass(a, "zAxis/blockLeftLower");
    final barrel = cast(a.components().filter(row -> row.id
      == "zAxis/counterbalanceBarrel1")[0].component, MillZCounterbalance);
    final setting = Math.round(lifted * 9.80665 / (2 * barrel.liftArea() * 1e-6) / 1000) * 1000.0;
    // The panel parts stand off the cabinet's +X side (away from the shell), their bottoms at the given heights.
    final side = DrillTapLayout.cabinetValues().number("width") / 2 + 10;
    function panel(id:String, part:MachineComponent, halfWidth:Float, z:Float):Void {
      a.addComponent(id, part);
      a.addMemberConnector("cabinet/body", '$id-seat', F.alongY(side + halfWidth, 0, z, 0, 0, 1));
      a.addMate('$id-on-cabinet', Fixed, "cabinet/body", '$id-seat', id, "mount");
    }
    panel("airSupply", materia.machine.fluid.pneumatic.AirSupply(600000), 30, 800);
    panel("counterbalanceRegulator", materia.machine.fluid.pneumatic.PressureRegulator(setting), 25, 650);
    panel("counterbalanceTee", materia.machine.fluid.FluidManifold(Pneumatic, 2), 10, 520);
    final hose:materia.machine.component.BomItem = {
      partNumber: "REF-PNEU-HOSE-6MM",
      description: "Assumed 6 mm polyurethane air hose",
      quantity: 1,
      material: "polyurethane PU"
    };
    a.connectPorts("shop-air-to-regulator", "airSupply", "air", "counterbalanceRegulator", "in", hose);
    a.connectPorts("regulator-to-tee", "counterbalanceRegulator", "out", "counterbalanceTee", "input", hose);
    var outlet = 1;
    for (sign in [-1, 1]) {
      a.connectPorts('tee-to-barrel$sign', "counterbalanceTee", 'out$outlet', 'zAxis/counterbalanceBarrel$sign', "air",
        hose);
      a.addCounterbalance('zCounterbalance$sign', "zAxis/z", 'zAxis/counterbalanceBarrel$sign');
      outlet++;
    }
  }

  static function fmt(v:Float):String return '${v.roundTo(1)}';

  public static function main():Void {
    final l = DrillTapLayout();
    final c = l.capacity;
    final h = l.indexer.number("centreHeight");

    // Z stack: the 4th axis and both setups' swing set the lowest gauge line; the turret pull-out sits above the stroke.
    check(l.op1Swing > ReferenceHousing.BAR / 2 && l.op1Swing <= ReferenceHousing.BAR / Math.sqrt(2) + 1e-6,
      "Op 1 bar swing is its half diagonal about A: " + l.op1Swing);
    check(l.stackTop >= h + l.indexer.rotatingRadius() && l.stackTop >= l.bodyTop,
      "Stack top covers faceplate, chuck and body");
    check(c.noseMin - l.stackTop >= DrillTapLayout.CLEARANCE, "Lowest gauge line clears the 4th-axis stack");
    check(c.noseMax == c.noseMin + c.zTravel, "Working Z keeps its travel");
    check(l.toolChangeHeight >= l.shankLength + DrillTapLayout.CLEARANCE,
      "Tool-change height pulls the BT30 shank clear");
    check(c.frame.zRailLength > MillCapacityLayout().frame.zRailLength,
      "Z rails extend for the stack and the exchange");
    check(Math.abs(l.axisY) % DrillTapLayout.SLOT_PITCH < 1e-9, "A axis sits on a table slot centre");

    // Op 2 holding (DT7): the bracket locates on the Op 1 front register and a draw bolt pulls the drum onto its leg.
    final housing = l.housing;
    final recess = housing.feature("output-recess");
    final shoulder = housing.feature("bearing-shoulder");
    final cavity = housing.feature("rear-cavity");
    final spigot = ReferenceHousing.PILOT_RADIUS;
    final fit = recess.diameter() / 2 - spigot;
    check(fit > 0 && fit <= 0.25, 'Bracket spigot centres in the output recess (${fit} mm radial)');
    final part = l.inProcessPart();
    final bracket = l.bracketGeometry();
    final common = part.intersect(bracket);
    final overlap = common.volume();
    common.close();
    check(overlap < 1e-3, 'Bracket leg and spigot do not cut into the part ($overlap mm³)');
    check(part.distance(bracket) < 1e-6, "Bracket leg seats on the front face");
    part.close();
    bracket.close();
    final rod = DRAW_BOLT / 2;
    final washer = DRAW_WASHER / 2;
    check(rod + 1 < shoulder.diameter() / 2, "Draw bolt passes the bearing-shoulder bore");
    check(washer > shoulder.diameter() / 2 + 2 && washer < cavity.diameter() / 2 - 1,
      "Draw washer bears on the rear-cavity ceiling and fits inside the cavity");
    check(Math.abs(cavity.entry.z + cavity.depth() - (shoulder.entry.z - shoulder.depth())) < 1e-9,
      "Rear cavity ceiling meets the shoulder bore, so the washer face is real");
    check(l.indexer.number("chuckJawStroke") >= 2, "Chuck opens enough for the cobot to load the bar and the bracket");

    // Direct-drive spindle (DT4): speed and power targets, release force and stroke, spindle-mounted encoder.
    final spindle = l.spindle;
    final motor = spindle.motor;
    check(spindle.maximumRpm() >= 12000, "Direct spindle reaches 12,000 rpm");
    check(motor.continuousPower(MillSpindleServo.BASE_RPM) >= 3000
      && motor.continuousPower(spindle.maximumRpm()) >= 3000,
      "3 kW continuous from base speed to 12,000 rpm");
    check(MillDrawbarLayout.theoreticalPushForce(MillDrawbarLayout.PRESSURE_BAR) * MillDrawbarLayout.FORCE_ALLOWANCE
      >= MillDrawbarLayout.REFERENCE_RELEASE_FORCE, "Release cylinder overcomes the drawbar springs at 6 bar");
    check(Math.abs(MillDrawbarLayout.RELEASE_STROKE
      - (MillDirectSpindle.RELEASE_GAP + MillDirectSpindle.DRAWBAR_STROKE)) < 1e-9,
      "Release stroke closes the rod gap and pushes the drawbar its full release");
    check(motor.rating.encoderCounts >= 1 << 17, "Spindle encoder resolves orientation and rigid tapping");

    final a = build(l);
    a.validate();
    final model = materia.cad.modeling.AssemblyModel("mm");
    a.addTo(model, "");
    final state = materia.cad.modeling.AssemblyState(model.definition("drill-tap"));
    state.setJoint("spindle/drawbar-release", MillDirectSpindle.DRAWBAR_STROKE);
    state.setJoint("spindle/pistonRod-release", MillDrawbarLayout.RELEASE_STROKE);
    state.forwardKinematics();
    final gaugeZ = state.worldPose("spindle/spindle").z;
    check(Math.abs(state.worldPose("spindle/drawbar").z + MillDirectSpindle.DRAWBAR_STROKE - gaugeZ) < 1e-6
      && Math.abs(state.worldPose("spindle/pistonRod").z + MillDrawbarLayout.RELEASE_STROKE - gaugeZ) < 1e-6,
      "Released, the piston rod meets the drawbar at its release stroke");
    // The release cylinder and union lift straight off the motor at the top stop.
    final posed = PosedParts();
    final solved:Map<String, AssemblyFrame> = a.solvedPoses();
    final rows = a.components();
    for (id in ["spindle/cylinder", "spindle/union"]) {
      final member = rows.filter(row -> row.id == id)[0];
      final b = posed.box(member.component, requirePose(solved, id));
      final lift = materia.machine.component.PartRecordings.evaluate(doc -> doc.boxBetween(b.minX, b.maxX, b.minY,
        b.maxY,
        b.minZ, b.maxZ + 100));
      for (other in rows) {
        if (!other.id.startsWith("spindle/")) {
          final otherPose = requirePose(solved, other.id);
          if (PosedParts.apart(PosedParts.boxOf(lift), posed.box(other.component, otherPose))) continue;
          final obstacle = posed.posed(other.component, otherPose);
          final hit = lift.intersect(obstacle);
          final v = hit.volume();
          hit.close();
          obstacle.close();
          check(v < 1e-5, '$id lifts 100 mm clear of ${other.id} ($v mm³)');
        }
      }
      lift.close();
    }
    posed.close();
    final registry = MillingComponents.registry();
    materia.machine.control.ControlComponents.register(registry);
    materia.machine.enclosure.cover.CoverComponents.register(registry);
    materia.machine.fluid.pneumatic.PneumaticComponents.register(registry);
    registry.register(DrillTapToolPart.recipeType());
    final poses:Map<String, AssemblyFrame> = a.solvedPoses();
    // Z drive on BK25/BF25 (DT3b): the screw's datums meet the audited support seats, the coupling grips shaft and
    // screw without them touching, and every stationary drive part clears the frame.
    final zl = c.zLayout();
    final drive = cast(zl.drive, MillSupportedScrewDrive);
    final screw = cast(zl.screw, materia.machine.motion.SfsDrawingScrew);
    final bk = requirePose(poses, "zAxis/fixedBearing");
    final bf = requirePose(poses, "zAxis/floatingBearing");
    check(Math.abs(bk.z + materia.machine.motion.VallderSupportSeats.datum("BK25",
      "raceShoulder") - (zl.screwTop - screw.fixedEnd)) < 1e-6,
      "Screw shoulder seats on the BK25's rear sleeve");
    check(Math.abs(bf.z - (zl.screwTop - screw.totalLength + screw.floatingBearing)) < 1e-6,
      "BF25 bearing centres on the floating journal");
    final shaftEnd = zl.motorFace - drive.motor.rating.shaftLength;
    final couplingBottom = zl.motorFace - drive.couplingTop - drive.coupling.length;
    check(zl.screwTop < shaftEnd && zl.screwTop - couplingBottom >= MillSupportedScrewDrive.SCREW_GRIP - 1e-6,
      "Coupling grips shaft and screw, which do not touch");
    final frameCache = PosedParts();
    final rowsById:Map<String, MachineComponent> = [for (row in a.components()) row.id => row.component];
    for (id in [for (row in a.components()) if (row.id.startsWith("zAxis/")
      && !MillZAxis.isTranslating(row.id.removePrefix("zAxis/"))
      && row.id != "zAxis/screw" && row.id != "zAxis/coupling" && row.id != "zAxis/motorShaft"
      && !row.id.startsWith("zAxis/rail")) row.id]) {
      for (frameId in [for (row in a.components()) if (row.id.startsWith("frame/")) row.id]) {
        final pa = requirePose(poses, id);
        final pb = requirePose(poses, frameId);
        final ca = requirePart(rowsById, id);
        final cb = requirePart(rowsById, frameId);
        if (PosedParts.apart(frameCache.box(ca, pa), frameCache.box(cb, pb), 0)) continue;
        final v = frameCache.overlap(ca, pa, cb, pb);
        check(v < 1e-3, '$id clears $frameId ($v mm³)');
      }
    }
    frameCache.close();
    // X drive (DT3b): over the whole X travel the table, nut and nut bracket clear the saddle-side drive parts, and the
    // screw seats on the BK25's rear sleeve.
    final xb = requirePose(poses, "xyStage/fixedBearingX");
    final xs = requirePose(poses, "xyStage/screwX");
    final xScrew = cast(requirePart(rowsById, "xyStage/screwX"), materia.machine.motion.SfsDrawingScrew);
    check(Math.abs(xb.x + materia.machine.motion.VallderSupportSeats.datum("BK25",
      "raceShoulder") - (xs.x - xScrew.fixedEnd)) < 1e-6,
      "X screw shoulder seats on the BK25's rear sleeve");
    final travelling = ["xyStage/table", "xyStage/nutX", "xyStage/nutBracketX"];
    final fixedSide = [
      "xyStage/saddle",
      "xyStage/fixedBearingX",
      "xyStage/floatingBearingX",
      "xyStage/motorBracketX",
      "xyStage/motorX",
      "xyStage/couplingX",
      "xyStage/screwX"
    ];
    final xCache = PosedParts();
    final reach = c.xTravel / 2 + c.overtravel;
    final steps = Math.ceil(2 * reach / 20);
    for (i in 0...steps + 1) {
      final dx = -reach + 2 * reach * i / steps;
      for (p in travelling) {
        for (q in fixedSide) {
          if (p == "xyStage/nutX" && q == "xyStage/screwX") continue; // the nut runs on the screw
          final pp = requirePose(poses, p);
          final pq = requirePose(poses, q);
          final cp = requirePart(rowsById, p);
          final cq = requirePart(rowsById, q);
          final moved = AssemblyFrame(pp.x + dx, pp.y, pp.z, pp.qx, pp.qy, pp.qz, pp.qw);
          if (PosedParts.apart(xCache.box(cp, moved), xCache.box(cq, pq), 0)) continue;
          final v = xCache.overlap(cp, moved, cq, pq);
          check(v < 1e-3, '$p at X ${Math.round(dx)} clears $q ($v mm³)');
        }
      }
    }
    xCache.close();
    // Y drive (DT3b): over the whole Y travel the saddle and its nut clear the drive parts in the base, and the screw
    // seats on the BK25.
    final yb = requirePose(poses, "xyStage/fixedBearingY");
    final ys = requirePose(poses, "xyStage/screwY");
    final yScrew = cast(requirePart(rowsById, "xyStage/screwY"), materia.machine.motion.SfsDrawingScrew);
    check(Math.abs(yb.y - materia.machine.motion.VallderSupportSeats.datum("BK25",
      "raceShoulder") - (ys.y + yScrew.fixedEnd)) < 1e-6,
      "Y screw shoulder seats on the BK25's rear sleeve");
    final riding = ["xyStage/saddle", "xyStage/nutY", "xyStage/nutBracketY"];
    final inBase = [
      "xyStage/fixedBearingY",
      "xyStage/floatingBearingY",
      "xyStage/motorBracketY",
      "xyStage/motorY",
      "xyStage/couplingY",
      "xyStage/screwY",
      "frame/base/casting"
    ];
    final yCache = PosedParts();
    final yReach = c.yTravel / 2 + c.overtravel;
    final ySteps = Math.ceil(2 * yReach / 20);
    for (i in 0...ySteps + 1) {
      final dy = -yReach + 2 * yReach * i / ySteps;
      for (p in riding) {
        for (q in inBase) {
          if (p == "xyStage/nutY" && q == "xyStage/screwY") continue; // the nut runs on the screw
          final pp = requirePose(poses, p);
          final pq = requirePose(poses, q);
          final cp = requirePart(rowsById, p);
          final cq = requirePart(rowsById, q);
          final moved = AssemblyFrame(pp.x, pp.y + dy, pp.z, pp.qx, pp.qy, pp.qz, pp.qw);
          if (PosedParts.apart(yCache.box(cp, moved), yCache.box(cq, pq), 0)) continue;
          final v = yCache.overlap(cp, moved, cq, pq);
          check(v < 1e-3, '$p at Y ${Math.round(dy)} clears $q ($v mm³)');
        }
      }
    }
    yCache.close();
    // Counterbalance (DT3): two cylinders carry the moving Z mass at a regulated pressure within shop air.
    final lifted = MillAxisSizing.movingMass(a, "zAxis/blockLeftLower");
    final cylinder = cast(requirePart(rowsById, "zAxis/counterbalanceBarrel1"), MillZCounterbalance);
    final pressure = lifted * 9.80665 / (2 * cylinder.liftArea());
    check(pressure <= 0.5,
      'Counterbalance carries ${Math.round(lifted)} kg at ${Math.fround(pressure * 100) / 10} bar (≤ 5)');
    // Compiled, the regulated air is a constant force on Z that leaves the servo only the setting's rounding.
    final modelled = materia.cad.modeling.AssemblyModel("mm");
    a.addTo(modelled, "");
    var bias = 0.0;
    for (joint in modelled.initialState().definition.joints) {
      if (joint.id == "zAxis/z"
        && joint.biasForce != null) {
        bias = joint.biasForce;
      }
    }
    check(Math.abs(bias - lifted * 9.80665) <= 2 * cylinder.liftArea() * 1e-3,
      'The counterbalance lifts ${fmt(bias)} N of Z\'s ${fmt(lifted * 9.80665)} N');

    final table = requirePose(poses, "xyStage/table");
    final body = requirePose(poses, "fourthAxis/body");
    final bar = requirePose(poses, "workpiece");
    check(Math.abs(body.z - c.tableTop) < 1e-6 && Math.abs(body.x - (table.x + l.faceplateX)) < 1e-6,
      "4th axis seats on the table");
    check(Math.abs(bar.z + ReferenceHousing.BAR / 2 - (c.tableTop + h)) < 1e-6, "Op 1 bar is centred on A");
    check(Math.abs(bar.x - (table.x + l.faceplateX + l.op1Along)) < 1e-6, "Op 1 bar sits in the chuck jaws");

    // Every feature, every tool: the gauge line it needs lies in the Z range, the cut lies in X travel, and neither the
    // holder (above the stickout) touches the part nor the tool and holder touch the workholding.
    final inProcess = l.inProcessPart();
    final reaches = l.reaches();
    var lowest = Math.POSITIVE_INFINITY;
    var highest = 0.0;
    final cache:Map<String, Array<{id:String, part:Part}>> = [];
    for (r in reaches) {
      final n = r.feature.approach;
      final label = '${r.feature.id} ${r.tool.id} at ${r.index}°';
      lowest = Math.min(lowest, r.gauge);
      highest = Math.max(highest, r.gauge);
      check(r.gauge >= c.noseMin - 1e-6,
        '$label: needs gauge ${fmt(r.gauge)} below the lowest ${c.noseMin}; use a longer holder');
      check(r.gauge <= c.noseMax + 1e-6, '$label: needs gauge ${fmt(r.gauge)} above the highest ${c.noseMax}');
      check(Math.abs(r.tableX) <= c.xTravel / 2, '$label: table X ${fmt(r.tableX)} outside the travel');
      final holder =
        materia.machine.component.PartRecordings.evaluate(doc -> doc.cylinderAlong(r.tip.add(n.scale(r.tool.stickout)),
        n, r.tool.holderDiameter / 2, 0, r.tool.length - r.tool.stickout));
      final hit = holder.intersect(inProcess);
      final v = hit.volume();
      hit.close();
      check(v < 1e-3, '$label: holder touches the part, stickout ${r.tool.stickout} too short ($v mm³)');
      final cutter = materia.machine.component.PartRecordings.evaluate(doc -> doc.cylinderAlong(r.tip, n,
        r.tool.diameter / 2, 0, r.tool.stickout));
      final key = r.feature.setup + "@" + r.index;
      if (!cache.exists(key)) cache.set(key, l.workholding(r.feature.setup, r.index));
      for (member in cache.get(key)) {
        for (piece in [holder, cutter]) {
          final touch = piece.intersect(member.part);
          final volume = touch.volume();
          touch.close();
          check(volume < 1e-3, '$label: tool assembly touches the ${member.id} ($volume mm³)');
        }
      }
      holder.close();
      cutter.close();
    }
    for (cachedRows in cache) {
      for (member in cachedRows) member.part.close();
    }
    inProcess.close();
    check(highest + l.indexer.number("centreHeight") > 0, "reach table is populated");

    // The structural audit last: it is the slow part.
    final audited = MillCapacityStudy.verify(c, a, work(), registry);

    // Indexing with the longest tool parked at the top of the working stroke.
    final longest = l.tooling.longest();
    check(c.noseMax - longest.length >= l.stackTop + DrillTapLayout.CLEARANCE,
      'Indexing clears ${longest.id} at the top of the stroke');

    final restored = MachineAssembly.decode(a.encode(), registry);
    restored.validate();
    check(restored.components().length == a.components().length, "drill-tap assembly persists");

    println("Drill-tap Z stack (mm above the table top):");
    println('  A axis ${fmt(h)}; swing Op 1 ${fmt(l.op1Swing)}, Op 2 ${fmt(l.op2Swing)}, faceplate ${fmt(l.indexer.rotatingRadius())}');
    println('  body top ${fmt(l.bodyTop)}, tailstock top ${fmt(l.tailstockTop)}, stack top ${fmt(l.stackTop)}');
    println('  gauge range ${c.noseMin}–${c.noseMax}; cuts need ${fmt(lowest)}–${fmt(highest)}; tool change +${l.toolChangeHeight}');
    println('  column ${c.frame.columnHeight}, Z rails ${c.frame.zRailLength}, faceplate at table X ${fmt(l.faceplateX)}, A on slot Y ${l.axisY}');
    final dir = std.process.Environment.variable("MATERIA_ROOT")
      + "/manufacturing/machine/tests/bench-mill/build/drill-tap";
    std.fs.Files.createDirectory(dir).unwrap();
    final report = {
      status: "DT2 envelope; spindle, turret and drives follow in DT3-DT5", units: "mm",
      travel: {x: c.xTravel, y: c.yTravel, z: c.zTravel, toolChange: l.toolChangeHeight},
      gaugeToTable: {min: c.noseMin, max: c.noseMax, cutsMin: lowest, cutsMax: highest},
      stack: {
        aAxis: h,
        op1Swing: l.op1Swing,
        op2Swing: l.op2Swing,
        bodyTop: l.bodyTop,
        tailstockTop: l.tailstockTop,
        top: l.stackTop
      },
      placement: {
        faceplateX: l.faceplateX,
        axisY: l.axisY,
        op1Along: l.op1Along,
        op2Along: l.op2Along,
        tailstockSpan: l.tailstockSpan
      },
      column: {width: c.frame.columnWidth, depth: c.frame.columnDepth, height: c.frame.columnHeight},
      zRail: {start: c.frame.zRailStart, length: c.frame.zRailLength},
      indexer: l.indexer.report(),
      tools: [for (t in l.tooling.tools) {
        id: t.id,
        label: t.label,
        holder: t.holder,
        length: t.length,
        stickout: t.stickout,
        basis: '${t.basis}'
      }],
      reaches: [for (r in reaches) {
        feature: r.feature.id,
        setup: r.feature.setup,
        index: r.index,
        tool: r.tool.id,
        tipHeight: r.tipHeight.roundTo(2),
        gauge: r.gauge.roundTo(2),
        tableX: r.tableX.roundTo(2)
      }],
      checks: {assertions: assertions, continuousEnvelopePairs: audited}
    };
    std.fs.Files.writeText(dir + "/checks.json",
      std.json.Json.print(materia.cad.parametric.DocumentCodec.toJsonValue(report), "  ")).unwrap();
    std.fs.Files.writeText(dir + "/drill-tap.assembly.json", a.encode()).unwrap();
    println('Drill-tap envelope: $assertions assertions, ${reaches.length} tool reaches, $audited continuous envelope pairs passed');
  }
}
