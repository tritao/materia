package materia.process.screwdriving;

import materia.spatial.Transform3;
import materia.spatial.Vec3;

/** Measured installed socket and retained thread advancement, in the same reference as the plan. */
typedef ScrewFinalContact = {
  var socket:Transform3;
  var advanceMm:Float;
};

/** Parameters defining one qualified fastening plan. */
typedef ScrewPlanSpec = {
  fastening:String,
  slot:Int,
  program:TighteningProgram,
  ?pickup:Transform3,
  entry:Transform3,
  leadMm:Float,
  runDownMm:Float,
  ?approach:Float,
  ?finalContact:ScrewFinalContact,
  ?toolFed:Bool
};

/** One qualified fastening in the arm's reference frame; distances are metres. */
class ScrewPlan {
  public final fastening:String;
  public final slot:Int;
  public final program:TighteningProgram;
  public final pickup:Null<Transform3>;
  /** Socket frame at thread entry, with +Z into the threaded member. */
  public final entry:Transform3;
  public final leadMm:Float;
  public final runDownMm:Float;
  public final approach:Float;
  public final strokeMm:Float;
  public final finalContact:Null<ScrewFinalContact>;
  public final toolFed:Bool;

  public function new(spec:ScrewPlanSpec) {
    if (spec == null) {
      throw "Screw plan needs a named fastening, qualified slot, pickup and entry frames";
    }
    final fasteningValue = spec.fastening;
    final slotValue = spec.slot;
    final programValue = spec.program;
    final pickupValue = spec.pickup;
    final entryValue = spec.entry;
    final leadMmValue = spec.leadMm;
    final runDownMmValue = spec.runDownMm;
    final approachValue = spec.approach ?? 0.04;
    final finalContactValue = spec.finalContact;
    final toolFedValue = spec.toolFed ?? false;
    if (fasteningValue == null || fasteningValue == ""
      || slotValue <= 0 || programValue == null || (!toolFedValue && pickupValue == null)
      || (toolFedValue && pickupValue != null)
      || entryValue == null) {
      throw "Screw plan needs a named fastening, qualified slot, pickup and entry frames";
    }
    for (value in [leadMmValue, approachValue]) {
      if (!Math.isFinite(value)
        || value <= 0) {
        throw 'Fastening "$fasteningValue" needs positive finite lead and approach';
      }
    }
    if (!Math.isFinite(runDownMmValue) || runDownMmValue < 0)
      throw 'Fastening "$fasteningValue" has invalid run-down';
    if (finalContactValue != null
      && (finalContactValue.socket == null || !Math.isFinite(finalContactValue.advanceMm)
      || finalContactValue.advanceMm < 0)) {
      throw 'Fastening "$fasteningValue" needs its installed socket and retained advancement';
    }
    fastening = fasteningValue;
    slot = slotValue;
    program = programValue;
    pickup = pickupValue;
    leadMm = leadMmValue;
    runDownMm = runDownMmValue;
    approach = approachValue;
    toolFed = toolFedValue;
    finalContact = finalContactValue == null ? null : {
      socket: finalContactValue.socket,
      advanceMm: finalContactValue.advanceMm
    };
    entry = finalContactValue == null
      ? entryValue : along(finalContactValue.socket, -finalContactValue.advanceMm / 1000);
    if (program.settings.minimumStroke
      >= program.settings.maximumStroke) {
      throw 'Fastening "$fastening" needs a feed window with room to follow';
    }
    strokeMm = (program.settings.minimumStroke + program.settings.maximumStroke) / 2;
    if (strokeMm <= 0) throw 'Fastening "$fastening" needs compliant feed compression';
  }
  public function pickupPose():Transform3 {
    final value = pickup;
    if (value == null) throw 'Fastening "$fastening" has no presenter pickup';
    return value;
  }
  public function transformed(reference:Transform3):ScrewPlan {
    final value = pickup;
    return ScrewPlan({
      fastening: fastening,
      slot: slot,
      program: program,
      pickup: value == null ? null : reference.compose(value),
      entry: reference.compose(entry),
      leadMm: leadMm,
      runDownMm: runDownMm,
      approach: approach,
      finalContact: finalContact == null ? null : {
        socket: reference.compose(finalContact.socket),
        advanceMm: finalContact.advanceMm
      },
      toolFed: toolFed
    });
  }
  /** Offset a socket frame along its +Z without changing its orientation. */
  public static function along(frame:Transform3,
      distance:Float):Transform3 return Transform3.from(frame.transformPointVec(Vec3(0, 0, distance)),
    frame.rotation());
}
