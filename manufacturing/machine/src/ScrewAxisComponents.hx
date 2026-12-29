package materia.machine.assembly;

import materia.machine.component.MachineComponent;
import materia.machine.motion.LeadScrew;
import materia.machine.motion.LeadScrewNut;
import materia.machine.motion.LinearRail;
import materia.machine.motion.LinearRailBlock;
import materia.machine.motion.MotorMount;
import materia.machine.motion.NemaStepper;
import materia.machine.motion.ScrewSupportUnit;

/** Selected parts for an RBK12/SFU16 linear axis (`ScrewAxisComponents`). */
typedef ScrewAxisPartSelection = {
  mount:MotorMount,
  motor:NemaStepper,
  screw:LeadScrew,
  nut:LeadScrewNut,
  support:ScrewSupportUnit,
  rail:LinearRail,
  block:LinearRailBlock,
  ?motorWasher:Bool
}

/** Selected engineering parts, independent of supplier offers.
 * This template supports the drawing-checked RBK12/SFU16 end stack; it does not
 * treat all products called BF12 or NEMA23 as interchangeable.
 */
class ScrewAxisComponents {
  public final mount:MotorMount;
  public final motor:NemaStepper;
  public final screw:LeadScrew;
  public final nut:LeadScrewNut;
  public final support:ScrewSupportUnit;
  public final rail:LinearRail;
  public final block:LinearRailBlock;
  /** The carriage's tapped mounting depth from its table, NaN when the table gives none. */
  public final blockThreadDepth:Float;
  /** Optional ISO7089 M4 washers; the selected motor must clear their 9 mm outside diameter. */
  public final motorWasher:Bool;
  public function new(parts:ScrewAxisPartSelection) {
    this.mount = parts.mount;
    this.motor = parts.motor;
    this.screw = parts.screw;
    this.nut = parts.nut;
    this.support = parts.support;
    this.rail = parts.rail;
    this.block = parts.block;
    final depth = block.mountThreadDepth();
    this.blockThreadDepth = depth ?? Math.NaN;
    this.motorWasher = parts.motorWasher ?? true;
  }
  static function same(a:Float, b:Float, label:String):Void {
    if (!Math.isFinite(a) || Math.abs(a - b) > 1e-6) throw "Incompatible axis " + label;
  }
  public function check(layout:ScrewAxisLayout):Void {
    if (mount.model != "RBK12-57") throw "Axis requires the checked RBK12-57 interface";
    same(mount.shaftHeight, 25, "mount shaft height");
    same(mount.pilotDiameter, motor.spec.pilotDiameter, "motor pilot");
    final points = motor.boltPattern();
    final diameter = motor.variant.mountHoleDiameter;
    final holeDiameter:Float = diameter
      ?? materia.machine.standard.SocketHeadCapScrew.catalog().get(motor.variant.mountScrew).clearanceMedium;
    final radialClearance = (holeDiameter - 4) / 2;
    for (i in 0...points.length) {
      final seat = mount.connector("motorBolt" + (i + 1)).frame;
      // Compare patterns as a set: catalog and CAD order need not match.
      var found = false;
      for (p in points) {
        if (Math.sqrt(Math.pow(p.x - seat.x,
          2) + Math.pow(p.y - (seat.y - 25), 2)) <= radialClearance) {
          found = true;
        }
      }
      if (!found) throw "Incompatible axis motor mounting pattern";
    }
    if (points.length != 4 || motor.variant.tappedMount) throw "Axis motor requires four flange clearance holes";
    same(motor.variant.shaftDiameter, 6.35, "motor shaft/coupling bore");
    if (motor.variant.shaftLength < 20
      || motor.variant.shaftLength > 27) {
      throw "Axis motor shaft does not engage the coupling safely";
    }
    if (motor.variant.pilotHeight > 1.6) throw "Axis motor pilot exceeds the checked recess";
    // An M4x12 through the selected flange/washer stack must leave 6..12 mm in the bracket.
    final engagement = 12 - motor.variant.mountHoleDepth - (motorWasher ? 0.8 : 0);
    if (engagement < 6 || engagement > 12) throw "Axis motor flange gives insufficient screw engagement";
    same(screw.totalLength, layout.screwLength, "screw length");
    if (screw.thread.designation != nut.thread.designation) throw "Incompatible axis screw/nut thread";
    same(screw.thread.screwDiameter, 16, "screw diameter");
    same(screw.connector("raceStart").frame.z, 54, "fixed screw end stack");
    same(screw.connector("fixedJournalStart").frame.z, 29, "fixed journal start");
    same(screw.connector("floatingSeat").frame.z, layout.screwLength - 11, "floating journal start");
    same(nut.bodyDiameter, 28, "nut barrel");
    same(nut.bodyLength, 46, "nut length");
    same(nut.flangeThickness, 10, "nut flange thickness");
    same(nut.flangeOffset, 10, "nut flange position");
    same(nut.flangeDiameter, 48, "nut flange diameter");
    final holes = nut.boltPattern();
    final angles = [45, 90, 135, 225, 270, 315];
    if (holes.length != 6 || nut.mountScrew != "M5") throw "Incompatible axis nut mounting pattern";
    for (a in angles) {
      var found = false;
      for (p in holes) {
        if (Math.abs(p.x - 19 * Math.cos(a * Math.PI / 180)) < 1e-6
          && Math.abs(p.y - 19 * Math.sin(a * Math.PI / 180)) < 1e-6) {
          found = true;
        }
      }
      if (!found) throw "Incompatible axis nut mounting pattern";
    }
    final r = rail.spec;
    final b = block.spec;
    same(rail.length, layout.railLength, "rail length");
    same(r.railWidth, 15, "rail width");
    same(r.railHeight, 15, "rail height");
    same(r.railHolePitch, 60, "rail hole pitch");
    same(r.railEndMargin, 20, "rail end margin");
    same(b.railWidth, r.railWidth, "block/rail width");
    same(b.railHeight, r.railHeight, "block/rail height");
    same(b.blockHeight, 28, "block assembly height");
    same(b.blockHoleSpacingAlong, 26, "block longitudinal pattern");
    same(b.blockHoleSpacingAcross, 26, "block transverse pattern");
    if (b.blockMountThread != "M4"
      || b.blockLength > 80 || b.blockWidth > 34) {
      throw "Incompatible axis block mounting envelope";
    }
    if (!Math.isFinite(blockThreadDepth)
      || blockThreadDepth < 5) {
      throw "Axis block needs at least 5 mm known thread depth";
    }
    for (component in ([mount, motor, screw, nut, support, rail, block]:Array<MachineComponent>)) {
      if (component.componentType() == null) throw "Axis components need saveable engineering recipes";
    }
  }
}
