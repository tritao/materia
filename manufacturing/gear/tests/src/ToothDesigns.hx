import materia.gear.StrainWaveInput;

/** The four test designs of TOOTH_DESIGN_PLAN.md as inputs. Values come from the plan; D4's kappa
    is an assumed placeholder until TD5 measures where the derived circular spline interferes. */
class ToothDesigns {
  public static final DEG = Math.PI / 180;

  /** D1, the hobber reference: involute 20 deg, m 0.3, 200/202, cosine cam, kappa 1. */
  public static function d1():StrainWaveInput return StrainWaveInput({
    name: "D1",
    form: "involute",
    module: 0.3,
    flexTeeth: 200,
    circularTeeth: 202,
    kappa: 1.0,
    cam: "cosine",
    pressureAngle: 20 * DEG
  });

  /** D2, Liu 2025 defaults: double-circular-arc, m 0.5, 100/102, w0 0.5 (so kappa 1). */
  public static function d2():StrainWaveInput return StrainWaveInput({
    name: "D2",
    form: "double-circular-arc",
    module: 0.5,
    flexTeeth: 100,
    circularTeeth: 102,
    kappa: 0.5 / 0.5,
    cam: "cosine"
  });

  /** D2 scaled to our gear: the same arc shape (every length times 0.3 / 0.5), m 0.3, 200/202. */
  public static function d2Scaled(kappa:Float = 1.0):StrainWaveInput return StrainWaveInput({
    name: "D2s",
    form: "double-circular-arc",
    module: 0.3,
    flexTeeth: 200,
    circularTeeth: 202,
    kappa: kappa,
    cam: "cosine"
  });

  /** D3, involute 30 deg, m 0.3, 200/202; kappa swept 0.8 to 1.2. */
  public static function d3(kappa:Float = 1.0):StrainWaveInput return StrainWaveInput({
    name: "D3",
    form: "involute",
    module: 0.3,
    flexTeeth: 200,
    circularTeeth: 202,
    kappa: kappa,
    cam: "cosine",
    pressureAngle: 30 * DEG
  });

  public static function d3Sweep():Array<StrainWaveInput> return [for (k in [0.8, 0.9, 1.0, 1.1, 1.2]) d3(k)];

  /** D4, deliberately bad: the D1 gear with kappa far above the 0.8..1.2 literature range (assumed 2.0). */
  public static function d4():StrainWaveInput return StrainWaveInput({
    name: "D4",
    form: "involute",
    module: 0.3,
    flexTeeth: 200,
    circularTeeth: 202,
    kappa: 2.0,
    cam: "cosine",
    pressureAngle: 20 * DEG
  });
}
