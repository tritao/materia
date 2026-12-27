package machinekit.testing;

import machinekit.assembly.AssemblyPreview;
import machinekit.screwdriving.FastenedAssembly;
import machinekit.screwdriving.FlangeBearingMount;
import machinekit.screwdriving.NemaMotorMount;
import machinekit.standard.DeepGrooveBearing;
import materia.project.SceneArtifact;
import std.bytes.Bytes;

/** CAD workpieces only: seated screws and named taps determine the connections. */
class FasteningPreviewFixture {
  static function preview(assembly:FastenedAssembly, id:String):Bytes {
    final fastenings = assembly.fastenings().require();
    if (fastenings.length != 4) throw '$id must have four fastenings';
    return SceneArtifact.encode(AssemblyPreview.scene(assembly, id));
  }

  public static function flange():Bytes return preview(FlangeBearingMount(DeepGrooveBearing.metric("608")),
    "flange-mount");

  public static function motor():Bytes return preview(NemaMotorMount(), "motor-mount");

  public static function check():Void {
    final flange = SceneArtifact.decode(FasteningPreviewFixture.flange());
    final motor = SceneArtifact.decode(FasteningPreviewFixture.motor());
    if (flange.assemblyDefinition == null || motor.assemblyDefinition == null) throw "Workpiece lost its assembly";
    println("Fastening previews passed");
  }
}
