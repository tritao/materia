import std.fs.Files;
import std.fs.TempDir;
import std.test.Expect;
import std.time.Instant;

final housingT2M3Source = Embed.text("../../../../framingkit/examples/housing-t2-m3.hxon");
final housingPanelsSource = Embed.text("../../../../framingkit/examples/housing-panels.hxon");

@:test function solidClashCliChecksHousingT2M3WithZeroClashes():Void {
  final dir = TempDir.create("materia-solid-clash-m3-").unwrap();
  defer dir.dispose();
  final housePath = dir.path.join("housing-t2-m3.hxon").toString();
  Files.writeAtomicText(housePath, housingT2M3Source).unwrap();

  final start = Instant.now();
  final report = SolidClashCli.checkPath(housePath).unwrap();
  final elapsedMs = start.elapsed() * 1000.0;

  Expect.equal(report.clashes.length, 0);
  Expect.that(report.memberCount > 100);
  Expect.that(report.serviceCount > 50);
  Expect.that(elapsedMs < 5000.0);

  final summary = SolidClashCli.format(report, false);
  Expect.that(summary.contains("Solid clash review: 0 clashes"));
  final csv = SolidClashCli.format(report, true);
  Expect.that(csv.startsWith("status,service_id,segment,system,piece_id"));
  Expect.equal(SolidClashCli.run([housePath]), 0);
}

@:test function solidClashCliChecksPanelsVariantAndDetectsInjectedClash():Void {
  final dir = TempDir.create("materia-solid-clash-cli-").unwrap();
  defer dir.dispose();
  final housePath = dir.path.join("housing-t2-m3.hxon").toString();
  final variantPath = dir.path.join("housing-panels.hxon").toString();
  Files.writeAtomicText(housePath, housingT2M3Source).unwrap();
  Files.writeAtomicText(variantPath, housingPanelsSource).unwrap();

  final variantReport = SolidClashCli.checkPath(variantPath).unwrap();
  Expect.equal(variantReport.clashes.length, 0);
  Expect.that(variantReport.memberCount > 100);
  Expect.that(variantReport.serviceCount > 50);
  Expect.equal(SolidClashCli.run([variantPath]), 0);

  final badHouse = dir.path.join("clash-probe.hxon").toString();
  final source =
    'Building "Clash Probe" #1 {
  exterior = "e0"
  assembly "Framed" #e0 {
    steelAssembly = "Custom"
    steelCore = 93mm
    steelPreset = "FERMAC-LSF02"
    steelTrack = "FERMAC-LSF01"
    studSpacing = 600mm
    layer "Lining" #e01 { face = "interior" thickness = 12.5mm }
    layer "Sheathing" #e02 { face = "exterior" thickness = 12.5mm }
  }
  level "Ground" #10 {
    elevation = 0mm
    height = 2800mm
    slab = 200mm
    space "Room" #a1 { use = "living" width = 3000mm depth = 3000mm }
  }
  wall "South" #b1 { owner = "a1" face = "south" assembly = "e0" }
  servicePoint "Start" #sp1 { wall = "b1" along = 200mm offset = -50mm height = 1400mm }
  servicePoint "End" #sp2 { wall = "b1" along = 2800mm offset = -50mm height = 1400mm }
  serviceRun "Unpunched Pipe" #sr1 { system = "cold" diameter = 40mm path = ["sp1", "sp2"] }
}
';
  Files.writeAtomicText(badHouse, source).unwrap();

  final clashReport = SolidClashCli.checkPath(badHouse).unwrap();
  Expect.that(clashReport.clashes.length >= 2);
  final summary = SolidClashCli.format(clashReport, false);
  Expect.that(summary.contains("CLASH sr1#1 vs "));
  final csv = SolidClashCli.format(clashReport, true);
  Expect.that(csv.contains("clash,sr1,1,cold,"));
  Expect.equal(SolidClashCli.run([badHouse]), 1);
}
