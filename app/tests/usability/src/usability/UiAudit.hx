package usability;

import haxeon.ui.FontCollection;
import haxeon.ui.LayoutFrame;
import haxeon.ui.Rect;
import haxeon.ui.TextLayout;
import haxeon.ui.core.RenderNode;
import haxeon.ui.core.RenderNode.LayoutVisualKind;
import haxeon.ui.core.RenderNode.TextTruncation;
import haxeon.ui.semantics.Semantics.AccessibilityRole;
import haxeon.ui.semantics.Semantics.AccessibilityState;

enum UiRule {
  UnlabeledControl;
  OffscreenControl;
  ZeroSizeControl;
  TextOverflow;
  DuplicateLabel;
}

/** One thing in a shown frame that would trip a user. */
class UiFinding {
  public final rule:UiRule;
  /** The control or text it is about, such as `button "Save"`. */
  public final subject:String;
  /** Where it is in the window: the named panels and rows around it. */
  public final place:String;
  /** What is wrong, with the measured sizes. */
  public final detail:String;
  public final bounds:Rect;

  public function new(rule:UiRule, subject:String, place:String, detail:String, bounds:Rect) {
    this.rule = rule;
    this.subject = subject;
    this.place = place;
    this.detail = detail;
    this.bounds = bounds;
  }

  /** The same problem in two frames has the same key, though its measurements may differ. */
  public function key():String return UiAudit.ruleName(rule) + "\n" + subject + "\n" + place;

  public function toString():String {
    final box = Math.round(bounds.x) + "," + Math.round(bounds.y) + " " + Math.round(bounds.width) + "x"
      + Math.round(bounds.height);
    return UiAudit.ruleName(rule) + ": " + subject + (place == "" ? "" : " in " + place) + " [" + box + "]: " + detail;
  }
}

/** What auditing one frame found, and how much it looked at. */
class UiAuditReport {
  public final findings:Array<UiFinding>;
  public final controls:Int;
  public final texts:Int;
  /** Texts shortened with an ellipsis by design, which are not findings. */
  public final ellipsized:Int;
  /** Texts of several styles, which are not measured. */
  public final unmeasured:Int;

  public function new(findings:Array<UiFinding>, controls:Int, texts:Int, ellipsized:Int, unmeasured:Int) {
    this.findings = findings;
    this.controls = controls;
    this.texts = texts;
    this.ellipsized = ellipsized;
    this.unmeasured = unmeasured;
  }

  public function count(rule:UiRule):Int return [for (finding in findings) if (finding.rule == rule) finding].length;

  public function format():String {
    final lines = ['$controls controls and $texts texts checked ($ellipsized ellipsized, $unmeasured unmeasured), '
      + '${findings.length} findings'];
    for (finding in findings) lines.push("  - " + finding.toString());
    return lines.join("\n");
  }
}

/**
 * Checks a submitted frame for layout and naming mistakes any screen of the editor should be free of. What can be
 * scrolled into view is not off screen, and while a menu or dialog is open only it is checked, since the rest of the
 * window cannot be used.
 */
class UiAudit {
  /** Layout snaps to whole pixels, so smaller differences are rounding. */
  static inline final TOLERANCE = 1.5;

  final fonts:FontCollection;
  final frame:LayoutFrame;
  final findings:Array<UiFinding> = [];
  final named:Map<String, Array<RenderNode>> = new Map();
  final names:Array<String> = [];
  var controls = 0;
  var texts = 0;
  var ellipsized = 0;
  var unmeasured = 0;

  function new(frame:LayoutFrame, fonts:FontCollection) {
    this.frame = frame;
    this.fonts = fonts;
  }

  public static function inspect(root:RenderNode, frame:LayoutFrame, fonts:FontCollection):UiAuditReport {
    final audit = new UiAudit(frame, fonts);
    audit.visit(modalOf(root) ?? root);
    audit.reportDuplicates();
    return new UiAuditReport(audit.findings, audit.controls, audit.texts, audit.ellipsized, audit.unmeasured);
  }

  public static function ruleName(rule:UiRule):String return switch rule {
    case UnlabeledControl: "unlabeled-control";
    case OffscreenControl: "offscreen-control";
    case ZeroSizeControl: "zero-size-control";
    case TextOverflow: "text-overflow";
    case DuplicateLabel: "duplicate-label";
  }

  /** The menu or dialog on top, which paints last; null when none is open. */
  static function modalOf(root:RenderNode):Null<RenderNode> {
    var found:Null<RenderNode> = null;
    root.walk(node -> {
      final semantics = node.semantics;
      if (semantics != null && semantics.states.contains(AccessibilityState.Modal) && node.isDrawn()) found = node;
    });
    return found;
  }

  function visit(node:RenderNode):Void {
    if (!node.isLaidOut() || !node.style.visible) return;
    if (UiDriver.isInteractive(node)) checkControl(node);
    if (node.visualKind == LayoutVisualKind.Text && node.text != "") checkText(node);
    for (child in node.children) visit(child);
  }

  function checkControl(node:RenderNode):Void {
    if (!node.isDrawn() || isScrollbar(node)) return;
    controls++;
    final semantics = node.semantics;
    final label = semantics?.label;
    final bounds = node.viewportBounds();
    if (bounds.width <= 0.0 || bounds.height <= 0.0) {
      report(ZeroSizeControl, node, "it has no area to see or click");
      return;
    }
    final shown = UiDriver.shownBounds(node, frame);
    final seen = shown.width > 0.0 && shown.height > 0.0;
    if (seen && (label == null || label.trim() == ""))
      report(UnlabeledControl, node, "it has no accessible name");
    final hidden = lost(node, bounds, shown);
    if (hidden.x > TOLERANCE || hidden.y > TOLERANCE) {
      report(OffscreenControl, node, (seen ? "it is cut off by " : "it is out of reach, beyond the edge by ")
        + pixels(hidden.x) + " x " + pixels(hidden.y) + ", and nothing scrolls it into view");
    }
    if (seen && semantics != null && label != null && label.trim() != ""
      && semantics.role != AccessibilityRole.Separator) {
      final name = UiDriver.describe(node);
      final same = named.get(name);
      if (same == null) {
        named.set(name, [node]);
        names.push(name);
      } else {
        same.push(node);
      }
    }
  }

  /** A scroll view's own thumb: it is there only while there is something to scroll, and named alike everywhere. */
  static function isScrollbar(node:RenderNode):Bool {
    final semantics = node.semantics;
    return semantics != null && semantics.role == AccessibilityRole.Slider && node.styleType == "scrollbar-thumb";
  }

  /** How much of `bounds` is not shown on each axis, leaving out an axis a scroll area moves it along. */
  static function lost(node:RenderNode, bounds:Rect, shown:Rect):{x:Float, y:Float} {
    final scrolls = scrollAxes(node);
    return {
      x: scrolls.x ? 0.0 : bounds.width - shown.width,
      y: scrolls.y ? 0.0 : bounds.height - shown.height
    };
  }

  static function scrollAxes(node:RenderNode):{x:Bool, y:Bool} {
    var x = false, y = false;
    var current:Null<RenderNode> = node;
    while (current != null) {
      final viewport = current.parent;
      if (current.scroll != null && viewport != null) {
        // A vertical scroll area may clip its width too, but only content wider than it scrolls sideways.
        if (viewport.style.clipVertical) y = true;
        if (viewport.style.clipHorizontal && !viewport.style.clipVertical) x = true;
      }
      current = viewport;
    }
    return {x: x, y: y};
  }

  function checkText(node:RenderNode):Void {
    if (!node.isDrawn()) return;
    final shown = UiDriver.shownBounds(node, frame);
    final bounds = node.viewportBounds();
    // Text scrolled or clipped entirely away is not on this screen; text squeezed to nothing is.
    if (bounds.width > 0.0 && bounds.height > 0.0 && (shown.width <= 0.0 || shown.height <= 0.0)) return;
    texts++;
    if (node.truncation != TextTruncation.None) {
      final resolved = node.resolved;
      if (resolved != null && resolved.shownText != null && resolved.shownText != node.text) ellipsized++;
      return;
    }
    if (node.textRuns != null) {
      unmeasured++;
      return;
    }
    final resolved = node.resolved;
    if (resolved == null) return;
    final padding = node.style.padding;
    final width = resolved.width - padding.left - padding.right;
    final height = resolved.height - padding.top - padding.bottom;
    if (width <= 0.0) {
      report(TextOverflow, node, "it is given no width");
      return;
    }
    final layout = TextLayout.create(fonts, node.text, width, node.textStyle, node.paragraphStyle);
    final needed = layout.measure();
    layout.dispose();
    if (needed.width > width + TOLERANCE || needed.height > height + TOLERANCE) {
      report(TextOverflow, node, "it needs " + pixels(needed.width) + " x " + pixels(needed.height)
        + " but is given " + pixels(width) + " x " + pixels(height));
      return;
    }
    // The box may be big enough and still reach past the panel that clips it; only its glyphs matter there.
    final axes = scrollAxes(node);
    final cut = axes.x ? 0.0 : needed.width - Math.max(0.0, shown.width);
    if (cut > TOLERANCE) report(TextOverflow, node, "its container cuts off " + pixels(cut) + " of its width");
  }

  function reportDuplicates():Void {
    for (name in names) {
      final nodes = named.get(name);
      if (nodes == null || nodes.length < 2) continue;
      final places = [for (node in nodes) place(node)];
      findings.push(new UiFinding(DuplicateLabel, name, "", nodes.length + " visible controls share this name: "
        + [for (index => where in places)(where == "" ? "window" : where) + " at "
        + Math.round(nodes[index].viewportBounds().x) + ","
        + Math.round(nodes[index].viewportBounds().y)].join("; "), nodes[0].viewportBounds()));
    }
  }

  function report(rule:UiRule, node:RenderNode, detail:String):Void
    findings.push(new UiFinding(rule, UiDriver.describe(node), place(node), detail, node.viewportBounds()));

  /** The named containers around `node`, outermost first. */
  static function place(node:RenderNode):String {
    final result:Array<String> = [];
    var current = node.parent;
    while (current != null) {
      final semantics = current.semantics;
      final label = semantics?.label;
      if (semantics != null && label != null && label != "" && semantics.role != AccessibilityRole.Text)
        result.unshift(UiDriver.describe(current));
      current = current.parent;
    }
    return result.join(" > ");
  }

  static function pixels(value:Float):String return value.roundTo(1) + "px";
}
