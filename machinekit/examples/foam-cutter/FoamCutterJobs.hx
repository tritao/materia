import cadkit.modeling.Part;
import cadkit.modeling.Vector;
import camkit.foam.FoamCutSettings;
import camkit.foam.FoamJob;
import camkit.foam.FoamKerfField;
import camkit.hotwire.HotWireTestParts;
import cnckit.CncController;
import cnckit.hotwire.HotWirePostSettings;
import cnckit.hotwire.HotWireSettings;
import cnckit.hotwire.HotWireWriter;
import machinekit.assembly.AssemblyPreview;
import machinekit.motionbridge.MachineKitRobotCompiler;
import materia.assembly.AssemblyFrames;
import materia.project.SceneArtifact;
import motionkit.robot.HomingDatum;
import processkit.foam.WireFoamThermalModel;
import robotkit.device.DeviceBinding;
import spatialkit.Vec3;
import std.bytes.Bytes;
import toolpathkit.foam.HotWireMaterial;
import toolpathkit.motion.WireBinding;
import toolpathkit.setup.Setup;
import toolpathkit.setup.SetupStock;
import toolpathkit.setup.WireFrame;

/** CAD-owned hot-wire examples. The same installed geometry and electrical
    mapping drive CAM, posting and playback. Material/thermal coefficients are
    explicitly assumed; the scenes do not claim manufactured-part accuracy. */
class FoamCutterJobs {
  public static function star():Bytes return build("star", HotWireTestParts.starPrism(), 0.3);
  public static function wing():Bytes return build("wing", HotWireTestParts.wingPanel(), 0.6);
  static function p(x:Float, y:Float, z:Float):Vec3 return new Vec3(x, y, z);

  /** Referenced logical tower coordinates, including the wired home end and
      its switch/step uncertainty, through the same device model as playback. */
  public static function home(cutter:FoamCutter):Array<Float> {
    var blueprint = MachineKitRobotCompiler.compileAxes(cutter, cutter.specs);
    var model = DeviceBinding.planningModel(blueprint.model, FoamCutter.STEP_TICK_HZ);
    return [for (id in ["x", "y", "u", "v"]) {
      var axes = [for (axis in blueprint.axes) if (axis.id == id) axis];
      if (axes.length != 1) throw "Foam example lost its physical home axis " + id;
      HomingDatum.forAxis(model, id, axes[0].lowerLimit, axes[0].upperLimit);
    }];
  }

  static function build(name:String, target:Part, length:Float):Bytes {
    try {
      var cutter = new FoamCutter(), material = HotWireMaterial.eps();
      var heat = new WireFoamThermalModel(0.2, 160, true);
      var box = target.shape.bounds(), low = box.get_min(), high = box.get_max();
      // Sacrificial foam below the target leaves the installed outer guides
      // room for extrapolated taper and keeps the cut above the locating stop.
      var base = 0.15, margin = 0.01;
      var minX = low.get_x() / 1000 - margin, maxX = high.get_x() / 1000 + margin;
      var bottom = -base, top = high.get_z() / 1000 + margin;
      // These scenes contain loaded stock during referencing. Keep it ahead
      // of the actual startup wire and both horizontal home approaches; the
      // rear locating-stop setup would require loading after referencing.
      function start(id:String):Float {
        var axes = [for (axis in cutter.specs) if (axis.id == id) axis];
        if (axes.length != 1) throw "Foam example needs one installed axis " + id;
        return axes[0].initial;
      }
      var leftStart = cutter.notchAt(-1, cutter.wireSlots[0], start("x"), start("y"));
      var rightStart = cutter.notchAt(1, cutter.wireSlots[0], start("u"), start("v"));
      var origin = p(Math.max(leftStart.x, rightStart.x) / 1000 + 0.1 - minX, -length / 2,
        FoamCutter.TABLE_TOP / 1000 + base);
      var frame = new WireFrame(p(0, 0, 0), p(1, 0, 0), p(0, 0, -1), 0, length);
      var stock = new SetupStock(minX, maxX, 0, length, top, bottom, top + 0.02);
      var setup = new Setup("1", origin, stock, frame);
      var plant = FoamCutterHeating.plant(cutter), heater = FoamCutterHeating.binding(cutter), wire = plant.wires[0];
      var resistance = heater.resistance;
      if (resistance == null) throw "Foam job needs its installed heater resistance";
      var contact = length + material.maxKerf;
      var conductance = wire.loss * (1 - contact / (cutter.wires[0].length / 1000))
        + heat.conductancePerLength * contact;
      var volts = Math.sqrt(wire.ohms(FoamCutter.WORKING_CELSIUS) * conductance
        * (FoamCutter.WORKING_CELSIUS - plant.ambient));
      if (!Math.isFinite(volts) || volts > heater.maxVolts)
        throw "Foam job heat forecast exceeds the installed supply";
      var watts = volts * volts / resistance, preheat = FoamCutterHeating.preheatSeconds(cutter, watts);
      var field = new FoamKerfField(material, heat.cuttingPowerPerLength(FoamCutter.WORKING_CELSIUS),
        cutter.wires[0].spec.diameter / 1000);
      var settings = FoamCutSettings.forMaterial(0.005, watts, preheat, field, margin, 0.00005);
      // Playback references its axes before submission. Use the actual wired
      // datum (vertical homes are at the top), not zero or the preview pose.
      var initial = home(cutter);
      var geometry = cutter.wireKinematics(cutter.wireSlots[0], FoamCutter.WORKING_CELSIUS,
        origin.y * 1000, (origin.y + length) * 1000);
      var points = geometry.stationPoints(initial);
      var localA = frame.local(p(points[0] - origin.x, points[1] - origin.y, points[2] - origin.z));
      var localB = frame.local(p(points[3] - origin.x, points[4] - origin.y, points[5] - origin.z));
      var authored = new FoamJob(setup, {a: localA, b: localB}, settings).fromSolid(target, name).finish();
      var left = cutter.notchAt(-1, cutter.wireSlots[0], 0, 0), right = cutter.notchAt(1, cutter.wireSlots[0], 0, 0);
      var towerFrame = new WireFrame(p(0, 0, 0), p(1, 0, 0), p(0, 0, -1), left.y / 1000, right.y / 1000);
      var installed = new WireBinding(cutter.wireSetKinematics(FoamCutter.WORKING_CELSIUS, left.y, right.y));
      var post = new HotWireSettings(Mach3, p(left.x / 1000, left.y / 1000, left.z / 1000),
        p(right.x / 1000, right.y / 1000, right.z / 1000), 1000, heater.maxVolts * heater.maxVolts / resistance, 1,
        null, installed.installedSet(towerFrame), Voltage);
      var controller = new CncController(HotWire, null, null, post);
      var code = HotWireWriter.write(authored, controller, initial,
        new HotWirePostSettings(0.00001, 100000, 0.5, 0.000001, 0.1));
      var scene = AssemblyPreview.scene(cutter, "foam-" + name), definition = scene.assemblyDefinition;
      var machine = scene.machineMotion;
      if (definition == null) throw "Foam job lost its assembly";
      if (machine == null) throw "Foam job lost its controller";
      // Stock and target share the authored setup's CAD frame. The occurrence
      // places both in the machine; the reference target has no physical body.
      var raw = Part.box((maxX - minX) * 1000, length * 1000, (top - bottom) * 1000);
      var foam:Part;
      try {
        foam = raw.translated(new Vector((minX + maxX) * 500, length * 500, bottom * 1000));
        raw.close();
      } catch (error:Exception) {
        raw.close();
        throw error;
      }
      scene.parts.push(AssemblyPreview.part("foam-geometry", "Foam stock", foam, "eps", 0.01));
      definition.definitions.push({id: "foam-geometry", connectors: []});
      definition.occurrences.push({
        id: "foam",
        definition: "foam-geometry",
        initialPose: AssemblyFrames.translation(origin.x * 1000, origin.y * 1000, origin.z * 1000)
      });
      scene.parts.push(AssemblyPreview.part("wire-target",
        name == "star" ? "Star prism target" : "NACA 2412 wing target", target, "eps", 0.01));
      scene.wireCutting = FoamCutterHeating.sceneJob(cutter, code, ["foam"], 0.5, heat, "wire-target", material);
      target.close();
      return SceneArtifact.encode(scene);
    } catch (error:Exception) {
      target.close();
      throw error;
    }
  }
}
