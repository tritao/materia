import materia.cad.modeling.AssemblyModel;
import materia.cad.modeling.AssemblyState;
import materia.cad.modeling.Part;
import materia.machine.assembly.MachineAssembly;
import materia.machine.assembly.PosedParts;
import materia.machine.component.ComponentDetail;
import materia.machine.component.MachineComponent;
import materia.machine.motion.BallNut;
import materia.machine.motion.BallScrewRetainer;
import materia.machine.motion.LeadScrewNut;
import materia.machine.motion.SfuNut;

/** Check the newly added material at stops and mid-travel, without claiming a full swept-volume audit. */
class BallScrewDetailChecks {
  public static function check(assembly:MachineAssembly,
      xy:materia.machine.milling.MillXYStageLayout,
      zLayout:materia.machine.milling.MillZAxisLayout):Void {
    final model = AssemblyModel("mm");
    assembly.addTo(model, "");
    final state = AssemblyState(model.definition("ball-screw-details"));
    final members = assembly.components();
    final cache = PosedParts();
    final additions:Array<{id:String, component:MachineComponent}> = [];
    final owned:Array<Part> = [];
    var retainers = 0;
    var genericNuts = 0;
    var supplierNuts = 0;
    try {
      for (member in members) {
        if ((member.component is BallScrewRetainer)) {
          retainers++;
          additions.push(member);
        }
        else if ((member.component is BallNut)) {
          genericNuts++;
          final nut = cast(member.component, BallNut);
          final baseline = LeadScrewNut(nut.thread,
            6,
            true,
            nut.kind,
            {
              bodyDiameter: 28,
              bodyLength: 35,
              flangeDiameter: 48,
              flangeThickness: 10,
              boltCircleDiameter: 38,
              mountScrew: "M5"
            }).geometry();
          final detailed = nut.geometry();
          final added = detailed.subtract(baseline);
          detailed.close();
          baseline.close();
          owned.push(added);
          additions.push({id: member.id, component: AddedMaterial(added, nut.designation)});
        } else if ((member.component is SfuNut)) {
          // The integrated BK15 Z drive has no separate generic retainer or BallNut.
          // Check the complete supplier nut, including its flange and pilot, against every other member.
          supplierNuts++;
          additions.push(member);
        }
      }
      if (retainers != 2 || genericNuts != 2 || supplierNuts != 1 || additions.length != 5)
        throw 'Expected two XY retainers, two generic XY nut details and one complete supplier Z nut; got $retainers/$genericNuts/$supplierNuts';
      var pairs = 0;
      for (x in [-xy.xHalfTravel, 0.0, xy.xHalfTravel]) {
        for (y in [-xy.yHalfTravel, 0.0, xy.yHalfTravel]) {
          for (z in [
            zLayout.lower,
            zLayout.lower / 2,
            0.0
          ]) {
            state.setJoint("xyStage/x", x);
            state.setJoint("xyStage/y", y);
            state.setJoint("zAxis/z", z);
            state.forwardKinematics();
            for (added in additions) {
              for (other in members) {
                if (other.id != added.id) {
                  final volume = cache.overlap(added.component,
                    state.worldPose(added.id),
                    other.component,
                    state.worldPose(other.id));
                  pairs++;
                  if (volume > 0.01) throw 'New screw detail ${added.id} overlaps ${other.id}: $volume mm3 at $x/$y/$z';
                }
              }
            }
          }
        }
      }
      cache.close();
      for (part in owned) part.close();
      println('Ball screw details: $pairs pairs clear at 27 XYZ stop/midpoint combinations');
    } catch (error:Exception) {
      cache.close();
      for (part in owned) part.close();
      throw error;
    }
  }
}
private class AddedMaterial extends MachineComponent {
  public function new(final part:Part, name:String) {
    super(materia.machine.component.PartNumbers.bounded(name + "-ADDED-EXTERIOR"), "Added nut detail", "steel", true);
  }
  override public function hasGeometry():Bool return true;
  override public function geometry(detail:ComponentDetail = Preview):Part return Part(part.shape.cloneShape());
}
