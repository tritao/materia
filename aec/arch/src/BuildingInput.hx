package materia.arch;

import materia.arch.BuildingMepInput.CeilingHatchInput;
import materia.arch.BuildingMepInput.CircuitInput;
import materia.arch.BuildingMepInput.MepCircuitInput;
import materia.arch.BuildingMepInput.MepPipeInput;
import materia.arch.BuildingMepInput.ServiceBoxInput;
import materia.arch.BuildingMepInput.ServiceFrameInput;
import materia.arch.BuildingMepInput.ServicePointInput;
import materia.arch.BuildingMepInput.ServiceRunInput;
import materia.arch.BuildingOpeningInput.DoorTypeInput;
import materia.arch.BuildingOpeningInput.WindowTypeInput;
import materia.arch.BuildingRoofInput.RoofInput;
import materia.arch.BuildingRoofInput.StairInput;
import materia.arch.BuildingRoomInput.ComponentInput;
import materia.arch.BuildingRoomInput.LevelInput;
import materia.arch.BuildingRoomInput.UseInput;
import materia.arch.BuildingSheetInput.ElevationInput;
import materia.arch.BuildingSheetInput.ScheduleInput;
import materia.arch.BuildingSheetInput.SectionInput;
import materia.arch.BuildingSheetInput.SheetInput;
import materia.arch.BuildingStructureInput.AssemblyInput;
import materia.arch.BuildingStructureInput.BeamInput;
import materia.arch.BuildingStructureInput.ColumnInput;
import materia.arch.BuildingStructureInput.MaterialInput;
import materia.arch.BuildingStructureInput.WallInput;
import materia.arch.BuildingTerrainInput.TerrainInput;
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
