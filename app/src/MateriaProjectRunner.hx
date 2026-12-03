package app;

import toolpathkit.tool.Tool;


import haxe.Json;
import haxe.crypto.Sha256;
import haxe.io.Bytes;
import haxe.io.Path as ProjectPath;
import cadkit.cache.DiskStore;
import materia.project.LaunchPaths;
import materia.project.SceneArtifact;
import materia.assembly.AssemblyFrames;
import materia.assembly.AssemblyDefinition;
import materia.assembly.AssemblyDefinition.AssemblyStateRecord;
import cadkit.modeling.AssemblyState;
import sys.FileSystem;
import sys.io.File;
#if !wasm
import sys.io.Process;
#end
import sys.thread.Mutex;
#if !wasm
import sys.thread.Thread;
#end

/** A closed triangle mesh whose triangles share vertices, in a part's frame and length unit. */


/** Resolves a Materia project entrypoint and materializes its generated viewport geometry. */
class MateriaProjectRunner {
  static final MAX_OUTPUT_BYTES:Int = 150000000;
  static final projectToolMutex:Mutex = new Mutex();

  /** Inspect a project without compiling or executing its entrypoint. */
  public static function executionRequirement(projectPath:String, ?variantId:String):ProjectExecutionRequirement {
    var manifestPath = LaunchPaths.existing(projectPath);
    if (!FileSystem.exists(manifestPath)
      || FileSystem.isDirectory(manifestPath)) throw 'Materia project file not found: $manifestPath';
    var root:Dynamic = Json.parse(File.getContent(manifestPath));
    if (fieldText(root,
      "format") != "materia.project" || fieldInt(root, "version") != 1) throw "Unsupported Materia project format";
    var build = field(root, "build");
    if (fieldText(build, "system") != "haxeon") throw "Materia project requires the Haxeon build system";
    var entries = field(root, "entrypoints");
    var entryId = ProjectVariants.entrypoint(root, variantId);
    var entry = Reflect.field(entries, entryId);
    if (entry == null) throw 'Materia project has no default entrypoint "$entryId"';
    if (fieldText(entry, "kind") != "cad-preview") throw "Unsupported Materia viewport entrypoint kind";
    var reconcilesSavedRecipe = Reflect.field(entry, "reconcilesSavedRecipe") == true;
    if (reconcilesSavedRecipe && Reflect.field(entry,
      "documentInput") != true) throw "Project recipe reconciliation requires a document input";
    return {
      kind: "requires-project-code",
      projectPath: manifestPath,
      entrypoint: entryId,
      module: fieldText(entry, "module"),
      reconcilesSavedRecipe: reconcilesSavedRecipe
    };
  }

  public static function load(projectPath:String):Array<SceneObjectData> return loadProject(projectPath).objects;

  public static function loadProject(
    projectPath:String,
    ?recipeDocument:String,
    ?control:ProjectLoadControl,
    ?variantId:String
  ):GeneratedAssemblyScene {
    var scene = loadGeneratedProject(projectPath, recipeDocument, control, variantId);
    var manifestPath = LaunchPaths.existing(projectPath);
    var selected = ProjectVariants.selected(Json.parse(File.getContent(manifestPath)), variantId);
    scene.projectVariant = selected == null || selected.kind == "job" ? null : selected.id;
    scene.projectJob = selected == null || selected.kind != "job" ? null : selected.id;
    var motion = motionDocument(manifestPath);
    scene.robotMotions = projectMotions(motion, scene);
    applyDynamicParts(manifestPath, scene);
    if (control != null) control.throwIfCancelled();
    return scene;
  }

  /** The project's motion file, or null when its manifest names none. */
  static function motionDocument(manifestPath:String):Dynamic {
    var root:Dynamic = Json.parse(File.getContent(manifestPath));
    var reference:Dynamic = Reflect.field(root, "robotMotions");
    if (reference == null) return null;
    if (!Std.isOfType(reference,
      String) || StringTools.trim(reference).length == 0) throw 'Project field "robotMotions" must name a file';
    var file = resolveProjectPath(directory(manifestPath), reference);
    if (!FileSystem.exists(file) || FileSystem.isDirectory(file)) throw 'Project robot motion file not found: $file';
    var document:Dynamic = Json.parse(File.getContent(file));
    if (Reflect.field(document, "version") != 1 || !Std.isOfType(Reflect.field(document,
      "tracks"), Array)) throw "Unsupported project robot motion file";
    return document;
  }

  /**
   * The manifest's optional `dynamicParts` lists parts that the simulation moves freely instead of
   * bolting to their assembly, such as a workpiece; they need mass and must not be joined to anything.
   */
  static function applyDynamicParts(manifestPath:String, scene:GeneratedAssemblyScene):Void {
    var root:Dynamic = Json.parse(File.getContent(manifestPath));
    var listed:Dynamic = Reflect.field(root, "dynamicParts");
    if (listed == null) return;
    if (!Std.isOfType(listed, Array)) throw 'Project field "dynamicParts" must be a list of part ids';
    for (id in (cast listed:Array<Dynamic>)) {
      if (!Std.isOfType(id, String)) throw 'Project field "dynamicParts" must be a list of part ids';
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
  static function projectMotions(document:Dynamic, scene:GeneratedAssemblyScene):Array<RobotMotionTrack> {
    if (document == null) return [];
    if (Reflect.hasField(document,
      "grips")) throw "Project motion grips are no longer supported: pick and place with the scene's mission";
    var definition = scene.assemblyDefinition;
    if (definition == null) throw "Project robot motions need a kinematic assembly";
    var raw:Array<Dynamic> = [for (track in (cast Reflect.field(document, "tracks"):Array<Dynamic>)) {
      version:1, robotId:"assembly:" + definition.id, jointId:Reflect.field(track, "joint"), loop:Reflect.field(
        track,
        "loop"
      ), keys:Reflect.field(
        track,
        "keys"
      )
    }
    ];
    return RobotMotionTrack.decode(raw);
  }

  static function loadGeneratedProject(
    projectPath:String,
    ?recipeDocument:String,
    ?control:ProjectLoadControl,
    ?variantId:String
  ):GeneratedAssemblyScene {
    return previewRecords(
      generateArtifact(projectPath, recipeDocument, control, variantId),
      control,
      ProjectSourceLoader.programReader(projectPath)
    );
  }

  /** Produces geometry bytes; external program paths remain relative to the source project. */
  public static function generateArtifact(
    projectPath:String,
    ?recipeDocument:String,
    ?control:ProjectLoadControl,
    ?variantId:String
  ):Bytes {
    var manifestPath = LaunchPaths.existing(projectPath);
    if (!FileSystem.exists(manifestPath)
      || FileSystem.isDirectory(manifestPath)) throw 'Materia project file not found: $manifestPath';
    var projectRoot = directory(manifestPath), root:Dynamic;
    try root = Json.parse(File.getContent(manifestPath)) catch (error:Dynamic) throw "Could not parse Materia project "
      + manifestPath + ": " + Std.string(error);
    if (fieldText(root,
      "format") != "materia.project" || fieldInt(root, "version") != 1) throw "Unsupported Materia project format";
    var build = field(root, "build");
    if (fieldText(build, "system") != "haxeon") throw "Materia project requires the Haxeon build system";
    var haxeonManifest = resolveProjectPath(projectRoot, fieldText(build, "manifest"));
    if (!FileSystem.exists(haxeonManifest)
      || FileSystem.isDirectory(haxeonManifest)) throw 'Haxeon project manifest not found: $haxeonManifest';
    var entrypoints = field(root,
      "entrypoints"), entryId = ProjectVariants.entrypoint(root, variantId), entry:Dynamic = Reflect.field(
        entrypoints,
        entryId
      );
    if (entry == null) throw 'Materia project has no default entrypoint "$entryId"';
    var kind = fieldText(entry, "kind");
    if (kind != "cad-preview") throw 'Unsupported Materia viewport entrypoint kind: $kind';

    var installation = installationRoot();
    var home = ProjectPath.join([installation, "haxeon"]);
    var haxe = ProjectPath.join([home, ".tools", "haxe", "haxe"]);
    if (!FileSystem.exists(haxe)) throw 'Pinned Haxe compiler was not found at $haxe';
    var tools = projectToolsDirectory();
    if (control != null) control.phase("Checking for a cached build");
    var location = buildCacheLocation(entry, projectRoot, manifestPath, haxeonManifest, fieldText(entry, "module"),
      fieldText(entry, "function"), home, tools, recipeDocument);
    var fingerprint = location == null ? null : confirmedFingerprint(location, home, tools, control);
    if (control != null) control.throwIfCancelled();
    // `MATERIA_CACHE_VERIFY=1` regenerates even a cached output and compares, which is the check that it is deterministic.
    var stored:Null<Bytes> = null;
    if (fingerprint != null && location != null) {
      stored = readCachedArtifact(location, fingerprint, control);
      if (stored != null && !DiskStore.verifying()) return stored;
    }
    var tempRootValue = Sys.getEnv("TMPDIR");
    var temporaryRoot = ProjectPath.join([
      tempRootValue == null ? "/tmp" : tempRootValue,
      "materia-project-" + Sys.getPid() + "-" + Std.string(Sys.time()) + "-" + Std.random(1000000000)
    ]);
    FileSystem.createDirectory(temporaryRoot);
    var outputPrefix = ProjectPath.join([temporaryRoot, "preview"]);
    var records:Bytes;
    try {
      var acceptsDocument = Reflect.field(entry, "documentInput") == true;
      if (recipeDocument != null && !acceptsDocument) throw "Project entrypoint does not accept an editable document";
      var compiledGenerator = fingerprint == null || location == null ? null : location.store.read(generatorKey(fingerprint));
      if (compiledGenerator != null) {
        if (control != null) control.phase("Reading the compiled generator");
        File.saveBytes(outputPrefix + ".hl", compiledGenerator);
        Sys.println("Materia project: reused its compiled entrypoint");
      } else {
        Sys.println("Materia project: compiling its entrypoint");
        if (control != null) control.phase("Compiling the project");
        buildModule(
          haxe,
          home,
          tools,
          haxeonManifest,
          fieldText(entry, "module"),
          fieldText(entry, "function"),
          outputPrefix,
          acceptsDocument,
          location == null ? [] : location.inputs,
          control
        );
        if (control != null) control.throwIfCancelled();
        // The compile read the program and says what it read: that, not a separate analysis, is the fingerprint.
        if (location != null) {
          fingerprint = learnedFingerprint(location, outputPrefix + ".record.json");
          location.store.write(generatorKey(fingerprint), File.getBytes(outputPrefix + ".hl"));
          // The same fingerprint may already have an output (an earlier branch, or a change that did not alter the program).
          stored = readCachedArtifact(location, fingerprint, control);
          if (stored != null && !DiskStore.verifying()) {
            cleanupArtifacts(outputPrefix, temporaryRoot);
            return stored;
          }
        }
      }
      if (control != null) control.throwIfCancelled();
      Sys.println("Materia project: executing its entrypoint");
      if (control != null) control.phase("Running the project");
      var hashlink = ProjectPath.join([home, "scripts", "hl"]);
      if (!FileSystem.exists(hashlink)) throw 'HashLink launcher was not found at $hashlink';
      if (recipeDocument != null) File.saveContent(outputPrefix + ".document.json", recipeDocument);
      runCommand(
        hashlink,
        (recipeDocument == null ? [outputPrefix + ".hl", outputPrefix + ".mtrg"] : [
          outputPrefix + ".hl",
          outputPrefix + ".mtrg",
          outputPrefix + ".document.json"
        ]).concat([std.build.InputFiles.FLAG + outputPrefix + ".reads.json"]),
        "Could not generate Materia project artifact",
        control
      );
      if (control != null) control.throwIfCancelled();
      if (!FileSystem.exists(outputPrefix + ".mtrg")) throw "Project entrypoint did not write a geometry artifact";
      var metadata = FileSystem.exists(outputPrefix + ".mtrg") ? FileSystem.stat(outputPrefix + ".mtrg") : null;
      if (metadata == null
        || metadata.size > MAX_OUTPUT_BYTES) throw "Project geometry preview exceeds the 150 MB limit";
      var result = File.getBytes(outputPrefix + ".mtrg");
      Sys.println('Materia project: received binary geometry artifact (${result.length} bytes)');
      if (result.length > MAX_OUTPUT_BYTES) throw "Project geometry preview exceeds the 150 MB limit";
      if (control != null) control.phase("Reading the geometry");
      SceneArtifact.decodeView(result);
      records = result;
      var key = location == null || fingerprint == null ? null : outputKey(location, fingerprint);
      if (key != null && location != null && fingerprint != null) {
        if (stored != null && !sameBytes(stored, result)) throw "Cached artifact is stale: regenerating the project gave other bytes";
        if (!FileSystem.exists(outputPrefix + ".reads.json")) throw "Project generator did not report the files it read";
        location.store.write(readsKey(location, fingerprint), File.getBytes(outputPrefix + ".reads.json"));
        location.store.write(key, result);
      }
    } catch (error:Dynamic) {
      cleanupArtifacts(outputPrefix, temporaryRoot);
      throw error;
    }
    cleanupArtifacts(outputPrefix, temporaryRoot);
    return records;
  }

  /** Manifest runtime choices override those fields only; producer provenance
   * and scene navigation survive both portable export routes. */
  static function mergeProjectSettings(
    artifact:materia.project.SceneArtifact.SceneArtifactData,
    manifest:Dynamic,
    selected:Null<app.ProjectVariants.ProjectVariant>,
    motion:Dynamic
  ):Void {
    var dynamicParts:Dynamic = Reflect.field(manifest, "dynamicParts");
    var parts:Array<Dynamic> = dynamicParts == null ? [] : cast dynamicParts;
    var tracks:Array<Dynamic> = motion == null ? [] : cast Reflect.field(motion, "tracks");
    var resolved = SceneArtifact.decodeProject({
      variant: selected == null || selected.kind == "job" ? null : selected.id,
      job : selected == null || selected.kind != "job" ? null : selected.id,
      dynamicParts : parts,
      motions : tracks
    });
    var settings = artifact.project;
    if (settings == null) artifact.project = resolved;
    else {
      settings.variant = resolved.variant;
      settings.job = resolved.job;
      settings.dynamicParts = resolved.dynamicParts;
      settings.motions = resolved.motions;
    }
  }

  /** Resolves source-only runtime settings into a self-contained downloadable artifact. */
  public static function exportArtifact(projectPath:String, ?variantId:String):Bytes {
    var path = LaunchPaths.existing(projectPath);
    var artifact = SceneArtifact.decodeView(generateArtifact(path, null, null, variantId));
    var manifest:Dynamic = Json.parse(File.getContent(path));
    var selected = ProjectVariants.selected(manifest, variantId);
    var motion:Dynamic = motionDocument(path);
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
    if (artifact.machining != null && artifact.machining.programFile != null) {
      var job = artifact.machining;
      var program = ProjectSourceLoader.programReader(path)(job.programFile);
      materia.project.SceneArtifactProgram.resolve(job, _ -> program);
      // Reserved top-level artifact name must never overwrite a dependency.
      if (job.programFile == "preview.mtrg") throw "Program path conflicts with the bundle artifact";
      files.set(job.programFile, program);
      var manifest:Dynamic = Json.parse(File.getContent(path));
      var selected = ProjectVariants.selected(manifest, variantId);
      var motion:Dynamic = motionDocument(path);
      mergeProjectSettings(artifact, manifest, selected, motion);
      files.set("preview.mtrg", SceneArtifact.encode(artifact));
    } else files.set("preview.mtrg", exportArtifact(path, variantId));
    return files;
  }

  /** Where an entrypoint's build is cached, and what it declares as inputs besides the modules the compile reads. */
  static function buildCacheLocation(
    entry:Dynamic,
    projectRoot:String,
    manifestPath:String,
    haxeonManifest:String,
    module:String,
    functionName:String,
    home:String,
    tools:String,
    recipeDocument:Null<String>
  ):Null<BuildCacheLocation> {
    // The files a generator reads are noted while it runs and kept with its output (`readsKey`); nothing is declared.
    var declaration = Reflect.field(entry, "cache");
    if (declaration != null && Reflect.hasField(declaration, "inputs")) throw 'Project cache declaration "inputs" was removed: the files a generator reads are recorded';
    var inputs:Array<String> = [manifestPath];
    // One store for every cache entry (`MATERIA_CACHE=off` switches it off, and then nothing is kept).
    var store = DiskStore.process();
    if (store == null) return null;
    var documentInput = Reflect.field(entry, "documentInput") == true;
    // What identifies the build besides its inputs: the same arguments give the same record.
    var arguments = [haxeonManifest, module, functionName, tools, home, documentInput ? "true" : "false"].concat(inputs);
    return {
      store: store,
      recordKey: ARTIFACT_KEY + "record\n" + FINGERPRINT_RECORD_VERSION + "\n" + arguments.join("\n"),
      inputs: inputs,
      outputCache: Reflect.hasField(entry, "cache"),
      // The document is an input like any other: its content joins the output's key, so an unchanged document hits.
      documentKey: recipeDocument == null ? "" : Sha256.encode(recipeDocument)
    };
  }

  /** Keys of the entries this runner keeps in the store: the format tag, the kind, then what the entry depends on. */
  static inline var ARTIFACT_KEY = "artifact/1\n";

  static function generatorKey(fingerprint:String):String return ARTIFACT_KEY + "generator\n" + fingerprint;

  static function outputKey(location:BuildCacheLocation, fingerprint:String):Null<String>
    return location.outputCache ? ARTIFACT_KEY + "output\n" + fingerprint + "\n" + location.documentKey : null;

  /** The files the run that made an output read, as `std.build.InputFiles` wrote them. */
  static function readsKey(location:BuildCacheLocation, fingerprint:String):String
    return ARTIFACT_KEY + "reads\n" + fingerprint + "\n" + location.documentKey;

  static function sameBytes(a:Bytes, b:Bytes):Bool {
    if (a.length != b.length) return false;
    for (index in 0...a.length) if (a.get(index) != b.get(index)) return false;
    return true;
  }

  /** The kept output for `fingerprint` when the files its run read are unchanged, else null (a damaged one is dropped). */
  static function readCachedArtifact(location:BuildCacheLocation, fingerprint:String, control:Null<ProjectLoadControl>):Null<Bytes> {
    var key = outputKey(location, fingerprint);
    if (key == null) return null;
    var cached = location.store.read(key);
    if (cached == null) return null;
    if (control != null) control.phase("Reading the cached build");
    try {
      if (cached.length > MAX_OUTPUT_BYTES) throw "Cached artifact is too large";
      SceneArtifact.decodeView(cached);
    } catch (_:Dynamic) {
      if (control != null) control.throwIfCancelled();
      location.store.remove(key);
      return null;
    }
    // The output is only as good as the files it was made from: a missing list, or any file changed, regenerates it.
    var reads = location.store.read(readsKey(location, fingerprint));
    if (reads == null || !std.build.InputFiles.unchanged(reads.toString())) {
      Sys.println("Materia project: its generator's input files changed; regenerating");
      return null;
    }
    Sys.println("Materia project: reused its generated artifact");
    return cached;
  }

  /** The recorded fingerprint when everything its compile read is unchanged, else null (compile). */
  static function confirmedFingerprint(location:BuildCacheLocation, home:String, tools:String, ?control:ProjectLoadControl):Null<String> {
    var confirmationStarted = Sys.time();
    var record = location.store.read(location.recordKey);
    var confirmed = record == null ? null : confirmFingerprint(record.toString(), home, tools, control);
    if (control != null) control.measure("Fingerprint confirmation", Sys.time() - confirmationStarted);
    if (confirmed != null) Sys.println("Materia project: confirmed its fingerprint from recorded inputs");
    return confirmed;
  }

  /** The fingerprint the build just compiled for; its record is kept so the next open can confirm it. */
  static function learnedFingerprint(location:BuildCacheLocation, recordFile:String):String {
    if (!FileSystem.exists(recordFile)) throw "Project build did not report what it read";
    var text = File.getContent(recordFile);
    var record:Dynamic = Json.parse(text);
    var fingerprint:Dynamic = Reflect.field(record, "fingerprint");
    if (Reflect.field(record, "version") != FINGERPRINT_RECORD_VERSION || !Std.isOfType(fingerprint,
      String) || !Sha256Digest.isHex(fingerprint)) throw "Project build reported an invalid record";
    if (Reflect.field(record, "recordable") == true) location.store.write(location.recordKey, Bytes.ofString(text));
    return fingerprint;
  }

  /** Must match MateriaProjectModuleBuild.RECORD_VERSION. */
  static inline var FINGERPRINT_RECORD_VERSION:Int = 5;
  static final FINGERPRINT_OPTIONS = ["HAXEON_INLINE", "HAXEON_LOADSTORE", "HAXEON_STRENGTH"];

  /**
   * The recorded fingerprint when everything the fingerprint tool read is unchanged: the same contents of every analyzed
   * module and hashed input, the same compiler options and the same native binaries. Otherwise null, and the tool runs again. Any doubt (a missing or
   * malformed record, an unreadable file) also returns null: the record only ever skips work, never decides staleness.
   */
  static function confirmFingerprint(recordText:String, home:String, tools:String, ?control:ProjectLoadControl):Null<String> {
    try {
      var record:Dynamic = Json.parse(recordText);
      if (Reflect.field(record, "version") != FINGERPRINT_RECORD_VERSION) return stale("record version");
      var fingerprint:Dynamic = Reflect.field(record, "fingerprint");
      if (!Std.isOfType(fingerprint, String) || !Sha256Digest.isHex(fingerprint)) return stale("record fingerprint");
      var options = pairs(record, "options");
      if (options == null || options.length != FINGERPRINT_OPTIONS.length) return stale("options");
      for (index in 0...options.length) if (options[index].length != 2 || options[index][0] != FINGERPRINT_OPTIONS[index]
        || options[index][1] != (Sys.getEnv(FINGERPRINT_OPTIONS[index]) == "0" ? "off" : "on")) return stale("compiler options");
      var binaries = pairs(record, "binaries");
      var nativeRoot:Dynamic = Reflect.field(record, "nativeRoot");
      if (binaries == null || !Std.isOfType(nativeRoot, String)) return stale("record binaries");
      // The tool's own binaries (compiler, VM, runtime) are stamped where the fingerprint tool recorded them, so a
      // relocated VM never needs to be rediscovered here; only the package native libraries are listed again.
      var recordedPaths = [for (binary in binaries) binary.length == 5 ? binary[0] : ""];
      var listed = nativeLibraryPaths(nativeRoot);
      var recordedNative = [for (path in recordedPaths) if (path != "" && StringTools.startsWith(path, nativeRoot + "/")) path];
      if (recordedPaths.indexOf("") >= 0 || recordedNative.length != listed.length) return stale("native library set");
      for (path in listed) if (recordedPaths.indexOf(path) < 0) return stale("native library set");
      // The content digest is the identity. The recorded file status (size, modification and change time) only lets an unchanged
      // file skip being read again; any difference reads it and compares digests.
      for (binary in binaries) {
        var path = binary[0], status = fileStatus(path);
        if (binary[1] == "missing") {
          if (status != "") return stale(path);
        } else if (status == "" || (status != binary[2] + ":" + binary[3] + ":" + binary[4] && digestHex(Sha256.make(File.getBytes(path))) != binary[1]))
          return stale(path);
      }
      var files = pairs(record, "files");
      if (files == null || files.length == 0) return stale("record files");
      for (file in files) {
        if (control != null) control.throwIfCancelled();
        if (file.length != 2 || !FileSystem.exists(file[0]) || FileSystem.isDirectory(file[0])) return stale(file[0]);
        if (digestHex(Sha256.make(File.getBytes(file[0]))) != file[1]) return stale(file[0]);
      }
      return fingerprint;
    } catch (error:Dynamic) {
      if (Std.string(error) == ProjectLoadControl.CANCELLED) throw error;
      return stale("unreadable record");
    }
  }

  /** Reports why the module analysis runs again; a repeat open that analyzes is otherwise unexplained. */
  static function stale(changed:String):Null<String> {
    Sys.println("Materia project: fingerprint inputs changed (" + changed + "); analyzing the entrypoint again");
    return null;
  }

  static function pairs(record:Dynamic, name:String):Null<Array<Array<String>>> {
    var raw:Dynamic = Reflect.field(record, name);
    if (!Std.isOfType(raw, Array)) return null;
    var result:Array<Array<String>> = [];
    for (item in (cast raw:Array<Dynamic>)) {
      if (!Std.isOfType(item, Array)) return null;
      var values:Array<String> = [];
      for (value in (cast item:Array<Dynamic>)) {
        if (!Std.isOfType(value, String)) return null;
        values.push(value);
      }
      result.push(values);
    }
    return result;
  }

  /** Every package native library under the app's native build directory. */
  static function nativeLibraryPaths(nativeRoot:String):Array<String> {
    var paths:Array<String> = [];
    if (FileSystem.exists(nativeRoot)) for (kit in FileSystem.readDirectory(nativeRoot)) {
      var nativeDirectory = ProjectPath.join([nativeRoot, kit]);
      if (FileSystem.isDirectory(nativeDirectory)) for (name in FileSystem.readDirectory(nativeDirectory))
        if (StringTools.endsWith(name, ".hdll") || name.indexOf(".so") >= 0) paths.push(ProjectPath.join([nativeDirectory, name]));
    }
    return paths;
  }

  /** `size:modified:changed` of a file, or "" when it is missing (ModuleBuild.fileStatus writes the same text). */
  /** Size, then modified and changed times in whole Unix seconds, as the module build records them; "" when missing. */
  static function fileStatus(path:String):String {
    if (!FileSystem.exists(path)) return "";
    var stat = FileSystem.stat(path);
    return stat.size + ":" + Std.int(stat.mtime.getTime() / 1000.0) + ":" + Std.int(stat.ctime.getTime() / 1000.0);
  }

  static function ensureCacheDirectory(path:String):Bool {
    if (FileSystem.exists(path)) return FileSystem.isDirectory(path);
    var parent = ProjectPath.directory(path);
    if (parent == path || parent.length == 0 || !ensureCacheDirectory(parent)) return false;
    try FileSystem.createDirectory(path) catch (_:Dynamic) return false;
    return FileSystem.exists(path) && FileSystem.isDirectory(path);
  }

  static function cleanupArtifacts(outputPrefix:String, temporaryRoot:String):Void {
    for (suffix in [".hl", ".mtrg", ".document.json", ".inputs.json", ".record.json", ".reads.json", ".hl.functions", ".hl.hli", ".hl.live.json", ".hl.hlp"]) {
      var artifact = outputPrefix + suffix;
      if (FileSystem.exists(artifact)) FileSystem.deleteFile(artifact);
    }
    var wrapper = ProjectPath.join([temporaryRoot, "MateriaGeneratedEntrypoint.hx"]);
    if (FileSystem.exists(wrapper)) FileSystem.deleteFile(wrapper);
    if (FileSystem.exists(temporaryRoot)) FileSystem.deleteDirectory(temporaryRoot);
  }

  static function buildModule(
    haxe:String,
    home:String,
    tools:String,
    manifest:String,
    module:String,
    functionName:String,
    outputPrefix:String,
    documentInput:Bool,
    inputs:Array<String>,
    ?control:ProjectLoadControl
  ):Void {
    runProjectTool(
      "MateriaProjectModuleBuild",
      [manifest, module, functionName, outputPrefix, home, documentInput ? "true" : "false", tools].concat(inputs),
      haxe,
      home,
      tools,
      "Could not compile Materia project entrypoint",
      control
    );
  }

  /** The compiler's class paths, from Haxeon's `common.hxml` (the file every stock-Haxe build of the compiler starts from). */
  static function compilerClassPaths(home:String):Array<String> {
    var file = ProjectPath.join([home, "common.hxml"]);
    if (!FileSystem.exists(file)) throw "Haxeon compiler class paths are missing: " + file;
    var roots = [];
    for (line in File.getContent(file).split("\n")) {
      var trimmed = StringTools.trim(line);
      if (StringTools.startsWith(trimmed, "-cp ")) roots.push(ProjectPath.join([home, StringTools.trim(trimmed.substr(4))]));
    }
    if (roots.length == 0) throw "Haxeon's common.hxml lists no class paths";
    return roots;
  }

  /** Bootstrap tools once per source version, then execute them on HashLink instead of Haxe's interpreter. */
  static function runProjectTool(
    mainClass:String,
    arguments:Array<String>,
    haxe:String,
    home:String,
    tools:String,
    description:String,
    ?control:ProjectLoadControl
  ):String {
    var cacheRoot = Sys.getEnv("XDG_CACHE_HOME");
    if (cacheRoot == null || cacheRoot.length == 0) {
      var userHome = Sys.getEnv("HOME");
      if (userHome != null && userHome.length > 0) cacheRoot = ProjectPath.join([userHome, ".cache"]);
    }
    var toolDirectory = cacheRoot == null || cacheRoot.length == 0 ? null : ProjectPath.join([
      cacheRoot,
      "materia",
      "project-tools"
    ]);
    if (toolDirectory == null || !ensureCacheDirectory(toolDirectory)) return runCommand(
      haxe,
      ["--cwd", home, "common.hxml", "-cp", tools, "--run", mainClass].concat(arguments),
      description,
      control
    );
    var identificationStarted = Sys.time();
    var sources:Array<String> = [];
    for (root in compilerClassPaths(home)) collectToolSources(root, sources, control);
    collectToolSources(tools, sources, control);
    sources.sort(Reflect.compare);
    var identity = new StringBuf();
    identity.add("materia-project-tool-v1:" + mainClass + "\n");
    if (!FileSystem.exists(haxe)) throw "Could not inspect the pinned Haxe compiler";
    identity.add(haxe + ":" + digestHex(Sha256.make(File.getBytes(haxe))) + "\n");
    for (source in sources) {
      if (control != null) control.throwIfCancelled();
      identity.add(source + ":" + digestHex(Sha256.make(File.getBytes(source))) + "\n");
    }
    var artifact = ProjectPath.join([toolDirectory, Sha256.encode(identity.toString()) + ".hl"]);
    if (control != null) control.measure("Tool source identification", Sys.time() - identificationStarted);
    // Atomic publication also protects independent editor processes; the mutex avoids duplicate builds in this one.
    projectToolMutex.acquire();
    try {
      if (control != null) control.throwIfCancelled();
      if (!FileSystem.exists(artifact)) {
        var temporary = artifact + "." + Sys.getPid() + "." + Std.random(1000000000) + ".tmp";
        try {
          runCommand(
            haxe,
            ["--cwd", home, "common.hxml", "-cp", tools, "-main", mainClass, "-hl", temporary],
            "Could not build " + mainClass,
            control
          );
          FileSystem.rename(temporary, artifact);
        } catch (error:Dynamic) {
          if (FileSystem.exists(temporary)) FileSystem.deleteFile(temporary);
          throw error;
        }
      }
    } catch (error:Dynamic) {
      projectToolMutex.release();
      throw error;
    }
    projectToolMutex.release();
    return runCommand(
      ProjectPath.join([home, "scripts", "hl"]),
      [artifact].concat(arguments),
      description,
      control
    );
  }

  static function collectToolSources(root:String, paths:Array<String>, control:Null<ProjectLoadControl>):Void {
    if (control != null) control.throwIfCancelled();
    for (name in FileSystem.readDirectory(root)) {
      var path = ProjectPath.join([root, name]);
      if (FileSystem.isDirectory(path)) collectToolSources(path, paths, control);
      else if (StringTools.endsWith(name, ".hx")) paths.push(path);
    }
  }

  public static function runCommand(
    command:String,
    arguments:Array<String>,
    description:String,
    ?control:ProjectLoadControl
  ):String {
    #if wasm
    // Projects are compiled by child processes, which the browser cannot start. The guard keeps callers'
    // following statements reachable for the compiler's no-return analysis.
    if (command.length >= 0) throw description + ": external commands are not available in the browser build";
    return "";
    #else
    if (Sys.systemName() == "Linux" || Sys.systemName() == "Mac") return runStreamingCommand(
      command,
      arguments,
      description,
      control
    );
    var process:Process;
    try process = new Process(command, arguments) catch (error:Dynamic) throw description + ": " + Std.string(error);
    if (control != null) control.attach(process);
    var mutex = new Mutex();
    var stdout = "", stderr = "", stdoutDone = false, stderrDone = false, processError:Dynamic = null;
    Thread.create(function() {
      var error:Dynamic = null;
      try stdout = process.stdout.readAll().toString() catch (caught:Dynamic) error = caught;
      mutex.acquire();
      if (error != null) processError = error;
      stdoutDone = true;
      mutex.release();
    }
    );
    Thread.create(function() {
      var error:Dynamic = null;
      try stderr = process.stderr.readAll().toString() catch (caught:Dynamic) error = caught;
      mutex.acquire();
      if (error != null && processError == null) processError = error;
      stderrDone = true;
      mutex.release();
    }
    );
    while (true) {
      mutex.acquire();
      var done = stdoutDone && stderrDone;
      mutex.release();
      if (done) break;
      Sys.sleep(0.001);
    }
    var status = process.exitCode();
    process.close();
    if (control != null) {
      control.detach();
      control.throwIfCancelled();
    }
    if (processError != null) throw description + ": " + Std.string(processError);
    if (status == null) throw description + ": process did not finish";
    if (status != 0) {
      var details = StringTools.trim(stderr + "\n" + stdout);
      if (details.length > 6000) details = details.substr(details.length - 6000);
      var message = description + " (" + processExitDescription(status) + ")";
      throw details.length == 0 ? message : message + ":\n" + details;
    }
    return stdout;
    #end
  }

  #if !wasm
  /**
   * Runs `command` in a process group of its own, collecting its output and error while `control` can cancel it: a
   * cancel terminates the group, so whatever it started stops too.
   */
  static function runStreamingCommand(
    command:String,
    arguments:Array<String>,
    description:String,
    ?control:ProjectLoadControl
  ):String {
    var child = switch new std.process.Command(command).args(arguments).stdin(Discard).stdout(Pipe).stderr(Pipe)
      .group().spawn() {
      case Ok(started): started;
      case Err(error): throw '$description (${error.describe()})';
    };
    if (control != null) control.attachChild(child);
    var stdout = new haxe.io.BytesBuffer(), stderr = new haxe.io.BytesBuffer();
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
    } catch (error:Dynamic) {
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
      var details = StringTools.trim(stderr.getBytes().toString() + "\n" + output);
      if (details.length > 6000) details = details.substr(details.length - 6000);
      var ended = switch status {
        case Signaled(signal): processExitDescription(0x40000000 | signal);
        case Exited(code): 'exit $code';
      };
      var message = description + " (" + ended + ")";
      throw details.length == 0 ? message : message + ":\n" + details;
    }
    return output;
  }

  /** Appends what `stream` has within a millisecond to `into`; false once the child has closed it. */
  static function readSome(stream:Null<std.process.ChildOutput>, buffer:Bytes, into:haxe.io.BytesBuffer):Bool {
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

  /** HashLink encodes POSIX signal termination separately from normal exit codes. */
  public static function processExitDescription(status:Int):String {
    if (Sys.systemName() != "Windows" && status >= 0 && (status & 0x40000000) != 0) {
      var signal = status & 0x3fffffff;
      var name = switch signal {
        case 2:
          "SIGINT";
        case 6:
          "SIGABRT";
        case 9:
          "SIGKILL";
        case 11:
          "SIGSEGV";
        case 15:
          "SIGTERM";
        case _:
          null;
      };
      return name == null ? 'terminated by signal $signal' : 'terminated by $name (signal $signal)';
    }
    return 'exit $status';
  }

  static function previewRecords(snapshot:Bytes, ?control:ProjectLoadControl,
    ?programReader:String -> Bytes):GeneratedAssemblyScene return new ProjectArtifactLoader(
      PreparedSceneCaches.current(),
      programReader
    ).load(
      snapshot,
      control
    );

  /** Re-evaluate generated occurrence placements for a project-owned configuration. */
  public static function evaluateAssemblyState(generated:GeneratedAssemblyScene,
    stateRecord:AssemblyStateRecord):GeneratedAssemblyScene {
    var definition = generated.assemblyDefinition;
    if (definition == null) throw "Generated project has no kinematic assembly definition";
    var state = generated.assemblyModel != null
      && generated.assemblyModel.definition == definition ? AssemblyState.fromModel(
        generated.assemblyModel,
        stateRecord
      ) : new AssemblyState(
        definition,
        stateRecord
      );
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
        cadGraph : source.cadGraph,
        meshSnapshot : source.meshSnapshot,
        sketchDraft : source.sketchDraft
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
      projectJob: generated.projectJob,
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
      printJob: generated.printJob
    };
  }

  static function projectToolsDirectory():String {
    return ProjectPath.join([installationRoot(), "app", "tools"]);
  }

  public static function installationRoot():String {
    var configured = Sys.getEnv("MATERIA_INSTALL_ROOT");
    var current = configured == null || configured.length
      == 0 ? ProjectPath.directory(FileSystem.fullPath(Sys.executablePath())) : FileSystem.fullPath(configured);
    while (true) {
      var tools = ProjectPath.join([current, "app", "tools", "MateriaProjectModuleBuild.hx"]);
      var compiler = ProjectPath.join([current, "haxeon", ".tools", "haxe", "haxe"]);
      if (FileSystem.exists(tools) && FileSystem.exists(compiler)) return current;
      var parent = ProjectPath.directory(current);
      if (parent == current || parent.length == 0) break;
      current = parent;
    }
    throw "Materia installation is missing app/tools or the pinned Haxeon toolchain";
  }

  static function digestHex(bytes:Bytes):String {
    var digits = "0123456789abcdef", result = new StringBuf();
    for (index in 0...bytes.length) {
      var value = bytes.get(index);
      result.add(digits.charAt(value >>> 4));
      result.add(digits.charAt(value & 15));
    }
    return result.toString();
  }

  static function resolveProjectPath(root:String,
    relative:String):String return ProjectPath.isAbsolute(relative) ? relative : ProjectPath.join([
      root,
      relative
    ]);

  static function directory(path:String):String {
    var separator = path.lastIndexOf("/");
    if (separator < 0) return "";
    return separator == 0 ? "/" : path.substr(0, separator);
  }

  static function field(value:Dynamic, name:String):Dynamic {
    if (value == null || !Reflect.hasField(value, name)) throw 'Project entry is missing "$name"';
    return Reflect.field(value, name);
  }

  static function fieldText(value:Dynamic, name:String):String {
    var result:Dynamic = field(value, name);
    if (!Std.isOfType(result, String)) throw 'Project field "$name" must be non-empty text';
    var text:String = result;
    if (StringTools.trim(text).length == 0) throw 'Project field "$name" must be non-empty text';
    return text;
  }

  static function fieldInt(value:Dynamic, name:String):Int {
    var result:Dynamic = field(value, name);
    if (!Std.isOfType(result, Int)) throw 'Project field "$name" must be an integer';
    var number:Int = result;
    return number;
  }

}

typedef ProjectExecutionRequirement = {
  var kind:String;
  var projectPath:String;
  var entrypoint:String;
  var module:String;
  var reconcilesSavedRecipe:Bool;
}

private typedef BuildCacheLocation = {
  /** The process-wide store (`cadkit.cache.DiskStore`): size cap, least-recently-used eviction, framed entries. */
  var store:DiskStore;
  /** Where the confirmable record of the last compile for these arguments is kept. */
  var recordKey:String;
  /** The declared input files (the project file and the cache's explicit inputs). */
  var inputs:Array<String>;
  /** Whether the entrypoint declares `"cache"`, which keeps its output too. */
  var outputCache:Bool;
  var documentKey:String;
}
