package tests;

import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.cad.parametric.Document as CadDocument;
import materia.cad.parametric.DocumentCodec;
import materia.cad.parametric.InstanceElement;
import materia.machine.assembly.MachineAssembly;
import materia.machine.component.ComponentRegistry;
import materia.machine.component.ComponentType;
import materia.machine.component.ComponentValues;
import materia.machine.component.MachineKitComponents;
import materia.machine.document.MachineAssemblyDocuments;
import materia.machine.document.MachineKitRecipes;
import supplier.Shim;

private typedef Provider = {type:ComponentType, registry:ComponentRegistry, depth:Float, connector:String};

/** Two hosts using one recipe id must each keep their own geometry and connectors. */
class ProviderIsolationTests {
  static inline final ID = Shim.ID;

  static function check(ok:Bool, message:String):Void if (!ok) throw Exception(message);

  static function provider(depth:Float, connector:String, recorded:Bool):Provider {
    final made = Shim.recipe(depth * 10, connector, recorded);
    final registry = ComponentRegistry();
    registry.register(made);
    return {type: made, registry: registry, depth: depth, connector: connector};
  }

  /** A document with one shim of `host`, `size` mm wide, at (7, -3, 2) and turned 90 degrees about Z. */
  static function open(host:Provider, size:Float = 10):CadDocument {
    final quarterTurn = Math.sqrt(0.5);
    final pose = AssemblyFrame(7, -3, 2, 0, 0, quarterTurn, quarterTurn);
    final assembly = MachineAssembly();
    assembly.addComponent("only", host.type.create(ComponentValues().setNumber("size", size)), pose);
    final document = CadDocument();
    _ = MachineAssemblyDocuments.defineAssembly(document, assembly);
    return document;
  }

  static function verify(cad:CadDocument, host:Provider, when:String):Void {
    final root = cad.allElements().find(e -> e.property("machinekit.assembly.side") != null)
      ?? throw Exception("Missing assembly root");
    final rebuilt = MachineAssemblyDocuments.rebuildAssembly(root);
    check(rebuilt.components()[0].component.type == host.type, "Rebuild lost its document provider");
    var count = 0;
    for (element in cad.allElements()) {
      if (element is InstanceElement) {
        final instance = element;
        count++;
        final volume = instance.shape().volume();
        check(Math.abs(volume - 1000 * host.depth) < 1e-6, '$when: wrong volume $volume for ${host.connector}');
        final names = instance.connectorNames().join(",");
        check(names == host.connector, '$when: wrong connectors $names for ${host.connector}');
        // The local axial connector points along -Y. A quarter turn about world Z takes it to +X.
        final plane = instance.connector(host.connector).location.plane;
        check(Math.abs(plane.origin.x - 7) < 1e-6 && Math.abs(plane.origin.y + 3) < 1e-6
          && Math.abs(plane.origin.z - (2 + 10 * host.depth)) < 1e-6
          && Math.abs(plane.normal.x - 1) < 1e-6 && Math.abs(plane.xDirection.y - 1) < 1e-6,
          '$when: wrong world connector frame for ${host.connector}');
        final component = MachineKitRecipes.component(instance);
        check(component.componentType() == host.type, '$when: wrong component provider for ${host.connector}');
      }
    }
    check(count == 1, '$when: expected one occurrence, got $count');
  }

  static function reopen(cad:CadDocument, host:Provider, when:String):Void {
    final reopened = MachineKitRecipes.decode(DocumentCodec.encode(cad), host.registry);
    defer reopened.close();
    verify(reopened, host, when);
  }

  static function order(first:Provider, second:Provider):Void {
    final a = open(first);
    defer a.close();
    final b = open(second);
    defer b.close();
    var conflict = false;
    try MachineKitRecipes.bind(a,
      second.type) catch (error:Exception) conflict = error.message.contains("already bound");
    check(conflict, "Conflicting provider accepted");
    verify(a, first, "first opened");
    verify(b, second, "second opened");
    final text = DocumentCodec.encode(a);
    var refused = false;
    try MachineKitRecipes.decode(text, ComponentRegistry()).close() catch (error:Exception)
      refused = error.message.contains(ID);
    check(refused, "Empty host selection silently resolved a recipe");
    final hosted = MachineKitRecipes.decode(text);
    hosted.close();
    check(!materia.cad.parametric.DefinitionEvaluatorRegistry.isRegistered(ID),
      "Project placeholder escaped its document");
    final binary = DocumentCodec.decodeBytes(DocumentCodec.encodeBytes(a), false, true,
      doc -> MachineKitRecipes.bind(doc, first.type));
    defer binary.close();
    verify(binary, first, "binary reopen");
    reopen(a, first, "first reopened");
    reopen(b, second, "second reopened");
    verify(a, first, "first after reopen");
  }

  public static function run():Void {
    for (recorded in [false, true]) {
      final single = provider(1, "alpha", recorded);
      final double = provider(2, "beta", recorded);
      final thin = single.type.create();
      final thick = double.type.create();
      check(thin.isRecorded() == recorded && thick.isRecorded() == recorded, "Fixture geometry path");
      check(thin.geometryCacheKey() != thick.geometryCacheKey(), "Providers shared a geometry cache entry");
      check(Math.abs(thick.massProperties().mass / thin.massProperties().mass - 2) < 1e-6,
        "Computed mass leaked across providers");
      final assembly = MachineAssembly();
      assembly.addComponent("shim", thin);
      final text = assembly.encode();
      var missing = false;
      try MachineAssembly.decode(text) catch (error:Exception) missing = error.message.contains(ID);
      check(missing, "Standalone encode made a provider implicitly available");
      check(MachineAssembly.decode(text, single.registry).components()[0].component.type == single.type,
        "Explicit standalone provider lost");
      final changed = open(single, 12);
      defer changed.close();
      final instance = changed.allElements().find(e -> e is InstanceElement) ?? throw Exception("Missing shim");
      check(Math.abs(instance.shape().volume() - 1440) < 1e-6, "The size did not change the supplied part");
      check(single.type.defaults().number("size") == 10, "A larger shim changed the provider's default size");
      order(single, double);
      order(double, single);
    }
    check(!MachineKitComponents.defaultRegistry().has(ID), "Host recipe leaked into the default registry");
  }
}
