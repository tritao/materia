package materia.machine.assembly;

import materia.machine.assembly.MachineAssemblyDescription.TransmissionRecord;
import materia.machine.assembly.Sense.SenseTools;
import materia.machine.component.MachineComponent;
import materia.machine.motion.transmission.RackGeometry;
import materia.machine.motion.transmission.RollerChainSource;
import materia.machine.motion.transmission.Sprocket;
import materia.machine.motion.transmission.SpurGear;
import materia.machine.motion.transmission.TimingBelt;
import materia.machine.motion.transmission.TimingPulley;
import materia.machine.motion.transmission.TransmissionDesignError;
import materia.machine.motion.transmission.TransmissionRelation;
import materia.material.ValueBasis;

/** Resolve a saved source against the assembly's current members. */
class TransmissionResolver {
  public static function resolve(record:TransmissionRecord, member:(String) -> MachineComponent):TransmissionRelation {
    if (record.stiffness != null
      && (!(record.stiffness > 0) || !Math.isFinite(record.stiffness))) {
      throw "Transmission stiffness must be positive";
    }
    if (record.backlash != null
      && (record.backlash < 0 || !Math.isFinite(record.backlash))) {
      throw "Transmission backlash must be non-negative";
    }
    if (record.drag != null
      && (record.drag < 0 || !Math.isFinite(record.drag))) {
      throw "Transmission drag must be non-negative";
    }
    if (record.dampingRatio != null && (record.dampingRatio < 0
      || !Math.isFinite(record.dampingRatio))) {
      throw "Transmission damping ratio must be non-negative";
    }
    final alignment = SenseTools.sign(record.sense);
    function gear(id:String):SpurGear {
      return member(id) as? SpurGear
        ?? throw TransmissionDesignError('Transmission "${record.coupling}": "$id" is not a spur gear');
    }
    final relation = switch record.source {
      case LeadScrew(screwId, nutId):
        final screw = member(screwId) as? materia.machine.motion.LeadScrew
          ?? throw TransmissionDesignError("Transmission needs a lead screw");
        final nut = member(nutId) as? materia.machine.motion.LeadScrewNut
          ?? throw TransmissionDesignError("Transmission needs a lead screw nut");
        final result = materia.machine.motion.LeadScrew.relation(screw,
          nut, alignment);
        if (record.near != null && record.far != null) {
          result.followerSpeedCap = screw.criticalSpeed(record.near,
            record.far,
            record.unsupported);
        }
        if (result.followerSpeedCap != null) {
          result.setBasis("followerSpeedCap",
            ValueBasis.Assumed,
            "screw critical-speed margin");
        }
        result;
      case GearMesh(driver, driven):
        GearPair.relation(gear(driver), gear(driven), alignment);
      case RackAndPinion(pinion, rack):
        RackGeometry.relation(member(pinion), rack == null ? null : member(rack), alignment);
      case TimingBelt(beltId, pulleyId) | BeltIdler(beltId, pulleyId):
        final loop = member(beltId) as? TimingBelt
          ?? throw TransmissionDesignError("Transmission needs a timing belt");
        final pulley = member(pulleyId) as? TimingPulley
          ?? throw TransmissionDesignError("Transmission needs a timing pulley");
        TimingBelt.relation(loop, pulley, alignment, switch record.source {
          case BeltIdler(_, _):
            true;
          case _:
            false;
        });
      case BeltReduction(beltId, driverId, drivenId):
        final belt = member(beltId);
        final driver = member(driverId);
        final driven = member(drivenId);
        if (!(belt is TimingBelt) || !(driver is TimingPulley) || !(driven is TimingPulley))
          throw TransmissionDesignError("Belt reduction needs a timing belt and two timing pulleys");
        TimingBelt.reduction(belt, driver, driven, alignment);
      case RollerChain(chain, sprocketId):
        final wheel = member(sprocketId) as? Sprocket
          ?? throw TransmissionDesignError("Transmission needs a sprocket");
        if (chain != null) {
          final source = member(chain) as? RollerChainSource
            ?? throw TransmissionDesignError('Transmission "${record.coupling}": "$chain" is not a roller chain; use a chain matching the sprocket');
          final spec = source.chainSpec();
          if (spec.pitch != wheel.pitch
            || spec.rollerDiameter != wheel.rollerDiameter || (wheel.chain != null && spec.designation != wheel.chain))
            {
            throw TransmissionDesignError('Transmission "${record.coupling}": chain and sprocket differ; update the chain to match the sprocket');
          }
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
  public static function mapSource(source:Transmission, map:(String) -> String):Transmission return switch source {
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
