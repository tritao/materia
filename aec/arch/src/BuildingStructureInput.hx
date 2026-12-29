package materia.arch;

import materia.arch.BuildingInputEnums.LayerFace;
import materia.arch.BuildingInputEnums.OptionalSteelSide;
import materia.arch.BuildingMepInput.ServiceBoxInput;
import materia.arch.BuildingMepInput.ServicePointInput;
import materia.arch.BuildingOpeningInput.DoorInput;
import materia.arch.BuildingOpeningInput.WindowInput;
import std.schema.BlockHeader;
import std.schema.Quantity as QuantityValue;
import std.schema.meta.Choice;
import std.schema.meta.Default;
import std.schema.meta.Doc;
import std.schema.meta.Labels;
import std.schema.meta.Quantity;
import std.schema.meta.Reference;

@:Labels(1)
struct BeamInput {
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
  public final header:BlockHeader;
  public final member:String;
  public final bayEnd:String;
  @:Quantity("length")
  public final spacing:Null<QuantityValue>;
}

@:Labels(1)
struct BackingStudInput {
  public final header:BlockHeader;
  @:Quantity("length")
  public final along:QuantityValue;
  @:Choice("start,end")
  public final facing:String = "end";
}

@:Labels(1)
struct PanelBreakInput {
  public final header:BlockHeader;
  @:Quantity("length")
  public final along:QuantityValue;
}

@:Labels(1)
struct SteelMachiningInput {
  public final header:BlockHeader;
  public final studServiceRun:Array<StudServiceInput>;
  public final trackServiceRun:Array<TrackServiceInput>;
  public final endChamfer:Array<EndChamferInput>;
}

@:Labels(1)
struct StudServiceInput {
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
  public final header:BlockHeader;
  public final member:String;
  @:Choice("start,end,both")
  public final end:String = "both";
}
