import materia.machine.testing.MobileWeldStationsFixture;
import materia.machine.testing.MobileWelderCellFixture;
import materia.machine.testing.MobileWelderPreviewFixture;
import materia.process.WeldingArtifact;

class MobileWelderStationTests {
  public static function main():Void {
    final cell = MobileWelderCellFixture();
    final scene = MobileWelderPreviewFixture.design(cell);
    final steps = MobileWeldStationsFixture(cell, scene).mission();
    var stations = 0;
    var registrations = 0;
    final seams:Map<String, Bool> = Map();
    for (step in steps) {
      if (step.kind == "goTo") stations++;
      if (step.kind == "findWork") {
        registrations++;
        if (step.contactWork == null) throw "Every mobile station needs its CAD contact-registration job";
      }
      if (step.kind == "weld") {
        final weld = WeldingArtifact.weld(step);
        if (weld == null) throw "A mobile weld step has no CAD path";
        for (segment in weld.path) {
          if (seams.exists(segment.seam)) throw 'Mobile station plan repeats seam ${segment.seam}';
          seams.set(segment.seam, true);
        }
      }
    }
    var seamCount = 0;
    for (_ in seams.keys()) seamCount++;
    if (stations == 0 || registrations != stations || seamCount
      != 10) {
      throw 'Mobile station plan has $stations stations, $registrations registrations and $seamCount seams';
    }
    println('Mobile station plan: $stations stations, $seamCount unique CAD seams and checked registration returns');
  }
}
