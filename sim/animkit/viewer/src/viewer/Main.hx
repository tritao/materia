package viewer;

import haxeon.ui.host.UiHost;
import haxeon.ui.host.UiHostOptions;

/** `animation-viewer <file.glb> [--clip=<name>]`: plays an animated glTF's clips for looking at. */
class Main {
  public static function main():Void {
    var path:Null<String> = null;
    var clip:Null<String> = null;
    for (arg in std.process.Environment.arguments()) {
      if (arg.indexOf("--clip=") == 0) clip = arg.substr(7);
      else path = arg;
    }
    if (path == null) {
      println("usage: animation-viewer <file.glb> [--clip=<name>]");
      std.process.Environment.exit(2);
      return;
    }
    var options = new UiHostOptions();
    options.title = "Animation viewer";
    var app:Null<ViewerApp> = null;
    options.continuousFrames = () -> {
      var active = app;
      return active != null && active.playing;
    };
    var file:String = path;
    UiHost.run(context -> {
      var created = new ViewerApp(context, file, clip);
      app = created;
      return created;
    }, options);
  }
}
