package materia.arch;

import materia.arch.BuildingInputEnums.OptionalFace;
import materia.arch.BuildingInputEnums.ServiceDevice;
import std.schema.BlockHeader;
import std.schema.Quantity as QuantityValue;
import std.schema.meta.Choice;
import std.schema.meta.Default;
import std.schema.meta.Doc;
import std.schema.meta.Labels;
import std.schema.meta.Quantity;
import std.schema.meta.Reference;

@:Labels(1)
struct ServicePointInput {
  @:Default("\"\"")
  public final device:ServiceDevice;
  public final circuit:String = "";
  @:Reference("servicePoint")
  public final joint:Null<String>;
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
