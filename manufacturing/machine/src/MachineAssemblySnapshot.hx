package materia.machine.assembly;

import materia.machine.component.Bom;
import materia.machine.component.BomItem;
import materia.machine.component.MachineComponent;

/** Deep-copy and snapshot helpers for `MachineAssembly`. */
class MachineAssemblySnapshot {
  /** Copy builder state for a derived assembly or an owned tool snapshot. */
  public static function copyInto(source:MachineAssembly, target:MachineAssembly):Void {
    for (item in source.diagnostics.items) target.diagnostics.add(item.severity, item.code, item.subject, item.message);
    for (id in source.mechanical.order) {
      final member = source.mechanical.member(id);
      if (member != null) {
        target.mechanical.addMember(id, copyComponent(member.component), member.pose);
      }
      else {
        // Subassemblies are owned snapshots that nothing edits, so copies share them.
        final entry = source.mechanical.requireSubassembly(id);
        target.mechanical.addSubassembly({
          id: entry.id,
          assembly: entry.assembly,
          pose: entry.pose == null ? null : entry.pose
        });
      }
    }
    for (id => path in source.memberGroups) target.memberGroups.set(id, path);
    for (id in source.groupIncludes.keys()) target.groupIncludes.set(id, true);
    for (entry in source.mechanical.memberConnectors) {
      target.mechanical.memberConnectors.push({
        instanceId: entry.instanceId,
        name: entry.name,
        frame: entry.frame
      });
    }
    for (entry in source.mechanical.connectorExposures) {
      target.mechanical.connectorExposures.push({
        name: entry.name,
        instanceId: entry.instanceId,
        connectorName: entry.connectorName
      });
    }
    for (joint in source.mechanical.joints) target.mechanical.joints.push(MechanicalAssembly.copyJoint(joint, same));
    for (coupling in source.mechanical.couplings) {
      target.mechanical.couplings.push(MechanicalAssembly.copyCoupling(coupling,
        same));
    }
    for (entry in source.services.connections) {
      target.services.connections.push({
        id: entry.id,
        fromInstance: entry.fromInstance,
        fromPort: entry.fromPort,
        toInstance: entry.toInstance,
        toPort: entry.toPort
      });
    }
    for (entry in source.services.exposures) {
      target.services.exposures.push({
        name: entry.name,
        instanceId: entry.instanceId,
        portName: entry.portName
      });
    }
    for (entry in source.drives.transmissions) {
      target.drives.transmissions.push(DriveSystem.copyTransmission(entry,
        same));
    }
    for (entry in source.drives.beltPaths) target.drives.beltPaths.push(DriveSystem.copyBeltPath(entry, same));
    for (entry in source.drives.motors) target.drives.motors.push(DriveSystem.copyMotor(entry, same));
    for (entry in source.drives.encoders) target.drives.encoders.push(DriveSystem.copyEncoder(entry, same));
    for (entry in source.drives.cylinders) target.drives.cylinders.push(DriveSystem.copyCylinder(entry, same));
    for (entry in source.drives.counterbalances) {
      target.drives.counterbalances.push(DriveSystem.copyCounterbalance(entry,
        same));
    }
    for (entry in source.drives.sensors) target.drives.sensors.push(DriveSystem.copySensor(entry, same));
    for (entry in source.drives.switchSources) {
      target.drives.switchSources.push(DriveSystem.copySwitchSource(entry,
        same));
    }
    for (entry in source.drives.switches) target.drives.switches.push(DriveSystem.copySwitch(entry, same));
    for (r in source.designRequirementList) target.addDesignRequirement(r);
    for (entry in source.inventory.items) {
      target.inventory.items.push({
        item: copyBomItem(entry.item),
        quantity: entry.quantity,
        mass: entry.mass
      });
    }
    target.changed();
  }

  public static function same(id:String):String return id;

  public static function copyComponent(component:MachineComponent):MachineComponent {
    final recipe = component.componentType();
    if (recipe == null) return component;
    final result = recipe.create(component.values());
    result.setMaterial(component.materialSpec());
    // A snapshot retains the derived drilling in both its solid and its hole table.
    final cuts = component.machinedCuts();
    if (cuts.length > 0) result.machine(cuts);
    final included = materia.machine.component.IncludedInPurchase.of(component);
    final copiedIncluded = materia.machine.component.IncludedInPurchase.of(result);
    if (included != null && copiedIncluded == null) result.includedInPurchase(included.ownerPartNumber);
    else if (included != null && copiedIncluded != null && included.ownerPartNumber != copiedIncluded.ownerPartNumber)
      throw 'Conflicting purchase owner while copying "${component.designation}"';
    final collision = materia.machine.component.CollisionHullFacet.of(component);
    if (collision != null && materia.machine.component.CollisionHullFacet.of(result)
      == null) {
      result.attachFacet(materia.machine.component.CollisionHullFacet(collision.hulls));
    }
    return result;
  }

  public static function copyBomItem(item:BomItem):BomItem return {
    partNumber: item.partNumber,
    description: item.description,
    quantity: item.quantity,
    material: item.material,
    familyId: item.familyId,
    manufacturingVariant: item.manufacturingVariant,
    manufacturingProcess: item.manufacturingProcess,
    typeId: item.typeId,
    valuesKey: item.valuesKey,
    fingerprint: item.fingerprint,
    procurement: item.procurement,
    maturity: item.maturity,
    requirements: materia.machine.component.Procurement.ProcurementCodec.copyRequirements(item.requirements),
    properties: Bom.copyPanel(item.properties),
    measure: Bom.copyMeasure(item.measure), cuts: Bom.copyCuts(item.cuts)
  };
}
