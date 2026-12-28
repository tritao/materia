package archkit;

import bimkit.core.Boundary;
import bimkit.core.Space;

/** Temporary layout before upper floor clearance and wall joins are known. */
internal struct Layout {
  public final id:String;
  public final label:String;
  public final elevation:Int;
  public final height:Int;
  public final slab:Int;
  public final slabAssembly:Null<bimkit.core.Assembly>;
  public final floorProfile:String;
  public final joistSpacing:Int;
  public final latticePattern:String;
  public final latticeDepth:Int;
  public final braceSpacing:Int;
  public final floorFoundation:Int;
  public final rooms:Array<archkit.BuildingRoomInput.RoomInput>;
  public final partitions:Array<archkit.BuildingRoomInput.PartitionInput>;
  public final spaces:Array<Space>;
  public final boundaries:Array<Boundary>;
}
