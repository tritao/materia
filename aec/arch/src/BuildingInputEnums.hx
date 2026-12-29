package materia.arch;

@:forward(trim, toLowerCase, toUpperCase, length)
enum abstract OptionalFace(String) from String to String {
  var None = "";
  var East = "east";
  var West = "west";
  var North = "north";
  var South = "south";
}

@:forward(trim, toLowerCase, toUpperCase, length)
enum abstract ServiceDevice(String) from String to String {
  var None = "";
  var Board = "board";
  var Socket = "socket";
  var Light = "light";
  var Switch = "switch";
  var Appliance = "appliance";
  var Cabinet = "cabinet";
  var Outlet = "outlet";
  var MainOutlet = "main-outlet";
  var StreetEntry = "street-entry";
  var RoofEntry = "roof-entry";
  var OutdoorUnit = "outdoor-unit";
  var Spare = "spare";
}

@:forward(trim, toLowerCase, toUpperCase, length)
enum abstract TrussPattern(String) from String to String {
  var None = "";
  var Pratt = "PRATT";
  var Howe = "HOWE";
  var Warren = "WARREN";
}

@:forward(trim, toLowerCase, toUpperCase, length)
enum abstract ScheduleGroupBy(String) from String to String {
  var None = "";
  var Material = "material";
  var Storey = "storey";
  var Size = "size";
  var Type = "type";
  var Summary = "summary";
  var Use = "use";
  var Ungrouped = "none";
}

@:forward(trim, toLowerCase, toUpperCase, length)
enum abstract ScheduleCategory(String) from String to String {
  var None = "";
  var Wall = "wall";
  var Roof = "roof";
  var Deck = "deck";
  var Skirting = "skirting";
  var Ceiling = "ceiling";
  var Finish = "finish";
  var WallFinish = "wallfinish";
  var Slab = "slab";
  var Foundation = "foundation";
}

@:forward(trim, toLowerCase, toUpperCase, length)
enum abstract ViewportServices(String) from String to String {
  var None = "";
  var Water = "water";
  var WasteExtract = "waste-extract";
  var Waste = "waste";
  var Extract = "extract";
  var AirConditioning = "air-conditioning";
  var Electrical = "electrical";
  var Telecom = "telecom";
  var Rain = "rain";
  var All = "all";
}

@:forward(trim, toLowerCase, toUpperCase, length)
enum abstract DriverSide(String) from String to String {
  var None = "";
  var Start = "start";
  var Centre = "centre";
  var End = "end";
}

@:forward(trim, toLowerCase, toUpperCase, length)
enum abstract OptionalSteelSide(String) from String to String {
  var None = "";
  var Negative = "negative";
  var Positive = "positive";
}

@:forward(trim, toLowerCase, toUpperCase, length)
enum abstract FurnitureRole(String) from String to String {
  var None = "";
  var Storage = "storage";
  var Corner = "corner";
  var Pantry = "pantry";
  var Sink = "sink";
  var Hob = "hob";
  var Dishwasher = "dishwasher";
  var Fridge = "fridge";
  var Shower = "shower";
  var Wc = "wc";
  var Basin = "basin";
  var Washer = "washer";
  var WaterHeater = "water-heater";
}

@:forward(trim, toLowerCase, toUpperCase, length)
enum abstract LayerFace(String) from String to String {
  var None = "";
  var Interior = "interior";
  var Exterior = "exterior";
  var Cavity = "cavity";
  var Opening = "opening";
}
