import CadKit;
import cadkit.modeling.Location;
import cadkit.modeling.Part;
import cadkit.modeling.Plane;
import cadkit.modeling.Vector;
import machinekit.assembly.AssemblyPreview;
import machinekit.assembly.InstancePath;
import machinekit.component.MachineComponent;
import machinekit.document.MachineKitRecipes;
import materia.assembly.AssemblyFrames;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.project.SceneArtifact;
import std.test.Shards;

/** Checks and solid-model helpers shared by the MachineKit part tests. */
class MachineKitTestSupport {
  public static function check(value:Bool, message:String):Void {
    if (!value) throw message;
  }

  public static function near(actual:Float, expected:Float, message:String,
      tolerance:Float = 1e-6):Void check(Math.abs(actual - expected) <= tolerance * Math.max(1, Math.abs(expected)),
    '$message: $actual != $expected');

  public static function throws(action:() -> Void, fragment:String):Void {
    try {
      action();
    } catch (error:Exception) {
      var message = '$error';
      check(message.indexOf(fragment) >= 0, 'unexpected error "$message"');
      return;
    }
    throw 'expected an error containing "$fragment"';
  }

  public static function solid(part:Part, message:String):Void {
    check(part.valid(), '$message is invalid');
    check(part.solidCount() == 1, '$message has ${part.solidCount()} solids');
  }

  public static function bounds(part:Part):{minX:Float, minZ:Float, maxX:Float, maxZ:Float} {
    var box = part.shape.bounds();
    return {
      minX: box.get_min().get_x(),
      minZ: box.get_min().get_z(),
      maxX: box.get_max().get_x(),
      maxZ: box.get_max().get_z()
    };
  }

  public static function annulus(outside:Float,
      inside:Float, length:Float):Float return Math.PI * (outside * outside - inside * inside) / 4 * length;

  /** `part` (closed) moved to the assembly pose `frame`. */
  public static function placedAt(part:Part, frame:AssemblyFrame):Part {
    var x = AssemblyFrames.transformVector(frame, 1, 0, 0), z = AssemblyFrames.transformVector(frame, 0, 0, 1);
    defer part.close();
    var result = part.placed(new Location(new Plane(new Vector(frame.x, frame.y, frame.z),
      new Vector(x.x, x.y, x.z),
      new Vector(z.x, z.y, z.z))));
    return result;
  }

  /** Checks the fused volume of `a` and `b` is their summed volume less `overlap`; closes both. */
  public static function checkOverlap(a:Part, b:Part, overlap:Float, message:String):Void {
    var expected = a.volume() + b.volume() - overlap;
    var fused = a.combine(b);
    a.close();
    b.close();
    near(fused.volume(), expected, message, 1e-6);
    fused.close();
  }

  public static function connectorNames(component:MachineComponent):String return [for (connector in component.connectors())
    connector.name].join(",");
}
