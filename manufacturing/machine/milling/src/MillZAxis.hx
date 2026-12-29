package materia.machine.milling;

import materia.assembly.AssemblyFrames as F;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.machine.assembly.AxisBuilder;
import materia.machine.component.ComponentValues;
import materia.machine.design.DesignRequirement;
import materia.machine.standard.SocketHeadCapScrew;

/** Mechanical Z assembly with one real prismatic joint and a coupled screw.
 * Includes the stationary braked motor, integrated fixed housing, coupling and
 * moving carriage/head. Electrical control and spindle payload attach outside.
 */
class MillZAxis extends AxisBuilder {
  public final carriage:MillZCarriage;
  public final head:MillZHead;

  public function new(public final layout:MillZAxisLayout) {
    super();
    if (layout == null) throw "Z assembly needs a layout";
    final l = layout;
    final f = l.frame;
    carriage = MillZCarriage(ComponentValues().setNumber("width", l.carriageWidth).setNumber("height",
      l.carriageHeight).setToken("nutModel",
      MillZCarriage.nutModel(l.nut)).setNumber("thickness",
      l.carriageThickness).setNumber("nutReach",
      l.screwY - l.carriageBack).setNumber("nutCentreZ",
      l.carriageHeight / 2).setNumber("nutPlate",
      l.nutPlateThickness).setNumber("headBoltX",
      l.headValues.number("boltX")).setNumber("headBoltZ",
      l.headValues.get("boltZ") == null ? 42 : l.headValues.number("boltZ")).setNumber("railSpacing",
      f.zRailSpacing).setNumber("blockSpan",
      l.blockSpan).setToken("profile",
      l.profile));
    head = MillZHead(l.headValues);
    group("Z axis");
    l.drive.install(this);

    final railPose = F.fromRotationMatrix(0, 0, 0, [-1, 0, 0, 0, -1, 0, 0, 0, 1]);
    for (placed in MillRailPlacement.z(l)) attach(placed.memberId, placed.rail, placed.pose, "fixedMount");
    final blockPoses:Array<AssemblyFrame> = [];
    for (side in [-1, 1]) {
      for (span in [-l.blockSpan, l.blockSpan]) {
        blockPoses.push(F.compose(F.translation(side
          * f.zRailSpacing / 2, f.columnFront - l.block.spec.railHeight, l.headCentre + span),
          railPose));
      }
    }
    slide({id: "z", lower: l.lower, upper: 0, initial: 0, motion: l.axisMotion},
      "railLeft",
      "blockLeftLower",
      l.block,
      blockPoses[0],
      {x: 0, y: 0, z: 1},
      {additionalBlockPoses: blockPoses.slice(1), overtravelLimit: l.overtravel});
    attach("carriage",
      carriage,
      F.translation(0, l.carriageBack, l.headCentre - l.carriageHeight / 2),
      "blockLeftLower");
    final names = ["blockLeftLower", "blockLeftUpper", "blockRightLower", "blockRightUpper"];
    for (i in 1...names.length) attach(names[i], l.block, blockPoses[i], "carriage");
    attach("nut", l.nut, down(0, l.screwY, l.headCentre + l.nut.bodyLength / 2), "carriage");
    attach("head", head, F.translation(0, l.headBack, l.headBottom), "carriage");
    for (side in [-1, 1]) {
      for (row in [-1, 1]) {
        attach('headBolt$side$row',
          SocketHeadCapScrew.metric("M6", l.headBoltLength),
          F.fromRotationMatrix(side * head.parameterNumber("boltX"),
          l.headBack - head.parameterNumber("rearPlate") + MillZHead.COUNTERBORE_DEPTH,
          l.headCentre + row * head.parameterNumber("boltZ"),
          [1, 0, 0, 0, 0, -1, 0, 1, 0]),
          "head");
      }
    }
    final barrel = l.counterbalanceBarrel;
    final rod = l.counterbalanceRod;
    if (barrel != null && rod != null) {
      for (side in [-1, 1]) {
        attach('counterbalanceBarrel$side',
          MillZCounterbalance(barrel),
          F.translation(side * l.counterbalanceX, l.counterbalanceY, l.barrelBottom),
          "fixedMount");
        attach('counterbalanceRod$side',
          MillZCounterbalance(rod),
          F.translation(side * l.counterbalanceX, l.counterbalanceY, l.lugBottom),
          "carriage");
      }
    }
    addCoupling("z-lead", "z", "screw-turn", -2 * Math.PI / l.screw.thread.signedLead());
    // Supplier bearing stiffness/preload is not published: kinematic coupling only.
    exposeConnector("mount", "fixedMount", "mount");
    exposeConnector("head", "head", "mount");
    exposeConnector("spindle", "head", "spindle");
    // The motor lifts straight off the top of the column: its four screws off, then up until the shaft is out of the coupling and the body clear.
    final motorBolts = [for (m in components()) if (m.id.startsWith("motorBolt")) m.id];
    addDesignRequirement(ServiceRemoval("zMotorWithdrawal", ["motor", "motorShaft"],
      [{direction: [0.0, 0.0, 1.0], distance: l.motor.rating.shaftLength + l.motor.rating.bodyLength}], motorBolts,
      []));
    // Support the head at its upper stop, disconnect the nut flange and adapter-to-column anchors,
    // and lift the complete upper drive. Keeping the adapter with the nut avoids cutting the M80E seat.
    if ((l.drive is MillScrewDrive)) {
      final driveBolts = [for (m in components()) if (m.id.startsWith("motorBolt")
        || m.id.startsWith("mountBolt")) m.id];
      final lowerBolts = [for (m in components()) if (m.id.startsWith("floatingBolt")) m.id];
      final shaftBottom = l.screwTop - l.screw.totalLength;
      final withdrawal = f.columnMountPlane + f.columnHeight - shaftBottom + l.clearance;
      addDesignRequirement(ServiceRemoval("zDriveWithdrawal",
        ["fixedMount", "motorMount", "motor", "motorShaft", "coupling", "screw", "nut"].concat(driveBolts),
        [{direction: [0.0, 0.0, 1.0], distance: withdrawal}],
        ["floatingBearing", "floatingRing"].concat(lowerBolts), [{joint: "z", value: 0.0}]));
    }
  }

  public static function isTranslating(id:String):Bool return id == "carriage"
    || id == "head" || id == "nut" || id.startsWith("block") || id.startsWith("headBolt")
    || id.startsWith("counterbalanceRod");

  /** Screw-axis frame pointing down the column, as the drives install their members. */
  public static function down(x:Float, y:Float, z:Float):AssemblyFrame return F.fromRotationMatrix(x,
    y,
    z,
    [-1, 0, 0, 0, 1, 0, 0, 0, -1]);
}
