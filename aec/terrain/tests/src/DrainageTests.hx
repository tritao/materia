import geokit.SurveyFrame;
import std.test.Expect;
import materia.terrain.ChannelCut.ChannelProfile;
import materia.terrain.Drainage;
import materia.terrain.Drainage.DrainSpec;
import materia.terrain.Earthworks;
import materia.terrain.Grading;
import materia.terrain.Terrain;
import materia.terrain.Terrain.SurveyPoint;

/** A 12 m by 8 m plot falling 100 mm per metre to the west. A channel can run along its south edge. */
function plot(foot:String = "Outfall"):Terrain
  return Terrain.create("t", SurveyFrame(0, 0, 0, 0), [
    SurveyPoint("p0", foot, 0, 0, 0),
    SurveyPoint("p1", "Head", 12000, 0, 1200),
    SurveyPoint("p2", "NE", 12000, 8000, 1200),
    SurveyPoint("p3", "NW", 0, 8000, 0)
  ], 500).unwrap();

function platform(south:Float, edge:String = "vertical", slope:Float = 0):Grading
  return Grading(true, 4000, south, 3000, 2000, slope, 0, edge, 1, 200, 0);

function drain(site:Terrain, level:Float, ?grading:Grading, ?profile:ChannelProfile):Result<Drainage, String> {
  final surface = Earthworks.create(site, [], grading == null ? null : level, grading).unwrap();
  return Drainage.create(site, surface, DrainSpec("p0", "p1 p0", profile));
}

function message(result:Result<Drainage, String>):String return switch result {
  case Ok(_): "";
  case Err(text): text;
}

@:test function channelBesidePlatform():Void {
  final site = plot();
  final whole = drain(site, 0).unwrap();
  final expected = Math.sqrt(12000.0 * 12000 + 1200 * 1200) / 1000;
  Expect.that(Math.abs(whole.channelM - expected) < 1e-9);
  for (edge in ["vertical", "batter", "retained"]) {
    final d = drain(site, 500, platform(4000, edge)).unwrap();
    Expect.that(Math.abs(d.channelM - expected) < 1e-9);
    // The channel passes the nodes in line with the platform's sides, all the way to its outlet.
    var at = d.nodes.find(n -> n.surveyId == "p1") ?? throw Exception("Missing channel head");
    var passed = 0;
    while (at.next >= 0) {
      Expect.that(at.channel && at.point.y == 0);
      final next = d.nodes[at.next];
      Expect.that(next.point.x < at.point.x && next.point.z < at.point.z);
      at = next;
      if (at.surveyId == "") passed++;
    }
    Expect.equal(at.surveyId, "p0");
    Expect.that(at.outlet && passed >= 2);
  }
}

@:test function channelOverPlatform():Void {
  final site = plot();
  // Banks around level ground reach the channel, which would stand still on the platform.
  Expect.equal(message(drain(site, 500, platform(-1000, "batter"))), "Channel must fall downhill to Outfall");
  Expect.equal(message(drain(site, 500, platform(-1000))), "Channel crosses a vertical grade edge before Outfall");
  // Falling at 5 % from the ground's own height at its west side, the platform keeps the channel falling.
  final profile = ChannelProfile(400, 300, 0);
  final d = drain(site, 400, platform(-1000, "batter", 5), profile).unwrap();
  final cut = d.cut ?? throw Exception("Missing channel cut");
  final work = Earthworks.create(site, [], 400, platform(-1000, "batter", 5), null, {channels: cut}).unwrap();
  // The bed follows the graded surface 300 mm down, not the straight line between the survey points.
  Expect.that(Math.abs((work.sample(6000, 100)?.point?.z ?? 0) - 200) < 1e-6);
  Expect.that(Math.abs((work.sample(2000, 100)?.point?.z ?? 0) + 100) < 1e-6);
}

@:test function pointNames():Void {
  Expect.equal(message(drain(plot(""), 500, platform(-1000, "batter"))), "Channel must fall downhill to #p0");
  final site = plot();
  final surface = Earthworks.create(site, [], null).unwrap();
  Expect.equal(message(Drainage.create(site, surface, DrainSpec("p9", ""))), "Unknown drainage point #p9");
  Expect.equal(message(Drainage.create(site, surface, DrainSpec("", "p0 p1"))),
    "Channel must fall downhill to Head");
}
