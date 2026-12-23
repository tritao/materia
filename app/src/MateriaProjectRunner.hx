package app;

import cadkit.cache.DiskStore;
import cadkit.modeling.AssemblyState;
import cadkit.parametric.DocumentCodec;
import materia.assembly.AssemblyDefinition;
import materia.assembly.AssemblyDefinition.AssemblyStateRecord;
import materia.assembly.AssemblyFrames;
import materia.project.LaunchPaths;
import materia.project.SceneArtifact;
import processkit.session.RobotMotionTrack;
import std.Int64;
import std.bytes.Bytes;
import std.crypto.Sha256;
import std.fs.Files;
import std.fs.Path;
import std.json.Json;
import std.json.JsonObject;
import std.json.JsonValue;
#if !wasm
import std.process.Environment;
#end
import std.thread.Mutex;
import std.toml.Toml;
import std.toml.TomlField;
import std.toml.TomlTable;
import std.toml.TomlValue;
import toolpathkit.tool.Tool;

/** A closed triangle mesh whose triangles share vertices, in a part's frame and length unit. */


/** Resolves a Materia project entrypoint and materializes its generated viewport geometry. */
class MateriaProjectRunner {
  static final MAX_OUTPUT_BYTES:Int = 150000000;
  /** Serialises this process's builds of generator projects, which share the cache directory's build trees. */
  static final generatorMutex:Mutex = new Mutex();

  /** Inspect a project without compiling or executing its entrypoint. */
  public static function executionRequirement(projectPath:String, ?variantId:String,
      ?snapshot:ProjectManifestSnapshot):ProjectExecutionRequirement {
    var manifestPath = LaunchPaths.existing(projectPath);
    if (!std.fs.Files.metadata(manifestPath).isOk()
      || (switch std.fs.Files.metadata(manifestPath) {
        case Ok(_m): _m.isDirectory();
        case Err(_): false;
      })) throw 'Materia project file not found: $manifestPath';
    var root = parseManifest(snapshot == null ? std.fs.Files.readText(manifestPath).unwrap() : snapshot.source);
    if (fieldText(root,
      "format") != "materia.project" || fieldInt(root, "version") != 1) throw "Unsupported Materia project format";
    var build = fieldTable(root, "build");
    if (fieldText(build, "system") != "haxeon") throw "Materia project requires the Haxeon build system";
    var entries = fieldTable(root, "entrypoints");
    var entryId = ProjectVariants.entrypoint(root, variantId);
    var entry = entries.table(entryId);
    if (entry == null) throw 'Materia project has no default entrypoint "$entryId"';
    if (fieldText(entry, "kind") != "cad-preview") throw "Unsupported Materia viewport entrypoint kind";
    var reconcilesSavedRecipe = entry.bool("reconcilesSavedRecipe") == true;
    if (reconcilesSavedRecipe && entry.bool("documentInput") != true)
      throw "Project recipe reconciliation requires a document input";
    return {
      kind: "requires-project-code",
      projectPath: manifestPath,
      entrypoint: entryId,
      module: fieldText(entry, "module"),
      reconcilesSavedRecipe: reconcilesSavedRecipe
    };
  }

  public static function load(projectPath:String):Array<SceneObjectData> return loadProject(projectPath).objects;

  public static function loadProject(projectPath:String,
      ?recipeDocument:String,
      ?control:ProjectLoadControl,
      ?variantId:String, ?snapshot:ProjectManifestSnapshot):GeneratedAssemblyScene {
    final manifest = snapshot ?? new ProjectManifestSnapshot(LaunchPaths.existing(projectPath));
    final manifestPath = manifest.path;
    final root = parseManifest(manifest.source);
    var scene = loadGeneratedProject(projectPath, recipeDocument, control, variantId, manifest);
    var selected = ProjectVariants.selected(root, variantId);
    scene.projectVariant = selected == null ? null : selected.id;
    var motion = motionDocument(manifestPath, root);
    scene.robotMotions = projectMotions(motion, scene);
    applyDynamicParts(root, scene);
    if (control != null) control.throwIfCancelled();
    return scene;
  }

  /** The project's motion file, or null when its manifest names none. */
  static function motionDocument(manifestPath:String, ?manifest:TomlTable):Null<JsonObject> {
    var root = manifest ?? parseManifest(std.fs.Files.readText(manifestPath).unwrap());
    var refField = root.field("robotMotions");
    if (refField == null) return null;
    var reference = refField.asString();
    if (reference == null || reference.trim().length == 0) throw 'Project field "robotMotions" must name a file';
    var file = resolveProjectPath(directory(manifestPath), reference);
    if (!std.fs.Files.metadata(file).isOk() || (switch std.fs.Files.metadata(file) {
      case Ok(_m): _m.isDirectory();
      case Err(_): false;
    })) throw 'Project robot motion file not found: $file';
    var document = parseJsonObject(std.fs.Files.readText(file).unwrap());
    if (document.int("version") != 1 || document.array("tracks") == null)
      throw "Unsupported project robot motion file";
    return document;
  }

  /**
   * The manifest's optional `dynamicParts` lists parts that the simulation moves freely instead of
   * bolting to their assembly, such as a workpiece; they need mass and must not be joined to anything.
   */
  static function applyDynamicParts(root:TomlTable, scene:GeneratedAssemblyScene):Void {
    var listedField = root.field("dynamicParts");
    if (listedField == null) return;
    var listed = listedField.asArray();
    if (listed == null) throw 'Project field "dynamicParts" must be a list of part ids';
    for (entry in listed) {
      var id = entry.asString();
      if (id == null) throw 'Project field "dynamicParts" must be a list of part ids';
      var found = false;
      for (record in scene.objects) if (record.id == "project:" + id) {
        record.dynamicBody = true;
        found = true;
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
    var definition = scene.assemblyDefinition;
    if (definition == null) throw "Project robot motions need a kinematic assembly";
    var tracks = document.array("tracks");
    if (tracks == null) return [];
    var raw:Array<Dynamic> = [for (entry in tracks) {
      var track = entry.asObject();
      var keysField = track == null ? null : track.field("keys");
      {
        version:1,
          robotId:"assembly:" + definition.id,
          jointId:track == null ? null : track.string("joint"),
          loop:track == null ? null : track.bool("loop"),
          keys:keysField == null ? null : DocumentCodec.fromJson(keysField)
      };
    }];
    return RobotMotionTrack.decode(raw);
  }

  static function loadGeneratedProject(projectPath:String,
      ?recipeDocument:String,
      ?control:ProjectLoadControl,
      ?variantId:String, ?snapshot:ProjectManifestSnapshot):GeneratedAssemblyScene {
    return previewRecords(generateArtifact(projectPath, recipeDocument, control, variantId, snapshot),
      control,
      ProjectSourceLoader.programReader(projectPath));
  }

  /** Produces geometry bytes; external program paths remain relative to the source project. */
  public static function generateArtifact(projectPath:String,
      ?recipeDocument:String,
      ?control:ProjectLoadControl,
      ?variantId:String, ?snapshot:ProjectManifestSnapshot):Bytes {
    var manifestPath = LaunchPaths.existing(projectPath);
    if (!std.fs.Files.metadata(manifestPath).isOk()
      || (switch std.fs.Files.metadata(manifestPath) {
        case Ok(_m): _m.isDirectory();
        case Err(_): false;
      })) throw 'Materia project file not found: $manifestPath';
    var projectRoot = directory(manifestPath), root:TomlTable;
    if (snapshot != null) snapshot.verify(manifestPath);
    try root = parseManifest(snapshot == null ? std.fs.Files.readText(manifestPath).unwrap() : snapshot.source)
    catch (error:Exception)
      throw "Could not parse Materia project "
      + manifestPath + ": " + '$error';
    if (fieldText(root,
      "format") != "materia.project" || fieldInt(root, "version") != 1) throw "Unsupported Materia project format";
    var build = fieldTable(root, "build");
    if (fieldText(build, "system") != "haxeon") throw "Materia project requires the Haxeon build system";
    var haxeonManifest = resolveProjectPath(projectRoot, fieldText(build, "manifest"));
    if (!std.fs.Files.metadata(haxeonManifest).isOk()
      || (switch std.fs.Files.metadata(haxeonManifest) {
        case Ok(_m): _m.isDirectory();
        case Err(_): false;
      })) throw 'Haxeon project manifest not found: $haxeonManifest';
    var entrypoints = fieldTable(root, "entrypoints"),
      entryId = ProjectVariants.entrypoint(root, variantId),
      entry = entrypoints.table(entryId);
    if (entry == null) throw 'Materia project has no default entrypoint "$entryId"';
    var kind = fieldText(entry, "kind");
    if (kind != "cad-preview") throw 'Unsupported Materia viewport entrypoint kind: $kind';

    var documentInput = entry.bool("documentInput") == true;
    if (recipeDocument != null && !documentInput) throw "Project entrypoint does not accept an editable document";
    #if wasm
    // The guard keeps the following statements reachable for the compiler's no-return analysis.
    if (documentInput
      || !documentInput) throw "Project code is built and run by child processes, which the browser build cannot start";
    return Bytes.alloc(0);
    #else
    var declaration = entry.field("cache");
    var declarationTable = declaration == null ? null : declaration.asTable();
    if (declarationTable != null && declarationTable.has("inputs"))
      throw 'Project cache declaration "inputs" was removed: the files a generator reads are recorded';
    if (control != null) control.phase("Building the project");
    var plan = buildGenerator(haxeonManifest, fieldText(entry, "module"), fieldText(entry, "function"), documentInput,
      control);
    if (control != null) control.throwIfCancelled();
    // An entrypoint that declares `"cache"` keeps its output in the process's store (`MATERIA_CACHE=off` keeps nothing), under
    // what ran (the plan's identity) and the document, whose content joins the key so an unchanged document hits.
    var store = declaration == null ? null : DiskStore.process();
    var key = store == null
      ? null : plan.identity + "\n"
      + (recipeDocument == null ? "" : materia.project.CanonicalJson.digestText(recipeDocument));
    // `MATERIA_CACHE_VERIFY=1` regenerates even a cached output and compares, which is the check that it is deterministic.
    var stored = store == null || key == null ? null : readCachedArtifact(store, key, control);
    if (stored != null && !DiskStore.verifying()) return stored;
    var temporaryRoot =
      Environment.temporaryDirectory().join("materia-project-" + Environment.id() + "-"
      + std.random.Random.fromEntropy().int(1000000000));
    check(Files.createDirectory(temporaryRoot), "Could not create " + temporaryRoot);
    var artifactFile = temporaryRoot.join("preview.mtrg"),
      documentFile = temporaryRoot.join("document.json"),
      readsFile = temporaryRoot.join("reads.json");
    var records:Bytes;
    try {
      println("Materia project: executing its entrypoint");
      if (control != null) control.phase("Running the project");
      var arguments = [artifactFile.toString()];
      if (recipeDocument != null) {
        check(Files.writeText(documentFile, recipeDocument), "Could not write " + documentFile);
        arguments.push(documentFile.toString());
      }
      arguments.push(std.build.InputFiles.FLAG + readsFile.toString());
      // The generator runs in its project's directory, as the project's own code expects (finding the checkout's data from
      // there, say), not in the cache directory it was built in.
      plan.run(arguments, "Could not generate Materia project artifact", control, generatorDirectory(haxeonManifest));
      if (control != null) control.throwIfCancelled();
      var size = switch Files.metadata(artifactFile) {
        case Ok(metadata): metadata.size;
        case Err(_): throw "Project entrypoint did not write a geometry artifact";
      };
      if (size > MAX_OUTPUT_BYTES) throw "Project geometry preview exceeds the 150 MB limit";
      var result = readBytes(artifactFile);
      println('Materia project: received binary geometry artifact (${result.length} bytes)');
      if (control != null) control.phase("Reading the geometry");
      SceneArtifact.decodeView(result);
      records = result;
      if (store != null && key != null) {
        if (stored != null
          && !sameBytes(stored, result)) throw "Cached artifact is stale: regenerating the project gave other bytes";
        var reads = switch Files.read(readsFile) {
          case Ok(bytes): bytes;
          case Err(_): throw "Project generator did not report the files it read";
        };
        store.write(readsKey(key), reads);
        store.write(outputKey(key), result);
      }
    } catch (error:Exception) {
      // The run's own failure is what to report; a directory left behind in TMPDIR is not worth hiding it.
      try removeTemporary(temporaryRoot) catch (_:Exception) {}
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
    var cache = Environment.cacheDirectory();
    if (cache == null)
      throw "The user's cache directory is unknown (HOME is unset); project generators are built there";
    var manifestPath = switch Files.canonical(manifest) {
      case Ok(path): path;
      case Err(error): throw 'Haxeon project manifest $manifest: $error';
    };
    var packageName = switch Files.readText(manifestPath) {
      case Ok(text): manifestPackageName(manifestPath.toString(), text);
      case Err(error): throw 'Could not read $manifestPath: $error';
    };
    var project = cache.join("materia/generators/" + Sha256.digest(std.bytes.Bytes.ofString([
      manifestPath.toString(),
      module,
      functionName,
      '$documentInput'
    ].join("\n"))).toHex());
    var config = TomlTable.of([
      new TomlField("version", TomlValue.Integer(Int64.ofInt(1))),
      new TomlField("entry", TomlValue.String("MateriaGeneratedEntrypoint")),
      new TomlField("sourceRoots", TomlValue.Array([TomlValue.String("src")])),
      new TomlField("target", TomlValue.String("host")),
      new TomlField("outputDir", TomlValue.String("build")),
      new TomlField("package", TomlValue.Table(TomlTable.of([
        new TomlField("name", TomlValue.String("materia-project-generator"))
      ]))),
      new TomlField("dependencies", TomlValue.Table(TomlTable.of([
        new TomlField(packageName, TomlValue.Table(TomlTable.of([
          new TomlField("path", TomlValue.String(manifestPath.toString()))
        ])))
      ])))
    ]);
    generatorMutex.acquire();
    try {
      var legacyManifest = project.join("haxeon.json");
      if (Files.metadata(legacyManifest).isOk()) _ = Files.remove(legacyManifest);
      writeIfChanged(project.join("haxeon.toml"), Toml.stringify(config));
      writeIfChanged(project.join("src/MateriaGeneratedEntrypoint.hx"),
        entrypointSource(module, functionName, documentInput));
      var plan = HaxeonLaunchPlan.build(project, "Could not build the Materia project entrypoint", control);
      generatorMutex.release();
      return plan;
    } catch (error:Exception) {
      generatorMutex.release();
      throw error;
    }
  }

  static function manifestPackageName(path:String, text:String):String {
    var doc = switch Toml.parse(text) {
      case Ok(table): table;
      case Err(error): throw 'Could not parse $path: $error';
    };
    var pkg = doc.table("package");
    var name = pkg != null ? pkg.string("name") : null;
    if (name == null || name.trim().length == 0)
      throw 'Project manifest $path is missing non-empty package.name';
    return name;
  }

  /**
   * The generator's entry: `<output> [document]`, the document's content passed to the function. The run notes the files it
   * reads (`--record-inputs=FILE`) and writes the list when it is done; the document is part of the output's key already.
   */
  static function entrypointSource(module:String, functionName:String, documentInput:Bool):String {
    var call = module + "." + functionName;
    var invocation = documentInput
      ? '(args.length == 2 ? $call(std.fs.Files.readText(args[1]).unwrap()) : $call())' : '$call()';
    return "class MateriaGeneratedEntrypoint {\n"
      + "  static function main():Void {\n"
      + "    var args = std.build.InputFiles.arguments();\n"
      + "    if (args.length != 1" + (documentInput ? " && args.length != 2" : "")
      + ") throw \"Project generator requires an output path\";\n"
      + (documentInput ? "    if (args.length == 2) std.build.InputFiles.ignoreFile(args[1]);\n" : "")
      + "    std.fs.Files.write(args[0], " + invocation + ").unwrap();\n"
      + "    std.build.InputFiles.save();\n"
      + "  }\n"
      + "}\n";
  }

  /** Writes `text` unless the file already holds it, so an unchanged generator project builds nothing. */
  static function writeIfChanged(path:Path, text:String):Void {
    switch Files.readText(path) {
      case Ok(current) if (current == text): return;
      case _:
    }
    var parent = path.parent();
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
      manifest:TomlTable,
      selected:Null<app.ProjectVariants.ProjectVariant>,
      motion:Null<JsonObject>):Void {
    var dynamicParts = manifest.array("dynamicParts");
    var parts:Array<Dynamic> = dynamicParts == null ? [] : [for (item in dynamicParts) item.asString()];
    var tracksField = motion == null ? null : motion.field("tracks");
    var tracks:Array<Dynamic> = tracksField == null || tracksField.match(JsonValue.Null)
      ? [] : cast DocumentCodec.fromJson(tracksField);
    var resolved = SceneArtifact.decodeProject({
      variant: selected == null ? null : selected.id,
      dynamicParts: parts,
      motions: tracks
    });
    var settings = artifact.project;
    if (settings == null) artifact.project = resolved;
    else {
      settings.variant = resolved.variant;
      settings.dynamicParts = resolved.dynamicParts;
      settings.motions = resolved.motions;
    }
  }

  /** Resolves source-only runtime settings into a self-contained downloadable artifact. */
  public static function exportArtifact(projectPath:String, ?variantId:String):Bytes {
    var path = LaunchPaths.existing(projectPath);
    var artifact = SceneArtifact.decodeView(generateArtifact(path, null, null, variantId));
    var manifest = parseManifest(std.fs.Files.readText(path).unwrap());
    var selected = ProjectVariants.selected(manifest, variantId);
    var motion = motionDocument(path);
    mergeProjectSettings(artifact, manifest, selected, motion);
    if (artifact.machining != null && artifact.machining.programFile
      != null) throw "Use exportArtifactBundle for a project with an external machining program";
    return SceneArtifact.encode(artifact);
  }

  /** The artifact remains small; preserve the program's relative path when writing these files. */
  public static function exportArtifactBundle(projectPath:String, ?variantId:String):Map<String, Bytes> {
    var path = LaunchPaths.existing(projectPath);
    var bytes = generateArtifact(path, null, null, variantId);
    var artifact = SceneArtifact.decodeView(bytes);
    var files = new Map<String, Bytes>();
    var job = artifact.machining;
    var programFile = job == null ? null : job.programFile;
    if (job != null && programFile != null) {
      var program = ProjectSourceLoader.programReader(path)(programFile);
      materia.project.SceneArtifactProgram.resolve(job, _ -> program);
      // Reserved top-level artifact name must never overwrite a dependency.
      if (programFile == "preview.mtrg") throw "Program path conflicts with the bundle artifact";
      files.set(programFile, program);
      var manifest = parseManifest(std.fs.Files.readText(path).unwrap());
      var selected = ProjectVariants.selected(manifest, variantId);
      var motion = motionDocument(path);
      mergeProjectSettings(artifact, manifest, selected, motion);
      files.set("preview.mtrg", SceneArtifact.encode(artifact));
    } else files.set("preview.mtrg", exportArtifact(path, variantId));
    return files;
  }

  /** Keys of the entries this runner keeps in the store: the format tag, the kind, then what the entry depends on. */
  static inline var ARTIFACT_KEY = "artifact/2\n";

  static function outputKey(key:String):String return ARTIFACT_KEY + "output\n" + key;

  /** The files the run that made an output read, as `std.build.InputFiles` wrote them. */
  static function readsKey(key:String):String return ARTIFACT_KEY + "reads\n" + key;

  static function sameBytes(a:Bytes, b:Bytes):Bool {
    if (a.length != b.length) return false;
    for (index in 0...a.length) if (a.get(index) != b.get(index)) return false;
    return true;
  }

  /** The kept output for `key` when the files its run read are unchanged, else null (a damaged one is dropped). */
  static function readCachedArtifact(store:DiskStore, key:String, control:Null<ProjectLoadControl>):Null<Bytes> {
    var cached = store.read(outputKey(key));
    if (cached == null) return null;
    if (control != null) control.phase("Reading the cached build");
    try {
      if (cached.length > MAX_OUTPUT_BYTES) throw "Cached artifact is too large";
      SceneArtifact.decodeView(cached);
    } catch (_:Exception) {
      if (control != null) control.throwIfCancelled();
      store.remove(outputKey(key));
      return null;
    }
    // The output is only as good as the files it was made from: a missing list, or any file changed, regenerates it.
    var reads = store.read(readsKey(key));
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
    var prepared = new std.process.Command(command).args(arguments).stdin(Discard).stdout(Pipe).stderr(Pipe).group();
    if (environment != null) for (name => value in environment) prepared.env(name, value);
    if (directory != null) prepared.directory(directory);
    var child = switch prepared.spawn() {
      case Ok(started): started;
      case Err(error): throw '$description (${error.describe()})';
    };
    if (control != null) control.attachChild(child);
    var stdout = new std.bytes.BytesBuffer(), stderr = new std.bytes.BytesBuffer();
    var buffer = Bytes.alloc(16384);
    var exit:Null<std.process.ExitStatus> = null;
    try {
      var outOpen = true, errOpen = true;
      while (outOpen || errOpen) {
        if (control != null) control.throwIfCancelled();
        if (outOpen) outOpen = readSome(child.stdout, buffer, stdout);
        if (errOpen) errOpen = readSome(child.stderr, buffer, stderr);
      }
      while (exit == null) {
        if (control != null) control.throwIfCancelled();
        exit = switch child.wait(0.05) {
          case Ok(status): status;
          case Err(TimedOut): null;
          case Err(error): throw '$description (${error.describe()})';
        };
      }
    } catch (error:Exception) {
      if (control != null) control.detach();
      child.close();
      throw error;
    }
    if (control != null) control.detach();
    child.close();
    if (control != null) control.throwIfCancelled();
    var output = stdout.getBytes().toString();
    var status:std.process.ExitStatus = cast exit;
    if (!status.succeeded()) {
      var details = commandFailureDetails(output, stderr.getBytes().toString());
      var message = description + " (" + status.describe() + ")";
      throw details.length == 0 ? message : message + ":\n" + details;
    }
    return output;
    #end
  }

  /** Preserve the child error's heading and stack before adding bounded progress output. */
  static function commandFailureDetails(stdout:String, stderr:String):String {
    var error = stderr.trim(), progress = stdout.trim();
    if (error.length == 0) return progress.length <= 6000 ? progress : progress.substr(progress.length - 6000);
    if (error.length > 4200) error = error.substr(0, 3000) + "\n...\n" + error.substr(error.length - 1195);
    var available = 6000 - error.length - 1;
    if (progress.length > available) progress = progress.substr(progress.length - available);
    return progress.length == 0 ? error : error + "\n" + progress;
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
      ?programReader:String->Bytes):GeneratedAssemblyScene return new ProjectArtifactLoader(PreparedSceneCaches.current(),
    programReader).load(snapshot,
    control);

  /** Re-evaluate generated occurrence placements for a project-owned configuration. */
  public static function evaluateAssemblyState(generated:GeneratedAssemblyScene,
      stateRecord:AssemblyStateRecord):GeneratedAssemblyScene {
    var definition = generated.assemblyDefinition;
    if (definition == null) throw "Generated project has no kinematic assembly definition";
    var state = generated.assemblyModel != null
      && generated.assemblyModel.definition == definition ? AssemblyState.fromModel(generated.assemblyModel,
      stateRecord) : new AssemblyState(definition,
      stateRecord);
    var objects:Array<SceneObjectData> = [];
    var byId:Map<String, SceneObjectData> = new Map();
    for (source in generated.objects) {
      var copy:SceneObjectData = {
        id: source.id,
        label: source.label,
        type: source.type,
        x: source.x,
        y: source.y,
        z: source.z,
        width: source.width,
        height: source.height,
        depth: source.depth,
        collisionEnabled: source.collisionEnabled,
        dynamicBody: source.dynamicBody,
        mass: source.mass,
        red: source.red,
        green: source.green,
        blue: source.blue,
        appearance: source.appearance,
        materialId: source.materialId,
        visible: source.visible,
        rotation: source.rotation == null ? null : source.rotation.copy(),
        cadGraph: source.cadGraph,
        meshSnapshot: source.meshSnapshot,
        sketchDraft: source.sketchDraft
      };
      objects.push(copy);
      byId.set(copy.id, copy);
    }
    for (occurrence in definition.occurrences) {
      var item = byId.get("project:" + occurrence.id);
      var center = generated.localCentersByDefinition.get(occurrence.definition);
      if (item == null || center == null
        || center.length != 3) throw 'Generated project is missing preview placement data for "${occurrence.id}"';
      var pose = state.worldPose(occurrence.id);
      var worldCenter = AssemblyFrames.transformPoint(pose, center[0], center[1], center[2]);
      item.x = worldCenter.x * generated.metresPerUnit;
      item.y = worldCenter.y * generated.metresPerUnit;
      item.z = worldCenter.z * generated.metresPerUnit;
      item.rotation = [pose.qx, pose.qy, pose.qz, pose.qw];
    }
    return {
      objects: objects,
      partNumbers: generated.partNumbers,
      sourceMap: generated.sourceMap,
      navigation: generated.navigation,
      presentation: generated.presentation,
      presentationGeometryFingerprint: generated.presentationGeometryFingerprint,
      projectVariant: generated.projectVariant,
      geometryBySnapshot: generated.geometryBySnapshot,
      assemblyDefinition: state.definition,
      assemblyState: state.record(),
      assemblyModel: state.model,
      localCentersByDefinition: generated.localCentersByDefinition,
      faceDescriptorsByDefinition: generated.faceDescriptorsByDefinition,
      metresPerUnit: generated.metresPerUnit,
      physical: generated.physical,
      recipeDocument: generated.recipeDocument,
      recipeDiagnostics: generated.recipeDiagnostics,
      robotMotions: generated.robotMotions,
      cncJob: generated.cncJob,
      mobileBase: generated.mobileBase,
      missions: generated.missions,
      robotTools: generated.robotTools,
      robotSensors: generated.robotSensors,
      machineMotion: generated.machineMotion,
      controllers: generated.controllers,
      signals: generated.signals,
      sheets: generated.sheets,
      printJob: generated.printJob
    };
  }

  /** The checkout the editor runs from (`RepositoryRoot`), which holds the pinned Haxeon that builds projects. */
  public static function installationRoot():Path {
    var found = machinekit.catalog.RepositoryRoot.find();
    if (found == null)
      throw "Materia's checkout was not found above the program or the working directory; set MATERIA_ROOT";
    var root = switch Files.canonical(found) {
      case Ok(path): path;
      case Err(error): throw 'Materia checkout $found: $error';
    };
    return root;
  }

  /** The haxeon command of the checkout's SDK (`haxeon/out/sdk`, which the native build makes), which builds projects. */
  public static function haxeonCommand():Path {
    var command = installationRoot().join("haxeon/out/sdk/bin/haxeon"
      + ((#if wasm false #else std.process.Environment.operatingSystem() == std.process.OperatingSystem.Windows #end)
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
      relative:String):String return std.fs.Path.of(relative).isAbsolute()
    ? relative : std.fs.Path.of(root).join(relative).toString();

  /** The directory of the project whose manifest is `manifest`, which its generator runs in. */
  static function generatorDirectory(manifest:String):Path {
    var directory = switch Files.canonical(manifest) {
      case Ok(path): path.parent();
      case Err(error): throw 'Haxeon project manifest $manifest: $error';
    };
    if (directory == null) throw 'Haxeon project manifest $manifest has no directory';
    return directory;
  }

  static function directory(path:String):String {
    var separator = path.lastIndexOf("/");
    if (separator < 0) return "";
    return separator == 0 ? "/" : path.substr(0, separator);
  }

  static function parseManifest(text:String):TomlTable {
    return switch Toml.parse(text) {
      case Ok(table): table;
      case Err(error): throw '$error';
    };
  }

  static function parseJsonObject(text:String):JsonObject {
    var parsed = Json.parse(text).unwrap().asObject();
    if (parsed == null) throw "Expected a JSON object";
    return parsed;
  }

  static function field(value:TomlTable, name:String):TomlValue {
    var result = value.field(name);
    if (result == null) throw 'Project entry is missing "$name"';
    return result;
  }

  static function fieldTable(value:TomlTable, name:String):TomlTable {
    var result = field(value, name).asTable();
    if (result == null) throw 'Project entry "$name" must be a table';
    return result;
  }

  static function fieldText(value:TomlTable, name:String):String {
    var text = field(value, name).asString();
    if (text == null || text.trim().length == 0) throw 'Project field "$name" must be non-empty text';
    return text;
  }

  static function fieldInt(value:TomlTable, name:String):Int {
    var result = value.int(name);
    if (result == null) throw 'Project field "$name" must be an integer';
    return result;
  }

}

typedef ProjectExecutionRequirement = {
  var kind:String;
  var projectPath:String;
  var entrypoint:String;
  var module:String;
  var reconcilesSavedRecipe:Bool;
}
