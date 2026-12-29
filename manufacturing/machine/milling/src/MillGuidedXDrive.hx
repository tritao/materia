package materia.machine.milling;

import materia.assembly.AssemblyDefinition.AssemblyVector;
import materia.assembly.AssemblyFrames as F;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.machine.assembly.AxisBuilder;
import materia.machine.component.ComponentValues;
import materia.machine.motion.LeadshineServo;
import materia.machine.motion.LinearRailBlock;
import materia.machine.motion.SfsDrawingScrew;
import materia.machine.motion.SfsNut;
import materia.machine.motion.VallderSupportSeats;

/** The guided cross-slide's X drive (DRILL_TAP_PLAN.md DT3b): a supported screw drive (`MillSupportedScrewDrive`'s
 * screw, BK25/BF25, servo and coupling) on the saddle top between the X rails, the servo off the saddle's +X end on a
 * bracket bolted to its end face, and the nut on a bracket hanging from the table deck at the table's centre.
 * The screw axis sits the supports' shaft height above the saddle top; the table's riser must leave room for the servo
 * and its connectors under the deck (`riserFor`).
 */
class MillGuidedXDrive {
  /** Support body to the saddle's end, and servo flange to the table deck, mm. */
  public static inline final END_MARGIN:Float = 10;
  public static inline final DECK_CLEARANCE:Float = 5;
  public static inline final BRACKET:Float = 20;

  /** The servo's largest radial extent about its shaft axis, connectors included (its catalogue envelope). */
  public static function servoRadius(motor:LeadshineServo):Float {
    final part = motor.geometry();
    final b = materia.machine.assembly.PosedParts.boxOf(part);
    part.close();
    return Math.max(Math.max(-b.minX, b.maxX), Math.max(-b.minY, b.maxY));
  }

  /** The riser that keeps `drive`'s servo, at any connector orientation, under a table deck on `block`s. */
  public static function riserFor(drive:MillSupportedScrewDrive, block:LinearRailBlock):Float
    return Math.ceil((drive.fixed.spec.shaftHeight + servoRadius(drive.motor) + DECK_CLEARANCE - block.spec.blockHeight)
      / 10) * 10;

  public static function install(stage:MillGuidedXYStage, drive:MillSupportedScrewDrive):Void {
    final l = stage.guidedLayout;
    final g = l.block.spec;
    final fixed = drive.fixed;
    final floating = drive.floating;
    final mounting = drive.motor.mounting();
    if (mounting == null) throw "X servo needs catalogue mounting data";
    final saddleBottom = l.yRailPlane + g.blockHeight;
    final railPlane = saddleBottom + l.saddleHeight;
    final deck = railPlane + g.blockHeight + l.riserHeight;
    final axisZ = railPlane + fixed.spec.shaftHeight;
    final y = l.centreY;
    final end = l.saddleWidth / 2;
    if (axisZ + servoRadius(drive.motor) + DECK_CLEARANCE > deck)
      throw "X servo does not fit under the table deck; raise the riser";
    final reference = SfsDrawingScrew(drive.screwModel);
    final bk = end - END_MARGIN - fixed.spec.length / 2;
    final bf = -(end - END_MARGIN - floating.spec.length / 2);
    final top = bk + VallderSupportSeats.datum("BK25", "raceShoulder") + reference.fixedEnd;
    final face = top + drive.screwTop;
    final length = top - bf + reference.floatingBearing;
    final nut = SfsNut(drive.screwModel);
    final screw = SfsDrawingScrew(drive.screwModel, length);
    function along(x:Float, sign:Float):AssemblyFrame return AxisBuilder.orient(x, y, axisZ, [0, 0, 1], [sign, 0, 0]);
    stage.attach("fixedBearingX", fixed, along(bk, 1), "saddle");
    stage.attach("floatingBearingX", floating, along(bf, 1), "saddle");
    stage.attach("motorBracketX",
      MillXDriveBracket(ComponentValues().setToken("role", "motor").setNumber("thickness", BRACKET)
      .setNumber("width", mounting.face + 30).setNumber("rise", mounting.face / 2 + 2).setNumber("drop",
      axisZ - saddleBottom - 10)
      .setNumber("reach", face - end).setNumber("pilot", mounting.pilotDiameter).setNumber("pitch",
      Math.abs(mounting.holes[0].x) * 2)),
      F.translation(face, y, axisZ), "saddle");
    stage.attach("motorX", drive.motor, along(face, -1), "motorBracketX");
    stage.place("screwX", screw, along(top, -1));
    stage.connect("fixedBearingX", "screwX");
    // The stage's connectors are world-aligned, so the screw turns about its own axis given in world terms: -X.
    stage.addMateOnAxis("screwX-turn", "continuous", "fixedBearingX", "to-screwX", "screwX", "attach-screwX",
      {axis: AssemblyVector(-1, 0, 0)});
    stage.attach("motorShaftX", drive.motor.shaft(), along(face, -1), "screwX");
    stage.attach("couplingX", drive.coupling, along(face - drive.couplingTop, -1), "screwX");
    stage.attach("nutBracketX",
      MillXDriveBracket(ComponentValues().setToken("role", "nut").setNumber("thickness", BRACKET)
      .setNumber("width", nut.flangeDiameter + 20).setNumber("rise", deck - axisZ).setNumber("drop",
      nut.flangeDiameter / 2 + 5)
      .setNumber("bore", reference.thread.screwDiameter + 4).setNumber("pitch",
      nut.boltCircleDiameter).setNumber("hole", 9)),
      F.translation(0, y, axisZ), "table");
    stage.attach("nutX", nut, along(0, -1), "nutBracketX");
    // Positive X moves the table, and with it the nut, along -X: down the screw's own +Z.
    // As `LeadScrew.relation`, 2π × alignment / signed lead: the screw runs along -X against +X travel. A plain coupling
    // until the Vallder supports carry the fixed-support interface a lead-screw transmission resolves its stiffness from.
    stage.addCoupling("x-lead", "x", "screwX-turn", -2 * Math.PI / screw.thread.signedLead());
  }

  /** Members on the table that travel in X with it. */
  public static function onTable(id:String):Bool return id == "nutBracketX" || id == "nutX";
}
