import materia.cad.ElementNames;
import materia.cad.modeling.Part;
import materia.machine.component.CollisionHullFacet;
import materia.machine.pressbrake.PunchKind;
import materia.machine.pressbrake.PunchProfile;
import materia.machine.pressbrake.ToolClamp;
import materia.machine.pressbrake.ToolClamp.ToolClampMode;
import materia.machine.pressbrake.ToolHorn;
import materia.machine.pressbrake.ToolHornEnd;
import materia.machine.pressbrake.ToolLayout;
import materia.machine.pressbrake.ToolProfile;
import materia.machine.pressbrake.ToolProfiles;
import materia.machine.pressbrake.ToolRow;
import materia.machine.pressbrake.ToolSegment;
import materia.machine.pressbrake.ToolStation;
import materia.machine.pressbrake.ToolingCatalogue;

/** Segment sums and gap intervals remain distinct throughout paired tooling layouts. */
class ToolLayoutTests {
  public static function main():Void run();

  public static function run():Void {
    final punch = Punch(ToolingCatalogue.straight());
    final die = SingleV(ToolingCatalogue.dies()[1]);
    for (length in ToolSegment.standardLengths()) {
      final segment = ToolSegment(punch, length);
      final solid = segment.geometry();
      if (CadKit.shapeValidChecked(solid.shape.borrowHandle()) == 0) throw "Standard segment native validity";
      solid.close();
    }
    final row = ToolRow([ToolSegment(punch, 100), ToolSegment(punch, 50), ToolSegment(punch, 20)],
      [10, 15]);
    if (row.length != 170 || row.span != 195) throw "Segment sum and gap span";
    final positions = row.placements(200);
    if (positions[0].start != 200 || positions[0].end != 300 || positions[1].start != 310 || positions[1].end != 360
      || positions[2].start != 375 || positions[2].end != 395) {
      throw "Gaps determine segment bed intervals";
    }
    final dieRow = ToolRow([ToolSegment(die, 200)], []);
    final dieHulls = CollisionHullFacet.of(ToolSegment(die, 200));
    if (dieHulls == null || dieHulls.hulls.length < 2) throw "Die simulation needs separate convex material pieces";
    for (hull in dieHulls.hulls) {
      // The groove centre one millimetre below the shoulders must remain empty.
      final count = (hull.length / 6).toInt();
      var positive = false;
      var negative = false;
      for (i in 0...count) {
        final next = (i + 1) % count;
        final y = hull[i * 3 + 1];
        final z = hull[i * 3 + 2];
        final cross = (hull[next * 3 + 1] - y) * (-1 - z) - (hull[next * 3 + 2] - z) * -y;
        if (cross > 1e-9) positive = true;
        if (cross < -1e-9) negative = true;
      }
      if (!positive || !negative) throw "Simulation collision hull fills the die groove";
    }
    final first = ToolStation("first", row, dieRow, 200);
    if (first.length != 170 || first.span != 200 || first.end != 400) throw "Paired station reserves both rows";
    final second = ToolStation("second", row, dieRow, 400);
    final layout = ToolLayout(1600, [second, first]);
    if (layout.stations().length != 2) throw "Touching stations fit the bed";
    final process = first.processTooling();
    if (process.vWidth != 12 || process.punchRadius != 0.6
      || process.shoulderRadius != 1) {
      throw "Process contact dimensions derive from installed profiles";
    }
    reject(() -> {
      ToolLayout(1600, [first, ToolStation("overlap", row, dieRow, 399)]);
    }, "overlap");
    reject(() -> {
      ToolLayout(1600, [ToolStation("outside", row, dieRow, 1401)]);
    }, "past bed");
    reject(() -> {
      ToolSegment(punch, 33);
    }, "nonstandard segment");
    reject(() -> {
      ToolRow(row.segments(), [10]);
    }, "missing gap");
    reject(() -> {
      ToolRow(row.segments(), [-1, 0]);
    }, "negative gap");
    reject(() -> {
      ToolStation("wrong", dieRow, row, 0);
    }, "reversed rows");
    for (profile in [Punch(ToolingCatalogue.straight()), Punch(ToolingCatalogue.gooseneck())]) {
      final plain = ToolSegment(profile, 100).geometry();
      final plainVolume = plain.volume();
      plain.close();
      var hornVolume = -1.0;
      for (end in [Left, Right]) {
        final segment = ToolSegment(profile, 100, ToolHorn(end, 20, 25));
        final part = segment.geometry();
        if (CadKit.shapeValidChecked(part.shape.borrowHandle()) == 0) throw "Horn native geometry";
        if (!(part.volume() > 0 && part.volume() < plainVolume)) throw "Horn removes upper end material";
        if (hornVolume > 0 && Math.abs(hornVolume - part.volume()) > 1e-5) throw "Horn ends remove equal volume";
        hornVolume = part.volume();
        var coverVolume = 0.0;
        for (prism in segment.collisionPrisms(0.01)) {
          final atHorn = end == Left ? prism.start < 20 : prism.end > 80;
          if (atHorn) {
            for (point in prism.section.points()) {
              if (point.z
                > 25 + 1e-9) {
                throw "Horn collision prism fills relieved upper end";
              }
            }
          }
          coverVolume += prism.section.area * (prism.end - prism.start);
        }
        if (coverVolume < part.volume() - 1e-5) throw "Horn collision prisms lose material";
        part.close();
      }
    }
    reject(() -> {
      ToolSegment(die, 100, ToolHorn(Left, 20, 25));
    }, "die horn");
    reject(() -> {
      ToolSegment(punch, 20, ToolHorn(Left, 20, 25));
    }, "horn consumes mounting length");
    for (profile in ToolProfiles.catalogueProfiles()) {
      final segment = ToolSegment(profile, 100);
      final recipe = segment.componentType();
      if (recipe == null) throw "Catalogue tooling recipe missing";
      final rebuilt = recipe.create(segment.values());
      if (recipe.key(rebuilt.values()) != recipe.key(segment.values())) throw "Tool segment recipe inputs changed";
      final original = segment.geometry();
      final copy = rebuilt.geometry();
      checkNames(original);
      checkNames(copy);
      if (Math.abs(original.volume() - copy.volume()) > 1e-5) throw "Tool segment recipe geometry changed";
      original.close();
      copy.close();
    }
    for (end in [Left, Right]) {
      final segment = ToolSegment(punch, 100, ToolHorn(end, 20, 25));
      final recipe = segment.componentType();
      if (recipe == null) throw "Horn segment recipe missing";
      final rebuilt = recipe.create(segment.values());
      final original = segment.geometry();
      final copy = rebuilt.geometry();
      checkNames(original);
      checkNames(copy);
      if (Math.abs(original.volume() - copy.volume()) > 1e-5) throw "Horn recipe lost end relief";
      original.close();
      copy.close();
    }
    final reference = ToolingCatalogue.straight();
    final spoof = PunchProfile(reference.id,
      Gooseneck,
      reference.tipRadius,
      reference.includedAngle,
      reference.height,
      reference.upperSection);
    reject(() -> {
      ToolRow([ToolSegment(punch, 100), ToolSegment(Punch(spoof), 100)], [0]);
    }, "different profile specifications sharing an identity");
    if (ToolSegment(Punch(spoof),
      100).componentType() != null) {
      throw "Custom profile reused catalogue identity without matching its specification";
    }
    for (mode in [Manual, Powered]) {
      final clamp = ToolClamp(mode);
      switch clamp.mode {
        case Manual:
          if (mode != ToolClampMode.Manual || clamp.ports().length != 0) throw "Manual clamp interface";
        case Powered:
          if (mode != ToolClampMode.Powered || clamp.ports().length != 4) throw "Powered clamp interface";
          if (clamp.port("lock").kind != Signal || clamp.port("unlock").kind != Signal
            || clamp.port("locked").kind != Signal || clamp.port("air").kind != Pneumatic) {
            throw "Powered clamp signal and air port kinds";
          }
          if (clamp.port("lock").role != Consumer || clamp.port("unlock").role != Consumer
            || clamp.port("locked").role != Supply) {
            throw "Powered clamp command and feedback roles";
          }
      }
      final recipe = clamp.componentType();
      if (recipe == null) throw "Tool clamp recipe missing";
      final rebuilt = recipe.create(clamp.values());
      if (recipe.key(rebuilt.values()) != recipe.key(clamp.values())) throw "Clamp recipe inputs changed";
      final part = rebuilt.geometry();
      if (CadKit.shapeValidChecked(part.shape.borrowHandle()) == 0
        || Math.abs(part.volume() - 120000) > 1e-5) {
        throw "Clamp recipe geometry";
      }
      part.close();
    }
    trace("Tool layout tests passed");
  }

  static function checkNames(part:Part):Void {
    final seen:Map<String, Bool> = [];
    for (name in part.shape.elementNames(CadKit.ShapeKind.Face)) {
      if (!ElementNames.isStrong(name) || seen.exists(name)) throw 'Tooling face name is weak or repeated: $name';
      seen.set(name, true);
    }
  }

  static function reject(action:() -> Void, label:String):Void {
    var rejected = false;
    try {
      action();
    } catch (_:Exception) rejected = true;
    if (!rejected) throw 'Tool layout accepted $label';
  }
}
