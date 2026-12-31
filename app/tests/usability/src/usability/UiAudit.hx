package usability;

import haxeon.ui.Color;
import haxeon.ui.FontCollection;
import haxeon.ui.LayoutFrame;
import haxeon.ui.LayoutStyle.LayoutDirection;
import haxeon.ui.Rect;
import haxeon.ui.TextLayout;
import haxeon.ui.TextStyle.FontWeight;
import haxeon.ui.TextStyle.TextWrap;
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
  LowContrast;
  WrappedFormLabel;
}

/** One thing in a shown frame that would trip a user. */
class UiFinding {
  /** The control or text it is about, such as `button "Save"`. */
  public final subject:String;
  /** Where it is in the window: the named panels and rows around it. */
  public final place:String;
  /** What is wrong, with the measured sizes. */
  public final detail:String;

  public function new(public final rule:UiRule, subject:String, place:String, detail:String, public final bounds:Rect) {
    this.subject = subject;
    this.place = place;
    this.detail = detail;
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
  /** Texts shortened with an ellipsis by design, which are not findings. */
  public final ellipsized:Int;
  /** Texts of several styles, which are not measured. */
  public final unmeasured:Int;

  public function new(public final findings:Array<UiFinding>, public final controls:Int, public final texts:Int,
      ellipsized:Int, unmeasured:Int) {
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

  final findings:Array<UiFinding> = [];
  final named:Map<String, Array<RenderNode>> = Map();
  final names:Array<String> = [];
  var controls = 0;
  var texts = 0;
  var ellipsized = 0;
  var unmeasured = 0;

  function new(final frame:LayoutFrame, final fonts:FontCollection) {}

  public static function inspect(root:RenderNode, frame:LayoutFrame, fonts:FontCollection):UiAuditReport {
    final audit = UiAudit(frame, fonts);
    audit.visit(modalOf(root) ?? root);
    audit.reportDuplicates();
    return UiAuditReport(audit.findings, audit.controls, audit.texts, audit.ellipsized, audit.unmeasured);
  }

  public static function ruleName(rule:UiRule):String return switch rule {
    case UnlabeledControl: "unlabeled-control";
    case OffscreenControl: "offscreen-control";
    case ZeroSizeControl: "zero-size-control";
    case TextOverflow: "text-overflow";
    case DuplicateLabel: "duplicate-label";
    case LowContrast: "low-contrast";
    case WrappedFormLabel: "wrapped-form-label";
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
    checkContrast(node);
    if (node.truncation != TextTruncation.None) {
      final resolved = node.resolved;
      if (resolved != null && resolved.shownText != null && resolved.shownText != node.text) ellipsized++;
      return;
    }
    checkWrappedFormLabel(node);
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

  /** Checks WCAG 2.1 contrast of `node.textColor` against the effective composited ancestor background. */
  function checkContrast(node:RenderNode):Void {
    final fg = node.textColor;
    if (fg.alpha < 0.05) return;
    final chain:Array<RenderNode> = [];
    var current:Null<RenderNode> = node;
    while (current != null) {
      final semantics = current.semantics;
      if (semantics != null && semantics.states.contains(AccessibilityState.Disabled)) return;
      chain.unshift(current);
      current = current.parent;
    }
    var bgR = 1.0;
    var bgG = 1.0;
    var bgB = 1.0;
    var hasBg = false;
    var overCustom = false;
    for (ancestor in chain) {
      if (ancestor.visualKind == LayoutVisualKind.Custom) overCustom = true;
      final bg = ancestor.style.background;
      if (bg.alpha > 0.01) {
        final a = bg.alpha;
        if (!hasBg && a >= 0.99) {
          bgR = bg.red;
          bgG = bg.green;
          bgB = bg.blue;
        } else {
          bgR = bg.red * a + bgR * (1.0 - a);
          bgG = bg.green * a + bgG * (1.0 - a);
          bgB = bg.blue * a + bgB * (1.0 - a);
        }
        if (a >= 0.85) {
          hasBg = true;
          overCustom = false;
        }
      }
    }
    if (!hasBg || overCustom) return;
    final fgR = fg.red * fg.alpha + bgR * (1.0 - fg.alpha);
    final fgG = fg.green * fg.alpha + bgG * (1.0 - fg.alpha);
    final fgB = fg.blue * fg.alpha + bgB * (1.0 - fg.alpha);
    final ratio = contrastRatio(luminance(fgR, fgG, fgB), luminance(bgR, bgG, bgB));
    final size = node.textStyle.fontSize;
    final bold = node.textStyle.fontWeight == FontWeight.Bold || node.textStyle.fontWeight == FontWeight.SemiBold;
    final minRatio = (size >= 18.0 || (size >= 14.0 && bold)) ? 3.0 : 4.5;
    if (ratio < minRatio) {
      report(LowContrast, node, 'contrast ${ratio.roundTo(2)}:1 is below ${minRatio}:1 '
        + '(fg ${hexColor(fgR, fgG, fgB)} on bg ${hexColor(bgR, bgG, bgB)})');
    }
  }

  static inline final DESKTOP_MIN_WIDTH = 1280.0;
  static inline final WRAP_HEIGHT_RATIO = 1.6;
  static inline final MAX_FORM_LABEL_CHARS = 18;

  /** Flags short Inspector/form field labels that wrap across multiple lines at desktop window widths. */
  function checkWrappedFormLabel(node:RenderNode):Void {
    if (frame.width < DESKTOP_MIN_WIDTH) return;
    if (!isFormLabel(node)) return;
    final resolved = node.resolved;
    if (resolved == null) return;
    final padding = node.style.padding;
    final contentHeight = resolved.height - padding.top - padding.bottom;
    if (contentHeight <= node.textStyle.fontSize * 1.4) return;
    final explicitLine = node.paragraphStyle.lineHeight;
    final lineHeight = if (explicitLine != null && explicitLine > 0.0) {
      explicitLine;
    } else {
      final single = TextLayout.create(fonts, node.text, 10000.0, node.textStyle,
        node.paragraphStyle.withWrap(TextWrap.None));
      final measured = single.measure().height;
      single.dispose();
      measured > 0.0 ? measured : node.textStyle.fontSize * 1.25;
    };
    if (contentHeight > lineHeight * WRAP_HEIGHT_RATIO) {
      report(WrappedFormLabel, node, 'form label wraps across multiple lines ('
        + pixels(contentHeight) + ' height vs ' + pixels(lineHeight) + ' line height in '
        + pixels(resolved.width) + ' width)');
    }
  }

  static function isFormLabel(node:RenderNode):Bool {
    final text = node.text.trim();
    if (text == "" || text.contains("\n") || text.codePointCount() > MAX_FORM_LABEL_CHARS) return false;
    if (text.endsWith(".") || text.endsWith("!") || text.endsWith("?")) return false;
    if (isInsideInteractive(node)) return false;
    final parent = node.parent;
    if (parent == null || parent.style.direction != LayoutDirection.LeftToRight) return false;
    if (parent.children.length < 2 || parent.children[0] != node) return false;
    final inPropertyRow = parent.styleId == "row"
      || (parent.parent != null && parent.parent.styleId == "row");
    if (inPropertyRow) return hasSiblingMatching(parent, node, UiDriver.isInteractive);
    return hasSiblingMatching(parent, node, isFormInput);
  }

  static function isInsideInteractive(node:RenderNode):Bool {
    var current = node.parent;
    while (current != null) {
      if (UiDriver.isInteractive(current)) return true;
      current = current.parent;
    }
    return false;
  }

  static function isFormInput(node:RenderNode):Bool {
    final semantics = node.semantics;
    if (semantics == null) return false;
    return switch semantics.role {
      case AccessibilityRole.TextField | AccessibilityRole.ComboBox | AccessibilityRole.Checkbox
        | AccessibilityRole.Radio | AccessibilityRole.Switch | AccessibilityRole.Slider:
        true;
      default:
        false;
    };
  }

  static function hasSiblingMatching(parent:RenderNode, skip:RenderNode, predicate:(RenderNode) -> Bool):Bool {
    for (child in parent.children) {
      if (child == skip) continue;
      if (subtreeMatches(child, predicate)) return true;
    }
    return false;
  }

  static function subtreeMatches(root:RenderNode, predicate:(RenderNode) -> Bool):Bool {
    if (predicate(root)) return true;
    for (child in root.children) {
      if (subtreeMatches(child, predicate)) return true;
    }
    return false;
  }

  static function linearize(c:Float):Float
    return c <= 0.03928 ? c / 12.92 : Math.pow((c + 0.055) / 1.055, 2.4);

  static function luminance(r:Float, g:Float, b:Float):Float
    return 0.2126 * linearize(r) + 0.7152 * linearize(g) + 0.0722 * linearize(b);

  static function contrastRatio(l1:Float, l2:Float):Float
    return (Math.max(l1, l2) + 0.05) / (Math.min(l1, l2) + 0.05);

  static function clampByte(v:Float):Int {
    final n = Math.round(v * 255.0);
    if (n < 0) return 0;
    if (n > 255) return 255;
    return n;
  }

  static function hexColor(r:Float, g:Float, b:Float):String
    return "#" + hexByte(clampByte(r)) + hexByte(clampByte(g)) + hexByte(clampByte(b));

  static final HEX_DIGITS = ["0", "1", "2", "3", "4", "5", "6", "7", "8", "9", "a", "b", "c", "d", "e", "f"];

  static function hexByte(v:Int):String
    return HEX_DIGITS[(v >> 4) & 0xf] + HEX_DIGITS[v & 0xf];

  function reportDuplicates():Void {
    for (name in names) {
      final nodes = named.get(name);
      if (nodes == null || nodes.length < 2) continue;
      final places = [for (node in nodes) place(node)];
      findings.push(UiFinding(DuplicateLabel, name, "", nodes.length + " visible controls share this name: "
        + [for (index => where in places)(where == "" ? "window" : where) + " at "
        + Math.round(nodes[index].viewportBounds().x) + ","
        + Math.round(nodes[index].viewportBounds().y)].join("; "), nodes[0].viewportBounds()));
    }
  }

  function report(rule:UiRule, node:RenderNode, detail:String):Void
    findings.push(UiFinding(rule, UiDriver.describe(node), place(node), detail, node.viewportBounds()));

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
