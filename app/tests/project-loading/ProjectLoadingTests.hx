import app.CadPreviewGeometry;
import app.MateriaProjectRunner;
import app.PreparedProjectCache;
import app.ProjectLoadControl;
import cadkit.cache.DiskStore;
import materia.project.CanonicalJson;
import materia.project.SceneArtifact;
import std.bytes.Bytes;
import std.crypto.Sha256;
import std.text.StringBuilder;

/** Exercise real child processes and both caches, including editable and uncached generators. */
class ProjectLoadingTests {
  static function check(value:Bool, message:String):Void if (!value) throw message;

  static function sameBytes(a:Bytes, b:Bytes):Bool {
    if (a.length != b.length) return false;
    for (i in 0...a.length) if (a.get(i) != b.get(i)) return false;
    return true;
  }

  static function hasPhase(control:ProjectLoadControl, name:String):Bool {
    var phases:Array<Dynamic> = control.profile().phases;
    for (phase in phases) if (phase.phase == name) return true;
    return false;
  }

  static function files(root:String,
      extension:String):Array<String> return [for (name in [for (_e in std.fs.Files.list(root).unwrap()) _e.name])
    if (name.endsWith(extension)) root + "/" + name];

  /** The store's entries are `<sha256>.memo` files: an 8-byte frame, then the payload. Which kind one is shows in its first bytes. */
  static function kindOf(path:String):String {
    var bytes = std.fs.Files.read(path).unwrap();
    if (bytes.length < 11) return "other";
    if (bytes.get(8) == "[".code) return "reads";
    try SceneArtifact.decodeView(bytes.sub(8, bytes.length - 8)) catch (_:Dynamic) return "kernel";
    return "output";
  }

  static function stored(store:String,
      kind:String):Array<String> return [for (path in files(store, ".memo")) if (kindOf(path) == kind) path];

  static function payload(path:String):Bytes {
    var bytes = std.fs.Files.read(path).unwrap();
    return bytes.sub(8, bytes.length - 8);
  }

  /** `text` as a well-formed store entry, so the damage a test plants is in the payload and not in the frame. */
  static function framed(text:String):Bytes {
    var body = Bytes.ofString(text), bytes = Bytes.alloc(8 + body.length);
    bytes.setInt32(0, 0x4D454D31);
    bytes.setInt32(4, body.length);
    bytes.blit(8, body, 0, body.length);
    return bytes;
  }

  /**
   * A generator the runner starts runs from a temporary directory with no native libraries beside it. Its kernel cache must
   * still be on (the native identity comes from the library the process loaded), and say so loudly if it is not: the editor
   * once ran with the cache silently off. The generator fails when it has no native identity, and the store must hold
   * kernel-operation entries after the open.
   */
  /**
   * A CadKit generator project in `root` (see kernelCacheInGeneration); it also writes its native identity to
   * MATERIA_IDENTITY_OUT. Built as a program of its own, its entry runs the preview (nativeIdentityTracksBuild).
   */
  static function kernelFixture(root:String, installation:String):String {
    var config = std.json.JsonValue.Object(std.json.JsonObject.of([
      new std.json.JsonField("version", std.json.JsonValue.Integer(std.Int64.ofInt(1))),
      new std.json.JsonField("entry", std.json.JsonValue.Text("KernelPreview")),
      new std.json.JsonField("sourceRoots", std.json.JsonValue.List([std.json.JsonValue.Text(".")])),
      new std.json.JsonField("target", std.json.JsonValue.Text("host")),
      new std.json.JsonField("package", std.json.JsonValue.Object(std.json.JsonObject.of([
        new std.json.JsonField("name", std.json.JsonValue.Text("kernel-cache-fixture"))
      ]))),
      new std.json.JsonField("dependencies", std.json.JsonValue.Object(std.json.JsonObject.of([
        new std.json.JsonField("projectkit", std.json.JsonValue.Object(std.json.JsonObject.of([
          new std.json.JsonField("path", std.json.JsonValue.Text(installation + "/projectkit"))
        ]))),
        new std.json.JsonField("cadkit", std.json.JsonValue.Object(std.json.JsonObject.of([
          new std.json.JsonField("path", std.json.JsonValue.Text(installation + "/cadkit"))
        ])))
      ])))
    ]));
    std.fs.Files.writeText(root + "/haxeon.json", std.json.Json.print(config)).unwrap();
    std.fs.Files.writeText(root + "/KernelPreview.hx",
      'import std.bytes.Bytes;\nimport materia.project.SceneArtifact;\n'
      + 'class KernelPreview { static function main():Void preview();\n'
      + 'public static function preview():Bytes {\n'
      + 'var drilled = cadkit.Shape.box(10, 10, 10).cut(cadkit.Shape.box(4, 4, 20));\n'
      + 'if (drilled.volume() < 1) throw "no geometry";\n'
      + 'var identity = cadkit.cache.NativeIdentity.get();\n'
      + 'if (identity == null) throw "kernel cache off: no native identity";\n'
      + 'var out = std.process.Environment.variable("MATERIA_IDENTITY_OUT"); if (out != null) std.fs.Files.writeText(out, identity).unwrap();\n'
      + 'var vertices = Bytes.alloc(96); var coordinates = [0.0,0.0,0.0,1.0,0.0,0.0,0.0,1.0,0.0,0.0,0.0,1.0];\n'
      + 'for (i in 0...12) vertices.setDouble(i * 8, coordinates[i]);\n'
      + 'var indices = Bytes.alloc(48); var triangles = [0,2,1,0,1,3,0,3,2,1,2,3];\n'
      + 'for (i in 0...12) indices.setInt32(i * 4, triangles[i]);\n'
      + 'var part:materia.project.SceneArtifact.SceneArtifactPart = {id: "tetra", name: "Tetra", red: 0.5, green: 0.5, blue: 0.5, vertexCount: 4, indexCount: 12, '
      + 'vertices: vertices, normals: Bytes.alloc(96), indices: indices, faceRanges: []};\n'
      + 'return SceneArtifact.encode({metresPerUnit: 1.0, parts: [part]}); }}\n').unwrap();
    var entry = std.json.JsonValue.Object(std.json.JsonObject.of([
      new std.json.JsonField("kind", std.json.JsonValue.Text("cad-preview")),
      new std.json.JsonField("module", std.json.JsonValue.Text("KernelPreview")),
      new std.json.JsonField("function", std.json.JsonValue.Text("preview")),
      new std.json.JsonField("cache", std.json.JsonValue.Object(std.json.JsonObject.of([])))
    ]));
    var manifest = root + "/materia.project.json";
    std.fs.Files.writeText(manifest, std.json.Json.print(std.json.JsonValue.Object(std.json.JsonObject.of([
      new std.json.JsonField("format", std.json.JsonValue.Text("materia.project")),
      new std.json.JsonField("version", std.json.JsonValue.Integer(std.Int64.ofInt(1))),
      new std.json.JsonField("defaultEntrypoint", std.json.JsonValue.Text("preview")),
      new std.json.JsonField("build", std.json.JsonValue.Object(std.json.JsonObject.of([
        new std.json.JsonField("system", std.json.JsonValue.Text("haxeon")),
        new std.json.JsonField("manifest", std.json.JsonValue.Text("haxeon.json"))
      ]))),
      new std.json.JsonField("entrypoints", std.json.JsonValue.Object(std.json.JsonObject.of([
        new std.json.JsonField("preview", entry)
      ])))
    ])))).unwrap();
    return manifest;
  }

  static function copyFile(from:String, to:String):Void std.fs.Files.write(to,
    std.fs.Files.read(from).unwrap()).unwrap();

  /**
   * The native identity is the content of the loaded CadKit library and the OCCT install's `occt.identity`: a library with other
   * content (same size too) changes it, an identical copy elsewhere keeps it, another OCCT stamp changes it, and an OCCT install
   * without a stamp turns the kernel cache off with a message. The fixture runs as the program haxeon built, with the library
   * path its launch plan names, a directory of copies put first.
   */
  static function nativeIdentityTracksBuild(installation:String):Void {
    if (std.process.Environment.operatingSystem() != std.process.OperatingSystem.Linux) return;
    var temporary = std.process.Environment.variable("TMPDIR");
    if (temporary == null || temporary.length == 0) temporary = "/tmp";
    var root = temporary + "/materia-native-identity-test-" + std.process.Environment.id() + "-"
      + std.random.Random.fromEntropy().int(1000000000);
    std.fs.Files.createDirectory(root).unwrap();
    try {
      std.fs.Files.createDirectory(root + "/fixture").unwrap();
      kernelFixture(root + "/fixture", installation);
      var plan = app.HaxeonLaunchPlan.build(std.fs.Path.of(root + "/fixture"), "Could not build the kernel fixture");
      var planned = plan.environment.get("LD_LIBRARY_PATH");
      check(planned != null, "the launch plan names a library path");
      var libraryPath:String = planned;
      var cadkit:Null<String> = null, occt:Null<String> = null;
      for (directory in libraryPath.split(":")) {
        if (directory == "" || !std.fs.Files.metadata(directory).isOk() || !(switch std.fs.Files.metadata(directory) {
          case Ok(_m): _m.isDirectory();
          case Err(_): false;
        })) continue;
        if (cadkit == null && std.fs.Files.metadata(directory + "/libcadkit-core.so").isOk()) cadkit = directory
          + "/libcadkit-core.so";
        if (occt == null && std.fs.Files.metadata(directory + "/libTKernel.so").isOk()) occt = directory;
      }
      var occtDirectory = std.process.Environment.variable("CADKIT_OCCT_DIR");
      if (occt == null && occtDirectory != null) occt = occtDirectory + "/lib";
      check(cadkit != null && occt != null,
        "the plan's library path names the CadKit library and the OCCT libraries are found");
      /** Runs the fixture with `first` ahead of the plan's library path and returns the native identity it saw. */
      function identityWith(first:String, name:String):String {
        var environment = plan.environment.copy();
        environment.set("LD_LIBRARY_PATH", first + ":" + libraryPath);
        environment.set("MATERIA_IDENTITY_OUT", root + "/" + name + ".txt");
        environment.set("MATERIA_CACHE_DIR", root + "/cache-" + name);
        MateriaProjectRunner.runCommand(plan.command, plan.arguments, "Could not run the kernel fixture", null,
          environment, plan.directory);
        return std.fs.Files.readText(root + "/" + name + ".txt").unwrap();
      }
      // The same bytes in two places.
      std.fs.Files.createDirectory(root + "/one").unwrap();
      std.fs.Files.createDirectory(root + "/two").unwrap();
      var cadkitLibrary:String = cadkit;
      copyFile(cadkitLibrary, root + "/one/libcadkit-core.so");
      copyFile(cadkitLibrary, root + "/two/libcadkit-core.so");
      var identity = identityWith(root + "/one", "a");
      check(identityWith(root + "/two", "b") == identity,
        "an identical copy of the CadKit library keeps the native identity");
      // Same size, other content (the file's last byte, which nothing loads).
      var bytes = std.fs.Files.read(cadkitLibrary).unwrap();
      bytes.set(bytes.length - 1, bytes.get(bytes.length - 1) ^ 1);
      std.fs.Files.createDirectory(root + "/three").unwrap();
      std.fs.Files.write(root + "/three/libcadkit-core.so", bytes).unwrap();
      check(identityWith(root + "/three", "c") != identity,
        "a CadKit library with other content changes the native identity");
      // Another OCCT stamp, and none, on a copy of the install (the shared one is in use by other processes).
      var occtLibraries:String = occt, prefix = ({var _p = std.fs.Path.of(occtLibraries).parent();
      _p == null ? "" : _p.toString();
      });
      check(std.fs.Files.metadata(prefix + "/occt.identity").isOk(),
        "the OCCT install has an identity stamp (" + prefix + "/occt.identity)");
      std.fs.Files.createDirectory(root + "/occt").unwrap();
      check(new std.process.Command("cp").args(["-a", occtLibraries, root + "/occt/lib"]).status().unwrap().succeeded(),
        "copied the OCCT libraries");
      std.fs.Files.writeText(root + "/occt/occt.identity",
        std.fs.Files.readText(prefix + "/occt.identity").unwrap()).unwrap();
      var withOcct = root + "/one:" + root + "/occt/lib";
      check(identityWith(withOcct, "d") == identity,
        "a copy of the OCCT install with the same stamp keeps the native identity");
      std.fs.Files.writeText(root + "/occt/occt.identity", "another build\n").unwrap();
      check(identityWith(withOcct, "e") != identity, "another OCCT stamp changes the native identity");
      std.fs.Files.delete(root + "/occt/occt.identity").unwrap();
      var message:Null<String> = null;
      try identityWith(withOcct, "f") catch (error:Dynamic) message = '$error';
      check(message != null && message.indexOf("no native identity") >= 0,
        "an OCCT install without a stamp turns the kernel cache off: " + message);
    } catch (error:Dynamic) {
      // The failure is what to report; a directory left behind is not worth hiding it.
      _ = std.fs.Files.removeTree(root);
      throw error;
    }
    remove(root);
  }

  static function kernelCacheInGeneration(installation:String):Void {
    var temporary = std.process.Environment.variable("TMPDIR");
    if (temporary == null || temporary.length == 0) temporary = "/tmp";
    var root = temporary + "/materia-kernel-cache-test-" + std.process.Environment.id() + "-"
      + std.random.Random.fromEntropy().int(1000000000);
    std.fs.Files.createDirectory(root).unwrap();
    var previousCache = std.process.Environment.variable("XDG_CACHE_HOME");
    std.process.Environment.setVariable("XDG_CACHE_HOME", root + "/cache");
    try {
      var manifest = kernelFixture(root, installation);
      var store = root + "/cache/materia/memo";
      DiskStore.useProcess(new DiskStore(store, 1e9));
      MateriaProjectRunner.loadProject(manifest);
      check(stored(store, "kernel").length > 0, "the generator's kernel operations are in the store after the open");
      check(stored(store, "output").length == 1, "and so is its output");
      // The generator created the store's directories while it ran; asking whether they existed must not make its output stale.
      var again = new ProjectLoadControl();
      MateriaProjectRunner.loadProject(manifest, null, again);
      check(!hasPhase(again, "Running the project"),
        "a generator that used the kernel cache is not regenerated on the next open");
    } catch (error:Dynamic) {
      if (previousCache != null) std.process.Environment.setVariable("XDG_CACHE_HOME", previousCache)
      else std.process.Environment.removeVariable("XDG_CACHE_HOME");
      DiskStore.useProcess(null);
      // The failure is what to report; a directory left behind is not worth hiding it.
      _ = std.fs.Files.removeTree(root);
      throw error;
    }
    if (previousCache != null) std.process.Environment.setVariable("XDG_CACHE_HOME", previousCache)
    else std.process.Environment.removeVariable("XDG_CACHE_HOME");
    DiskStore.useProcess(null);
    remove(root);
  }

  /**
   * The files a generator reads are noticed as it runs (nothing is declared) and kept with its output: editing one, creating a
   * file it looked for and found missing, and changing a directory it listed each regenerate the output without a compile; a file
   * the generator writes itself is not an input, and an unchanged reopen hits.
   */
  static function generatorInputs(installation:String):Void {
    var temporary = std.process.Environment.variable("TMPDIR");
    if (temporary == null || temporary.length == 0) temporary = "/tmp";
    var root = temporary + "/materia-reads-test-" + std.process.Environment.id() + "-"
      + std.random.Random.fromEntropy().int(1000000000);
    std.fs.Files.createDirectory(root).unwrap();
    std.fs.Files.createDirectory(root + "/listed").unwrap();
    var previousCache = std.process.Environment.variable("XDG_CACHE_HOME");
    std.process.Environment.setVariable("XDG_CACHE_HOME", root + "/cache");
    try {
      var config = std.json.JsonValue.Object(std.json.JsonObject.of([
        new std.json.JsonField("version", std.json.JsonValue.Integer(std.Int64.ofInt(1))),
        new std.json.JsonField("sourceRoots", std.json.JsonValue.List([std.json.JsonValue.Text(".")])),
        new std.json.JsonField("target", std.json.JsonValue.Text("host")),
        new std.json.JsonField("package", std.json.JsonValue.Object(std.json.JsonObject.of([
          new std.json.JsonField("name", std.json.JsonValue.Text("reads-fixture"))
        ]))),
        new std.json.JsonField("dependencies", std.json.JsonValue.Object(std.json.JsonObject.of([
          new std.json.JsonField("projectkit", std.json.JsonValue.Object(std.json.JsonObject.of([
            new std.json.JsonField("path", std.json.JsonValue.Text(installation + "/projectkit"))
          ])))
        ])))
      ]));
      std.fs.Files.writeText(root + "/haxeon.json", std.json.Json.print(config)).unwrap();
      var counter = root + "/runs.txt", data = root + "/data.txt", optional = root + "/optional.txt";
      std.fs.Files.writeText(counter, "").unwrap();
      std.fs.Files.writeText(data, "one").unwrap();
      std.fs.Files.writeText(root + "/listed/a.txt", "a").unwrap();
      std.fs.Files.writeText(root + "/ReadsPreview.hx",
        'import std.bytes.Bytes;\nimport std.fs.Files;\nimport materia.project.SceneArtifact;\n'
        + 'class ReadsPreview { public static function preview():Bytes {\n'
        + 'Files.writeText(' + CanonicalJson.write(counter) + ', Files.readText(' + CanonicalJson.write(counter)
        + ').unwrap() + "x").unwrap();\n'
        + 'var text = Files.readText(' + CanonicalJson.write(data) + ').unwrap() + (Files.readText('
        + CanonicalJson.write(optional)
        + ').isOk() ? "+optional" : "")'
        + ' + [for (e in Files.list(' + CanonicalJson.write(root + "/listed") + ').unwrap()) e.name].join(",");\n'
        + 'var vertices = Bytes.alloc(96); var coordinates = [0.0,0.0,0.0,1.0,0.0,0.0,0.0,1.0,0.0,0.0,0.0,1.0];\n'
        + 'for (i in 0...12) vertices.setDouble(i * 8, coordinates[i]);\n'
        + 'var indices = Bytes.alloc(48); var triangles = [0,2,1,0,1,3,0,3,2,1,2,3];\n'
        + 'for (i in 0...12) indices.setInt32(i * 4, triangles[i]);\n'
        + 'var part:materia.project.SceneArtifact.SceneArtifactPart = {id: "tetra", name: "Tetra", red: 0.5, green: 0.5, blue: 0.5, vertexCount: 4, indexCount: 12, '
        + 'vertices: vertices, normals: Bytes.alloc(96), indices: indices, faceRanges: [], '
        + 'physicalMassKg: 230.0, physicalMassDeclared: true, physicalInertiaKgM2: [3.0,0.1,0.2,0.1,4.0,0.3,0.2,0.3,5.0]};\n'
        + 'return SceneArtifact.encode({metresPerUnit: 1.0, parts: [part], recipeDocument: text}); }}\n').unwrap();
      var entry = std.json.JsonValue.Object(std.json.JsonObject.of([
        new std.json.JsonField("kind", std.json.JsonValue.Text("cad-preview")),
        new std.json.JsonField("module", std.json.JsonValue.Text("ReadsPreview")),
        new std.json.JsonField("function", std.json.JsonValue.Text("preview")),
        new std.json.JsonField("cache", std.json.JsonValue.Object(std.json.JsonObject.of([])))
      ]));
      var manifest = root + "/materia.project.json";
      std.fs.Files.writeText(manifest, std.json.Json.print(std.json.JsonValue.Object(std.json.JsonObject.of([
        new std.json.JsonField("format", std.json.JsonValue.Text("materia.project")),
        new std.json.JsonField("version", std.json.JsonValue.Integer(std.Int64.ofInt(1))),
        new std.json.JsonField("defaultEntrypoint", std.json.JsonValue.Text("preview")),
        new std.json.JsonField("build", std.json.JsonValue.Object(std.json.JsonObject.of([
          new std.json.JsonField("system", std.json.JsonValue.Text("haxeon")),
          new std.json.JsonField("manifest", std.json.JsonValue.Text("haxeon.json"))
        ]))),
        new std.json.JsonField("entrypoints", std.json.JsonValue.Object(std.json.JsonObject.of([
          new std.json.JsonField("preview", entry)
        ])))
      ])))).unwrap();
      var store = root + "/cache/materia/memo";
      DiskStore.useProcess(new DiskStore(store, 1e9));
      function open():String return MateriaProjectRunner.loadProject(manifest).recipeDocument;
      function runs():Int return std.fs.Files.readText(counter).unwrap().length;
      check(open() == "onea.txt" && runs() == 1, "first open generates");
      check(open() == "onea.txt" && runs() == 1,
        "an unchanged reopen hits, although the generator wrote a file it had read");
      std.fs.Files.writeText(data, "two").unwrap();
      check(open() == "twoa.txt" && runs() == 2, "editing a file the generator read regenerates it");
      check(open() == "twoa.txt" && runs() == 2, "and the new output hits");
      std.fs.Files.writeText(optional, "x").unwrap();
      check(open() == "two+optionala.txt" && runs() == 3,
        "creating a file the generator looked for and did not find regenerates it");
      std.fs.Files.writeText(root + "/listed/b.txt", "b").unwrap();
      check(open() == "two+optionala.txt,b.txt" && runs() == 4,
        "changing a directory the generator listed regenerates it");
      std.fs.Files.writeText(root + "/listed/b.txt", "bb").unwrap();
      check(open() == "two+optionala.txt,b.txt" && runs() == 4, "editing a file in a listed directory does not");
    } catch (error:Dynamic) {
      if (previousCache != null) std.process.Environment.setVariable("XDG_CACHE_HOME", previousCache)
      else std.process.Environment.removeVariable("XDG_CACHE_HOME");
      DiskStore.useProcess(null);
      // The failure is what to report; a directory left behind is not worth hiding it.
      _ = std.fs.Files.removeTree(root);
      throw error;
    }
    if (previousCache != null) std.process.Environment.setVariable("XDG_CACHE_HOME", previousCache)
    else std.process.Environment.removeVariable("XDG_CACHE_HOME");
    DiskStore.useProcess(null);
    remove(root);
  }

  /** Removes a test's directory and everything in it. */
  static function remove(root:String):Void
    switch std.fs.Files.removeTree(root) {
      case Ok(_):
      case Err(error): throw 'Could not remove $root: $error';
    }


  static function modelOwnership():Void {
    var frame = materia.assembly.AssemblyFrames.identity();
    var definition:materia.assembly.AssemblyDefinition = {
      schemaVersion: materia.assembly.AssemblyDefinitionCodec.VERSION,
      id: "shared-fixture",
      lengthUnit: "mm",
      definitions: [{id: "body", connectors: [{name: "pin", frame: frame}]}],
      occurrences: [
        {id: "base", definition: "body", initialPose: frame},
        {id: "arm", definition: "body", initialPose: frame}
      ],
      joints: [{
        id: "slide",
        type: materia.assembly.AssemblyDefinition.AssemblyJointType.Prismatic,
        role: materia.assembly.AssemblyDefinition.AssemblyJointRole.Tree,
        parent: "base",
        parentConnector: "pin",
        child: "arm",
        childConnector: "pin",
        axis: {x: 1.0, y: 0.0, z: 0.0},
        limits: {lower: -10.0, upper: 10.0, velocity: null, effort: null},
        defaultValue: 0.0
      }]
    };
    var independent = new cadkit.modeling.AssemblyState(definition);
    definition.joints[0].defaultValue = 2.0;
    check(independent.joint("slide") == 0.0 && independent.definition.joints[0].defaultValue == 0.0,
      "editable definitions retain snapshot isolation");
    var model = cadkit.modeling.CompiledAssembly.takeOwnership(definition);
    check(model.definition == definition, "owned flat topology is transferred without copying");
    var root = materia.assembly.AssemblyFrames.identity();
    root.x = 3.0;
    var saved:materia.assembly.AssemblyDefinition.AssemblyStateRecord = {
      schemaVersion: materia.assembly.AssemblyDefinitionCodec.VERSION,
      definition: definition.id,
      jointCoordinates: [{joint: "slide", value: 2.0}],
      rootPoses: [{occurrence: "base", pose: root}]
    };
    var first = cadkit.modeling.AssemblyState.fromModel(model, saved);
    var second = cadkit.modeling.AssemblyState.fromModel(model, saved);
    check(first.model == second.model && first.model.kinematics == second.model.kinematics,
      "states share topology and compiled kinematics");
    first.setJoint("slide", 5.0);
    root.x = 90.0;
    check(first.worldPose("arm").x == 8.0 && second.worldPose("arm").x == 5.0,
      "joint values, root inputs and evaluated poses remain independent");
    var placement = materia.assembly.AssemblyFrames.identity();
    placement.x = 4.0;
    first.setRootPose("base", placement);
    placement.x = 99.0;
    var record = first.record();
    record.rootPoses[0].pose.x = 100.0;
    check(first.worldPose("arm").x == 9.0 && second.worldPose("arm").x == 5.0,
      "setters and exported records cannot alias mutable root poses");
    var replacement = cadkit.modeling.CompiledAssembly.snapshot(definition);
    check(replacement != model && replacement.kinematics != model.kinematics,
      "topology snapshots compile a fresh model");
    println("Assembly model ownership tests passed");
  }

  public static function main():Int {
    modelOwnership();
    if (std.process.Environment.arguments().indexOf("--ownership") >= 0) return 0;
    var installation = MateriaProjectRunner.installationRoot().toString();
    if (std.process.Environment.arguments().indexOf("--gantry") >= 0) {
      for (relative in [
        "gantry-picker/materia.project.json",
        "gantry-picker/materia.yaw.project.json",
        "gantry-welder/materia.project.json"
      ]) {
        var manifest = installation + "/machinekit/examples/" + relative;
        var started = std.time.Clock.unixTime();
        var first = MateriaProjectRunner.loadProject(manifest);
        var cold = std.time.Clock.unixTime() - started;
        var session = new app.ProjectDocumentSession(null, false);
        session.openGeneratedProject(first, manifest);
        var installed:cadkit.modeling.AssemblyState = @:privateAccess session.assemblyRuntime;
        check(first.assemblyModel != null && installed != null && installed.model == first.assemblyModel,
          "scene installation reuses the loader's compiled assembly model");
        started = std.time.Clock.unixTime();
        var repeatControl = new ProjectLoadControl();
        var second = MateriaProjectRunner.loadProject(manifest, null, repeatControl);
        check(!hasPhase(repeatControl, "Preparing geometry and physics"), "Gantry repeat skips preparation");
        check(CanonicalJson.write(first.physical) == CanonicalJson.write(second.physical), "cached Gantry physics");
        var warm = std.time.Clock.unixTime() - started;
        check(first.objects.length > 0 && second.objects.length == first.objects.length, "cached Gantry components");
        check(CanonicalJson.write(first.assemblyDefinition) == CanonicalJson.write(second.assemblyDefinition),
          "cached Gantry assembly");
        check(CanonicalJson.write(first.missions[0]) == CanonicalJson.write(second.missions[0]),
          "cached Gantry mission");
        println(relative + ": first=" + cold + " s, repeat=" + warm + " s, components=" + first.objects.length);
      }
      return 0;
    }
    var temporary = std.process.Environment.variable("TMPDIR");
    if (temporary == null || temporary.length == 0) temporary = "/tmp";
    var root = temporary + "/materia-loading-test-" + std.process.Environment.id() + "-"
      + std.random.Random.fromEntropy().int(1000000000);
    std.fs.Files.createDirectory(root).unwrap();
    var previousCache = std.process.Environment.variable("XDG_CACHE_HOME");
    std.process.Environment.setVariable("XDG_CACHE_HOME", root + "/cache");
    try {
      var config = std.json.JsonValue.Object(std.json.JsonObject.of([
        new std.json.JsonField("version", std.json.JsonValue.Integer(std.Int64.ofInt(1))),
        new std.json.JsonField("sourceRoots", std.json.JsonValue.List([std.json.JsonValue.Text(".")])),
        new std.json.JsonField("target", std.json.JsonValue.Text("host")),
        new std.json.JsonField("package", std.json.JsonValue.Object(std.json.JsonObject.of([
          new std.json.JsonField("name", std.json.JsonValue.Text("loading-fixture"))
        ]))),
        new std.json.JsonField("dependencies", std.json.JsonValue.Object(std.json.JsonObject.of([
          new std.json.JsonField("projectkit", std.json.JsonValue.Object(std.json.JsonObject.of([
            new std.json.JsonField("path", std.json.JsonValue.Text(installation + "/projectkit"))
          ])))
        ])))
      ]));
      std.fs.Files.writeText(root + "/haxeon.json", std.json.Json.print(config)).unwrap();
      var data = root + "/input.txt", counter = root + "/runs.txt";
      std.fs.Files.writeText(data, "first").unwrap();
      std.fs.Files.writeText(counter, "").unwrap();
      var source = 'import std.bytes.Bytes;\nimport std.fs.Files;\nimport materia.project.SceneArtifact;\n'
        + 'class LoadingPreview { public static function alternate(?document:String):Bytes return preview("alternate");\n'
        + 'public static function preview(?document:String):Bytes {\n'
        + 'Files.writeText(' + CanonicalJson.write(counter) + ', Files.readText(' + CanonicalJson.write(counter)
        + ').unwrap() + "x").unwrap();\n'
        + 'var vertices = Bytes.alloc(96); var coordinates = [0.0,0.0,0.0,1.0,0.0,0.0,0.0,1.0,0.0,0.0,0.0,1.0];\n'
        + 'for (i in 0...12) vertices.setDouble(i * 8, coordinates[i]);\n'
        + 'var indices = Bytes.alloc(48); var triangles = [0,2,1,0,1,3,0,3,2,1,2,3];\n'
        + 'for (i in 0...12) indices.setInt32(i * 4, triangles[i]);\n'
        + 'var part:materia.project.SceneArtifact.SceneArtifactPart = {id: "tetra", name: "Tetra", red: 0.5, green: 0.5, blue: 0.5, vertexCount: 4, indexCount: 12, '
        + 'vertices: vertices, normals: Bytes.alloc(96), indices: indices, faceRanges: [], '
        + 'physicalMassKg: 230.0, physicalMassDeclared: true, physicalInertiaKgM2: [3.0,0.1,0.2,0.1,4.0,0.3,0.2,0.3,5.0]};\n'
        + 'return SceneArtifact.encode({metresPerUnit: 1.0, parts: [part], recipeDocument: '
        + '(document == null ? Files.readText(' + CanonicalJson.write(data) + ').unwrap() : document) + "-v1"}); }}\n';
      std.fs.Files.writeText(root + "/LoadingPreview.hx", source).unwrap();
      function loadingManifest(cached:Bool):String {
        var entryFields:Array<std.json.JsonField> = [
          new std.json.JsonField("kind", std.json.JsonValue.Text("cad-preview")),
          new std.json.JsonField("module", std.json.JsonValue.Text("LoadingPreview")),
          new std.json.JsonField("function", std.json.JsonValue.Text("preview")),
          new std.json.JsonField("documentInput", std.json.JsonValue.Bool(true))
        ];
        if (cached) entryFields.push(new std.json.JsonField("cache",
          std.json.JsonValue.Object(std.json.JsonObject.of([]))));
        return std.json.Json.print(std.json.JsonValue.Object(std.json.JsonObject.of([
          new std.json.JsonField("format", std.json.JsonValue.Text("materia.project")),
          new std.json.JsonField("version", std.json.JsonValue.Integer(std.Int64.ofInt(1))),
          new std.json.JsonField("defaultEntrypoint", std.json.JsonValue.Text("preview")),
          new std.json.JsonField("build", std.json.JsonValue.Object(std.json.JsonObject.of([
            new std.json.JsonField("system", std.json.JsonValue.Text("haxeon")),
            new std.json.JsonField("manifest", std.json.JsonValue.Text("haxeon.json"))
          ]))),
          new std.json.JsonField("entrypoints", std.json.JsonValue.Object(std.json.JsonObject.of([
            new std.json.JsonField("preview", std.json.JsonValue.Object(std.json.JsonObject.of(entryFields)))
          ])))
        ])));
      }
      var manifest = root + "/materia.project.json";
      std.fs.Files.writeText(manifest, loadingManifest(true)).unwrap();
      var artifacts = root + "/cache/materia/memo";
      DiskStore.useProcess(new DiskStore(artifacts, 1e9));
      var coldControl = new ProjectLoadControl();
      var coldScene = MateriaProjectRunner.loadProject(manifest, null, coldControl);
      check(coldScene.recipeDocument == "first-v1", "cold output");
      var authored = coldScene.physical.parts[0];
      check(authored.physicalMassKg == 230.0 && authored.physicalMassDeclared == true
        && CanonicalJson.write(authored.physicalInertiaKgM2) == "[3,0.1,0.2,0.1,4,0.3,0.2,0.3,5]",
        "cold preparation retains authored mass and the complete inertia tensor");
      check(hasPhase(coldControl, "Preparing geometry and physics"), "cold load prepares data");
      var preparedDirectory = root + "/cache/materia/prepared-scenes";
      check(files(preparedDirectory, ".mtrp").length == 1, "cold load caches portable preparation");
      check(stored(artifacts, "output").length == 1, "declared deterministic output is cached");
      check(hasPhase(coldControl, "Building the project") && hasPhase(coldControl, "Running the project"),
        "cold load builds the generator and runs it");
      var warmControl = new ProjectLoadControl();
      var warmScene = MateriaProjectRunner.loadProject(manifest, null, warmControl);
      check(warmScene.recipeDocument == "first-v1", "warm output");
      check(!hasPhase(warmControl, "Running the project"), "warm load reuses the output of the same program");
      // A module nothing imports does not change the program, so the output made by it stays.
      std.fs.Files.writeText(root + "/Unrelated.hx", "class Unrelated {}\n").unwrap();
      var listingControl = new ProjectLoadControl();
      check(MateriaProjectRunner.loadProject(manifest, null, listingControl).recipeDocument == "first-v1",
        "new module output");
      check(!hasPhase(listingControl, "Running the project"), "a new module nothing imports keeps the output");
      check(std.fs.Files.readText(counter).unwrap() == "x", "reopens never run the generator again");
      check(!hasPhase(warmControl, "Preparing geometry and physics"), "warm load skips preparation");
      check(CanonicalJson.write(coldScene.physical) == CanonicalJson.write(warmScene.physical),
        "prepared physical properties match");
      check(CanonicalJson.write(coldScene.objects) == CanonicalJson.write(warmScene.objects),
        "prepared occurrences match");
      check(CanonicalJson.write(coldScene.localCentersByDefinition)
        == CanonicalJson.write(warmScene.localCentersByDefinition),
        "prepared centers match");
      for (key in coldScene.geometryBySnapshot.keys()) {
        var fresh = coldScene.geometryBySnapshot.get(key), cached = warmScene.geometryBySnapshot.get(key);
        check(cached != null && fresh != cached
          && fresh.vertexCount() == cached.vertexCount() && fresh.triangleCount() == cached.triangleCount(),
          "fresh native geometry ownership with matching mesh counts");
      }
      var artifactBytes = payload(stored(artifacts, "output")[0]);
      var digest = Sha256.digest(artifactBytes), artifactHash = new StringBuilder();
      var digits = "0123456789abcdef";
      for (i in 0...digest.length) {
        var value = digest.get(i);
        artifactHash.append(digits.charAt(value >>> 4));
        artifactHash.append(digits.charAt(value & 15));
      }
      var artifact = SceneArtifact.decode(artifactBytes);
      var portable = new PreparedProjectCache(artifactHash.toString(),
        app.PreparedSceneCaches.current()).read(artifact.parts);
      check(portable != null && portable.length == artifact.parts.length, "portable prepared data decodes");
      for (i in 0...artifact.parts.length) {
        var item = portable[i];
        var expected = CadPreviewGeometry.prepare(artifact.parts[i],
          item.geometry.minimum,
          item.geometry.maximum,
          artifact.metresPerUnit);
        check(sameBytes(expected.positions, item.geometry.positions)
          && sameBytes(expected.normals, item.geometry.normals),
          "cached packed streams match fresh conversion byte for byte");
      }
      var preparedPath = files(preparedDirectory, ".mtrp")[0];
      var memory = new MemoryPreparedStore();
      var context:app.PreparedSceneCaches.PreparedSceneCacheContext = {store: memory, buildIdentity: "fixture-build-a"};
      var loader = new app.ProjectArtifactLoader(context);
      check(loader.tryLoadCached(artifactBytes) == null && memory.writes == 0,
        "cache-only lookup never computes or publishes missing preparation");
      loader.load(artifactBytes);
      var cachedControl = new ProjectLoadControl();
      loader.load(artifactBytes, cachedControl);
      check(memory.writes == 1 && !hasPhase(cachedControl, "Preparing geometry and physics"),
        "injected store reuses preparation");
      var fast = loader.tryLoadCached(artifactBytes);
      check(fast != null && fast.objects.length == coldScene.objects.length && memory.writes == 1,
        "cache-only lookup materializes a valid cached scene without rewriting it");
      context.buildIdentity = "fixture-build-b";
      loader.load(artifactBytes);
      check(memory.writes == 2, "build identity invalidates preparation");
      memory.unavailable = true;
      check(loader.load(artifactBytes).objects.length == coldScene.objects.length,
        "unavailable cache remains optional");
      var workerStore = new MemoryPreparedStore();
      var workerLoader = new app.ProjectArtifactLoader({store: workerStore, buildIdentity: "worker-fixture"});
      var packed = app.PreparedSceneCodec.encode(portable);
      var workerControl = new ProjectLoadControl();
      var workerScene = workerLoader.load(artifactBytes, workerControl, packed, true);
      check(workerStore.writes == 1 && !hasPhase(workerControl,
        "Preparing geometry and physics") && CanonicalJson.write(workerScene.physical)
        == CanonicalJson.write(coldScene.physical),
        "worker data materializes without preparation and publishes exact portable physics");
      packed.set(packed.length - 1, packed.get(packed.length - 1) ^ 1);
      var workerRejected = false;
      try workerLoader.load(artifactBytes, null, packed, true) catch (_:Dynamic) workerRejected = true;
      check(workerRejected && workerStore.writes == 1, "invalid worker data fails without cache publication");
      var exported = root + "/Standalone.mtrg";
      std.fs.Files.write(exported, artifactBytes).unwrap();
      check(app.ProjectSourceLoader.executionRequirement(exported).kind == "prebuilt-artifact",
        "artifact requires no source execution");
      check(app.editor.ProjectUiExtension.open(exported) == null,
        "binary artifacts are never parsed as project UI manifests");
      check(app.ProjectSourceLoader.load(exported).objects.length == coldScene.objects.length,
        "standalone artifact opens without generator");
      check(std.fs.Files.readText(counter).unwrap() == "x", "artifact opens never execute source");
      var standalone = SceneArtifact.decode(artifactBytes);
      standalone.recipeDocument = null;
      var exportedBytes = SceneArtifact.encode(standalone);
      std.fs.Files.write(exported, exportedBytes).unwrap();
      var hasNul = false;
      for (index in 0...exportedBytes.length) if (exportedBytes.get(index) == 0) hasNul = true;
      // Reading this file as text throws "HashLink String cannot contain NUL"; a document open must read bytes.
      check(hasNul, "the .mtrg fixture is binary");
      var session = new app.ProjectDocumentSession(null, false);
      session.open(exported);
      var example = new app.ProjectDocumentSession(null, false);
      example.openExample(exported);
      check(example.path == null && example.projectReference == exported
        && example.scene.records().length == coldScene.objects.length,
        "a binary example retains its artifact source in an untitled document");
      example.dispose();
      session.save(root + "/Saved.materia");
      var reopened = new app.ProjectDocumentSession(null, false);
      reopened.open(root + "/Saved.materia");
      check(reopened.projectReference == exported && reopened.scene.records().length == coldScene.objects.length,
        "saved document retains artifact reference and reopens without source");
      std.fs.Files.writeText(root + "/Broken.mtrg", "bad").unwrap();
      var rejected = false;
      try reopened.open(root + "/Broken.mtrg") catch (_:Dynamic) rejected = true;
      check(rejected
        && reopened.projectReference == exported && reopened.scene.records().length == coldScene.objects.length,
        "failed artifact replacement preserves current document");

      var bytes = std.fs.Files.read(preparedPath).unwrap();
      bytes.set(bytes.length - 1, bytes.get(bytes.length - 1) ^ 1);
      std.fs.Files.write(preparedPath, bytes).unwrap();
      var repairControl = new ProjectLoadControl();
      var repaired = MateriaProjectRunner.loadProject(manifest, null, repairControl);
      check(hasPhase(repairControl, "Preparing geometry and physics"), "corrupt preparation is rebuilt");
      check(CanonicalJson.write(repaired.physical) == CanonicalJson.write(coldScene.physical),
        "repair preserves physics");
      var repairedControl = new ProjectLoadControl();
      MateriaProjectRunner.loadProject(manifest, null, repairedControl);
      check(!hasPhase(repairedControl, "Preparing geometry and physics"), "repaired cache is reusable");
      check(std.fs.Files.readText(counter).unwrap() == "x", "warm open skips execution");
      var preparedBeforeRecipe = files(preparedDirectory, ".mtrp").length;
      var recipeA = '{"recipe":"a"}', recipeB = '{"recipe":"b"}';
      check(MateriaProjectRunner.loadProject(manifest, recipeA).recipeDocument == recipeA + "-v1",
        "first editable input");
      check(files(preparedDirectory,
        ".mtrp").length > preparedBeforeRecipe, "changed artifact selects new preparation");
      check(MateriaProjectRunner.loadProject(manifest, recipeB).recipeDocument == recipeB + "-v1",
        "changed editable input");
      check(std.fs.Files.readText(counter).unwrap() == "xxx", "each new editable input executes once");
      check(MateriaProjectRunner.loadProject(manifest, '{ "recipe": "a" }').recipeDocument == recipeA + "-v1",
        "unchanged editable input reopens across canonical JSON formatting");
      check(std.fs.Files.readText(counter).unwrap() == "xxx", "unchanged editable input hits the output cache");
      for (path in stored(artifacts, "output")) std.fs.Files.write(path, framed("corrupt")).unwrap();
      check(MateriaProjectRunner.loadProject(manifest).recipeDocument == "first-v1", "corrupt output regenerates");
      check(std.fs.Files.readText(counter).unwrap() == "xxxx", "corrupt output executes again");
      std.fs.Files.writeText(data, "other").unwrap();
      check(MateriaProjectRunner.loadProject(manifest).recipeDocument == "other-v1",
        "same-size declared input edit invalidates output");
      std.fs.Files.writeText(root + "/LoadingPreview.hx", source.replace("-v1", "-v2")).unwrap();
      var editControl = new ProjectLoadControl();
      check(MateriaProjectRunner.loadProject(manifest, null, editControl).recipeDocument == "other-v2",
        "same-size source edit invalidates code and output");
      check(hasPhase(editControl, "Running the project"), "a source edit runs the rebuilt generator");
      std.fs.Files.writeText(manifest, loadingManifest(false)).unwrap();
      var before = stored(artifacts, "output").length;
      MateriaProjectRunner.loadProject(manifest);
      MateriaProjectRunner.loadProject(manifest);
      check(stored(artifacts, "output").length == before, "uncached generators never cache output");
      check(std.fs.Files.readText(counter).unwrap().length == 8, "uncached generator executes on each open");
      var control = new ProjectLoadControl();
      control.cancel();
      var cancelled = false;
      try MateriaProjectRunner.loadProject(manifest,
        null, control) catch (error:Dynamic) cancelled = '$error' == ProjectLoadControl.CANCELLED;
      check(cancelled && std.fs.Files.readText(counter).unwrap().length == 8, "cancelled open executes no generator");
      // Variants select entrypoints; each keeps its own cached output, and switching never serves the other's.
      std.fs.Files.writeText(manifest, '{"format":"materia.project","version":1,"defaultEntrypoint":"preview",'
        + '"build":{"system":"haxeon","manifest":"haxeon.json"},"entrypoints":{'
        + '"preview":{"kind":"cad-preview","module":"LoadingPreview","function":"preview","cache":{}},'
        + '"alternate":{"kind":"cad-preview","module":"LoadingPreview","function":"alternate","cache":{}}},'
        + '"defaultVariant":"main","variants":['
        + '{"id":"main","label":"Main","entrypoint":"preview","kind":"configuration","summary":"Main."},'
        + '{"id":"other","label":"Other","entrypoint":"alternate","kind":"study","summary":"Other."}]}').unwrap();
      var runsBeforeVariants = std.fs.Files.readText(counter).unwrap().length;
      check(MateriaProjectRunner.loadProject(manifest, null, null, "main").recipeDocument == "other-v2",
        "default variant output");
      check(MateriaProjectRunner.loadProject(manifest, null, null, "other").recipeDocument == "alternate-v2",
        "variant change misses the other variant's output");
      check(MateriaProjectRunner.loadProject(manifest, null, null, "main").recipeDocument == "other-v2",
        "variant switch back hits");
      check(MateriaProjectRunner.loadProject(manifest, null, null, "other").recipeDocument == "alternate-v2",
        "variant hits");
      check(std.fs.Files.readText(counter).unwrap().length == runsBeforeVariants + 2,
        "each variant executes once, then reuses its output");
      // Artifacts are store entries like any other: a store over its cap evicts them, and the next open regenerates the same output.
      var runsBeforeEviction = std.fs.Files.readText(counter).unwrap().length;
      var kept = MateriaProjectRunner.loadProject(manifest, null, null, "main").recipeDocument;
      check(stored(artifacts, "output").length > 0 && stored(artifacts, "reads").length > 0,
        "the store holds an output and the files its run read");
      var tiny = new DiskStore(artifacts, 1.0);
      tiny.evict();
      check(files(artifacts, ".memo").length == 0, "a store over its cap evicts outputs and their read lists");
      var regenerated = MateriaProjectRunner.loadProject(manifest, null, null, "main").recipeDocument;
      check(regenerated == kept, "after eviction the next open regenerates the same output");
      check(std.fs.Files.readText(counter).unwrap().length == runsBeforeEviction + 1,
        "the evicted output was generated again");
    } catch (error:Dynamic) {
      if (previousCache != null) std.process.Environment.setVariable("XDG_CACHE_HOME", previousCache)
      else std.process.Environment.removeVariable("XDG_CACHE_HOME");
      DiskStore.useProcess(null);
      // The failure is what to report; a directory left behind is not worth hiding it.
      _ = std.fs.Files.removeTree(root);
      throw error;
    }
    if (previousCache != null) std.process.Environment.setVariable("XDG_CACHE_HOME", previousCache)
    else std.process.Environment.removeVariable("XDG_CACHE_HOME");
    DiskStore.useProcess(null);
    remove(root);
    kernelCacheInGeneration(installation);
    nativeIdentityTracksBuild(installation);
    generatorInputs(installation);
    println("Project loading tests passed");
    return 0;
  }
}

private class MemoryPreparedStore implements app.PreparedSceneStore {
  var entries:Map<String, Bytes> = new Map();
  public var writes:Int = 0;
  public var unavailable:Bool = false;
  public function new() {}
  public function read(key:String):Null<Bytes> {
    if (unavailable) throw "storage unavailable";
    return entries.get(key);
  }
  public function write(key:String, bytes:Bytes):Void {
    if (unavailable) throw "storage unavailable";
    entries.set(key, bytes);
    writes++;
  }
}
