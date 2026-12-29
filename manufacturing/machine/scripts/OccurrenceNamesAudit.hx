import materia.machine.assembly.MachineAssembly;
import materia.machine.assembly.OccurrenceNames;
import materia.machine.testing.CncRouterFixture;

/** Naming coverage independent of strict BOM/procurement and geometry-integrity failures. */
class OccurrenceNamesAudit {
  static function check(name:String, machine:MachineAssembly, failures:Array<String>, tally:AuditTally):Void {
    tally.checked++;
    try {
      final definition = machine.definition();
      tally.occurrences += definition.occurrences.length;
      OccurrenceNames.requireReadable([for (entry in definition.occurrences) entry.id]);
    } catch (error:Exception) failures.push(name + ": " + '$error');
  }
  public static function main():Void {
    final failures:Array<String> = [];
    final tally = AuditTally();
    var hobber:Null<FlexsplineHobber> = null;
    for (name in BomExport.names()) {
      var machine:MachineAssembly;
      try machine = BomExport.build(name) catch (error:Exception) {
        failures.push(name + " construction: " + '$error');
        continue;
      }
      check(name, machine, failures, tally);
      if (name == "flexspline-hobber" && machine is FlexsplineHobber) hobber = machine;
    }
    check("rke92-vise", materia.machine.milling.Rke92Vise(), failures, tally);
    check("zpp96-workholding", materia.machine.milling.ZppWorkholding(), failures, tally);
    check("zpp52-workholding", materia.machine.milling.ZppWorkholding(60, 60, false), failures, tally);
    check("cnc-router-belt", CncRouterFixture(true), failures, tally);
    check("cnc-router-folded-z", CncRouterFixture(false, true), failures, tally);
    if (hobber == null) {
      failures.push("Enclosure naming audit has no hobber source");
    }
    else {
      try check("hobber-enclosure", HobberEnclosurePreview.cell(hobber).assembly, failures, tally)
      catch (error:Exception) failures.push("hobber-enclosure construction: " + '$error');
    }
    if (failures.length > 0) throw "Occurrence naming audit failed: " + failures.join("; ");
    println('Occurrence names: ${tally.checked} assemblies, ${tally.occurrences} occurrences passed');
  }
}

/** What the audit counted, for its summary. */
private class AuditTally {
  public var checked = 0;
  public var occurrences = 0;

  public function new() {}
}
