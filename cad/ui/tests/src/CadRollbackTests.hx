package materia.cad.ui.tests;

import materia.cad.scene.CadPlateModel;
import materia.cad.ui.CadDocumentSession;

/** The rollback marker publishes the earlier shape without entering history, and a failed move changes nothing. */
class CadRollbackTests {
  static var checks = 0;
  static function check(ok:Bool, message:String):Void {
    checks++;
    if (!ok) throw message;
  }
  static function volume(session:CadDocumentSession):Float {
    final shape = session.copyPublishedShape();
    final result = shape.volume();
    shape.close();
    return result;
  }
  public static function main():Int {
    run();
    return 0;
  }
  public static function run():Void {
    final session = CadDocumentSession(CadPlateModel.create(0.1, 0.05, 0.01, 0.01));
    {
      defer session.close();
      final drilled = volume(session);
      final revision = session.revision;
      session.rollTo(0);
      final block = volume(session);
      check(block > drilled + 1.0, "The base block is larger than the drilled plate: " + block + " / " + drilled);
      check(Math.abs(block - 100 * 50 * 10) < 1e-3, "The base block is the plate before the hole: " + block);
      check(session.document.rollbackIndex == 0 && session.revision > revision,
        "Rolling back publishes a new revision");
      session.rollTo(-1);
      check(Math.abs(volume(session) - drilled) < 1e-3, "Rolling forward restores the drilled plate");
      check(session.document.rollbackIndex == -1, "The marker is cleared");
      final before = session.revision;
      var failed = false;
      try session.rollTo(99) catch (_:Exception) failed = true;
      check(failed, "An out-of-range marker is rejected");
      check(session.document.rollbackIndex == -1 && session.revision == before, "A rejected move changes nothing");
      check(Math.abs(volume(session) - drilled) < 1e-3, "A rejected move keeps the published shape");
      check(!session.document.undo(), "Moving the marker added nothing to history");
    }
    println("CAD rollback: " + checks + " checks passed");
  }
}

@:test function cadRollback():Void CadRollbackTests.run();
