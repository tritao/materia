package tests;

import cadkit.modeling.Part;
import cadkit.parametric.Document as CadDocument;
import cadkit.parametric.DocumentCodec;
import cadkit.parametric.InstanceElement;
import machinekit.authoring.RecipeDocument;
import machinekit.component.*;
import machinekit.document.MachineKitRecipes;
import machinekit.document.MachineAssemblyDocuments;
import materia.assembly.AssemblyFrames;
import std.document.Document;

/** A box whose depth and connector name tell its provider apart. */
private class ProviderPart extends MachineComponent {
  final bound:ComponentType;
  final size:Float;
  final depth:Float;

  public function new(type:ComponentType, size:Float, depth:Float, connectorName:String) {
    super("TEST-UNUSED", "Provider part", "steel");
    this.bound = type;
    this.size = size;
    this.depth = depth;
    addConnector(connectorName, Face, AssemblyFrames.axial(0, 0, 0));
  }

  override public function geometry(detail:ComponentDetail = Preview):Part return Part.box(size, size * depth, size);
  override public function componentType():Null<ComponentType> return bound;
  override public function values():ComponentValues return new ComponentValues().setNumber("size", size)
    .setToken("material", materialSpec());
}

private typedef Provider = {type:ComponentType, registry:ComponentRegistry, depth:Float, connector:String};

/** Two hosts using one recipe id must each keep their own geometry and connectors. */
class ProviderIsolationTests {
  static inline final ID = "test.provider-isolation";
  static inline final SOURCE =
    'assembly "Isolation" {
  version = 1
  recipe "shim" "test.provider-isolation" #b1 { version = 1 }
  shimType "Shim" #a1 { size = 10mm }
  shim "Only" #c1 { type = "a1" }
}
';

  static function check(ok:Bool, message:String):Void if (!ok) throw new Exception(message);

  static function provider(depth:Float, connector:String):Provider {
    var type:Null<ComponentType> = null;
    final made = new ComponentType(ID, [ComponentRecipeSupport.length("size", 10)],
      v -> new ProviderPart(type ?? throw new Exception("Missing type"), v.number("size"), depth, connector))
      .numbered(v -> 'PROVIDER-$connector-${Dimension.format(v.number("size"))}');
    type = made;
    final registry = new ComponentRegistry();
    registry.register(made);
    return {type: made, registry: registry, depth: depth, connector: connector};
  }

  static function open(host:Provider):CadDocument {
    final parsed = Document.parse(SOURCE).unwrap();
    return RecipeDocument.loadRegistered(parsed, null, host.registry).unwrap().projectAssembly().unwrap().cad;
  }

  static function verify(cad:CadDocument, host:Provider, when:String):Void {
    final root = cad.allElements().find(e -> e.property("machinekit.assembly.side") != null)
      ?? throw new Exception("Missing assembly root");
    final rebuilt = MachineAssemblyDocuments.rebuildAssembly(root);
    check(rebuilt.components()[0].component.type == host.type, "Rebuild lost its document provider");
    var count = 0;
    for (element in cad.allElements()) if (element is InstanceElement) {
      final instance = element;
      count++;
      final volume = instance.shape().volume();
      check(Math.abs(volume - 1000 * host.depth) < 1e-6, '$when: wrong volume $volume for ${host.connector}');
      final names = instance.connectorNames().join(",");
      check(names == host.connector, '$when: wrong connectors $names for ${host.connector}');
      instance.connector(host.connector);
      final component = MachineKitRecipes.component(instance);
      check(component.componentType() == host.type, '$when: wrong component provider for ${host.connector}');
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
    try MachineKitRecipes.decode(text, new ComponentRegistry()).close() catch (error:Exception)
      refused = error.message.contains(ID);
    check(refused, "Empty host selection silently resolved a recipe");
    final hosted = MachineKitRecipes.decode(text);
    hosted.close();
    check(!cadkit.parametric.DefinitionEvaluatorRegistry.isRegistered(ID), "Project placeholder escaped its document");
    final binary = DocumentCodec.decodeBytes(DocumentCodec.encodeBytes(a), false, true,
      doc -> MachineKitRecipes.bind(doc, first.type));
    defer binary.close();
    verify(binary, first, "binary reopen");
    reopen(a, first, "first reopened");
    reopen(b, second, "second reopened");
    verify(a, first, "first after reopen");
  }

  public static function run():Void {
    final single = provider(1, "alpha"), double = provider(2, "beta");
    order(single, double);
    order(double, single);
    check(!MachineKitComponents.defaultRegistry().has(ID), "Host recipe leaked into the default registry");
  }
}
