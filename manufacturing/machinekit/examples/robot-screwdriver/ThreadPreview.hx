import cadkit.modeling.Vector;
import cadkit.parametric.Feature;
import cadkit.threads.ThreadSpec;
import cadkit.threads.ThreadedFace.ThreadStart;
import machinekit.assembly.AssemblyPreview;
import machinekit.component.PartRecordings;
import machinekit.standard.PropertyClass;
import machinekit.standard.SocketHeadCapScrew;
import materia.project.SceneArtifact;
import materia.project.ThreadSpecData.ThreadHand;
import std.bytes.Bytes;

/** Sectioned tap drills expose two independent thread depths beside a plain hole and a screw. */
class ThreadPreview {
  public static function preview():Bytes {
    var plate = PartRecordings.evaluate(b -> {
      var tools:Array<Feature> = [];
      for (index in 0...3) {
        var hole:Feature = b.label(b.cylinderZ(2.5, -0.1, 30.1, (index - 1) * 15), "hole" + index);
        if (index < 2) {
          var spec = new ThreadSpec("M6", 6, 1, 1, index == 1 ? LeftHand : RightHand, true);
          hole = b.thread(hole, "cyl.side", spec, AxisMaximum, (index == 0 ? 20.0 : 12.0) + 0.1);
        }
        tools.push(hole);
      }
      var body = b.label(b.boxBetween(-27.5, 27.5, -10, 10, 0, 30), "plate");
      var drilled = b.cutAll(body, tools);
      // Remove the front half: the thread keeps its named cylindrical face and manufacturing interval.
      b.subtract(drilled, b.boxBetween(-30, 30, -20, 0, -1, 31));
    });
    var screw = SocketHeadCapScrew.metric("M6", 40, Steel88);
    var shank = screw.geometry();
    var placed = shank.translated(new Vector(43, 0, 40));
    shank.close();
    return SceneArtifact.encode({
      lengthUnit: "mm",
      metresPerUnit: 0.001,
      parts: [
        AssemblyPreview.part("plate", "M6 taps: RH 20 mm / LH 12 mm / plain", plate, "aluminium"),
        AssemblyPreview.part("screw", screw.designation, placed, screw.materialId)
      ]
    });
  }

  public static function main():Void {

    var scene = SceneArtifact.decode(ThreadPreview.preview());
    var plateThreads = scene.parts[0].threads, screwThreads = scene.parts[1].threads;
    if (plateThreads == null || plateThreads.length != 2
      || screwThreads == null || screwThreads.length != 1) {
      throw "Thread preview lost a named thread";
    }
    trace("Thread preview passed");
  }
}
