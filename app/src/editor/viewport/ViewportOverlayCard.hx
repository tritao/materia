package app.editor.viewport;

import haxeon.ui.Color;
import haxeon.ui.Insets;
import haxeon.ui.LayoutAxis;
import haxeon.ui.LayoutStyle;
import haxeon.ui.LayoutStyle.LayoutAlignmentX;
import haxeon.ui.LayoutStyle.LayoutDirection;
import haxeon.ui.LayoutStyle.LayoutDistribution;
import haxeon.ui.core.BuildContext;
import haxeon.ui.core.Key;
import haxeon.ui.core.RenderNode;
import haxeon.ui.core.RenderNode.LayoutVisualKind;
import haxeon.ui.core.View;
import haxeon.ui.core.ViewRoot;
import haxeon.ui.theme.ThemeTokens;
import haxeon.ui.widgets.Keyed;
import haxeon.ui.widgets.layout.Column;

/**
 * Shared floating overlay chrome and pointer-passthrough layer for 3D viewport overlays
 * (Scene Browser, view-angle controls, etc.).
 */
class ViewportOverlayCard {
  public static inline final MARGIN:Float = 10.0;
  public static inline final SURFACE_ALPHA:Float = 0.84;
  public static inline final BORDER_ALPHA:Float = 0.55;
  public static inline final RADIUS:Float = 8.0;

  /** Translucent Fusion-style rounded card with a 1px theme border. */
  public static function card(rows:Array<Keyed>,
      tokens:ThemeTokens,
      width:LayoutAxis,
      padding:Insets,
      childGap:Float = 6.0,
      surfaceAlpha:Float = SURFACE_ALPHA,
      borderAlpha:Float = BORDER_ALPHA):View {
    var borderStyle = new LayoutStyle {
      width,
      padding = new Insets(1.0, 1.0, 1.0, 1.0),
      background = Color.rgba(tokens.border.red, tokens.border.green, tokens.border.blue, borderAlpha),
      radius = haxeon.ui.CornerRadii.all(RADIUS)
    };

    var innerStyle = new LayoutStyle {
      width = width == LayoutAxis.fit() ? LayoutAxis.fit() : LayoutAxis.grow(),
      direction = LayoutDirection.TopToBottom,
      childGap,
      padding,
      background = Color.rgba(tokens.surface.red, tokens.surface.green, tokens.surface.blue, surfaceAlpha),
      radius = haxeon.ui.CornerRadii.all(RADIUS - 1.0)
    };

    return new Column([new Keyed("inner", new Column(rows, innerStyle))], borderStyle);
  }

  /** Viewport-sized passthrough container that aligns one overlay child to a corner. */
  public static function cornerLayer(id:String,
      child:View,
      alignX:LayoutAlignmentX = LayoutAlignmentX.Start,
      distribution:LayoutDistribution = LayoutDistribution.Start,
      margin:Float = MARGIN,
      ?padding:Insets):View {
    return new PassthroughCornerLayer(id, child, alignX, distribution,
      padding ?? new Insets(margin, margin, margin, margin));
  }

  /** Passthrough top-right strip for compact viewport controls (e.g. view-angle menu). */
  public static function topRight(child:View, margin:Float = MARGIN):View {
    return new TopRightStrip(child, margin);
  }
}

private struct PassthroughCornerLayer implements View {
  final id:String;
  final child:View;
  final alignX:LayoutAlignmentX;
  final distribution:LayoutDistribution;
  final padding:Insets;

  public function new(id:String,
      child:View,
      alignX:LayoutAlignmentX,
      distribution:LayoutDistribution,
      padding:Insets) {
    this.id = id;
    this.child = child;
    this.alignX = alignX;
    this.distribution = distribution;
    this.padding = padding;
  }

  public function build(context:BuildContext):ViewRoot {
    var style = new LayoutStyle {
      width = LayoutAxis.grow(),
      height = LayoutAxis.grow(),
      direction = LayoutDirection.TopToBottom,
      padding,
      childAlignX = alignX,
      childDistribution = distribution
    };
    var node = new RenderNode(context.id(id), LayoutVisualKind.Box, style);
    node.hitTestSelf = false;
    node.add(context.buildKeyed(new Key("content"), child));
    return node;
  }
}

private struct TopRightStrip implements View {
  final child:View;
  final margin:Float;

  public function new(child:View, margin:Float) {
    this.child = child;
    this.margin = margin;
  }

  public function build(context:BuildContext):ViewRoot {
    var style = new LayoutStyle {
      width = LayoutAxis.grow(),
      height = LayoutAxis.fit(),
      direction = LayoutDirection.LeftToRight,
      padding = new Insets(margin, margin, margin, 0.0),
      childDistribution = LayoutDistribution.End
    };
    var node = new RenderNode(context.id("top-right-overlay"), LayoutVisualKind.Box, style);
    node.hitTestSelf = false;
    node.add(context.buildKeyed(new Key("content"), child));
    return node;
  }
}
