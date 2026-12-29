package materia.machine.testing;

import materia.cad.modeling.Vector;
import materia.cad.parametric.Feature;
import materia.cad.threads.ThreadSpec;
import materia.cad.threads.ThreadedFace.ThreadStart;
import materia.machine.assembly.AssemblyPreview;
import materia.machine.component.PartRecordings;
import materia.machine.standard.PropertyClass;
import materia.machine.standard.SocketHeadCapScrew;
import materia.project.SceneArtifact;
import materia.project.ThreadSpecData.ThreadHand;
import std.bytes.Bytes;

/** Sectioned tap drills expose two independent thread depths beside a plain hole and a screw. */
class ThreadPreviewFixture {
  public static function preview():Bytes {
    final plate = PartRecordings.evaluate(b -> {
      final tools:Array<Feature> = [];
      for (index in 0...3) {
        var hole:Feature = b.label(b.cylinderZ(2.5, -0.1, 30.1, (index - 1) * 15), "hole" + index);
        if (index < 2) {
          final spec = ThreadSpec("M6", 6, 1, {hand: index == 1 ? LeftHand : RightHand, internal: true});
          hole = b.thread(hole, "cyl.side", spec, AxisMaximum, (index == 0 ? 20.0 : 12.0) + 0.1);
        }
        tools.push(hole);
      }
      final body = b.label(b.boxBetween(-27.5, 27.5, -10, 10, 0, 30), "plate");
      final drilled = b.cutAll(body, tools);
      b.subtract(drilled, b.boxBetween(-30, 30, -20, 0, -1, 31));
    });
    final screw = SocketHeadCapScrew.metric("M6", 40, Steel88);
    final shank = screw.geometry();
    final placed = shank.translated(Vector(43, 0, 40));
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

  public static function check():Void {
    final scene = SceneArtifact.decode(ThreadPreviewFixture.preview());
    final plateThreads = scene.parts[0].threads;
    final screwThreads = scene.parts[1].threads;
    if (plateThreads == null || plateThreads.length != 2
      || screwThreads == null || screwThreads.length != 1) {
      throw "Thread preview lost a named thread";
    }
    println("Thread preview passed");
  }
}
