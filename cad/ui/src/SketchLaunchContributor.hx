package materia.cad.ui;

import app.core.ui.LaunchContributor;
import app.core.ui.LaunchContributor.LaunchHost;
import materia.cad.ui.HxonPartProject.CadPartSceneSurface;

/** Launch contributor handling `--sketch-demo` and `--sketch-demo=<mode>` startup flags. */
class SketchLaunchContributor implements LaunchContributor {
  public static inline final ID = "cadkit.sketch-demo";

  public function new() {}

  public function id():String return ID;

  public function ownsArgument(arg:String):Bool
    return arg == "--sketch-demo" || arg.startsWith("--sketch-demo=");

  public function usageSummary():String return "[--sketch-demo]";

  public function applyLaunchArgs(args:Array<String>, host:LaunchHost):Void {
    final cadScene = host.editor().sceneSurface as? CadPartSceneSurface;
    for (arg in args) {
      if (arg == "--sketch-demo" || arg.startsWith("--sketch-demo=")) {
        if (cadScene == null
          || !SketchDemo.start(cadScene, arg.startsWith("--sketch-demo=") ? arg.removePrefix("--sketch-demo=") : "")) {
          throw "--sketch-demo could not start a sketch";
        }
      }
    }
    if (args.contains("--sketch-demo=slice")) host.toggleSketchSlice();
  }
}
