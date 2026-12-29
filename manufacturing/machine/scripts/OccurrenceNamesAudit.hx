import materia.machine.assembly.MachineAssembly;
import materia.machine.assembly.OccurrenceNames;
import materia.machine.testing.CncRouterFixture;

/** Naming coverage independent of strict BOM/procurement and geometry-integrity failures. */
class OccurrenceNamesAudit {
  @:processWide("counts for this program's summary, on its one thread")
  static var checked = 0;
  @:processWide("counts for this program's summary, on its one thread")
  static var occurrences = 0;
  static function check(name:String, machine:MachineAssembly, failures:Array<String>):Void {
    checked++;
    try {
      final definition = machine.definition();
      occurrences += definition.occurrences.length;
      OccurrenceNames.requireReadable([for (entry in definition.occurrences) entry.id]);
    } catch (error:Exception) failures.push(name + ": " + '$error');
  }
  public static function main():Void {
    final failures:Array<String> = [];
    var hobber:Null<FlexsplineHobber> = null;
    for (name in BomExport.names()) {
      var machine:MachineAssembly;
      try machine = BomExport.build(name) catch (error:Exception) {
        failures.push(name + " construction: " + '$error');
        continue;
      }
      check(name, machine, failures);
      if (name == "flexspline-hobber" && machine is FlexsplineHobber) hobber = machine;
    }
    check("rke92-vise", materia.machine.milling.Rke92Vise(), failures);
    check("zpp96-workholding", materia.machine.milling.ZppWorkholding(), failures);
    check("zpp52-workholding", materia.machine.milling.ZppWorkholding(60, 60, false), failures);
    check("cnc-router-belt", CncRouterFixture(true), failures);
    check("cnc-router-folded-z", CncRouterFixture(false, true), failures);
    if (hobber == null) {
      failures.push("Enclosure naming audit has no hobber source");
    }
    else {
      try check("hobber-enclosure", HobberEnclosurePreview.cell(hobber).assembly, failures)
      catch (error:Exception) failures.push("hobber-enclosure construction: " + '$error');
    }
    if (failures.length > 0) throw "Occurrence naming audit failed: " + failures.join("; ");
    println('Occurrence names: $checked assemblies, $occurrences occurrences passed');
  }
}
