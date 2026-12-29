package materia.machine.robotics;

import materia.assembly.AssemblyFrames;
import materia.cad.modeling.Vector;
import materia.cad.parametric.Feature;
import materia.cad.parametric.recording.DocumentBuilder;
import materia.machine.component.ComponentDetail;
import materia.machine.component.MachineComponent;
import std.thread.Once;

/** Passive power/data passage. Two logical services share each physical connector.
    Socket dimensions are planning envelopes; this is not an M8/M12 or DH pinout. */
class ToolServiceModule extends MachineComponent {
  public final outletCurrent:Float;
  public final width:Float;
  public final depth:Float;
  public final height:Float = 18;
  public function new(public final spec:ToolServiceSpec, public final outlets:Int = 1) {
    if (spec == null || outlets < 1 || outlets > 2) throw "Tool service module needs a contract and one or two outlets";
    super(numberFor(spec, outlets),
      outlets == 1 ? "Provisional wrist power/data socket" : "Provisional passive dual-gripper junction",
      "aluminium 6061",
      true);
    outletCurrent = outlets == 1 ? spec.totalCurrent : spec.branchCurrent;
    width = outlets == 1 ? 32 : 48;
    depth = outlets == 1 ? 28 : 44;
    addFacet(materia.machine.component.ProcurementIntent(Buy(null, null, null)));
    addConnector("mount", Mount, AssemblyFrames.identity());
    addConnector("inlet", Mount, AssemblyFrames.fromRotationMatrix(-width / 2, 0, 10, [0, 0, -1, 1, 0, 0, 0, -1, 0]));
    addPort({
      name: "powerIn",
      kind: ElectricalPower,
      role: Consumer,
      iface: Plug(spec.key(), spec.pins),
      required: true,
      connector: "inlet"
    });
    addPort({
      name: "signalIn",
      kind: Signal,
      role: Consumer,
      iface: Plug(spec.key(), spec.pins),
      required: true,
      connector: "inlet"
    });
    for (i in 1...outlets + 1) {
      final y = if (outlets == 1) 0.0 else if (i == 1) -11.0 else 11.0;
      addConnector('outlet$i',
        Mount,
        AssemblyFrames.fromRotationMatrix(width / 2, y, 10, [0, 0, 1, -1, 0, 0, 0, -1, 0]));
      addPort({
        name: 'power$i',
        kind: ElectricalPower,
        role: Supply,
        iface: Plug(spec.key(), spec.pins),
        required: false,
        connector: 'outlet$i'
      });
      addPort({
        name: 'signal$i',
        kind: Signal,
        role: Supply,
        iface: Plug(spec.key(), spec.pins),
        required: false,
        connector: 'outlet$i'
      });
      addBridge("powerIn", 'power$i');
      addBridge("signalIn", 'signal$i');
    }
  }
  static function numberFor(spec:ToolServiceSpec, outlets:Int):String {
    final key = materia.project.CanonicalJson.write([
      spec.connectorKey,
      spec.protocol,
      materia.machine.component.ComponentNumberKey.encode(spec.voltage),
      materia.machine.component.ComponentNumberKey.encode(spec.totalCurrent),
      materia.machine.component.ComponentNumberKey.encode(spec.branchCurrent),
      '${spec.pins}',
      '$outlets'
    ]);
    return materia.machine.component.PartNumbers.geometry("TOOL-SERVICE", outlets == 1 ? "SOCKET" : "JUNCTION", key);
  }
  /** Explicit circuit budget check; the generic port graph alone does not check current. */
  public function checkLoads(sourceVoltage:Float,
      sourceCurrent:Float, loads:Array<ToolServiceSpec.ToolServiceLoad>):Float {
    if (loads == null || loads.length > outlets) throw "More tool loads than module outlets";
    return ToolServiceSpec(spec.voltage,
      spec.totalCurrent,
      outletCurrent,
      spec.protocol,
      spec.connectorKey,
      spec.pins).checkLoads(sourceVoltage,
      sourceCurrent,
      loads);
  }
  /** Budget the single wrist outlet feeding downstream devices through a passive junction.
      Addresses belong to leaf devices; the junction itself has no Modbus address. */
  public function checkPassThrough(sourceVoltage:Float,
      sourceCurrent:Float,
      loads:Array<ToolServiceSpec.ToolServiceLoad>):Float {
    if (outlets != 1) throw "Pass-through budget is for the single wrist outlet";
    return ToolServiceSpec(spec.voltage,
      spec.totalCurrent,
      outletCurrent,
      spec.protocol,
      spec.connectorKey,
      spec.pins).checkLoads(sourceVoltage,
      sourceCurrent,
      loads);
  }
  /** Check the complete downstream load list against the actual wired source and
      every service-module shared rating on the power path. External boundaries
      are intentionally unrated until a real ElectricalSource is connected. */
  public function checkWiredLoads(assembly:materia.machine.assembly.MachineAssembly,
      instance:String,
      loads:Array<ToolServiceSpec.ToolServiceLoad>):Float {
    final upstream = assembly.upstream(instance, "powerIn");
    if (upstream.external) throw "Tool circuit has an unrated external power boundary";
    var source:Null<materia.machine.motion.ElectricalSource> = null;
    for (entry in assembly.components()) {
      if (entry.id
        == upstream.port.instanceId) {
        source = entry.component.electricalSource();
      }
    }
    if (source == null) throw "Tool circuit needs a rated electrical source";
    final rating = source.outputRating(upstream.port.portName);
    final current = checkLoads(rating.voltage.volts(), rating.current.amps(), loads);
    final path = assembly.upstreamChain(instance, "powerIn");
    for (entry in assembly.components()) {
      if ((entry.component is ToolServiceModule)) {
        final module:ToolServiceModule = entry.component;
        var used = false;
        for (node in path) {
          if (node == entry.id + "/powerIn") used = true;
        }
        if (!used || entry.id == instance) continue;
        if (module.spec.key() != spec.key()
          || module.spec.pins != spec.pins) {
          throw "Tool service path has incompatible electrical contracts";
        }
        if (module.outlets != 1) throw "Nested branched tool junctions need an explicit branch load model";
        module.checkPassThrough(rating.voltage.volts(), rating.current.amps(), loads);
      }
    }
    return current;
  }
  static final recipe = Once<materia.machine.component.ComponentType>();
  public static function recipeType():materia.machine.component.ComponentType {
    return recipe.get(() -> materia.machine.component.ComponentType("machinekit.robotics.tool-service-module",
      [
        materia.machine.component.ComponentRecipeSupport.scalar("voltage", 24, 0.001),
        materia.machine.component.ComponentRecipeSupport.scalar("totalCurrent", 5, 0.001),
        materia.machine.component.ComponentRecipeSupport.scalar("branchCurrent", 2, 0.001),
        materia.machine.component.ComponentRecipeSupport.text("protocol", "Modbus RTU / RS485"),
        materia.machine.component.ComponentRecipeSupport.text("connectorKey", "provisional-tool-service-v1"),
        materia.machine.component.ComponentRecipeSupport.count("pins", 8),
        materia.machine.component.ComponentRecipeSupport.count("outlets", 1)
      ],
      fromRecipe,
      true).numbered(v -> fromRecipe(v).designation));
  }
  static function fromRecipe(v:materia.machine.component.ComponentValues):ToolServiceModule {
    return ToolServiceModule(ToolServiceSpec(v.number("voltage"),
      v.number("totalCurrent"),
      v.number("branchCurrent"),
      v.token("protocol"),
      v.token("connectorKey"),
      v.integer("pins")),
      v.integer("outlets"));
  }
  override public function componentType():Null<materia.machine.component.ComponentType> return recipeType();
  override public function values():materia.machine.component.ComponentValues return materia.machine
    .component.ComponentValues()
    .setNumber("voltage",
    spec.voltage).setNumber("totalCurrent",
    spec.totalCurrent).setNumber("branchCurrent",
    spec.branchCurrent).setToken("protocol",
    spec.protocol).setToken("connectorKey",
    spec.connectorKey).setInteger("pins",
    spec.pins).setInteger("outlets",
    outlets).setToken("material",
    materialSpec());
  override public function hasGeometry():Bool return true;
  override public function record(b:DocumentBuilder, detail:ComponentDetail):Null<Feature> {
    final x = width / 2;
    // The centres of the outlets across the module's outlet face.
    final outletYs = outlets == 1 ? [0.0] : [-11.0, 11.0];
    final parts:Array<Feature> = [
      b.label(b.boxBetween(-x, x, -depth / 2, depth / 2, 0, height), "Body"),
      b.label(b.cylinderAlong(Vector(0, 0, 10), Vector.X(), 6, -x - 8, -x + 1), "Inlet")
    ];
    for (k => y in outletYs) {
      parts.push(b.label(b.cylinderAlong(Vector(0, y, 10), Vector.X(), 6, x - 1, x + 8),
        'Outlet ${k + 1}'));
    }
    final tools:Array<Feature> = [];
    var bolt = 0;
    for (bx in [-10.0, 10.0]) {
      for (by in [-9.0, 9.0]) {
        bolt++;
        tools.push(b.label(b.cylinderZ(1.7, -1, height + 1, bx, by), 'Bolt $bolt'));
        tools.push(b.label(b.cylinderZ(3, 14, height + 1, bx, by), 'Counterbore $bolt'));
      }
    }
    // Visible connector bores distinguish socket envelopes from solid cable ends.
    tools.push(b.label(b.cylinderAlong(Vector(0, 0, 10), Vector.X(), 4, -x - 8.1, -x - 3.1), "Inlet bore"));
    for (k => y in outletYs) {
      tools.push(b.label(b.cylinderAlong(Vector(0, y, 10), Vector.X(), 4, x + 3, x + 8.1),
        'Outlet ${k + 1} bore'));
    }
    return b.label(b.cutAll(b.label(b.unionAll(parts), "Module"), tools), "Drilled module");
  }
}
