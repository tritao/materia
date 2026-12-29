import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.machine.component.Bom;
import materia.machine.component.ComponentValues;
import materia.machine.motion.transmission.GearRackRun;
import materia.machine.motion.transmission.HelicalPinion;
import materia.machine.motion.transmission.RackGeometry;
import materia.machine.structural.LinearMountCleat;
import materia.machine.structural.LinearMountNutCassette;
import materia.machine.structural.LinearMountSteel;
import materia.machine.structural.LinearRackMount;
import materia.machine.structural.MountedElement;
import materia.machine.structural.RectTubeMember;
class RealRackMountTests {
  static var assertions = 0;
  static function check(v:Bool, s:String):Void {
    assertions++;
    if (!v) throw s;
  }
  static function reject(fn:() -> Void, label:String):Void {
    var rejected = false;
    try fn() catch (_:Exception) rejected = true;
    check(rejected, label);
  }
  public static function main():Void {
    reject(() -> {
      materia.machine.assembly.RackMount("host",
        materia.assembly.AssemblyFrames.identity(),
        "missing",
        [{first: "$rack", second: "missing"}]);
    }, "disconnected support rejected");
    reject(() -> {
      materia.machine.assembly.RackMount("$rack",
        materia.assembly.AssemblyFrames.identity(),
        "floating",
        [{first: "$rack", second: "floating"}]);
    }, "rack placeholder cannot serve as host");
    final run = GearRackRun(ComponentValues().setInteger("sections", 4));
    reject(() -> {
      GearRackRun(ComponentValues().setInteger("sections", 17));
    }, "run cannot exceed assembly connector capacity");
    reject(() -> {
      GearRackRun(ComponentValues().setToken("designation",
        "29-15-105").setInteger("sections", 10));
    }, "long source sections respect their larger hole count");
    reject(() -> {
      GearRackRun(ComponentValues().setNumber("finishPinDiameter", 5.7));
    }, "supplier pilot is not a finished locating fit");
    check(run.length == 2000, "whole rack sections");
    check(run.bom.partNumber == run.section.bom.partNumber && run.bom.quantity == 4,
      "run orders four actual catalogue sections");
    final purchases = Bom();
    purchases.addComponent(run);
    purchases.addComponent(run.section);
    purchases.addComponent(GearRackRun(ComponentValues().setInteger("sections",
      2).setNumber("finishPinDiameter",
      6)));
    check(purchases.lines().length == 1 && purchases.quantity(run.section.bom.partNumber) == 7,
      "finished and plain runs aggregate by supplier purchase");
    check(run.section.bom.quantity == 1, "run does not mutate catalogue BOM quantity");
    final ownedMass = materia.machine.assembly.MachineAssembly();
    ownedMass.addComponent("rack", run, materia.assembly.AssemblyFrames.identity());
    check(Math.abs(ownedMass.massProperties().mass - 4 * run.section.massProperties().mass) < 1e-9,
      "section purchase count does not multiply owned run mass twice");

    for (i in 1...5) {
      for (pin in 1...3) run.connector('section$i-pinPilot$pin');
    }
    check(MountedElement.of(run).connectors.length == 16, "all source connectors");
    final cleat = LinearMountCleat();
    final body = cleat.geometry();
    check(body.valid() && body.solidCount() == 1, "cleat is a connected drilled solid");
    body.close();
    check(LinearMountCleat.WALL - LinearMountCleat.WEB_RECESS >= 8.4 - 1e-9,
      "guide-clear recess retains its screened web ligament");
    for (end in ["front", "back"]) {
      final endCleat = LinearMountCleat(ComponentValues().setToken("endBias",
        end));
      final regions = endCleat.stockRegions();
      final station = end == "front" ? -220.0 : 220.0;
      check(endCleat.connection(1000, 400, 400).pass, "asymmetric end cleat retains the full load envelope");
      check(station + regions[0][2] >= -249 && station + regions[0][3] <= 249,
        "end cleats preserve receiver joint gaps");
    }
    final result = cleat.connection(1000, 400, 400);
    check(result.pass, "cleat connection envelope");
    println(materia.project.CanonicalJson.write(result));
    final mesh = RackGeometry.rack(run);
    check(mesh.length == 2000 && mesh.teeth == 400, "run mesh fields");
    final b = materia.machine.assembly.AxisBuilder();
    b.place("host",
      RectTubeMember(100, 100, 6, 700),
      materia.machine.assembly.AxisBuilder.orient(0, -350, -38, [0.0, 0, 1], [0.0, 1, 0]));
    final wheel = HelicalPinion(ComponentValues().setToken("hand",
      "left"));
    final pose = materia.machine.assembly.AxisBuilder.orient(
      -70,
      0,
      58,
      [0.0, 0, 1],
      [1.0, 0, 0]);
    final one = GearRackRun(ComponentValues().setNumber("finishPinDiameter", 6));
    check(one.section.spec.pinPilotMm == 5.7 && one.finishPinDiameter == 6,
      "shop finish retains the supplier pilot dimension");
    reject(() -> {
      b.rackPlacement({id: "y", lower: 0.0, upper: 100.0, initial: 0.0}, wheel, pose,
        materia.machine.testing.MissingValue.like(materia.machine.assembly.RackMount("host",
        materia.machine.assembly.AxisBuilder.orient(0, 0, 0, [0.0, 0, 1], [0.0, 1, 0]),
        "rail",
        [{first: "$rack", second: "rail"}, {first: "rail", second: "host"}])), one);
    }, "rack placement has no unmounted path");
    final built = LinearRackMount.build(b,
      "rackMount",
      {
        axis: {id: "y", lower: 0.0, upper: 100.0, initial: 0.0},
        direction: [0.0, 1, 0],
        pinion: wheel,
        pinionPose: pose,
        rack: one,
        rackId: "rack"
      },
      {
        host: "host",
        tubeId: "host",
        hostFace: materia.machine.assembly.AxisBuilder.orient(0, 0, 12, [0.0, 0, 1], [0.0, 1, 0]),
        serviceFace: materia.machine.assembly.AxisBuilder.orient(50, 0, -38, [0.0, 1, 0], [-1.0, 0, 0])
      });
    check(built.members.length > 0, "physical members");
    check(built.connectionScreens.length == 5, "each actual cleat has a connection check");
    for (row in built.connectionScreens) check(row.result.pass, "all installed cleat variants pass");
    final originalCount = built.mount.contacts.length;
    final copy = built.mount.contacts;
    copy.truncate(0);
    check(built.mount.contacts.length == originalCount, "contact graph is immutable through its public view");
    var changedDatum = built.mount.datum;
    final originalZ = changedDatum.z;
    changedDatum = AssemblyFrame(changedDatum.x, changedDatum.y, changedDatum.z + 100, changedDatum.qx,
      changedDatum.qy, changedDatum.qz, changedDatum.qw);
    check(changedDatum.z == originalZ + 100 && built.mount.datum.z == originalZ,
      "mount datum is immutable through its public view");
    for (id in built.members) {
      if (id.endsWith("Receiver")) {
        final receiver = cast(b.component(id), LinearMountSteel);
        check(receiver.length == 498, "receiver joints retain a 2 mm clearance on the 500 mm rack pitch");
        for (requirement in receiver.mountingRequirements()) {
          check(requirement.componentPath == "rack", "lineage names the installed rack occurrence");
          check(requirement.connectorId.startsWith("section1-"), "lineage names the run connector");
          one.connector(requirement.connectorId);
        }
      }
    }
    final cassettes = [for (id in built.members) if (id.endsWith("NutCassette")) id];
    check(cassettes.length == 5, "each cleat has a real captive-nut cassette");
    for (id in cassettes) {
      final cassette = cast(b.component(id), LinearMountNutCassette);
      check(cassette.compact && cassette.pocketStations().length == 2,
        "compact cassette derives both cleat bolt stations");
      final shape = cassette.geometry();
      check(shape.valid() && shape.solidCount() == 1, "cassette is a connected serviceable solid");
      shape.close();
    }
    materia.machine.assembly.PosedParts.scope(cache -> {
      for (i in 1...6) {
        for (y in [-18, 18]) {
          final layer = "rackMountSection1Cleat" + i + "Replication",
            bolt = "rackMountSection1Cleat" + i + "BaseBolt" + (y < 0 ? 1 : 2);
          check(cache.overlap(b.component(layer), b.zeroPose(layer), b.component(bolt), b.zeroPose(bolt)) < 0.001,
            "bedding clearance follows the placed end-cleat datum: " + bolt);
        }
      }
    });
    final location = materia.machine.assembly.RackMesh.layout({id: "y", lower: 0.0, upper: 100.0, initial: 0.0},
      [0.0, 1, 0],
      wheel,
      pose,
      materia.assembly.AssemblyFrames.compose(b.zeroPose("host"), built.mount.datum),
      one);
    built.mount.validate(b, one, location.pose);
    final webId = "rackMountSection1Cleat1WebBolt1";
    final receiverId = "rackMountSection1Receiver";
    final fit = RackMountInterfaces.threadFit(b, receiverId, webId) ?? throw "Web bolt has no thread fit";
    check(fit.fullThreadTipGapMm >= 1, "assembled web screw retains free usable thread");
    materia.machine.assembly.PosedParts.scope(cache -> RackMountInterfaces.validateThreadSolid(b, cache, fit));
    final originalWeb = b.component(webId);
    b.replaceComponent(webId,
      materia.machine.standard.SocketHeadCapScrew.metric("M6", 25, materia.machine.standard.PropertyClass.Steel109));
    reject(() -> {
      RackMountInterfaces.threadFit(b, receiverId, webId);
    }, "a free drill bottom does not excuse missing full-thread tip clearance");
    b.replaceComponent(webId, originalWeb);
    final baseWrong = materia.assembly.AssemblyFrames.compose(b.zeroPose("host"), built.mount.datum);
    final wrong = AssemblyFrame(baseWrong.x, baseWrong.y, baseWrong.z + 1, baseWrong.qx, baseWrong.qy, baseWrong.qz,
      baseWrong.qw);
    reject(() -> {
      materia.machine.assembly.RackMesh.layout({id: "y", lower: 0.0, upper: 100.0, initial: 0.0},
        [0.0, 1, 0],
        wheel,
        pose,
        wrong,
        one);
    }, "mesh/back-plane mismatch rejected");
    b.place("floating", LinearMountSteel(), materia.assembly.AssemblyFrames.translation(5000, 0, 0));
    final broken = materia.machine.assembly.RackMount("host",
      built.mount.datum,
      "floating",
      [{first: "$rack", second: "floating"}, {first: "floating", second: "host"}]);
    reject(() -> {
      broken.validate(b, one, location.pose);
    }, "geometric air gap rejected despite declared graph");
    println("Physical rack contact graph passes");
    final masses:Array<std.json.JsonValue> = [];
    var total = 0.0;
    for (id in built.members) {
      final part = b.component(id);
      final mass = part.massProperties();
      final f = b.zeroPose(id);
      masses.push(materia.project.CanonicalJson.toJsonValue({
        id: id,
        massKg: mass.mass,
        pose: materia.assembly.AssemblyFrames.record(f)
      }));
      total += mass.mass;
    }
    println("Local mount added mass kg=" + total);
    final output = "build/router-mount-implementation";
    var made = "";
    for (part in output.split("/")) {
      made = made == "" ? part : made + "/" + part;
      if (!std.fs.Files.metadata(made).isOk()) std.fs.Files.createDirectory(made).unwrap();
    }
    std.fs.Files.writeText(output + "/local-mass.json",
      std.json.Json.print(materia.cad.parametric.DocumentCodec.toJsonValue({
        massKg: total,
        members: masses,
        connectionScreens: built.connectionScreens
      }),
      "  ")).unwrap();

    println("RealRackMountTests: " + assertions + " local source/contact assertions passed");
    if (std.process.Environment.arguments().contains("--fixture-only")) return;
    for (bed in [2600.0, 3150.0]) {
      println("Building router " + bed);
      _ = std.io.Stdio.stdout().flush();
      final router = SheetRouter(SheetRouterSpec(bed));
      router.check().throwIfErrors();
      println("Built router " + bed + " components=" + router.components().length);
      _ = std.io.Stdio.stdout().flush();
    }
  }
}
