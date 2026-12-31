package app.headless;

import app.headless.pipeline.MateriaProjectRunner as PipelineMateriaProjectRunner;
import app.persistence.ProjectManifestSnapshot;
import materia.assembly.AssemblyDefinition.AssemblyStateRecord;
import materia.project.SceneArtifactExtension.SceneArtifactValidation;
import materia.project.scene.ProjectLoadControl;
import materia.project.scene.SceneObjectData;
import std.bytes.Bytes;
import std.fs.Path;

typedef ProjectExecutionRequirement = app.headless.pipeline.MateriaProjectRunner.ProjectExecutionRequirement;

class MateriaProjectRunner {
  public static function runCommand(command:String,
      arguments:Array<String>,
      description:String,
      ?control:ProjectLoadControl,
      ?environment:Map<String, String>,
      ?directory:Path):String return PipelineMateriaProjectRunner.runCommand(command, arguments,
    description, control, environment, directory);
  public static function executionRequirement(projectPath:String, ?variantId:String,
      ?snapshot:ProjectManifestSnapshot):ProjectExecutionRequirement return PipelineMateriaProjectRunner.executionRequirement(projectPath,
    variantId, snapshot);
  public static function installationRoot():Path return PipelineMateriaProjectRunner.installationRoot();
  public static function haxeonCommand():Path return PipelineMateriaProjectRunner.haxeonCommand();
  public static function load(projectPath:String,
      validation:SceneArtifactValidation):Array<SceneObjectData> return PipelineMateriaProjectRunner(MachineArtifacts())
    .load(projectPath, validation);
  public static function loadProject(projectPath:String,
      validation:SceneArtifactValidation,
      ?recipeDocument:String,
      ?control:ProjectLoadControl,
      ?variantId:String,
      ?snapshot:ProjectManifestSnapshot):GeneratedAssemblyScene return PipelineMateriaProjectRunner(MachineArtifacts())
    .loadProject(projectPath, validation, recipeDocument, control,
    variantId, snapshot);
  public static function generateArtifact(projectPath:String,
      validation:SceneArtifactValidation,
      ?recipeDocument:String,
      ?control:ProjectLoadControl,
      ?variantId:String,
      ?snapshot:ProjectManifestSnapshot):Bytes return PipelineMateriaProjectRunner(MachineArtifacts())
    .generateArtifact(projectPath, validation, recipeDocument,
    control, variantId, snapshot);
  public static function exportArtifact(projectPath:String, validation:SceneArtifactValidation,
      ?variantId:String):Bytes return PipelineMateriaProjectRunner(MachineArtifacts())
    .exportArtifact(projectPath, validation, variantId);
  public static function exportArtifactBundle(projectPath:String, validation:SceneArtifactValidation,
      ?variantId:String):Map<String, Bytes> return PipelineMateriaProjectRunner(MachineArtifacts())
    .exportArtifactBundle(projectPath, validation, variantId);
  public static function evaluateAssemblyState(generated:GeneratedAssemblyScene,
      stateRecord:AssemblyStateRecord):GeneratedAssemblyScene return PipelineMateriaProjectRunner(MachineArtifacts())
    .evaluateAssemblyState(generated, stateRecord);
}
