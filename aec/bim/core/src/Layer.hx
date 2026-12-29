package materia.bim.core;

struct Layer {
  public final id:String;
  public final material:String;
  public final thickness:Float;
  public final face:String = "";
  public final definition:Null<materia.material.MaterialDef> = null;
  public final origin:materia.material.MaterialRef.MaterialOrigin = Project;
  /** Fitted to the wall panel before delivery. Other layers go on at the site. */
  public final workshop:Bool = false;
  /** How far a workshop layer stops short of a panel joint. A strip closes the gap on site. */
  public final jointSetback:Float = 0;
  /** A workshop layer starts at this height above the wall's underside, so anchors stay reachable. */
  public final workshopBase:Float = 0;
  /** A workshop layer ends at this height, so roof fixings and connectors stay reachable. Zero is the wall head. */
  public final workshopTop:Float = 0;

  /** Whether the part of a workshop layer around this point waits for the site. */
  public function waits(joints:Array<Float>, along:Float, up:Float):Bool
    return workshop && (up < workshopBase || (workshopTop > 0 && up > workshopTop)
      || joints.exists(x -> Math.abs(along - x) < jointSetback));
}
