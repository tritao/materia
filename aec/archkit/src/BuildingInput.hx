package archkit;

import runtime.TypeInfo;
import runtime.TypeInfo.TypeInfoNode;
import std.json.JsonField;
import std.json.JsonObject;
import std.json.JsonValue;
import std.schema.BlockHeader;
import std.schema.Quantity as QuantityValue;
import std.schema.Schema;
import std.schema.meta.Block;
import std.schema.meta.Choice;
import std.schema.meta.Default;
import std.schema.meta.Doc;
import std.schema.meta.Labels;
import std.schema.meta.Quantity;
import std.schema.meta.Reference;
import std.wire.JsonSchema;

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

@:Labels(1)
struct UseInput {
  @:Labels(1)
  public final header:BlockHeader;
  @:Doc("Canonical component ID resolved against AecComponentRegistry.")
  public final component:String;
  public final version:Null<String>;
  public final sha256:Null<String>;
}

@:Labels(1)
struct SetInput {
  @:Labels(1)
  public final header:BlockHeader;
  public final value:JsonValue;
}

@:Labels(1)
struct HostInput {
  @:Labels(1)
  public final header:BlockHeader;
  public final value:JsonValue;
}

@:Labels(1)
struct ComponentInput {
  @:Labels(1)
  public final header:BlockHeader;
  @:Reference("use")
  public final of:String;
  @:Default("\"\"")
  public final face:OptionalFace;
  @:Quantity("length")
  public final along:Null<QuantityValue>;
  @:Quantity("length")
  public final fromEnd:Null<QuantityValue>;
  @:Quantity("length")
  public final height:Null<QuantityValue>;
  @:Quantity("length")
  @:Default("0mm")
  public final x:QuantityValue;
  @:Quantity("length")
  @:Default("0mm")
  public final y:QuantityValue;
  @:Quantity("length")
  @:Default("0mm")
  public final z:QuantityValue;
  @:Quantity("angle")
  @:Default("0deg")
  public final yaw:QuantityValue;
  public final set:Array<SetInput>;
  public final host:Array<HostInput>;
}

@:Labels(1)
struct PartInput {
  @:Labels(1)
  public final header:BlockHeader;
  @:Quantity("length")
  public final x:QuantityValue;
  @:Quantity("length")
  public final y:QuantityValue;
  @:Quantity("length")
  public final width:QuantityValue;
  @:Quantity("length")
  public final depth:QuantityValue;
}

@:Labels(1)
struct FurnitureInput {
  @:Labels(1)
  public final header:BlockHeader;
  @:Quantity("length")
  @:Default("0mm")
  public final x:QuantityValue;
  @:Quantity("length")
  @:Default("0mm")
  public final y:QuantityValue;
  @:Quantity("length")
  public final width:QuantityValue;
  @:Quantity("length")
  public final depth:QuantityValue;
  @:Default("\"\"")
  public final face:OptionalFace;
  @:Quantity("length")
  public final along:Null<QuantityValue>;
  @:Quantity("length")
  public final fromEnd:Null<QuantityValue>;
  @:Quantity("length")
  @:Default("0mm")
  public final clearance:QuantityValue;
  @:Reference("furniture")
  public final after:Null<String>;
  @:Default("\"\"")
  @:Doc("What the item is, so quantities can count it. Leave it out for loose furniture.")
  public final role:FurnitureRole;
}

@:Labels(1)
struct SpaceInput {
  @:Reference("assembly")
  public final wallFinish:Null<String>;
  @:Reference("assembly")
  public final floorFinish:Null<String>;
  @:Reference("assembly")
  public final ceilingAssembly:Null<String>;
  @:Quantity("length")
  @:Default("0mm")
  public final ceilingHeight:QuantityValue;
  @:Reference("assembly")
  public final skirtingAssembly:Null<String>;
  @:Quantity("length")
  @:Default("100mm")
  public final skirtingHeight:QuantityValue;
  public final part:Array<PartInput>;
  public final furniture:Array<FurnitureInput>;
  public final door:Array<DoorInput>;
  public final window:Array<WindowInput>;
  public final servicePoint:Array<ServicePointInput>;
  public final serviceBox:Array<ServiceBoxInput>;
  public final component:Array<ComponentInput>;
  @:Labels(1)
  public final header:BlockHeader;
  public final number:String = "";
  public final use:String;
  @:Quantity("length")
  @:Default("0mm")
  public final x:QuantityValue;
  @:Quantity("length")
  @:Default("0mm")
  public final y:QuantityValue;
  @:Quantity("length")
  public final width:QuantityValue;
  @:Quantity("length")
  public final depth:QuantityValue;
}

@:Labels(1)
struct PartitionInput {
  @:Labels(1)
  public final header:BlockHeader;
  @:Quantity("length")
  public final startX:QuantityValue;
  @:Quantity("length")
  public final startY:QuantityValue;
  @:Quantity("length")
  public final endX:QuantityValue;
  @:Quantity("length")
  public final endY:QuantityValue;
  @:Reference("assembly")
  public final assembly:String;
  public final door:Array<DoorInput>;
  public final window:Array<WindowInput>;
  public final baseRun:Array<BaseRunInput>;
  public final steelMachining:Array<SteelMachiningInput>;
  public final panelBreak:Array<PanelBreakInput>;
  public final backingStud:Array<BackingStudInput>;
  public final moveStud:Array<MoveStudInput>;
  public final suppressStud:Array<SuppressStudInput>;
  public final steelPreset:String = "";
  @:Quantity("length")
  @:Default("400mm")
  public final studSpacing:QuantityValue;
  public final steelTrack:String = "";
  public final steelRoofHead:Bool = false;
  @:Choice("auto,yes,no")
  public final bearing:String = "auto";
  @:Choice("none,floor,foundation,strip,raft")
  public final steelBase:String = "none";
  @:Choice("R48,R40")
  public final steelRivet:String = "R48";
  @:Quantity("length")
  @:Default("600mm")
  public final steelPitch:QuantityValue;
  @:Quantity("length")
  @:Default("100mm")
  public final steelEndDistance:QuantityValue;
  @:Quantity("length")
  @:Default("8mm")
  public final steelEdgeDistance:QuantityValue;
  @:Choice("negative,positive")
  public final steelFlangeSide:String = "negative";
  @:Choice("owner,mate")
  public final steelRowSide:String = "owner";
  @:Choice("none,rising,falling,cross")
  public final steelBrace:String = "none";
  @:Quantity("length")
  @:Default("30mm")
  public final steelBraceWidth:QuantityValue;
  @:Quantity("length")
  @:Default("1mm")
  public final steelBraceGauge:QuantityValue;
  @:Quantity("length")
  @:Default("0mm")
  public final steelBridgeHeight:QuantityValue;
  @:Quantity("length")
  @:Default("0mm")
  public final steelBlockHeight:QuantityValue;
  @:Quantity("length")
  @:Default("0mm")
  public final steelBlockSpacing:QuantityValue;
  @:Default("\"\"")
  public final steelExterior:OptionalSteelSide;
}

@:Labels(1)
struct BaseRunInput {
  @:Labels(1)
  public final header:BlockHeader;
  @:Quantity("length")
  @:Default("0mm")
  public final along:QuantityValue;
  public final count:Int;
  @:Choice("negative,positive")
  public final side:String = "positive";
}

@:Labels(1)
struct RoomInput {
  @:Reference("assembly")
  public final wallFinish:Null<String>;
  @:Reference("assembly")
  public final floorFinish:Null<String>;
  @:Reference("assembly")
  public final ceilingAssembly:Null<String>;
  @:Quantity("length")
  @:Default("0mm")
  public final ceilingHeight:QuantityValue;
  @:Reference("assembly")
  public final skirtingAssembly:Null<String>;
  @:Quantity("length")
  @:Default("100mm")
  public final skirtingHeight:QuantityValue;
  @:Labels(1)
  public final header:BlockHeader;
  public final number:String = "";
  public final use:String = "room";
  @:Quantity("length")
  public final x:QuantityValue;
  @:Quantity("length")
  public final y:QuantityValue;
}

@:Labels(1)
struct NoteInput {
  @:Labels(1)
  public final header:BlockHeader;
  @:Quantity("length")
  public final x:QuantityValue;
  @:Quantity("length")
  public final y:QuantityValue;
  public final target:String = "";
  @:Quantity("length")
  @:Default("0mm")
  public final along:QuantityValue;
  public final elbow:Bool = false;
  public final leader:Bool = false;
  @:Quantity("length")
  @:Default("0mm")
  public final tipX:QuantityValue;
  @:Quantity("length")
  @:Default("0mm")
  public final tipY:QuantityValue;
}

@:Labels(1)
struct DimensionInput {
  @:Quantity("length")
  @:Default("0mm")
  public final offset:QuantityValue;
  @:Labels(1)
  public final header:BlockHeader;
  public final target:String;
}

@:Labels(1)
struct LockInput {
  @:Doc("A door, a window or a wall. A wall without a block of its own goes by its generated ID, such as auto-a1-east-a2.")
  public final target:String = "";
  @:Labels(1)
  public final header:BlockHeader;
  @:Reference
  @:Doc("The space or room whose clear width or depth is locked.")
  public final room:Null<String>;
  @:Quantity("length")
  public final length:QuantityValue;
}

@:Labels(1)
struct AlignmentInput {
  @:Quantity("length")
  @:Default("0mm")
  public final offset:QuantityValue;
  @:Labels(1)
  public final header:BlockHeader;
  @:Reference("space")
  public final room:String;
  @:Reference("space")
  public final driver:String;
  @:Choice("east,west,north,south")
  public final side:String;
}

@:Labels(1)
struct OpeningArrayInput {
  @:Labels(1)
  public final header:BlockHeader;
  @:Reference
  public final members:Array<String>;
}

@:Labels(1)
struct OpeningAlignmentInput {
  @:Quantity("length")
  @:Default("0mm")
  public final offset:QuantityValue;
  @:Default("\"\"")
  public final driverSide:DriverSide;
  @:Labels(1)
  public final header:BlockHeader;
  @:Reference
  public final target:String;
  @:Reference
  public final driver:String;
}

@:Labels(1)
struct WallDistanceInput {
  @:Labels(1)
  public final header:BlockHeader;
  @:Reference("partition")
  public final target:String;
  @:Reference("partition")
  public final driver:String;
  @:Quantity("length")
  public final offset:QuantityValue;
}

@:Labels(1)
struct CornerInput {
  public final bearingSpans:String = "";
  @:Choice("auto,yes,no")
  public final bearing:String = "auto";
  @:Quantity("length")
  @:Default("0mm")
  public final lengthLock:QuantityValue;
  public final angleLock:Float = 0;
  public final door:Array<DoorInput>;
  public final window:Array<WindowInput>;
  @:Labels(1)
  public final header:BlockHeader;
  @:Quantity("length")
  public final x:QuantityValue;
  @:Quantity("length")
  public final y:QuantityValue;
}

@:Labels(1)
struct PolygonRoomInput {
  @:Reference("assembly")
  public final wallFinish:Null<String>;
  @:Reference("assembly")
  public final floorFinish:Null<String>;
  @:Reference("assembly")
  public final ceilingAssembly:Null<String>;
  @:Quantity("length")
  @:Default("0mm")
  public final ceilingHeight:QuantityValue;
  @:Reference("assembly")
  public final skirtingAssembly:Null<String>;
  @:Quantity("length")
  @:Default("100mm")
  public final skirtingHeight:QuantityValue;
  public final corner:Array<CornerInput>;
  @:Labels(1)
  public final header:BlockHeader;
  @:Quantity("length")
  @:Default("200mm")
  public final thickness:QuantityValue;
}

@:Labels(1)
struct CeilingInput {
  public final ceilingVoid:Array<CeilingVoidInput>;
  public final ceilingSupport:Array<CeilingSupportInput>;
  @:Labels(1)
  public final header:BlockHeader;
  @:Doc("The floor panel or space the ceiling follows. A panel goes by its generated ID, such as slab-a1.")
  public final source:String = "";
  @:Quantity("length")
  @:Default("0mm")
  public final x:QuantityValue;
  @:Quantity("length")
  @:Default("0mm")
  public final y:QuantityValue;
  @:Quantity("length")
  @:Default("0mm")
  public final width:QuantityValue;
  @:Quantity("length")
  @:Default("0mm")
  public final depth:QuantityValue;
  @:Quantity("length")
  public final elevation:QuantityValue;
  public final profile:String = "C90S41";
  @:Quantity("length")
  @:Default("600mm")
  public final spacing:QuantityValue;
  @:Choice("gypsum,mgo,none")
  public final lining:String = "gypsum";
  @:Quantity("length")
  @:Default("0mm")
  public final insulation:QuantityValue;
  @:Choice("y,x")
  public final joistAxis:String = "y";
  @:Choice("x,y")
  public final direction:String = "y";
}

@:Labels(1)
struct CeilingVoidInput {
  @:Labels(1)
  public final header:BlockHeader;
  @:Quantity("length")
  public final x:QuantityValue;
  @:Quantity("length")
  public final y:QuantityValue;
  @:Quantity("length")
  public final width:QuantityValue;
  @:Quantity("length")
  public final depth:QuantityValue;
}

@:Labels(1)
struct CeilingSupportInput {
  @:Quantity("length")
  @:Default("0mm")
  public final x:QuantityValue;
  @:Labels(1)
  public final header:BlockHeader;
  @:Quantity("length")
  @:Default("0mm")
  public final y:QuantityValue;
}

@:Labels(1)
struct FrameFixingInput {
  @:Labels(1)
  public final header:BlockHeader;
  @:Doc("A ceiling, or a floor panel by its generated ID, such as slab-a2.")
  public final frame:String;
  @:Choice("start,end")
  public final rim:String;
  @:Doc("The beam or wall that carries the frame, or a floor panel by its generated ID, such as slab-a2.")
  public final target:String;
  @:Choice("wall,concreteBeam,dowelledBeam,hanger")
  public final mode:String;
}

@:Labels(1)
struct LevelInput {
  public final component:Array<ComponentInput>;
  public final mepCircuit:Array<MepCircuitInput>;
  public final mepPipe:Array<MepPipeInput>;
  public final frameFixing:Array<FrameFixingInput>;
  public final floorSupport:Array<CeilingSupportInput>;
  public final floorVoid:Array<CeilingVoidInput>;
  @:Choice("y,x")
  public final joistAxis:String = "y";
  public final ceiling:Array<CeilingInput>;
  public final polygonRoom:Array<PolygonRoomInput>;
  public final wallDistance:Array<WallDistanceInput>;
  public final openingAlign:Array<OpeningAlignmentInput>;
  public final openingArray:Array<OpeningArrayInput>;
  public final align:Array<AlignmentInput>;
  public final note:Array<NoteInput>;
  public final dimension:Array<DimensionInput>;
  public final lock:Array<LockInput>;
  public final room:Array<RoomInput>;
  public final partition:Array<PartitionInput>;
  @:Labels(1)
  public final header:BlockHeader;
  @:Quantity("length")
  public final elevation:QuantityValue;
  @:Quantity("length")
  public final height:QuantityValue;
  @:Quantity("length")
  @:Default("0mm")
  public final slab:QuantityValue;
  @:Reference("assembly")
  public final slabAssembly:Null<String>;
  public final floorProfile:String = "";
  @:Quantity("length")
  @:Default("600mm")
  public final joistSpacing:QuantityValue;
  @:Default("\"\"")
  public final latticePattern:TrussPattern;
  @:Quantity("length")
  @:Default("300mm")
  public final latticeDepth:QuantityValue;
  @:Quantity("length")
  @:Default("600mm")
  public final braceSpacing:QuantityValue;
  @:Quantity("length")
  @:Default("0mm")
  public final raftThickness:QuantityValue;
  @:Quantity("length")
  @:Default("200mm")
  public final raftProjection:QuantityValue;
  @:Quantity("length")
  @:Default("600mm")
  public final raftEdgeWidth:QuantityValue;
  @:Quantity("length")
  @:Default("300mm")
  public final raftEdgeDrop:QuantityValue;
  @:Reference("assembly")
  public final raftEdgeAssembly:Null<String>;
  @:Quantity("length")
  @:Default("0mm")
  public final raftExposure:QuantityValue;
  public final padFootings:Bool = false;
  @:Quantity("length")
  @:Default("0mm")
  public final stripWidth:QuantityValue;
  @:Quantity("length")
  @:Default("300mm")
  public final stripDepth:QuantityValue;
  @:Choice("off,x,y")
  public final stripStepAxis:String = "off";
  @:Quantity("length")
  @:Default("2m")
  public final stripStepRun:QuantityValue;
  @:Quantity("length")
  @:Default("200mm")
  public final stripStepRise:QuantityValue;
  @:Quantity("length")
  @:Default("300mm")
  public final stripEmbedment:QuantityValue;
  @:Quantity("length")
  @:Default("0mm")
  public final floorFoundation:QuantityValue;
  public final space:Array<SpaceInput>;
}

/** HXON input contract. Physical and topological invariants are checked by Plan. */
@:Labels(1)
struct DoorTypeInput {
  @:Choice("single,double,sliding")
  public final operation:String = "single";
  @:Quantity("length")
  @:Default("0mm")
  public final lintelHeight:QuantityValue;
  @:Quantity("length")
  @:Default("0mm")
  public final lintelBearing:QuantityValue;
  @:Choice("auto,lever,pull,none")
  public final handle:String = "auto";
  @:Choice("none,flat,stepped")
  public final interiorCasing:String = "none";
  @:Choice("none,flat,stepped")
  public final exteriorCasing:String = "none";
  @:Quantity("length")
  @:Default("70mm")
  public final casingWidth:QuantityValue;
  @:Quantity("length")
  @:Default("16mm")
  public final casingDepth:QuantityValue;
  @:Choice("aluminium,white,black,timber")
  public final casingFinish:String = "white";
  @:Choice("none,flush,raised,recessed")
  public final threshold:String = "none";
  @:Quantity("length")
  @:Default("16mm")
  public final thresholdThickness:QuantityValue;
  @:Quantity("length")
  @:Default("8mm")
  public final thresholdRecess:QuantityValue;
  @:Choice("aluminium,white,black,timber")
  public final thresholdFinish:String = "aluminium";
  public final frameMaterial:String = "";
  public final panelMaterial:String = "";
  public final trimMaterial:String = "";
  public final casingMaterial:String = "";
  public final thresholdMaterial:String = "";
  @:Quantity("length")
  @:Default("0mm")
  public final frameWidth:QuantityValue;
  @:Quantity("length")
  @:Default("0mm")
  public final shadeProjection:QuantityValue;
  @:Quantity("length")
  @:Default("0mm")
  public final panelThickness:QuantityValue;
  @:Quantity("length")
  @:Default("0mm")
  public final frameDepth:QuantityValue;
  @:Choice("centre,exterior,interior,custom")
  public final framePosition:String = "centre";
  @:Quantity("length")
  @:Default("0mm")
  public final setback:QuantityValue;
  @:Choice("aluminium,white,black,timber")
  public final frameFinish:String = "timber";
  @:Labels(1)
  public final header:BlockHeader;
  @:Quantity("length")
  public final width:QuantityValue;
  @:Quantity("length")
  public final height:QuantityValue;
}

@:Labels(1)
struct WindowTypeInput {
  @:Choice("fixed,sliding,casement,tilt-and-turn")
  public final operation:String = "fixed";
  @:Quantity("length")
  @:Default("0mm")
  public final lintelHeight:QuantityValue;
  @:Quantity("length")
  @:Default("0mm")
  public final lintelBearing:QuantityValue;
  @:Quantity("length")
  @:Default("0mm")
  public final sillThickness:QuantityValue;
  @:Quantity("length")
  @:Default("0mm")
  public final sillProjection:QuantityValue;
  public final frameMaterial:String = "";
  public final panelMaterial:String = "";
  public final trimMaterial:String = "";
  @:Quantity("length")
  @:Default("0mm")
  public final frameWidth:QuantityValue;
  @:Quantity("length")
  @:Default("0mm")
  public final shadeProjection:QuantityValue;
  @:Quantity("length")
  @:Default("0mm")
  public final panelThickness:QuantityValue;
  @:Quantity("length")
  @:Default("0mm")
  public final frameDepth:QuantityValue;
  @:Choice("centre,exterior,interior,custom")
  public final framePosition:String = "centre";
  @:Quantity("length")
  @:Default("0mm")
  public final setback:QuantityValue;
  @:Choice("aluminium,white,black,timber")
  public final frameFinish:String = "aluminium";
  public final mullions:Int = 0;
  public final transoms:Int = 0;
  @:Labels(1)
  public final header:BlockHeader;
  @:Quantity("length")
  public final width:QuantityValue;
  @:Quantity("length")
  public final height:QuantityValue;
  @:Quantity("length")
  public final sill:QuantityValue;
}

@:Labels(1)
struct SurveyPointInput {
  @:Labels(1)
  public final header:BlockHeader;
  public final code:String = "";
  @:Quantity("length")
  public final easting:QuantityValue;
  @:Quantity("length")
  public final northing:QuantityValue;
  @:Quantity("length")
  public final elevation:QuantityValue;
}

@:Labels(1)
struct PlatformInput {
  @:Labels(1)
  public final header:BlockHeader;
  @:Quantity("length")
  public final gradeLevel:QuantityValue;
  public final platformRings:String;
  public final slopeX:Float = 0;
  public final slopeY:Float = 0;
  @:Choice("vertical,batter,retained")
  public final platformEdge:String = "vertical";
  public final platformBatter:Float = 2;
  @:Quantity("length")
  @:Default("200mm")
  public final wallThickness:QuantityValue;
  public final wallBase:Bool = false;
  @:Quantity("length")
  @:Default("250mm")
  public final wallBaseThickness:QuantityValue;
  @:Quantity("length")
  @:Default("250mm")
  public final wallToe:QuantityValue;
  @:Quantity("length")
  @:Default("500mm")
  public final wallHeel:QuantityValue;
}

@:Labels(1)
struct DxfLayerInput {
  @:Labels(1)
  public final header:BlockHeader;
  @:Choice("ignore,points,boundary,breaklines,contours")
  public final role:String;
}

@:Labels(1)
struct DxfImportInput {
  @:Labels(1)
  public final header:BlockHeader;
  @:Choice("m,mm,cm,ft")
  public final units:String = "m";
  public final skipDuplicates:Bool = false;
  public final mappedBoundary:Bool = false;
  public final mappedBreaklines:Bool = false;
  public final dxfLayer:Array<DxfLayerInput>;
}

@:Labels(1)
struct BenchmarkInput {
  @:Labels(1)
  public final header:BlockHeader;
  @:Quantity("length")
  public final easting:QuantityValue;
  @:Quantity("length")
  public final northing:QuantityValue;
  @:Quantity("length")
  public final elevation:QuantityValue;
}

@:Labels(1)
struct LandImportInput {
  @:Labels(1)
  public final header:BlockHeader;
  public final surface:String;
  @:Choice("m,mm,cm,ft")
  public final units:String = "m";
  public final mappedBoundary:Bool = false;
  public final mappedBreaklines:Bool = false;
}

@:Labels(1)
struct TerrainInput {
  public final importLandXML:Array<LandImportInput>;
  public final surveyExclusions:String = "";
  public final importDXF:Array<DxfImportInput>;
  public final benchmark:Array<BenchmarkInput>;
  public final platform:Array<PlatformInput>;
  @:Labels(1)
  public final header:BlockHeader;
  public final showRunoff:Bool = false;
  public final drainOutlets:String = "";
  public final drainChannels:String = "";
  public final cutChannels:Bool = false;
  @:Quantity("length")
  @:Default("400mm")
  public final channelWidth:QuantityValue;
  @:Quantity("length")
  @:Default("300mm")
  public final channelDepth:QuantityValue;
  public final channelBatter:Float = 0;
  @:Choice("excavation,finished")
  public final earthworkStage:String = "excavation";
  public final excavate:Bool = false;
  @:Quantity("length")
  @:Default("300mm")
  public final clearance:QuantityValue;
  public final gradeSite:Bool = false;
  @:Quantity("length")
  @:Default("-200mm")
  public final gradeLevel:QuantityValue;
  public final boundedGrade:Bool = false;
  public final platformRings:String = "";
  @:Quantity("length")
  @:Default("-1m")
  public final platformX:QuantityValue;
  @:Quantity("length")
  @:Default("-1m")
  public final platformY:QuantityValue;
  @:Quantity("length")
  @:Default("10m")
  public final platformWidth:QuantityValue;
  @:Quantity("length")
  @:Default("7m")
  public final platformDepth:QuantityValue;
  public final slopeX:Float = 0;
  public final slopeY:Float = 0;
  @:Choice("vertical,batter,retained")
  public final platformEdge:String = "vertical";
  public final platformBatter:Float = 2;
  @:Quantity("length")
  @:Default("200mm")
  public final wallThickness:QuantityValue;
  public final wallBase:Bool = false;
  @:Quantity("length")
  @:Default("250mm")
  public final wallBaseThickness:QuantityValue;
  @:Quantity("length")
  @:Default("250mm")
  public final wallToe:QuantityValue;
  @:Quantity("length")
  @:Default("500mm")
  public final wallHeel:QuantityValue;
  public final pitBatter:Float = 0;
  @:Quantity("length")
  @:Default("0mm")
  public final buildingX:QuantityValue;
  @:Quantity("length")
  @:Default("0mm")
  public final buildingY:QuantityValue;
  public final buildingAngle:Float = 0;
  public final gridAngle:Float = 0;
  public final crs:String = "";
  public final faces:String = "";
  public final parcel:String = "";
  public final siteBoundary:String = "";
  public final breaklines:String = "";
  @:Quantity("length")
  public final originE:QuantityValue;
  @:Quantity("length")
  public final originN:QuantityValue;
  @:Quantity("length")
  public final datum:QuantityValue;
  @:Quantity("length")
  public final interval:QuantityValue;
  public final surveyPoint:Array<SurveyPointInput>;
}

@:Labels(1)
struct ServicePointInput {
  @:Default("\"\"")
  public final device:ServiceDevice;
  public final circuit:String = "";
  @:Reference("servicePoint")
  public final joint:Null<String>;
  @:Labels(1)
  public final header:BlockHeader;
  @:Reference("level")
  public final level:Null<String>;
  @:Reference("furniture")
  public final fixture:Null<String>;
  @:Reference
  @:Doc("A partition, a wall block, or the corner a polygon wall starts from.")
  public final wall:Null<String>;
  @:Reference
  @:Doc("The space, room or polygon room to measure from, or the side of the wall to use.")
  public final space:Null<String>;
  @:Default("\"\"")
  public final face:OptionalFace;
  @:Reference("servicePoint")
  public final from:Null<String>;
  @:Quantity("length")
  @:Default("0mm")
  public final x:QuantityValue;
  @:Quantity("length")
  @:Default("0mm")
  public final y:QuantityValue;
  @:Quantity("length")
  public final z:Null<QuantityValue>;
  @:Quantity("length")
  public final along:Null<QuantityValue>;
  @:Quantity("length")
  public final fromEnd:Null<QuantityValue>;
  @:Quantity("length")
  public final offset:Null<QuantityValue>;
  @:Quantity("length")
  public final height:Null<QuantityValue>;
  @:Quantity("length")
  public final drop:Null<QuantityValue>;
  @:Quantity("length")
  public final dx:Null<QuantityValue>;
  @:Quantity("length")
  public final dy:Null<QuantityValue>;
  @:Quantity("length")
  public final dz:Null<QuantityValue>;
}

@:Labels(1)
struct ServiceRunInput {
  @:Labels(1)
  public final header:BlockHeader;
  @:Choice("cold,hot,waste,extract,refrigerant,condensate,electrical,telecom,rain")
  public final system:String;
  @:Quantity("length")
  public final diameter:QuantityValue;
  @:Reference("servicePoint")
  public final path:Array<String>;
}

@:Labels(1)
struct MepCircuitInput {
  @:Labels(1)
  public final header:BlockHeader;
  @:Choice("electrical,telecom")
  public final system:String;
  @:Reference("servicePoint")
  public final source:String;
  @:Reference("servicePoint")
  public final targets:Array<String>;
  @:Quantity("length")
  @:Default("20mm")
  public final diameter:QuantityValue;
  @:Choice("skirting,loft")
  public final corridor:String = "skirting";
  @:Choice("auto,star,trunk")
  public final topology:String = "auto";
  public final circuit:String = "";
  @:Quantity("length")
  public final skirtingHeight:Null<QuantityValue>;
  @:Quantity("length")
  public final loftDrop:Null<QuantityValue>;
  @:Quantity("length")
  public final girderClearance:Null<QuantityValue>;
  public final maxPoints:Int = 0;
}

@:Labels(1)
struct MepPipeInput {
  @:Labels(1)
  public final header:BlockHeader;
  @:Choice("cold,hot,waste,refrigerant,condensate,extract")
  public final system:String;
  @:Reference("servicePoint")
  public final from:String;
  @:Reference("servicePoint")
  public final to:String;
  @:Quantity("length")
  public final diameter:QuantityValue;
  @:Choice("chase,loft,cavity,underSlab")
  public final corridor:String = "loft";
  @:Reference
  public final wall:Null<String>;
  public final minSlope:Float = 0;
  @:Quantity("length")
  public final loftDrop:Null<QuantityValue>;
  @:Quantity("length")
  public final underSlabDepth:Null<QuantityValue>;
}

@:Labels(1)
struct ServiceFrameInput {
  @:Labels(1)
  public final header:BlockHeader;
  @:Reference("wall")
  public final wall:String;
  @:Reference("space")
  @:Doc("The room, when it is not the owner of the wall.")
  public final space:Null<String>;
  @:Quantity("length")
  public final along:QuantityValue;
  @:Quantity("length")
  public final width:QuantityValue;
  @:Quantity("length")
  public final depth:QuantityValue;
  @:Quantity("length")
  public final height:QuantityValue;
  public final profile:String = "C90S41";
  @:Quantity("length")
  @:Default("600mm")
  public final spacing:QuantityValue;
  @:Quantity("length")
  @:Default("[]")
  public final rails:Array<QuantityValue>;
}

@:Labels(1)
struct ServiceBoxInput {
  @:Labels(1)
  public final header:BlockHeader;
  @:Reference("wall")
  public final wall:Null<String>;
  @:Default("\"\"")
  public final face:OptionalFace;
  @:Reference("space")
  @:Doc("The room, when it is not the owner of the wall.")
  public final space:Null<String>;
  @:Quantity("length")
  public final along:QuantityValue;
  @:Quantity("length")
  public final z:QuantityValue;
  @:Quantity("length")
  public final width:QuantityValue;
  @:Quantity("length")
  public final depth:QuantityValue;
  @:Quantity("length")
  public final height:QuantityValue;
  public final spaces:Int = 0;
}

@:Labels(1)
struct CircuitInput {
  @:Labels(1)
  public final header:BlockHeader;
  public final code:String;
  @:Choice("lighting,sockets,appliance,air-conditioning,oven,hob")
  public final type:String;
  public final group:String = "";
  /** Current the devices draw together, in amperes. 0 takes the breaker's rating. */
  public final load:Int = 0;
}

@:Labels(1)
struct CeilingHatchInput {
  @:Labels(1)
  public final header:BlockHeader;
  @:Reference("space")
  public final space:String;
  @:Quantity("length")
  public final x:QuantityValue;
  @:Quantity("length")
  public final y:QuantityValue;
  @:Quantity("length")
  @:Default("600mm")
  public final width:QuantityValue;
  @:Quantity("length")
  @:Default("600mm")
  public final depth:QuantityValue;
}

@:Block("Building")
@:Labels(1)
struct BuildingInput {
  public final northAngle:Float = 0;
  @:Choice("mm,cm,m")
  public final dimensionUnit:String = "mm";
  public final dimensionPrecision:Int = -1;
  @:Choice("tick,arrow,dot")
  public final dimensionMarker:String = "tick";
  @:Quantity("length")
  @:Default("2.5mm")
  public final dimensionTextHeight:QuantityValue;
  public final use:Array<UseInput>;
  public final component:Array<ComponentInput>;
  public final servicePoint:Array<ServicePointInput>;
  public final serviceRun:Array<ServiceRunInput>;
  public final mepCircuit:Array<MepCircuitInput>;
  public final mepPipe:Array<MepPipeInput>;
  public final serviceFrame:Array<ServiceFrameInput>;
  public final serviceBox:Array<ServiceBoxInput>;
  public final circuit:Array<CircuitInput>;
  public final ceilingHatch:Array<CeilingHatchInput>;
  public final terrain:Array<TerrainInput>;
  public final doorType:Array<DoorTypeInput>;
  public final windowType:Array<WindowTypeInput>;
  @:Labels(1)
  public final header:BlockHeader;
  @:Reference("assembly")
  public final exterior:Null<String>;
  @:Reference("assembly")
  public final partition:Null<String>;
  public final material:Array<MaterialInput>;
  public final assembly:Array<AssemblyInput>;
  public final wall:Array<WallInput>;
  public final level:Array<LevelInput>;
  public final column:Array<ColumnInput>;
  public final beam:Array<BeamInput>;
  public final section:Array<SectionInput>;
  public final elevation:Array<ElevationInput>;
  public final sheet:Array<SheetInput>;
  public final schedule:Array<ScheduleInput>;
  public final roof:Array<RoofInput>;
  public final stair:Array<StairInput>;
}

@:Labels(1)
struct StairInput {
  @:Labels(1)
  public final header:BlockHeader;
  @:Reference("level")
  public final base:String;
  @:Reference("level")
  public final top:String;
  @:Quantity("length")
  public final x:QuantityValue;
  @:Quantity("length")
  public final y:QuantityValue;
  @:Choice("north,east,south,west")
  public final direction:String;
  @:Quantity("length")
  public final run:QuantityValue;
  @:Quantity("length")
  public final width:QuantityValue;
  @:Choice("straight,l-left,l-right,u-left,u-right")
  public final layout:String = "straight";
  public final winders:Int = 0;
  @:Quantity("length")
  @:Default("0mm")
  public final stringerWidth:QuantityValue;
  @:Quantity("length")
  @:Default("40mm")
  public final treadThickness:QuantityValue;
  @:Quantity("length")
  @:Default("0mm")
  public final railHeight:QuantityValue;
  @:Choice("both,left,right,none")
  public final railSides:String = "both";
  @:Choice("steel,timber,aluminium,match")
  public final railMaterial:String = "match";
  @:Quantity("length")
  @:Default("40mm")
  public final railThickness:QuantityValue;
  @:Choice("balusters,horizontal,glass,none")
  public final infill:String = "none";
  @:Quantity("length")
  @:Default("120mm")
  public final infillSpacing:QuantityValue;
  @:Quantity("length")
  @:Default("16mm")
  public final infillThickness:QuantityValue;
  public final autoGuard:Bool = false;
  @:Quantity("length")
  @:Default("1100mm")
  public final guardHeight:QuantityValue;
  @:Quantity("length")
  @:Default("900mm")
  public final postSpacing:QuantityValue;
  @:Quantity("length")
  @:Default("0mm")
  public final landingDepth:QuantityValue;
  public final balanced:Bool = false;
  public final risers:Int = 0;
  @:Quantity("length")
  @:Default("2000mm")
  public final headroom:QuantityValue;
}

@:Labels(1)
struct EaveInput {
  @:Labels(1)
  public final header:BlockHeader;
  @:Reference("space")
  public final owner:String;
  @:Choice("east,west,north,south")
  public final face:String;
  @:Quantity("length")
  public final overhang:QuantityValue;
}

@:Labels(1)
struct SlopeInput {
  @:Labels(1)
  public final header:BlockHeader;
  @:Reference("space")
  public final owner:String;
  @:Choice("east,west,north,south")
  public final face:String;
  public final pitch:Int;
}

@:Labels(1)
struct GableInput {
  @:Labels(1)
  public final header:BlockHeader;
  @:Reference("space")
  public final owner:String;
  @:Choice("east,west,north,south")
  public final face:String;
}

@:Labels(1)
struct PenetrationInput {
  @:Labels(1)
  public final header:BlockHeader;
  @:Choice("chimney,vent,pipe")
  public final kind:String;
  @:Choice("rectangular,circular")
  public final profile:String;
  @:Quantity("length")
  public final x:QuantityValue;
  @:Quantity("length")
  public final y:QuantityValue;
  @:Quantity("length")
  public final width:QuantityValue;
  @:Quantity("length")
  @:Default("200mm")
  public final depth:QuantityValue;
  @:Quantity("length")
  public final height:QuantityValue;
  @:Quantity("length")
  public final thickness:QuantityValue;
  public final bodyMaterial:String = "";
  public final flashingMaterial:String = "";
}

@:Labels(1)
struct DormerInput {
  @:Choice("auto,intersect,box")
  public final junction:String = "auto";
  @:Quantity("length")
  @:Default("150mm")
  public final overhang:QuantityValue;
  @:Labels(1)
  public final header:BlockHeader;
  @:Quantity("length")
  public final x:QuantityValue;
  @:Quantity("length")
  public final y:QuantityValue;
  @:Quantity("length")
  public final width:QuantityValue;
  @:Quantity("length")
  public final depth:QuantityValue;
  @:Quantity("length")
  public final height:QuantityValue;
  @:Choice("gable,shed,flat")
  public final form:String;
  public final pitch:Int;
  public final wallMaterial:String = "";
  public final roofMaterial:String = "";
  public final frameMaterial:String = "";
  public final glassMaterial:String = "";
}

@:Labels(1)
struct SkylightInput {
  @:Labels(1)
  public final header:BlockHeader;
  @:Quantity("length")
  public final x:QuantityValue;
  @:Quantity("length")
  public final y:QuantityValue;
  @:Quantity("length")
  public final width:QuantityValue;
  @:Quantity("length")
  public final depth:QuantityValue;
  @:Quantity("length")
  @:Default("60mm")
  public final frameWidth:QuantityValue;
  public final frameMaterial:String = "";
  public final glassMaterial:String = "";
}

@:Labels(1)
struct GirderInput {
  @:Labels(1)
  public final header:BlockHeader;
  public final profile:String;
  @:Reference("wall")
  public final line:String;
  @:Reference("wall")
  public final start:String;
  @:Reference("wall")
  public final end:String;
  @:Quantity("length")
  @:Default("50mm")
  public final startOverhang:QuantityValue;
  @:Quantity("length")
  @:Default("50mm")
  public final endOverhang:QuantityValue;
}

@:Labels(1)
struct PurlinsInput {
  @:Labels(1)
  public final header:BlockHeader;
  public final profile:String;
  public final lines:Int = 3;
  @:Reference("wall")
  @:Default("[]")
  public final walls:Array<String>;
  @:Quantity("length")
  @:Default("1200mm")
  public final carrierSpacing:QuantityValue;
  @:Quantity("length")
  @:Default("0mm")
  public final carrierRise:QuantityValue;
  public final girder:Array<GirderInput>;
}

@:Labels(1)
struct RoofInput {
  public final purlins:Array<PurlinsInput>;
  public final penetration:Array<PenetrationInput>;
  public final dormer:Array<DormerInput>;
  public final skylight:Array<SkylightInput>;
  public final eave:Array<EaveInput>;
  public final slope:Array<SlopeInput>;
  public final gable:Array<GableInput>;
  @:Labels(1)
  public final header:BlockHeader;
  @:Reference("level")
  public final level:String;
  @:Choice("flat,mono,gable,hip")
  public final form:String;
  @:Choice("x,y")
  public final ridge:String;
  public final pitch:Int;
  @:Reference("assembly")
  public final assembly:Null<String>;
  @:Quantity("length")
  @:Default("0mm")
  public final thickness:QuantityValue;
  @:Quantity("length")
  public final overhang:QuantityValue;
  @:Choice("none,rectangular,half-round,scupper")
  public final gutter:String = "none";
  @:Doc("auto, all, or the name of one parapet edge.")
  public final scupperEdge:String = "auto";
  @:Quantity("length")
  @:Default("140mm")
  public final gutterWidth:QuantityValue;
  @:Quantity("length")
  @:Default("90mm")
  public final gutterDepth:QuantityValue;
  public final gutterMaterial:String = "";
  @:Choice("auto,start,end,none")
  public final downpipe:String = "auto";
  @:Quantity("length")
  @:Default("80mm")
  public final downpipeSize:QuantityValue;
  @:Quantity("length")
  @:Default("250mm")
  public final downpipeInset:QuantityValue;
  @:Quantity("length")
  @:Default("25mm")
  public final downpipeGap:QuantityValue;
  public final downpipeMaterial:String = "";
  public final parapet:Bool = false;
  @:Quantity("length")
  @:Default("600mm")
  public final parapetHeight:QuantityValue;
  @:Quantity("length")
  @:Default("150mm")
  public final parapetThickness:QuantityValue;
  public final parapetMaterial:String = "";
  public final parapetOpen:String = "";
  public final fascia:Bool = false;
  @:Quantity("length")
  @:Default("20mm")
  public final fasciaThickness:QuantityValue;
  @:Quantity("length")
  @:Default("40mm")
  public final fasciaDrop:QuantityValue;
  public final fasciaMaterial:String = "";
  @:Choice("none,horizontal,sloped")
  public final soffit:String = "none";
  @:Quantity("length")
  @:Default("16mm")
  public final soffitThickness:QuantityValue;
  public final soffitMaterial:String = "";
  @:Reference("assembly")
  public final rimAssembly:Null<String>;
  @:Quantity("length")
  @:Default("0mm")
  public final rimInset:QuantityValue;
  @:Reference("assembly")
  public final cassetteCover:Null<String>;
  @:Quantity("length")
  @:Default("0mm")
  public final ventGap:QuantityValue;
  @:Default("\"\"")
  public final cassettePattern:TrussPattern;
  @:Quantity("length")
  @:Default("600mm")
  public final cassetteSpacing:QuantityValue;
}

@:Labels(1)
struct ScheduleInput {
  @:Labels(1)
  public final header:BlockHeader;
  @:Choice("materials,rooms,doors,windows")
  public final type:String = "materials";
  @:Default("\"\"")
  public final groupBy:ScheduleGroupBy;
  public final use:String = "";
  @:Reference("level")
  public final level:Null<String>;
  @:Default("\"\"")
  public final category:ScheduleCategory;
  @:Doc("An assembly, or :plain for the parts without one.")
  public final assembly:String = "";
  @:Doc("A material key: project:, catalog:, layer: or plain: before the name.")
  public final material:String = "";
  @:Default("[]")
  public final columns:Array<String>;
}

@:Labels(1)
struct RevisionInput {
  @:Labels(1)
  public final header:BlockHeader;
  public final date:String;
  public final description:String;
}

@:Labels(1)
struct SheetInput {
  public final revision:Array<RevisionInput>;
  public final drawnBy:String = "";
  public final checkedBy:String = "";
  public final status:String = "";
  @:Labels(1)
  public final header:BlockHeader;
  public final paper:String = "A3";
  public final portrait:Bool = false;
  public final number:String;
  /** The project the sheet belongs to, such as `electrical`. Blank is architecture. */
  public final discipline:String = "";
  public final viewport:Array<ViewportInput>;
}

@:Labels(1)
struct ViewportInput {
  public final pinnedDimensions:Bool = true;
  @:Quantity("length")
  @:Default("0mm")
  public final cropLeft:QuantityValue;
  @:Quantity("length")
  @:Default("0mm")
  public final cropBottom:QuantityValue;
  @:Quantity("length")
  @:Default("0mm")
  public final cropWidth:QuantityValue;
  @:Quantity("length")
  @:Default("0mm")
  public final cropHeight:QuantityValue;
  @:Default("\"\"")
  public final services:ViewportServices;
  public final dimensions:Bool = false;
  @:Labels(1)
  public final header:BlockHeader;
  @:Doc("A level, section, elevation, schedule or drawingRegister.")
  public final view:String;
  public final scale:Int;
  @:Quantity("length")
  public final x:QuantityValue;
  @:Quantity("length")
  public final y:QuantityValue;
}

@:Labels(1)
struct ElevationInput {
  @:Quantity("length")
  @:Default("0mm")
  public final markerX:QuantityValue;
  @:Quantity("length")
  @:Default("0mm")
  public final markerY:QuantityValue;
  @:Labels(1)
  public final header:BlockHeader;
  @:Choice("south,north,east,west")
  public final from:String;
}

@:Labels(1)
struct SectionInput {
  @:Labels(1)
  public final header:BlockHeader;
  @:Choice("xz,yz")
  public final plane:String;
  @:Quantity("length")
  public final offset:QuantityValue;
}

@:Labels(1)
struct BeamInput {
  @:Labels(1)
  public final header:BlockHeader;
  @:Reference("level")
  public final level:String;
  @:Reference("column")
  public final start:String;
  @:Reference("column")
  public final end:String;
  @:Quantity("length")
  public final width:QuantityValue;
  @:Quantity("length")
  public final depth:QuantityValue;
}

@:Labels(1)
struct ColumnInput {
  @:Choice("auto,yes,no")
  public final pad:String = "auto";
  @:Quantity("length")
  @:Default("0mm")
  public final padWidth:QuantityValue;
  @:Quantity("length")
  @:Default("0mm")
  public final padDepth:QuantityValue;
  @:Quantity("length")
  @:Default("400mm")
  public final padThickness:QuantityValue;
  @:Quantity("length")
  @:Default("0mm")
  public final pedestalHeight:QuantityValue;
  @:Labels(1)
  public final header:BlockHeader;
  @:Reference("level")
  public final base:String;
  @:Reference("level")
  public final top:String;
  @:Quantity("length")
  public final x:QuantityValue;
  @:Quantity("length")
  public final y:QuantityValue;
  @:Quantity("length")
  public final width:QuantityValue;
  @:Quantity("length")
  public final depth:QuantityValue;
}

@:Labels(1)
struct AssemblyInput {
  @:Labels(1)
  public final header:BlockHeader;
  public final layer:Array<LayerInput>;
  public final wallContribution:String = "";
  public final steelAssembly:String = "";
  @:Quantity("length")
  @:Default("90mm")
  public final steelCore:QuantityValue;
  public final steelPreset:String = "";
  @:Quantity("length")
  @:Default("400mm")
  public final studSpacing:QuantityValue;
  public final steelTrack:String = "";
  @:Choice("R48,R40")
  public final steelRivet:String = "R48";
  @:Quantity("length")
  @:Default("600mm")
  public final steelPitch:QuantityValue;
  @:Quantity("length")
  @:Default("100mm")
  public final steelEndDistance:QuantityValue;
  @:Quantity("length")
  @:Default("8mm")
  public final steelEdgeDistance:QuantityValue;
  @:Choice("negative,positive")
  public final steelFlangeSide:String = "negative";
  @:Choice("owner,mate")
  public final steelRowSide:String = "owner";
  @:Choice("none,rising,falling,cross")
  public final steelBrace:String = "none";
  @:Quantity("length")
  @:Default("30mm")
  public final steelBraceWidth:QuantityValue;
  @:Quantity("length")
  @:Default("1mm")
  public final steelBraceGauge:QuantityValue;
  @:Quantity("length")
  @:Default("0mm")
  public final steelBridgeHeight:QuantityValue;
  @:Quantity("length")
  @:Default("0mm")
  public final steelBlockHeight:QuantityValue;
  @:Quantity("length")
  @:Default("0mm")
  public final steelBlockSpacing:QuantityValue;
}

@:Labels(1)
struct MaterialInput {
  @:Labels(1)
  public final header:BlockHeader;
  public final color:String;
  public final density:Float;
}

@:Labels(1)
struct LayerInput {
  @:Default("\"\"")
  public final face:LayerFace;
  @:Doc("A material block of this building or an ID from the material library, such as plywood-birch.")
  public final material:String = "";
  @:Labels(1)
  public final header:BlockHeader;
  @:Quantity("length")
  public final thickness:QuantityValue;
  @:Choice("site,workshop")
  public final fitted:String = "site";
  @:Quantity("length")
  @:Default("0mm")
  public final jointSetback:QuantityValue;
  @:Quantity("length")
  @:Default("0mm")
  public final workshopBase:QuantityValue;
  @:Quantity("length")
  @:Default("0mm")
  public final workshopTop:QuantityValue;
}

@:Labels(1)
struct DeckInput {
  @:Labels(1)
  public final header:BlockHeader;
  @:Choice("balcony,terrace")
  public final kind:String = "balcony";
  @:Quantity("length")
  @:Default("0mm")
  public final along:QuantityValue;
  @:Quantity("length")
  public final width:QuantityValue;
  @:Quantity("length")
  public final depth:QuantityValue;
  @:Quantity("length")
  @:Default("180mm")
  public final thickness:QuantityValue;
  @:Quantity("length")
  @:Default("0mm")
  public final jointWidth:QuantityValue;
  @:Quantity("length")
  @:Default("0mm")
  public final outwardFall:QuantityValue;
  @:Quantity("length")
  @:Default("0mm")
  public final wallGap:QuantityValue;
  @:Quantity("length")
  @:Default("0mm")
  public final drop:QuantityValue;
  @:Reference("assembly")
  public final surface:Null<String>;
  @:Choice("auto,solid,glass,metal,open")
  public final guard:String = "auto";
  @:Quantity("length")
  @:Default("1100mm")
  public final guardHeight:QuantityValue;
  @:Quantity("length")
  @:Default("100mm")
  public final guardThickness:QuantityValue;
  @:Quantity("length")
  @:Default("1000mm")
  public final postSpacing:QuantityValue;
}

@:Labels(1)
struct WallInput {
  public final deck:Array<DeckInput>;
  @:Labels(1)
  public final header:BlockHeader;
  @:Reference("space")
  public final owner:String;
  @:Choice("east,west,north,south")
  public final face:String;
  @:Doc("The part of the edge this block describes, where the same face occurs more than once.")
  public final span:String = "";
  @:Reference("space")
  public final neighbor:Null<String>;
  @:Reference("assembly")
  public final assembly:Null<String>;
  public final open:Bool = false;
  public final door:Array<DoorInput>;
  public final window:Array<WindowInput>;
  public final servicePoint:Array<ServicePointInput>;
  public final serviceBox:Array<ServiceBoxInput>;
  public final steelMachining:Array<SteelMachiningInput>;
  public final panelBreak:Array<PanelBreakInput>;
  public final backingStud:Array<BackingStudInput>;
  public final moveStud:Array<MoveStudInput>;
  public final suppressStud:Array<SuppressStudInput>;
  public final steelPreset:String = "";
  @:Quantity("length")
  @:Default("400mm")
  public final studSpacing:QuantityValue;
  public final steelTrack:String = "";
  public final steelRoofHead:Bool = false;
  @:Choice("auto,yes,no")
  public final bearing:String = "auto";
  @:Choice("none,floor,foundation,strip,raft")
  public final steelBase:String = "none";
  @:Choice("R48,R40")
  public final steelRivet:String = "R48";
  @:Quantity("length")
  @:Default("600mm")
  public final steelPitch:QuantityValue;
  @:Quantity("length")
  @:Default("100mm")
  public final steelEndDistance:QuantityValue;
  @:Quantity("length")
  @:Default("8mm")
  public final steelEdgeDistance:QuantityValue;
  @:Choice("negative,positive")
  public final steelFlangeSide:String = "negative";
  @:Choice("owner,mate")
  public final steelRowSide:String = "owner";
  @:Choice("none,rising,falling,cross")
  public final steelBrace:String = "none";
  @:Quantity("length")
  @:Default("30mm")
  public final steelBraceWidth:QuantityValue;
  @:Quantity("length")
  @:Default("1mm")
  public final steelBraceGauge:QuantityValue;
  @:Quantity("length")
  @:Default("0mm")
  public final steelBridgeHeight:QuantityValue;
  @:Quantity("length")
  @:Default("0mm")
  public final steelBlockHeight:QuantityValue;
  @:Quantity("length")
  @:Default("0mm")
  public final steelBlockSpacing:QuantityValue;
  @:Default("\"\"")
  public final steelExterior:OptionalSteelSide;
}

@:Labels(1)
struct MoveStudInput {
  @:Labels(1)
  public final header:BlockHeader;
  public final member:String;
  public final bayEnd:String;
  @:Quantity("length")
  public final spacing:Null<QuantityValue>;
  @:Quantity("length")
  public final along:QuantityValue;
}

@:Labels(1)
struct SuppressStudInput {
  @:Labels(1)
  public final header:BlockHeader;
  public final member:String;
  public final bayEnd:String;
  @:Quantity("length")
  public final spacing:Null<QuantityValue>;
}

@:Labels(1)
struct BackingStudInput {
  @:Labels(1)
  public final header:BlockHeader;
  @:Quantity("length")
  public final along:QuantityValue;
  @:Choice("start,end")
  public final facing:String = "end";
}

@:Labels(1)
struct PanelBreakInput {
  @:Labels(1)
  public final header:BlockHeader;
  @:Quantity("length")
  public final along:QuantityValue;
}

@:Labels(1)
struct SteelMachiningInput {
  @:Labels(1)
  public final header:BlockHeader;
  public final studServiceRun:Array<StudServiceInput>;
  public final trackServiceRun:Array<TrackServiceInput>;
  public final endChamfer:Array<EndChamferInput>;
}

@:Labels(1)
struct StudServiceInput {
  @:Labels(1)
  public final header:BlockHeader;
  @:Quantity("length")
  public final from:QuantityValue;
  @:Quantity("length")
  public final to:QuantityValue;
  @:Quantity("length")
  public final elevation:QuantityValue;
}

@:Labels(1)
struct TrackServiceInput {
  @:Labels(1)
  public final header:BlockHeader;
  @:Quantity("length")
  public final along:QuantityValue;
  @:Quantity("length")
  public final from:QuantityValue;
  @:Quantity("length")
  public final to:QuantityValue;
}

@:Labels(1)
struct EndChamferInput {
  @:Labels(1)
  public final header:BlockHeader;
  public final member:String;
  @:Choice("start,end,both")
  public final end:String = "both";
}

@:Labels(1)
struct DoorInput {
  public final frameMaterial:String = "";
  public final panelMaterial:String = "";
  public final trimMaterial:String = "";
  public final casingMaterial:String = "";
  public final thresholdMaterial:String = "";
  public final mark:String = "";
  public final tagNumber:Int = 0;
  @:Quantity("length")
  @:Default("0mm")
  public final tagX:QuantityValue;
  @:Quantity("length")
  @:Default("0mm")
  public final tagY:QuantityValue;
  @:Choice("none,flat,stepped")
  public final interiorCasing:String = "none";
  @:Choice("none,flat,stepped")
  public final exteriorCasing:String = "none";
  @:Quantity("length")
  @:Default("70mm")
  public final casingWidth:QuantityValue;
  @:Quantity("length")
  @:Default("16mm")
  public final casingDepth:QuantityValue;
  @:Choice("aluminium,white,black,timber")
  public final casingFinish:String = "white";
  @:Choice("none,flush,raised,recessed")
  public final threshold:String = "none";
  @:Quantity("length")
  @:Default("16mm")
  public final thresholdThickness:QuantityValue;
  @:Quantity("length")
  @:Default("8mm")
  public final thresholdRecess:QuantityValue;
  @:Choice("aluminium,white,black,timber")
  public final thresholdFinish:String = "aluminium";
  @:Reference("doorType")
  public final type:Null<String>;
  @:Quantity("length")
  @:Default("0mm")
  public final shadeProjection:QuantityValue;
  @:Quantity("length")
  @:Default("0mm")
  public final panelThickness:QuantityValue;
  @:Quantity("length")
  @:Default("0mm")
  public final frameDepth:QuantityValue;
  @:Choice("centre,exterior,interior,custom")
  public final framePosition:String = "centre";
  @:Quantity("length")
  @:Default("0mm")
  public final setback:QuantityValue;
  @:Quantity("length")
  @:Default("0mm")
  public final lintelHeight:QuantityValue;
  @:Quantity("length")
  @:Default("0mm")
  public final lintelBearing:QuantityValue;
  @:Quantity("length")
  @:Default("0mm")
  public final bracketPitch:QuantityValue;
  @:Quantity("length")
  @:Default("0mm")
  public final installationGap:QuantityValue;
  @:Choice("site,workshop")
  public final fitted:String = "site";
  public final steelReinforced:Bool = false;
  @:Choice("aluminium,white,black,timber")
  public final frameFinish:String = "timber";
  @:Choice("auto,lever,pull,none")
  public final handle:String = "auto";
  @:Choice("single,double,sliding")
  public final operation:String = "single";
  public final openPercent:Int = 0;
  @:Quantity("length")
  @:Default("0mm")
  public final frameWidth:QuantityValue;
  @:Labels(1)
  public final header:BlockHeader;
  @:Default("\"\"")
  public final face:OptionalFace;
  @:Quantity("length")
  public final along:Null<QuantityValue>;
  @:Quantity("length")
  public final fromEnd:Null<QuantityValue>;
  @:Quantity("length")
  public final width:QuantityValue;
  @:Quantity("length")
  public final height:QuantityValue;
  @:Choice("start,end")
  public final hinge:String = "start";
  @:Choice("in,out")
  public final swing:String = "in";
}

@:Labels(1)
struct WindowInput {
  public final frameMaterial:String = "";
  public final panelMaterial:String = "";
  public final trimMaterial:String = "";
  public final mark:String = "";
  public final tagNumber:Int = 0;
  @:Quantity("length")
  @:Default("0mm")
  public final tagX:QuantityValue;
  @:Quantity("length")
  @:Default("0mm")
  public final tagY:QuantityValue;
  @:Reference("windowType")
  public final type:Null<String>;
  @:Quantity("length")
  @:Default("0mm")
  public final shadeProjection:QuantityValue;
  @:Quantity("length")
  @:Default("0mm")
  public final panelThickness:QuantityValue;
  @:Quantity("length")
  @:Default("0mm")
  public final frameDepth:QuantityValue;
  @:Choice("centre,exterior,interior,custom")
  public final framePosition:String = "centre";
  @:Quantity("length")
  @:Default("0mm")
  public final setback:QuantityValue;
  @:Quantity("length")
  @:Default("0mm")
  public final lintelHeight:QuantityValue;
  @:Quantity("length")
  @:Default("0mm")
  public final lintelBearing:QuantityValue;
  @:Quantity("length")
  @:Default("0mm")
  public final bracketPitch:QuantityValue;
  @:Quantity("length")
  @:Default("0mm")
  public final installationGap:QuantityValue;
  @:Choice("site,workshop")
  public final fitted:String = "site";
  public final steelReinforced:Bool = false;
  @:Quantity("length")
  @:Default("0mm")
  public final sillThickness:QuantityValue;
  @:Quantity("length")
  @:Default("0mm")
  public final sillProjection:QuantityValue;
  @:Choice("aluminium,white,black,timber")
  public final frameFinish:String = "aluminium";
  @:Choice("start,end")
  public final hinge:String = "start";
  @:Choice("tilt,turn")
  public final openingMode:String = "turn";
  @:Choice("fixed,sliding,casement,tilt-and-turn")
  public final operation:String = "fixed";
  public final openPercent:Int = 0;
  @:Quantity("length")
  @:Default("0mm")
  public final frameWidth:QuantityValue;
  public final mullions:Int = 0;
  public final transoms:Int = 0;
  @:Labels(1)
  public final header:BlockHeader;
  @:Default("\"\"")
  public final face:OptionalFace;
  @:Quantity("length")
  public final along:Null<QuantityValue>;
  @:Quantity("length")
  public final fromEnd:Null<QuantityValue>;
  @:Quantity("length")
  public final width:QuantityValue;
  @:Quantity("length")
  public final height:QuantityValue;
  @:Quantity("length")
  public final sill:QuantityValue;
}

/** Derives the canonical `Building` HXON schema directly from `BuildingInput` and its nested structs. */
function buildingSchema():Result<Schema, String> {
  final info = typeInfo<BuildingInput>();
  final enriched:TypeInfo = {
    version: info.version,
    name: info.name,
    type: info.type,
    sourceKind: info.sourceKind,
    interfaces: info.interfaces,
    flat: info.flat,
    portable: info.portable,
    size: info.size,
    alignment: info.alignment,
    annotations: info.annotations,
    annotationValues: info.annotationValues,
    fields: [for (field in info.fields) enrichNode(field)],
    arguments: info.arguments,
    hash: info.hash
  };
  return Schema.fromStruct(enriched, "Building", stripQuantityDoc(JsonSchema.of<BuildingInput>()));
}

function enrichNode(node:TypeInfoNode):TypeInfoNode {
  final fields = [for (f in node.fields) enrichNode(f)];
  final arguments = [for (a in node.arguments) enrichNode(a)];
  final type = node.type == "enum:std.json.JsonValue<>" ? "Any" : node.type;
  var annotations = node.annotations;
  var annotationValues = node.annotationValues;
  if (annotationValues.length == 0) {
    for (f in fields) {
      if (f.name == "header"
        && (f.type == "class:std.schema.BlockHeader<>" || f.type == "class:BlockHeader<>")
        && f.annotationValues.length > 0) {
        annotations = f.annotations;
        annotationValues = f.annotationValues;
        break;
      }
    }
  }
  return {
    name: node.name,
    type: type,
    flat: node.flat,
    portable: node.portable,
    size: node.size,
    alignment: node.alignment,
    offset: node.offset,
    defaultValue: node.defaultValue,
    annotations: annotations,
    annotationValues: annotationValues,
    fields: fields,
    arguments: arguments,
    recursive: node.recursive,
    quantity: node.quantity
  };
}

function stripQuantityDoc(value:JsonValue):JsonValue {
  return switch value {
    case Object(entries):
      final filtered:Array<JsonField> = [];
      for (entry in entries) {
        if (entry.name == "description"
          && entry.value.asText() == "A measured value in the host's base units, with the dimension retained.")
          continue;
        filtered.push(new JsonField(entry.name, stripQuantityDoc(entry.value)));
      }
      Object(JsonObject.of(filtered));
    case List(items): List([for (item in items) stripQuantityDoc(item)]);
    default: value;
  };
}
