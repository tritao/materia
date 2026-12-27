package machinekit.milling;

import machinekit.component.ComponentValues;
import machinekit.motion.LeadScrew;
import machinekit.motion.LeadScrewNut;
import machinekit.motion.LeadshineServo;
import machinekit.motion.LinearRail;
import machinekit.motion.LinearRailBlock;
import machinekit.motion.ShaftCoupling;

typedef MillZAxisOptions = {
  ?blockSpan:Float;
  ?carriageWidth:Float;
  ?carriageHeight:Float;
  ?carriageThickness:Float;
  ?rail:LinearRail;
  ?head:ComponentValues;
  ?headBoltLength:Float;
  ?overtravelLimit:Float;
  /** Mounts, supports, servo, screw and coupling; defaults to `MillScrewDrive.m80eBk15()`. */
  ?drive:MillZDrive;
  /** Defaults to the drive's own nut (an SFU2005 on a 16 mm race root for the default drive). */
  ?nut:LeadScrewNut;
  /** The spindle the head carries; defaults to the belt-driven BT30 (`MillBeltSpindle`). */
  ?spindle:MillSpindlePackage;
  /** Two pneumatic counterbalance cylinders (bore, rod, mm) carrying the head; none by default. */
  ?counterbalance:{bore:Float, rod:Float};
  /** The speed and acceleration the Z controller is set to (mm/s, mm/s²); the motor's own limits by default. */
  ?axisMotion:machinekit.assembly.AxisBuilder.AxisMotion;
}

/** Mechanical Z datums, mm. Positive Z raises the head; zero is its top stop.
 * The drive's supplier interfaces are pinned; adapter dimensions and loads remain design assumptions.
 */
class MillZAxisLayout {
  public final frame:MillFrameLayout;
  public final block:LinearRailBlock;
  public final drive:MillZDrive;
  public final spindle:MillSpindlePackage;
  public final nut:LeadScrewNut;
  public final fixed:machinekit.component.MachineComponent;
  public final floating:machinekit.component.MachineComponent;
  public final motor:LeadshineServo;
  public final coupling:ShaftCoupling;
  public final screw:LeadScrew;
  public final lower:Float;
  public final headBottom:Float;
  public final headHeight:Float;
  public final headRootExtension:Float = 30;
  public final spindleY:Float;
  public final blockSpan:Float;
  public final carriageWidth:Float;
  public final carriageHeight:Float;
  public final carriageThickness:Float;
  public final rail:LinearRail;
  public final headValues:ComponentValues;
  public final headBoltLength:Float;
  public final carriageBack:Float;
  public final headBack:Float;
  public final headCentre:Float;
  public final screwY:Float;
  public final screwTop:Float;
  public final fixedZ:Float;
  public final floatingZ:Float;
  public final upperBottom:Float;
  public final upperHeight:Float;
  public final lowerHeight:Float;
  public final crossDriveZ:Null<Float>;
  public final motorFace:Float;
  public final mountThickness:Float = 20;
  public final nutPlateThickness:Float = 10;
  public final channelWidth:Float;
  public final channelBack:Float;
  public final bracketWidth:Float;
  public final overtravel:Float;
  public final axisMotion:Null<machinekit.assembly.AxisBuilder.AxisMotion>;
  public final clearance:Float = 3;
  public final profile:String;
  /** Counterbalance barrel and rod recipes and where they sit (X either side, Y of the rods, Z of barrel and lug). */
  public final counterbalanceBarrel:Null<ComponentValues>;
  public final counterbalanceRod:Null<ComponentValues>;
  public final counterbalanceX:Float;
  public final counterbalanceY:Float;
  public final barrelBottom:Float;
  public final lugBottom:Float;

  public function new(frame:MillFrameLayout,
      headBottom:Float,
      headHeight:Float,
      spindleY:Float,
      lower:Float = -250,
      profile:String = "HGH15CA",
      guideBlock:Null<LinearRailBlock> = null,
      crossDriveZ:Null<Float> = null,
      ?options:MillZAxisOptions) {
    if (options == null) options = {};
    if (frame == null) throw "Z axis needs frame datums";
    for (v in [headBottom, headHeight, spindleY, lower]) {
      if (!Math.isFinite(v)) throw "Z datums must be finite";
    }
    if (headHeight <= 0 || lower >= 0) throw "Z needs positive head height and negative lower stop";
    this.crossDriveZ = crossDriveZ;
    this.frame = frame;
    this.headBottom = headBottom;
    this.headHeight = headHeight;
    this.spindleY = spindleY;
    this.lower = lower;
    this.profile = profile;
    drive = options.drive ?? MillScrewDrive.m80eBk15();
    nut = options.nut ?? drive.defaultNut();
    spindle = options.spindle ?? new MillBeltSpindle();
    fixed = drive.fixedSupport();
    floating = drive.floatingSupport();
    motor = drive.servo();
    coupling = drive.shaftCoupling();
    if (guideBlock != null
      && guideBlock.spec.designation != profile) {
      throw "Guide block must match the selected rail profile";
    }
    block = guideBlock ?? LinearRailBlock.metric(profile);
    blockSpan = options.blockSpan ?? (block.spec.blockLength + 80) / 2;
    carriageThickness = options.carriageThickness ?? 20;
    headBoltLength = options.headBoltLength ?? 16;
    rail = options.rail ?? LinearRail.metric(profile, frame.zRailLength);
    if (rail.spec.railWidth != block.spec.railWidth || rail.spec.railHeight != block.spec.railHeight || rail.length
      != frame.zRailLength) {
      throw "Z guide rail and carriage must share their running section and frame length";
    }
    carriageWidth = options.carriageWidth ?? frame.zRailSpacing + block.spec.blockWidth + 20;
    carriageHeight = options.carriageHeight ?? Math.max(headHeight + 30, 2 * blockSpan + block.spec.blockLength + 20);
    carriageBack = frame.columnFront - block.spec.blockHeight;
    headBack = carriageBack - carriageThickness;
    headCentre = headBottom + headHeight / 2;
    headValues = new ComponentValues().setNumber("width",
      180).setNumber("spindleDiameter", spindle.diameter()).setBoolean("bt30Mounts",
      true).setNumber("height",
      headHeight).setNumber("rootExtension",
      headRootExtension).setNumber("rearWidth",
      carriageWidth).setNumber("boltX",
      carriageWidth / 2 - 12).setNumber("reach",
      headBack - spindleY + spindle.diameter() / 2 + 10).setNumber("spindleReach",
      headBack - spindleY);
    var headOverrides = options.head;
    if (headOverrides != null) {
      for (name in headOverrides.names()) {
        var val = headOverrides.get(name);
        if (val != null) headValues.set(name, val);
      }
    }
    var resolvedHead = new MillZHead(headValues);
    if (resolvedHead.parameterNumber("height") != headHeight || resolvedHead.parameterNumber("spindleReach")
      != headBack - spindleY || resolvedHead.parameterNumber("rearWidth")
      > carriageWidth) {
      throw "Z head geometry must retain the layout mounting and spindle datums";
    }
    var engagement = headBoltLength - (resolvedHead.parameterNumber("rearPlate") - MillZHead.COUNTERBORE_DEPTH);
    if (engagement < 9 || engagement > 12) throw "Z head bolts need 9 to 12 mm engagement in the carriage taps";
    // The bearing feet point forward. Their mounting plane coincides with
    // the finished front-facing steel pads on the column.
    screwY = frame.columnFront + drive.axisHeight();
    bracketWidth = nut.flangeDiameter + 2 * MillZCarriage.SHELF_MARGIN;
    channelWidth = Math.max(bracketWidth, drive.mountWidth()) + 2 * clearance;
    channelBack = screwY + bracketWidth / 2 + clearance;
    upperBottom = frame.columnMountPlane + frame.zRailStart + frame.zRailLength;
    lowerHeight = frame.zRailStart;
    floatingZ = frame.columnMountPlane + lowerHeight / 2;
    motorFace = frame.columnMountPlane + frame.columnHeight + 40;
    fixedZ = motorFace - drive.fixedBearingDrop();
    upperHeight = 40;
    screwTop = motorFace - drive.screwTopDrop();
    screw = drive.screw(screwTop - floatingZ + drive.floatingBearingRise());
    if (screw.thread.screwDiameter != nut.thread.screwDiameter
      || screw.thread.lead != nut.thread.lead) {
      throw "Z nut must match the screw race";
    }
    if (crossDriveZ != null && (!Math.isFinite(crossDriveZ) || floatingZ - drive.floatingBearingRise()
      <= crossDriveZ + 12 + clearance)) {
      throw "Z screw end enters the crossing Y shaft clearance";
    }
    var couplingLength = coupling.length;
    var railLow = frame.columnMountPlane + frame.zRailStart + block.spec.railEndMargin;
    var railHigh = upperBottom - block.spec.railEndMargin;
    var reach = blockSpan + block.spec.blockLength / 2;
    overtravel = Math.min(Math.min(headCentre + lower - reach - railLow, railHigh - headCentre - reach),
      options.overtravelLimit ?? Math.POSITIVE_INFINITY);
    axisMotion = options.axisMotion;
    for (v in [blockSpan, carriageWidth, carriageHeight, carriageThickness,
      headBoltLength, overtravel]) {
      if (!Math.isFinite(v) || v <= 0) throw "Z dimensions must be finite and positive";
    }
    if (carriageWidth <= frame.zRailSpacing + block.spec.blockWidth || carriageHeight
      <= 2 * blockSpan + block.spec.blockLength) {
      throw "Z carriage cannot support the complete guide footprint";
    }
    if (frame.zRailSpacing - frame.seatWidth <= channelWidth + 2 * clearance || frame.columnWidth < carriageWidth
      || lowerHeight < 20 || frame.columnHeight - frame.zRailStart - frame.zRailLength < 20
      || upperHeight < 20 || couplingLength / 2 < motor.rating.shaftDiameter * 0.75
      || overtravel <= 0 || headCentre + carriageHeight / 2 + clearance >= upperBottom
      || headCentre + lower - carriageHeight / 2 <= frame.columnMountPlane + lowerHeight + clearance
      || headBack - spindleY <= spindle.diameter() / 2 + 20 || channelBack + frame.wall >= frame.columnCentreY
      + frame.columnDepth / 2) {
      throw "Z layout cannot fit its carriage, central drive and supported end mounts";
    }
    // Counterbalance: rods on lugs at the carriage's top front corners, barrels just above the carriage's top stop,
    // footed on the drive's fixed mount; the stroke covers the whole Z stroke.
    var cb = options.counterbalance;
    if (cb == null) {
      counterbalanceBarrel = null;
      counterbalanceRod = null;
      counterbalanceX = 0;
      counterbalanceY = 0;
      barrelBottom = 0;
      lugBottom = 0;
    } else {
      var side = cb.bore + 2 * MillZCounterbalance.WALL, carriageTop = headCentre + carriageHeight / 2;
      var stroke = Math.ceil((-lower + overtravel) / 50) * 50, front = carriageBack - carriageThickness;
      counterbalanceX = carriageWidth / 2 - side / 2 - 5;
      counterbalanceY = front - side / 2 - 5;
      lugBottom = carriageTop - MillZCounterbalance.LUG;
      barrelBottom = carriageTop + overtravel + 10;
      counterbalanceBarrel = new ComponentValues().setToken("role", "barrel").setNumber("bore",
        cb.bore).setNumber("rod",
        cb.rod).setNumber("stroke", stroke).setNumber("footY", frame.columnFront - mountThickness - counterbalanceY)
        .setNumber("footZ", Math.max(0, upperBottom - barrelBottom)).setNumber("lugY", front - counterbalanceY)
        .setNumber("gap", barrelBottom - carriageTop);
      counterbalanceRod = counterbalanceBarrel.copy().setToken("role", "rod");
    }
    // Both ends of the complete nut must remain on the threaded race.
    var raceReserve = options.overtravelLimit ?? 0;
    var nutTop = headCentre + raceReserve + nut.bodyLength / 2;
    var nutBottom = headCentre + lower - raceReserve + nut.bodyLength / 2 - nut.overallLength;
    if (screwTop - nutTop < drive.raceStart() + clearance || screwTop - nutBottom
      > screw.totalLength - drive.raceEndReserve() - clearance) {
      throw "Z travel reaches a ball screw journal";
    }
  }
}
