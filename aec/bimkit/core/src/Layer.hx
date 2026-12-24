package bimkit.core;

struct Layer {
  public final id:String;
  public final material:String;
  public final thickness:Float;
  public final face:String = "";
  public final definition:Null<materialkit.MaterialDef> = null;
  public final origin:materialkit.MaterialRef.MaterialOrigin = Project;
  /** Fitted to the wall panel before delivery. Other layers go on at the site. */
  public final workshop:Bool = false;
  /** How far a workshop layer stops short of a panel joint. A strip closes the gap on site. */
  public final jointSetback:Float = 0;
}
