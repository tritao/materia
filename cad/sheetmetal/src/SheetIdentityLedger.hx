package materia.cad.sheetmetal;

import materia.material.sheetmetal.SheetDiagnosis;

/** The only sheet identity allocator: one per authored sheet chain (or code-built part), never per derived graph copy. */
class SheetIdentityLedger {
  final wallOwners:Map<Int, String>;
  final bendOwners:Map<Int, String>;
  public function new(var nextWall:Int = 1, var nextBend:Int = 1) {
    if (nextWall < 1 || nextBend < 1) {
      throw SheetDiagnosis("sheet.invalid-identity-ledger",
        "Sheet identity counters start at 1");
    }
    wallOwners = Map();
    bendOwners = Map();
  }
  public function wallCounter():Int {
    return nextWall;
  }
  public function bendCounter():Int {
    return nextBend;
  }
  public function reserveWalls(owner:String, count:Int):Array<Int> {
    checkCapacity(nextWall, count);
    final result:Array<Int> = [];
    for (i in 0...count) {
      final id = nextWall++;
      result.push(id);
      wallOwners.set(id, owner + ":" + i);
    }
    return result;
  }
  public function reserveBends(owner:String, count:Int):Array<Int> {
    checkCapacity(nextBend, count);
    final result:Array<Int> = [];
    for (i in 0...count) {
      final id = nextBend++;
      result.push(id);
      bendOwners.set(id, owner + ":" + i);
    }
    return result;
  }
  public function claimWalls(owner:String, ids:Array<Int>):Void {
    claim(owner, ids, nextWall, wallOwners);
  }
  public function claimBends(owner:String, ids:Array<Int>):Void {
    claim(owner, ids, nextBend, bendOwners);
  }
  static function checkCapacity(next:Int, count:Int):Void {
    if (count <= 0 || count > 2147483647 - next) {
      throw SheetDiagnosis("sheet.identity-exhausted",
        "Sheet identity counter cannot reserve the requested outputs");
    }
  }
  static function claim(owner:String, ids:Array<Int>, next:Int, owners:Map<Int, String>):Void {
    for (i in 0...ids.length) {
      final id = ids[i];
      final label = owner + ":" + i;
      if (id <= 0 || id >= next
        || (owners.exists(id) && owners.get(id) != label)) {
        throw SheetDiagnosis("sheet.invalid-identity-ledger",
          "Saved sheet output identity is duplicated or outside its allocator",
          [label, '$id']);
      }
      owners.set(id, label);
    }
  }
}
