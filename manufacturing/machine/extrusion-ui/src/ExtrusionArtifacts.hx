package materia.machine.extrusion.ui;

import app.headless.GeneratedAssemblyScene;
import app.headless.ProjectArtifactLoader;
import app.headless.ProjectContributors;
import materia.cad.modeling.CompiledAssembly;
import materia.project.SceneArtifactExtension.SceneArtifactValidation;
import std.bytes.Bytes;

/** A generated frame project, as the program's composition materializes it. */
typedef FrameScene = GeneratedAssemblyScene<CompiledAssembly>;

/**
 * The project composition that builds and checks frame artifacts. The program supplies it, so that extrusion framing
 * depends on none of the process domains a full composition covers.
 */
class ExtrusionArtifacts {
  public function new(public final contributors:ProjectContributors<CompiledAssembly>,
      final validation:SceneArtifactValidation) {}

  public function load(bytes:Bytes):FrameScene
    return ProjectArtifactLoader(contributors, validation).load(bytes);
}
