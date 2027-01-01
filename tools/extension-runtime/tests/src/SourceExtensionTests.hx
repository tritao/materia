import haxeon.plugins.SourcePlugin.RefreshOutcome;
import materia.cad.blueprint.commands.ExtensionCatalog;
import materia.extensions.runtime.SourceExtensionHost.SourceExtensionInstanceHost;
import materia.extensions.runtime.SourceExtensionInspector;
import materia.extensions.runtime.SourceExtensionLoader;
import materia.extensions.runtime.SourceExtensionScaffolder;
import materia.extensions.runtime.SourceExtensionScaffolder.ScaffoldExtensionOptions;
import materia.extensions.runtime.SourceMateriaExtension;
import std.Exception;
import std.fs.Files;
import std.json.JsonField;
import std.json.JsonObject;
import std.json.JsonValue;
import std.rpc.ServiceDispatch;
import std.test.Expect;

@:service
interface MockSessionCommands {
  /** Simulates a built-in Materia MCP command callable by extensions via `ExtensionHost.callService`. */
  @:readOnly
  function hostPing(label:String):Result<String, String>;

  @:mutating @:name("cad.create_box")
  function createBox():Result<Bool, String>;

  @:readOnly @:name("arch.check_plan")
  function checkPlan():Result<Bool, String>;

  @:readOnly @:name("simulation.step")
  function stepSimulation():Result<Bool, String>;

  @:mutating
  function reset():Result<Bool, String>;
}

private class MockSessionCommandsImpl implements MockSessionCommands {
  public function new() {}

  public function createBox():Result<Bool, String> return Ok(true);

  public function checkPlan():Result<Bool, String> return Ok(true);

  public function stepSimulation():Result<Bool, String> return Ok(true);

  public function reset():Result<Bool, String> return Ok(true);

  public function hostPing(label:String):Result<String, String> return Ok('pong:$label');
}

@:test function loadTomlManifestExtensionsTokenIsolationHostServicesAndReload():Void {
  final dir = Files.workingDirectory().join("tools/extension-runtime/tests/build/tmp-ext");
  _ = Files.removeTree(dir);
  _ = Files.createDirectory(dir);

  // Manifest-backed extension A (`plugin.toml`) depends on extension B (`haxeon.toml` with `[plugin]`).
  final dirA = dir.join("a-dependent");
  final dirB = dir.join("b-base");
  final dirEditorOnly = dir.join("c-editor-only");
  _ = Files.createDirectory(dirA);
  _ = Files.createDirectory(dirB);
  _ = Files.createDirectory(dirEditorOnly);
  _ = Files.writeText(dirEditorOnly.join("plugin.toml"), [
    'id = "user.editor.only"',
    'apiVersion = 1',
    'source = "EditorOnly.hx"',
    'targets = ["editor"]',
  ].join("\n"));
  _ = Files.writeText(dirEditorOnly.join("EditorOnly.hx"), "function main():Void {}\n");
  _ = Files.writeText(dirA.join("plugin.toml"), [
    'id = "user.dependent"',
    'version = "1.0.0"',
    'apiVersion = 1',
    'displayName = "Dependent Ext"',
    'source = "DepExt.hx"',
    'dependsOn = ["user.demo"]',
    'commandDomain = "dep"',
    '[[commands]]',
    'name = "dep.whoami"',
    'handler = "whoami"',
  ].join("\n"));
  _ = Files.writeText(dirA.join("DepExt.hx"), [
    "import materia.ExtensionHost;",
    'function whoami():String return \'{"id":"\' + ExtensionHost.extensionId() + \'"}\';',
    "function main():Void {}",
  ].join("\n"));

  _ = Files.writeText(dirB.join("haxeon.toml"), [
    "[package]",
    'name = "user.demo"',
    'version = "1.2.0"',
    "[plugin]",
    "apiVersion = 1",
    'displayName = "Demo Extension"',
    'source = "DemoExtension.hx"',
    'commandDomain = "demo"',
    "[[plugin.commands]]",
    'name = "demo.bump"',
    'doc = "Increment counter"',
    'handler = "bump"',
  ].join("\n"));
  final sourcePath = dirB.join("DemoExtension.hx");
  final v1 = [
    "import materia.ExtensionHost;",
    "class ExtState {",
    "  public static var counter:Int = 0;",
    "}",
    "function stateVersion():Int return 1;",
    'function saveState():String return "" + ExtState.counter;',
    "function restoreState(s:String):Void { ExtState.counter = switch Int.parse(s) { case Ok(v): v; case Err(_): 0; }; }",
    "function bump():String {",
    "  ExtState.counter += 1;",
    '  _ = ExtensionHost.log("bumped:" + ExtState.counter);',
    '  final hostReply = ExtensionHost.callService("hostPing", \'{"label":"cad"}\');',
    '  return \'{"count":\' + ExtState.counter + \',"id":"\' + ExtensionHost.extensionId() + \'","host":\' + hostReply + \'}\';',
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
  final depExt:SourceMateriaExtension = loaded[1];
  Expect.equal(ext.manifest().version, "1.2.0");
  Expect.equal(ext.manifest().displayName, "Demo Extension");

  // Attach host ServiceMethodInfo entries (same mechanism McpSession uses).
  ext.setHostServices(ServiceDispatch.of<MockSessionCommands>(MockSessionCommandsImpl()));

  final catalog = SourceExtensionLoader.registerInto(ExtensionCatalog.empty(), loaded);
  Expect.equal(catalog.has("user.demo"), true);
  Expect.equal(catalog.has("user.dependent"), true);
  final domains = catalog.commandDomains();
  Expect.equal(domains.length, 2);
  final methods = domains[0].build();
  Expect.equal(methods.length, 1);
  Expect.equal(methods[0].name, "demo.bump");

  final emptyInput = JsonValue.Object(JsonObject.of([JsonField("tag", JsonValue.Text("test"))]));
  switch methods[0].invokeJson(emptyInput) {
    case Ok(val):
      final obj = val.asObject();
      Expect.equal(obj?.int("count") ?? -1, 1);
      Expect.equal(obj?.string("id") ?? "", "user.demo");
      Expect.equal(obj?.string("host") ?? "", "pong:cad");
    case Err(err):
      Expect.fail('invokeJson failed: ${err.describe()}');
  }
  Expect.equal(ext.logs().length, 1);

  // Second extension has its own isolated bound token and identity (zero global ambient state).
  switch depExt.invokeCommand("dep.whoami", emptyInput) {
    case Ok(val):
      Expect.equal(val.asObject()?.string("id") ?? "", "user.dependent");
    case Err(err):
      Expect.fail('dep.whoami failed: ${err.describe()}');
  }

  // Live-patch function body without losing counter state (1 -> 11) or bound token.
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
      Expect.equal(val.asObject()?.string("host") ?? "", "pong:cad");
    case Err(err):
      Expect.fail('patched invokeJson failed: ${err.describe()}');
  }

  // Structural edit (new static field) -> full reload re-binds token AND preserves counter (11 -> 21).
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
      Expect.equal(val.asObject()?.string("host") ?? "", "pong:cad");
    case Err(err):
      Expect.fail('reloaded invokeJson failed: ${err.describe()}');
  }
}

@:test function capabilitiesApplyToCoreAndAttachedServices():Void {
  final services = ServiceDispatch.of<MockSessionCommands>(MockSessionCommandsImpl());
  final reader = SourceExtensionInstanceHost("reader", [], ["part.read"]);
  final cad = SourceExtensionInstanceHost("cad", [], ["cad.service"]);
  final arch = SourceExtensionInstanceHost("arch", [], ["arch.service"]);
  reader.hostServices = services;
  cad.hostServices = services;
  arch.hostServices = services;
  Expect.equal(reader.dispatch("currentPartSource", "{}"), '""');
  Expect.equal(reader.dispatch("log", '{"message":"ok"}'), "true");
  Expect.equal(cad.dispatch("cad.create_box", "{}"), "true");
  Expect.equal(arch.dispatch("arch.check_plan", "{}"), "true");
  function expectDenied(host:SourceExtensionInstanceHost, method:String, capability:String):Void {
    var message = "";
    try {
      _ = host.dispatch(method, "{}");
    } catch (error:Exception) {
      message = error.message;
    }
    Expect.equal(message.contains(capability) && message.contains(method), true);
  }
  expectDenied(cad, "currentPartSource", "part.read");
  expectDenied(reader, "cad.create_box", "cad.service");
  expectDenied(reader, "arch.check_plan", "arch.service");
  expectDenied(reader, "simulation.step", "simulation.service");
  expectDenied(arch, "simulation.step", "simulation.service");
  expectDenied(reader, "reset", "write");
  final empty = SourceExtensionInstanceHost("empty", [], []);
  final omitted = SourceExtensionInstanceHost("omitted", []);
  empty.hostServices = services;
  omitted.hostServices = services;
  for (host in [empty, omitted]) {
    Expect.equal(host.dispatch("log", '{"message":"ok"}'), "true");
    Expect.equal(host.dispatch("commandInputJson", "{}"), '"{}"');
    Expect.equal(host.dispatch("extensionId", "{}"), '"${host == empty ? "empty" : "omitted"}"');
    expectDenied(host, "currentPartSource", "part.read");
    expectDenied(host, "cad.create_box", "cad.service");
    expectDenied(host, "arch.check_plan", "arch.service");
    expectDenied(host, "simulation.step", "simulation.service");
    expectDenied(host, "reset", "write");
  }
}

@:test function omittedCapabilitiesFailClosedInLoadedExtensions():Void {
  final dir = Files.workingDirectory().join("tools/extension-runtime/tests/build/tmp-fail-closed");
  _ = Files.removeTree(dir);
  _ = Files.createDirectory(dir);
  defer _ = Files.removeTree(dir);

  final omittedDir = dir.join("omitted");
  final emptyDir = dir.join("empty");
  _ = Files.createDirectory(omittedDir);
  _ = Files.createDirectory(emptyDir);
  final sourceBody = [
    "import materia.ExtensionHost;",
    'function probeAllowed():String {',
    '  _ = ExtensionHost.log("hello");',
    '  return \'{"id":"\' + ExtensionHost.extensionId() + \'","input":\' + ExtensionHost.commandInputJson() + \'}\';',
    '}',
    'function probePart():String return ExtensionHost.currentPartSource();',
    'function probeCad():String return ExtensionHost.callService("cad.create_box", "{}");',
    "function main():Void {}",
  ].join("\n");
  _ = Files.writeText(omittedDir.join("plugin.toml"), [
    'id = "test.omitted-caps"',
    'apiVersion = 1',
    'source = "Probe.hx"',
    'commandDomain = "probe"',
    '[[commands]]',
    'name = "probe.allowed"',
    'handler = "probeAllowed"',
    '[[commands]]',
    'name = "probe.part"',
    'handler = "probePart"',
    '[[commands]]',
    'name = "probe.cad"',
    'handler = "probeCad"',
  ].join("\n"));
  _ = Files.writeText(omittedDir.join("Probe.hx"), sourceBody);
  _ = Files.writeText(emptyDir.join("plugin.toml"), [
    'id = "test.empty-caps"',
    'apiVersion = 1',
    'source = "Probe.hx"',
    'capabilities = []',
    'commandDomain = "probe"',
    '[[commands]]',
    'name = "probe.allowed"',
    'handler = "probeAllowed"',
    '[[commands]]',
    'name = "probe.part"',
    'handler = "probePart"',
    '[[commands]]',
    'name = "probe.cad"',
    'handler = "probeCad"',
  ].join("\n"));
  _ = Files.writeText(emptyDir.join("Probe.hx"), sourceBody);

  final services = ServiceDispatch.of<MockSessionCommands>(MockSessionCommandsImpl());
  final loaded = SourceExtensionLoader.loadPath(dir).unwrap();
  defer {
    for (ext in loaded) ext.dispose();
  }
  Expect.equal(loaded.length, 2);
  final input = JsonValue.Object(JsonObject.of([JsonField("k", JsonValue.Text("v"))]));
  for (ext in loaded) {
    ext.setHostServices(services);
    switch ext.invokeCommand("probe.allowed", input) {
      case Ok(val):
        final obj = val.asObject();
        Expect.equal(obj?.string("id") ?? "", ext.id());
        Expect.equal(obj?.object("input")?.string("k") ?? "", "v");
      case Err(err):
        Expect.fail('probe.allowed failed for ${ext.id()}: ${err.describe()}');
    }
    Expect.equal(ext.logs().length, 1);
    switch ext.invokeCommand("probe.part", input) {
      case Err(err):
        Expect.equal(err.describe().contains("part.read") && err.describe().contains("currentPartSource"), true);
      case Ok(val):
        Expect.fail('expected currentPartSource denial for ${ext.id()}, got $val');
    }
    switch ext.invokeCommand("probe.cad", input) {
      case Err(err):
        Expect.equal(err.describe().contains("cad.service") && err.describe().contains("cad.create_box"), true);
      case Ok(val):
        Expect.fail('expected cad.create_box denial for ${ext.id()}, got $val');
    }
  }
}

@:test function tomlCommandsAreAuthoritativeAndValidateHandlers():Void {
  final dir = Files.workingDirectory().join("tools/extension-runtime/tests/build/tmp-command-manifest");
  _ = Files.removeTree(dir);
  _ = Files.createDirectory(dir);
  defer _ = Files.removeTree(dir);
  _ = Files.writeText(dir.join("plugin.toml"), [
    'id = "test.commands"',
    'version = "2.3.4"',
    'displayName = "TOML Commands"',
    'apiVersion = 1',
    'source = "Commands.hx"',
    'commandDomain = "test"',
    '[[commands]]',
    'name = "ping"'
  ].join("\n"));
  final source = dir.join("Commands.hx");
  _ = Files.writeText(source, "function main():Void {}\n");
  switch SourceExtensionLoader.loadPath(dir) {
    case Err(message): Expect.equal(message.contains("ping") && message.contains("missing"), true);
    case Ok(list):
      for (ext in list) ext.dispose();
      Expect.fail("Missing handler was accepted");
  }
  _ = Files.writeText(source, [
    'function extensionId():String return "ignored.id";',
    'function extensionVersion():String return "9.9.9";',
    'function displayName():String return "Ignored Name";',
    'function dependsOn():String return "ignored.dep";',
    'function commandDomain():String return "ignored";',
    'function commands():String return "invalid";',
    'function ping():String return "ok";',
    'function main():Void {}'
  ].join("\n"));
  final loaded = SourceExtensionLoader.loadPath(dir).unwrap();
  defer loaded[0].dispose();
  Expect.equal(loaded[0].id(), "test.commands");
  Expect.equal(loaded[0].manifest().version, "2.3.4");
  Expect.equal(loaded[0].manifest().displayName, "TOML Commands");
  Expect.equal(loaded[0].manifest().dependsOn.length, 0);
  final domain = loaded[0].commandDomains()[0];
  Expect.equal(domain.name, "test");
  final method = domain.build()[0];
  Expect.equal(method.name, "ping");
  Expect.equal(method.doc, "");
  Expect.equal(method.readOnly, false);
}

@:test function starterPartSummaryExtensionRunsHeadless():Void {
  final cwd = Files.workingDirectory();
  final candidates = [cwd.join("app/examples/extensions"), cwd.join("../../../app/examples/extensions")];
  var examplesRoot = candidates[0];
  for (candidate in candidates) {
    if (Files.metadata(candidate) is Ok(_)) {
      examplesRoot = candidate;
      break;
    }
  }
  final loaded = switch SourceExtensionLoader.loadPath(examplesRoot) {
    case Ok(list): list;
    case Err(err):
      Expect.fail('loadPath(app/examples/extensions) failed: $err');
      [];
  };
  defer {
    for (ext in loaded) ext.dispose();
  }
  // Only headless part-summary loads; editor-targeted scene-inspector is skipped.
  Expect.equal(loaded.length, 1);
  Expect.equal(loaded[0].id(), "example.part-summary");
  final domain = loaded[0].commandDomains()[0];
  Expect.equal(domain.name, "example");
  Expect.equal(domain.build()[0].readOnly, true);
  final emptyInput = JsonValue.Object(JsonObject.of([]));
  switch loaded[0].invokeCommand("example.part_summary", emptyInput) {
    case Ok(val):
      final obj = val.asObject();
      Expect.equal(obj?.string("extensionId") ?? "", "example.part-summary");
      Expect.equal(obj?.int("lines") ?? -1, 0);
    case Err(err):
      Expect.fail('example.part_summary failed: ${err.describe()}');
  }
}

@:test function loadUserDirectoryIsolatesFailuresAndSkipsDependents():Void {
  final userDir = Files.workingDirectory().join("tools/extension-runtime/tests/build/tmp-user-ext-dir");
  _ = Files.removeTree(userDir);
  _ = Files.createDirectory(userDir);
  defer _ = Files.removeTree(userDir);

  final goodDir = userDir.join("good-headless");
  final editorOnlyDir = userDir.join("editor-only");
  final brokenDir = userDir.join("broken-base");
  final dependentDir = userDir.join("dependent-on-broken");
  _ = Files.createDirectory(goodDir);
  _ = Files.createDirectory(editorOnlyDir);
  _ = Files.createDirectory(brokenDir);
  _ = Files.createDirectory(dependentDir);

  _ = Files.writeText(goodDir.join("plugin.toml"), [
    'id = "user.headless.good"',
    'version = "1.0.0"',
    'apiVersion = 1',
    'displayName = "Good Headless Ext"',
    'source = "Good.hx"',
    'targets = ["headless"]',
    'commandDomain = "good"',
    '[[commands]]',
    'name = "good.ping"',
    'handler = "ping"',
  ].join("\n"));
  _ = Files.writeText(goodDir.join("Good.hx"), [
    "import materia.ExtensionHost;",
    'function ping():String return \'{"ok":true,"id":"\' + ExtensionHost.extensionId() + \'"}\';',
    "function main():Void {}",
  ].join("\n"));

  _ = Files.writeText(editorOnlyDir.join("plugin.toml"), [
    'id = "user.editor.only"',
    'apiVersion = 1',
    'source = "EditorOnly.hx"',
    'targets = ["editor"]',
  ].join("\n"));
  _ = Files.writeText(editorOnlyDir.join("EditorOnly.hx"), "function main():Void {}\n");

  _ = Files.writeText(brokenDir.join("plugin.toml"), [
    'id = "user.broken.base"',
    'apiVersion = 1',
    'source = "Broken.hx"',
    'targets = ["headless"]',
  ].join("\n"));
  _ = Files.writeText(brokenDir.join("Broken.hx"), "function broken( { }\n");

  _ = Files.writeText(dependentDir.join("plugin.toml"), [
    'id = "user.broken.dependent"',
    'apiVersion = 1',
    'source = "Dependent.hx"',
    'targets = ["headless"]',
    'dependsOn = ["user.broken.base"]',
  ].join("\n"));
  _ = Files.writeText(dependentDir.join("Dependent.hx"), "function main():Void {}\n");

  final orphan = userDir.join("orphan");
  _ = Files.createDirectory(orphan);
  _ = Files.writeText(orphan.join("plugin.toml"), [
    'id = "user.orphan"',
    'apiVersion = 1',
    'source = "Orphan.hx"',
    'dependsOn = ["user.absent"]'
  ].join("\n"));
  _ = Files.writeText(orphan.join("Orphan.hx"), "function main():Void {}\n");

  final result = SourceExtensionLoader.loadUserDirectory(userDir);
  defer {
    for (ext in result.extensions) ext.dispose();
  }
  Expect.equal(result.extensions.length, 1);
  Expect.equal(result.extensions[0].id(), "user.headless.good");
  Expect.equal(result.diagnostics.length, 3);
  Expect.equal(result.diagnostics.any(d -> d.contains("user.orphan") && d.contains("user.absent")), true);
  Expect.equal(result.diagnostics.any(d -> d.contains("user.broken.base")), true);
  Expect.equal(result.diagnostics.any(d -> d.contains("user.broken.dependent") && d.contains("user.broken.base")),
    true);
  Expect.equal(result.diagnostics.any(d -> d.contains("user.editor.only")), false);

  final emptyInput = JsonValue.Object(JsonObject.of([]));
  switch result.extensions[0].invokeCommand("good.ping", emptyInput) {
    case Ok(val):
      final obj = val.asObject();
      Expect.equal(obj?.bool("ok") ?? false, true);
      Expect.equal(obj?.string("id") ?? "", "user.headless.good");
    case Err(err):
      Expect.fail('good.ping failed: ${err.describe()}');
  }

  // Already-loaded IDs are skipped cleanly on subsequent discovery.
  final deduped = SourceExtensionLoader.loadUserDirectory(userDir, null, null, ["user.headless.good"]);
  defer {
    for (ext in deduped.extensions) ext.dispose();
  }
  Expect.equal(deduped.extensions.length, 0);

  // Missing user directory returns an empty result with no diagnostics.
  final missing = SourceExtensionLoader.loadUserDirectory(userDir.join("does-not-exist"));
  Expect.equal(missing.extensions.length, 0);
  Expect.equal(missing.diagnostics.length, 0);
}

@:test function scaffolderGeneratesLoadableHeadlessEditorAndDualExtensions():Void {
  final root = Files.workingDirectory().join("tools/extension-runtime/tests/build/tmp-scaffold");
  _ = Files.removeTree(root);
  _ = Files.createDirectory(root);
  defer _ = Files.removeTree(root);

  // Invalid ID and unsupported target are rejected cleanly.
  Expect.equal(SourceExtensionScaffolder.scaffold(ScaffoldExtensionOptions("Bad ID!", "headless", null,
    root.join("bad"))).isErr(), true);
  Expect.equal(SourceExtensionScaffolder.scaffold(ScaffoldExtensionOptions("acme.demo", "invalid", null,
    root.join("bad-target"))).isErr(), true);

  // Headless scaffold compiles, loads, and executes its generated command immediately.
  final headlessDir = root.join("acme-part-check");
  final headless = switch SourceExtensionScaffolder.scaffold(ScaffoldExtensionOptions("acme.part-check", "headless",
    "Part Check", headlessDir)) {
      case Ok(res): res;
      case Err(err):
        Expect.fail('scaffold headless failed: $err');
        return;
    };
  Expect.equal(Files.metadata(headless.manifestPath).isOk(), true);
  Expect.equal(Files.metadata(headless.sourcePath).isOk(), true);

  // Overwrite guard refuses without overwrite=true and succeeds with overwrite=true.
  Expect.equal(SourceExtensionScaffolder.scaffold(ScaffoldExtensionOptions("acme.part-check", "headless",
    "Part Check", headlessDir, false)).isErr(), true);
  Expect.equal(SourceExtensionScaffolder.scaffold(ScaffoldExtensionOptions("acme.part-check", "headless",
    "Part Check", headlessDir, true)).isOk(), true);

  final loaded = switch SourceExtensionLoader.loadPath(headlessDir) {
    case Ok(list): list;
    case Err(err):
      Expect.fail('loadPath(scaffolded headless) failed: $err');
      [];
  };
  defer {
    for (ext in loaded) ext.dispose();
  }
  Expect.equal(loaded.length, 1);
  Expect.equal(loaded[0].id(), "acme.part-check");
  final emptyInput = JsonValue.Object(JsonObject.of([]));
  switch loaded[0].invokeCommand("acme.ping", emptyInput) {
    case Ok(val):
      Expect.equal(val.asObject()?.bool("ok") ?? false, true);
      Expect.equal(val.asObject()?.string("extensionId") ?? "", "acme.part-check");
    case Err(err):
      Expect.fail('scaffolded headless command failed: ${err.describe()}');
  }

  // Editor and dual-target scaffolds generate valid TOML manifests & source files.
  final editorDir = root.join("acme-editor-panel");
  final editor = switch SourceExtensionScaffolder.scaffold(ScaffoldExtensionOptions("acme.editor-panel", "editor",
    null, editorDir)) {
      case Ok(res): res;
      case Err(err):
        Expect.fail('scaffold editor failed: $err');
        return;
    };
  final editorToml = switch Files.readText(editor.manifestPath) {
    case Ok(text): text;
    case Err(_): "";
  };
  Expect.equal(editorToml.contains('targets = ["editor"]'), true);
  Expect.equal(editorToml.contains('[[panels]]'), true);

  final bothDir = root.join("acme-dual-tool");
  final both = switch SourceExtensionScaffolder.scaffold(ScaffoldExtensionOptions("acme.dual-tool", "both", null,
    bothDir)) {
      case Ok(res): res;
      case Err(err):
        Expect.fail('scaffold both failed: $err');
        return;
    };
  Expect.equal(both.target, "both");
  final bothLoaded = switch SourceExtensionLoader.loadPath(bothDir) {
    case Ok(list): list;
    case Err(err):
      Expect.fail('loadPath(scaffolded dual) failed: $err');
      [];
  };
  defer {
    for (ext in bothLoaded) ext.dispose();
  }
  Expect.equal(bothLoaded.length, 1);
  Expect.equal(bothLoaded[0].id(), "acme.dual-tool");
  switch bothLoaded[0].invokeCommand("acme.run", emptyInput) {
    case Ok(val):
      Expect.equal(val.asObject()?.bool("ok") ?? false, true);
      Expect.equal(val.asObject()?.string("id") ?? "", "acme.dual-tool");
    case Err(err):
      Expect.fail('scaffolded dual command failed: ${err.describe()}');
  }
  Expect.equal(bothLoaded[0].logs().length, 1);
  Expect.equal(bothLoaded[0].logs()[0].contains("acme.dual-tool"), true);

  // Dual-target extensions can also call host services via shared materia.Host.callService.
  final hostRpcDir = root.join("dual-host-rpc");
  _ = Files.createDirectory(hostRpcDir);
  _ = Files.writeText(hostRpcDir.join("plugin.toml"), [
    'id = "acme.dual-rpc"',
    'version = "0.1.0"',
    'apiVersion = 1',
    'source = "DualRpc.hx"',
    'targets = ["editor", "headless"]',
    'commandDomain = "acme"',
    '[[commands]]',
    'name = "acme.host_ping"',
    'readOnly = true',
    'handler = "runPing"'
  ].join("\n"));
  _ = Files.writeText(hostRpcDir.join("DualRpc.hx"), [
    'import materia.Host;',
    'function runPing():String {',
    '  final reply = Host.callService("hostPing", "{\\"label\\":\\"shared\\"}");',
    '  _ = Host.log("id=" + Host.extensionId());',
    '  return \'{"id":"\' + Host.extensionId() + \'","reply":\' + reply + \'}\';',
    '}',
    'function main():Void {}'
  ].join("\n"));
  final dualRpcLoaded = switch SourceExtensionLoader.loadPath(hostRpcDir) {
    case Ok(list): list;
    case Err(err):
      Expect.fail('loadPath(dual-host-rpc) failed: $err');
      [];
  };
  defer {
    for (ext in dualRpcLoaded) ext.dispose();
  }
  dualRpcLoaded[0].setHostServices(ServiceDispatch.of<MockSessionCommands>(MockSessionCommandsImpl()));
  switch dualRpcLoaded[0].invokeCommand("acme.host_ping", emptyInput) {
    case Ok(val):
      Expect.equal(val.asObject()?.string("id") ?? "", "acme.dual-rpc");
      Expect.equal(val.asObject()?.string("reply") ?? "", "pong:shared");
    case Err(err):
      Expect.fail('dual-host-rpc command failed: ${err.describe()}');
  }
  Expect.equal(dualRpcLoaded[0].logs().join("|"), "id=acme.dual-rpc");
}

@:service
private interface MockHeadlessDomainService {
  @:readOnly
  @:name("mock.part_count")
  function partCount(prefix:String):Result<Int, String>;

  @:name("mock.echo")
  function echo(tag:String):Result<String, String>;
}

private class MockHeadlessDomainHandler implements MockHeadlessDomainService {
  public function new() {}

  public function partCount(prefix:String):Result<Int, String> return Ok(prefix.byteLength());

  public function echo(tag:String):Result<String, String> return Ok('headless:$tag');
}

@:test function typedDomainSdkModulesRoundTripAndEnforceCapabilityInHeadless():Void {
  final root = Files.workingDirectory().join("tools/extension-runtime/tests/build/tmp-typed-domains");
  _ = Files.removeTree(root);
  _ = Files.createDirectory(root);
  defer _ = Files.removeTree(root);

  final deniedDir = root.join("denied");
  final grantedDir = root.join("granted");
  _ = Files.createDirectory(deniedDir);
  _ = Files.createDirectory(grantedDir);

  final source = [
    'import materia.domains.Mock;',
    'function runTyped():String {',
    '  final count:Int = Mock.partCount("gear");',
    '  final reply:String = Mock.echo("shaft");',
    '  return \'{"count":\' + count + \',"reply":"\' + reply + \'"}\';',
    '}',
    'function main():Void {}'
  ].join("\n");

  _ = Files.writeText(deniedDir.join("plugin.toml"), [
    'id = "test.headless.domain.denied"',
    'apiVersion = 1',
    'source = "Typed.hx"',
    'targets = ["headless"]',
    'commandDomain = "typed"',
    '[[commands]]',
    'name = "typed.run"',
    'handler = "runTyped"'
  ].join("\n"));
  _ = Files.writeText(deniedDir.join("Typed.hx"), source);

  _ = Files.writeText(grantedDir.join("plugin.toml"), [
    'id = "test.headless.domain.granted"',
    'apiVersion = 1',
    'source = "Typed.hx"',
    'targets = ["headless"]',
    'capabilities = ["mock.service"]',
    'commandDomain = "typed"',
    '[[commands]]',
    'name = "typed.run"',
    'handler = "runTyped"'
  ].join("\n"));
  _ = Files.writeText(grantedDir.join("Typed.hx"), source);

  final domainMethods = ServiceDispatch.of<MockHeadlessDomainService>(MockHeadlessDomainHandler());
  final deniedList = switch SourceExtensionLoader.loadPath(deniedDir, null, null, domainMethods) {
    case Ok(list): list;
    case Err(err):
      Expect.fail('loadPath(denied) failed: $err');
      [];
  };
  final grantedList = switch SourceExtensionLoader.loadPath(grantedDir, null, null, domainMethods) {
    case Ok(list): list;
    case Err(err):
      Expect.fail('loadPath(granted) failed: $err');
      [];
  };
  defer {
    for (ext in deniedList) ext.dispose();
    for (ext in grantedList) ext.dispose();
  }

  deniedList[0].setHostServices(domainMethods);
  grantedList[0].setHostServices(domainMethods);
  final emptyInput = JsonValue.Object(JsonObject.of([]));

  switch deniedList[0].invokeCommand("typed.run", emptyInput) {
    case Err(err):
      Expect.equal(err.describe().contains("mock.service"), true);
    case Ok(val):
      Expect.fail('expected mock.service denial, got $val');
  }

  switch grantedList[0].invokeCommand("typed.run", emptyInput) {
    case Ok(val):
      final obj = val.asObject();
      Expect.equal(obj?.int("count") ?? -1, 4);
      Expect.equal(obj?.string("reply") ?? "", "headless:shaft");
    case Err(err):
      Expect.fail('typed.run failed: ${err.describe()}');
  }
}

@:test function inspectorListsAndValidatesExtensions():Void {
  final root = Files.workingDirectory().join("tools/extension-runtime/tests/build/tmp-inspector");
  _ = Files.removeTree(root);
  _ = Files.createDirectory(root);
  defer _ = Files.removeTree(root);

  final validDir = root.join("valid");
  _ = Files.createDirectory(validDir);
  _ = SourceExtensionScaffolder.scaffold(ScaffoldExtensionOptions("acme.one-editor", "editor", "One Editor",
    validDir.join("a-editor")));
  _ = SourceExtensionScaffolder.scaffold(ScaffoldExtensionOptions("acme.two-headless", "headless", "Two Headless",
    validDir.join("b-headless")));
  _ = SourceExtensionScaffolder.scaffold(ScaffoldExtensionOptions("acme.three-dual", "both", "Three Dual",
    validDir.join("c-dual")));

  // 1. list() discovers editor, headless, and dual extensions with rich metadata.
  final listed = SourceExtensionInspector.list(validDir);
  Expect.equal(listed.diagnostics.length, 0);
  Expect.equal(listed.extensions.length, 3);
  Expect.equal(listed.extensions[0].id, "acme.one-editor");
  Expect.equal(listed.extensions[0].targets.join(","), "editor");
  Expect.equal(listed.extensions[0].panelCount, 1);
  Expect.equal(listed.extensions[0].workbenchId ?? "", "acme-one-editor");
  Expect.equal(listed.extensions[1].id, "acme.two-headless");
  Expect.equal(listed.extensions[1].targets.join(","), "headless");
  Expect.equal(listed.extensions[1].commandCount, 1);
  Expect.equal(listed.extensions[2].id, "acme.three-dual");
  Expect.equal(listed.extensions[2].targets.join(","), "editor,headless");

  // 2. validate() passes across all valid extensions and compiles BOTH editor (including EditorHost) and headless targets.
  final validReport = SourceExtensionInspector.validate(validDir);
  Expect.equal(validReport.ok, true);
  Expect.equal(validReport.checkedCount, 3);
  Expect.equal(validReport.diagnostics.length, 0);
  Expect.equal(validReport.entries[0].compiledTargets.contains("editor"), true);
  Expect.equal(validReport.entries[1].compiledTargets.contains("headless"), true);
  Expect.equal(validReport.entries[2].compiledTargets.contains("headless"), true);
  Expect.equal(validReport.entries[2].compiledTargets.contains("editor"), true);

  // 3. Broken .hx headless AND EditorHost-importing editor extensions both fail real compilation cleanly.
  final brokenDir = root.join("broken-headless");
  _ = Files.createDirectory(brokenDir);
  _ = Files.writeText(brokenDir.join("plugin.toml"), [
    'id = "acme.broken"',
    'apiVersion = 1',
    'source = "Broken.hx"',
    'targets = ["headless"]'
  ].join("\n"));
  _ = Files.writeText(brokenDir.join("Broken.hx"), "function broken( { }\n");
  final brokenReport = SourceExtensionInspector.validate(brokenDir);
  Expect.equal(brokenReport.ok, false);
  Expect.equal(brokenReport.checkedCount, 1);
  Expect.equal(brokenReport.entries[0].ok, false);
  Expect.equal(brokenReport.entries[0].errors.length > 0, true);

  final brokenEditorDir = root.join("broken-editor-host");
  _ = Files.createDirectory(brokenEditorDir);
  _ = Files.writeText(brokenEditorDir.join("plugin.toml"), [
    'id = "acme.broken-editor"',
    'apiVersion = 1',
    'source = "BrokenEditor.hx"',
    'targets = ["editor"]',
    '[[commands]]',
    'id = "acme.broken.run"',
    'label = "Run"',
    'handler = "runBroken"'
  ].join("\n"));
  _ = Files.writeText(brokenEditorDir.join("BrokenEditor.hx"), [
    'import materia.EditorHost;',
    'function runBroken():String {',
    '  final bad:Int = EditorHost.noSuchMethodOnEditorHost();',
    '  return "" + bad;',
    '}',
    'function main():Void {}'
  ].join("\n"));
  final brokenEditorReport = SourceExtensionInspector.validate(brokenEditorDir);
  Expect.equal(brokenEditorReport.ok, false);
  Expect.equal(brokenEditorReport.checkedCount, 1);
  Expect.equal(brokenEditorReport.entries[0].ok, false);
  Expect.equal(brokenEditorReport.entries[0].compiledTargets.length, 0);
  Expect.equal(brokenEditorReport.entries[0].errors.length > 0, true);

  // 4. Missing handler, bad apiVersion, and unknown capability warning are surfaced clearly.
  final lintDir = root.join("lint-cases");
  _ = Files.createDirectory(lintDir);

  final missingHandlerDir = lintDir.join("a-missing-handler");
  _ = Files.createDirectory(missingHandlerDir);
  _ = Files.writeText(missingHandlerDir.join("plugin.toml"), [
    'id = "acme.missing-handler"',
    'apiVersion = 1',
    'source = "Empty.hx"',
    'targets = ["headless"]',
    '[[commands]]',
    'name = "acme.ghost"',
    'handler = "doesNotExist"'
  ].join("\n"));
  _ = Files.writeText(missingHandlerDir.join("Empty.hx"), "function main():Void {}\n");

  final badApiDir = lintDir.join("b-bad-api");
  _ = Files.createDirectory(badApiDir);
  _ = Files.writeText(badApiDir.join("plugin.toml"), [
    'id = "acme.bad-api"',
    'apiVersion = 99',
    'source = "Ok.hx"',
    'targets = ["headless"]'
  ].join("\n"));
  _ = Files.writeText(badApiDir.join("Ok.hx"), "function main():Void {}\n");

  final warnCapDir = lintDir.join("c-warn-cap");
  _ = Files.createDirectory(warnCapDir);
  _ = Files.writeText(warnCapDir.join("plugin.toml"), [
    'id = "acme.warn-cap"',
    'apiVersion = 1',
    'source = "Ok.hx"',
    'targets = ["headless"]',
    'capabilities = ["mystery.cap", "cad.service"]'
  ].join("\n"));
  _ = Files.writeText(warnCapDir.join("Ok.hx"), "function main():Void {}\n");

  final lintReport = SourceExtensionInspector.validate(lintDir);
  Expect.equal(lintReport.ok, false);
  Expect.equal(lintReport.checkedCount, 3);
  Expect.equal(lintReport.entries[0].ok, false);
  Expect.equal(lintReport.entries[0].errors.any(e -> e.contains("doesNotExist")), true);
  Expect.equal(lintReport.entries[1].ok, false);
  Expect.equal(lintReport.entries[1].errors.any(e -> e.contains("99")), true);
  Expect.equal(lintReport.entries[2].ok, true);
  Expect.equal(lintReport.entries[2].warnings.any(w -> w.contains("mystery.cap")), true);
  Expect.equal(lintReport.entries[2].warnings.any(w -> w.contains("cad.service")), false);
}
