import math
import unittest
import copy
import hashlib
import json
from pathlib import Path
import tempfile
import numpy as np
from contour_response import authored_distance_mm, response
from modal_response import modal_displacement
from clock_admission import binary32_velocity_spacing, modal_budget


class ContourResponseTests(unittest.TestCase):
    def test_velocity_clock_admission_uses_c1_units_and_modal_impulse(self):
        self.assertEqual(binary32_velocity_spacing(40/60), 2**-24)
        self.assertEqual(binary32_velocity_spacing(.5, 2), 2**-24)
        omega = 2 * math.pi * 10 * .85
        budget = modal_budget({'modalBasis': [{'frequencyHz': 10,
            'accelerationResidueXY': [[1, 0], [0, 1]]}]}, 1e-9)
        self.assertAlmostEqual(budget['proposedVelocityStepLimitMPerS'] /
            (1e-9 * omega * math.sqrt(1-.03**2) / 2), 1, places=12)

    def test_finite_arcs_both_directions_and_endpoints(self):
        for direction in [-1, 1]:
            arc = dict(kind='arc', center=[1., 2.], radius=.01,
                       startAngle=0., sweepAngle=direction * math.pi / 2)
            points = np.array([[1.01, 2.], [1., 2. + direction * .012],
                               [1.012, 2.], [.99, 2.], [1., 2.]]) * 1000
            expected = [0., 2., 2., math.sqrt(2) * 10, 10.]
            np.testing.assert_allclose(authored_distance_mm(points, [arc]), expected, atol=1e-10)

    def test_contour_error_includes_corner_blend_deviation(self):
        geometry = [dict(kind='line', start=[0., 0.], end=[.1, 0.]),
                    dict(kind='line', start=[.1, 0.], end=[.1, .1])]
        np.testing.assert_allclose(authored_distance_mm([[99.99, .01], [100, 100], [-1, 0]], geometry),
                                   [.01, 0, 1], atol=1e-11)

    def test_cross_coupled_modes_against_analytic_step(self):
        dt, duration, hz, damping = .0005, .35, 5., .01
        w = 2 * math.pi * hz
        residues = np.array([[.7, -.2], [.3, .9]])
        basis = [dict(frequencyHz=hz, accelerationResidueXY=residues.tolist())]
        equilibrium = -1000 * residues / w**2
        now = np.arange(1, 1701) * dt
        forcing = np.tile([2., -1.], (len(now), 1))
        forcing[now - dt / 2 >= duration] = 0
        actual = modal_displacement(basis, equilibrium, forcing, forcing, 1, damping, dt)
        root = math.sqrt(1 - damping**2)
        def step(time):
            time = np.maximum(time, 0)
            return 1 - np.exp(-damping * w * time) * (np.cos(root * w * time) + damping/root * np.sin(root*w*time))
        exact = -1000 / w**2 * (step(now)-step(now-duration))[:, None] * (residues @ np.array([2., -1.]))
        np.testing.assert_allclose(actual, exact, atol=1e-9)

    def test_quasistatic_residual_is_retained_for_rotating_acceleration(self):
        force = np.array([[1., 0.], [0., 2.], [-1., 0.]])
        equilibrium = [[-.03, -.02], [.01, -.07]]
        actual = modal_displacement([], equilibrium, force, force, 1.15, .01, .001)
        expected = np.array([[-.03, .01], [-.04, -.14], [.03, -.01]]) / 1.15**2
        np.testing.assert_allclose(actual, expected, atol=1e-15)

    def test_acceleration_steps_require_an_unbounded_jerk_reference(self):
        rows = np.zeros((3, 9)); rows[:, 0] = [0., .5, 1.]
        rows[:, 1] = [0., .125, .25]; rows[:, 3] = [0., .5, 0.]
        rows[:, 5] = [1., -1., -1.]
        geometry = [dict(kind='line', start=[0., 0.], end=[.25, 0.])]
        with self.assertRaises(ValueError):
            response([], [[0., 0.], [0., 0.]], rows, geometry, 1., .01, .001)
        result = response([], [[0., 0.], [0., 0.]], rows, geometry, 1., .01, .001, jerk_bounded=False)
        self.assertLess(result['peakContourErrorMm'], 1e-10)

    def test_entry_excitation_is_carried_into_process_window(self):
        # A finite sinusoidal acceleration pulse ends at rest. The subsequent
        # process window has no forcing, but retains its analytic free response.
        dt, entry, hz = .00005, .2, 7.
        w, omega = 2*math.pi*hz, 2*math.pi/entry
        time = np.arange(8001)*dt
        local = np.minimum(time,entry)
        rows = np.zeros((len(time),9));rows[:,0]=time
        rows[:,1]=(local-np.sin(omega*local)/omega)/omega
        rows[:,3]=(1-np.cos(omega*local))/omega
        rows[:,5]=np.where(time<entry,np.sin(omega*time),0)
        basis=[dict(frequencyHz=hz,accelerationResidueXY=[[0.,0.],[1.,0.]])]
        equilibrium=[[0.,0.],[-1000/w**2,0.]]
        finish=entry/omega
        geometry=[dict(kind='line',start=[finish,0.],end=[finish+.01,0.])]
        result=response(basis,equilibrium,rows,geometry,1.,0.,dt,
                        process_start=entry,handover_window=.1)
        gain=1000/(w*w-omega*omega)
        position=gain*omega/w*math.sin(w*entry)
        velocity=gain*omega*(math.cos(w*entry)-1)
        amplitude=math.hypot(position,velocity/w)
        self.assertAlmostEqual(result['peakContourErrorMm'],amplitude,delta=2e-6)
        self.assertAlmostEqual(result['movingHandoverPeakMm'],amplitude,delta=2e-6)
        self.assertGreater(result['residualAfterStopMm'],.1)
        self.assertLess(result['peakCommandDeviationMm'],1e-10)

    def test_curved_command_has_zero_error_without_modal_forcing(self):
        time = np.linspace(0, 1, 1001)
        theta = math.pi * (3*time*time - 2*time*time*time) / 2
        rows = np.zeros((len(time), 9)); rows[:, 0] = time
        rows[:, 1] = .01 * np.cos(theta); rows[:, 2] = .01 * np.sin(theta)
        arc = dict(kind='arc', center=[0., 0.], radius=.01, startAngle=0., sweepAngle=math.pi/2)
        result = response([], [[0., 0.], [0., 0.]], rows, [arc], 1, .01, .001)
        self.assertLess(result['peakContourErrorMm'], 1e-11)
        self.assertEqual(result['residualAfterStopMm'], 0)


class ControlledExportTests(unittest.TestCase):
    def setUp(self):
        from curved_error import load_export
        self.load = load_export
        temporary_root = Path(__file__).resolve().parents[4]/'build/tests/router-contour'
        temporary_root.mkdir(parents=True, exist_ok=True)
        self.temporary = tempfile.TemporaryDirectory(dir=temporary_root)
        self.addCleanup(self.temporary.cleanup)
        self.prefix = Path(self.temporary.name)/'sample'
        self.manifest_path = self.prefix.with_suffix('.manifest.json')
        claims = [dict(kind=k, status=1) for k in range(1, 5)]
        self.metadata = dict(units='metres-seconds', arcs=1, blends=1, planningPeakRssKiB=1,
            config=dict(backend='affine', clockAdmission=dict(accelerationStepMPerS2=1e-6, source='Artifact fixture'),
                        shaping=dict(kind='none', frequencyHz=0, dampingRatio=0)),
            jerkCertified=True, certificates=[dict(checks=copy.deepcopy(claims))], plans=1, durationS=1,
            control=dict(action='hold-resume', atSeconds=.5, feedRatio=.75, dwellSeconds=.05),
            controlPlans=2, controlCertificate=copy.deepcopy(claims))
        self.manifest = dict(exit=0, identityUnchanged=True, identity={'/producer/main.hl': 'a'*64},
            actualLoadedPlannerLibraries={'/producer/libmotionkit_core.so.0': 'b'*64,
                                          '/producer/libtrajectory_core.so.0': 'c'*64})

    def write(self):
        self.prefix.with_suffix('.json').write_text(json.dumps(self.metadata))
        self.prefix.with_suffix('.csv').write_text('t,x,y,vx,vy,ax,ay,jx,jy\n0,0,0,0,0,0,0,0,0\n1,1,0,0,0,0,0,0,0\n')
        self.manifest['outputSha256'] = {p.name: hashlib.sha256(p.read_bytes()).hexdigest()
            for p in [self.prefix.with_suffix('.json'), self.prefix.with_suffix('.csv')]}
        self.manifest_path.write_text(json.dumps(self.manifest))

    def test_controlled_export_checks_the_joined_certificate(self):
        self.write()
        _, rows, _ = self.load(self.prefix, self.manifest_path)
        self.assertEqual(rows.shape, (2, 9))
        self.metadata['controlCertificate'][2]['status'] = 2  # nominal claims still pass
        self.write()
        with self.assertRaisesRegex(ValueError, 'Controlled export'):
            self.load(self.prefix, self.manifest_path)

    def test_nominal_claims_cannot_replace_missing_control_claims(self):
        del self.metadata['controlCertificate']
        self.write()
        with self.assertRaisesRegex(ValueError, 'joined continuous certificate'):
            self.load(self.prefix, self.manifest_path)

    def test_producer_content_survives_snapshot_relocation(self):
        from curved_error import producer_identity
        relocated = copy.deepcopy(self.manifest)
        relocated['identity'] = {'/snapshot/main.hl': 'a'*64}
        relocated['actualLoadedPlannerLibraries'] = {
            '/snapshot/'+Path(path).name: sha for path, sha in self.manifest['actualLoadedPlannerLibraries'].items()}
        self.assertEqual(producer_identity(self.manifest), producer_identity(relocated))
        relocated['actualLoadedPlannerLibraries']['/snapshot/libmotionkit_core.so.0'] = 'd'*64
        self.assertNotEqual(producer_identity(self.manifest), producer_identity(relocated))


if __name__ == '__main__':
    unittest.main()
