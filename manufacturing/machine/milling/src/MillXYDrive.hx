package materia.machine.milling;

import materia.machine.motion.BallNut;
import materia.machine.motion.LeadshineServo;
import materia.machine.motion.ScrewSupportUnit;
import materia.machine.motion.ShaftCoupling;

/** An X/Y drive selection: ball nut, screw supports, servo and coupling. `MillXYStageLayout` places the set. */
class MillXYDrive {

  public function new(public final nut:BallNut,
      public final fixed:ScrewSupportUnit,
      public final floating:ScrewSupportUnit,
      public final motor:LeadshineServo,
      public final coupling:ShaftCoupling) {}

  /** BK12/BF12 supports, preloaded 1605 nut and the ELM2H-0400 servo with a 14/12 coupling. */
  public static function bk12():MillXYDrive return MillXYDrive(BallNut(),
    ScrewSupportUnit.bk12(),
    ScrewSupportUnit.bf12(),
    LeadshineServo.model("ELM2H-0400LA60F"),
    ShaftCoupling(14, 12, null, 28));
}
