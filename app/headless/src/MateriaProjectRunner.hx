package app.headless;

import app.persistence.ProjectManifestSnapshot;
import materia.assembly.AssemblyDefinition.AssemblyStateRecord;
import materia.assembly.AssemblyFrames;
import materia.cad.cache.DiskStore;
import materia.cad.modeling.AssemblyState;
import materia.project.CanonicalJson;
import materia.project.FileAccess;
import materia.project.JsonText;
import materia.project.LaunchPaths;
import materia.project.RobotMotionTrack;
import materia.project.SceneArtifact;
import materia.project.SceneArtifactExtension.SceneArtifactExtensionValidator;
import materia.project.SceneArtifactExtension.SceneArtifactExtensions;
import materia.project.scene.PreparedSceneCaches;
import materia.project.scene.ProjectLoadControl;
import materia.project.scene.ProjectVariants;
import materia.project.scene.RepositoryFiles;
import materia.project.scene.SceneObjectData;
import std.Int64;
import std.bytes.Bytes;
import std.crypto.Sha256;
import std.fs.Files;
import std.fs.Path;
import std.json.JsonObject;
import std.json.JsonValue;
#if !wasm
import std.process.Environment;
#end
import materia.project.authoring.ProjectModel.ProjectGenerator;
import std.thread.Mutex;
import std.toml.Toml;
import std.toml.TomlField;
import std.toml.TomlTable;
import std.toml.TomlValue;

/* A closed triangle mesh whose triangles share vertices, in a part's frame and length unit. */

/** Resolves a Materia project entrypoint and materializes its generated viewport geometry. */
class MateriaProjectRunner {
  static final MAX_OUTPUT_BYTES:Int = 150000000;
  /** Serialises this process's builds of generator projects, which share the cache directory's build trees. */
  @:processWide("guards the generator build trees, which the whole process shares")
  static final generatorMutex:Mutex = Mutex();

  /** Inspect a project without compiling or executing its entrypoint. */
  public static function executionRequirement(projectPath:String, ?variantId:String,
      ?snapshot:ProjectManifestSnapshot):ProjectExecutionRequirement {
    final manifestPath = LaunchPaths.existing(projectPath);
    if (!Files.metadata(manifestPath).isOk()
      || (switch Files.metadata(manifestPath) {
        case Ok(_m): _m.isDirectory();
        case Err(_): false;
      })) {
      throw 'Materia project file not found: $manifestPath';
    }
    final root = (snapshot ?? ProjectManifestSnapshot(manifestPath)).generator;
    final entry = ProjectVariants.resolve(root, variantId);
    return {
      kind: "requires-project-code",
      projectPath: manifestPath,
      entrypoint: entry.id,
      module: entry.module,
      reconcilesSavedRecipe: entry.reconcilesSavedRecipe
    };
  }

  public static function load(projectPath:String,
      ?validators:Array<SceneArtifactExtensionValidator>):Array<SceneObjectData>
    return loadProject(projectPath, null, null, null, null, validators).objects;

  public static function loadProject(projectPath:String,
      ?recipeDocument:String,
      ?control:ProjectLoadControl,
      ?variantId:String, ?snapshot:ProjectManifestSnapshot,
      ?validators:Array<SceneArtifactExtensionValidator>):GeneratedAssemblyScene {
    final manifest = snapshot ?? ProjectManifestSnapshot(LaunchPaths.existing(projectPath));
    final manifestPath = manifest.path;
    final root = manifest.generator;
    final scene = loadGeneratedProject(projectPath, recipeDocument, control, variantId, manifest,
      validators);
    final selected = ProjectVariants.selected(root, variantId);
    scene.projectVariant = selected?.id;
    final motion = motionDocument(manifestPath, root);
    scene.robotMotions = projectMotions(motion, scene);
    applyDynamicParts(root, scene);
    control?.throwIfCancelled();
    return scene;
  }

  /** The project's motion file, or null when its manifest names none. */
  static function motionDocument(manifestPath:String, manifest:ProjectGenerator):Null<JsonObject> {
    final reference = manifest.robotMotions;
    if (reference == null) return null;
    final file = resolveProjectPath(directory(manifestPath), reference);
    if (!Files.metadata(file).isOk() || (switch Files.metadata(file) {
      case Ok(_m): _m.isDirectory();
      case Err(_): false;
    })) {
      throw 'Project robot motion file not found: $file';
    }
    final document = parseJsonObject(FileAccess.readText(file));
    if (document.int("version") != 1 || document.array("tracks") == null)
      throw "Unsupported project robot motion file";
    return document;
  }

  /**
   * The manifest's optional `dynamicParts` lists parts that the simulation moves freely instead of
   * bolting to their assembly, such as a workpiece; they need mass and must not be joined to anything.
   */
  static function applyDynamicParts(root:ProjectGenerator, scene:GeneratedAssemblyScene):Void {
    for (id in root.dynamicParts) {
      var found = false;
      for (record in scene.objects) {
        if (record.id == "project:" + id) {
          record.dynamicBody = true;
          found = true;
        }
      }
      if (!found) throw 'Project dynamic part "$id" is not a part of the generated scene';
    }
  }

  /**
   * Joint motion the project ships with. The manifest's optional `robotMotions` names a JSON file
   * `{"version": 1, "tracks": [{"joint": "<assembly joint id>", "loop": true, "keys": [...]}]}`
   * beside it. Positions are joint coordinates relative to the generated initial pose, like every
   * motion track, and the tracks drive the project's own assembly in a simulation. Work with a
   * tool (picking, placing) is a mission of skills, not timed commands beside the tracks.
   */
  static function projectMotions(document:Null<JsonObject>, scene:GeneratedAssemblyScene):Array<RobotMotionTrack> {
    if (document == null) return [];
    if (document.has("grips"))
      throw "Project motion grips are no longer supported: pick and place with the scene's mission";
    final definition = scene.assemblyDefinition;
    if (definition == null) throw "Project robot motions need a kinematic assembly";
    final tracks = document.array("tracks");
    if (tracks == null) return [];
    final raw = [for (entry in tracks) {
      final track = entry.asObject();
      final keysField = track?.field("keys");
      {
        version: 1,
        robotId: "assembly:" + definition.id,
        jointId: track?.string("joint"),
        loop: track?.bool("loop"),
        keys: keysField == null ? null : CanonicalJson.fromJson(keysField)
      };
    }];
    return RobotMotionTrack.decode(raw);
  }

  static function loadGeneratedProject(projectPath:String,
      ?recipeDocument:String,
      ?control:ProjectLoadControl,
      ?variantId:String, ?snapshot:ProjectManifestSnapshot,
      ?validators:Array<SceneArtifactExtensionValidator>):GeneratedAssemblyScene {
    return previewRecords(generateArtifact(projectPath, recipeDocument, control, variantId, snapshot, validators),
      control,
      ProjectSourceLoader.programReader(projectPath), validators);
  }

  /**
   * Produces geometry bytes; external program paths remain relative to the source project. `validators` check the
   * artifact's extension records, as `ProjectArtifactLoader` describes.
   */
  public static function generateArtifact(projectPath:String,
      ?recipeDocument:String,
      ?control:ProjectLoadControl,
      ?variantId:String, ?snapshot:ProjectManifestSnapshot,
      ?validators:Array<SceneArtifactExtensionValidator>):Bytes {
    final manifestPath = LaunchPaths.existing(projectPath);
    if (!Files.metadata(manifestPath).isOk()
      || (switch Files.metadata(manifestPath) {
        case Ok(_m): _m.isDirectory();
        case Err(_): false;
      })) {
      throw 'Materia project file not found: $manifestPath';
    }
    final projectRoot = directory(manifestPath);
    var root:ProjectGenerator;
    snapshot?.verify(manifestPath);
    try root = (snapshot ?? ProjectManifestSnapshot(manifestPath)).generator
    catch (error:Exception)
      throw "Could not parse Materia project "
      + manifestPath + ": " + '$error';
    final haxeonManifest = resolveProjectPath(projectRoot, root.manifest);
    if (!Files.metadata(haxeonManifest).isOk()
      || (switch Files.metadata(haxeonManifest) {
        case Ok(_m): _m.isDirectory();
        case Err(_): false;
      })) {
      throw 'Haxeon project manifest not found: $haxeonManifest';
    }
    final entry = ProjectVariants.resolve(root, variantId);
    final documentInput = entry.documentInput;
    if (recipeDocument != null && !documentInput) throw "Project entrypoint does not accept an editable document";
    #if wasm
    // The guard keeps the following statements reachable for the compiler's no-return analysis.
    if (documentInput
      || !documentInput) {
      throw "Project code is built and run by child processes, which the browser build cannot start";
    }
    return Bytes.alloc(0);
    #else
    control?.phase("Building the project");
    final plan = buildGenerator(haxeonManifest, entry.module, entry.method, documentInput,
      control);
    control?.throwIfCancelled();
    // An entrypoint that declares `cache = true` keeps its output in the process's store (`MATERIA_CACHE=off` keeps nothing), under
    // what ran (the plan's identity) and the document, whose content joins the key so an unchanged document hits.
    final store = entry.cache ? DiskStore.process() : null;
    final key = if (store == null) null else plan.identity + "\n"
      + (if (recipeDocument == null) "" else CanonicalJson.digestText(recipeDocument));
    // `MATERIA_CACHE_VERIFY=1` regenerates even a cached output and compares, which is the check that it is deterministic.
    final stored = store == null || key == null ? null : readCachedArtifact(store, key, control, validators);
    if (stored != null && !DiskStore.verifying()) return stored;
    final temporaryRoot =
      Environment.temporaryDirectory().join("materia-project-" + Environment.id() + "-"
      + std.random.Random.fromEntropy().int(1000000000));
    check(Files.createDirectory(temporaryRoot), "Could not create " + temporaryRoot);
    final artifactFile = temporaryRoot.join("preview.mtrg");
    final documentFile = temporaryRoot.join("document.json");
    final readsFile = temporaryRoot.join("reads.json");
    var records:Bytes;
    try {
      println("Materia project: executing its entrypoint");
      control?.phase("Running the project");
      final arguments = [artifactFile.toString()];
      if (recipeDocument != null) {
        check(Files.writeText(documentFile, recipeDocument), "Could not write " + documentFile);
        arguments.push(documentFile.toString());
      }
      arguments.push(std.build.InputFiles.FLAG + readsFile.toString());
      // The generator runs in its project's directory, as the project's own code expects (finding the checkout's data from
      // there, say), not in the cache directory it was built in.
      plan.run(arguments, "Could not generate Materia project artifact", control, generatorDirectory(haxeonManifest));
      control?.throwIfCancelled();
      final size = switch Files.metadata(artifactFile) {
        case Ok(metadata): metadata.size;
        case Err(_): throw "Project entrypoint did not write a geometry artifact";
      };
      if (size > MAX_OUTPUT_BYTES) throw "Project geometry preview exceeds the 150 MB limit";
      final result = readBytes(artifactFile);
      println('Materia project: received binary geometry artifact (${result.length} bytes)');
      control?.phase("Reading the geometry");
      SceneArtifactExtensions.validateWith(SceneArtifact.decodeView(result), validators);
      records = result;
      if (store != null && key != null) {
        if (stored != null
          && !sameBytes(stored, result)) {
          throw "Cached artifact is stale: regenerating the project gave other bytes";
        }
        final reads = switch Files.read(readsFile) {
          case Ok(bytes): bytes;
          case Err(_): throw "Project generator did not report the files it read";
        };
        store.write(readsKey(key), reads);
        store.write(outputKey(key), result);
      }
    } catch (error:Exception) {
      try removeTemporary(temporaryRoot) catch (_:Exception) {
        // The run's own failure is what to report; a directory left behind in TMPDIR is not worth hiding it.
      }
      throw error;
    }
    removeTemporary(temporaryRoot);
    return records;
    #end
  }

  #if !wasm
  /**
   * Builds the entrypoint as a program of its own: a project in the user's cache directory whose entry calls
   * `module.functionName` and writes what it returns, with the project's package as a path dependency (its manifest file, so
   * a directory with several manifests works). Haxeon builds it, its native libraries included, and says how to run it.
   */
  static function buildGenerator(manifest:String, module:String, functionName:String, documentInput:Bool,
      ?control:ProjectLoadControl):HaxeonLaunchPlan {
    final cache = Environment.cacheDirectory();
    if (cache == null)
      throw "The user's cache directory is unknown (HOME is unset); project generators are built there";
    final manifestPath = switch Files.canonical(manifest) {
      case Ok(path): path;
      case Err(error): throw 'Haxeon project manifest $manifest: $error';
    };
    final packageName = switch Files.readText(manifestPath) {
      case Ok(text): manifestPackageName(manifestPath.toString(), text);
      case Err(error): throw 'Could not read $manifestPath: $error';
    };
    final project = cache.join("materia/generators/" + Sha256.digest(Bytes.ofString([
      manifestPath.toString(),
      module,
      functionName,
      '$documentInput'
    ].join("\n"))).toHex());
    final config = TomlTable.of([
      TomlField("version", TomlValue.Integer(Int64.ofInt(1))),
      TomlField("entry", TomlValue.String("MateriaGeneratedEntrypoint")),
      TomlField("sourceRoots", TomlValue.Array([TomlValue.String("src")])),
      TomlField("target", TomlValue.String("host")),
      TomlField("outputDir", TomlValue.String("build")),
      TomlField("package", TomlValue.Table(TomlTable.of([
        TomlField("name", TomlValue.String("materia-project-generator"))
      ]))),
      TomlField("dependencies", TomlValue.Table(TomlTable.of([
        TomlField(packageName, TomlValue.Table(TomlTable.of([
          TomlField("path", TomlValue.String(manifestPath.toString()))
        ])))
      ])))
    ]);
    generatorMutex.acquire();
    defer generatorMutex.release();
    final legacyManifest = project.join("haxeon.json");
    if (Files.metadata(legacyManifest).isOk()) _ = Files.remove(legacyManifest);
    writeIfChanged(project.join("haxeon.toml"), Toml.stringify(config));
    writeIfChanged(project.join("src/MateriaGeneratedEntrypoint.hx"),
      entrypointSource(module, functionName, documentInput));
    return HaxeonLaunchPlan.build(project, "Could not build the Materia project entrypoint", control);
  }

  static function manifestPackageName(path:String, text:String):String {
    final doc = switch Toml.parse(text) {
      case Ok(table): table;
      case Err(error): throw 'Could not parse $path: $error';
    };
    final pkg = doc.table("package");
    final name = pkg?.string("name");
    if (name == null || name.trim() == "")
      throw 'Project manifest $path is missing non-empty package.name';
    return name;
  }

  /**
   * The generator's entry: `<output> [document]`, the document's content passed to the function. The run notes the files it
   * reads (`--record-inputs=FILE`) and writes the list when it is done; the document is part of the output's key already.
   */
  static function entrypointSource(module:String, functionName:String, documentInput:Bool):String {
    final call = module + "." + functionName;
    final invocation = documentInput
      ? '(args.length == 2 ? $call(readDocument(args[1])) : $call())' : '$call()';
    return "class MateriaGeneratedEntrypoint {\n"
      + "  static function main():Void {\n"
      + "    var args = std.build.InputFiles.arguments();\n"
      + "    if (args.length != 1" + (documentInput ? " && args.length != 2" : "")
      + ") throw \"Project generator requires an output path\";\n"
      + (documentInput ? "    if (args.length == 2) std.build.InputFiles.ignoreFile(args[1]);\n" : "")
      + "    switch std.fs.Files.write(args[0], " + invocation + ") {\n"
      + "      case Ok(_):\n"
      + "      case Err(error): throw \"Could not write \" + args[0] + \": \" + error.describe();\n"
      + "    }\n"
      + "    std.build.InputFiles.save();\n"
      + "  }\n"
      + (documentInput
      ? "  static function readDocument(path:String):String return switch std.fs.Files.readText(path) {\n"
      + "    case Ok(text): text;\n"
      + "    case Err(error): throw \"Could not read \" + path + \": \" + error.describe();\n"
      + "  };\n" : "")
      + "}\n";
  }

  /** Writes `text` unless the file already holds it, so an unchanged generator project builds nothing. */
  static function writeIfChanged(path:Path, text:String):Void {
    switch Files.readText(path) {
      case Ok(current) if (current == text): return;
      case _:
    }
    final parent = path.parent();
    if (parent != null) check(Files.createDirectory(parent), "Could not create " + parent);
    check(Files.writeAtomic(path, Bytes.ofString(text)), "Could not write " + path);
  }

  #end

  /** Throws `failure` and the reason when `result` failed. */
  static function check<T>(result:std.Result<T, std.fs.FileError>, failure:String):Void
    switch result {
      case Ok(_):
      case Err(error): throw '$failure: $error';
    }

  static function readBytes(path:Path):Bytes
    return switch Files.read(path) {
      case Ok(bytes): bytes;
      case Err(error): throw 'Could not read $path: $error';
    };

  /** Manifest runtime choices override those fields only; producer provenance
   * and scene navigation survive both portable export routes. */
  static function mergeProjectSettings(artifact:materia.project.SceneArtifact.SceneArtifactData,
      manifest:ProjectGenerator,
      selected:Null<materia.project.scene.ProjectVariants.ProjectVariant>,
      motion:Null<JsonObject>):materia.project.SceneArtifact.SceneArtifactData {
    final parts = [for (id in manifest.dynamicParts) id];
    final tracksField = motion?.field("tracks");
    final tracks = tracksField == null || tracksField.match(JsonValue.Null) ? JsonValue.List([]) : tracksField;
    final resolved = SceneArtifact.decodeProject({
      variant: selected?.id,
      dynamicParts: parts,
      motions: tracks
    });
    final settings = artifact.project;
    final project:materia.project.SceneArtifact.SceneArtifactProject = settings == null ? resolved : {
      sources: settings.sources,
      histories: settings.histories,
      navigation: settings.navigation,
      variant: resolved.variant,
      dynamicParts: resolved.dynamicParts,
      motions: resolved.motions
    };
    return {
      extensions: artifact.extensions,
      lengthUnit: artifact.lengthUnit,
      metresPerUnit: artifact.metresPerUnit,
      parts: artifact.parts,
      assemblyDefinition: artifact.assemblyDefinition,
      assemblyState: artifact.assemblyState,
      presentation: artifact.presentation,
      recipeDocument: artifact.recipeDocument,
      recipeDiagnostics: artifact.recipeDiagnostics,
      machining: artifact.machining,
      mobileBase: artifact.mobileBase,
      missions: artifact.missions,
      robotTools: artifact.robotTools,
      robotSensors: artifact.robotSensors,
      machineMotion: artifact.machineMotion,
      controllers: artifact.controllers,
      signals: artifact.signals,
      project: project,
      printing: artifact.printing
    };
  }

  /** Resolves source-only runtime settings into a self-contained downloadable artifact. */
  public static function exportArtifact(projectPath:String, ?variantId:String,
      ?validators:Array<SceneArtifactExtensionValidator>):Bytes {
    final path = LaunchPaths.existing(projectPath);
    var artifact = SceneArtifact.decodeView(generateArtifact(path, null, null, variantId, null, validators));
    final manifest = ProjectVariants.parse(FileAccess.readText(path));
    final selected = ProjectVariants.selected(manifest, variantId);
    final motion = motionDocument(path, manifest);
    artifact = mergeProjectSettings(artifact, manifest, selected, motion);
    if (artifact.machining != null && artifact.machining.programFile
      != null) {
      throw "Use exportArtifactBundle for a project with an external machining program";
    }
    return SceneArtifact.encode(artifact);
  }

  /** The artifact remains small; preserve the program's relative path when writing these files. */
  public static function exportArtifactBundle(projectPath:String, ?variantId:String,
      ?validators:Array<SceneArtifactExtensionValidator>):Map<String, Bytes> {
    final path = LaunchPaths.existing(projectPath);
    final bytes = generateArtifact(path, null, null, variantId, null, validators);
    var artifact = SceneArtifact.decodeView(bytes);
    final files = Map<String, Bytes>();
    final job = artifact.machining;
    final programFile = job?.programFile;
    if (job != null && programFile != null) {
      final program = ProjectSourceLoader.programReader(path)(programFile);
      materia.project.SceneArtifactProgram.resolve(job, _ -> program);
      // Reserved top-level artifact name must never overwrite a dependency.
      if (programFile == "preview.mtrg") throw "Program path conflicts with the bundle artifact";
      files.set(programFile, program);
      final manifest = ProjectVariants.parse(FileAccess.readText(path));
      final selected = ProjectVariants.selected(manifest, variantId);
      final motion = motionDocument(path, manifest);
      artifact = mergeProjectSettings(artifact, manifest, selected, motion);
      files.set("preview.mtrg", SceneArtifact.encode(artifact));
    } else {
      files.set("preview.mtrg", exportArtifact(path, variantId, validators));
    }
    return files;
  }

  /** Keys of the entries this runner keeps in the store: the format tag, the kind, then what the entry depends on. */
  static inline final ARTIFACT_KEY = "artifact/2\n";

  static function outputKey(key:String):String return ARTIFACT_KEY + "output\n" + key;

  /** The files the run that made an output read, as `std.build.InputFiles` wrote them. */
  static function readsKey(key:String):String return ARTIFACT_KEY + "reads\n" + key;

  static function sameBytes(a:Bytes, b:Bytes):Bool {
    if (a.length != b.length) return false;
    for (index in 0...a.length) {
      if (a.get(index) != b.get(index)) return false;
    }
    return true;
  }

  /** The kept output for `key` when the files its run read are unchanged, else null (a damaged one is dropped). */
  static function readCachedArtifact(store:DiskStore, key:String, control:Null<ProjectLoadControl>,
      validators:Null<Array<SceneArtifactExtensionValidator>>):Null<Bytes> {
    final cached = store.read(outputKey(key));
    if (cached == null) return null;
    control?.phase("Reading the cached build");
    try {
      if (cached.length > MAX_OUTPUT_BYTES) throw "Cached artifact is too large";
      SceneArtifactExtensions.validateWith(SceneArtifact.decodeView(cached), validators);
    } catch (_:Exception) {
      control?.throwIfCancelled();
      store.remove(outputKey(key));
      return null;
    }
    // The output is only as good as the files it was made from: a missing list, or any file changed, regenerates it.
    final reads = store.read(readsKey(key));
    if (reads == null || !std.build.InputFiles.unchanged(reads.toString())) {
      println("Materia project: its generator's input files changed; regenerating");
      return null;
    }
    println("Materia project: reused its generated artifact");
    return cached;
  }

  #if !wasm
  /** Deletes a run's private directory and whatever the generator left in it. */
  static function removeTemporary(temporaryRoot:Path):Void check(Files.removeTree(temporaryRoot),
    "Could not remove " + temporaryRoot);
  #end

  /**
   * Runs `command` with `arguments` in a process group of its own and returns its output; a failure throws `description`
   * with how it ended and the end of its error output. `environment` sets variables over this process's, `directory` is
   * where it runs. `control` can cancel it: a cancel terminates the group, so whatever it started stops too.
   */
  public static function runCommand(command:String,
      arguments:Array<String>,
      description:String,
      ?control:ProjectLoadControl,
      ?environment:Map<String, String>,
      ?directory:Path):String {
    #if wasm
    // Projects are compiled by child processes, which the browser cannot start. The guard keeps callers'
    // following statements reachable for the compiler's no-return analysis.
    if (command.length >= 0) throw description + ": external commands are not available in the browser build";
    return "";
    #else
    final prepared = std.process.Command(command).args(arguments).stdin(Discard).stdout(Pipe).stderr(Pipe).group();
    if (environment != null) {
      for (name => value in environment) prepared.env(name, value);
    }
    if (directory != null) prepared.directory(directory);
    var child = switch prepared.spawn() {
      case Ok(started): started;
      case Err(error): throw '$description (${error.describe()})';
    };
    control?.attachChild(child);
    final stdout = std.bytes.BytesBuffer();
    final stderr = std.bytes.BytesBuffer();
    final buffer = Bytes.alloc(16384);
    var exit:Null<std.process.ExitStatus> = null;
    {
      defer {
        control?.detach();
        child.close();
      }
      var outOpen = true;
      var errOpen = true;
      while (outOpen || errOpen) {
        control?.throwIfCancelled();
        if (outOpen) outOpen = readSome(child.stdout, buffer, stdout);
        if (errOpen) errOpen = readSome(child.stderr, buffer, stderr);
      }
      while (exit == null) {
        control?.throwIfCancelled();
        exit = switch child.wait(0.05) {
          case Ok(status): status;
          case Err(TimedOut): null;
          case Err(error): throw '$description (${error.describe()})';
        };
      }
    }
    control?.throwIfCancelled();
    final output = stdout.getBytes().toString();
    final status = exit ?? throw '$description did not report an exit status';
    if (!status.succeeded()) {
      final details = commandFailureDetails(output, stderr.getBytes().toString());
      final message = description + " (" + status.describe() + ")";
      throw details == "" ? message : message + ":\n" + details;
    }
    return output;
    #end
  }

  static function firstChars(text:String, count:Int):String {
    var end = text.startIndex();
    final stop = text.endIndex();
    var remaining = count;
    while (remaining > 0 && end.isBefore(stop)) {
      end = text.indexAfter(end);
      remaining--;
    }
    return text.slice(text.startIndex(), end);
  }

  static function lastChars(text:String, count:Int):String {
    if (count <= 0) return "";
    var start = text.endIndex();
    final begin = text.startIndex();
    var remaining = count;
    while (remaining > 0 && begin.isBefore(start)) {
      start = text.indexBefore(start);
      remaining--;
    }
    return text.slice(start);
  }

  /** Preserve the child error's heading and stack before adding bounded progress output. */
  static function commandFailureDetails(stdout:String, stderr:String):String {
    var error = stderr.trim();
    var progress = stdout.trim();
    if (error == "") return progress.codePointCount() <= 6000 ? progress : lastChars(progress, 6000);
    var errorLen = error.codePointCount();
    if (errorLen > 4200) {
      error = firstChars(error, 3000) + "\n...\n" + lastChars(error, 1195);
      errorLen = 4200;
    }
    var available = 6000 - errorLen - 1;
    if (progress.codePointCount() > available) progress = lastChars(progress, available);
    return progress == "" ? error : error + "\n" + progress;
  }

  #if !wasm
  /** Appends what `stream` has within a millisecond to `into`; false once the child has closed it. */
  static function readSome(stream:Null<std.process.ChildOutput>, buffer:Bytes, into:std.bytes.BytesBuffer):Bool {
    if (stream == null) return false;
    return switch stream.readWithin(0.001, buffer) {
      case Ok(0): false;
      case Ok(count):
        into.addBytes(buffer, 0, count);
        true;
      case Err(TimedOut): true;
      case Err(error): throw 'Could not read a child process stream: ${error.describe()}';
    };
  }
  #end

  static function previewRecords(snapshot:Bytes, ?control:ProjectLoadControl,
      ?programReader:(String) -> Bytes,
      ?validators:Array<SceneArtifactExtensionValidator>):GeneratedAssemblyScene
    return ProjectArtifactLoader(PreparedSceneCaches.current(), programReader, validators).load(snapshot, control);

  /** Re-evaluate generated occurrence placements for a project-owned configuration. */
  public static function evaluateAssemblyState(generated:GeneratedAssemblyScene,
      stateRecord:AssemblyStateRecord):GeneratedAssemblyScene {
    final definition = generated.assemblyDefinition;
    if (definition == null) throw "Generated project has no kinematic assembly definition";
    final state = (generated.assemblyModel != null
      && generated.assemblyModel.definition == definition) ? AssemblyState.fromModel(generated.assemblyModel,
      stateRecord) : AssemblyState(definition,
      stateRecord);
    final objects:Array<SceneObjectData> = [];
    final byId:Map<String, SceneObjectData> = Map();
    for (source in generated.objects) {
      final copy = SceneObjectData {
        id = source.id,
        label = source.label,
        type = source.type,
        x = source.x,
        y = source.y,
        z = source.z,
        width = source.width,
        height = source.height,
        depth = source.depth,
        collisionEnabled = source.collisionEnabled,
        dynamicBody = source.dynamicBody,
        mass = source.mass,
        red = source.red,
        green = source.green,
        blue = source.blue,
        appearance = source.appearance,
        materialId = source.materialId,
        visible = source.visible,
        rotation = source.rotation?.copy(),
        cadGraph = source.cadGraph,
        meshSnapshot = source.meshSnapshot,
        sketchDraft = source.sketchDraft
      };
      objects.push(copy);
      byId.set(copy.id, copy);
    }
    for (occurrence in definition.occurrences) {
      final item = byId.get("project:" + occurrence.id);
      final center = generated.localCentersByDefinition.get(occurrence.definition);
      if (item == null || center == null
        || center.length != 3) {
        throw 'Generated project is missing preview placement data for "${occurrence.id}"';
      }
      final pose = state.worldPose(occurrence.id);
      final worldCenter = AssemblyFrames.transformPoint(pose, center[0], center[1], center[2]);
      item.x = worldCenter.x * generated.metresPerUnit;
      item.y = worldCenter.y * generated.metresPerUnit;
      item.z = worldCenter.z * generated.metresPerUnit;
      item.rotation = [pose.qx, pose.qy, pose.qz, pose.qw];
    }
    return GeneratedAssemblyScene {
      objects,
      partNumbers = generated.partNumbers,
      sourceMap = generated.sourceMap,
      navigation = generated.navigation,
      presentation = generated.presentation,
      presentationGeometryFingerprint = generated.presentationGeometryFingerprint,
      projectVariant = generated.projectVariant,
      geometryBySnapshot = generated.geometryBySnapshot,
      assemblyDefinition = state.definition,
      assemblyState = state.record(),
      assemblyModel = state.model,
      localCentersByDefinition = generated.localCentersByDefinition,
      faceDescriptorsByDefinition = generated.faceDescriptorsByDefinition,
      metresPerUnit = generated.metresPerUnit,
      physical = generated.physical,
      recipeDocument = generated.recipeDocument,
      recipeDiagnostics = generated.recipeDiagnostics,
      robotMotions = generated.robotMotions,
      cncJob = generated.cncJob,
      mobileBase = generated.mobileBase,
      missions = generated.missions,
      robotTools = generated.robotTools,
      robotSensors = generated.robotSensors,
      machineMotion = generated.machineMotion,
      controllers = generated.controllers,
      signals = generated.signals,
      extensions = generated.extensions,
      printJob = generated.printJob
    };
  }

  /** The checkout the editor runs from (`MATERIA_ROOT` or `RepositoryFiles.root()`), which holds the pinned Haxeon that builds projects. */
  public static function installationRoot():Path {
    final configured = #if wasm null #else Environment.variable("MATERIA_ROOT") #end;
    final found = configured != null && configured != "" ? configured : RepositoryFiles.root();
    if (found == null)
      throw "Materia's checkout was not found above the program or the working directory; set MATERIA_ROOT";
    final root = switch Files.canonical(found) {
      case Ok(path): path;
      case Err(error): throw 'Materia checkout $found: $error';
    };
    return root;
  }

  /** The haxeon command of the checkout's SDK (`haxeon/out/sdk`, which the native build makes), which builds projects. */
  public static function haxeonCommand():Path {
    var command = installationRoot().join("haxeon/out/sdk/bin/haxeon"
      + ((#if wasm false #else Environment.operatingSystem() == std.process.OperatingSystem.Windows #end)
      ? ".exe" : ""));
    if (!isFile(command)) throw 'The checkout has no Haxeon SDK ($command); run haxeon/scripts/build-native.sh';
    return command;
  }

  static function isFile(path:Path):Bool {
    return switch Files.metadata(path) {
      case Ok(metadata): metadata.isFile();
      case Err(_): false;
    };
  }

  static function resolveProjectPath(root:String,
      relative:String):String return Path.of(relative).isAbsolute()
    ? relative : Path.of(root).join(relative).toString();

  /** The directory of the project whose manifest is `manifest`, which its generator runs in. */
  static function generatorDirectory(manifest:String):Path {
    final directory = switch Files.canonical(manifest) {
      case Ok(path): path.parent();
      case Err(error): throw 'Haxeon project manifest $manifest: $error';
    };
    if (directory == null) throw 'Haxeon project manifest $manifest has no directory';
    return directory;
  }

  static function directory(path:String):String {
    final pair = path.splitOnceLast("/");
    if (pair == null) return "";
    return pair.before == "" ? "/" : pair.before;
  }

  static function parseJsonObject(text:String):JsonObject {
    final parsed = JsonText.parse(text, "a project file").asObject();
    if (parsed == null) throw "Expected a JSON object";
    return parsed;
  }

}

typedef ProjectExecutionRequirement = {
  var kind:String;
  var projectPath:String;
  var entrypoint:String;
  var module:String;
  var reconcilesSavedRecipe:Bool;
}
