import materia.cad.modeling.AssemblyModel;
import materia.cad.parametric.InstanceElement;
import materia.machine.assembly.MotorPlate;
import materia.machine.component.Bom;
import materia.machine.component.MachineComponent;
import materia.machine.document.MachineKitDocumentAssembly;
import materia.machine.motion.NemaStepper;
import materia.machine.motion.SteppedShaft;
import materia.machine.standard.DeepGrooveBearing;
import materia.machine.standard.ParallelKey;
import materia.machine.standard.RetainingRing;
import materia.machine.standard.SocketHeadCapScrew;

/** NEMA 17 motor on a plate, four M3 screws, and an output shaft carried by two 608 bearings.
 * The shaft steps down past the outboard bearing to carry a retaining ring and an output key,
 * exercising `SteppedShaft`'s keyway and groove machining.
 */
class MotorShaftBearings {
  public static inline final PLATE_THICKNESS:Float = 6;
  public static inline final SHAFT_LENGTH:Float = 60;
  public static inline final COLLAR_LENGTH:Float = 51.5;

  public final motor = NemaStepper.frame(17);
  public final plate:MotorPlate;
  public final screw:SocketHeadCapScrew;
  public final bearing = DeepGrooveBearing.metric("608");
  public final key = ParallelKey.forShaft(6, 6);
  public final ring = RetainingRing.forShaft(8);
  public final shaft:SteppedShaft;

  public function new() {
    plate = MotorPlate(motor, PLATE_THICKNESS);
    screw = plate.mountScrew();
    shaft = SteppedShaft([
      {diameter: bearing.bore, length: COLLAR_LENGTH},
      {diameter: 6, length: SHAFT_LENGTH - COLLAR_LENGTH}
    ],
      [{name: "bearingA", z: 10}, {name: "bearingB", z: SHAFT_LENGTH - 10 - bearing.width}],
      [{name: "outputKey", z0: 52, key: key}],
      [{name: "bearingBRing", z0: 50, width: ring.thickness, diameter: ring.spec.grooveDiameter}]);
  }

  public function assembly(?instances:Map<String, InstanceElement>):AssemblyModel {
    final model = AssemblyModel();
    if (instances == null) instances = [];
    add(model, "motor", motor, instances);
    add(model, "plate", plate, instances);
    model.mate("plate-mount", "fixed", "motor", "mountFace", "plate", "motor");
    for (i in 1...5) {
      final id = 'screw$i';
      add(model, id, screw, instances);
      model.mate('$id-seat', "fixed", "plate", 'bolt$i', id, "head");
    }
    add(model, "shaft", shaft, instances);
    model.mate("coupling", "continuous", "motor", "shaftTip", "shaft", "input");
    for (seat in ["bearingA", "bearingB"]) {
      add(model, seat, bearing, instances);
      model.mate('$seat-seat', "fixed", "shaft", seat, seat, "front");
    }
    add(model, "key", key, instances);
    model.mate("key-seat", "fixed", "shaft", "outputKey", "key", "seat");
    add(model, "ring", ring, instances);
    model.mate("ring-seat", "fixed", "shaft", "bearingBRing", "ring", "seat");
    return model;
  }

  static function add(model:AssemblyModel,
      id:String,
      component:MachineComponent,
      instances:Map<String, InstanceElement>):Void {
    final instance = instances.get(id);
    if (instance == null) component.addTo(model, id);
    else MachineKitDocumentAssembly.add(model, id, instance);
  }

  public function bom():Bom {
    final result = Bom();
    result.addComponent(motor);
    result.addComponent(plate);
    result.addComponent(screw, 4);
    result.addComponent(shaft);
    result.addComponent(bearing, 2);
    result.addComponent(key);
    result.addComponent(ring);
    return result;
  }

  /** Instance id to component, for geometry generation by a preview or exporter. */
  public function components():Array<{id:String, component:MachineComponent}> {
    final result:Array<{id:String, component:MachineComponent}> = [
      {id: "motor", component: motor},
      {id: "plate", component: plate},
      {id: "shaft", component: shaft},
      {id: "bearingA", component: bearing},
      {id: "bearingB", component: bearing},
      {id: "key", component: key},
      {id: "ring", component: ring}
    ];
    for (i in 1...5) result.push({id: 'screw$i', component: screw});
    return result;
  }
}
