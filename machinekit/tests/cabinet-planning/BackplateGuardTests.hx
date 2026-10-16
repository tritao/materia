class BackplateGuardTests {
  static function check(ok:Bool,message:String):Void {if (!ok) throw message;}
  static function refuses(action:Void->Void):Void {var failed=false;try action() catch (_:Dynamic) failed=true;check(failed,"Invalid assembly stage must refuse");}
  public static function main():Void {
    var assets=CabinetToolExchange.prepare(CabinetBackplateCell.scene(),CabinetToolSet.backplateTools());
    var assembly=new CabinetBackplateAssembly(assets);
    try {
      var clock=assembly.owner.cell.timeSeconds,before=assembly.owner.cell.pose("work/power");
      refuses(() -> assembly.owner.requireSeatedModule("work/power"));
      refuses(() -> assembly.place("terminals"));
      refuses(() -> assembly.owner.captureModule("work/power",CabinetToolExchange.metric(assembly.layout.graspFrame("power",materia.assembly.AssemblyFrames.identity()))));
      check(assembly.owner.cell.timeSeconds==clock && assembly.owner.cell.parent("work/power")==null &&
        assembly.owner.cell.pose("work/power").translation.sub(before.translation).norm()<1e-12,
        "Failed placement/capture guards must preserve the kit, ownership and clock");
      var failed:Null<String> = null;
      try {
        var unexpected=new CabinetControllerSequence(assets.scene,null,assets.physical);
        unexpected.dispose();
      } catch (error:Dynamic) failed=Std.string(error);
      check(failed!=null && failed.indexOf("not seated")>=0 && assembly.owner.cell.timeSeconds==clock,
        "An unseated module set must refuse before allocating its native contact owner");
      assembly.dispose();
      Sys.println("Backplate guards: unseated fastening, incompatible tool and unclosed capture refused without movement.");
    } catch (error:Dynamic) {assembly.dispose();throw error;}
  }
}
