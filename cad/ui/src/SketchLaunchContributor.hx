package materia.cad.ui;

import materia.cad.ui.CadFeatureEditing.CadSceneSurfaces;
import app.core.ui.LaunchContributor;
import app.core.ui.LaunchContributor.LaunchHost;

/** Launch contributor handling `--sketch-demo` and `--sketch-demo=<mode>` startup flags. */
class SketchLaunchContributor implements LaunchContributor {
  public static inline final ID = "materia.cad.sketch-demo";

  public function new() {}

  public function id():String return ID;

  public function ownsArgument(arg:String):Bool
    return arg == "--sketch-demo" || arg.startsWith("--sketch-demo=");

  public function usageSummary():String return "[--sketch-demo]";

  public function applyLaunchArgs(args:Array<String>, host:LaunchHost):Void {
    final cadScene = CadSceneSurfaces.of(host.editor().sceneSurface);
    for (arg in args) {
      if (arg == "--sketch-demo" || arg.startsWith("--sketch-demo=")) {
        if (cadScene == null
          || !SketchDemo.start(cadScene, arg.startsWith("--sketch-demo=") ? arg.removePrefix("--sketch-demo=") : "")) {
          throw "--sketch-demo could not start a sketch";
        }
      }
    }
    if (args.contains("--sketch-demo=slice")) host.editor().toggleSketchSlice();
  }
}
