package app.headless;

import materia.assembly.AssemblyDefinition;
import materia.assembly.AssemblyDefinition.AssemblyStateRecord;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.project.PatternTexture;
import materia.project.SceneArtifact.SceneArtifactData;
import materia.project.SceneArtifact.SceneArtifactPart;
import materia.project.scene.PortableCadGeometry.PreparedCadGeometry;
import materia.project.scene.SceneObjectValidator;
import materia.scene.GeometryData;
import std.bytes.Bytes;
import std.collections.ReadonlyArray;

interface AssemblyEvaluation<Model> {
  public final model:Model;
  public final definition:AssemblyDefinition;
  public function record():AssemblyStateRecord;
  public function worldPose(id:String):AssemblyFrame;
}

typedef ArtifactStore = {
  function read(key:String):Null<Bytes>;
  function write(key:String, bytes:Bytes):Void;
  function remove(key:String):Void;
}

typedef TextureContributor = (SceneArtifactPart, GeometryData) -> Null<PatternTexture>;
interface ArtifactDecoder<Model> {
  public function decode(artifact:SceneArtifactData, generated:GeneratedAssemblyScene<Model>,
      programReader:Null<(String) -> Bytes>):Void;
}

/** Each load owns its evaluation and texture state. Contributors may be shared across workers. */
interface ProjectContributors<Model> {
  function evaluate(definition:AssemblyDefinition, state:Null<AssemblyStateRecord>, previous:Null<Model>,
      takeOwnership:Bool):AssemblyEvaluation<Model>;
  function geometry(part:SceneArtifactPart, prepared:PreparedCadGeometry, scale:Float):GeometryData;
  function textures(artifact:SceneArtifactData, definition:Null<AssemblyDefinition>):TextureContributor;
  function decoders():ReadonlyArray<ArtifactDecoder<Model>>;
  function objectValidators():Array<SceneObjectValidator>;
  function previewKind():String;
  function store():Null<ArtifactStore>;
  function verifying():Bool;
  function programReader(path:String):(String) -> Bytes;
  /** Check single-file eligibility or add external files to a bundle. */
  function dependencies(artifact:SceneArtifactData, path:String, bundle:Null<Map<String, Bytes>>):Void;
}
