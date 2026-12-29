package app.core.testing;

import haxeon.ui.core.RenderNode;
import haxeon.ui.core.UiContext;
import haxeon.ui.semantics.Semantics.AccessibilityRole;

/** Finds controls in a submitted tree the way a user does: by accessible label, and by role when one is given. */
class UiQuery {
  /** The first node, in tree order, labelled `label` and, when given, of `role`. */
  public static function find(root:RenderNode, label:String, ?role:AccessibilityRole):Null<RenderNode>
    return first(root, node -> labelled(node, label, role));

  /** Like `find`, but a missing node fails with the labels the tree does have. */
  public static function require(root:RenderNode, label:String, ?role:AccessibilityRole):RenderNode {
    final found = find(root, label, role);
    if (found == null) throw 'No control labelled "$label" among: ' + labels(root);
    return found;
  }

  /** The first node, in tree order, that `match` accepts. */
  public static function first(root:RenderNode, match:(RenderNode) -> Bool):Null<RenderNode> {
    if (match(root)) return root;
    for (child in root.children) {
      final found = first(child, match);
      if (found != null) return found;
    }
    return null;
  }

  /** Every node, in tree order, that `match` accepts. */
  public static function all(root:RenderNode, match:(RenderNode) -> Bool):Array<RenderNode> {
    final result:Array<RenderNode> = [];
    root.walk(node -> if (match(node)) result.push(node));
    return result;
  }

  public static function labelled(node:RenderNode, label:String, ?role:AccessibilityRole):Bool {
    final semantics = node.semantics;
    return semantics != null && semantics.label == label && (role == null || semantics.role == role);
  }

  /** The nearest ancestor of `node`, itself included, of `role`: the scroll area or group a control is shown in. */
  public static function ancestor(node:RenderNode, role:AccessibilityRole):Null<RenderNode> {
    var current:Null<RenderNode> = node;
    while (current != null) {
      final semantics = current.semantics;
      if (semantics != null && semantics.role == role) return current;
      current = current.parent;
    }
    return null;
  }

  /**
   * The control of `role` nearest to `anchor`, labelled `label` when given: found in the smallest subtree around the
   * anchor that holds one, as a user reads a button off the row whose text names it.
   */
  public static function near(anchor:RenderNode, role:AccessibilityRole, ?label:String):Null<RenderNode>
    return nearest(anchor, node -> {
      final semantics = node.semantics;
      return semantics != null && semantics.role == role && (label == null || semantics.label == label);
    });

  /** The first node `match` accepts, other than `anchor`, in the smallest subtree around the anchor that holds one. */
  public static function nearest(anchor:RenderNode, match:(RenderNode) -> Bool):Null<RenderNode> {
    var scope:Null<RenderNode> = anchor;
    while (scope != null) {
      final found = first(scope, node -> node != anchor && match(node));
      if (found != null) return found;
      scope = scope.parent;
    }
    return null;
  }

  /** Whether `node` is laid out with some of it on screen. */
  public static function visible(node:Null<RenderNode>):Bool {
    if (node == null) return false;
    final resolved = node.resolved;
    if (resolved == null) return false;
    final bounds = resolved.clippedViewportBounds();
    return bounds.width > 0 && bounds.height > 0;
  }

  /** Presses and releases the primary button at the middle of the visible part of `node`. */
  public static function click(ui:UiContext, node:RenderNode):Void {
    final resolved = node.resolved;
    if (resolved == null || !visible(node)) throw "Not visible: " + describe(node);
    final bounds = resolved.clippedViewportBounds();
    final x = bounds.x + bounds.width / 2;
    final y = bounds.y + bounds.height / 2;
    ui.pointerDown(x, y, 0);
    ui.pointerUp(x, y, 0);
  }

  /** The node's role and label, for failure messages. */
  public static function describe(node:RenderNode):String {
    final semantics = node.semantics;
    return semantics == null ? "unlabelled node " + node.nodeId : semantics.role + " \"" + semantics.label + "\"";
  }

  /** The labels in the tree, for failure messages. */
  public static function labels(root:RenderNode):String {
    final result:Array<String> = [];
    root.walk(node -> {
      final semantics = node.semantics;
      if (semantics != null && semantics.label != null && semantics.label != "") result.push(semantics.label);
    });
    return result.join(" | ");
  }
}

/**
 * What the paint cache compares to keep a node's display list: the node, since a build makes a new one with new
 * painters, and its paint revision, which a value its painters read moves.
 */
class PaintMark {
  public final revision:Int;

  public function new(public final node:RenderNode) {
    revision = node.paintRevision;
  }

  /** Whether `other` keeps this display list: the same node at the same paint revision. */
  public function same(other:PaintMark):Bool return node == other.node && revision == other.revision;
}
