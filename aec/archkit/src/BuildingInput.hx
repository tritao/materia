package archkit;

import archkit.BuildingMepInput.CeilingHatchInput;
import archkit.BuildingMepInput.CircuitInput;
import archkit.BuildingMepInput.MepCircuitInput;
import archkit.BuildingMepInput.MepPipeInput;
import archkit.BuildingMepInput.ServiceBoxInput;
import archkit.BuildingMepInput.ServiceFrameInput;
import archkit.BuildingMepInput.ServicePointInput;
import archkit.BuildingMepInput.ServiceRunInput;
import archkit.BuildingOpeningInput.DoorTypeInput;
import archkit.BuildingOpeningInput.WindowTypeInput;
import archkit.BuildingRoofInput.RoofInput;
import archkit.BuildingRoofInput.StairInput;
import archkit.BuildingRoomInput.ComponentInput;
import archkit.BuildingRoomInput.LevelInput;
import archkit.BuildingRoomInput.UseInput;
import archkit.BuildingSheetInput.ElevationInput;
import archkit.BuildingSheetInput.ScheduleInput;
import archkit.BuildingSheetInput.SectionInput;
import archkit.BuildingSheetInput.SheetInput;
import archkit.BuildingStructureInput.AssemblyInput;
import archkit.BuildingStructureInput.BeamInput;
import archkit.BuildingStructureInput.ColumnInput;
import archkit.BuildingStructureInput.MaterialInput;
import archkit.BuildingStructureInput.WallInput;
import archkit.BuildingTerrainInput.TerrainInput;
import std.schema.BlockHeader;
import std.schema.Quantity as QuantityValue;
import std.schema.Schema;
import std.schema.meta.Block;
import std.schema.meta.Choice;
import std.schema.meta.Default;
import std.schema.meta.Labels;
import std.schema.meta.Quantity;
import std.schema.meta.Reference;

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

/** Derives the canonical `Building` HXON schema directly from `BuildingInput` and its nested structs. */
function buildingSchema():Result<Schema, String> return Schema.fromType<BuildingInput>("Building");
