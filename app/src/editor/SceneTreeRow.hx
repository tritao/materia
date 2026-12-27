package app.editor;

import haxeon.ui.Insets;
import haxeon.ui.LayoutAxis;
import haxeon.ui.LayoutStyle;
import haxeon.ui.LayoutStyle.LayoutAlignmentY;
import haxeon.ui.LayoutStyle.LayoutDirection;
import haxeon.ui.Length;
import haxeon.ui.Path.PathBuilder;
import haxeon.ui.core.BuildContext;
import haxeon.ui.core.Component;
import haxeon.ui.core.Handler;
import haxeon.ui.core.NodeId;
import haxeon.ui.core.RenderNode;
import haxeon.ui.core.RenderNode.LayoutVisualKind;
import haxeon.ui.core.TextStyleOverride;
import haxeon.ui.core.UiEvent;
import haxeon.ui.core.UiEvent.UiEventKind;
import haxeon.ui.core.UiKey;
import haxeon.ui.core.View;
import haxeon.ui.core.ViewRoot;
import haxeon.ui.icons.IconData;
import haxeon.ui.icons.IconName;
import haxeon.ui.semantics.Semantics;
import haxeon.ui.semantics.Semantics.AccessibilityAction;
import haxeon.ui.semantics.Semantics.AccessibilityRole;
import haxeon.ui.semantics.Semantics.AccessibilityState;
import haxeon.ui.style.StyleClass;
import haxeon.ui.style.StyleIdentity;
import haxeon.ui.style.StyleState;
import haxeon.ui.style.StyleTarget;
import haxeon.ui.style.StyleType;
import haxeon.ui.widgets.Icon;
import haxeon.ui.widgets.Keyed;
import haxeon.ui.widgets.overlays.Tooltip;
import haxeon.ui.widgets.overlays.Tooltip.TooltipPlacement;
import haxeon.ui.widgets.text.MiddleEllipsisText;
import haxeon.ui.widgets.text.Text;

/**
 * Scene row presentation, including an independent, accessible visibility hit target. A row is a component: hover and focus
 * change only how it looks, so they run its body again and leave the tree that lists it as it was.
 */
struct SceneTreeRow implements Component implements Equatable {
  /** The kind of every scene row; the tree places each at its item's slot. */
  public static final Kind = new StyleType("scene-tree-row");
  /** The class the row's box is styled by, beside the row type it shares with layout rows. */
  public static final RowClass = new StyleClass("row");

  final key:String;
  final label:String;
  final icon:IconName;
  final detail:Null<String>;
  final visible:Bool;
  final ownVisible:Bool;
  final mixed:Bool;
  final toggle:Null<Handler<() -> Void>>;
  final isolate:Null<Handler<() -> Void>>;
  final actionLabel:Null<String>;
  public function new(key:String,
      label:String,
      icon:IconName,
      detail:Null<String>,
      visible:Bool,
      ownVisible:Bool,
      mixed:Bool,
      toggle:Null<() -> Void>,
      ?isolate:() -> Void,
      ?actionLabel:String) {
    this.key = key;
    this.label = label;
    this.icon = icon;
    this.detail = detail;
    this.visible = visible;
    this.ownVisible = ownVisible;
    this.mixed = mixed;
    this.toggle = toggle == null ? null : new Handler(toggle);
    this.isolate = isolate == null ? null : new Handler(isolate);
    this.actionLabel = actionLabel;
  }
  public function kind():StyleType
    return Kind;

  /** Equal rows look the same; their handlers call the newest description's callbacks. */
  public function equals(other:SceneTreeRow):Bool {
    return key == other.key && label == other.label && icon == other.icon && detail == other.detail
      && visible == other.visible
      && ownVisible == other.ownVisible && mixed == other.mixed && toggle == other.toggle
      && isolate == other.isolate && actionLabel == other.actionLabel;
  }

  public function body(context:BuildContext):ViewRoot
    return buildRow(context, context.rootId("row"));
  function buildRow(context:BuildContext, rowId:NodeId):RenderNode {
    var color = visible ? context.theme.tokens.textPrimary : context.theme.tokens.textSecondary;
    var text = new MiddleEllipsisText(label, false, TextStyleOverride.foreground(color));
    var tooltip = new Tooltip(text, new Text(detail ?? label), placement: TooltipPlacement.Right,
      fillAnchor: true, onlyWhenTruncated: detail == null);
    var style = new LayoutStyle {
      width = LayoutAxis.grow(),
      direction = LayoutDirection.LeftToRight,
      childAlignY = LayoutAlignmentY.Center,
      childGap = 6
    };
    // Keep the 24px eye target clear of the overlay scrollbar's hit area (24px, which widens the 12px strip inward
    // for touch, + 2px inset).
    style.padding = new Insets(0, 0, 26, 0);
    var children = [new Keyed("icon", new Icon(icon, Length.px(15), color)), new Keyed("label", tooltip)];
    // An equal description keeps this body: its Handler fields adopt the newest callbacks.
    var actionTarget = actionLabel ?? label;
    var action:Null<IsolateAction> = null;
    if (isolate != null) {
      final isolateHandler = isolate;
      action = new IsolateAction("Isolate " + actionTarget, rowId, () -> isolateHandler.call());
      var hint = new Tooltip(action, new Text("Isolate " + actionTarget), placement: TooltipPlacement.Right);
      children.push(new Keyed("isolate", hint));
    }
    if (toggle != null) {
      final toggleHandler = toggle;
      var hint = (ownVisible ? "Hide " : "Show ") + actionTarget + " (Space)";
      if (ownVisible && !visible) hint += " · Hidden by object, group or set visibility";
      else if (mixed) hint += " · Some descendants hidden";
      var hintView = new Tooltip(new VisibilityEye(hint, ownVisible, visible, mixed, () -> toggleHandler.call()),
        new Text(hint), placement: TooltipPlacement.Right);
      children.push(new Keyed("eye", hintView));
    }
    var rowKey = "item-row:" + key;
    var flags = context.interactionStates.get(rowId);
    var computed = context.resolveStyle(new StyleTarget(haxeon.ui.widgets.layout.Row.Kind, rowKey, [RowClass], flags),
      style);
    var node = context.createResolvedNode(rowId, LayoutVisualKind.Box, computed.toNodeStyle());
    node.setStyleIdentity(new StyleIdentity(haxeon.ui.widgets.layout.Row.Kind, rowKey, [RowClass]));
    node.states = flags;
    node.computedStyle = computed;
    for (child in children) node.add(context.withStyleParent(computed, () -> child.build(context)));
    var isolateAction = action;
    if (isolateAction != null) {
      final activeAction = isolateAction;
      // The glyph reads this row's hover while painting, so invalidate only that small display list.
      var repaint:(UiEvent) -> Void = event -> {
        if (event.target.equals(rowId)) activeAction.invalidatePaint();
      };
      node.on(UiEventKind.HoverEnter, repaint);
      node.on(UiEventKind.HoverLeave, repaint);
    }
    return node;
  }
}

/** Quiet row action: its target and keyboard semantics remain available while the glyph is hidden. */
private struct IsolateAction implements View {
  final label:String;
  final rowId:NodeId;
  var paintNode:Null<RenderNode> = null;
  final activate:() -> Void;
  public function new(label:String, rowId:NodeId, activate:() -> Void) {
    this.label = label;
    this.rowId = rowId;
    this.activate = activate;
  }
  public function invalidatePaint():Void {
    var current = paintNode;
    if (current != null) RenderNode.latest(current).invalidatePaint();
  }
  public function build(context:BuildContext):ViewRoot {
    var id = context.rootId("action");
    var result = (() -> {
      var flags = context.interactionStates.get(id);
      var focused = flags.contains(StyleState.Focused);
      var style = new LayoutStyle {width = LayoutAxis.fixed(24), height = LayoutAxis.fixed(24)};
      var node = context.createNode(id, LayoutVisualKind.Custom, style);
      node.states = flags;
      node.focusable = true;
      node.semantics = new Semantics(AccessibilityRole.Button, label:, states: AccessibilityState.Focusable,
        actions: AccessibilityAction.Activate);
      node.on(UiEventKind.PointerDown, event -> {
        if (event.button == 0) {
          context.requestFocus(id);
          event.stopPropagation();
        }
      });
      node.onActivate(event -> {
        event.preventDefault();
        event.stopPropagation();
        activate();
      });
      var color = context.theme.tokens.textSecondary;
      var focusColor = context.theme.tokens.focusRing;
      node.onPaint((canvas, _) -> {
        var shown = focused || context.interactionStates.get(rowId).contains(StyleState.Hovered);
        if (focused) {
          canvas.strokeTransient(new PathBuilder().roundRect(0.75, 0.75, 22.5, 22.5, 4).build(), focusColor,
            1.5);
        }
        if (shown) {
          canvas.withState(target -> {
            target.translate(5, 5);
            target.scale(14 / 24, 14 / 24);
            target.strokeTransient(IconData.build(IconName.Inspect), color, 2.0,
              haxeon.ui.Canvas.LineCap.Round, haxeon.ui.Canvas.LineJoin.Round);
          });
        }
      });
      return node;
    })();
    paintNode = result;
    return result;
  }
}

private struct VisibilityEye implements View {
  final label:String;
  final open:Bool;
  final effective:Bool;
  final mixed:Bool;
  final toggle:() -> Void;
  public function new(label:String, open:Bool, effective:Bool, mixed:Bool, toggle:() -> Void) {
    this.label = label;
    this.open = open;
    this.effective = effective;
    this.mixed = mixed;
    this.toggle = toggle;
  }
  public function build(context:BuildContext):ViewRoot {
    var style = new LayoutStyle {width = LayoutAxis.fixed(24), height = LayoutAxis.fixed(24)};
    var node = context.createNode(context.rootId("visibility"), LayoutVisualKind.Custom, style);
    node.focusable = true;
    node.states = context.interactionStates.get(node.id);
    node.semantics = new Semantics(AccessibilityRole.Button, label:, states: AccessibilityState.Focusable,
      actions: AccessibilityAction.Activate);
    var activate = (event:UiEvent) -> {
      event.preventDefault();
      event.stopPropagation();
      toggle();
    };
    node.on(UiEventKind.PointerDown, event -> {
      if (event.button == 0) {
        context.requestFocus(node.id);
        event.stopPropagation();
      }
    });
    node.on(UiEventKind.Click, event -> {
      if (event.button == 0) activate(event);
    });
    node.on(UiEventKind.Activate, event -> {
      if (event.modifiers.isEmpty()) activate(event);
      else event.stopPropagation();
    });
    node.on(UiEventKind.KeyDown, event -> {
      if (event.modifiers.isEmpty() && (event.key == UiKey.Space || event.key == UiKey.Enter)) activate(event);
    });
    node.on(UiEventKind.KeyRepeat, event -> {
      if (event.key == UiKey.Space || event.key == UiKey.Enter) {
        event.preventDefault();
        event.stopPropagation();
      }
    });
    var color = effective ? context.theme.tokens.textPrimary : context.theme.tokens.textSecondary;
    var focused = node.states.contains(haxeon.ui.style.StyleState.Focused);
    var focusColor = context.theme.tokens.focusRing;
    node.onPaint((canvas, _) -> {
      if (focused) {
        canvas.strokeTransient(new PathBuilder().roundRect(0.75,
          0.75, 22.5, 22.5, 4).build(), focusColor, 1.5);
      }
      var path = new PathBuilder().moveTo(3, 12).cubicTo(7, 4, 17, 4, 21, 12).cubicTo(17, 20, 7, 20, 3, 12).close();
      if (open && mixed) path.moveTo(9, 12).lineTo(15, 12);
      else if (open) path.roundRect(9, 9, 6, 6, 3);
      else path.moveTo(4, 4).lineTo(20, 20);
      canvas.strokeTransient(path.build(), color, 1.5);
    });
    return node;
  }
}
