package materia.machine.robotics;

import materia.assembly.AssemblyFrames;
import materia.cad.modeling.Part;
import materia.cad.parametric.Feature;
import materia.cad.parametric.recording.DocumentBuilder;
import materia.machine.component.ComponentDetail;
import materia.machine.component.ComponentRecipeSupport;
import materia.machine.component.ComponentType;
import materia.machine.component.Dimension;
import materia.machine.component.MachineComponent;
import materia.machine.component.PartRecordings;
import materia.machine.component.PortInterface;
import materia.machine.component.PortKind;
import materia.machine.component.PortRole;
import std.thread.Once;

/** Generic tool-side changer half with bridged air and signal channels. */
class ToolChangerTool extends MachineComponent {

  public function new(public final airChannels:Int, public final diameter:Float = 60,
      public final thickness:Float = 12) {
    if (airChannels < 1 || !Math.isFinite(diameter) || diameter <= 0
      || !Math.isFinite(thickness) || thickness <= 0) {
      throw "Tool changer tool needs positive channels and dimensions";
    }
    super('CHANGER-TOOL-$airChannels-${Dimension.format(diameter)}',
      'Generic $airChannels-channel tool-side changer',
      "aluminium 6061",
      true);
    addFacet(materia.machine.component.ProcurementIntent(Buy(null, null, null)));
    addConnector("master", Mount, AssemblyFrames.axial(0, 0, 0));
    addConnector("payload", Mount, AssemblyFrames.axial(0, 0, thickness));
    for (i in 1...airChannels + 1) {
      addPort({name: 'airIn$i', kind: Pneumatic, role: Consumer, iface: PushIn(6), required: true});
      addPort({name: 'airOut$i', kind: Pneumatic, role: Supply, iface: PushIn(6), required: false});
      addBridge('airIn$i', 'airOut$i');
    }
    addPort({name: "signalIn", kind: Signal, role: Consumer, iface: Plug("generic", 4), required: true});
    addPort({name: "signalOut", kind: Signal, role: Supply, iface: Plug("generic", 4), required: false});
    addBridge("signalIn", "signalOut");
    addFacet(materia.machine.component.CouplingFacet('generic:$airChannels:${Dimension.format(diameter)}', "master"));
  }

  static final recipeTypeCache = Once<ComponentType>();

  public static function recipeType():ComponentType {
    return recipeTypeCache.get(() -> ComponentType("machinekit.robotics.tool-changer-tool",
      [
        ComponentRecipeSupport.count("airChannels", 2),
        ComponentRecipeSupport.length("diameter", 60),
        ComponentRecipeSupport.length("thickness", 12)
      ],
      v -> ToolChangerTool(v.integer("airChannels"), v.number("diameter"), v.number("thickness")),
      true));
  }

  /** Subclasses must declare their own recipe and saved values. */
  override public function componentType():Null<ComponentType> return isExactly(ToolChangerTool) ? recipeType() : null;

  override public function values():materia.machine.component.ComponentValues return materia.machine
    .component.ComponentValues()
    .setInteger("airChannels",
    airChannels).setNumber("diameter",
    diameter).setNumber("thickness",
    thickness).setToken("material",
    materialSpec());

  override public function hasGeometry():Bool return true;

  /** The body with the recess its master's coupling boss locks into, and an air port on its rim for each channel. Envelope detail is the cylinder, which also sets the mass. */
  override public function record(b:DocumentBuilder, detail:ComponentDetail):Null<Feature> {
    if (detail == Envelope || thickness < 6) return disc(b);
    final r = diameter / 2;
    final recess = b.label(b.cylinderZ(0.6 * r + 0.2, -0.1, Math.min(3.0, thickness - 1)), "Coupling recess");
    final body = b.label(b.cutAll(b.label(b.cylinderZ(r, 0, thickness), "Body"), [recess]), "Changer half");
    return b.label(b.cutAll(body, ToolChangerMaster.airPorts(b, airChannels, r, 0.4 * thickness)), "Air ports");
  }

  override public function massGeometry():Null<Part> return PartRecordings.evaluate(disc);

  /** The changer half as a plain disc. */
  function disc(b:DocumentBuilder):Feature return b.label(b.cylinderZ(diameter / 2, 0, thickness), "Envelope");
}
