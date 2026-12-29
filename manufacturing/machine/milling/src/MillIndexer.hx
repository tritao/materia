package materia.machine.milling;

import materia.assembly.AssemblyDefinition.AssemblyVector;
import materia.assembly.AssemblyFrames as F;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.machine.assembly.MachineAssembly;
import materia.machine.component.ComponentValues;

/** A bought 4th axis on the mill table: rotary body, faceplate on the A joint, an optional pneumatic chuck on the
 * faceplate and the tailstock `tailstockSpan` from the faceplate's front face to its centre point. Joint A turns about
 * +X (radians); both units bolt to the table, so the tailstock is placed relative to the body.
 *
 * The chuck's four jaws slide radially on joints coupled to `chuck-jaw0` (mm open from `grip`, the clamped jaw-face
 * radius), with clamped and released switches. Its clamp, release, seat-sense and blow-off air come through the
 * rotary's union.
 */
class MillIndexer extends MachineAssembly {
  public final spec:MillIndexerSpec;

  public function new(?values:ComponentValues, public final tailstockSpan:Float = 300, public final chuck:Bool = true,
      public final grip:Float = 45) {
    super();
    spec = MillIndexerSpec(values);
    final reach = chuck ? spec.number("chuckLength") : 0.0;
    if (!Math.isFinite(tailstockSpan) || tailstockSpan <= reach + MillIndexerPart.QUILL_REACH)
      throw "Tailstock must stand clear of the faceplate and chuck";
    final h = spec.number("centreHeight");
    addComponent("body", part("body"));
    // The servo in the body (`MillIndexerPart.servo`) turns A through the worm: its reduction, inside the housing below
    // the through bore. Its envelope stands for the worm set, not its shape.
    final worm = materia.machine.motion.Gearbox(spec.number("wormRatio"), spec.number("wormEfficiency"), 50, 40, 19,
      true);
    final wormSeat = materia.assembly.AssemblyFrames.axial(-spec.number("bodyLength") / 2, 0,
      h - 0.6 * spec.number("housingRadius"));
    addComponent("worm", worm, wormSeat);
    addMemberConnector("body", "wormSeat", wormSeat);
    addMate("worm-in-body", Fixed, "body", "wormSeat", "worm", "input");
    addComponent("faceplate", part("faceplate"), F.translation(0, 0, h));
    addMateOnAxis("A", Continuous, "body", "rotation", "faceplate", "axis", {
      axis: AssemblyVector(0, 1, 0),
      value: 0,
      limits: {
        lower: null,
        upper: null,
        velocity: spec.number("maxSpeed"),
        effort: spec.number("clampTorque"),
        assumptions: [
          {quantity: "speed limit", label: spec.reason("maxSpeed")},
          {quantity: "effort limit", label: "Brake clamping torque; drive torque unpublished"}
        ]
      }
    });
    if (chuck) {
      addComponent("chuck", part("chuck"), F.translation(0, 0, h));
      addMate("chuck-on-faceplate", Fixed, "faceplate", "work", "chuck", "seat");
      final stroke = spec.number("chuckJawStroke");
      for (i in 0...4) {
        final guide = jawFrame(spec, i, grip);
        addComponent('jaw$i', MillIndexerPart(spec.values().setToken("role", "jaw").setNumber("grip", grip)),
          F.compose(F.translation(0, 0, h), guide));
        addMemberConnector("chuck", 'jawGuide$i', guide);
        addMateOnAxis('chuck-jaw$i', Prismatic, "chuck", 'jawGuide$i', 'jaw$i', "guide", {
          axis: AssemblyVector(0, 0, 1),
          value: 0,
          limits: {lower: 0, upper: stroke, velocity: null, effort: null}
        });
        if (i > 0) addCoupling('self-centring-$i', "chuck-jaw0", 'chuck-jaw$i', 1);
      }
      addSwitch("chuck-clamped", "chuck-jaw0", {lower: 0, upper: 0.05, velocity: null, effort: null}, 0.01);
      addSwitch("chuck-released", "chuck-jaw0", {lower: stroke - 0.05, upper: stroke, velocity: null, effort: null},
        0.01);
      for (channel in MillIndexerPart.unionChannels())
        connectPorts('chuck-$channel', "body", "union-" + channel, "chuck", channel);
    }
    addComponent("tailstock", part("tailstock"), F.translation(tailstockSpan, 0, 0));
    addMemberConnector("body", "tailstockSeat", materia.assembly.AssemblyFrames.axial(tailstockSpan, 0, 0));
    addMate("tailstock-on-table", Fixed, "body", "tailstockSeat", "tailstock", "mount");
    exposeConnector("mount", "body", "mount");
    exposeConnector("work", chuck ? "chuck" : "faceplate", "work");
    for (port in ["brakeAir", "brakeRelease", "brakeReleased", "motorPower", "encoder"]) exposePort(port, "body", port);
    for (channel in MillIndexerPart.unionChannels()) exposePort("union-" + channel, "body", "union-" + channel);
  }

  /** Jaw `i`'s guide in the chuck frame: on its grip face at the chuck's front, Z opening radially, jaw 0 at +Z. */
  public static function jawFrame(spec:MillIndexerSpec, i:Int, grip:Float):AssemblyFrame {
    final a = i * Math.PI / 2;
    final c = Math.cos(a);
    final s = Math.sin(a);
    return F.fromRotationMatrix(spec.number("chuckLength") - MillIndexerPart.JAW_LENGTH, -s * grip, c * grip, [
      1,
      0,
      0,
      0,
      c,
      -s,
      0,
      s,
      c
    ]);
  }

  function part(role:String):MillIndexerPart return MillIndexerPart(spec.values().setToken("role", role));

  /** The work frame (`work` connector) when A is at `angle`, relative to the body's mounting face. */
  public function workFrame(angle:Float = 0):AssemblyFrame {
    final h = spec.number("centreHeight");
    final x = chuck ? spec.number("chuckLength") : 0.0;
    final c = Math.cos(angle);
    final s = Math.sin(angle);
    return F.fromRotationMatrix(x, 0, h, [1, 0, 0, 0, c, -s, 0, s, c]);
  }
}
