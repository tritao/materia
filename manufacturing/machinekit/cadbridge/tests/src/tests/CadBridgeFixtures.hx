package tests;

import cadkit.InertiaTensor;
import cadkit.modeling.Vector;
import cadkit.parametric.Feature;
import cadkit.parametric.recording.DocumentBuilder;
import machinekit.component.ComponentDetail;
import machinekit.component.MachineComponent;
import machinekit.component.PortInterface;
import machinekit.component.PortKind;
import machinekit.component.PortRole;
import machinekit.welding.WeldingInterfaces;
import materia.assembly.AssemblyFrames;

class BridgeMassPart extends MachineComponent {
  public function new(withInertia:Bool) {
    super("BRIDGE-MASS", "declared bridge mass", "steel", true);
    declareMass(2,
      new Vector(100, 0, 50),
      withInertia ? new InertiaTensor(2000000, 250000, 0, 3000000, 0, 4000000) : null);
  }
}

class BridgeCollisionBlock extends MachineComponent {
  final width:Float;
  final depth:Float;
  final height:Float;

  public function new(width:Float, depth:Float, height:Float, endX:Float) {
    super("BRIDGE-COLLISION-BLOCK", "collision test block", "steel", true);
    this.width = width;
    this.depth = depth;
    this.height = height;
    addConnector("mount", Mount, AssemblyFrames.identity());
    addConnector("end", Mount, AssemblyFrames.translation(endX, 0, 0));
    addConnector("sensor", Mount, AssemblyFrames.translation(300, 0, 0));
    declareMass(1, new Vector(), InertiaTensor.zero());
  }

  override public function record(b:DocumentBuilder, detail:ComponentDetail):Null<Feature> return b.block(width, depth,
    height);
}

class BridgeEndEffectorPart extends MachineComponent {
  public function new() {
    super("BRIDGE-EOAT", "bridge end effector", "steel", true);
    addConnector("mount", Mount, AssemblyFrames.axial(10, 0, 0));
    addConnector("contact", Face, AssemblyFrames.axial(10, 0, 30));
    declareMass(2, new Vector(0, 0, 0), new InertiaTensor(2000000, 0, 0, 3000000, 0, 4000000));
  }

  override public function record(b:DocumentBuilder, detail:ComponentDetail):Null<Feature> return b.block(20, 10, 30);
}

class BridgeServiceSourcePart extends MachineComponent {
  public function new() {
    super("BRIDGE-SERVICE-SOURCE", "service source fixture", "steel", true);
    addConnector("mount", Mount, AssemblyFrames.axial(0, 0, 0));
    addConnector("contact", Face, AssemblyFrames.axial(0, 0, 10));
    addPort({name: "air", kind: Pneumatic, role: Supply, iface: Unspecified, required: false});
    for (name in ["open", "close"]) {
      addPort({
        name: name,
        kind: Signal,
        role: Supply,
        iface: Plug("24V-input", 2),
        required: false
      });
    }
    addPort({name: "valveCommand", kind: Signal, role: Supply, iface: Plug("digital-valve", 2), required: false});
    declareMass(1, new Vector(0, 0, 5), InertiaTensor.zero());
  }

  override public function record(b:DocumentBuilder, detail:ComponentDetail):Null<Feature> return b.block(10, 10, 10);
}

class BridgeWelderSourcePart extends MachineComponent {
  public function new() {
    super("BRIDGE-WELDER-SOURCE", "welding service source fixture", "steel", true);
    addConnector("mount", Mount, AssemblyFrames.axial(0, 0, 0));
    addConnector("contact", Face, AssemblyFrames.axial(0, 0, 10));
    addPort({name: "power",
      kind: ElectricalPower, role: Supply, iface: WeldingInterfaces.weldCable(), required: false});
    addPort({name: "gas", kind: Gas, role: Supply, iface: WeldingInterfaces.gas(), required: false});
    addPort({name: "wire", kind: Wire, role: Supply, iface: WeldingInterfaces.wireLiner(), required: false});
    addPort({name: "control", kind: Signal, role: Supply, iface: WeldingInterfaces.control(), required: false});
    declareMass(1, new Vector(0, 0, 5), InertiaTensor.zero());
  }

  override public function record(b:DocumentBuilder, detail:ComponentDetail):Null<Feature> return b.block(10, 10, 10);
}

class BridgePayloadPart extends MachineComponent {
  public function new() {
    super("BRIDGE-PAYLOAD", "payload conversion fixture", "steel", true);
    addConnector("mount", Mount, AssemblyFrames.identity());
    declareMass(2, new Vector(0, 100, 0), new InertiaTensor(1000000, 0, 0, 2000000, 0, 3000000));
  }

  override public function record(b:DocumentBuilder, detail:ComponentDetail):Null<Feature> return b.block(20, 20, 20);
}

class BridgeRuntimePart extends MachineComponent {
  final length:Float;

  public function new(gripper:Bool, vacuum:Bool) {
    super(gripper && vacuum ? "BRIDGE-COMBO" : gripper ? "BRIDGE-GRIPPER" : "BRIDGE-CUP",
      "runtime bridge fixture",
      "steel",
      true);
    length = gripper ? 60 : 25;
    addConnector("mount", Mount, AssemblyFrames.axial(10, 0, 0));
    addConnector("contact", Face, AssemblyFrames.axial(10, 0, length));
    if (gripper) {
      addPort({
        name: "openSupply",
        kind: PortKind.Pneumatic,
        role: PortRole.Supply,
        iface: PortInterface.Unspecified,
        required: false
      });
      addPort({
        name: "closeSupply",
        kind: PortKind.Pneumatic,
        role: PortRole.Supply,
        iface: PortInterface.Unspecified,
        required: false
      });
      addPort({
        name: "open",
        kind: PortKind.Pneumatic,
        role: PortRole.Consumer,
        iface: PortInterface.Unspecified,
        required: true
      });
      addPort({
        name: "close",
        kind: PortKind.Pneumatic,
        role: PortRole.Consumer,
        iface: PortInterface.Unspecified,
        required: true
      });
    }
    if (vacuum) {
      addPort({
        name: "vacuumSupply",
        kind: PortKind.Vacuum,
        role: PortRole.Supply,
        iface: PortInterface.Unspecified,
        required: false
      });
      addPort({
        name: "vacuum",
        kind: PortKind.Vacuum,
        role: PortRole.Consumer,
        iface: PortInterface.Unspecified,
        required: true
      });
    }
    declareMass(gripper && vacuum ? 4 : gripper ? 3 : 1,
      new Vector(0, 0, length / 2),
      new InertiaTensor(2000000, 0, 0, 3000000, 0, 4000000));
  }

  override public function record(b:DocumentBuilder, detail:ComponentDetail):Null<Feature> return b.block(20, 10,
    length);
}
