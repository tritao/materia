package viewer;

import haxeon.ui.Insets;
import haxeon.ui.LayoutAxis;
import haxeon.ui.LayoutFrame;
import haxeon.ui.LayoutStyle;
import haxeon.ui.Length;
import haxeon.ui.core.RenderNode;
import haxeon.ui.core.TextStyleOverride;
import haxeon.ui.core.UiContext;
import haxeon.ui.core.View;
import haxeon.ui.host.UiApplication;
import haxeon.ui.host.UiApplication.UiDiagnosticsProvider;
import haxeon.ui.host.UiHostContext.DesktopUiHostContext;
import haxeon.ui.theme.Theme;
import haxeon.ui.widgets.Keyed;
import haxeon.ui.widgets.collections.ListView;
import haxeon.ui.widgets.collections.ListView.ListController;
import haxeon.ui.widgets.controls.Button;
import haxeon.ui.widgets.controls.Slider;
import haxeon.ui.widgets.layout.Column;
import haxeon.ui.widgets.layout.Row;
import haxeon.ui.widgets.layout.Spacer;
import haxeon.ui.widgets.text.Text;
import std.json.JsonField;
import std.json.JsonObject;
import std.json.JsonValue;

/** A clip list, a 3D view of the animated model, and a timeline with transport buttons. */
class ViewerApp implements UiApplication implements UiDiagnosticsProvider implements std.Disposable {
  static inline var FRAME:Float = 1.0 / 30.0;
  static inline var LIST_WIDTH:Float = 340.0;
  final ui:UiContext;
  final theme:Theme = Theme.dark();
  final host:DesktopUiHostContext;
  final path:String;
  final source:ModelSource;
  final viewport:SceneViewport;
  final clipList:ClipList;
  final listController:ListController = new ListController();
  var pendingScrollTo:Int = -1;
  var clip:Int = 0;
  var time:Float = 0.0;
  var lastTime:Float = -1.0;
  public var playing(default, null):Bool = true;
  var looping:Bool = true;

  public function new(host:DesktopUiHostContext, path:String, ?clipName:String) {
    this.host = host;
    this.path = path;
    ui = new UiContext(null, host.fonts, theme);
    source = new ModelSource(path);
    if (clipName != null) {
      var found = source.names.indexOf(clipName);
      if (found < 0) println('$path has no clip "$clipName"; showing "${source.names[0]}"');
      else clip = found;
    }
    var grown = new LayoutStyle();
    grown.width = LayoutAxis.stretch();
    grown.height = LayoutAxis.grow(200.0);
    grown.clipToParent = true;
    viewport = new SceneViewport("viewport", source, host, grown);
    var box = source.bounds();
    if (box != null) viewport.frame(box[0], box[1], box[2], box[3], box[4], box[5]);
    clipList = new ClipList(source.names, source.durations);
    if (clip > 0) pendingScrollTo = clip;
    source.pose(clip, time);
    println('viewing ${source.names.length} clips of $path');
  }

  public function context():UiContext return ui;

  public function diagnosticState():JsonValue return JsonValue.Object(JsonObject.of([
    new JsonField("clip", JsonValue.Text(source.names[clip])),
    new JsonField("time", JsonValue.Number(time)),
    new JsonField("playing", JsonValue.Bool(playing))
  ]));

  public function dispose():Void {
    viewport.dispose();
    source.dispose();
  }

  function duration():Float return source.durations[clip];

  function select(index:Int):Void {
    if (index < 0 || index >= source.names.length || index == clip) return;
    clip = index;
    time = 0.0;
    source.pose(clip, time);
    host.requestFrame();
  }

  function seek(seconds:Float):Void {
    time = Math.max(0.0, Math.min(seconds, duration()));
    source.pose(clip, time);
    host.requestFrame();
  }

  function togglePlaying():Void {
    if (!playing && !looping && time >= duration()) time = 0.0;
    playing = !playing;
    host.requestFrame();
  }

  function step(frames:Int):Void {
    playing = false;
    var length = duration();
    var next = time + frames * FRAME;
    if (looping && length > 0.0) next = next - Math.floor(next / length) * length;
    seek(next);
  }

  /** Runs the clip by the wall clock, once per frame. */
  function advance():Void {
    var now = std.time.Clock.unixTime();
    var elapsed = lastTime < 0.0 ? 0.0 : Math.min(now - lastTime, 0.1);
    lastTime = now;
    if (!playing) return;
    var length = duration();
    time += elapsed;
    if (time >= length) {
      if (looping && length > 0.0) time = time - Math.floor(time / length) * length;
      else {
        time = length;
        playing = false;
      }
    }
    source.pose(clip, time);
  }

  public function submit(frame:LayoutFrame):RenderNode {
    advance();
    viewport.invalidateIfChanged();
    var node = ui.submit(view(), frame);
    if (pendingScrollTo >= 0) {
      var target = pendingScrollTo;
      pendingScrollTo = -1;
      listController.scrollTo(target);
    }
    return node;
  }

  function view():View {
    var side = new LayoutStyle();
    side.width = LayoutAxis.fixed(LIST_WIDTH);
    side.height = LayoutAxis.grow();
    side.padding = new Insets(12.0, 12.0, 12.0, 12.0);
    side.childGap = 8.0;
    side.background = theme.tokens.surface;
    var fill = new LayoutStyle();
    fill.width = LayoutAxis.grow();
    fill.height = LayoutAxis.grow();
    var main = new LayoutStyle();
    main.width = LayoutAxis.grow();
    main.height = LayoutAxis.grow();
    main.childGap = 0.0;
    var root = new LayoutStyle();
    root.width = LayoutAxis.grow();
    root.height = LayoutAxis.grow();
    var list = new ListView(clipList, fill, null, 400.0, clip, index -> select(index), listController:);
    var panel = new Column([
      new Keyed("heading", new Text("ANIMATIONS · " + source.names.length + " CLIPS", null, theme.tokens.textSecondary,
        TextStyleOverride.text(Length.px(11.0), Length.px(0.8)))),
      new Keyed("file", new Text(path, null, theme.tokens.textSecondary)),
      new Keyed("clips", list)
    ], side);
    var column = new Column([
      new Keyed("viewport", viewport),
      new Keyed("controls", controls())
    ], main);
    return new Row([new Keyed("panel", panel), new Keyed("main", column)], root);
  }

  function controls():View {
    var style = new LayoutStyle();
    style.width = LayoutAxis.grow();
    style.padding = new Insets(12.0, 12.0, 12.0, 12.0);
    style.childGap = 8.0;
    style.background = theme.tokens.surface;
    var buttons = new LayoutStyle();
    buttons.width = LayoutAxis.grow();
    buttons.childGap = 6.0;
    var seconds = Math.max(duration(), 0.01);
    var wide = new LayoutStyle();
    wide.width = LayoutAxis.stretch();
    wide.height = LayoutAxis.fixed(32.0);
    var timeline = new Slider("Animation time", Math.min(time, seconds), 0.0, seconds, 0.001, value -> {
      playing = false;
      seek(value);
    }, wide);
    var formatSeconds = (value:Float) -> '${Math.round(value * 100.0) / 100.0}';
    return new Column([new Keyed("now",
      new Text(source.names[clip] + "  ·  " + formatSeconds(time) + " / " + formatSeconds(duration()) + " s")),
      new Keyed("timeline", timeline),
      new Keyed("buttons",
      new Row([new Keyed("play", new Button(playing ? "Pause" : "Play", onClick: () -> togglePlaying())),
      new Keyed("back", new Button("-1 frame", onClick: () -> step(-1))),
      new Keyed("forward", new Button("+1 frame", onClick: () -> step(1))),
      new Keyed("gap", new Spacer(LayoutAxis.grow(), LayoutAxis.fixed(1.0))),
      new Keyed("loop", new Button(looping ? "Loop: on" : "Loop: off", onClick: () -> {
        looping = !looping;
        host.requestFrame();
      }, selected: looping))], buttons))], style);
  }
}
