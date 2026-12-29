package materia.extensions.runtime.tests;

import haxeon.plugins.SourcePlugin.RefreshOutcome;
import materia.component.commands.ExtensionCatalog;
import materia.extensions.runtime.SourceExtensionLoader;
import materia.extensions.runtime.SourceMateriaExtension;
import std.fs.Files;
import std.json.JsonField;
import std.json.JsonObject;
import std.json.JsonValue;
import std.test.Expect;

@:test function loadManifestOrderedExtensionsHotPatchAndStatefulReload():Void {
  final dir = Files.workingDirectory().join("tools/extension-runtime/tests/build/tmp-ext");
  _ = Files.removeTree(dir);
  _ = Files.createDirectory(dir);

  // Manifest-backed extension A depends on manifest-backed extension B.
  final dirA = dir.join("a-dependent");
  final dirB = dir.join("b-base");
  _ = Files.createDirectory(dirA);
  _ = Files.createDirectory(dirB);
  _ = Files.writeText(dirA.join("plugin.json"),
    '{"id":"user.dependent","version":"1.0.0","apiVersion":1,"displayName":"Dependent Ext","source":"DepExt.hx","dependsOn":["user.demo"]}');
  _ = Files.writeText(dirA.join("DepExt.hx"), "function main():Void {}\n");

  _ = Files.writeText(dirB.join("plugin.json"),
    '{"id":"user.demo","version":"1.2.0","apiVersion":1,"displayName":"Demo Extension","source":"DemoExtension.hx"}');
  final sourcePath = dirB.join("DemoExtension.hx");
  final v1 = [
    "import materia.ExtensionHost;",
    "class ExtState {",
    "  public static var counter:Int = 0;",
    "}",
    "function commandDomain():String return \"demo\";",
    "function commands():String return '[{\"name\":\"demo.bump\",\"doc\":\"Increment counter\",\"handler\":\"bump\"}]';",
    "function stateVersion():Int return 1;",
    "function saveState():String return \"\" + ExtState.counter;",
    "function restoreState(s:String):Void { ExtState.counter = switch Int.parse(s) { case Ok(v): v; case Err(_): 0; }; }",
    "function bump():String {",
    "  ExtState.counter += 1;",
    "  ExtensionHost.log(\"bumped:\" + ExtState.counter);",
    "  return '{\"count\":' + ExtState.counter + ',\"id\":\"' + ExtensionHost.extensionId() + '\"}';",
    "}",
    "function main():Void {}",
  ].join("\n");
  if (Files.writeText(sourcePath, v1) is Err(err)) Expect.fail('writeText failed: ${err.describe()}');

  final loaded = switch SourceExtensionLoader.loadPath(dir) {
    case Ok(list): list;
    case Err(err):
      Expect.fail('loadPath failed: $err');
      [];
  };
  defer {
    for (ext in loaded) ext.dispose();
  }
  Expect.equal(loaded.length, 2);
  // Topological order puts user.demo before user.dependent even though a-dependent sorts first alphabetically.
  Expect.equal(loaded[0].id(), "user.demo");
  Expect.equal(loaded[1].id(), "user.dependent");
  final ext:SourceMateriaExtension = loaded[0];
  Expect.equal(ext.manifest().version, "1.2.0");
  Expect.equal(ext.manifest().displayName, "Demo Extension");

  final catalog = SourceExtensionLoader.registerInto(ExtensionCatalog.empty(), loaded);
  Expect.equal(catalog.has("user.demo"), true);
  Expect.equal(catalog.has("user.dependent"), true);
  final domains = catalog.commandDomains();
  Expect.equal(domains.length, 1);
  Expect.equal(domains[0].name, "demo");
  final methods = domains[0].build();
  Expect.equal(methods.length, 1);
  Expect.equal(methods[0].name, "demo.bump");

  final emptyInput = JsonValue.Object(JsonObject.of([JsonField("tag", JsonValue.Text("test"))]));
  switch methods[0].invokeJson(emptyInput) {
    case Ok(val):
      final obj = val.asObject();
      Expect.equal(obj?.int("count") ?? -1, 1);
      Expect.equal(obj?.string("id") ?? "", "user.demo");
    case Err(err):
      Expect.fail('invokeJson failed: ${err.describe()}');
  }
  Expect.equal(ext.logs().length, 1);

  // Live-patch function body without losing counter state (1 -> 11).
  final v2 = v1.replace("ExtState.counter += 1;", "ExtState.counter += 10;");
  _ = Files.writeText(sourcePath, v2);
  switch ext.refresh() {
    case Ok(Patched(_)):
    case Ok(other): Expect.fail('expected Patched, got $other');
    case Err(err): Expect.fail('refresh patch failed: $err');
  }
  switch methods[0].invokeJson(emptyInput) {
    case Ok(val):
      Expect.equal(val.asObject()?.int("count") ?? -1, 11);
    case Err(err):
      Expect.fail('patched invokeJson failed: ${err.describe()}');
  }

  // Structural edit (new static field) -> full stateful reload preserves counter (11 -> 21).
  final v3 = v2.replace("public static var counter:Int = 0;",
    "public static var counter:Int = 0;\n  public static var extra:Int = 42;");
  _ = Files.writeText(sourcePath, v3);
  switch ext.refresh() {
    case Ok(Reloaded(_, restored)):
      Expect.equal(restored, true);
    case Ok(other): Expect.fail('expected Reloaded, got $other');
    case Err(err): Expect.fail('refresh reload failed: $err');
  }
  switch methods[0].invokeJson(emptyInput) {
    case Ok(val):
      Expect.equal(val.asObject()?.int("count") ?? -1, 21);
    case Err(err):
      Expect.fail('reloaded invokeJson failed: ${err.describe()}');
  }
}
