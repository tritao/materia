package app.editor.viewport;

import app.editor.chrome.StyledBox;
import app.editor.machine.MissionStatusView;
import haxeon.ui.Length;
import haxeon.ui.Color;
import haxeon.ui.Insets;
import haxeon.ui.LayoutStyle.LayoutAlignmentX;
import haxeon.ui.LayoutStyle.LayoutAlignmentY;
import haxeon.ui.LayoutAxis;
import haxeon.ui.LayoutStyle.LayoutDirection;
import haxeon.ui.LayoutStyle.LayoutDistribution;
import haxeon.ui.LayoutStyle.LayoutPositioning;
import haxeon.ui.LayoutStyle;
import haxeon.ui.core.RenderNode.LayoutVisualKind;
import haxeon.ui.core.BuildContext;
import haxeon.ui.core.ViewRoot;
import haxeon.ui.core.Key;
import haxeon.ui.core.RenderNode;
import haxeon.ui.core.RootModifier;
import haxeon.ui.core.TextStyleOverride;
import haxeon.ui.core.UiEvent.UiEventKind;
import haxeon.ui.core.View;
import haxeon.ui.icons.IconName;
import haxeon.ui.settings.SettingsStore;
import haxeon.ui.style.StyleEnvironment.ScrollbarVisibility;
import haxeon.ui.widgets.Keyed;
import haxeon.ui.widgets.controls.Button;
import haxeon.ui.widgets.controls.Button.ButtonVariant;
import haxeon.ui.widgets.layout.Column;
import haxeon.ui.widgets.layout.Row;
import haxeon.ui.widgets.overlays.Tooltip;
import haxeon.ui.widgets.scroll.ScrollView;
import haxeon.ui.widgets.text.Text;
import std.json.JsonField;
import std.json.JsonObject;
import std.json.JsonValue;

/**
 * The viewport's scene controls (presentation, project selection, mission status) as one card that can be
 * collapsed to its header and dragged to a viewport corner. Corner and collapsed state live in the user's
 * settings file under the "sceneCard" state key.
 *
 * The state is a plain object, not Observable, because `setPlaying` writes it during a build. The input handlers
 * announce what they change through `SceneCardRevision` instead, which the card's build reads.
 */
class SceneCardModel {
  public static inline final TOP_LEFT:String = "top-left";
  public static inline final TOP_RIGHT:String = "top-right";
  public static inline final BOTTOM_LEFT:String = "bottom-left";
  public static inline final BOTTOM_RIGHT:String = "bottom-right";
  public static final CORNERS:Array<String> = [TOP_LEFT, TOP_RIGHT, BOTTOM_LEFT, BOTTOM_RIGHT];
  /** Gap between the card and the viewport edges, matching the view-angle control's inset. */
  public static inline final MARGIN:Float = 10.0;
  public static inline final STATE_KEY:String = "sceneCard";

  public private(set) var corner:String = BOTTOM_LEFT;
  /** What the user chose; Play overrides it temporarily without changing it. */
  public private(set) var userCollapsed:Bool = false;
  /** Corners that hold other controls; the view-angle button sits in the top-left. */
  public var blocked:Array<String> = [TOP_LEFT];
  public private(set) var playing:Bool = false;
  // While Play is on, null follows the user's choice; otherwise the card's state during Play.
  var playCollapsed:Null<Bool> = null;
  public var onPersist:Null<() -> Void> = null;
  // Drag state, in viewport coordinates of the card's top-left corner.
  public private(set) var dragging:Bool = false;
  public private(set) var dragX:Float = 0.0;
  public private(set) var dragY:Float = 0.0;
  /** Corner the card will snap to if released now. */
  public private(set) var snapCorner:String = BOTTOM_LEFT;

  public function new() {}

  public function collapsed():Bool return playCollapsed ?? userCollapsed;

  /** The chevron: the user's choice while idle, a temporary choice while Play holds the card collapsed. */
  public function toggleCollapsed():Void {
    var next = !collapsed();
    if (playing) {
      playCollapsed = next;
    }
    else {
      userCollapsed = next;
      persist();
    }
  }

  /** Play collapses the card; pause or stop brings back what it was. */
  public function setPlaying(value:Bool):Void {
    if (value == playing) return;
    playing = value;
    playCollapsed = value ? true : null;
  }

  public function setCorner(value:String):Void {
    if (!CORNERS.contains(value) || value == corner) return;
    corner = value;
    persist();
  }

  public static function isLeft(corner:String):Bool return corner == TOP_LEFT || corner == BOTTOM_LEFT;
  public static function isTop(corner:String):Bool return corner == TOP_LEFT || corner == TOP_RIGHT;

  /** Top-left position of a card of the given size resting in the corner of a viewport. */
  public static function restingPosition(corner:String,
      viewWidth:Float,
      viewHeight:Float,
      cardWidth:Float,
      cardHeight:Float):{
        x:Float,
        y:Float
      } {
    return {
      x: isLeft(corner) ? MARGIN : Math.max(MARGIN, viewWidth - cardWidth - MARGIN),
      y: isTop(corner) ? MARGIN : Math.max(MARGIN, viewHeight - cardHeight - MARGIN)
    };
  }

  /** The unblocked corner nearest to a point; the nearest blocked ones are skipped in order. */
  public static function nearestCorner(x:Float,
      y:Float,
      viewWidth:Float,
      viewHeight:Float,
      blocked:Array<String>):String {
    var ranked = CORNERS.copy();
    function distance(corner:String):Float {
      var dx = x - (isLeft(corner) ? 0.0 : viewWidth), dy = y - (isTop(corner) ? 0.0 : viewHeight);
      return dx * dx + dy * dy;
    }
    ranked.sort((a, b) -> {
      var d = distance(a) - distance(b);
      return d < 0 ? -1 : d > 0 ? 1 : 0;
    });
    for (corner in ranked) {
      if (!blocked.contains(corner)) return corner;
    }
    return ranked[0];
  }

  /** Starts following the pointer; the card keeps the position it was grabbed at. */
  public function beginDrag(x:Float, y:Float, viewWidth:Float, viewHeight:Float, cardWidth:Float,
      cardHeight:Float):Void {
    dragging = true;
    moveDrag(x, y, viewWidth, viewHeight, cardWidth, cardHeight);
  }

  /** `x` and `y` are the card's top-left corner in the viewport's coordinates. */
  public function moveDrag(x:Float, y:Float, viewWidth:Float, viewHeight:Float, cardWidth:Float,
      cardHeight:Float):Void {
    dragX = Math.max(0.0, Math.min(Math.max(0.0, viewWidth - cardWidth), x));
    dragY = Math.max(0.0, Math.min(Math.max(0.0, viewHeight - cardHeight), y));
    snapCorner = nearestCorner(dragX + cardWidth * 0.5, dragY + cardHeight * 0.5, viewWidth, viewHeight, blocked);
  }

  /** Releases the card into the nearest free corner. */
  public function endDrag():Void {
    if (!dragging) return;
    dragging = false;
    setCorner(snapCorner);
  }

  public function cancelDrag():Void dragging = false;

  public function toState():JsonValue
    return JsonValue.Object(JsonObject.of([
      new JsonField("corner", JsonValue.Text(corner)),
      new JsonField("collapsed", JsonValue.Bool(userCollapsed))
    ]));

  /** Restores saved state; anything unusable keeps the defaults. */
  public function load(state:Null<JsonValue>):Void {
    var fields = state?.asObject();
    if (fields == null) return;
    var savedCorner = fields.string("corner");
    if (savedCorner != null && CORNERS.contains(savedCorner)
      && !blocked.contains(savedCorner)) {
      corner = savedCorner;
    }
    var savedCollapsed = fields.bool("collapsed");
    if (savedCollapsed != null) userCollapsed = savedCollapsed;
  }

  function persist():Void if (onPersist != null) onPersist();
}

/** Counts the changes input made to a card, so that the frame after one builds the card again. */
private class SceneCardRevision implements Observable {
  public var count = 0;

  public function new() {}
}

/** Card view plus the glue to the settings store. */
class SceneControlsCard {
  public final model:SceneCardModel = new SceneCardModel();
  final headerClicks = new DoubleClicks();
  @:allow(app.editor.viewport.SceneCardLayer) var cardWidth:Float = 300.0;
  @:allow(app.editor.viewport.SceneCardLayer) var cardHeight:Float = 40.0;
  @:allow(app.editor.viewport.SceneCardLayer) var viewWidth:Float = 0.0;
  @:allow(app.editor.viewport.SceneCardLayer) var viewHeight:Float = 0.0;
  /** The height layout last gave the card's layer, which bounds an expanded card; 0 before the first layout. */
  @:allow(app.editor.viewport.SceneCardLayer) var layerHeight:Float = 0.0;
  // Nodes of the latest build, read by pointer handlers for bounds; not tracked state.
  @:allow(app.editor.viewport.SceneCardLayer, app.editor.viewport.DragRegion) var layerNode:Null<ViewRoot> = null;
  @:allow(app.editor.viewport.SceneCardLayer, app.editor.viewport.DragRegion) var cardNode:Null<ViewRoot> = null;
  var grabX:Float = 0.0;
  var grabY:Float = 0.0;
  var downX:Float = 0.0;
  var downY:Float = 0.0;
  var pressed:Bool = false;
  var pressPointer:Int = -1;
  @:allow(app.editor.viewport.SceneCardLayer) final revision = new SceneCardRevision();
  var invalidate:() -> Void = () -> {};

  public function new() {}

  /** Restores the saved card state and writes later changes back to the same store. */
  public function attach(store:SettingsStore):Void {
    model.load(store.getState(SceneCardModel.STATE_KEY));
    model.onPersist = () -> store.setState(SceneCardModel.STATE_KEY, model.toState());
  }

  /** "Assembled · Machine": the current assembly view and the selected configuration. */
  public static function summary(viewLabel:Null<String>, variantLabel:Null<String>):String {
    var parts = [for (part in [viewLabel, variantLabel]) if (part != null && part != "") part];
    return parts.length == 0 ? "Scene" : parts.join(" · ");
  }

  /** Label of the selected variant, or null; an empty match must not be indexed in this runtime. */
  public static function variantLabel(variants:Array<projectkit.scene.ProjectVariants.ProjectVariant>,
      selected:Null<String>):Null<String> {
    for (variant in variants) {
      if (variant.id == selected) return variant.label;
    }
    return null;
  }

  /** The viewport-sized layer holding the card; `controls` are the scene-control cards in stacking order. */
  public function layer(controls:Array<Keyed>,
      summaryText:String,
      playing:Bool,
      availableWidth:Float,
      invalidate:() -> Void,
      tokens:haxeon.ui.theme.ThemeTokens):View {
    model.setPlaying(playing);
    this.invalidate = invalidate;
    return new SceneCardLayer(this, controls, summaryText, availableWidth, tokens);
  }

  @:allow(app.editor.viewport.SceneCardLayer)
  @:allow(app.editor.viewport.DragRegion) function press(x:Float, y:Float, pointerId:Int, cardOriginX:Float,
      cardOriginY:Float):Void {
    pressed = true;
    pressPointer = pointerId;
    downX = x;
    downY = y;
    grabX = x - cardOriginX;
    grabY = y - cardOriginY;
  }

  @:allow(app.editor.viewport.SceneCardLayer)
  @:allow(app.editor.viewport.DragRegion) function move(x:Float, y:Float, pointerId:Int, layerX:Float, layerY:Float,
      w:Float,
      h:Float):Bool {
    if (!pressed || pointerId != pressPointer) return false;
    var dx = x - downX, dy = y - downY;
    if (!model.dragging && dx * dx + dy * dy < 36.0) return false;
    viewWidth = w;
    viewHeight = h;
    var args = [x - grabX - layerX, y - grabY - layerY];
    if (!model.dragging) model.beginDrag(args[0], args[1], w, h, cardWidth, cardHeight);
    else model.moveDrag(args[0], args[1], w, h, cardWidth, cardHeight);
    changed();
    return true;
  }

  /** Returns true when the release ended a drag. */
  @:allow(app.editor.viewport.SceneCardLayer)
  @:allow(app.editor.viewport.DragRegion) function release(pointerId:Int, canceled:Bool,
      event:haxeon.ui.core.UiEvent):Bool {
    if (!pressed || pointerId != pressPointer) return false;
    pressed = false;
    var wasDragging = model.dragging;
    if (canceled) model.cancelDrag();
    else if (wasDragging) model.endDrag();
    else if (headerClicks.complete(event)) model.toggleCollapsed();
    changed();
    return wasDragging;
  }

  function changed():Void {
    revision.count++;
    invalidate();
  }

  @:allow(app.editor.viewport.SceneCardLayer)
  function toggle():Void {
    model.toggleCollapsed();
    changed();
  }

  @:allow(app.editor.viewport.SceneCardLayer)
  function measured(w:Float, h:Float):Void {
    cardWidth = w;
    cardHeight = h;
  }
}

private struct SceneCardLayer implements View {
  final owner:SceneControlsCard;
  final controls:Array<Keyed>;
  final summaryText:String;
  final availableWidth:Float;
  final tokens:haxeon.ui.theme.ThemeTokens;

  public function new(owner:SceneControlsCard,
      controls:Array<Keyed>,
      summaryText:String,
      availableWidth:Float,
      tokens:haxeon.ui.theme.ThemeTokens) {
    this.owner = owner;
    this.controls = controls;
    this.summaryText = summaryText;
    this.availableWidth = availableWidth;
    this.tokens = tokens;
  }

  public function build(context:BuildContext):ViewRoot {
    _ = owner.revision.count;
    var model = owner.model;
    var collapsed = model.collapsed();
    var corner = model.corner;
    var layerStyle = new LayoutStyle {
      width = LayoutAxis.grow(),
      height = LayoutAxis.grow(),
      direction = LayoutDirection.TopToBottom
    };
    var margin = SceneCardModel.MARGIN;
    layerStyle.padding = new Insets(margin, margin, margin, margin);
    layerStyle.childAlignX = SceneCardModel.isLeft(corner) ? LayoutAlignmentX.Start : LayoutAlignmentX.End;
    layerStyle.childDistribution = SceneCardModel.isTop(corner) ? LayoutDistribution.Start : LayoutDistribution.End;
    var layer = new RenderNode(context.id("scene-card-layer"), LayoutVisualKind.Box, layerStyle);
    layer.hitTestSelf = false;
    layer.onResolved(placed -> owner.layerHeight = placed.height);

    var cardStyle = new LayoutStyle {
      direction = LayoutDirection.TopToBottom,
      childGap = 6,
      padding = new Insets(8, 6, collapsed ? 8 : 4, collapsed ? 6 : 8),
      background = tokens.surfaceRaised
    };
    var radius = 8.0;
    cardStyle.radius = haxeon.ui.CornerRadii.all(radius);
    // A collapsed card keeps saying how the mission is going while it runs.
    var headline:Null<View> = null;
    if (collapsed && model.playing) {
      for (control in controls) {
        var found = MissionStatusView.headline(control.view.view);
        if (found != null) headline = found;
      }
    }
    if (!collapsed || headline != null) {
      cardStyle.width = LayoutAxis.fixed(Math.max(120.0,
        Math.min(300.0, (availableWidth > 0 ? availableWidth : 400.0) - 20.0)));
    } else {
      cardStyle.width = LayoutAxis.fit(0,
        Math.max(120.0, Math.min(300.0, (availableWidth > 0 ? availableWidth : 400.0) - 20.0)));
    }
    var rows:Array<Keyed> = [new Keyed("header", header(collapsed))];
    if (!collapsed) {
      var body = new LayoutStyle {width = LayoutAxis.grow(), childGap = 8};
      // Keeps the controls clear of the scrollbar.
      body.padding = new Insets(0, 0, 12, 0);
      // In a short viewport the body scrolls, so the header and the last control both stay in reach.
      var room = (owner.layerHeight > 0 ? owner.layerHeight : context.viewportHeight) - 2 * margin - 60.0;
      var bodyViewport = new LayoutStyle {width = LayoutAxis.grow(),
        height = LayoutAxis.fit(0.0, Math.max(80.0, room))};
      // The scrollbar shows without hovering: it is all that tells of the controls below the card's edge.
      rows.push(new Keyed("body",
        new ScrollView(new Column(controls, body), bodyViewport, label: "Scene controls",
        scrollbarVisibility: ScrollbarVisibility.Always)));
    } else if (headline != null) rows.push(new Keyed("mission", headline));
    if (model.dragging) {
      cardStyle.positioning = LayoutPositioning.Absolute;
      cardStyle.positionX = model.dragX;
      cardStyle.positionY = model.dragY;
      cardStyle.zIndex = 5;
    }
    var placedCard:Null<ViewRoot> = null;
    var card = new RootModifier().onResolved(_ -> {
      var placed = placedCard;
      if (placed == null) return;
      var bounds = placed.globalBounds();
      owner.measured(bounds.width, bounds.height);
    }).modify(new Column(rows, cardStyle));
    var cardNode = context.buildKeyed(new Key("card"), card);
    placedCard = cardNode;
    layer.add(cardNode);
    if (model.dragging) {
      // Where the card will land if released now.
      var landing = SceneCardModel.restingPosition(model.snapCorner,
        owner.viewWidth,
        owner.viewHeight,
        owner.cardWidth,
        owner.cardHeight);
      var accent = tokens.accent;
      var hint = new StyledBox(LayoutAxis.fixed(owner.cardWidth), LayoutAxis.fixed(owner.cardHeight),
        Color.rgba(accent.red, accent.green, accent.blue, 0.28), radius, landing.x, landing.y, 4, false);
      layer.add(context.buildKeyed(new Key("snap"), hint));
    }
    owner.layerNode = layer;
    owner.cardNode = cardNode;
    return layer;
  }

  function header(collapsed:Bool):View {
    var textRow = new LayoutStyle {
      width = collapsed ? LayoutAxis.fit() : LayoutAxis.grow(),
      childAlignY = LayoutAlignmentY.Center,
      childGap = 8
    };
    var grip = gripDots();
    var label = new Text(summaryText, null, tokens.textPrimary, TextStyleOverride.text(Length.px(12.0)));
    var region = new DragRegion(owner, new Row([
      new Keyed("grip", grip),
      new Keyed("summary", label)
    ], textRow));
    var hint = collapsed ? "Expand scene controls" : "Collapse scene controls";
    var chevron = new Button("", null, owner.toggle, null, ButtonVariant.Navigation, null, null,
      collapsed ? IconName.ChevronRight : IconName.ChevronDown, null, null, null, null, null, Length.px(14.0), hint);
    var tip = new Tooltip(chevron, new Text(hint + " (double-click the header)"), -120.0, 30.0);
    var style = new LayoutStyle {
      width = collapsed ? LayoutAxis.fit() : LayoutAxis.grow(),
      direction = LayoutDirection.LeftToRight,
      childAlignY = LayoutAlignmentY.Center,
      childGap = 4
    };
    return new Row([new Keyed("region", region), new Keyed("toggle", tip)], style);
  }

  function gripDots():View {
    var style = new LayoutStyle();
    style.childGap = 3;
    var rows:Array<Keyed> = [];
    for (r in 0...3) {
      var rowStyle = new LayoutStyle();
      rowStyle.childGap = 3;
      var dots:Array<Keyed> = [];
      for (c in 0...2) {
        var dot = new StyledBox(LayoutAxis.fixed(3.0), LayoutAxis.fixed(3.0), tokens.textSecondary, 1.5);
        dots.push(new Keyed("d" + c, dot));
      }
      rows.push(new Keyed("r" + r, new Row(dots, rowStyle)));
    }
    return new Column(rows, style);
  }
}

/** The part of the header that drags the card and toggles it on double-click. */
private struct DragRegion implements View {
  final owner:SceneControlsCard;
  final content:View;

  public function new(owner:SceneControlsCard, content:View) {
    this.owner = owner;
    this.content = content;
  }

  public function build(context:BuildContext):ViewRoot {
    // The layer and card are found from the region at event time, never captured as tracked state.
    return new RootModifier().on(UiEventKind.PointerDown, event -> {
      if (event.button != 0) return;
      var card = owner.cardNode;
      if (card == null || card.resolved == null) return;
      var bounds = card.globalBounds();
      owner.press(event.x, event.y, event.pointerId, bounds.x, bounds.y);
      event.capturePointer(false);
    }).on(UiEventKind.PointerMove, event -> {
      var layer = owner.layerNode;
      if (layer == null || layer.resolved == null) return;
      var bounds = layer.globalBounds();
      if (owner.move(event.x, event.y, event.pointerId, bounds.x, bounds.y, bounds.width, bounds.height))
        event.preventDefault();
    }).on(UiEventKind.PointerUp, event -> {
      if (owner.release(event.pointerId, false, event)) event.preventDefault();
      event.releasePointer();
    }).on(UiEventKind.PointerCancel, event -> {
      owner.release(event.pointerId, true, event);
      event.releasePointer();
    }).modify(content).build(context);
  }
}

/** Primary-button clicks on one target, and whether the latest made a double click: within 0.5 s and 5 px of the last. */
private class DoubleClicks {
  var previousTime = -1.0;
  var previousX = 0.0;
  var previousY = 0.0;

  public function new() {}

  public function complete(event:haxeon.ui.core.UiEvent):Bool {
    var now = event.timestamp >= 0 ? event.timestamp : haxeon.platform.app.PlatformClock.now();
    var dx = event.x - previousX, dy = event.y - previousY;
    var double = event.button == 0 && previousTime >= 0 && now >= previousTime && now - previousTime <= 0.5
      && dx * dx + dy * dy <= 25;
    // A double click starts no new sequence, so a third click is a single one again.
    previousTime = double || event.button != 0 ? -1.0 : now;
    previousX = event.x;
    previousY = event.y;
    return double;
  }
}
