package materia.machine.assembly;

import materia.assembly.AssemblyFrames;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.cad.InertiaTensor;
import materia.cad.modeling.Vector;
import materia.machine.assembly.FlatAssembly.BomEntry;
import materia.machine.assembly.MachineAssembly.MachineAssemblyMassProperties;
import materia.machine.component.Bom;
import materia.machine.component.MassProperties;

/**
 * One level's BOM lines beyond its members (hoses, wire, consumables), each with an optional point
 * mass, and the mass and BOM of a flattened assembly.
 */
class AssemblyInventory {
  public final items:Array<BomEntry> = [];

  public function new() {}

  public static function billOfMaterials(flat:FlatAssembly):Bom {
    final result = Bom();
    for (member in flat.members) result.addComponent(member.component);
    for (entry in flat.bomItems) result.add(entry.item, entry.quantity);
    return result;
  }

  /** Posed component masses and BOM point masses; BOM lines with no mass model are listed apart. */
  public static function massProperties(flat:FlatAssembly,
      poses:Map<String, AssemblyFrame>,
      cache:Map<String, MassProperties>):MachineAssemblyMassProperties {
    var mass = 0.0;
    var weightedX = 0.0;
    var weightedY = 0.0;
    var weightedZ = 0.0;
    final posed:Array<{id:String, properties:MassProperties, pose:AssemblyFrame, centre:Vector}> = [];
    for (member in flat.members) {
      final key = MachineAssembly.definitionKey(member.id, member.component);
      var properties = cache.get(key);
      if (properties == null) {
        properties = member.component.massProperties();
        cache.set(key, properties);
      }
      final pose = poses.get(member.id);
      if (pose == null) throw 'Missing solved pose for "${member.id}"';
      final centre = properties.centreOfMass;
      final world = AssemblyFrames.transformPoint(pose, centre.x, centre.y, centre.z);
      posed.push({id: member.id, properties: properties, pose: pose, centre: Vector(world.x, world.y, world.z)});
      mass += properties.mass;
      weightedX += properties.mass * world.x;
      weightedY += properties.mass * world.y;
      weightedZ += properties.mass * world.z;
    }
    final unaccounted:Array<String> = [];
    final bomPoints:Array<{mass:Float, centre:Vector}> = [];
    for (entry in flat.bomItems) {
      switch entry.mass {
        case Unknown:
          if (!unaccounted.contains(entry.item.partNumber)) unaccounted.push(entry.item.partNumber);
        case Point(kg, centre) | Attached(kg, _, centre):
          final worldCentre = switch entry.mass {
            case Attached(_, instanceId, _):
              final pose = poses.get(instanceId);
              if (pose == null) throw 'Missing solved pose for "$instanceId"';
              final point = AssemblyFrames.transformPoint(pose, centre.x, centre.y, centre.z);
              Vector(point.x, point.y, point.z);
            case _:
              centre;
          };
          final itemMass = kg * entry.item.quantity * entry.quantity;
          bomPoints.push({mass: itemMass, centre: worldCentre});
          mass += itemMass;
          weightedX += itemMass * worldCentre.x;
          weightedY += itemMass * worldCentre.y;
          weightedZ += itemMass * worldCentre.z;
      }
    }
    final combinedCentre = mass == 0 ? Vector() : Vector(weightedX / mass, weightedY / mass, weightedZ / mass);
    var inertia = InertiaTensor.zero();
    final unaccountedInertia:Array<String> = [];
    for (entry in posed) {
      final tensor = entry.properties.inertia;
      if (tensor == null) {
        unaccountedInertia.push(entry.id);
        continue;
      }
      final pose = entry.pose;
      final centre = entry.centre;
      inertia = inertia.add(tensor.rotated(pose.qx, pose.qy, pose.qz, pose.qw).shifted(entry.properties.mass,
        centre.x - combinedCentre.x,
        centre.y - combinedCentre.y,
        centre.z - combinedCentre.z));
    }
    // BOM-only masses are represented as point masses at their declared centres.
    for (point in bomPoints) {
      inertia = inertia.shifted(point.mass,
        point.centre.x - combinedCentre.x,
        point.centre.y - combinedCentre.y,
        point.centre.z - combinedCentre.z);
    }
    return {
      mass: mass,
      centreOfMass: combinedCentre,
      inertia: unaccountedInertia.length == 0 ? inertia : null,
      unaccounted: unaccounted,
      unaccountedInertia: unaccountedInertia
    };
  }
}
