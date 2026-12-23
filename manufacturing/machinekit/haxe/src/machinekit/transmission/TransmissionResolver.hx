package machinekit.transmission;

import materialkit.ValueBasis;
import machinekit.transmission.TimingBelt;
import machinekit.assembly.Transmission;
import machinekit.assembly.Sense.SenseTools;
import machinekit.assembly.MachineAssemblyDescription.TransmissionRecord;
import machinekit.component.MachineComponent;

/** Resolve a saved source against the assembly's current members. */
class TransmissionResolver {
  public static function resolve(record:TransmissionRecord, member:String->MachineComponent):TransmissionRelation {
    if (record.stiffness != null
      && (!(record.stiffness > 0) || !Math.isFinite(record.stiffness))) throw "Transmission stiffness must be positive";
    if (record.backlash != null
      && (record.backlash < 0 || !Math.isFinite(record.backlash))) throw "Transmission backlash must be non-negative";
    if (record.drag != null
      && (record.drag < 0 || !Math.isFinite(record.drag))) throw "Transmission drag must be non-negative";
    if (record.dampingRatio != null && (record.dampingRatio < 0
      || !Math.isFinite(record.dampingRatio))) throw "Transmission damping ratio must be non-negative";
    var alignment = SenseTools.sign(record.sense);
    function gear(id:String):SpurGear {
      var part = member(id);
      if (!(part is SpurGear))
        throw new TransmissionDesignError('Transmission "${record.coupling}": "$id" is not a spur gear');
      return cast(part, SpurGear);
    }
    var relation = switch record.source {
      case LeadScrew(screwId, nutId):
        var screw = member(screwId);
        if (!(screw is machinekit.motion.LeadScrew))
          throw new TransmissionDesignError("Transmission needs a lead screw");
        if (!(member(nutId) is machinekit.motion.LeadScrewNut))
          throw new TransmissionDesignError("Transmission needs a lead screw nut");
        var result = machinekit.motion.LeadScrew.relation(cast(screw, machinekit.motion.LeadScrew),
          cast(member(nutId), machinekit.motion.LeadScrewNut), alignment);
        if (record.near != null && record.far != null) result.followerSpeedCap = (cast(screw,
          machinekit.motion.LeadScrew)).criticalSpeed(record.near,
          record.far,
          record.unsupported);
        if (result.followerSpeedCap != null) result.setBasis("followerSpeedCap",
          ValueBasis.Assumed,
          "screw critical-speed margin");
        result;
      case GearMesh(driver, driven):
        GearPair.relation(gear(driver), gear(driven), alignment);
      case RackAndPinion(pinion, rack):
        RackGeometry.relation(member(pinion), rack == null ? null : member(rack), alignment);
      case TimingBelt(beltId, pulleyId) | BeltIdler(beltId, pulleyId):
        var belt = member(beltId), pulley = member(pulleyId);
        if (!(belt is TimingBelt)) throw new TransmissionDesignError("Transmission needs a timing belt");
        if (!(pulley is TimingPulley)) throw new TransmissionDesignError("Transmission needs a timing pulley");
        var loop = cast(belt, TimingBelt);
        TimingBelt.relation(loop, cast(pulley, TimingPulley), alignment, switch record.source {
          case BeltIdler(_, _):
            true;
          case _:
            false;
        });
      case BeltReduction(beltId, driverId, drivenId):
        var belt = member(beltId), driver = member(driverId), driven = member(drivenId);
        if (!(belt is TimingBelt) || !(driver is TimingPulley) || !(driven is TimingPulley))
          throw new TransmissionDesignError("Belt reduction needs a timing belt and two timing pulleys");
        TimingBelt.reduction(cast(belt, TimingBelt), cast(driver, TimingPulley), cast(driven, TimingPulley), alignment);
      case RollerChain(chain, sprocketId):
        var sprocket = member(sprocketId);
        if (!(sprocket is Sprocket)) throw new TransmissionDesignError("Transmission needs a sprocket");
        var wheel = cast(sprocket, Sprocket);
        if (chain != null) {
          var part = member(chain);
          if (!(part is RollerChainSource))
            throw new TransmissionDesignError('Transmission "${record.coupling}": "$chain" is not a roller chain; use a chain matching the sprocket');
          var source = cast(part, RollerChainSource);
          var spec = source.chainSpec();
          if (spec.pitch != wheel.pitch
            || spec.rollerDiameter != wheel.rollerDiameter || (wheel.chain != null && spec.designation != wheel.chain))
            throw new TransmissionDesignError('Transmission "${record.coupling}": chain and sprocket differ; update the chain to match the sprocket');
        }
        Sprocket.relation(wheel, alignment);
    };
    if (record.stiffness != null) {
      relation.stiffness = record.stiffness;
      relation.setBasis("stiffness", ValueBasis.Stated);
    }
    if (record.dampingRatio != null) {
      relation.dampingRatio = record.dampingRatio;
      relation.setBasis("dampingRatio", ValueBasis.Stated);
    }
    if (record.backlash != null) {
      relation.backlash = record.backlash;
      relation.setBasis("backlash", ValueBasis.Stated);
    }
    if (record.drag != null) {
      relation.drag = record.drag;
      relation.setBasis("drag", ValueBasis.Stated);
    }
    return relation;
  }

  /** Keep member references with an included or extracted assembly's namespace. */
  public static function mapSource(source:Transmission, map:String->String):Transmission return switch source {
    case LeadScrew(screw, nut):
      LeadScrew(map(screw), map(nut));
    case GearMesh(driver, driven):
      GearMesh(map(driver), map(driven));
    case RackAndPinion(pinion, rack):
      RackAndPinion(map(pinion), rack == null ? null : map(rack));
    case TimingBelt(belt, pulley):
      TimingBelt(map(belt), map(pulley));
    case BeltReduction(belt, driver, driven):
      BeltReduction(map(belt), map(driver), map(driven));
    case BeltIdler(belt, pulley):
      BeltIdler(map(belt), map(pulley));
    case RollerChain(chain, sprocket):
      RollerChain(chain == null ? null : map(chain), map(sprocket));
  };
}
