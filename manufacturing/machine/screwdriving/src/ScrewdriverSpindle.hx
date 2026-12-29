package materia.machine.screwdriving;

import materia.assembly.AssemblyDefinition.AssemblyVector;
import materia.assembly.AssemblyFrames;
import materia.machine.assembly.MachineAssembly;
import materia.machine.motion.LinearScale;

/** Assumed 20 Nm, 600 rpm tool on a 20 mm compliant feed. Rates are design inputs, not catalog claims. */
class ScrewdriverSpindle extends MachineAssembly {
  public final capability:ScrewdriverFacet;

  public function new(public final bit:ScrewdriverBit,
      maxTorque:Float = 20,
      maxSpeed:Float = 62.83185307179586,
      strokeMm:Float = 20,
      springRate:Float = 2) {
    super();
    final carrier = ScrewdriverCarrier(bit, maxTorque, maxSpeed, strokeMm, springRate);
    final facet = ScrewdriverFacet.of(carrier);
    if (facet == null) throw "ScrewdriverCarrier is missing its ScrewdriverFacet";
    capability = facet;
    final body =
      ScrewdriverHousing('Screwdriver motor gearbox ${materia.machine.component.Dimension.format(maxTorque)}Nm-${materia.machine.component.Dimension.format(maxSpeed)}radps-${materia.machine.component.Dimension.format(strokeMm)}mm-${materia.machine.component.Dimension.format(springRate)}Npermm',
      120,
      25,
      {
        powered: true,
        maxTorque: maxTorque,
        maxSpeed: maxSpeed,
        strokeMm: strokeMm,
        springRate: springRate,
        purchaseNumber: 'SDRV-${materia.machine.component.Dimension.format(maxTorque)}NM-${materia.machine.component.Dimension.format(maxSpeed)}RPS-S${materia.machine.component.Dimension.format(strokeMm)}-K${materia.machine.component.Dimension.format(springRate)}'
      });
    addComponent("body", body);
    // At full feed extension keep 1 mm beyond the arm planner's 5 mm tool clearance.
    final slide = ScrewdriverHousing("Screwdriver feed slide", strokeMm + 6, 12);
    slide.includedInPurchase(body.bom.partNumber);
    carrier.includedInPurchase(body.bom.partNumber);
    addComponent("slide", slide);
    addComponent("carrier", carrier);
    addComponent("bit", bit);
    addMateOnAxis("feed",
      "prismatic",
      "body",
      "end",
      "slide",
      "mount",
      {
        axis: AssemblyVector(0, 1, 0),
        value: 0,
        limits: {lower: -strokeMm, upper: 0, velocity: 100, effort: springRate * strokeMm, overtravel: 1.1}
      });
    // The extended stop is steel. A critically damped stop overshoots by about v * tau / e; a light slide released
    // from full stroke reaches it near 2 m/s, so a 1 ms response holds it inside the 1.1 mm overtravel.
    setJointStop("feed", {timeConstantSec: 0.001, dampingRatio: 1});
    addMateOnAxis("spindle",
      "continuous",
      "slide",
      "end",
      "carrier",
      "mount",
      {
        axis: AssemblyVector(0, 1, 0),
        value: 0,
        limits: {lower: null, upper: null, velocity: maxSpeed, effort: maxTorque}
      });
    addMate("bit-mount", "fixed", "carrier", "bit", "bit", "mount");
    addComponent("scale", LinearScale(strokeMm, 100, true), AssemblyFrames.translation(28, 0, 100));
    addMemberConnector("body", "scaleMount", AssemblyFrames.axial(28, 0, 100));
    addMate("scale-mount", "fixed", "body", "scaleMount", "scale", "mount");
    addEncoder("stroke", "feed", "scale");
    connectPorts("slide-control", "body", "bitControl", "slide", "control");
    connectPorts("carrier-control", "slide", "bitControl", "carrier", "control");
    connectPorts("slide-vacuum", "body", "bitVacuum", "slide", "vacuum");
    connectPorts("bit-vacuum", "slide", "bitVacuum", "bit", "vacuum");
    exposeConnector("mount", "body", "mount");
    exposeConnector("tcp", "carrier", "tcp");
    exposePort("power", "body", "power");
    exposePort("control", "body", "control");
    exposePort("vacuum", "body", "vacuum");
  }
}
