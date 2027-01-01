import materia.arch.HeatLoadReview;
import materia.arch.HeatLoadReview.RoomLoad;
import materia.arch.HeatResistance;
import materia.codes.pt.OesteClimate;
import materia.framing.authoring.FramingPipeline;
import materia.mep.MepAuthoring;
import std.test.Expect;

function house():String return HouseFiles.source("housing-t2.hxon");

function loads(source:String):HeatLoadReview
  return HeatLoadReview.read(FramingPipeline.load(source, extensions: MepAuthoring.extensions()).unwrap(),
    OesteClimate.design()).unwrap();

function room(review:HeatLoadReview, name:String):RoomLoad
  return review.rooms.find(load -> load.room.label == name) ?? throw Exception('Missing $name');

function near(actual:Float, expected:Float):Void Expect.that(Math.abs(actual - expected) < 0.5, '$actual');

@:test function roomLosesHeatThroughEachOutsideFace():Void {
  final review = loads(house());
  final bedroom = room(review, "Bedroom 1");
  Expect.equal(review.rooms.length, 6);
  final wall = FramingPipeline.load(house(),
    extensions: MepAuthoring.extensions()).unwrap().building.storeys[0].walls.find(w -> w.id == "g_b1_w")
    ?? throw Exception("Missing wall");
  // Lining 0.05, bridged wool 1.295, sheathing 0.034, EPS 2.105, render 0.0075 and films 0.17.
  final wallR = HeatResistance.wall(wall.assembly).unwrap();
  Expect.that(Math.abs(wallR - 3.662) < 0.001, '$wallR');
  // The outside walls are 7.8 × 3 m with one window, 1.2 m wide and 1.4 m high, and the night is 18 °C colder.
  near(bedroom.walls, (23.4 - 1.68) / wallR * 18);
  near(bedroom.openings, 1.68 * 1.5 * 18);
  near(bedroom.air, 0.34 * (0.2 * 45.36 + 30) * 18);
  near(bedroom.heating() - bedroom.loss(), 20 * 15.12);
  // The hall has no outside wall.
  Expect.equal(room(review, "Hall").walls, 0.0);
}

@:test function insulationAndShadesLowerTheLoads():Void {
  final base = loads(house());
  final thin =
    loads(house().replace('layer "Continuous insulation" #cb3 {\n      face = "exterior"\n      thickness = 80mm',
    'layer "Continuous insulation" #cb3 {\n      face = "exterior"\n      thickness = 40mm'));
  Expect.that(room(thin, "Bedroom 1").walls > room(base, "Bedroom 1").walls * 1.3);
  final bare = loads(house().replace("shadeProjection = 600mm", "shadeProjection = 0mm"));
  final living = room(base, "Living + kitchen");
  final open = room(bare, "Living + kitchen");
  Expect.equal(open.loss(), living.loss());
  // At 13h, half the sun on the garden door and living window: 5.22 m² × 0.6 × 0.7 × 697 × 0.5.
  near(open.gains[1] - living.gains[1], 764);
}

@:test function unknownMaterialsAreReported():Void {
  final plan = FramingPipeline.load(house().replace('material "EPS"', 'material "Straw"'),
    extensions: MepAuthoring.extensions()).unwrap();
  switch HeatLoadReview.read(plan, OesteClimate.design()) {
    case Ok(_): throw Exception("Expected an error");
    case Err(message): Expect.equal(message, "Missing conductivity for Straw");
  }
}
