package materia.machine.assembly;

import materia.assembly.AssemblyDefinition.AssemblyJointRole;
import materia.assembly.AssemblyFrames;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.cad.modeling.AssemblyModel;
import materia.cad.modeling.Vector;
import materia.machine.assembly.JointFasteners.FastenerDerivation;
import materia.machine.assembly.JointFasteners.FastenerOptions;
import materia.machine.assembly.MachineAssembly.AssemblyBomMass;
import materia.machine.assembly.MachineAssemblySnapshot.same;
import materia.machine.component.BomItem;
import materia.machine.component.MachineComponent;

/** Flattening, fastener derivation, BOM tree export, and `AssemblyModel` population for `MachineAssembly`. */
class MachineAssemblyExport {
  public static function deriveFasteners(assembly:MachineAssembly, ?options:FastenerOptions):FastenerDerivation {
    if (assembly.fastenersDerived != null) throw "The joint fasteners of this assembly are already derived";
    final derived = JointFasteners.deriveOverlay(assembly, options);
    derived.fasteners.require();
    for (line in derived.fasteners.lines()) assembly.addBomItem(line.item, line.quantity);
    // The derived holes become part of the parts' geometry, so the solids and every export show what the joints need.
    for (entry in assembly.components()) {
      final cuts = derived.overlay.cutsFor(entry.id);
      if (cuts.length > 0) entry.component.machine(cuts);
    }
    assembly.fastenersDerived = derived.fasteners;
    return derived.fasteners;
  }

  public static function checkJointLoads(assembly:MachineAssembly,
      loads:Array<materia.machine.assembly.JointSlip.JointLoad>):Void {
    final derivation = assembly.fastenersDerived;
    if (derivation == null) throw "The joint fasteners of this assembly are not derived yet";
    final before = derivation.diagnostics.items.length;
    final members = Map<String, MachineComponent>();
    for (entry in assembly.components()) members.set(entry.id, entry.component);
    JointFasteners.slip(derivation, loads, members);
    final errors = [for (item in derivation.diagnostics.items.slice(before)) if (item.severity
      == materia.machine.assembly.Diagnostics.DiagnosticSeverity.Error) item.message];
    if (errors.length > 0) throw errors.join("\n");
  }

  public static function addBomItem(assembly:MachineAssembly,
      item:BomItem,
      quantity:Int = 1,
      mass:AssemblyBomMass = Unknown):Void {
    if (item == null || quantity <= 0) throw "Assembly BOM entry needs an item and positive quantity";
    switch mass {
      case Point(kg, centre) | Attached(kg, _, centre):
        if (!Math.isFinite(kg) || kg <= 0 || centre == null || !Math.isFinite(centre.x) || !Math.isFinite(centre.y)
          || !Math.isFinite(centre.z)) {
          throw "Assembly BOM mass and centre must be finite and positive";
        }
      case Unknown:
    }
    if (mass is Attached(_, instanceId, _)) {
      assembly.requireMember(instanceId);
    }
    assembly.inventory.items.push({item: item, quantity: quantity, mass: mass});
    assembly.changed();
  }

  public static function manufacturingRoutes(assembly:MachineAssembly):Array<{
    partNumber:String,
    route:materia.machine.component.ManufacturingRoute
  }> {
    final seen = Map<String, Bool>();
    final result:Array<{partNumber:String, route:materia.machine.component.ManufacturingRoute}> = [];
    for (member in assembly.flat().members) {
      final route = materia.machine.component.ManufacturingRoute.of(member.component);
      if (route == null) continue;
      final item = member.component.bom;
      final procurement = item.procurement;
      final process = procurement == null
        ? null : materia.machine.component.Procurement.ProcurementCodec.document(procurement).process;
      if (process != route.process())
        throw 'Part "${item.partNumber}" routes as "${route.process()}" but its Make process is "$process"';
      if (seen.exists(item.partNumber)) continue;
      seen.set(item.partNumber, true);
      result.push({partNumber: item.partNumber, route: route});
    }
    return result;
  }

  public static function bomTree(assembly:MachineAssembly, prefix:String):BomDocument.BomAssemblyNode {
    final node = BomDocument.BomAssemblyNode(prefix);
    for (id in assembly.mechanical.order) {
      final path = prefix == "" ? id : prefix + "/" + id;
      final member = assembly.mechanical.member(id);
      if (member != null) {
        final included = materia.machine.component.IncludedInPurchase.of(member.component);
        final item = member.component.bom;
        if (item.typeId == null && member.component.drawingNumber == null) {
          if (item.procurement is Make(_)) {
            throw 'Made component at "$path" requires a drawing number';
          }
        }
        node.lines.push(BomDocument.occurrence(item, Member, path, 1,
          included?.ownerPartNumber));
      } else {
        final child = assembly.mechanical.requireSubassembly(id);
        node.children.push(bomTree(child.assembly, path));
      }
    }
    for (i in 0...assembly.inventory.items.length) {
      final entry = assembly.inventory.items[i];
      final path = (prefix == "" ? "" : prefix + "/") + "@inventory/" + i;
      node.lines.push(BomDocument.occurrence(entry.item, Inventory, path, entry.quantity, null));
    }
    return node;
  }

  /** Populate an existing model. All member and joint ids receive the supplied prefix. */
  public static function addTo(assembly:MachineAssembly,
      model:AssemblyModel,
      prefix:String,
      ?pose:AssemblyFrame):Void {
    final flat = assembly.derived();
    final structure = Diagnostics();
    MechanicalAssembly.checkStructure(flat, structure);
    structure.throwIfErrors();
    assembly.diagnostics.throwIfErrors();
    flat.diagnostics.throwIfErrors();
    final mechanical = flat.definition;
    for (occurrence in mechanical.occurrences) {
      final localPose = pose == null ? occurrence.initialPose : AssemblyFrames.compose(pose, occurrence.initialPose);
      final id = MachineAssembly.join(prefix, occurrence.id);
      model.add(id, localPose);
      for (connector in flat.requireDefinition(occurrence.definition).connectors) {
        model.connector(id,
          connector.name,
          connector.frame);
      }
    }
    for (joint in mechanical.joints) {
      if (joint.role == AssemblyJointRole.Tree) {
        model.mateOnAxis(MachineAssembly.join(prefix, joint.id),
          joint.type,
          {occurrence: MachineAssembly.join(prefix, joint.parent), connector: joint.parentConnector},
          {occurrence: MachineAssembly.join(prefix, joint.child), connector: joint.childConnector},
          joint.axis,
          joint.defaultValue,
          joint.limits);
      }
      else {
        model.constrainOnAxis(MachineAssembly.join(prefix, joint.id),
          joint.type,
          {occurrence: MachineAssembly.join(prefix, joint.parent), connector: joint.parentConnector},
          {occurrence: MachineAssembly.join(prefix, joint.child), connector: joint.childConnector},
          joint.axis,
          joint.closureTolerance,
          joint.limits);
      }
      if (joint.passive == true) model.setPassive(MachineAssembly.join(prefix, joint.id));
      final stop = joint.stop;
      if (stop != null) model.setJointStop(MachineAssembly.join(prefix, joint.id), stop);
    }
    for (occurrence in mechanical.occurrences) {
      if (occurrence.grounded == true) {
        model.ground(MachineAssembly.join(prefix,
          occurrence.id));
      }
    }
    if (mechanical.couplings != null) {
      for (coupling in mechanical.couplings) {
        model.couple(MachineAssembly.join(prefix,
          coupling.id),
          MachineAssembly.join(prefix, coupling.source),
          MachineAssembly.join(prefix, coupling.target),
          coupling.ratio,
          coupling.offset,
          {
            efficiency: coupling.efficiency,
            stiffness: coupling.stiffness,
            backlash: coupling.backlash,
            drag: coupling.drag,
            assumed: coupling.assumed,
            assumptions: coupling.assumptions,
            dampingRatio: coupling.dampingRatio,
            stiffnessLaw: coupling.stiffnessLaw == null
              ? null : materia.assembly.AssemblyDefinitionFlattener.copyComplianceLaw(coupling.stiffnessLaw,
              id -> MachineAssembly.join(prefix, id)),
            calibration: coupling.calibration == null
              ? null : materia.assembly.BeltCalibration.BeltCalibrations.copy(coupling.calibration,
              id -> MachineAssembly.join(prefix, id))
          });
      }
    }
    if (mechanical.elasticNetworks != null) {
      for (network in mechanical.elasticNetworks) {
        model.addElasticNetwork(materia.assembly.AssemblyDefinitionFlattener.copyElasticNetwork(network,
          id -> MachineAssembly.join(prefix, id)));
      }
    }
    if (mechanical.switches != null) {
      for (contact in mechanical.switches) {
        model.addSwitch(DriveSystem.copySwitch(contact,
          id -> MachineAssembly.join(prefix, id)));
      }
    }
    final compiled = DriveSystem.compileMotors(flat);
    for (actuator in compiled.actuators) {
      var copy = materia.assembly.AssemblyDefinitionFlattener.copyActuator(actuator,
        MachineAssembly.join(prefix, actuator.id),
        MachineAssembly.join(prefix, actuator.joint),
        prefix == "" ? "" : prefix + "/");
      if (actuator.encoder != null) {
        copy = {
          id: copy.id,
          joint: copy.joint,
          maxEffort: copy.maxEffort,
          maxRate: copy.maxRate,
          rotorInertia: copy.rotorInertia,
          fullStepsPerRevolution: copy.fullStepsPerRevolution,
          drive: copy.drive,
          torqueSpeed: copy.torqueSpeed,
          holdingTorque: copy.holdingTorque,
          ratedTorque: copy.ratedTorque,
          peakTorque: copy.peakTorque,
          ratedSpeed: copy.ratedSpeed,
          maxSpeed: copy.maxSpeed,
          encoderCounts: copy.encoderCounts,
          servoStiffness: copy.servoStiffness,
          servoDamping: copy.servoDamping,
          encoder: MachineAssembly.join(prefix, actuator.encoder),
          gearRatio: copy.gearRatio,
          gearEfficiency: copy.gearEfficiency,
          assumed: copy.assumed,
          microsteps: copy.microsteps,
          maxStepRate: copy.maxStepRate,
          assumptions: copy.assumptions,
          positionLoopRate: copy.positionLoopRate,
          processVelocity: copy.processVelocity,
          brake: copy.brake,
          cylinder: copy.cylinder,
          gearStiffness: copy.gearStiffness,
          servoEncoderPlacement: copy.servoEncoderPlacement,
          servoBandwidthHz: copy.servoBandwidthHz,
          servoDampingRatio: copy.servoDampingRatio
        };
      }
      model.actuateDrive(copy);
    }
    for (encoder in compiled.encoders) {
      model.addEncoder(materia.assembly.AssemblyDefinitionFlattener.copyEncoder(encoder,
        MachineAssembly.join(prefix, encoder.id),
        MachineAssembly.join(prefix, encoder.joint)));
    }
    for (sensor in compiled.sensors) {
      model.addSensor(materia.assembly.AssemblyDefinitionFlattener.copySensor(sensor,
        sensor.id,
        prefix));
    }
    final biases = DriveSystem.compileCounterbalances(flat);
    for (joint => force in biases) model.setJointBias(MachineAssembly.join(prefix, joint), force);
  }

  public static function flattenInto(assembly:MachineAssembly,
      flat:FlatAssembly,
      prefix:String,
      pose:Null<AssemblyFrame>,
      top:Bool):Void {
    final map = prefix == "" ? same : (id:String) -> prefix + "/" + id;
    for (id in assembly.mechanical.order) {
      final member = assembly.mechanical.member(id);
      if (member != null) {
        flat.addMember(map(id),
          member.component,
          pose == null ? member.pose : AssemblyFrames.compose(pose, member.pose),
          prefix);
        continue;
      }
      final entry = assembly.mechanical.requireSubassembly(id);
      final local = entry.pose ?? AssemblyFrames.identity();
      flattenInto(entry.assembly,
        flat,
        map(id),
        pose == null ? local : AssemblyFrames.compose(pose, local),
        false);
    }
    for (entry in assembly.mechanical.memberConnectors) {
      flat.addConnector(map(entry.instanceId),
        entry.name,
        entry.frame);
    }
    for (joint in assembly.mechanical.joints) {
      final copy = MechanicalAssembly.copyJoint(joint, map);
      flat.definition.joints.push({
        id: copy.id,
        type: copy.type,
        role: copy.role,
        parent: copy.parent,
        parentConnector: copy.parentConnector,
        child: copy.child,
        childConnector: copy.childConnector,
        axis: copy.axis,
        limits: copy.limits,
        defaultValue: copy.defaultValue,
        closureTolerance: copy.closureTolerance,
        driven: copy.driven,
        includePath: prefix,
        passive: copy.passive,
        stop: copy.stop,
        biasForce: copy.biasForce
      });
    }
    if (assembly.mechanical.couplings.length > 0) {
      final couplings = flat.definition.couplings;
      if (couplings == null) throw "Missing couplings list on FlatAssembly";
      for (coupling in assembly.mechanical.couplings) couplings.push(MechanicalAssembly.copyCoupling(coupling, map));
    }
    for (entry in assembly.services.connections) {
      flat.connections.push({
        id: map(entry.id),
        fromInstance: map(entry.fromInstance),
        fromPort: entry.fromPort,
        toInstance: map(entry.toInstance),
        toPort: entry.toPort
      });
    }
    if (top) {
      for (entry in assembly.services.exposures) {
        flat.portExposures.push({
          name: entry.name,
          instanceId: entry.instanceId,
          portName: entry.portName
        });
      }
    }
    for (entry in assembly.drives.transmissions) flat.transmissions.push(DriveSystem.copyTransmission(entry, map));
    for (r in assembly.designRequirementList) {
      flat.designRequirements.push(materia.machine.design.DesignRequirements.copy(r,
        map,
        pose));
    }
    for (entry in assembly.drives.beltPaths) flat.beltPaths.push(DriveSystem.copyBeltPath(entry, map));
    for (entry in assembly.drives.motors) flat.motors.push(DriveSystem.copyMotor(entry, map));
    for (entry in assembly.drives.encoders) flat.encoders.push(DriveSystem.copyEncoder(entry, map));
    for (entry in assembly.drives.cylinders) flat.cylinders.push(DriveSystem.copyCylinder(entry, map));
    for (entry in assembly.drives.counterbalances) {
      flat.counterbalances.push(DriveSystem.copyCounterbalance(entry,
        map));
    }
    for (entry in assembly.drives.sensors) flat.sensors.push(DriveSystem.copySensor(entry, map));
    for (entry in assembly.drives.switchSources) flat.switchSources.push(DriveSystem.copySwitchSource(entry, map));
    for (entry in assembly.drives.switches) flat.switches.push(DriveSystem.copySwitch(entry, map));
    for (entry in assembly.inventory.items) {
      flat.bomItems.push({item: entry.item,
        quantity: entry.quantity, mass: switch entry.mass {
          case Unknown:
            Unknown;
          case Attached(kg, instanceId, centre):
            Attached(kg, map(instanceId), centre);
          case Point(kg, centre):
            if (pose == null) {
              Point(kg, centre);
            }
            else {
              final point = AssemblyFrames.transformPoint(pose, centre.x, centre.y, centre.z);
              Point(kg, Vector(point.x, point.y, point.z));
            }
        }
      });
    }
  }
}
