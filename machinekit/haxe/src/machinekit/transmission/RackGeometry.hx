package machinekit.transmission;

import machinekit.component.MachineComponent;

/** The pitch geometry shared by straight and normal-module helical rack drives. */
class RackGeometry {
  public static function pinion(part:MachineComponent):{
    diameter:Float,
    moduleSize:Float,
    teeth:Int,
    width:Float,
    helix:Float,
    hand:Int
  } {
    if ((part is SpurGear)) {
      var p = cast(part, SpurGear);
      return {
        diameter: p.pitchDiameter,
        moduleSize: p.moduleSize,
        teeth: p.teeth,
        width: p.faceWidth,
        helix: 0.0,
        hand: 0
      };
    }
    if ((part is HelicalPinion)) {
      var p = cast(part, HelicalPinion);
      return {
        diameter: p.pitchDiameter(),
        moduleSize: p.transverseModule(),
        teeth: p.parameterCount('teeth'),
        width: p.n('faceWidth'),
        helix: p.n('helixAngle'),
        hand: p.handSign()
      };
    }
    throw new TransmissionDesignError('Rack drive needs a straight or helical pinion');
  }
  public static function rack(part:MachineComponent):{length:Float,
    width:Float, teeth:Int, helix:Float, hand:Int} {
    if ((part is GearRackRun)) {
      var run = cast(part, GearRackRun);
      return {
        length: run.length,
        width: run.section.spec.faceWidthMm,
        teeth: run.count * run.section.spec.teeth,
        helix: run.section.helixAngle(),
        hand: 1
      };
    }
    if ((part is GearRack)) {
      var r = cast(part, GearRack);
      return {length: r.spec.lengthMm, width: r.spec.faceWidthMm, teeth: r.spec.teeth, helix: r.helixAngle(), hand: 1};
    }
    if ((part is Rack)) {
      var r = cast(part, Rack);
      return {length: r.length, width: r.faceWidth, teeth: r.teethCount, helix: 0.0, hand: 0};
    }
    if ((part is HelicalRack)) {
      var r = cast(part, HelicalRack);
      return {
        length: r.length(),
        width: r.n('faceWidth'),
        teeth: r.parameterCount('teeth'),
        helix: r.n('helixAngle'),
        hand: r.parameterToken('hand') == 'right' ? 1 : -1
      };
    }
    throw new TransmissionDesignError('Rack drive needs a straight or helical rack');
  }
  /** Engineering mesh properties stay explicit assumptions, distinct from sourced stock/ratings. */
  public static function nominalHelical(part:MachineComponent):HelicalRack {
    if ((part is GearRackRun)) return cast(part, GearRackRun).nominalRack();
    if ((part is GearRack)) return cast(part, GearRack).nominalRack();
    if ((part is HelicalRack)) return cast(part, HelicalRack);
    throw new TransmissionDesignError("Rack has no helical mesh model");
  }
  public static function relation(pinion:MachineComponent,
      rack:Null<MachineComponent>, alignment:Float):TransmissionRelation {
    if ((rack is GearRackRun)) return relation(pinion, cast(rack, GearRackRun).nominalRack(), alignment);
    if ((rack is GearRack)) return relation(pinion, cast(rack, GearRack).nominalRack(), alignment);
    if ((pinion is SpurGear)) {
      if (rack != null && !(rack is Rack)) throw new TransmissionDesignError('Straight pinion needs a straight rack');
      var straightRack:Null<Rack> = rack == null ? null : cast(rack, Rack);
      return Rack.relation(cast(pinion, SpurGear), straightRack, alignment);
    }
    if (!(pinion is HelicalPinion) || rack == null || !(rack is HelicalRack))
      throw new TransmissionDesignError('Helical drive needs both matching physical rack and pinion');
    return cast(rack, HelicalRack).relation(cast(pinion, HelicalPinion), alignment);
  }
}
