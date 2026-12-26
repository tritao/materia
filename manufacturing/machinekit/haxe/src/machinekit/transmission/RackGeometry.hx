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
    if (part is SpurGear) {
      return {
        diameter: part.pitchDiameter,
        moduleSize: part.moduleSize,
        teeth: part.teeth,
        width: part.faceWidth,
        helix: 0.0,
        hand: 0
      };
    }
    if (part is HelicalPinion) {
      return {
        diameter: part.pitchDiameter(),
        moduleSize: part.transverseModule(),
        teeth: part.parameterCount('teeth'),
        width: part.n('faceWidth'),
        helix: part.n('helixAngle'),
        hand: part.handSign()
      };
    }
    throw new TransmissionDesignError('Rack drive needs a straight or helical pinion');
  }
  public static function rack(part:MachineComponent):{length:Float,
    width:Float, teeth:Int, helix:Float, hand:Int} {
    if (part is GearRackRun) {
      return {
        length: part.length,
        width: part.section.spec.faceWidthMm,
        teeth: part.count * part.section.spec.teeth,
        helix: part.section.helixAngle(),
        hand: 1
      };
    }
    if (part is GearRack) {
      return {
        length: part.spec.lengthMm,
        width: part.spec.faceWidthMm,
        teeth: part.spec.teeth,
        helix: part.helixAngle(),
        hand: 1
      };
    }
    if (part is Rack) {
      return {length: part.length, width: part.faceWidth, teeth: part.teethCount, helix: 0.0, hand: 0};
    }
    if (part is HelicalRack) {
      return {
        length: part.length(),
        width: part.n('faceWidth'),
        teeth: part.parameterCount('teeth'),
        helix: part.n('helixAngle'),
        hand: part.parameterToken('hand') == 'right' ? 1 : -1
      };
    }
    throw new TransmissionDesignError('Rack drive needs a straight or helical rack');
  }
  /** Engineering mesh properties stay explicit assumptions, distinct from sourced stock/ratings. */
  public static function nominalHelical(part:MachineComponent):HelicalRack {
    if (part is GearRackRun) return part.nominalRack();
    if (part is GearRack) return part.nominalRack();
    if (part is HelicalRack) return part;
    throw new TransmissionDesignError("Rack has no helical mesh model");
  }
  public static function relation(pinion:MachineComponent,
      rack:Null<MachineComponent>, alignment:Float):TransmissionRelation {
    if (rack is GearRackRun) return relation(pinion, rack.nominalRack(), alignment);
    if (rack is GearRack) return relation(pinion, rack.nominalRack(), alignment);
    if (pinion is SpurGear) {
      var straightRack:Null<Rack> = null;
      if (rack != null) {
        straightRack = rack as? Rack ?? throw new TransmissionDesignError('Straight pinion needs a straight rack');
      }
      return Rack.relation(pinion, straightRack, alignment);
    }
    if ((pinion is HelicalPinion) && (rack is HelicalRack)) return rack.relation(pinion, alignment);
    throw new TransmissionDesignError('Helical drive needs both matching physical rack and pinion');
  }
}
