package materia.arch;

import materia.arch.BuildingInputEnums.DriverSide;
import materia.arch.BuildingInputEnums.FurnitureRole;
import materia.arch.BuildingInputEnums.OptionalFace;
import materia.arch.BuildingInputEnums.OptionalSteelSide;
import materia.arch.BuildingInputEnums.TrussPattern;
import materia.arch.BuildingMepInput.MepCircuitInput;
import materia.arch.BuildingMepInput.MepPipeInput;
import materia.arch.BuildingMepInput.ServiceBoxInput;
import materia.arch.BuildingMepInput.ServicePointInput;
import materia.arch.BuildingOpeningInput.DoorInput;
import materia.arch.BuildingOpeningInput.WindowInput;
import materia.arch.BuildingStructureInput.BackingStudInput;
import materia.arch.BuildingStructureInput.MoveStudInput;
import materia.arch.BuildingStructureInput.PanelBreakInput;
import materia.arch.BuildingStructureInput.SteelMachiningInput;
import materia.arch.BuildingStructureInput.SuppressStudInput;
import std.json.JsonValue;
import std.schema.BlockHeader;
import std.schema.Quantity as QuantityValue;
import std.schema.meta.Choice;
import std.schema.meta.Default;
import std.schema.meta.Doc;
import std.schema.meta.Labels;
import std.schema.meta.Quantity;
import std.schema.meta.Reference;

@:Labels(1)
struct UseInput {
  public final header:BlockHeader;
  @:Doc("Canonical component ID resolved against AecComponentRegistry.")
  public final component:String;
  public final version:Null<String>;
  public final sha256:Null<String>;
}

@:Labels(1)
struct SetInput {
  public final header:BlockHeader;
  public final value:JsonValue;
}

@:Labels(1)
struct HostInput {
  public final header:BlockHeader;
  public final value:JsonValue;
}

@:Labels(1)
struct ComponentInput {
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
  public final wallRun:Array<WallRunInput>;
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
struct CabinetUnitInput {
  public final header:BlockHeader;
  @:Choice("base,drawer,sink,hob,tall,wall")
  public final kind:String = "base";
  @:Quantity("length")
  @:Default("600mm")
  public final width:QuantityValue;
  public final drawers:Int = 0;
  public final shelves:Int = 1;
}

@:Labels(1)
struct BaseRunInput {
  public final header:BlockHeader;
  @:Quantity("length")
  @:Default("0mm")
  public final along:QuantityValue;
  public final count:Int = 0;
  @:Choice("negative,positive")
  public final side:String = "positive";
  public final unit:Array<CabinetUnitInput>;
}

@:Labels(1)
struct WallRunInput {
  public final header:BlockHeader;
  @:Quantity("length")
  @:Default("0mm")
  public final along:QuantityValue;
  @:Quantity("length")
  @:Default("1450mm")
  public final elevation:QuantityValue;
  public final count:Int = 0;
  @:Choice("negative,positive")
  public final side:String = "positive";
  public final unit:Array<CabinetUnitInput>;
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
  public final header:BlockHeader;
  public final target:String;
}

@:Labels(1)
struct LockInput {
  @:Doc("A door, a window or a wall. A wall without a block of its own goes by its generated ID, such as auto-a1-east-a2.")
  public final target:String = "";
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
  public final header:BlockHeader;
  @:Reference
  public final target:String;
  @:Reference
  public final driver:String;
}

@:Labels(1)
struct WallDistanceInput {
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
  public final header:BlockHeader;
  @:Quantity("length")
  @:Default("200mm")
  public final thickness:QuantityValue;
}

@:Labels(1)
struct CeilingInput {
  public final ceilingVoid:Array<CeilingVoidInput>;
  public final ceilingSupport:Array<CeilingSupportInput>;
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
  public final header:BlockHeader;
  @:Quantity("length")
  @:Default("0mm")
  public final y:QuantityValue;
}

@:Labels(1)
struct FrameFixingInput {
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
