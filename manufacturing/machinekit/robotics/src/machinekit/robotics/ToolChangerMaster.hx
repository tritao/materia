package machinekit.robotics;

import cadkit.modeling.Part;
import cadkit.modeling.Vector;
import cadkit.parametric.Feature;
import cadkit.parametric.recording.DocumentBuilder;
import machinekit.component.ComponentDetail;
import machinekit.component.ComponentRecipeSupport;
import machinekit.component.ComponentType;
import machinekit.component.Dimension;
import machinekit.component.MachineComponent;
import machinekit.component.PartRecordings;
import machinekit.component.PortInterface;
import machinekit.component.PortKind;
import machinekit.component.PortRole;
import materia.assembly.AssemblyFrames;

/** Generic robot-side changer half with bridged air and signal channels. */
class ToolChangerMaster extends MachineComponent {
  public final airChannels:Int;
  public final diameter:Float;
  public final thickness:Float;

  public function new(airChannels:Int, diameter:Float = 60, thickness:Float = 15) {
    if (airChannels < 1 || !Math.isFinite(diameter) || diameter <= 0 || !Math.isFinite(thickness)
      || thickness <= 0) {
      throw "Tool changer master needs positive channels and dimensions";
    }
    super('CHANGER-MASTER-$airChannels-${Dimension.format(diameter)}',
      'Generic $airChannels-channel robot-side tool changer',
      "aluminium 6061",
      true);
    this.airChannels = airChannels;
    this.diameter = diameter;
    this.thickness = thickness;
    addFacet(new machinekit.component.ProcurementIntent(Buy(null, null, null)));
    addConnector("robot", Mount, AssemblyFrames.axial(0, 0, 0));
    addConnector("tool", Mount, AssemblyFrames.axial(0, 0, thickness));
    for (i in 1...airChannels + 1) {
      addPort({name: 'airIn$i', kind: Pneumatic, role: Consumer, iface: PushIn(6), required: false});
      addPort({name: 'airOut$i', kind: Pneumatic, role: Supply, iface: PushIn(6), required: false});
      addBridge('airIn$i', 'airOut$i');
    }
    addPort({name: "signalIn", kind: Signal, role: Consumer, iface: Plug("generic", 4), required: false});
    addPort({name: "signalOut", kind: Signal, role: Supply, iface: Plug("generic", 4), required: false});
    addBridge("signalIn", "signalOut");
    addPort({name: "lock", kind: Pneumatic, role: Consumer, iface: PushIn(6), required: true});
    addFacet(new ChangerLockFacet("lock"));
    addFacet(new machinekit.component.CouplingFacet('generic:$airChannels:${Dimension.format(diameter)}', "tool"));
  }

  static final recipeTypeCache = new machinekit.cache.Once<ComponentType>();

  public static function recipeType():ComponentType {
    return recipeTypeCache.get(() -> new ComponentType("machinekit.robotics.tool-changer-master",
      [
        ComponentRecipeSupport.count("airChannels", 2),
        ComponentRecipeSupport.length("diameter", 60),
        ComponentRecipeSupport.length("thickness", 15)
      ],
      v -> new ToolChangerMaster(v.integer("airChannels"), v.number("diameter"), v.number("thickness")),
      true));
  }

  /** Subclasses must declare their own recipe and saved values. */
  override public function componentType():Null<ComponentType> return isExactly(ToolChangerMaster)
    ? recipeType() : null;

  override public function values():machinekit.component.ComponentValues return new machinekit.component.ComponentValues()
    .setInteger("airChannels",
    airChannels).setNumber("diameter",
    diameter).setNumber("thickness",
    thickness).setToken("material",
    materialSpec());

  override public function hasGeometry():Bool return true;

  /** The body with its coupling boss on the tool side and an air port on its rim for each channel. Envelope detail is the cylinder, which also sets the mass. */
  override public function record(b:DocumentBuilder, detail:ComponentDetail):Null<Feature> {
    if (detail == Envelope || thickness < 6) return disc(b);
    var r = diameter / 2, rim = Math.max(1.0, thickness - 3);
    var body = b.label(b.unionAll([
      b.label(b.cylinderZ(r, 0, rim), "Body"),
      b.label(b.cylinderZ(0.6 * r, rim - 0.01, thickness), "Coupling boss")
    ]), "Changer half");
    return b.label(b.cutAll(body, airPorts(b, airChannels, r, 0.4 * thickness)), "Air ports");
  }

  /** A blind radial port in the rim of a changer half of radius `r` for each air channel, `z` up. */
  public static function airPorts(b:DocumentBuilder, channels:Int, r:Float, z:Float):Array<Feature>
    return [for (i in 0...channels) {
      var angle = 2 * Math.PI * i / channels;
      b.label(b.cylinderAlong(new Vector(0, 0, z), new Vector(Math.cos(angle), Math.sin(angle), 0), 1.5, r - 6,
        r + 0.1), 'Air port ${i + 1}');
    }];

  override public function massGeometry():Null<Part> return PartRecordings.evaluate(disc);

  /** The changer half as a plain disc. */
  function disc(b:DocumentBuilder):Feature return b.label(b.cylinderZ(diameter / 2, 0, thickness), "Envelope");
}
