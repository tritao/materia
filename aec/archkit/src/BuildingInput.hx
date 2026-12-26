package archkit;

import std.json.JsonValue;
import std.schema.BlockHeader;
import std.schema.Quantity;

struct UseInput {
  public final header:BlockHeader;
  public final component:String;
  public final version:Null<String>;
  public final sha256:Null<String>;
}

struct SetInput {
  public final header:BlockHeader;
  public final value:JsonValue;
}

struct HostInput {
  public final header:BlockHeader;
  public final value:JsonValue;
}

struct ComponentInput {
  public final header:BlockHeader;
  public final of:String;
  public final face:String;
  public final along:Null<Quantity>;
  public final fromEnd:Null<Quantity>;
  public final height:Null<Quantity>;
  public final x:Quantity;
  public final y:Quantity;
  public final z:Quantity;
  public final yaw:Quantity;
  public final set:Array<SetInput>;
  public final host:Array<HostInput>;
}

struct PartInput {
  public final header:BlockHeader;
  public final x:Quantity;
  public final y:Quantity;
  public final width:Quantity;
  public final depth:Quantity;
}

struct FurnitureInput {
  public final header:BlockHeader;
  public final x:Quantity;
  public final y:Quantity;
  public final width:Quantity;
  public final depth:Quantity;
  public final face:String;
  public final along:Null<Quantity>;
  public final fromEnd:Null<Quantity>;
  public final clearance:Quantity;
  public final after:Null<String>;
  public final role:String;
}

struct SpaceInput {
  public final wallFinish:Null<String>;
  public final floorFinish:Null<String>;
  public final ceilingAssembly:Null<String>;
  public final ceilingHeight:Quantity;
  public final skirtingAssembly:Null<String>;
  public final skirtingHeight:Quantity;
  public final part:Array<PartInput>;
  public final furniture:Array<FurnitureInput>;
  public final door:Array<DoorInput>;
  public final window:Array<WindowInput>;
  public final servicePoint:Array<ServicePointInput>;
  public final serviceBox:Array<ServiceBoxInput>;
  public final component:Array<ComponentInput>;
  public final header:BlockHeader;
  public final number:String;
  public final use:String;
  public final x:Quantity;
  public final y:Quantity;
  public final width:Quantity;
  public final depth:Quantity;
}

struct PartitionInput {
  public final header:BlockHeader;
  public final startX:Quantity;
  public final startY:Quantity;
  public final endX:Quantity;
  public final endY:Quantity;
  public final assembly:String;
  public final door:Array<DoorInput>;
  public final window:Array<WindowInput>;
  public final baseRun:Array<BaseRunInput>;
  public final steelMachining:Array<SteelMachiningInput>;
  public final panelBreak:Array<PanelBreakInput>;
  public final backingStud:Array<BackingStudInput>;
  public final moveStud:Array<MoveStudInput>;
  public final suppressStud:Array<SuppressStudInput>;
  public final steelPreset:String;
  public final studSpacing:Quantity;
  public final steelTrack:String;
  public final steelRoofHead:Bool;
  public final bearing:String;
  public final steelBase:String;
  public final steelRivet:String;
  public final steelPitch:Quantity;
  public final steelEndDistance:Quantity;
  public final steelEdgeDistance:Quantity;
  public final steelFlangeSide:String;
  public final steelRowSide:String;
  public final steelBrace:String;
  public final steelBraceWidth:Quantity;
  public final steelBraceGauge:Quantity;
  public final steelBridgeHeight:Quantity;
  public final steelBlockHeight:Quantity;
  public final steelBlockSpacing:Quantity;
  public final steelExterior:String;
}

struct BaseRunInput {
  public final header:BlockHeader;
  public final along:Quantity;
  public final count:Int;
  public final side:String;
}

struct RoomInput {
  public final wallFinish:Null<String>;
  public final floorFinish:Null<String>;
  public final ceilingAssembly:Null<String>;
  public final ceilingHeight:Quantity;
  public final skirtingAssembly:Null<String>;
  public final skirtingHeight:Quantity;
  public final header:BlockHeader;
  public final number:String;
  public final use:String;
  public final x:Quantity;
  public final y:Quantity;
}

struct NoteInput {
  public final header:BlockHeader;
  public final x:Quantity;
  public final y:Quantity;
  public final target:String;
  public final along:Quantity;
  public final elbow:Bool;
  public final leader:Bool;
  public final tipX:Quantity;
  public final tipY:Quantity;
}

struct DimensionInput {
  public final offset:Quantity;
  public final header:BlockHeader;
  public final target:String;
}

struct LockInput {
  public final target:String;
  public final header:BlockHeader;
  public final room:Null<String>;
  public final length:Quantity;
}

struct AlignmentInput {
  public final offset:Quantity;
  public final header:BlockHeader;
  public final room:String;
  public final driver:String;
  public final side:String;
}

struct OpeningArrayInput {
  public final header:BlockHeader;
  public final members:Array<String>;
}

struct OpeningAlignmentInput {
  public final offset:Quantity;
  public final driverSide:String;
  public final header:BlockHeader;
  public final target:String;
  public final driver:String;
}

struct WallDistanceInput {
  public final header:BlockHeader;
  public final target:String;
  public final driver:String;
  public final offset:Quantity;
}

struct CornerInput {
  public final bearingSpans:String;
  public final bearing:String;
  public final lengthLock:Quantity;
  public final angleLock:Float;
  public final door:Array<DoorInput>;
  public final window:Array<WindowInput>;
  public final header:BlockHeader;
  public final x:Quantity;
  public final y:Quantity;
}

struct PolygonRoomInput {
  public final wallFinish:Null<String>;
  public final floorFinish:Null<String>;
  public final ceilingAssembly:Null<String>;
  public final ceilingHeight:Quantity;
  public final skirtingAssembly:Null<String>;
  public final skirtingHeight:Quantity;
  public final corner:Array<CornerInput>;
  public final header:BlockHeader;
  public final thickness:Quantity;
}

struct CeilingInput {
  public final ceilingVoid:Array<CeilingVoidInput>;
  public final ceilingSupport:Array<CeilingSupportInput>;
  public final header:BlockHeader;
  public final source:String;
  public final x:Quantity;
  public final y:Quantity;
  public final width:Quantity;
  public final depth:Quantity;
  public final elevation:Quantity;
  public final profile:String;
  public final spacing:Quantity;
  public final lining:String;
  public final insulation:Quantity;
  public final joistAxis:String;
  public final direction:String;
}

struct CeilingVoidInput {
  public final header:BlockHeader;
  public final x:Quantity;
  public final y:Quantity;
  public final width:Quantity;
  public final depth:Quantity;
}

struct CeilingSupportInput {
  public final x:Quantity;
  public final header:BlockHeader;
  public final y:Quantity;
}

struct FrameFixingInput {
  public final header:BlockHeader;
  public final frame:String;
  public final rim:String;
  public final target:String;
  public final mode:String;
}

struct LevelInput {
  public final component:Array<ComponentInput>;
  public final mepCircuit:Array<MepCircuitInput>;
  public final mepPipe:Array<MepPipeInput>;
  public final frameFixing:Array<FrameFixingInput>;
  public final floorSupport:Array<CeilingSupportInput>;
  public final floorVoid:Array<CeilingVoidInput>;
  public final joistAxis:String;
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
  public final elevation:Quantity;
  public final height:Quantity;
  public final slab:Quantity;
  public final slabAssembly:Null<String>;
  public final floorProfile:String;
  public final joistSpacing:Quantity;
  public final latticePattern:String;
  public final latticeDepth:Quantity;
  public final braceSpacing:Quantity;
  public final raftThickness:Quantity;
  public final raftProjection:Quantity;
  public final raftEdgeWidth:Quantity;
  public final raftEdgeDrop:Quantity;
  public final raftEdgeAssembly:Null<String>;
  public final raftExposure:Quantity;
  public final padFootings:Bool;
  public final stripWidth:Quantity;
  public final stripDepth:Quantity;
  public final stripStepAxis:String;
  public final stripStepRun:Quantity;
  public final stripStepRise:Quantity;
  public final stripEmbedment:Quantity;
  public final floorFoundation:Quantity;
  public final space:Array<SpaceInput>;
}

/** HXON input contract. Physical and topological invariants are checked by Plan. */
struct DoorTypeInput {
  public final operation:String;
  public final lintelHeight:Quantity;
  public final lintelBearing:Quantity;
  public final handle:String;
  public final interiorCasing:String;
  public final exteriorCasing:String;
  public final casingWidth:Quantity;
  public final casingDepth:Quantity;
  public final casingFinish:String;
  public final threshold:String;
  public final thresholdThickness:Quantity;
  public final thresholdRecess:Quantity;
  public final thresholdFinish:String;
  public final frameMaterial:String;
  public final panelMaterial:String;
  public final trimMaterial:String;
  public final casingMaterial:String;
  public final thresholdMaterial:String;
  public final frameWidth:Quantity;
  public final shadeProjection:Quantity;
  public final panelThickness:Quantity;
  public final frameDepth:Quantity;
  public final framePosition:String;
  public final setback:Quantity;
  public final frameFinish:String;
  public final header:BlockHeader;
  public final width:Quantity;
  public final height:Quantity;
}

struct WindowTypeInput {
  public final operation:String;
  public final lintelHeight:Quantity;
  public final lintelBearing:Quantity;
  public final sillThickness:Quantity;
  public final sillProjection:Quantity;
  public final frameMaterial:String;
  public final panelMaterial:String;
  public final trimMaterial:String;
  public final frameWidth:Quantity;
  public final shadeProjection:Quantity;
  public final panelThickness:Quantity;
  public final frameDepth:Quantity;
  public final framePosition:String;
  public final setback:Quantity;
  public final frameFinish:String;
  public final mullions:Int;
  public final transoms:Int;
  public final header:BlockHeader;
  public final width:Quantity;
  public final height:Quantity;
  public final sill:Quantity;
}

struct SurveyPointInput {
  public final header:BlockHeader;
  public final code:String;
  public final easting:Quantity;
  public final northing:Quantity;
  public final elevation:Quantity;
}

struct PlatformInput {
  public final header:BlockHeader;
  public final gradeLevel:Quantity;
  public final platformRings:String;
  public final slopeX:Float;
  public final slopeY:Float;
  public final platformEdge:String;
  public final platformBatter:Float;
  public final wallThickness:Quantity;
  public final wallBase:Bool;
  public final wallBaseThickness:Quantity;
  public final wallToe:Quantity;
  public final wallHeel:Quantity;
}

struct DxfLayerInput {
  public final header:BlockHeader;
  public final role:String;
}

struct DxfImportInput {
  public final header:BlockHeader;
  public final units:String;
  public final skipDuplicates:Bool;
  public final mappedBoundary:Bool;
  public final mappedBreaklines:Bool;
  public final dxfLayer:Array<DxfLayerInput>;
}

struct BenchmarkInput {
  public final header:BlockHeader;
  public final easting:Quantity;
  public final northing:Quantity;
  public final elevation:Quantity;
}

struct LandImportInput {
  public final header:BlockHeader;
  public final surface:String;
  public final units:String;
  public final mappedBoundary:Bool;
  public final mappedBreaklines:Bool;
}

struct TerrainInput {
  public final importLandXML:Array<LandImportInput>;
  public final surveyExclusions:String;
  public final importDXF:Array<DxfImportInput>;
  public final benchmark:Array<BenchmarkInput>;
  public final platform:Array<PlatformInput>;
  public final header:BlockHeader;
  public final showRunoff:Bool;
  public final drainOutlets:String;
  public final drainChannels:String;
  public final cutChannels:Bool;
  public final channelWidth:Quantity;
  public final channelDepth:Quantity;
  public final channelBatter:Float;
  public final earthworkStage:String;
  public final excavate:Bool;
  public final clearance:Quantity;
  public final gradeSite:Bool;
  public final gradeLevel:Quantity;
  public final boundedGrade:Bool;
  public final platformRings:String;
  public final platformX:Quantity;
  public final platformY:Quantity;
  public final platformWidth:Quantity;
  public final platformDepth:Quantity;
  public final slopeX:Float;
  public final slopeY:Float;
  public final platformEdge:String;
  public final platformBatter:Float;
  public final wallThickness:Quantity;
  public final wallBase:Bool;
  public final wallBaseThickness:Quantity;
  public final wallToe:Quantity;
  public final wallHeel:Quantity;
  public final pitBatter:Float;
  public final buildingX:Quantity;
  public final buildingY:Quantity;
  public final buildingAngle:Float;
  public final gridAngle:Float;
  public final crs:String;
  public final faces:String;
  public final parcel:String;
  public final siteBoundary:String;
  public final breaklines:String;
  public final originE:Quantity;
  public final originN:Quantity;
  public final datum:Quantity;
  public final interval:Quantity;
  public final surveyPoint:Array<SurveyPointInput>;
}

struct ServicePointInput {
  public final device:String;
  public final circuit:String;
  public final joint:Null<String>;
  public final header:BlockHeader;
  public final level:Null<String>;
  public final fixture:Null<String>;
  public final wall:Null<String>;
  public final space:Null<String>;
  public final face:String;
  public final from:Null<String>;
  public final x:Quantity;
  public final y:Quantity;
  public final z:Null<Quantity>;
  public final along:Null<Quantity>;
  public final fromEnd:Null<Quantity>;
  public final offset:Null<Quantity>;
  public final height:Null<Quantity>;
  public final drop:Null<Quantity>;
  public final dx:Null<Quantity>;
  public final dy:Null<Quantity>;
  public final dz:Null<Quantity>;
}

struct ServiceRunInput {
  public final header:BlockHeader;
  public final system:String;
  public final diameter:Quantity;
  public final path:Array<String>;
}

struct MepCircuitInput {
  public final header:BlockHeader;
  public final system:String;
  public final source:String;
  public final targets:Array<String>;
  public final diameter:Quantity;
  public final corridor:String;
  public final topology:String;
  public final circuit:String;
  public final skirtingHeight:Null<Quantity>;
  public final loftDrop:Null<Quantity>;
  public final girderClearance:Null<Quantity>;
  public final maxPoints:Int;
}

struct MepPipeInput {
  public final header:BlockHeader;
  public final system:String;
  public final from:String;
  public final to:String;
  public final diameter:Quantity;
  public final corridor:String;
  public final wall:Null<String>;
  public final minSlope:Float;
  public final loftDrop:Null<Quantity>;
  public final underSlabDepth:Null<Quantity>;
}

struct ServiceFrameInput {
  public final header:BlockHeader;
  public final wall:String;
  public final space:Null<String>;
  public final along:Quantity;
  public final width:Quantity;
  public final depth:Quantity;
  public final height:Quantity;
  public final profile:String;
  public final spacing:Quantity;
  public final rails:Array<Quantity>;
}

struct ServiceBoxInput {
  public final header:BlockHeader;
  public final wall:Null<String>;
  public final face:String;
  public final space:Null<String>;
  public final along:Quantity;
  public final z:Quantity;
  public final width:Quantity;
  public final depth:Quantity;
  public final height:Quantity;
  public final spaces:Int;
}

struct CircuitInput {
  public final header:BlockHeader;
  public final code:String;
  public final type:String;
  public final group:String;
  /** Current the devices draw together, in amperes. 0 takes the breaker's rating. */
  public final load:Int;
}

struct CeilingHatchInput {
  public final header:BlockHeader;
  public final space:String;
  public final x:Quantity;
  public final y:Quantity;
  public final width:Quantity;
  public final depth:Quantity;
}

struct BuildingInput {
  public final northAngle:Float;
  public final dimensionUnit:String;
  public final dimensionPrecision:Int;
  public final dimensionMarker:String;
  public final dimensionTextHeight:Quantity;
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
  public final header:BlockHeader;
  public final exterior:Null<String>;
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

struct StairInput {
  public final header:BlockHeader;
  public final base:String;
  public final top:String;
  public final x:Quantity;
  public final y:Quantity;
  public final direction:String;
  public final run:Quantity;
  public final width:Quantity;
  public final layout:String;
  public final winders:Int;
  public final stringerWidth:Quantity;
  public final treadThickness:Quantity;
  public final railHeight:Quantity;
  public final railSides:String;
  public final railMaterial:String;
  public final railThickness:Quantity;
  public final infill:String;
  public final infillSpacing:Quantity;
  public final infillThickness:Quantity;
  public final autoGuard:Bool;
  public final guardHeight:Quantity;
  public final postSpacing:Quantity;
  public final landingDepth:Quantity;
  public final balanced:Bool;
  public final risers:Int;
  public final headroom:Quantity;
}

struct EaveInput {
  public final header:BlockHeader;
  public final owner:String;
  public final face:String;
  public final overhang:Quantity;
}

struct SlopeInput {
  public final header:BlockHeader;
  public final owner:String;
  public final face:String;
  public final pitch:Int;
}

struct GableInput {
  public final header:BlockHeader;
  public final owner:String;
  public final face:String;
}

struct PenetrationInput {
  public final header:BlockHeader;
  public final kind:String;
  public final profile:String;
  public final x:Quantity;
  public final y:Quantity;
  public final width:Quantity;
  public final depth:Quantity;
  public final height:Quantity;
  public final thickness:Quantity;
  public final bodyMaterial:String;
  public final flashingMaterial:String;
}

struct DormerInput {
  public final junction:String;
  public final overhang:Quantity;
  public final header:BlockHeader;
  public final x:Quantity;
  public final y:Quantity;
  public final width:Quantity;
  public final depth:Quantity;
  public final height:Quantity;
  public final form:String;
  public final pitch:Int;
  public final wallMaterial:String;
  public final roofMaterial:String;
  public final frameMaterial:String;
  public final glassMaterial:String;
}

struct SkylightInput {
  public final header:BlockHeader;
  public final x:Quantity;
  public final y:Quantity;
  public final width:Quantity;
  public final depth:Quantity;
  public final frameWidth:Quantity;
  public final frameMaterial:String;
  public final glassMaterial:String;
}

struct GirderInput {
  public final header:BlockHeader;
  public final profile:String;
  public final line:String;
  public final start:String;
  public final end:String;
  public final startOverhang:Quantity;
  public final endOverhang:Quantity;
}

struct PurlinsInput {
  public final header:BlockHeader;
  public final profile:String;
  public final lines:Int;
  public final walls:Array<String>;
  public final carrierSpacing:Quantity;
  public final carrierRise:Quantity;
  public final girder:Array<GirderInput>;
}

struct RoofInput {
  public final purlins:Array<PurlinsInput>;
  public final penetration:Array<PenetrationInput>;
  public final dormer:Array<DormerInput>;
  public final skylight:Array<SkylightInput>;
  public final eave:Array<EaveInput>;
  public final slope:Array<SlopeInput>;
  public final gable:Array<GableInput>;
  public final header:BlockHeader;
  public final level:String;
  public final form:String;
  public final ridge:String;
  public final pitch:Int;
  public final assembly:Null<String>;
  public final thickness:Quantity;
  public final overhang:Quantity;
  public final gutter:String;
  public final scupperEdge:String;
  public final gutterWidth:Quantity;
  public final gutterDepth:Quantity;
  public final gutterMaterial:String;
  public final downpipe:String;
  public final downpipeSize:Quantity;
  public final downpipeInset:Quantity;
  public final downpipeGap:Quantity;
  public final downpipeMaterial:String;
  public final parapet:Bool;
  public final parapetHeight:Quantity;
  public final parapetThickness:Quantity;
  public final parapetMaterial:String;
  public final parapetOpen:String;
  public final fascia:Bool;
  public final fasciaThickness:Quantity;
  public final fasciaDrop:Quantity;
  public final fasciaMaterial:String;
  public final soffit:String;
  public final soffitThickness:Quantity;
  public final soffitMaterial:String;
  public final rimAssembly:Null<String>;
  public final rimInset:Quantity;
  public final cassetteCover:Null<String>;
  public final ventGap:Quantity;
  public final cassettePattern:String;
  public final cassetteSpacing:Quantity;
}

struct ScheduleInput {
  public final header:BlockHeader;
  public final type:String;
  public final groupBy:String;
  public final use:String;
  public final level:Null<String>;
  public final category:String;
  public final assembly:String;
  public final material:String;
  public final columns:Array<String>;
}

struct RevisionInput {
  public final header:BlockHeader;
  public final date:String;
  public final description:String;
}

struct SheetInput {
  public final revision:Array<RevisionInput>;
  public final drawnBy:String;
  public final checkedBy:String;
  public final status:String;
  public final header:BlockHeader;
  public final paper:String;
  public final portrait:Bool;
  public final number:String;
  /** The project the sheet belongs to, such as `electrical`. Blank is architecture. */
  public final discipline:String;
  public final viewport:Array<ViewportInput>;
}

struct ViewportInput {
  public final pinnedDimensions:Bool;
  public final cropLeft:Quantity;
  public final cropBottom:Quantity;
  public final cropWidth:Quantity;
  public final cropHeight:Quantity;
  public final services:String;
  public final dimensions:Bool;
  public final header:BlockHeader;
  public final view:String;
  public final scale:Int;
  public final x:Quantity;
  public final y:Quantity;
}

struct ElevationInput {
  public final markerX:Quantity;
  public final markerY:Quantity;
  public final header:BlockHeader;
  public final from:String;
}

struct SectionInput {
  public final header:BlockHeader;
  public final plane:String;
  public final offset:Quantity;
}

struct BeamInput {
  public final header:BlockHeader;
  public final level:String;
  public final start:String;
  public final end:String;
  public final width:Quantity;
  public final depth:Quantity;
}

struct ColumnInput {
  public final pad:String;
  public final padWidth:Quantity;
  public final padDepth:Quantity;
  public final padThickness:Quantity;
  public final pedestalHeight:Quantity;
  public final header:BlockHeader;
  public final base:String;
  public final top:String;
  public final x:Quantity;
  public final y:Quantity;
  public final width:Quantity;
  public final depth:Quantity;
}

struct AssemblyInput {
  public final header:BlockHeader;
  public final layer:Array<LayerInput>;
  public final wallContribution:String;
  public final steelAssembly:String;
  public final steelCore:Quantity;
  public final steelPreset:String;
  public final studSpacing:Quantity;
  public final steelTrack:String;
  public final steelRivet:String;
  public final steelPitch:Quantity;
  public final steelEndDistance:Quantity;
  public final steelEdgeDistance:Quantity;
  public final steelFlangeSide:String;
  public final steelRowSide:String;
  public final steelBrace:String;
  public final steelBraceWidth:Quantity;
  public final steelBraceGauge:Quantity;
  public final steelBridgeHeight:Quantity;
  public final steelBlockHeight:Quantity;
  public final steelBlockSpacing:Quantity;
}

struct MaterialInput {
  public final header:BlockHeader;
  public final color:String;
  public final density:Float;
}

struct LayerInput {
  public final face:String;
  public final material:String;
  public final header:BlockHeader;
  public final thickness:Quantity;
  public final fitted:String;
  public final jointSetback:Quantity;
  public final workshopBase:Quantity;
  public final workshopTop:Quantity;
}

struct DeckInput {
  public final header:BlockHeader;
  public final kind:String;
  public final along:Quantity;
  public final width:Quantity;
  public final depth:Quantity;
  public final thickness:Quantity;
  public final jointWidth:Quantity;
  public final outwardFall:Quantity;
  public final wallGap:Quantity;
  public final drop:Quantity;
  public final surface:Null<String>;
  public final guard:String;
  public final guardHeight:Quantity;
  public final guardThickness:Quantity;
  public final postSpacing:Quantity;
}

struct WallInput {
  public final deck:Array<DeckInput>;
  public final header:BlockHeader;
  public final owner:String;
  public final face:String;
  public final span:String;
  public final neighbor:Null<String>;
  public final assembly:Null<String>;
  public final open:Bool;
  public final door:Array<DoorInput>;
  public final window:Array<WindowInput>;
  public final servicePoint:Array<ServicePointInput>;
  public final serviceBox:Array<ServiceBoxInput>;
  public final steelMachining:Array<SteelMachiningInput>;
  public final panelBreak:Array<PanelBreakInput>;
  public final backingStud:Array<BackingStudInput>;
  public final moveStud:Array<MoveStudInput>;
  public final suppressStud:Array<SuppressStudInput>;
  public final steelPreset:String;
  public final studSpacing:Quantity;
  public final steelTrack:String;
  public final steelRoofHead:Bool;
  public final bearing:String;
  public final steelBase:String;
  public final steelRivet:String;
  public final steelPitch:Quantity;
  public final steelEndDistance:Quantity;
  public final steelEdgeDistance:Quantity;
  public final steelFlangeSide:String;
  public final steelRowSide:String;
  public final steelBrace:String;
  public final steelBraceWidth:Quantity;
  public final steelBraceGauge:Quantity;
  public final steelBridgeHeight:Quantity;
  public final steelBlockHeight:Quantity;
  public final steelBlockSpacing:Quantity;
  public final steelExterior:String;
}

struct MoveStudInput {
  public final header:BlockHeader;
  public final member:String;
  public final bayEnd:String;
  public final spacing:Null<Quantity>;
  public final along:Quantity;
}

struct SuppressStudInput {
  public final header:BlockHeader;
  public final member:String;
  public final bayEnd:String;
  public final spacing:Null<Quantity>;
}

struct BackingStudInput {
  public final header:BlockHeader;
  public final along:Quantity;
  public final facing:String;
}

struct PanelBreakInput {
  public final header:BlockHeader;
  public final along:Quantity;
}

struct SteelMachiningInput {
  public final header:BlockHeader;
  public final studServiceRun:Array<StudServiceInput>;
  public final trackServiceRun:Array<TrackServiceInput>;
  public final endChamfer:Array<EndChamferInput>;
}

struct StudServiceInput {
  public final header:BlockHeader;
  public final from:Quantity;
  public final to:Quantity;
  public final elevation:Quantity;
}

struct TrackServiceInput {
  public final header:BlockHeader;
  public final along:Quantity;
  public final from:Quantity;
  public final to:Quantity;
}

struct EndChamferInput {
  public final header:BlockHeader;
  public final member:String;
  public final end:String;
}

struct DoorInput {
  public final frameMaterial:String;
  public final panelMaterial:String;
  public final trimMaterial:String;
  public final casingMaterial:String;
  public final thresholdMaterial:String;
  public final mark:String;
  public final tagNumber:Int;
  public final tagX:Quantity;
  public final tagY:Quantity;
  public final interiorCasing:String;
  public final exteriorCasing:String;
  public final casingWidth:Quantity;
  public final casingDepth:Quantity;
  public final casingFinish:String;
  public final threshold:String;
  public final thresholdThickness:Quantity;
  public final thresholdRecess:Quantity;
  public final thresholdFinish:String;
  public final type:Null<String>;
  public final shadeProjection:Quantity;
  public final panelThickness:Quantity;
  public final frameDepth:Quantity;
  public final framePosition:String;
  public final setback:Quantity;
  public final lintelHeight:Quantity;
  public final lintelBearing:Quantity;
  public final bracketPitch:Quantity;
  public final installationGap:Quantity;
  public final fitted:String;
  public final steelReinforced:Bool;
  public final frameFinish:String;
  public final handle:String;
  public final operation:String;
  public final openPercent:Int;
  public final frameWidth:Quantity;
  public final header:BlockHeader;
  public final face:String;
  public final along:Null<Quantity>;
  public final fromEnd:Null<Quantity>;
  public final width:Quantity;
  public final height:Quantity;
  public final hinge:String;
  public final swing:String;
}

struct WindowInput {
  public final frameMaterial:String;
  public final panelMaterial:String;
  public final trimMaterial:String;
  public final mark:String;
  public final tagNumber:Int;
  public final tagX:Quantity;
  public final tagY:Quantity;
  public final type:Null<String>;
  public final shadeProjection:Quantity;
  public final panelThickness:Quantity;
  public final frameDepth:Quantity;
  public final framePosition:String;
  public final setback:Quantity;
  public final lintelHeight:Quantity;
  public final lintelBearing:Quantity;
  public final bracketPitch:Quantity;
  public final installationGap:Quantity;
  public final fitted:String;
  public final steelReinforced:Bool;
  public final sillThickness:Quantity;
  public final sillProjection:Quantity;
  public final frameFinish:String;
  public final hinge:String;
  public final openingMode:String;
  public final operation:String;
  public final openPercent:Int;
  public final frameWidth:Quantity;
  public final mullions:Int;
  public final transoms:Int;
  public final header:BlockHeader;
  public final face:String;
  public final along:Null<Quantity>;
  public final fromEnd:Null<Quantity>;
  public final width:Quantity;
  public final height:Quantity;
  public final sill:Quantity;
}
