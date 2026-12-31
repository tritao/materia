package materia.machine.artifacts;

import app.headless.GeneratedAssemblyScene;
import app.headless.MateriaProjectRunner;
import app.headless.ProjectArtifactLoader;
import app.headless.ProjectContributors;
import app.headless.ProjectContributors.ArtifactDecoder;
import app.headless.ProjectContributors.ArtifactStore;
import app.headless.ProjectContributors.AssemblyEvaluation;
import app.headless.ProjectContributors.TextureContributor;
import app.headless.ProjectSourceLoader;
import app.persistence.SceneObjectValidators;
import materia.assembly.AssemblyDefinition;
import materia.assembly.AssemblyDefinition.AssemblyStateRecord;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.cad.cache.DiskStore;
import materia.cad.modeling.AssemblyState;
import materia.cad.modeling.CompiledAssembly;
import materia.cad.scene.CadArtifactAssembly;
import materia.cad.scene.CadPreviewGeometry;
import materia.cad.scene.CadSceneObjectValidators;
import materia.process.session.PrintedPatternTextures;
import materia.project.FileAccess;
import materia.project.SceneArtifact.SceneArtifactData;
import materia.project.SceneArtifact.SceneArtifactPart;
import materia.project.SceneArtifactExtension.SceneArtifactValidation;
import materia.project.scene.PortableCadGeometry.PreparedCadGeometry;
import materia.project.scene.PreparedSceneCaches.PreparedSceneCacheContext;
import materia.project.scene.SceneObjectValidator;
import materia.scene.GeometryData;
import materia.toolpath.machining.MachiningArtifact;
import materia.toolpath.machining.SceneArtifactProgram;
import std.bytes.Bytes;
import std.collections.ReadonlyArray;

typedef SavedRecipeReconciler = app.headless.ProjectMaterializer.SavedRecipeReconciler<CompiledAssembly>;

/** A scene materialized with the built-in composition. */
typedef MachineScene = GeneratedAssemblyScene<CompiledAssembly>;

/** Built-in composition shared by the editor, CLI and example publisher. */
class MachineArtifacts implements ProjectContributors<CompiledAssembly> {
  public function new() {}

  /** A project runner over the built-in composition. */
  public static function runner():MateriaProjectRunner<CompiledAssembly>
    return MateriaProjectRunner(MachineArtifacts());

  /** A loader of source or prebuilt projects over the built-in composition. */
  public static function sourceLoader():ProjectSourceLoader<CompiledAssembly>
    return ProjectSourceLoader(MachineArtifacts());

  /** A loader of artifact bytes over the built-in composition. */
  public static function artifactLoader(validation:SceneArtifactValidation, ?cache:PreparedSceneCacheContext,
      ?programReader:(String) -> Bytes):ProjectArtifactLoader<CompiledAssembly>
    return ProjectArtifactLoader(MachineArtifacts(), validation, cache, programReader);

  public function evaluate(definition:AssemblyDefinition, state:Null<AssemblyStateRecord>,
      previous:Null<CompiledAssembly>, takeOwnership:Bool):AssemblyEvaluation<CompiledAssembly> {
    return CompiledAssemblyEvaluation(CadArtifactAssembly.evaluate(definition, state, previous, takeOwnership));
  }
  public function geometry(part:SceneArtifactPart, prepared:PreparedCadGeometry,
      scale:Float):GeometryData return CadPreviewGeometry.fromPrepared(part, prepared, scale);
  public function previewKind():String return "cad-preview";
  public function textures(artifact:SceneArtifactData,
      definition:Null<AssemblyDefinition>):TextureContributor return PrintedPatternTextures.forArtifact(artifact,
    definition);
  public function decoders():ReadonlyArray<ArtifactDecoder<CompiledAssembly>> return [MachineJobDecoder()];
  public function objectValidators():Array<SceneObjectValidator> return SceneObjectValidators.withExtra(CadSceneObjectValidators.all());
  public function store():Null<ArtifactStore> return DiskStore.process();
  public function verifying():Bool return DiskStore.verifying();
  /** Paths have already been checked by SceneArtifactProgram; bound reads before allocating. */
  public function programReader(artifactPath:String):(String) -> Bytes {
    final parent = std.fs.Path.of(FileAccess.canonical(artifactPath).toString()).parent();
    final root = parent?.toString() ?? "";
    return function(relative:String):Bytes {
      final path = root + "/" + relative;
      final metadata = switch std.fs.Files.metadata(path) {
        case Ok(m): m;
        case Err(_): null;
      };
      if (metadata == null || metadata.isDirectory()
        || metadata.size.toFloat() > SceneArtifactProgram.MAX_BYTES) {
        throw "Machining program is missing or too large: " + relative;
      }
      return FileAccess.read(path);
    };
  }

  public function dependencies(artifact:SceneArtifactData, path:String, bundle:Null<Map<String, Bytes>>):Void {
    final job = MachiningArtifact.machining(artifact.extensions);
    final programFile = job?.programFile;
    if (job != null && programFile != null) {
      if (bundle == null) throw "Use exportArtifactBundle for a project with an external machining program";
      final program = programReader(path)(programFile);
      SceneArtifactProgram.resolve(job, _ -> program);
      // Reserved top-level artifact name must never overwrite a dependency.
      if (programFile == "preview.mtrg") throw "Program path conflicts with the bundle artifact";
      bundle.set(programFile, program);
    }
  }
}

private class CompiledAssemblyEvaluation implements AssemblyEvaluation<CompiledAssembly> {
  public final model:CompiledAssembly;
  public final definition:AssemblyDefinition;
  final state:AssemblyState;

  public function new(state:AssemblyState) {
    this.state = state;
    this.model = state.model;
    this.definition = state.definition;
  }

  public function record():AssemblyStateRecord return state.record();
  public function worldPose(id:String):AssemblyFrame return state.worldPose(id);
}

private class MachineJobDecoder implements ArtifactDecoder<CompiledAssembly> {
  public function new() {}

  public function decode(artifact:SceneArtifactData, generated:GeneratedAssemblyScene<CompiledAssembly>,
      programReader:Null<(String) -> Bytes>):Void {
    MachineJobs.decodeInto(artifact, generated, programReader);
  }
}
