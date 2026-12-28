import componentkit.commands.ExtensionCatalog;
import componentkit.commands.ExtensionCatalog.MateriaExtension;
import componentkit.extensions.ExtensionCapability;
import componentkit.extensions.ExtensionManifest;
import componentkit.extensions.ExtensionOrder;
import componentkit.extensions.ExtensionOrder.ExtensionOrderError;
import std.collections.ReadonlyArray;
import std.test.Expect;

private class NamedCapability implements ExtensionCapability {
  public function new(public final name:String) {}
}

private class OtherCapability implements ExtensionCapability {
  public function new() {}
}

/** Declares nothing but an id. */
private class PlainExtension implements MateriaExtension {
  public function new(final name:String) {}
  public function id():String return name;
}

private class StubExtension implements MateriaExtension {
  final manifestId:Null<String>;

  public function new(final name:String, final dependsOn:ReadonlyArray<String>, ?manifestId:String)
    this.manifestId = manifestId;

  public function id():String return name;
  public function manifest():ExtensionManifest return ExtensionManifest(manifestId ?? name, dependsOn:);
  public function capabilities():Array<ExtensionCapability> return [NamedCapability(name), OtherCapability()];
}

/** The ids `catalog` has besides the built-in job document kinds. */
function added(catalog:ExtensionCatalog):String {
  final builtin = ExtensionCatalog.createBuiltin();
  return [for (ext in catalog.list()) if (!builtin.has(ext.id())) ext.id()].join(",");
}

function failure(action:() -> Void):String {
  try action() catch (error:Exception) return error.message;
  return "";
}

function manifests(entries:Array<{id:String, dependsOn:Array<String>}>):Array<ExtensionManifest>
  return [for (entry in entries) ExtensionManifest(entry.id, dependsOn: entry.dependsOn)];

function resolve(list:Array<ExtensionManifest>,
    ?present:String):Result<Array<ExtensionManifest>, ExtensionOrderError>
  return ExtensionOrder.resolve(list, manifest -> manifest, id -> id == present);

@:test function manifestDefaultsToTheExtensionId():Void {
  final manifest = PlainExtension("test.plain").manifest();
  Expect.equal(manifest.id, "test.plain");
  Expect.equal(manifest.version, "0.1.0");
  Expect.equal(manifest.displayName, "");
  Expect.equal(manifest.dependsOn.length, 0);
}

@:test function catalogCompositionIsImmutable():Void {
  final builtin = ExtensionCatalog.createBuiltin();
  final count = builtin.list().length;
  final extended = builtin.withExtension(PlainExtension("test.plain"));
  Expect.that(count > 0 && builtin.list().length == count && !builtin.has("test.plain"));
  Expect.that(extended.has("test.plain") && extended.list().length == count + 1);
  Expect.that(extended.withExtension(PlainExtension("test.plain")) == extended);
  Expect.that(builtin.findDocumentKind("machining-job") != null);
}

@:test function catalogOrdersExtensionsByDependency():Void {
  final catalog = ExtensionCatalog.createBuiltin().withAll([
    StubExtension("top", ["left", "right"]),
    PlainExtension("free"),
    StubExtension("right", ["base"]),
    StubExtension("left", ["base"]),
    PlainExtension("base")
  ]);
  Expect.equal(added(catalog), "base,left,right,top,free");
  Expect.equal(added(catalog.withExtension(StubExtension("later", ["top"]))), "base,left,right,top,free,later");
}

@:test function catalogRefusesMissingAndCyclicDependencies():Void {
  final catalog = ExtensionCatalog.createBuiltin();
  final missing = failure(() -> catalog.withExtension(StubExtension("needy", ["absent"])));
  Expect.that(missing.contains('"needy"') && missing.contains('"absent"'));
  final cycle = failure(() -> catalog.withAll([StubExtension("a", ["b"]), StubExtension("b", ["a"])]));
  Expect.that(cycle.contains("a -> b -> a"));
  Expect.that(failure(() -> catalog.withExtension(StubExtension("one", [], "two"))).contains('"two"'));
}

@:test function catalogLooksUpCapabilitiesByType():Void {
  final catalog = ExtensionCatalog.createBuiltin().withAll([StubExtension("a", []), StubExtension("b", ["a"])]);
  Expect.equal(catalog.capabilitiesMatching(cap -> cap as? NamedCapability).map(cap -> cap.name).join(","), "a,b");
  Expect.equal(catalog.capabilitiesMatching(cap -> cap as? OtherCapability).length, 2);
  Expect.equal(ExtensionCatalog.createBuiltin().capabilitiesMatching(cap -> cap as? NamedCapability).length, 0);
}

@:test function orderKeepsValidListsAndReportsTypedErrors():Void {
  final valid = manifests([{id: "a", dependsOn: []}, {id: "b", dependsOn: []}, {id: "c", dependsOn: ["a"]}]);
  Expect.equal(resolve(valid).unwrap().map(m -> m.id).join(","), "a,b,c");
  Expect.equal(resolve(manifests([{id: "b", dependsOn: ["a"]}]), "a").unwrap().length, 1);
  Expect.equal(resolve(valid, "a").unwrap().map(m -> m.id).join(","), "b,c");
  Expect.that(resolve(manifests([{id: "", dependsOn: []}])).match(Err(MissingId)));
  Expect.that(resolve(manifests([{id: "b", dependsOn: ["a"]}])).match(Err(MissingDependency("b", "a"))));
  switch resolve(manifests([{id: "a", dependsOn: ["b"]}, {id: "b", dependsOn: ["b"]}])) {
    case Err(DependencyCycle(path)): Expect.equal(path.join(","), "b,b");
    default: Expect.that(false);
  }
}
