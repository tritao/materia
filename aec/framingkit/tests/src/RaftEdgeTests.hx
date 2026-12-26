import bimkit.core.QuantitySchedule;
import bimkit.core.Section;
import deliverykit.HousingMeasures;
import framingkit.RoomCourse;
import std.test.Expect;
import framingkit.authoring.FramingPipeline;

@:test function raftEdgeCoursesWrapTheRaftUnderTheFacade():Void {
  final building = FramingPipeline.load(Embed.text("../../examples/housing-t2-m3.hxon")).unwrap().building;
  final raft = building.raft ?? throw new Exception("Expected a raft");
  Expect.equal(building.raftEdge.length, 12);
  var volume = 0.0;
  for (part in building.raftEdge) {
    Expect.equal(part.bottom, raft.bottom);
    Expect.equal(part.bottom + part.height, raft.top);
    volume += part.volume();
  }
  // Rings around the 10980 x 8580 raft, including the four corners.
  final ring = (10980.0 + 136) * (8580.0 + 136) - 10980.0 * 8580;
  Expect.that(Math.abs(volume - ring * raft.spec.thickness - ring * raft.spec.edgeDrop) < 1);
  final cut = new Section(building, false, 5000);
  Expect.equal(cut.pick(-89, -100) ?? "", raft.id);
  Expect.that((cut.pick(-120, -100) ?? "").startsWith("10:derived:plinth-"));
  // The render oversails the plinth.
  Expect.that(cut.pick(-165, -10) == null);
  Expect.that(cut.pick(-165, 10) != null);
  final courses = RoomCourse.resolve(building).filter(c -> c.role == "plinth");
  Expect.equal(courses.length, 12);
  for (c in courses) Expect.that([2.0, 60.0, 6.0].contains(c.thickness()));
}

@:test function raftExposureLowersTheDownpipeFoot():Void {
  final src = Embed.text("../../examples/housing-t2-m3.hxon");
  function foot(text:String):Float {
    for (part in FramingPipeline.load(text).unwrap().building.roofs[0].trim) for (run in part.runs) {
      final end = run.discharge;
      if (end != null) return end.foot.z;
    }
    throw new Exception("Missing downpipe");
  }
  Expect.equal(foot(src), -50.0);
  Expect.equal(foot(src.replace("raftExposure = 150mm", "raftExposure = 0mm")), 100.0);
  Expect.that(FramingPipeline.load(src.replace("raftExposure = 150mm", "raftExposure = 481mm")).isErr());
  Expect.that(FramingPipeline.load(src.replace('raftEdgeAssembly = "dd1"', 'raftEdgeAssembly = "missing"')).isErr());
  Expect.that(FramingPipeline.load(src.replace("raftThickness = 180mm", "raftThickness = 0mm")).isErr());
}

@:test function raftEdgeIsMeasuredOnceForPricing():Void {
  final m =
    HousingMeasures.read(FramingPipeline.load(Embed.text("../../examples/housing-t2-m3.hxon")).unwrap()).unwrap();
  // Middle of the insulation, 32 mm outside the raft face.
  final perimeter = 2 * (10.98 + 8.58) + 4 * 2 * 0.032;
  Expect.that(Math.abs(m.get("raft_edge_insulation_m2") - perimeter * 0.48) < 0.0001);
}

@:test function raftEdgeLayersStayOutOfTheSkirtingTotal():Void {
  final building = FramingPipeline.load(Embed.text("../../examples/housing-t2-m3.hxon")).unwrap().building;
  final total = new QuantitySchedule(building).summarize().total;
  // Entrance door D01 widened from 900 mm to 1000 mm in ad172b7a95, reducing skirting by 0.10 m.
  Expect.that(Math.abs(total.skirtingM - 69.30) < 0.005);
  // Three courses start 0, 2 and 62 mm outside the raft face.
  final edge = 3 * 2 * (10.98 + 8.58) + 8 * (0.002 + 0.062);
  Expect.that(Math.abs(total.raftEdgeM - edge) < 1e-7);
  Expect.that(Math.abs(total.lengthM - total.skirtingM - edge) < 1e-7);
}
