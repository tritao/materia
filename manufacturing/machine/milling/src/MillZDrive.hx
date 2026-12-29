package materia.machine.milling;

import materia.machine.component.MachineComponent;
import materia.machine.motion.LeadScrew;
import materia.machine.motion.LeadScrewNut;
import materia.machine.motion.LeadshineServo;
import materia.machine.motion.ShaftCoupling;

/** A Z screw drive as `MillZAxisLayout` places it and `MillZAxis` installs it: the datums the layout derives the screw
 * and its mounts from, and the members the drive puts on the axis. Heights are along the screw, mm; the motor face is
 * the layout's `motorFace`, at the top of the column.
 */
interface MillZDrive {
  function servo():LeadshineServo;
  function shaftCoupling():ShaftCoupling;
  /** The screw axis in front of the column's pad face. */
  function axisHeight():Float;
  /** Widest stationary mount across X, which the column's drive channel must clear. */
  function mountWidth():Float;
  /** Motor face to the fixed bearing centre. */
  function fixedBearingDrop():Float;
  /** Motor face to the screw's top (coupling) end. */
  function screwTopDrop():Float;
  /** Screw end to the floating bearing centre. */
  function floatingBearingRise():Float;
  /** The installed screw, `length` long overall. */
  function screw(length:Float):LeadScrew;
  /** The race's ends: its start below the screw top and its end above the screw bottom. */
  function raceStart():Float;
  function raceEndReserve():Float;
  /** The floating support's bolt half-pitch across X, its bolt line above the bearing centre, and its bolt seat. */
  function floatingBoltOffsetX():Float;
  function floatingBoltOffsetZ():Float;
  function floatingBoltSeatY():Float;
  /** The nut a layout takes when none is given. */
  function defaultNut():LeadScrewNut;
  /** Members the Z stroke must clear: mounts, supports, motor and anything else fixed to the column. */
  function stationary():Array<String>;
  /** The fixed and floating support members, for clearance checks. */
  function fixedSupport():MachineComponent;
  function floatingSupport():MachineComponent;
  /** Installs the drive's mounts, supports, motor, screw (with its `screw-turn` joint) and coupling on `axis`. */
  function install(axis:MillZAxis):Void;
}
