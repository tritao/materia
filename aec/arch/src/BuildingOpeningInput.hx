package materia.arch;

import materia.arch.BuildingInputEnums.OptionalFace;
import std.schema.BlockHeader;
import std.schema.Quantity as QuantityValue;
import std.schema.meta.Choice;
import std.schema.meta.Default;
import std.schema.meta.Labels;
import std.schema.meta.Quantity;
import std.schema.meta.Reference;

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
  public final header:BlockHeader;
  @:Quantity("length")
  public final width:QuantityValue;
  @:Quantity("length")
  public final height:QuantityValue;
  @:Quantity("length")
  public final sill:QuantityValue;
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
