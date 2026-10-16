package app;

import materia.project.SceneSimulationProfile;
import materia.project.SceneSimulationProfile.SimulationProfile;
import nativekit.sim.SimWorldOptions;

/** Translate portable authored settings at the app/native boundary. Explicit
 * caller options override individual saved solver fields for diagnostic runs.
 */
class SimulationProfileSettings {
  public static function options(profile:SimulationProfile,backend:Int,?overrides:SimWorldOptions):SimWorldOptions {
    var p=SceneSimulationProfile.copy(profile);
    if ((p.backend=="mujoco" ? ApplicationSimulation.MUJOCO : ApplicationSimulation.DETERMINISTIC)!=backend)
      throw 'Scene requires ${p.backend} simulation; selected backend differs';
    var saved:SimWorldOptions={physicsSubsteps:p.physicsSubsteps,
      jacobian:switch p.jacobian {case "auto":NativeKitSimConstants.NKSIM_JACOBIAN_AUTO;
        case "dense":NativeKitSimConstants.NKSIM_JACOBIAN_DENSE;case "sparse":NativeKitSimConstants.NKSIM_JACOBIAN_SPARSE;default:null;},
      integrator:switch p.integrator {case "euler":NativeKitSimConstants.NKSIM_INTEGRATOR_EULER;
        case "implicit-fast":NativeKitSimConstants.NKSIM_INTEGRATOR_IMPLICIT_FAST;
        case "rk4":NativeKitSimConstants.NKSIM_INTEGRATOR_RK4;default:NativeKitSimConstants.NKSIM_INTEGRATOR_DEFAULT;},
      frictionCone:switch p.frictionCone {case "pyramidal":NativeKitSimConstants.NKSIM_FRICTION_CONE_PYRAMIDAL;
        case "elliptic":NativeKitSimConstants.NKSIM_FRICTION_CONE_ELLIPTIC;default:NativeKitSimConstants.NKSIM_FRICTION_CONE_DEFAULT;},
      solverIterations:p.solverIterations,lineSearchIterations:p.lineSearchIterations,
      frictionImpedanceRatio:p.frictionImpedanceRatio,noSlipIterations:p.noSlipIterations,
      noSlipTolerance:p.noSlipTolerance,contactWindows:p.contactWindows,
      solverMemoryBytes:p.solverMemoryBytes==null ? null : haxe.Int64.parseString(p.solverMemoryBytes)};
    if (overrides==null) return saved;
    return {physicsSubsteps:overrides.physicsSubsteps==null ? saved.physicsSubsteps : overrides.physicsSubsteps,
      integrator:overrides.integrator==null ? saved.integrator : overrides.integrator,
      jacobian:overrides.jacobian==null ? saved.jacobian : overrides.jacobian,
      frictionCone:overrides.frictionCone==null ? saved.frictionCone : overrides.frictionCone,
      solverIterations:overrides.solverIterations==null ? saved.solverIterations : overrides.solverIterations,
      lineSearchIterations:overrides.lineSearchIterations==null ? saved.lineSearchIterations : overrides.lineSearchIterations,
      frictionImpedanceRatio:overrides.frictionImpedanceRatio==null ? saved.frictionImpedanceRatio : overrides.frictionImpedanceRatio,
      noSlipIterations:overrides.noSlipIterations==null ? saved.noSlipIterations : overrides.noSlipIterations,
      noSlipTolerance:overrides.noSlipTolerance==null ? saved.noSlipTolerance : overrides.noSlipTolerance,
      solverMemoryBytes:overrides.solverMemoryBytes==null ? saved.solverMemoryBytes : overrides.solverMemoryBytes,
      contactWindows:overrides.contactWindows==null ? saved.contactWindows : overrides.contactWindows};
  }
}
