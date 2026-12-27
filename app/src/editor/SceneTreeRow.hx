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

/** Visibility state and row action callbacks for a `SceneTreeRow`. */
typedef SceneTreeRowOptions = {
  final visible:Bool;
  final ownVisible:Bool;
  final mixed:Bool;
  final toggle:Null<() -> Void>;
  ?detail:String,
  ?isolate:() -> Void,
  ?actionLabel:String
}

/**
 * Scene row presentation, including an independent, accessible visibility hit target. A row is a component: hover and focus
 * change only how it looks, so they run its body again and leave the tree that lists it as it was.
 */
struct SceneTreeRow implements Component implements Equatable {
  /** The kind of every scene row; the tree places each at its item's slot. */
  public static final Kind = StyleType("scene-tree-row");
  /** The class the row's box is styled by, beside the row type it shares with layout rows. */
  public static final RowClass = StyleClass("row");

  final detail:Null<String>;
  final visible:Bool;
  final ownVisible:Bool;
  final mixed:Bool;
  final toggle:Null<Handler<() -> Void>>;
  final isolate:Null<Handler<() -> Void>>;
  final actionLabel:Null<String>;
  public function new(final key:String, final label:String, final icon:IconName, options:SceneTreeRowOptions) {
    this.detail = options.detail;
    this.visible = options.visible;
    this.ownVisible = options.ownVisible;
    this.mixed = options.mixed;
    this.toggle = options.toggle == null ? null : Handler(options.toggle);
    this.isolate = options.isolate == null ? null : Handler(options.isolate);
    this.actionLabel = options.actionLabel;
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
    final color = visible ? context.theme.tokens.textPrimary : context.theme.tokens.textSecondary;
    final text = MiddleEllipsisText(label, false, TextStyleOverride.foreground(color));
    final tooltip = Tooltip(text, Text(detail ?? label), placement: TooltipPlacement.Right,
      fillAnchor: true, onlyWhenTruncated: detail == null);
    final style = LayoutStyle {
      width = LayoutAxis.grow(),
      direction = LayoutDirection.LeftToRight,
      childAlignY = LayoutAlignmentY.Center,
      childGap = 6
    };
    // Keep the 24px eye target clear of the overlay scrollbar's hit area (24px, which widens the 12px strip inward
    // for touch, + 2px inset).
    style.padding = Insets(0, 0, 26, 0);
    final children = [Keyed("icon", Icon(icon, Length.px(15), color)), Keyed("label", tooltip)];
    // An equal description keeps this body: its Handler fields adopt the newest callbacks.
    final actionTarget = actionLabel ?? label;
    var action:Null<IsolateAction> = null;
    if (isolate != null) {
      final isolateHandler = isolate;
      action = IsolateAction("Isolate " + actionTarget, rowId, () -> isolateHandler.call());
      final hint = Tooltip(action, Text("Isolate " + actionTarget), placement: TooltipPlacement.Right);
      children.push(Keyed("isolate", hint));
    }
    if (toggle != null) {
      final toggleHandler = toggle;
      var hint = (ownVisible ? "Hide " : "Show ") + actionTarget + " (Space)";
      if (ownVisible && !visible) hint += " · Hidden by object, group or set visibility";
      else if (mixed) hint += " · Some descendants hidden";
      final hintView = Tooltip(VisibilityEye(hint, ownVisible, visible, mixed, () -> toggleHandler.call()),
        Text(hint), placement: TooltipPlacement.Right);
      children.push(Keyed("eye", hintView));
    }
    final rowKey = "item-row:" + key;
    final flags = context.interactionStates.get(rowId);
    final computed = context.resolveStyle(StyleTarget(haxeon.ui.widgets.layout.Row.Kind, rowKey, [RowClass], flags),
      style);
    final node = context.createResolvedNode(rowId, LayoutVisualKind.Box, computed.toNodeStyle());
    node.setStyleIdentity(StyleIdentity(haxeon.ui.widgets.layout.Row.Kind, rowKey, [RowClass]));
    node.states = flags;
    node.computedStyle = computed;
    for (child in children) node.add(context.withStyleParent(computed, () -> child.build(context)));
    final isolateAction = action;
    if (isolateAction != null) {
      final activeAction = isolateAction;
      // The glyph reads this row's hover while painting, so invalidate only that small display list.
      final repaint:(UiEvent) -> Void = event -> {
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
  var paintNode:Null<RenderNode> = null;
  public function new(final label:String, final rowId:NodeId, final activate:() -> Void) {}
  public function invalidatePaint():Void {
    final current = paintNode;
    if (current != null) RenderNode.latest(current).invalidatePaint();
  }
  public function build(context:BuildContext):ViewRoot {
    final id = context.rootId("action");
    final result = (() -> {
      final flags = context.interactionStates.get(id);
      final focused = flags.contains(StyleState.Focused);
      final style = LayoutStyle {width = LayoutAxis.fixed(24), height = LayoutAxis.fixed(24)};
      final node = context.createNode(id, LayoutVisualKind.Custom, style);
      node.states = flags;
      node.focusable = true;
      node.semantics = Semantics(AccessibilityRole.Button, label:, states: AccessibilityState.Focusable,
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
      final color = context.theme.tokens.textSecondary;
      final focusColor = context.theme.tokens.focusRing;
      node.onPaint((canvas, _) -> {
        final shown = focused || context.interactionStates.get(rowId).contains(StyleState.Hovered);
        if (focused) {
          canvas.strokeTransient(PathBuilder().roundRect(0.75, 0.75, 22.5, 22.5, 4).build(), focusColor,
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
  public function new(final label:String, final open:Bool, final effective:Bool, final mixed:Bool,
      final toggle:() -> Void) {}
  public function build(context:BuildContext):ViewRoot {
    final style = LayoutStyle {width = LayoutAxis.fixed(24), height = LayoutAxis.fixed(24)};
    final node = context.createNode(context.rootId("visibility"), LayoutVisualKind.Custom, style);
    node.focusable = true;
    node.states = context.interactionStates.get(node.id);
    node.semantics = Semantics(AccessibilityRole.Button, label:, states: AccessibilityState.Focusable,
      actions: AccessibilityAction.Activate);
    final activate = (event:UiEvent) -> {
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
    final color = effective ? context.theme.tokens.textPrimary : context.theme.tokens.textSecondary;
    final focused = node.states.contains(haxeon.ui.style.StyleState.Focused);
    final focusColor = context.theme.tokens.focusRing;
    node.onPaint((canvas, _) -> {
      if (focused) {
        canvas.strokeTransient(PathBuilder().roundRect(0.75,
          0.75, 22.5, 22.5, 4).build(), focusColor, 1.5);
      }
      final path = PathBuilder().moveTo(3, 12).cubicTo(7, 4, 17, 4, 21, 12).cubicTo(17, 20, 7, 20, 3, 12).close();
      if (open && mixed) path.moveTo(9, 12).lineTo(15, 12);
      else if (open) path.roundRect(9, 9, 6, 6, 3);
      else path.moveTo(4, 4).lineTo(20, 20);
      canvas.strokeTransient(path.build(), color, 1.5);
    });
    return node;
  }
}
