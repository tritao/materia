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
  static inline final FRAME:Float = 1.0 / 30.0;
  static inline final LIST_WIDTH:Float = 340.0;
  final ui:UiContext;
  final theme:Theme = Theme.dark();
  final source:ModelSource;
  final viewport:SceneViewport;
  final clipList:ClipList;
  final listController:ListController = ListController();
  var pendingScrollTo:Int = -1;
  var clip:Int = 0;
  var time:Float = 0.0;
  var lastTime:Float = -1.0;
  public private(set) var playing:Bool = true;
  var looping:Bool = true;

  public function new(final host:DesktopUiHostContext, final path:String, ?clipName:String) {
    ui = UiContext(null, host.fonts, theme);
    source = ModelSource(path);
    if (clipName != null) {
      final found = source.names.indexOf(clipName);
      if (found < 0) println('$path has no clip "$clipName"; showing "${source.names[0]}"');
      else clip = found;
    }
    final grown = LayoutStyle {width = LayoutAxis.stretch(), height = LayoutAxis.grow(200.0), clipToParent = true};
    viewport = SceneViewport("viewport", source, host, grown);
    final box = source.bounds();
    if (box != null) viewport.frame(box[0], box[1], box[2], box[3], box[4], box[5]);
    clipList = ClipList(source.names, source.durations);
    if (clip > 0) pendingScrollTo = clip;
    source.pose(clip, time);
    println('viewing ${source.names.length} clips of $path');
  }

  public function context():UiContext return ui;

  public function diagnosticState():JsonValue return JsonValue.Object(JsonObject.of([
    JsonField("clip", JsonValue.Text(source.names[clip])),
    JsonField("time", JsonValue.Number(time)),
    JsonField("playing", JsonValue.Bool(playing))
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
    final length = duration();
    var next = time + frames * FRAME;
    if (looping && length > 0.0) next = next - Math.floor(next / length) * length;
    seek(next);
  }

  /** Runs the clip by the wall clock, once per frame. */
  function advance():Void {
    final now = std.time.Clock.unixTime();
    final elapsed = lastTime < 0.0 ? 0.0 : Math.min(now - lastTime, 0.1);
    lastTime = now;
    if (!playing) return;
    final length = duration();
    time += elapsed;
    if (time >= length) {
      if (looping && length > 0.0) {
        time = time - Math.floor(time / length) * length;
      }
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
    final node = ui.submit(view(), frame);
    if (pendingScrollTo >= 0) {
      final target = pendingScrollTo;
      pendingScrollTo = -1;
      listController.scrollTo(target);
    }
    return node;
  }

  function view():View {
    final side = LayoutStyle {
      width = LayoutAxis.fixed(LIST_WIDTH),
      height = LayoutAxis.grow(),
      padding = Insets(12.0, 12.0, 12.0, 12.0),
      childGap = 8.0,
      background = theme.tokens.surface
    };
    final fill = LayoutStyle {width = LayoutAxis.grow(), height = LayoutAxis.grow()};
    final main = LayoutStyle {width = LayoutAxis.grow(), height = LayoutAxis.grow(), childGap = 0.0};
    final root = LayoutStyle {width = LayoutAxis.grow(), height = LayoutAxis.grow()};
    final list = ListView(clipList, fill, null, 400.0, clip, index -> select(index), listController:);
    final panel = Column([
      Keyed("heading", Text("ANIMATIONS · " + source.names.length + " CLIPS", null, theme.tokens.textSecondary,
        TextStyleOverride.text(Length.px(11.0), Length.px(0.8)))),
      Keyed("file", Text(path, null, theme.tokens.textSecondary)),
      Keyed("clips", list)
    ], side);
    final column = Column([
      Keyed("viewport", viewport.view()),
      Keyed("controls", controls())
    ], main);
    return Row([Keyed("panel", panel), Keyed("main", column)], root);
  }

  function controls():View {
    final style = LayoutStyle {
      width = LayoutAxis.grow(),
      padding = Insets(12.0, 12.0, 12.0, 12.0),
      childGap = 8.0,
      background = theme.tokens.surface
    };
    final buttons = LayoutStyle {width = LayoutAxis.grow(), childGap = 6.0};
    final seconds = Math.max(duration(), 0.01);
    final wide = LayoutStyle {width = LayoutAxis.stretch(), height = LayoutAxis.fixed(32.0)};
    final timeline = Slider("Animation time", Math.min(time, seconds), 0.0, seconds, 0.001, value -> {
      playing = false;
      seek(value);
    }, wide);
    final formatSeconds = (value:Float) -> '${value.roundTo(2)}';
    return Column([Keyed("now",
      Text(source.names[clip] + "  ·  " + formatSeconds(time) + " / " + formatSeconds(duration()) + " s")),
      Keyed("timeline", timeline),
      Keyed("buttons",
      Row([Keyed("play", Button(playing ? "Pause" : "Play", onClick: () -> togglePlaying())),
      Keyed("back", Button("-1 frame", onClick: () -> step(-1))),
      Keyed("forward", Button("+1 frame", onClick: () -> step(1))),
      Keyed("gap", Spacer(LayoutAxis.grow(), LayoutAxis.fixed(1.0))),
      Keyed("loop", Button(looping ? "Loop: on" : "Loop: off", onClick: () -> {
        looping = !looping;
        host.requestFrame();
      }, selected: looping))], buttons))], style);
  }
}
