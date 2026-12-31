package app.workbench;

import app.core.project.DocumentSessionSurface;
import app.core.project.ScriptedDocument;
import app.core.ui.LaunchContributor.LaunchHost;
import app.core.ui.ShellSimulation;
import app.core.workbench.EditorPluginBundle;
import app.headless.GeneratedAssemblyScene.GeneratedScene;
import app.headless.ProjectLibrary;
import haxeon.ui.editing.EditorDocument;
import materia.project.scene.ScriptOwnershipRecord;

/**
 * What the editor shell takes from the composition root that bundles the workbenches. The shell names no domain
 * package; each program installs its composition with `EditorCompositions.install` before it opens an editor.
 */
interface EditorComposition {
  /** The workbenches, object kinds and input handlers of an editor host. */
  function defaultBundle():EditorPluginBundle;

  /** Loading and materializing the projects of the composition. */
  function projects():ProjectLibrary;

  /** The simulation the shell builds, steps and presents its documents with. */
  function shellSimulation(plugins:EditorPluginBundle, backgroundPacing:Bool):ShellSimulation;

  /** A document owned by the setup script `reference`, with any saved overrides. */
  function scriptedDocument(reference:String, record:Null<ScriptOwnershipRecord>,
      document:Null<EditorDocument>):ScriptedDocument;

  function setupScripts():Array<String>;

  /** Attaches the jobs that a generated project carries. */
  function attachGeneratedJobs(session:DocumentSessionSurface, generated:GeneratedScene):Void;

  function hasProjectVariants(session:DocumentSessionSurface):Bool;

  /** Opens a saved worker example and steps or starts its simulation. */
  function enableWorkerDemo(host:LaunchHost, advanceTicks:Int, realtime:Bool, document:String):Void;
}
