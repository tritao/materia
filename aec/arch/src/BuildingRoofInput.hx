package materia.arch;

import materia.arch.BuildingInputEnums.TrussPattern;
import std.schema.BlockHeader;
import std.schema.Quantity as QuantityValue;
import std.schema.meta.Choice;
import std.schema.meta.Default;
import std.schema.meta.Doc;
import std.schema.meta.Labels;
import std.schema.meta.Quantity;
import std.schema.meta.Reference;

@:Labels(1)
struct StairInput {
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
  public final header:BlockHeader;
  @:Reference("space")
  public final owner:String;
  @:Choice("east,west,north,south")
  public final face:String;
  public final pitch:Int;
}

@:Labels(1)
struct GableInput {
  public final header:BlockHeader;
  @:Reference("space")
  public final owner:String;
  @:Choice("east,west,north,south")
  public final face:String;
}

@:Labels(1)
struct PenetrationInput {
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
