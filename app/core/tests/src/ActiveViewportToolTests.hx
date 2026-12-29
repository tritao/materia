import app.core.editor.viewport.ActiveViewportTool;
import app.core.editor.viewport.ActiveViewportTool.ViewportToolHandle;
import app.core.editor.viewport.ModalPointPickInput.ModalPointPickTool;

/** A tool that records how it was put away. `stubborn` refuses to commit, as an edit with an error does. */
private class FakeTool implements ViewportToolHandle {
  public var active:Bool = true;
  public var status:Null<String> = null;
  public var stubborn:Bool = false;
  public final ended:Array<Bool> = [];

  public function new(final name:String) {}

  public function id():String return name;

  public function isActive():Bool return active;

  public function deactivate(commit:Bool):Void {
    ended.push(commit);
    if (!(stubborn && commit)) active = false;
  }

  public function statusSummary():Null<String> return status;
}

/** Ends another tool through the coordinator while it is itself being put away. */
private class ChainTool implements ViewportToolHandle {
  var active:Bool = true;
  public var calls:Int = 0;

  public function new(final tools:ActiveViewportTool) {}

  public function id():String return "chain";

  public function isActive():Bool return active;

  public function deactivate(_commit:Bool):Void {
    calls++;
    _ = tools.cancelActive();
    active = false;
  }

  public function statusSummary():Null<String> return null;
}

class ActiveViewportToolTests {
  public static function run(check:(Bool, String) -> Void):Void {
    exclusion(check);
    reactivation(check);
    escape(check);
    status(check);
    reentry(check);
    modalPointPick(check);
  }

  static function exclusion(check:(Bool, String) -> Void):Void {
    final tools = ActiveViewportTool();
    final tape = FakeTool("tape");
    final paint = FakeTool("paint");
    check(tools.activeId() == null, "no tool is out at first");
    tools.activate(tape);
    check(tools.activeId() == "tape" && tape.ended.length == 0, "the first tool is out");
    tools.activate(paint);
    check(tools.activeId() == "paint" && paint.active, "the second tool takes over");
    check(!tape.active && tape.ended.length == 1 && !tape.ended[0], "the first is dropped once, without a commit");

    final late = FakeTool("late");
    late.active = false;
    tools.activate(late);
    check(!paint.active && tools.activeId() == null, "a tool may announce itself before it turns active");
    late.active = true;
    check(tools.activeId() == "late", "and is out as soon as it does");
  }

  static function reactivation(check:(Bool, String) -> Void):Void {
    final tools = ActiveViewportTool();
    final first = FakeTool("copy");
    tools.activate(first);
    tools.activate(first);
    check(first.active && first.ended.length == 0, "activating a tool again leaves it alone");
    final again = FakeTool("copy");
    tools.activate(again);
    check(first.ended.length == 0, "another handle of the same tool does not end it");
    check(tools.cancelActive() && again.ended.length == 1, "the latest handle is the one that counts");
  }

  static function escape(check:(Bool, String) -> Void):Void {
    final tools = ActiveViewportTool();
    check(!tools.cancelActive(), "Esc without a tool is left to others");
    final tape = FakeTool("tape");
    tools.activate(tape);
    check(!tools.deactivateIf("paint") && tape.active, "only the named tool is put away");
    check(tools.deactivateIf("tape", true) && tape.ended[0], "and it is told to commit");
    check(!tools.deactivateIf("tape") && !tools.cancelActive(), "it is put away only once");

    final gone = FakeTool("gone");
    tools.activate(gone);
    gone.active = false;
    check(tools.activeId() == null && !tools.cancelActive() && gone.ended.length == 0, "a tool may end by itself");

    final edit = FakeTool("edit");
    edit.stubborn = true;
    tools.activate(edit);
    check(tools.cancelActive(true) && tools.activeId() == "edit", "a refused commit keeps the tool out");
    check(tools.cancelActive() && tools.activeId() == null, "dropping it still works");
  }

  static function status(check:(Bool, String) -> Void):Void {
    final tools = ActiveViewportTool();
    final tape = FakeTool("tape");
    check(tools.activeStatus() == null, "no tool, no status");
    tools.activate(tape);
    check(tools.activeStatus() == null, "a tool may have nothing to say");
    tape.status = "40.0 mm";
    check(tools.activeStatus() == "40.0 mm", "the status is read from the tool");
    tape.active = false;
    check(tools.activeStatus() == null, "and goes with it");
  }

  static function reentry(check:(Bool, String) -> Void):Void {
    final tools = ActiveViewportTool();
    final chain = ChainTool(tools);
    tools.activate(chain);
    final next = FakeTool("next");
    tools.activate(next);
    check(chain.calls == 1 && next.active && tools.activeId() == "next", "a tool that ends others is ended once");
  }

  static function modalPointPick(check:(Bool, String) -> Void):Void {
    final tools = ActiveViewportTool();
    final other = FakeTool("other");
    tools.activate(other);

    final pickTool = ModalPointPickTool(tools);
    final picks:Array<String> = [];
    var cancels = 0;
    pickTool.begin("Pick surface", (id, pt) -> {
      picks.push('$id:${pt[0]}');
      return id == "done";
    }, () -> cancels++);

    check(pickTool.isActive() && !other.active && tools.activeId() == ModalPointPickTool.ID,
      "modal pick replaces the competing tool");
    check(pickTool.statusSummary() == "Pick surface", "modal pick exposes its prompt");

    pickTool.handlePick("retry", [1.0, 2.0, 3.0]);
    check(pickTool.isActive() && cancels == 0 && picks.join(",") == "retry:1",
      "returning false keeps modal pick active");

    pickTool.handlePick("done", [4.0, 5.0, 6.0]);
    check(!pickTool.isActive() && cancels == 1 && tools.activeId() == null,
      "returning true completes modal pick and notifies cancel once");
    check(pickTool.statusSummary() == null, "completed modal pick clears prompt");

    check(!pickTool.cancel() && cancels == 1, "cancelling an inactive pick is a no-op");

    pickTool.begin("Second pick", (_, _) -> false, () -> cancels++);
    final rival = FakeTool("rival");
    tools.activate(rival);
    check(!pickTool.isActive() && cancels == 2 && rival.active,
      "a new competing tool cancels the active modal pick");
  }
}
