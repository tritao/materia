package materia.arch;

import materia.arch.BuildingInputEnums.ScheduleCategory;
import materia.arch.BuildingInputEnums.ScheduleGroupBy;
import materia.arch.BuildingInputEnums.ViewportServices;
import std.schema.BlockHeader;
import std.schema.Quantity as QuantityValue;
import std.schema.meta.Choice;
import std.schema.meta.Default;
import std.schema.meta.Doc;
import std.schema.meta.Labels;
import std.schema.meta.Quantity;
import std.schema.meta.Reference;

@:Labels(1)
struct ScheduleInput {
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
  public final header:BlockHeader;
  public final date:String;
  public final description:String;
}

@:Labels(1)
struct SheetAssocDimInput {
  public final header:BlockHeader;
  @:Quantity("length")
  public final x1:QuantityValue;
  @:Quantity("length")
  public final y1:QuantityValue;
  @:Quantity("length")
  public final x2:QuantityValue;
  @:Quantity("length")
  public final y2:QuantityValue;
  @:Quantity("length")
  @:Default("8mm")
  public final offset:QuantityValue;
}

@:Labels(1)
struct SheetDetailInput {
  public final header:BlockHeader;
  @:Doc("Parent viewport ID on the same sheet.")
  public final parent:String;
  @:Quantity("length")
  public final cx:QuantityValue;
  @:Quantity("length")
  public final cy:QuantityValue;
  @:Quantity("length")
  public final r:QuantityValue;
  public final mag:Float = 2.5;
  @:Quantity("length")
  @:Default("0mm")
  public final dx:QuantityValue;
  @:Quantity("length")
  @:Default("0mm")
  public final dy:QuantityValue;
}

@:Labels(1)
struct SheetSectionCutInput {
  public final header:BlockHeader;
  @:Doc("Viewport ID on the same sheet where the cutting-plane line is drawn.")
  public final view:String;
  @:Quantity("length")
  public final x1:QuantityValue;
  @:Quantity("length")
  public final y1:QuantityValue;
  @:Quantity("length")
  public final x2:QuantityValue;
  @:Quantity("length")
  public final y2:QuantityValue;
  public final lookX:Float = 0.0;
  public final lookY:Float = 1.0;
}

@:Labels(1)
struct SheetBalloonInput {
  public final header:BlockHeader;
  @:Doc("Viewport ID on the same sheet that the balloon follows.")
  public final view:String;
  @:Doc("Text in the balloon, such as D1, W2 or K1.")
  public final item:String;
  @:Quantity("length")
  public final tx:QuantityValue;
  @:Quantity("length")
  public final ty:QuantityValue;
  @:Quantity("length")
  public final lx:QuantityValue;
  @:Quantity("length")
  public final ly:QuantityValue;
}

@:Labels(1)
struct SheetInput {
  public final revision:Array<RevisionInput>;
  public final drawnBy:String = "";
  public final checkedBy:String = "";
  public final status:String = "";
  public final header:BlockHeader;
  public final paper:String = "A3";
  public final portrait:Bool = false;
  public final number:String;
  /** The project the sheet belongs to, such as `electrical`. Blank is architecture. */
  public final discipline:String = "";
  public final viewport:Array<ViewportInput>;
  @:rename("assoc_dim")
  public final assocDim:Array<SheetAssocDimInput>;
  public final detail:Array<SheetDetailInput>;
  @:rename("section_cut")
  public final sectionCut:Array<SheetSectionCutInput>;
  public final sheetBalloon:Array<SheetBalloonInput>;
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
  public final header:BlockHeader;
  @:Choice("south,north,east,west")
  public final from:String;
}

@:Labels(1)
struct SectionInput {
  public final header:BlockHeader;
  @:Choice("xz,yz")
  public final plane:String;
  @:Quantity("length")
  public final offset:QuantityValue;
}
