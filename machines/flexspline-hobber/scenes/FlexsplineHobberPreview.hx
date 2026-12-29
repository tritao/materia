class FlexsplineHobberPreview {
  /** Nominal full-depth reference setup, at the middle of the toothed face. */
  public static function inspectionState(machine:FlexsplineHobber):materia.cad.modeling.AssemblyState {
    final model = materia.cad.modeling.AssemblyModel("mm");
    machine.addTo(model, "");
    final state = model.initialState("flexspline-hobber-detailed");
    final job = FlexsplineHobberCam.job(machine);
    final pass = job.passes[job.passes.length - 1];
    state.setJoint("X", pass.centreDistance);
    state.setJoint(FlexsplineHobber.Y, pass.shift);
    state.setJoint("Z", machine.spec.faceWidth / 2);
    state.setJoint(FlexsplineHobber.A, -machine.hob.design.leadAngle);
    state.setJoint(FlexsplineHobber.B, 0);
    state.setJoint(FlexsplineHobber.C, pass.tablePhase);
    state.forwardKinematics();
    return state;
  }
}
