package tests;

import app.Present;
import app.headless.HaxeonLaunchPlan;
import app.headless.MateriaProjectRunner;
import app.headless.ProjectSourceLoader;
import materia.assembly.AssemblyDefinition.AssemblyVector;
import materia.cad.cache.DiskStore;
import materia.cad.scene.CadPreviewGeometry;
import materia.machine.artifacts.MachineArtifacts;
import materia.project.CanonicalJson;
import materia.project.SceneArtifact;
import materia.project.SceneArtifactExtension.SceneArtifactValidation;
import materia.project.scene.PreparedProjectCache;
import materia.project.scene.ProjectLoadControl;
import std.bytes.Bytes;
import std.crypto.Sha256;
import std.text.StringBuilder;

/** Exercise real child processes and both caches, including editable and uncached generators. */
class ProjectLoadingTests {
  static function check(value:Bool, message:String):Void if (!value) throw message;

  static function sameBytes(a:Bytes, b:Bytes):Bool {
    if (a.length != b.length) return false;
    for (i in 0...a.length) {
      if (a.get(i) != b.get(i)) return false;
    }
    return true;
  }

  static function hasPhase(control:ProjectLoadControl, name:String):Bool {
    final profile = Present.of(CanonicalJson.toJsonValue(control.profile()).asObject());
    for (phase in Present.of(profile.array("phases"))) {
      if (Present.of(phase.asObject()).string("phase") == name)
        return true;
    }
    return false;
  }

  static function files(root:String,
      extension:String):Array<String> return [for (name in [for (_e in std.fs.Files.list(root).unwrap()) _e.name])
    if (name.endsWith(extension)) root + "/" + name];

  /** The store's entries are `<sha256>.memo` files: an 8-byte frame, then the payload. Which kind one is shows in its first bytes. */
  static function kindOf(path:String):String {
    final bytes = std.fs.Files.read(path).unwrap();
    if (bytes.length < 11) return "other";
    if (bytes.get(8) == "[".code) return "reads";
    try SceneArtifact.decodeView(bytes.sub(8, bytes.length - 8)) catch (_:Exception) return "kernel";
    return "output";
  }

  static function stored(store:String,
      kind:String):Array<String> return [for (path in files(store, ".memo")) if (kindOf(path) == kind) path];

  static function payload(path:String):Bytes {
    final bytes = std.fs.Files.read(path).unwrap();
    return bytes.sub(8, bytes.length - 8);
  }

  /** `text` as a well-formed store entry, so the damage a test plants is in the payload and not in the frame. */
  static function framed(text:String):Bytes {
    final body = Bytes.ofString(text);
    final bytes = Bytes.alloc(8 + body.length);
    bytes.setInt32(0, 0x4D454D31);
    bytes.setInt32(4, body.length);
    bytes.blit(8, body, 0, body.length);
    return bytes;
  }

  /*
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
    final config = std.toml.TomlTable.of([
      std.toml.TomlField("version", std.toml.TomlValue.Integer(std.Int64.ofInt(1))),
      std.toml.TomlField("entry", std.toml.TomlValue.String("KernelPreview")),
      std.toml.TomlField("sourceRoots", std.toml.TomlValue.Array([std.toml.TomlValue.String(".")])),
      std.toml.TomlField("target", std.toml.TomlValue.String("host")),
      std.toml.TomlField("package", std.toml.TomlValue.Table(std.toml.TomlTable.of([
        std.toml.TomlField("name", std.toml.TomlValue.String("kernel-cache-fixture"))
      ]))),
      std.toml.TomlField("dependencies", std.toml.TomlValue.Table(std.toml.TomlTable.of([
        std.toml.TomlField("materia-project", std.toml.TomlValue.Table(std.toml.TomlTable.of([
          std.toml.TomlField("path", std.toml.TomlValue.String(installation + "/core/project"))
        ]))),
        std.toml.TomlField("materia-cad", std.toml.TomlValue.Table(std.toml.TomlTable.of([
          std.toml.TomlField("path", std.toml.TomlValue.String(installation + "/cad"))
        ])))
      ])))
    ]);
    std.fs.Files.writeText(root + "/haxeon.toml", std.toml.Toml.stringify(config)).unwrap();
    std.fs.Files.writeText(root + "/KernelPreview.hx",
      'import std.bytes.Bytes;\nimport materia.project.SceneArtifact;\n'
      + 'class KernelPreview { static function main():Void preview();\n'
      + 'public static function preview():Bytes {\n'
      + 'var drilled = materia.cad.Shape.box(10, 10, 10).cut(materia.cad.Shape.box(4, 4, 20));\n'
      + 'if (drilled.volume() < 1) throw "no geometry";\n'
      + 'var identity = materia.cad.cache.NativeIdentity.get();\n'
      + 'if (identity == null) throw "kernel cache off: no native identity";\n'
      + 'var out = std.process.Environment.variable("MATERIA_IDENTITY_OUT"); if (out != null) std.fs.Files.writeText(out, identity).unwrap();\n'
      + 'var vertices = Bytes.alloc(96); var coordinates = [0.0,0.0,0.0,1.0,0.0,0.0,0.0,1.0,0.0,0.0,0.0,1.0];\n'
      + 'for (i in 0...12) vertices.setDouble(i * 8, coordinates[i]);\n'
      + 'var indices = Bytes.alloc(48); var triangles = [0,2,1,0,1,3,0,3,2,1,2,3];\n'
      + 'for (i in 0...12) indices.setInt32(i * 4, triangles[i]);\n'
      + 'var part:materia.project.SceneArtifact.SceneArtifactPart = {id: "tetra", name: "Tetra", red: 0.5, green: 0.5, blue: 0.5, vertexCount: 4, indexCount: 12, '
      + 'vertices: vertices, normals: Bytes.alloc(96), indices: indices, faceRanges: []};\n'
      + 'return SceneArtifact.encode({metresPerUnit: 1.0, parts: [part]}); }}\n').unwrap();
    final manifest = root + "/materia.project.hxon";
    std.fs.Files.writeText(manifest,
      'project "Example" { version = 1 manifest = "haxeon.toml" defaultEntrypoint = "preview" entrypoint "preview" { module = "KernelPreview" function = "preview" cache = true } }')
      .unwrap();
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
    if (temporary == null || temporary == "") temporary = "/tmp";
    final root = temporary + "/materia-native-identity-test-" + std.process.Environment.id() + "-"
      + std.random.Random.fromEntropy().int(1000000000);
    std.fs.Files.createDirectory(root).unwrap();
    try {
      std.fs.Files.createDirectory(root + "/fixture").unwrap();
      kernelFixture(root + "/fixture", installation);
      final plan = HaxeonLaunchPlan.build(std.fs.Path.of(root + "/fixture"),
        "Could not build the kernel fixture");
      final planned = plan.environment.get("LD_LIBRARY_PATH");
      check(planned != null, "the launch plan names a library path");
      final libraryPath:String = Present.of(planned);
      var cadkit:Null<String> = null;
      var occt:Null<String> = null;
      for (directory in libraryPath.split(":")) {
        if (directory == "" || !std.fs.Files.metadata(directory).isOk() || !(switch std.fs.Files.metadata(directory) {
          case Ok(_m): _m.isDirectory();
          case Err(_): false;
        })) {
          continue;
        }
        if (cadkit == null && std.fs.Files.metadata(directory + "/libcadkit-core.so").isOk()) {
          cadkit = directory
            + "/libcadkit-core.so";
        }
        if (occt == null && std.fs.Files.metadata(directory + "/libTKernel.so").isOk()) occt = directory;
      }
      final occtDirectory = std.process.Environment.variable("CADKIT_OCCT_DIR");
      if (occt == null && occtDirectory != null) occt = occtDirectory + "/lib";
      check(cadkit != null && occt != null,
        "the plan's library path names the CadKit library and the OCCT libraries are found");
      /** Runs the fixture with `first` ahead of the plan's library path and returns the native identity it saw. */
      function identityWith(first:String, name:String):String {
        final environment = plan.environment.copy();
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
      final cadkitLibrary:String = Present.of(cadkit);
      copyFile(cadkitLibrary, root + "/one/libcadkit-core.so");
      copyFile(cadkitLibrary, root + "/two/libcadkit-core.so");
      final identity = identityWith(root + "/one", "a");
      check(identityWith(root + "/two", "b") == identity,
        "an identical copy of the CadKit library keeps the native identity");
      // Same size, other content (the file's last byte, which nothing loads).
      final bytes = std.fs.Files.read(cadkitLibrary).unwrap();
      bytes.set(bytes.length - 1, bytes.get(bytes.length - 1) ^ 1);
      std.fs.Files.createDirectory(root + "/three").unwrap();
      std.fs.Files.write(root + "/three/libcadkit-core.so", bytes).unwrap();
      check(identityWith(root + "/three", "c") != identity,
        "a CadKit library with other content changes the native identity");
      // Another OCCT stamp, and none, on a copy of the install (the shared one is in use by other processes).
      final occtLibraries:String = Present.of(occt);
      final prefix = ({final _p = std.fs.Path.of(occtLibraries).parent();
      _p?.toString() ?? "";
      });
      check(std.fs.Files.metadata(prefix + "/occt.identity").isOk(),
        "the OCCT install has an identity stamp (" + prefix + "/occt.identity)");
      std.fs.Files.createDirectory(root + "/occt").unwrap();
      check(std.process.Command("cp").args(["-a", occtLibraries, root + "/occt/lib"]).status().unwrap().succeeded(),
        "copied the OCCT libraries");
      std.fs.Files.writeText(root + "/occt/occt.identity",
        std.fs.Files.readText(prefix + "/occt.identity").unwrap()).unwrap();
      final withOcct = root + "/one:" + root + "/occt/lib";
      check(identityWith(withOcct, "d") == identity,
        "a copy of the OCCT install with the same stamp keeps the native identity");
      std.fs.Files.writeText(root + "/occt/occt.identity", "another build\n").unwrap();
      check(identityWith(withOcct, "e") != identity, "another OCCT stamp changes the native identity");
      std.fs.Files.delete(root + "/occt/occt.identity").unwrap();
      var message:Null<String> = null;
      try identityWith(withOcct, "f") catch (error:Exception) message = '$error';
      check(message != null && message.contains("no native identity"),
        "an OCCT install without a stamp turns the kernel cache off: " + message);
    } catch (error:Exception) {
      // The failure is what to report; a directory left behind is not worth hiding it.
      _ = std.fs.Files.removeTree(root);
      throw error;
    }
    remove(root);
  }

  static function kernelCacheInGeneration(installation:String):Void {
    var temporary = std.process.Environment.variable("TMPDIR");
    if (temporary == null || temporary == "") temporary = "/tmp";
    final root = temporary + "/materia-kernel-cache-test-" + std.process.Environment.id() + "-"
      + std.random.Random.fromEntropy().int(1000000000);
    std.fs.Files.createDirectory(root).unwrap();
    final previousCache = std.process.Environment.variable("XDG_CACHE_HOME");
    std.process.Environment.setVariable("XDG_CACHE_HOME", root + "/cache");
    try {
      final manifest = kernelFixture(root, installation);
      final store = root + "/cache/materia/memo";
      DiskStore.useProcess(DiskStore(store, 1e9));
      MachineArtifacts.runner().loadProject(manifest, SkipExtensions);
      check(stored(store, "kernel").length > 0, "the generator's kernel operations are in the store after the open");
      check(stored(store, "output").length == 1, "and so is its output");
      // The generator created the store's directories while it ran; asking whether they existed must not make its output stale.
      final again = ProjectLoadControl();
      MachineArtifacts.runner().loadProject(manifest, SkipExtensions, null, again);
      check(!hasPhase(again, "Running the project"),
        "a generator that used the kernel cache is not regenerated on the next open");
    } catch (error:Exception) {
      if (previousCache != null) {
        std.process.Environment.setVariable("XDG_CACHE_HOME", previousCache);
      } else {
        std.process.Environment.removeVariable("XDG_CACHE_HOME");
      }
      DiskStore.useProcess(null);
      // The failure is what to report; a directory left behind is not worth hiding it.
      _ = std.fs.Files.removeTree(root);
      throw error;
    }
    if (previousCache != null) {
      std.process.Environment.setVariable("XDG_CACHE_HOME", previousCache);
    } else {
      std.process.Environment.removeVariable("XDG_CACHE_HOME");
    }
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
    if (temporary == null || temporary == "") temporary = "/tmp";
    final root = temporary + "/materia-reads-test-" + std.process.Environment.id() + "-"
      + std.random.Random.fromEntropy().int(1000000000);
    std.fs.Files.createDirectory(root).unwrap();
    std.fs.Files.createDirectory(root + "/listed").unwrap();
    final previousCache = std.process.Environment.variable("XDG_CACHE_HOME");
    std.process.Environment.setVariable("XDG_CACHE_HOME", root + "/cache");
    try {
      final config = std.toml.TomlTable.of([
        std.toml.TomlField("version", std.toml.TomlValue.Integer(std.Int64.ofInt(1))),
        std.toml.TomlField("sourceRoots", std.toml.TomlValue.Array([std.toml.TomlValue.String(".")])),
        std.toml.TomlField("target", std.toml.TomlValue.String("host")),
        std.toml.TomlField("package", std.toml.TomlValue.Table(std.toml.TomlTable.of([
          std.toml.TomlField("name", std.toml.TomlValue.String("reads-fixture"))
        ]))),
        std.toml.TomlField("dependencies", std.toml.TomlValue.Table(std.toml.TomlTable.of([
          std.toml.TomlField("materia-project", std.toml.TomlValue.Table(std.toml.TomlTable.of([
            std.toml.TomlField("path", std.toml.TomlValue.String(installation + "/core/project"))
          ])))
        ])))
      ]);
      std.fs.Files.writeText(root + "/haxeon.toml", std.toml.Toml.stringify(config)).unwrap();
      final counter = root + "/runs.txt";
      final data = root + "/data.txt";
      final optional = root + "/optional.txt";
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
      final manifest = root + "/materia.project.hxon";
      std.fs.Files.writeText(manifest,
        'project "Example" { version = 1 manifest = "haxeon.toml" defaultEntrypoint = "preview" entrypoint "preview" { module = "ReadsPreview" function = "preview" cache = true } }')
        .unwrap();
      final store = root + "/cache/materia/memo";
      DiskStore.useProcess(DiskStore(store, 1e9));
      function open():String return Present.of(MachineArtifacts.runner().loadProject(manifest,
        SkipExtensions).recipeDocument);
      function runs():Int return std.fs.Files.readText(counter).unwrap().byteLength();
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
    } catch (error:Exception) {
      if (previousCache != null) {
        std.process.Environment.setVariable("XDG_CACHE_HOME", previousCache);
      } else {
        std.process.Environment.removeVariable("XDG_CACHE_HOME");
      }
      DiskStore.useProcess(null);
      // The failure is what to report; a directory left behind is not worth hiding it.
      _ = std.fs.Files.removeTree(root);
      throw error;
    }
    if (previousCache != null) {
      std.process.Environment.setVariable("XDG_CACHE_HOME", previousCache);
    } else {
      std.process.Environment.removeVariable("XDG_CACHE_HOME");
    }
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
    final frame = materia.assembly.AssemblyFrames.identity();
    final definition:materia.assembly.AssemblyDefinition = {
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
        axis: AssemblyVector(1.0, 0.0, 0.0),
        limits: {lower: -10.0, upper: 10.0, velocity: null, effort: null},
        defaultValue: 0.0
      }]
    };
    final independent = materia.cad.modeling.AssemblyState(definition);
    definition.joints[0].defaultValue = 2.0;
    check(independent.joint("slide") == 0.0 && independent.definition.joints[0].defaultValue == 0.0,
      "editable definitions retain snapshot isolation");
    final model = materia.cad.modeling.CompiledAssembly.takeOwnership(definition);
    check(model.definition == definition, "owned flat topology is transferred without copying");
    final root = materia.assembly.AssemblyFrames.translation(3.0, 0, 0);
    final saved:materia.assembly.AssemblyDefinition.AssemblyStateRecord = {
      schemaVersion: materia.assembly.AssemblyDefinitionCodec.VERSION,
      definition: definition.id,
      jointCoordinates: [{joint: "slide", value: 2.0}],
      rootPoses: [{occurrence: "base", pose: root}]
    };
    final first = materia.cad.modeling.AssemblyState.fromModel(model, saved);
    final second = materia.cad.modeling.AssemblyState.fromModel(model, saved);
    check(first.model == second.model && first.model.kinematics == second.model.kinematics,
      "states share topology and compiled kinematics");
    first.setJoint("slide", 5.0);
    saved.rootPoses[0].pose = materia.assembly.AssemblyFrames.translation(90.0, 0, 0);
    check(first.worldPose("arm").x == 8.0 && second.worldPose("arm").x == 5.0,
      "joint values, root inputs and evaluated poses remain independent");
    first.setRootPose("base", materia.assembly.AssemblyFrames.translation(4.0, 0, 0));
    final record = first.record();
    record.rootPoses[0].pose = materia.assembly.AssemblyFrames.translation(100.0, 0, 0);
    check(first.worldPose("arm").x == 9.0 && second.worldPose("arm").x == 5.0,
      "setters and exported records cannot alias mutable root poses");
    final replacement = materia.cad.modeling.CompiledAssembly.snapshot(definition);
    check(replacement != model && replacement.kinematics != model.kinematics,
      "topology snapshots compile a fresh model");
    println("Assembly model ownership tests passed");
  }

  public static function main():Int {
    modelOwnership();
    if (std.process.Environment.arguments().contains("--ownership")) return 0;
    final installation = MateriaProjectRunner.installationRoot().toString();
    if (std.process.Environment.arguments().contains("--gantry")) {
      for (relative in [
        "app/tests/fixtures/project-variants/materia.mission.project.hxon"
      ]) {
        final manifest = installation + "/" + relative;
        var started = std.time.Clock.unixTime();
        final first = MachineArtifacts.runner().loadProject(manifest, SkipExtensions);
        final cold = std.time.Clock.unixTime() - started;
        final session = app.project.ProjectDocumentSession(false);
        session.openGeneratedProject(first, manifest);
        final installed:materia.cad.modeling.AssemblyState =
          Present.of(materia.sim.blueprint.ui.AssemblySessionRuntime.of(session).runtime);
        check(first.assemblyModel != null && installed != null && installed.model == first.assemblyModel,
          "scene installation reuses the loader's compiled assembly model");
        started = std.time.Clock.unixTime();
        final repeatControl = ProjectLoadControl();
        final second = MachineArtifacts.runner().loadProject(manifest, SkipExtensions, null, repeatControl);
        check(!hasPhase(repeatControl, "Preparing geometry and physics"), "Gantry repeat skips preparation");
        check(CanonicalJson.write(first.physical) == CanonicalJson.write(second.physical), "cached Gantry physics");
        final warm = std.time.Clock.unixTime() - started;
        check(first.objects.length > 0 && second.objects.length == first.objects.length, "cached Gantry components");
        check(CanonicalJson.write(first.assemblyDefinition) == CanonicalJson.write(second.assemblyDefinition),
          "cached Gantry assembly");
        check(CanonicalJson.write(Present.of(first.missions)[0]) == CanonicalJson.write(Present.of(second.missions)[0]),
          "cached Gantry mission");
        println(relative + ": first=" + cold + " s, repeat=" + warm + " s, components=" + first.objects.length);
      }
      return 0;
    }
    var temporary = std.process.Environment.variable("TMPDIR");
    if (temporary == null || temporary == "") temporary = "/tmp";
    final root = temporary + "/materia-loading-test-" + std.process.Environment.id() + "-"
      + std.random.Random.fromEntropy().int(1000000000);
    std.fs.Files.createDirectory(root).unwrap();
    final previousCache = std.process.Environment.variable("XDG_CACHE_HOME");
    std.process.Environment.setVariable("XDG_CACHE_HOME", root + "/cache");
    try {
      final config = std.toml.TomlTable.of([
        std.toml.TomlField("version", std.toml.TomlValue.Integer(std.Int64.ofInt(1))),
        std.toml.TomlField("sourceRoots", std.toml.TomlValue.Array([std.toml.TomlValue.String(".")])),
        std.toml.TomlField("target", std.toml.TomlValue.String("host")),
        std.toml.TomlField("package", std.toml.TomlValue.Table(std.toml.TomlTable.of([
          std.toml.TomlField("name", std.toml.TomlValue.String("loading-fixture"))
        ]))),
        std.toml.TomlField("dependencies", std.toml.TomlValue.Table(std.toml.TomlTable.of([
          std.toml.TomlField("materia-project", std.toml.TomlValue.Table(std.toml.TomlTable.of([
            std.toml.TomlField("path", std.toml.TomlValue.String(installation + "/core/project"))
          ])))
        ])))
      ]);
      std.fs.Files.writeText(root + "/haxeon.toml", std.toml.Toml.stringify(config)).unwrap();
      final data = root + "/input.txt";
      final counter = root + "/runs.txt";
      std.fs.Files.writeText(data, "first").unwrap();
      std.fs.Files.writeText(counter, "").unwrap();
      final source = 'import std.bytes.Bytes;\nimport std.fs.Files;\nimport materia.project.SceneArtifact;\n'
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
        return 'project "Example" { version = 1 manifest = "haxeon.toml" defaultEntrypoint = "preview" entrypoint "preview" { module = "LoadingPreview" function = "preview" documentInput = true cache = $cached } }';
      }
      final manifest = root + "/materia.project.hxon";
      std.fs.Files.writeText(manifest, loadingManifest(true)).unwrap();
      final artifacts = root + "/cache/materia/memo";
      DiskStore.useProcess(DiskStore(artifacts, 1e9));
      final coldControl = ProjectLoadControl();
      final coldScene = MachineArtifacts.runner().loadProject(manifest, SkipExtensions, null, coldControl);
      check(coldScene.recipeDocument == "first-v1", "cold output");
      final authored = coldScene.physical.parts[0];
      check(authored.physicalMassKg == 230.0 && authored.physicalMassDeclared == true
        && CanonicalJson.write(authored.physicalInertiaKgM2) == "[3,0.1,0.2,0.1,4,0.3,0.2,0.3,5]",
        "cold preparation retains authored mass and the complete inertia tensor");
      check(hasPhase(coldControl, "Preparing geometry and physics"), "cold load prepares data");
      final preparedDirectory = root + "/cache/materia/prepared-scenes";
      check(files(preparedDirectory, ".mtrp").length == 1, "cold load caches portable preparation");
      check(stored(artifacts, "output").length == 1, "declared deterministic output is cached");
      check(hasPhase(coldControl, "Building the project") && hasPhase(coldControl, "Running the project"),
        "cold load builds the generator and runs it");
      final warmControl = ProjectLoadControl();
      final warmScene = MachineArtifacts.runner().loadProject(manifest, SkipExtensions, null, warmControl);
      check(warmScene.recipeDocument == "first-v1", "warm output");
      check(!hasPhase(warmControl, "Running the project"), "warm load reuses the output of the same program");
      // A module nothing imports does not change the program, so the output made by it stays.
      std.fs.Files.writeText(root + "/Unrelated.hx", "class Unrelated {}\n").unwrap();
      final listingControl = ProjectLoadControl();
      check(MachineArtifacts.runner().loadProject(manifest, SkipExtensions, null,
        listingControl).recipeDocument == "first-v1",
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
      for (key => value in coldScene.geometryBySnapshot) {
        final fresh = value;
        final cached = warmScene.geometryBySnapshot.get(key);
        check(cached != null && fresh != cached
          && fresh.vertexCount() == cached.vertexCount() && fresh.triangleCount() == cached.triangleCount(),
          "fresh native geometry ownership with matching mesh counts");
      }
      final artifactBytes = payload(stored(artifacts, "output")[0]);
      final digest = Sha256.digest(artifactBytes);
      final artifactHash = StringBuilder();
      final digits = ["0", "1", "2", "3", "4", "5", "6", "7", "8", "9", "a", "b", "c", "d", "e", "f"];
      for (i in 0...digest.length) {
        final value = digest.get(i);
        artifactHash.append(digits[value >>> 4]);
        artifactHash.append(digits[value & 15]);
      }
      final artifact = SceneArtifact.decode(artifactBytes);
      final portable = PreparedProjectCache(artifactHash.toString(),
        materia.project.scene.PreparedSceneCaches.current()).read(artifact.parts);
      check(portable != null && portable.length == artifact.parts.length, "portable prepared data decodes");
      for (i in 0...artifact.parts.length) {
        final item = Present.of(portable)[i];
        final expected = CadPreviewGeometry.prepare(artifact.parts[i],
          item.geometry.minimum,
          item.geometry.maximum,
          artifact.metresPerUnit);
        check(sameBytes(expected.positions, item.geometry.positions)
          && sameBytes(expected.normals, item.geometry.normals),
          "cached packed streams match fresh conversion byte for byte");
      }
      final preparedPath = files(preparedDirectory, ".mtrp")[0];
      final memory = MemoryPreparedStore();
      final context:materia.project.scene.PreparedSceneCaches.PreparedSceneCacheContext = {
        store: memory,
        buildIdentity: "fixture-build-a"
      };
      final loader = MachineArtifacts.artifactLoader(SkipExtensions, context);
      check(loader.tryLoadCached(artifactBytes) == null && memory.writes == 0,
        "cache-only lookup never computes or publishes missing preparation");
      loader.load(artifactBytes);
      final cachedControl = ProjectLoadControl();
      loader.load(artifactBytes, cachedControl);
      check(memory.writes == 1 && !hasPhase(cachedControl, "Preparing geometry and physics"),
        "injected store reuses preparation");
      final fast = loader.tryLoadCached(artifactBytes);
      check(fast != null && fast.objects.length == coldScene.objects.length && memory.writes == 1,
        "cache-only lookup materializes a valid cached scene without rewriting it");
      context.buildIdentity = "fixture-build-b";
      loader.load(artifactBytes);
      check(memory.writes == 2, "build identity invalidates preparation");
      memory.unavailable = true;
      check(loader.load(artifactBytes).objects.length == coldScene.objects.length,
        "unavailable cache remains optional");
      final workerStore = MemoryPreparedStore();
      final workerLoader = MachineArtifacts.artifactLoader(SkipExtensions, {
        store: workerStore,
        buildIdentity: "worker-fixture"
      });
      final packed = materia.project.scene.PreparedSceneCodec.encode(Present.of(portable));
      final workerControl = ProjectLoadControl();
      final workerScene = workerLoader.load(artifactBytes, workerControl, packed, true);
      check(workerStore.writes == 1 && !hasPhase(workerControl,
        "Preparing geometry and physics") && CanonicalJson.write(workerScene.physical)
        == CanonicalJson.write(coldScene.physical),
        "worker data materializes without preparation and publishes exact portable physics");
      packed.set(packed.length - 1, packed.get(packed.length - 1) ^ 1);
      var workerRejected = false;
      try workerLoader.load(artifactBytes, null, packed, true) catch (_:Exception) workerRejected = true;
      check(workerRejected && workerStore.writes == 1, "invalid worker data fails without cache publication");
      final exported = root + "/Standalone.mtrg";
      std.fs.Files.write(exported, artifactBytes).unwrap();
      check(ProjectSourceLoader.executionRequirement(exported).kind == "prebuilt-artifact",
        "artifact requires no source execution");
      check(app.project.ProjectUiExtension.open(exported) == null,
        "binary artifacts are never parsed as project UI manifests");
      check(MachineArtifacts.sourceLoader().load(exported, SkipExtensions).objects.length == coldScene.objects.length,
        "standalone artifact opens without generator");
      check(std.fs.Files.readText(counter).unwrap() == "x", "artifact opens never execute source");
      final standalone = SceneArtifact.decode(artifactBytes);
      standalone.recipeDocument = null;
      final exportedBytes = SceneArtifact.encode(standalone);
      std.fs.Files.write(exported, exportedBytes).unwrap();
      var hasNul = false;
      for (index in 0...exportedBytes.length) {
        if (exportedBytes.get(index) == 0) hasNul = true;
      }
      // Reading this file as text throws "HashLink String cannot contain NUL"; a document open must read bytes.
      check(hasNul, "the .mtrg fixture is binary");
      final session = app.project.ProjectDocumentSession(false);
      session.open(exported);
      final example = app.project.ProjectDocumentSession(false);
      example.openExample(exported);
      check(example.path == null && example.projectReference == exported
        && example.scene.records().length == coldScene.objects.length,
        "a binary example retains its artifact source in an untitled document");
      example.dispose();
      session.save(root + "/Saved.materia");
      final reopened = app.project.ProjectDocumentSession(false);
      reopened.open(root + "/Saved.materia");
      check(reopened.projectReference == exported && reopened.scene.records().length == coldScene.objects.length,
        "saved document retains artifact reference and reopens without source");
      std.fs.Files.writeText(root + "/Broken.mtrg", "bad").unwrap();
      var rejected = false;
      try reopened.open(root + "/Broken.mtrg") catch (_:Exception) rejected = true;
      check(rejected
        && reopened.projectReference == exported && reopened.scene.records().length == coldScene.objects.length,
        "failed artifact replacement preserves current document");

      final bytes = std.fs.Files.read(preparedPath).unwrap();
      bytes.set(bytes.length - 1, bytes.get(bytes.length - 1) ^ 1);
      std.fs.Files.write(preparedPath, bytes).unwrap();
      final repairControl = ProjectLoadControl();
      final repaired = MachineArtifacts.runner().loadProject(manifest, SkipExtensions, null, repairControl);
      check(hasPhase(repairControl, "Preparing geometry and physics"), "corrupt preparation is rebuilt");
      check(CanonicalJson.write(repaired.physical) == CanonicalJson.write(coldScene.physical),
        "repair preserves physics");
      final repairedControl = ProjectLoadControl();
      MachineArtifacts.runner().loadProject(manifest, SkipExtensions, null, repairedControl);
      check(!hasPhase(repairedControl, "Preparing geometry and physics"), "repaired cache is reusable");
      check(std.fs.Files.readText(counter).unwrap() == "x", "warm open skips execution");
      final preparedBeforeRecipe = files(preparedDirectory, ".mtrp").length;
      final recipeA = '{"recipe":"a"}';
      final recipeB = '{"recipe":"b"}';
      check(MachineArtifacts.runner().loadProject(manifest, SkipExtensions, recipeA).recipeDocument == recipeA + "-v1",
        "first editable input");
      check(files(preparedDirectory,
        ".mtrp").length > preparedBeforeRecipe, "changed artifact selects new preparation");
      check(MachineArtifacts.runner().loadProject(manifest, SkipExtensions, recipeB).recipeDocument == recipeB + "-v1",
        "changed editable input");
      check(std.fs.Files.readText(counter).unwrap() == "xxx", "each new editable input executes once");
      check(MachineArtifacts.runner().loadProject(manifest, SkipExtensions,
        '{ "recipe": "a" }').recipeDocument == recipeA + "-v1",
        "unchanged editable input reopens across canonical JSON formatting");
      check(std.fs.Files.readText(counter).unwrap() == "xxx", "unchanged editable input hits the output cache");
      for (path in stored(artifacts, "output")) std.fs.Files.write(path, framed("corrupt")).unwrap();
      check(MachineArtifacts.runner().loadProject(manifest, SkipExtensions).recipeDocument == "first-v1",
        "corrupt output regenerates");
      check(std.fs.Files.readText(counter).unwrap() == "xxxx", "corrupt output executes again");
      std.fs.Files.writeText(data, "other").unwrap();
      check(MachineArtifacts.runner().loadProject(manifest, SkipExtensions).recipeDocument == "other-v1",
        "same-size declared input edit invalidates output");
      std.fs.Files.writeText(root + "/LoadingPreview.hx", source.replace("-v1", "-v2")).unwrap();
      final editControl = ProjectLoadControl();
      check(MachineArtifacts.runner().loadProject(manifest, SkipExtensions, null,
        editControl).recipeDocument == "other-v2",
        "same-size source edit invalidates code and output");
      check(hasPhase(editControl, "Running the project"), "a source edit runs the rebuilt generator");
      std.fs.Files.writeText(manifest, loadingManifest(false)).unwrap();
      final before = stored(artifacts, "output").length;
      MachineArtifacts.runner().loadProject(manifest, SkipExtensions);
      MachineArtifacts.runner().loadProject(manifest, SkipExtensions);
      check(stored(artifacts, "output").length == before, "uncached generators never cache output");
      check(std.fs.Files.readText(counter).unwrap().byteLength() == 8, "uncached generator executes on each open");
      final control = ProjectLoadControl();
      control.cancel();
      var cancelled = false;
      try MachineArtifacts.runner().loadProject(manifest, SkipExtensions,
        null, control) catch (error:Exception) cancelled = '$error' == ProjectLoadControl.CANCELLED;
      check(cancelled && std.fs.Files.readText(counter).unwrap().byteLength() == 8,
        "cancelled open executes no generator");
      // Variants select entrypoints; each keeps its own cached output, and switching never serves the other's.
      std.fs.Files.writeText(manifest,
        'project "Example" { version = 1 manifest = "haxeon.toml" defaultEntrypoint = "preview" defaultVariant = "main" '
        + 'entrypoint "preview" { module = "LoadingPreview" function = "preview" cache = true } '
        + 'entrypoint "alternate" { module = "LoadingPreview" function = "alternate" cache = true } '
        + 'variant "main" { label = "Main" entrypoint = "preview" summary = "Main." } '
        + 'variant "other" { label = "Other" entrypoint = "alternate" kind = "study" summary = "Other." } }')
        .unwrap();
      final runsBeforeVariants = std.fs.Files.readText(counter).unwrap().byteLength();
      check(MachineArtifacts.runner().loadProject(manifest, SkipExtensions, null, null,
        "main").recipeDocument == "other-v2",
        "default variant output");
      check(MachineArtifacts.runner().loadProject(manifest, SkipExtensions, null, null,
        "other").recipeDocument == "alternate-v2",
        "variant change misses the other variant's output");
      check(MachineArtifacts.runner().loadProject(manifest, SkipExtensions, null, null,
        "main").recipeDocument == "other-v2",
        "variant switch back hits");
      check(MachineArtifacts.runner().loadProject(manifest, SkipExtensions, null, null,
        "other").recipeDocument == "alternate-v2",
        "variant hits");
      check(std.fs.Files.readText(counter).unwrap().byteLength() == runsBeforeVariants + 2,
        "each variant executes once, then reuses its output");
      // Artifacts are store entries like any other: a store over its cap evicts them, and the next open regenerates the same output.
      final runsBeforeEviction = std.fs.Files.readText(counter).unwrap().byteLength();
      final kept = MachineArtifacts.runner().loadProject(manifest, SkipExtensions, null, null, "main").recipeDocument;
      check(stored(artifacts, "output").length > 0 && stored(artifacts, "reads").length > 0,
        "the store holds an output and the files its run read");
      final tiny = DiskStore(artifacts, 1.0);
      tiny.evict();
      check(files(artifacts, ".memo").length == 0, "a store over its cap evicts outputs and their read lists");
      final regenerated = MachineArtifacts.runner().loadProject(manifest, SkipExtensions, null, null,
        "main").recipeDocument;
      check(regenerated == kept, "after eviction the next open regenerates the same output");
      check(std.fs.Files.readText(counter).unwrap().byteLength() == runsBeforeEviction + 1,
        "the evicted output was generated again");
    } catch (error:Exception) {
      if (previousCache != null) {
        std.process.Environment.setVariable("XDG_CACHE_HOME", previousCache);
      } else {
        std.process.Environment.removeVariable("XDG_CACHE_HOME");
      }
      DiskStore.useProcess(null);
      // The failure is what to report; a directory left behind is not worth hiding it.
      _ = std.fs.Files.removeTree(root);
      throw error;
    }
    if (previousCache != null) {
      std.process.Environment.setVariable("XDG_CACHE_HOME", previousCache);
    } else {
      std.process.Environment.removeVariable("XDG_CACHE_HOME");
    }
    DiskStore.useProcess(null);
    remove(root);
    kernelCacheInGeneration(installation);
    nativeIdentityTracksBuild(installation);
    generatorInputs(installation);
    println("Project loading tests passed");
    return 0;
  }
}

private class MemoryPreparedStore implements materia.project.scene.PreparedSceneStore {
  var entries:Map<String, Bytes> = Map();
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
