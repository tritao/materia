package usability;

import haxeon.ui.FontCollection;
import haxeon.ui.LayoutFrame;
import haxeon.ui.core.RenderNode;
import haxeon.ui.testing.UiLayoutAudit;

typedef UiRule = haxeon.ui.testing.UiLayoutAudit.UiRule;
typedef UiFinding = haxeon.ui.testing.UiLayoutAudit.UiFinding;
typedef UiAuditReport = haxeon.ui.testing.UiLayoutAudit.UiAuditReport;

/**
 * Checks a submitted frame for layout and naming mistakes any screen of the editor should be free of. Delegates to
 * `haxeon.ui.testing.UiLayoutAudit`.
 */
class UiAudit {
  public static function inspect(root:RenderNode, frame:LayoutFrame, fonts:FontCollection):UiAuditReport
    return UiLayoutAudit.inspect(root, frame, fonts);

  public static function ruleName(rule:UiRule):String
    return UiLayoutAudit.ruleName(rule);
}
