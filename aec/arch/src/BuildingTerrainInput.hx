package materia.arch;

import std.schema.BlockHeader;
import std.schema.Quantity as QuantityValue;
import std.schema.meta.Choice;
import std.schema.meta.Default;
import std.schema.meta.Labels;
import std.schema.meta.Quantity;

@:Labels(1)
struct SurveyPointInput {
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
  public final header:BlockHeader;
  @:Choice("ignore,points,boundary,breaklines,contours")
  public final role:String;
}

@:Labels(1)
struct DxfImportInput {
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
