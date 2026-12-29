package materia.machine.assembly;

import materia.assembly.AssemblyDefinition;
import materia.assembly.AssemblyDefinition.AssemblyComponentDefinition;
import materia.assembly.AssemblyDefinitionCodec;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.machine.assembly.MachineAssembly.AssemblyBomMass;
import materia.machine.assembly.MachineAssembly.MachineAssemblyComponent;
import materia.machine.assembly.MachineAssemblyDescription.BeltPathRecord;
import materia.machine.assembly.MachineAssemblyDescription.EncoderRecord;
import materia.machine.assembly.MachineAssemblyDescription.MotorRecord;
import materia.machine.assembly.MachineAssemblyDescription.PortConnectionRecord;
import materia.machine.assembly.MachineAssemblyDescription.PortExposureRecord;
import materia.machine.assembly.MachineAssemblyDescription.TransmissionRecord;
import materia.machine.component.BomItem;
import materia.machine.component.MachineComponent;

typedef BomEntry = {
  var item:BomItem;
  var quantity:Int;
  var mass:AssemblyBomMass;
}

/**
 * An assembly and all of its subassemblies in one namespace of member paths. Checks, transmissions,
 * motors, mass and every export work on this view; `MachineAssembly` builds it and drops it on edit.
 */
class FlatAssembly {
  public final members:Array<MachineAssemblyComponent> = [];
  public final designRequirements:Array<materia.machine.design.DesignRequirement> = [];
  /** Occurrences, connectors, joints and couplings with path ids; derived couplings once `derived`. */
  public var definition:AssemblyDefinition;
  public final connections:Array<PortConnectionRecord> = [];
  /** The ports the assembly itself exposes; a subassembly's own exposures are internal here. */
  public final portExposures:Array<PortExposureRecord> = [];
  public final transmissions:Array<TransmissionRecord> = [];
  public final beltPaths:Array<BeltPathRecord> = [];
  public final motors:Array<MotorRecord> = [];
  public final encoders:Array<EncoderRecord> = [];
  public final cylinders:Array<materia.machine.assembly.MachineAssemblyDescription.CylinderRecord> = [];
  public final counterbalances:Array<materia.machine.assembly.MachineAssemblyDescription.CounterbalanceRecord> = [];
  public final sensors:Array<materia.assembly.AssemblyDefinition.AssemblySensor> = [];
  public final switchSources:Array<materia.machine.assembly.MachineAssemblyDescription.SwitchSourceRecord> = [];
  public final switches:Array<materia.assembly.AssemblyDefinition.AssemblySwitch> = [];
  public final bomItems:Array<BomEntry> = [];
  /** Findings from working the transmission couplings out from their parts. */
  public final diagnostics:Diagnostics = Diagnostics();
  /** Whether `DriveSystem.derive` has written the transmissions into `definition`. */
  public var derived:Bool = false;
  final memberById:Map<String, MachineComponent> = [];
  final definitionById:Map<String, AssemblyComponentDefinition> = [];

  public function new() {
    definition = {
      schemaVersion: AssemblyDefinitionCodec.VERSION,
      id: "assembly",
      lengthUnit: "mm",
      definitions: [],
      occurrences: [],
      joints: [],
      couplings: []
    };
  }

  public function addMember(id:String, component:MachineComponent, pose:AssemblyFrame, includePath:String = ""):Void {
    members.push({id: id, component: component});
    memberById.set(id, component);
    final flange = materia.machine.component.RobotFlangeFacet.of(component);
    final collision = materia.machine.component.CollisionHullFacet.of(component);
    final entry:AssemblyComponentDefinition = {
      id: id,
      connectors: [for (connector in component.connectors()) {
        name: connector.name, frame: connector.frame
      }],
      robotFlangeConnector: flange?.connector,
      collisionHulls: collision == null ? null : [for (hull in collision.hulls) hull.copy()]
    };
    definition.definitions.push(entry);
    definitionById.set(id, entry);
    definition.occurrences.push({id: id, definition: id, initialPose: pose, includePath: includePath});
  }

  public function addConnector(id:String, name:String, frame:AssemblyFrame):Void requireDefinition(id).connectors.push({
    name: name,
    frame: frame
  });

  public function hasMember(id:String):Bool return memberById.exists(id);

  public function member(id:String):MachineComponent {
    final component = memberById.get(id);
    if (component == null) throw 'Unknown assembly member "$id"';
    return component;
  }

  public function requireDefinition(id:String):AssemblyComponentDefinition {
    final entry = definitionById.get(id);
    if (entry == null) throw 'Missing mechanical definition "$id"';
    return entry;
  }

  public function occurrencePose(id:String):AssemblyFrame {
    for (occurrence in definition.occurrences) {
      if (occurrence.id == id) return occurrence.initialPose;
    }
    throw 'Missing mechanical occurrence "$id"';
  }
}
