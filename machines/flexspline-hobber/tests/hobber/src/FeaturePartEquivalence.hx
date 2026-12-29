import hobber.HobberCarriageRib;
import hobber.HobberChipCover;
import hobber.HobberMadePart;
import hobber.HobberYPart;
import hobber.HobberZBellowsPart;
import materia.assembly.AssemblyFrames as F;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.machine.assembly.PosedParts;
import materia.machine.component.MachineComponent;

/**
 * The machine-frame snapshot of the parts this machine designs, which restructuring them must preserve.
 *
 * Every member's world pose, and for each part the hobber designs itself (the classes in `machine/hobber`): its BOM identity,
 * mass, solid properties, route holes, fastening faces and pinned faces, all expressed in the machine frame so that moving
 * a part into its own frame changes nothing here. One record per line, `kind <TAB> key <TAB> name=value ...`,
 * sorted, so a failure diffs readably.
 *
 * Usage: `hl main.hl` compares with the checked-in fixture; `hl main.hl --write [path]` rewrites it.
 * Face counts are reported, not failed: re-expressing a solid as features may legitimately split or merge faces.
 */
class FeaturePartEquivalence {
  static final FIXTURE = "machines/flexspline-hobber/tests/hobber/fixtures/feature-parts-baseline.tsv";

  static function fixture():String return materia.machine.catalog.RepositoryRoot.path(FIXTURE);

  /** Absolute and relative tolerance by value name; anything unlisted is compared exactly. */
  static function tolerance(name:String):{abs:Float, rel:Float} return switch name {
    case "volume" | "area": {abs: 1e-3, rel: 1e-9};
    case "mass": {abs: 1e-6, rel: 1e-9};
    case "ixx" | "ixy" | "ixz" | "iyy" | "iyz" | "izz": {abs: 1.0, rel: 1e-7};
    case "lo" | "hi": {abs: 0.05, rel: 0};
    case _: {abs: 1e-4, rel: 0};
  };

  /** The parts this machine designs itself. */
  static function designed(component:MachineComponent):Null<String> {
    if ((component is HobberMadePart)) return "made";
    if ((component is materia.machine.structural.MineralCasting)) return "casting";
    if ((component is materia.machine.structural.CastInsert)) return "cast-insert";
    if ((component is HobberCarriageRib)) return "rib";
    if ((component is HobberChipCover)) return "chip-cover";
    if ((component is HobberYPart)) return "y-part";
    if ((component is HobberZBellowsPart)) return "z-bellows";
    return null;
  }

  static function n(v:Float):String {
    if (!Math.isFinite(v)) throw "non-finite value in snapshot";
    final r = v.roundTo(6);
    return '${r == 0 ? 0.0 : r}';
  }

  static function frame(prefix:String, f:AssemblyFrame):String {
    final m = F.toRotationMatrix(f);
    return '${prefix}x=${n(f.x)} ${prefix}y=${n(f.y)} ${prefix}z=${n(f.z)} '
      + [for (i in 0...9) '${prefix}r$i=${n(m[i])}'].join(" ");
  }

  static function point(name:String, pose:AssemblyFrame, p:Array<Float>):String {
    final q = F.transformPoint(pose, p[0], p[1], p[2]);
    return '$name=${n(q.x)},${n(q.y)},${n(q.z)}';
  }

  static function vector(name:String, pose:AssemblyFrame, d:Array<Float>):String {
    final q = F.transformVector(pose, d[0], d[1], d[2]);
    return '$name=${n(q.x)},${n(q.y)},${n(q.z)}';
  }

  static function token(s:Null<String>):String return s == null
    ? "-" : s.replace("\t", " ").replace(" ", "_");

  public static function snapshot(machine:FlexsplineHobber):Array<String> {
    final lines:Array<String> = [];
    final poses = machine.solvedPoses();
    var seen = 0;
    for (member in machine.components()) {
      final pose = poses.get(member.id);
      if (pose == null) throw 'No pose for ${member.id}';
      lines.push('pose\t${member.id}\t' + frame("", pose));
      final kind = designed(member.component);
      if (kind == null) continue;
      seen++;
      final c = member.component;
      final bom = c.bom;
      final mass = c.massProperties();
      final part = c.geometry(Preview);
      final placed = PosedParts.moved(part, pose);
      part.close();
      final props = placed.massProperties();
      final box = PosedParts.boxOf(placed);
      final faces = placed.shape.faces().count();
      placed.close();
      final i = props.inertia;
      lines.push('part\t${member.id}\tkind=$kind pn=${token(bom.partNumber)} material=${token(bom.material)} '
        + 'mass=${n(mass.mass)} source=${token(("" + mass.source))} volume=${n(props.volume)} area=${n(props.surfaceArea)} '
        + 'cx=${n(props.centerOfMass.x)} cy=${n(props.centerOfMass.y)} cz=${n(props.centerOfMass.z)} '
        + 'ixx=${n(i.xx)} ixy=${n(i.xy)} ixz=${n(i.xz)} iyy=${n(i.yy)} iyz=${n(i.yz)} izz=${n(i.zz)} '
        + 'lo=${n(box.minX)} lo=${n(box.minY)} lo=${n(box.minZ)} hi=${n(box.maxX)} hi=${n(box.maxY)} hi=${n(box.maxZ)} faces=$faces');
      for (h in c.derivedRouteHoles()) {
        final slotLength = h.slotLength;
        final slotAxis = h.slotAxis;
        lines.push('hole\t${member.id}#${h.id}\tkind=${token(h.kind)} thread=${token(h.thread)} '
          + 'd=${n(h.diameter)} nominal=${n(h.nominal)} fit=${token(h.fit)} depth=${n(h.depth)} '
          + point("at", pose, h.position) + " " + vector("dir", pose, h.direction)
          + ((slotLength == null
          || slotAxis == null) ? "" : ' slot=${n(slotLength)} ' + vector("slotAxis", pose, slotAxis)));
      }
      for (b in c.fasteningFaces()) {
        final holes = b.holes == null ? "holes=-" : [for (h in b.holes) 'hole=${n(h.x)},${n(h.y)}'].join(" ");
        lines.push('face\t${member.id}#${b.id}\trole=${token(("" + b.role))} w=${n(b.width)} h=${n(b.height)} '
          + frame("f", F.compose(pose, b.frame)) + " " + holes);
      }
      for (p in c.pinnedFaces()) {
        lines.push('pin\t${member.id}#${p.id}\td=${n(p.diameter)} depth=${n(p.depth)} through=${p.through} '
          + 'fit=${token(p.fit)} ' + frame("f",
          F.compose(pose, p.frame)) + " " + [for (h in p.holes) 'hole=${n(h.x)},${n(h.y)}'].join(" "));
      }
    }
    if (seen == 0) throw "No designed parts found";
    std.Comparison.sort(lines);
    return lines;
  }

  static function fields(rest:String):Array<{name:String,
    value:String}> return [for (t in rest.split(" ")) if (t != "") {
      final pair = t.splitOnce("=");
      pair == null ? {name: t, value: ""} : {name: pair.before, value: pair.after};
    }];

  static function sameValue(name:String, a:String, b:String):Bool {
    if (a == b) return true;
    final as = a.split(",");
    final bs = b.split(",");
    if (as.length != bs.length) return false;
    final tol = tolerance(name);
    for (k in 0...as.length) {
      final x = Float.parse(as[k].trim()).unwrapOr(Float.NaN);
      final y = Float.parse(bs[k].trim()).unwrapOr(Float.NaN);
      if (Math.isNaN(x) || Math.isNaN(y)) return false;
      if (Math.abs(x - y) > tol.abs + tol.rel * Math.max(Math.abs(x), Math.abs(y))) return false;
    }
    return true;
  }

  /** Differences between two snapshots: failures, and topology notes that are reported only. */
  public static function compare(expected:Array<String>, actual:Array<String>):{
    failures:Array<String>,
    notes:Array<String>
  } {
    function index(lines:Array<String>):Map<String, String> {
      final m = Map<String, String>();
      for (l in lines) {
        final parts = l.split("\t");
        if (parts.length != 3) throw 'Bad snapshot line: $l';
        m.set(parts[0] + "\t" + parts[1], parts[2]);
      }
      return m;
    }
    final e = index(expected), a = index(actual), failures:Array<String> = [], notes:Array<String> = [];
    for (key => expectedRow in e) {
      final got = a.get(key);
      if (got == null) {
        failures.push('missing $key');
        continue;
      }
      final ef = fields(expectedRow), af = fields(got);
      if (ef.length != af.length) {
        failures.push('$key: field count ${ef.length} -> ${af.length}');
        continue;
      }
      for (k in 0...ef.length) {
        final x = ef[k], y = af[k];
        if (x.name != y.name) {
          failures.push('$key: field ${x.name} -> ${y.name}');
          break;
        }
        if (x.name == "faces") {
          if (x.value != y.value) notes.push('$key: faces ${x.value} -> ${y.value}');
        } else if (!sameValue(x.name, x.value, y.value)) failures.push('$key: ${x.name} ${x.value} -> ${y.value}');
      }
    }
    for (key in a.keys()) {
      if (!e.exists(key)) failures.push('extra $key');
    }
    std.Comparison.sort(failures);
    std.Comparison.sort(notes);
    return {failures: failures, notes: notes};
  }

  /** The parts recorded so far really take their geometry and history from their recordings. */
  static function checkRecorded(machine:FlexsplineHobber):Void {
    final expected = [
      "Xbridge" => ["Stock · Ground plate", "Front window", "Fasteners · Derived holes"],
      "XdriveFixedBar" => ["Stock · Ground bar", "Fasteners · Derived holes"],
      "XdriveFloatingBar" => ["Stock · Ground bar", "Fasteners · Derived holes"],
      "ZdriveFixedBar" => ["Stock · Ground bar", "Fasteners · Derived holes"],
      "ZdriveFloatingBar" => ["Stock · Ground bar", "Z running clearance", "Fasteners · Derived holes"],
      "XscaleSeat" => ["Stock · Ground bar", "Housing holes"],
      "ZscaleSeat" => ["Stock · Ground bar", "Housing holes"],
      "ZscaleArm" => ["Arm"],
      "coolantPort" => ["Block", "Coolant bore"],
      "Xrib-leftOuter" => ["Stock · Bright bar"],
      "Xrib-leftInner" => ["Stock · Bright bar"],
      "Xrib-rightInner" => ["Stock · Bright bar"],
      "Xrib-scale" => ["Stock · Bright bar"],
      "chipTray" => ["Chip tray"],
      "ZbellowsLeftLower-fixed" => ["Fixed flange", "Trimmed to host face", "Fasteners · Derived holes"],
      "ZbellowsLeftLower-moving" => ["Moving flange", "Trimmed to host face", "Fasteners · Derived holes"],
      "ZbellowsLeftLower-s1" => ["Loose skin"],
      "XcoverFrontLeft" => ["Blank", "Upstand", "Web", "Foot", "Fasteners · Derived holes"],
      "XcoverRearRight" => ["Blank", "Upstand", "Web", "Foot", "Fasteners · Derived holes"],
      "XfrontCover" => ["Blank", "Front lip", "Tool ports", "Fasteners · Derived holes"],
      "XrearCover" => ["Blank", "Tool ports", "Fasteners · Derived holes"],
      "Xskirt" => ["Blank", "End lip", "Skirt", "Tab riser", "Tab", "Nut clearance", "Fasteners · Derived holes"],
      "electricalPanel" => ["Welded panel"],
      "outboardCarrier" => ["Carrier"],
      "spindleSeat" => ["Block", "Bore and slit", "Swivel clearance", "Clamp screw holes"],
      "Ymodule/base" => ["Swept deck relief"],
      "Ymodule/carriage" => ["Spindle flange relief"],
      "motorCradle" => ["Cradle body", "Slit and rib window", "Servo register and slots", "Jack screw"],
      "Zplate" => ["eRob seat"],
      "bed/casting" => ["Cavities"],
      "column/casting" => ["Cavities"]
    ];
    for (id => steps in expected) {
      final found = [for (member in machine.components()) if (member.id == id) member.component];
      if (found.length != 1) throw 'No member $id';
      final history = found[0].recordedHistory();
      if (history == null) throw '$id does not record its geometry';
      final labels = [for (step in history.steps) step.label];
      for (step in steps) {
        if (!labels.contains(step)) throw '$id history lacks "$step": ${labels.join(", ")}';
      }
      // Recorded geometry names every face strongly and once: drawings, CAM setups and mates refer to faces by name.
      final part = found[0].geometry(Preview);
      final names = part.shape.elementNames(CadKit.ShapeKind.Face);
      part.close();
      final seen = Map<String, Bool>();
      final weak:Array<String> = [];
      for (n in names) {
        if (!materia.cad.ElementNames.isStrong(n) || seen.exists(n)) weak.push(n);
        seen.set(n, true);
      }
      if (weak.length > 0) throw '$id has ${weak.length} weak or repeated face names: ${weak.slice(0, 4).join(" | ")}';
      // A step may make no faces (a relief that clears nothing today); the recording as a whole must.
      var faces = 0;
      for (step in history.steps) faces += step.faces.length;
      if (faces == 0) throw '$id history names no faces';
    }
  }

  public static function main():Void {
    final args = std.process.Environment.arguments();
    final write = args.indexOf("--write");
    final started = std.time.Clock.unixTime();
    final machine = FlexsplineHobber();
    final built = std.time.Clock.unixTime();
    final actual = snapshot(machine);
    checkRecorded(machine);
    final done = std.time.Clock.unixTime();
    final parts = actual.count(l -> l.startsWith("part\t"));
    println('Snapshot: ${actual.length} records, $parts designed parts; build ${(built - started).roundTo(1)} s, '
      + 'snapshot ${(done - built).roundTo(1)} s');
    if (write >= 0) {
      final path = write + 1 < args.length ? args[write + 1] : fixture();
      std.fs.Files.writeText(path, actual.join("\n") + "\n").unwrap();
      println('Wrote $path');
      return;
    }
    final expected = [for (l in std.fs.Files.readText(fixture()).unwrap().split("\n")) if (l != "") l];
    final result = compare(expected, actual);
    for (note in result.notes) println('note: $note');
    for (failure in result.failures) println('FAIL: $failure');
    if (result.failures.length > 0) throw '${result.failures.length} feature-part equivalence differences';
    println('Feature-part equivalence: ${expected.length} records match (${result.notes.length} topology notes)');
  }
}
