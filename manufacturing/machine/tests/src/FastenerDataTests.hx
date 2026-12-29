import materia.cad.threads.ThreadSpec;
import materia.machine.component.CollisionHullFacet;
import materia.machine.component.ComponentValues;
import materia.machine.motion.LeadScrewThread;
import materia.machine.motion.LeadScrewThread.LeadScrewHand;
import materia.machine.motion.LeadScrewThread.LeadScrewThreadFamily;
import materia.machine.standard.FastenerTightening;
import materia.machine.standard.HexBolt;
import materia.machine.standard.PropertyClass;
import materia.machine.standard.PropertyClass.PropertyClasses;
import materia.machine.standard.ScrewFastener;
import materia.machine.standard.SocketHeadCapScrew;

/** Drives, mechanical classes and cited tightening data are stated independently of B-rep geometry. */
class FastenerDataTests {
  static var assertions = 0;

  public static function main():Void run();

  public static function run():Void {
    assertions = 0;
    checkSocketHulls();
    for (size in SocketHeadCapScrew.catalog().designations()) {
      final screw = SocketHeadCapScrew.metric(size, 40);
      checkFastener(screw, size);
      switch screw.drive {
        case HexSocket(mm):
          near(mm, screw.spec.socketSize, "socket size from screw");
        default:
          throw "Cap screw needs a hex socket";
      }
      for (token in PropertyClasses.tokens()) {
        final type = SocketHeadCapScrew.recipeType();
        final values = ComponentValues().setToken("size", size).setToken("propertyClass", token);
        final first = cast(type.create(values), SocketHeadCapScrew);
        final restored = cast(type.create(first.values()), SocketHeadCapScrew);
        check(first.propertyClass == PropertyClasses.parse(token), "recipe states property class");
        check(first.bom.material == PropertyClasses.material(first.propertyClass), "class supplies material");
        check(first.bom.partNumber == restored.bom.partNumber, "class survives recipe round trip");
        check(first.tightening().torqueNm > 0, "cited row for each offered class");
      }
    }
    for (size in HexBolt.catalog().designations()) {
      final bolt = HexBolt.metric(size, 30);
      checkFastener(bolt, size);
      switch bolt.drive {
        case HexHead(mm):
          near(mm, bolt.spec.acrossFlats, "wrench size from bolt");
        default:
          throw "Bolt needs a hex head";
      }
    }
    final steel = SocketHeadCapScrew.metric("M6", 25).tightening();
    near(steel.torqueNm, 16.5, "published M6 class 12.9 assembly torque, Nm");
    near(steel.preloadN, 15650, "published M6 class 12.9 preload, N");
    near(steel.friction, 0.125, "steel row friction");
    final stainless = HexBolt.metric("M6", 25, A270).tightening();
    near(stainless.torqueNm, 5.9, "published A2-70 torque");
    near(stainless.preloadN, 6850, "stainless kN converted to N");
    near(stainless.friction, 0.1, "stainless row friction");
    for (key in FastenerTightening.catalog().designations()) {
      check(FastenerTightening.catalog().metadata(key).source.startsWith("https://"),
        "row has published source");
    }
    final fine = materia.machine.standard.FastenerThreads.metric(6, 0.75);
    final metric = ThreadSpec("M6", 6, 1);
    check(metric.toleranceClass == "6g" && metric.mating().toleranceClass == "6H", "metric mating tolerances");
    check(metric.matches(metric.mating()) && !metric.matches(fine), "nominal mating dimensions and fine pitch");
    check(fine.designation == "M6x0.75", "fine designation retains pitch");
    var absent = false;
    try {
      FastenerTightening.forThread(fine, Steel129);
    } catch (error:Exception) absent = '$error'.contains("No published tightening row");
    check(absent, "absent fine row reports instead of inventing a torque");
    var oldInputRejected = false;
    try {
      SocketHeadCapScrew.recipeType().create(ComponentValues().setToken("material", "steel C45"));
    } catch (error:Exception) oldInputRejected = '$error'.contains("Unknown component input");
    check(oldInputRejected, "obsolete free-text material recipe input is rejected");
    var inconsistentMaterialRejected = false;
    try SocketHeadCapScrew.metric("M6",
      25).setMaterial("aluminium 6061") catch (error:Exception) inconsistentMaterialRejected =
      '$error'.contains("determined by property class");
    check(inconsistentMaterialRejected, "mechanical class cannot contradict physical material");
    final saved = materia.machine.assembly.MachineAssembly();
    saved.addComponent("screw", SocketHeadCapScrew.metric("M6", 25, Steel109));
    saved.addComponent("bolt", HexBolt.metric("M6", 25, A270));
    final loaded = materia.machine.assembly.MachineAssembly.decode(saved.encode());
    for (entry in loaded.components()) {
      final fastener = cast(entry.component, ScrewFastener);
      check(fastener.fastenerClass() == (entry.id == "screw" ? Steel109 : A270), "class survives machine format");
    }
    final drive = SocketHeadCapScrew.metric("M6", 25).drive;
    final document = materia.cad.parametric.Document();
    final root = materia.machine.document.MachineAssemblyDocuments.defineAssembly(document, saved);
    final reopened = materia.cad.parametric.DocumentCodec.decode(materia.cad.parametric.DocumentCodec.encode(document));
    final rebuilt = materia.machine.document.MachineAssemblyDocuments.rebuildAssembly(reopened.element(root.id));
    for (entry in rebuilt.components()) {
      final fastener = cast(entry.component, ScrewFastener);
      check(fastener.fastenerClass() == (entry.id == "screw" ? Steel109 : A270), "class survives CadKit document");
    }
    reopened.close();
    document.close();
    final decodedDrive:materia.machine.standard.ScrewDrive =
      std.wire.JsonWire.decode<materia.machine.standard.ScrewDrive>(std.wire.JsonWire.encode(drive)).unwrap();
    switch decodedDrive {
      case HexSocket(mm):
        near(mm, 5, "drive size survives wire format");
      default:
        throw "Drive changed in wire format";
    }
    for (family in [MetricTrapezoidal, Acme, Ball]) {
      for (hand in [RightHand, LeftHand]) {
        // The synthetic ball race states its root; nominal thread facts do not depend on it.
        final raceRoot:Null<Float> = family == Ball ? 10.0 : null;
        final lead = LeadScrewThread(family, 12, 2, 4, hand, raceRoot);
        final spec = lead.threadSpec();
        near(spec.pitch * spec.starts, lead.lead, "shared lead");
        check(spec.hand == (hand == RightHand
          ? materia.project.ThreadSpecData.ThreadHand.RightHand : materia.project.ThreadSpecData.ThreadHand.LeftHand),
          "shared hand");
        check(spec.internal == false, "lead screw is external");
      }
    }
    trace('Fastener data: $assertions assertions passed');
  }

  static function checkSocketHulls():Void {
    function hulls(screw:SocketHeadCapScrew):Array<Array<Float>>
      return (CollisionHullFacet.of(screw) ?? throw Exception("Missing screw collision hulls")).hulls;
    function checkBounds(pieces:Array<Array<Float>>, length:Float, height:Float):Void {
      var low = 0.0;
      var high = 0.0;
      for (piece in pieces) {
        for (i in 0...(piece.length / 3).toInt()) {
          low = Math.min(low, piece[i * 3 + 2]);
          high = Math.max(high, piece[i * 3 + 2]);
        }
      }
      near(low, -length, "individual screw length");
      near(high, height, "socket head height");
    }
    final first = hulls(SocketHeadCapScrew.metric("M8", 16));
    checkBounds(first, 16, 8);
    final ring = first[first.length - 1];
    final original = ring[0];
    ring[0] += 100;
    final longer = hulls(SocketHeadCapScrew.metric("M8", 50));
    checkBounds(longer, 50, 8);
    near(longer[longer.length - 1][0], original, "screws must own independent socket vertices");
    checkBounds(hulls(SocketHeadCapScrew.lowHead("M8", 16)), 16, 5);
    checkBounds(hulls(SocketHeadCapScrew.metric("M8", 16)), 16, 8);
  }

  static function checkFastener(fastener:ScrewFastener, size:String):Void {
    final thread = fastener.threadSpec();
    check(thread.designation == size && !thread.internal, "catalog external thread");
    check(fastener.screwDrive() != null, "catalog drive");
    check(fastener.tightening().torqueNm > 0 && fastener.tightening().preloadN > 0, "catalog default tightening");
  }
  static function near(a:Float, b:Float, message:String):Void check(Math.abs(a - b) < 1e-6, message);
  static function check(value:Bool, message:String):Void {
    assertions++;
    if (!value) throw message;
  }
}
