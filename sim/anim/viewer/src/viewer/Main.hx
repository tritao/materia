package viewer;

import haxeon.ui.host.UiHost;
import haxeon.ui.host.UiHostOptions;

/** `animation-viewer <file.glb> [--clip=<name>]`: plays an animated glTF's clips for looking at. */
class Main {
  public static function main():Void {
    var path:Null<String> = null;
    var clip:Null<String> = null;
    for (arg in std.process.Environment.arguments()) {
      if (arg.startsWith("--clip=")) clip = arg.removePrefix("--clip=");
      else path = arg;
    }
    if (path == null) {
      println("usage: animation-viewer <file.glb> [--clip=<name>]");
      std.process.Environment.exit(2);
      return;
    }
    final options = UiHostOptions();
    options.title = "Animation viewer";
    var app:Null<ViewerApp> = null;
    options.continuousFrames = () -> {
      final active = app;
      return active != null && active.playing;
    };
    final file:String = path;
    UiHost.run(context -> {
      final created = ViewerApp(context, file, clip);
      app = created;
      return created;
    }, options);
  }
}
