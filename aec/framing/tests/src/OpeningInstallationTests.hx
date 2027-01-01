import materia.framing.OpeningInstallation;
import materia.framing.authoring.FramingPipeline;
import materia.mep.MepAuthoring;
import std.test.Expect;

@:test function installationPartsFollowTheLinedOpening():Void {
  final level = HouseFiles.load("housing-t2.hxon").building.storeys[0];
  final ids:Map<String, Bool> = [];
  var count = 0;
  var brackets = 0;
  for (w in level.walls) {
    for (o in w.openings) {
      final parts = OpeningInstallation.parts(w, o);
      if (w.assembly.id != "c2") {
        Expect.equal(parts.length, 0);
        continue;
      }
      for (p in parts) {
        Expect.that(!ids.exists(p.id) && p.volume() > 0);
        ids.set(p.id, true);
        count++;
      }
      final clips = parts.filter(p -> p.role == "bracket");
      brackets += clips.length;
      Expect.equal(clips.length, if (o.height == 2100) 8 else if (o.height == 600) 4 else 6);
      final support = parts.find(p -> p.role == (o.kind == "door" ? "threshold-support" : "sill-support"))
        ?? throw Exception("Missing bearing strip");
      Expect.equal(support.volume(), o.width * (o.kind == "door" ? 153.0 * 9 - 30 : 153.0 * 10));
      Expect.equal(support.station, o.along - w.startTrim);
      final tray = parts.find(p -> p.role == "drain-tray") ?? throw Exception("Missing tray");
      final datum = o.cutBase() - (o.kind == "door" ? 1 : 0);
      if (o.kind == "door") {
        final seal = parts.find(p -> p.role == "threshold-membrane") ?? throw Exception("Missing membrane");
        Expect.equal(seal.volume(), o.width * 153.0);
        Expect.equal(tray.outline[7][0] - tray.outline[0][0], 30.0);
      }
      Expect.equal(tray.outline[0][1], datum);
      Expect.equal(tray.outline[1][1], datum - 5);
      Expect.equal(tray.outline[1][0], o.kind == "door" ? -25.0 : -40.0);
      for (c in clips) {
        Expect.equal(c.volume(), 40.0 * (4 * 21 + 2 * 6));
        Expect.that(c.station > o.sill && c.station + c.length < o.sill + o.height);
      }
    }
  }
  Expect.equal(count, 156);
  Expect.equal(brackets, 50);
}

@:test function installationIsOptionalAndRejectsImpossibleGeometry():Void {
  final source = HouseFiles.source("housing-t2.hxon");
  final disabled = FramingPipeline.load(source.replace("bracketPitch = 600mm", "").replace("jointWidth = 6mm",
    ""), extensions: MepAuthoring.extensions()).unwrap();
  Expect.equal(OpeningInstallation.csv(disabled.building).trim().split("\n").length, 1);
  Expect.that(FramingPipeline.load(source.replace("bracketPitch = 600mm", "bracketPitch = 30mm"),
    extensions: MepAuthoring.extensions()).isErr());
  Expect.that(FramingPipeline.load(source.replace("installationGap = 10mm", "installationGap = 5mm"),
    extensions: MepAuthoring.extensions()).isErr());
  final closer = FramingPipeline.load(source.replace("bracketPitch = 600mm", "bracketPitch = 450mm"),
    extensions: MepAuthoring.extensions()).unwrap();
  Expect.equal(OpeningInstallation.csv(closer.building).trim().split("\n").length, 165);
}
