import cadkit.threads.ThreadSpec;
import machinekit.component.CollisionHullFacet;
import machinekit.component.ComponentValues;
import machinekit.motion.LeadScrewThread;
import machinekit.motion.LeadScrewThread.LeadScrewHand;
import machinekit.motion.LeadScrewThread.LeadScrewThreadFamily;
import machinekit.standard.FastenerTightening;
import machinekit.standard.HexBolt;
import machinekit.standard.PropertyClass;
import machinekit.standard.PropertyClass.PropertyClasses;
import machinekit.standard.ScrewFastener;
import machinekit.standard.SocketHeadCapScrew;

/** Drives, mechanical classes and cited tightening data are stated independently of B-rep geometry. */
class FastenerDataTests {
  static var assertions = 0;

  public static function main():Void run();

  public static function run():Void {
    assertions = 0;
    checkSocketHulls();
    for (size in SocketHeadCapScrew.catalog().designations()) {
      var screw = SocketHeadCapScrew.metric(size, 40);
      checkFastener(screw, size);
      switch screw.drive {
        case HexSocket(mm):
          near(mm, screw.spec.socketSize, "socket size from screw");
        default:
          throw "Cap screw needs a hex socket";
      }
      for (token in PropertyClasses.tokens()) {
        var type = SocketHeadCapScrew.recipeType();
        var values = new ComponentValues().setToken("size", size).setToken("propertyClass", token);
        var first = cast(type.create(values), SocketHeadCapScrew);
        var restored = cast(type.create(first.values()), SocketHeadCapScrew);
        check(first.propertyClass == PropertyClasses.parse(token), "recipe states property class");
        check(first.bom.material == PropertyClasses.material(first.propertyClass), "class supplies material");
        check(first.bom.partNumber == restored.bom.partNumber, "class survives recipe round trip");
        check(first.tightening().torqueNm > 0, "cited row for each offered class");
      }
    }
    for (size in HexBolt.catalog().designations()) {
      var bolt = HexBolt.metric(size, 30);
      checkFastener(bolt, size);
      switch bolt.drive {
        case HexHead(mm):
          near(mm, bolt.spec.acrossFlats, "wrench size from bolt");
        default:
          throw "Bolt needs a hex head";
      }
    }
    var steel = SocketHeadCapScrew.metric("M6", 25).tightening();
    near(steel.torqueNm, 16.5, "published M6 class 12.9 assembly torque, Nm");
    near(steel.preloadN, 15650, "published M6 class 12.9 preload, N");
    near(steel.friction, 0.125, "steel row friction");
    var stainless = HexBolt.metric("M6", 25, A270).tightening();
    near(stainless.torqueNm, 5.9, "published A2-70 torque");
    near(stainless.preloadN, 6850, "stainless kN converted to N");
    near(stainless.friction, 0.1, "stainless row friction");
    for (key in FastenerTightening.catalog().designations()) {
      check(FastenerTightening.catalog().metadata(key).source.startsWith("https://"),
        "row has published source");
    }
    var fine = machinekit.standard.FastenerThreads.metric(6, 0.75);
    var metric = new ThreadSpec("M6", 6, 1);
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
      SocketHeadCapScrew.recipeType().create(new ComponentValues().setToken("material", "steel C45"));
    } catch (error:Exception) oldInputRejected = '$error'.contains("Unknown component input");
    check(oldInputRejected, "obsolete free-text material recipe input is rejected");
    var inconsistentMaterialRejected = false;
    try SocketHeadCapScrew.metric("M6",
      25).setMaterial("aluminium 6061") catch (error:Exception) inconsistentMaterialRejected =
      '$error'.contains("determined by property class");
    check(inconsistentMaterialRejected, "mechanical class cannot contradict physical material");
    var saved = new machinekit.assembly.MachineAssembly();
    saved.addComponent("screw", SocketHeadCapScrew.metric("M6", 25, Steel109));
    saved.addComponent("bolt", HexBolt.metric("M6", 25, A270));
    var loaded = machinekit.assembly.MachineAssembly.decode(saved.encode());
    for (entry in loaded.components()) {
      var fastener = cast(entry.component, ScrewFastener);
      check(fastener.fastenerClass() == (entry.id == "screw" ? Steel109 : A270), "class survives machine format");
    }
    var drive = SocketHeadCapScrew.metric("M6", 25).drive;
    var document = new cadkit.parametric.Document();
    var root = machinekit.document.MachineAssemblyDocuments.defineAssembly(document, saved);
    var reopened = cadkit.parametric.DocumentCodec.decode(cadkit.parametric.DocumentCodec.encode(document));
    var rebuilt = machinekit.document.MachineAssemblyDocuments.rebuildAssembly(reopened.element(root.id));
    for (entry in rebuilt.components()) {
      var fastener = cast(entry.component, ScrewFastener);
      check(fastener.fastenerClass() == (entry.id == "screw" ? Steel109 : A270), "class survives CadKit document");
    }
    reopened.close();
    document.close();
    var decodedDrive:machinekit.standard.ScrewDrive =
      std.wire.JsonWire.decode<machinekit.standard.ScrewDrive>(std.wire.JsonWire.encode(drive)).unwrap();
    switch decodedDrive {
      case HexSocket(mm):
        near(mm, 5, "drive size survives wire format");
      default:
        throw "Drive changed in wire format";
    }
    for (family in [MetricTrapezoidal, Acme, Ball]) {
      for (hand in [RightHand, LeftHand]) {
        // The synthetic ball race states its root; nominal thread facts do not depend on it.
        var raceRoot:Null<Float> = family == Ball ? 10.0 : null;
        var lead = new LeadScrewThread(family, 12, 2, 4, hand, raceRoot);
        var spec = lead.threadSpec();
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
      return (CollisionHullFacet.of(screw) ?? throw new Exception("Missing screw collision hulls")).hulls;
    function checkBounds(pieces:Array<Array<Float>>, length:Float, height:Float):Void {
      var low = 0.0, high = 0.0;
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
    var thread = fastener.threadSpec();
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
