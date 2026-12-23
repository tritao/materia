package bimkit.core;

struct Layer {
  public final id:String;
  public final material:String;
  public final thickness:Float;
  public final face:String = "";
  public final definition:Null<materialkit.MaterialDef> = null;
  public final origin:materialkit.MaterialRef.MaterialOrigin = Project;
}
