"""Check orbit reporting against known timings without a renderer or display."""

import contextlib
import importlib.util
import io
import json
import math
from pathlib import Path
import tempfile
import unittest

spec = importlib.util.spec_from_file_location("benchmark_orbit", Path(__file__).with_name("benchmark-orbit.py"))
benchmark = importlib.util.module_from_spec(spec)
spec.loader.exec_module(benchmark)


class OrbitReportTests(unittest.TestCase):
    def setUp(self):
        self.temporary = tempfile.TemporaryDirectory()
        self.addCleanup(self.temporary.cleanup)
        self.output = Path(self.temporary.name)
        self.host = []
        self.gpu = []
        self.inputs = []
        # Four measured frames, between two warmup and eight query-drain frames.
        # Nonuniform cadence distinguishes actual throughput from median latency.
        starts = [100, 100.05, 100.10, 100.14, 100.18, 100.28]
        starts += [100.33 + i * .05 for i in range(8)]
        for index, start in enumerate(starts):
            measured = 2 <= index < 6
            value = index - 1 if measured else 1000
            self.host.append(dict(frame=1000 + index, startedAtSeconds=start,
                                  frameSeconds=value * .005, applicationSubmitSeconds=.001,
                                  customPaintSeconds=.002, nativeRenderSeconds=.001, frameGcSeconds=0))
            self.gpu.append(dict(frame=index, startedAtSeconds=start + .001,
                                 prepareMilliseconds=.1, submitMilliseconds=.2,
                                 gpuMilliseconds=value * 2, gpuPassMilliseconds={"surfaces": value * 2},
                                 passWork={"surfaces": {"drawCalls": value * 5, "triangles": value * 50}},
                                 drawCalls=value * 5, triangles=value * 50, uploadBytes=0))
            self.inputs.append(dict(startedAtSeconds=start + .003, inputMilliseconds=1,
                                    orbiting=True, yaw=index * math.pi / 180, pitch=.35,
                                    viewSetupMilliseconds=.5, planPrepareMilliseconds=.3))
        self.state = {"scene": {"objects": [{"id": "project:part"}]},
                      "perspective": {"benchmarkInputs": self.inputs}}

    def report(self):
        (self.output / "app-state.json").write_text(json.dumps(self.state))
        # The platform clock read at Unix time 5100.5: display samples, taken in Unix time, are 5000 seconds ahead.
        (self.output / "frame-metrics.json").write_text(json.dumps({"clock": {"platformSeconds": 100.5,
                                                                              "unixSeconds": 5100.5}}))
        for filename, rows in (("frame-timeline.jsonl", self.host),
                               ("scene-timeline.jsonl", list(reversed(self.gpu)))):
            (self.output / filename).write_text("".join(json.dumps(row) + "\n" for row in rows))
        with contextlib.redirect_stdout(io.StringIO()):
            benchmark.summarize(self.output, warmup=2, count=4)

    def test_reports_measured_window_and_matches_delayed_gpu_results(self):
        self.report()
        summary = json.loads((self.output / "orbit-summary.json").read_text())
        frames = benchmark.records(self.output / "orbit-frames.jsonl")
        self.assertEqual([row["frame"] for row in frames], [1002, 1003, 1004, 1005])
        self.assertAlmostEqual(summary["fps"], 1000 / 60)
        self.assertAlmostEqual(summary["cpuMs"]["mean"], 12.5)
        self.assertAlmostEqual(summary["gpuMs"]["mean"], 5)
        self.assertEqual(summary["drawCalls"]["median"], 12.5)
        self.assertEqual(summary["triangles"]["mean"], 125)
        self.assertEqual(summary["inputMs"]["mean"], 1)
        self.assertEqual(summary["viewSetupMs"]["mean"], .5)
        self.assertEqual(summary["planPrepareMs"]["mean"], .3)
        self.assertEqual(summary["gpuPassMs"]["surfaces"]["median"], 5)
        self.assertEqual(summary["passWork"]["surfaces"], {"drawCalls": 12.5, "triangles": 125})

        self.assertIsNone(summary["presentation"]["readbackBytes"])
        self.assertIsNone(summary["presentation"]["imageChanges"])

    def test_pacing_splits_each_interval_at_the_scene_submission(self):
        self.gpu[4]["startedAtSeconds"] = self.host[4]["startedAtSeconds"] + .02
        self.report()
        pacing = json.loads((self.output / "orbit-summary.json").read_text())["pacing"]
        # The last interval ends at the first frame after the measured ones.
        self.assertAlmostEqual(pacing["intervalMs"]["mean"], 57.5)
        self.assertAlmostEqual(pacing["intervalMs"]["max"], 100)
        self.assertAlmostEqual(pacing["sceneBeginMs"]["max"], 20)
        self.assertAlmostEqual(pacing["sceneEndMs"]["max"], 20.3)
        # Subtracting within a frame, not between separate medians or maxima: 100 ms with its own 20.3 ms scene.
        self.assertAlmostEqual(pacing["afterSceneMs"]["max"], 79.7)
        self.assertAlmostEqual(pacing["afterSceneMs"]["mean"],
                               pacing["intervalMs"]["mean"] - pacing["sceneEndMs"]["mean"])
        # A capture without a frame clock or presentation times says so.
        self.assertIsNone(pacing["repeatedToolkitFrames"])
        self.assertIsNone(pacing["presentedIntervalMs"])

    def test_pacing_counts_toolkit_frames_without_a_callback(self):
        for frame, tick in zip(self.host, [10, 11, 12, 14, 15, 18] + list(range(19, 27))):
            frame["presentationFrameId"] = str(tick)
        # Shown on a 20 ms refresh: the measured frames are the third to the sixth.
        for frame, refresh in zip(self.host, [0, 1, 2, 3, 5, 6] + list(range(7, 15))):
            frame["presentedMonotonicSeconds"] = 200 + refresh * .02
        self.report()
        pacing = json.loads((self.output / "orbit-summary.json").read_text())["pacing"]
        # Measured frames ran at ticks 12, 14, 15 and 18: ticks 13, 16 and 17 ran no callback.
        self.assertEqual(pacing["repeatedToolkitFrames"], 3)
        self.assertAlmostEqual(pacing["presentedIntervalMs"]["mean"], 80 / 3)
        self.assertEqual(pacing["presentedIntervalCounts"], {"20.0": 2, "40.0": 1})
        # One missing time leaves the display rate unknown rather than averaged over a gap.
        self.host[3]["presentedMonotonicSeconds"] = None
        self.report()
        summary = json.loads((self.output / "orbit-summary.json").read_text())
        self.assertIsNone(summary["pacing"]["presentedIntervalMs"])
        self.assertIsNone(summary["pacing"]["presentedIntervalCounts"])

    def test_hxd_deferred_render_and_reuse(self):
        self.state["document"] = {"path": "house.hxd", "error": None}
        self.state["scene"]["objects"] = [{"id": "hxd:wall"}]
        for index, sample in enumerate(self.gpu):
            sample.update(graphicsImageId=1 if index < 4 else 2, readbackBytes=0)
        self.gpu[2]["startedAtSeconds"] = self.host[2]["startedAtSeconds"] + .02
        self.inputs[2]["viewSetupMilliseconds"] = 7
        self.report()
        frames = benchmark.records(self.output / "orbit-frames.jsonl")
        self.assertEqual(frames[0]["yaw"], self.inputs[1]["yaw"])
        self.assertEqual(frames[0]["viewSetupMs"], 7)
        summary = json.loads((self.output / "orbit-summary.json").read_text())
        self.assertEqual(summary["presentation"], dict(gpuImageFrames=4, imageChanges=1, readbackBytes=0))
        self.state["document"]["error"] = "load failed"
        with self.assertRaisesRegex(RuntimeError, "project did not load"):
            self.report()

    def test_rejects_readback_or_failed_image(self):
        for key, value in (("readbackBytes", 4096), ("readbackMilliseconds", .1), ("graphicsImageId", 0)):
            with self.subTest(key=key):
                self.gpu[3][key] = value
                with self.assertRaisesRegex(RuntimeError, "read pixels back|no GPU image"):
                    self.report()
                del self.gpu[3][key]

    def test_rejects_missing_gpu_result(self):
        self.gpu[3]["gpuMilliseconds"] = None
        with self.assertRaisesRegex(RuntimeError, "missing GPU"):
            self.report()

    def test_inventory_distinguishes_occurrences_from_resources(self):
        path = self.output / "scene-timeline.jsonl.inventory.tsv"
        path.write_text("node\tgeometry\tmaterial\ttriangles\tstrokes\thidden\tculled\tname\n"
                        "1\t1\t1\t100\t10\t0\t0\tFirst screw\n"
                        "2\t1\t2\t100\t10\t0\t1\tSecond screw\n"
                        "3\t2\t3\t9999\t99\t1\t0\tHidden part\n")
        self.report()
        census = json.loads((self.output / "orbit-summary.json").read_text())["inventory"]
        self.assertEqual(census["nodes"], 3)
        self.assertEqual(census["shownNodes"], 2)
        self.assertEqual(census["shownGeometries"], 1)
        self.assertEqual(census["shownMaterials"], 2)
        self.assertEqual(census["shownGeometryMaterialPairs"], 2)
        self.assertEqual(census["largestMeshes"][0]["triangles"], 100)

    def test_rejects_missing_input(self):
        del self.inputs[3]
        with self.assertRaisesRegex(RuntimeError, "0 orbit inputs"):
            self.report()

    def test_rejects_uncaptured_or_stationary_camera(self):
        self.inputs[0]["orbiting"] = False
        with self.assertRaisesRegex(RuntimeError, "did not capture"):
            self.report()
        self.inputs[0]["orbiting"] = True
        self.inputs[3]["yaw"] = self.inputs[2]["yaw"]
        with self.assertRaisesRegex(RuntimeError, "one degree"):
            self.report()

    def test_reports_a_cancelled_drag_rather_than_the_renders_it_stops(self):
        # The camera stops with the drag, so nothing renders from the next frame on.
        gpu = self.gpu
        for lost in (1, 3, 5):
            with self.subTest(lost=lost):
                for index, item in enumerate(self.inputs):
                    item["orbiting"] = index < lost
                self.gpu = gpu[:lost + 1]
                with self.assertRaisesRegex(RuntimeError, f"cancelled after {lost} orbit steps.*focus"):
                    self.report()
        # Past the measured frames it changes nothing.
        for index, item in enumerate(self.inputs):
            item["orbiting"] = index < 6
        self.gpu = gpu[:7]
        self.report()

    def test_rejects_failed_project_load(self):
        self.state["scene"]["objects"] = []
        with self.assertRaisesRegex(RuntimeError, "project did not load"):
            self.report()

    def test_rejects_pitch_interference(self):
        self.inputs[3]["pitch"] = -1.48
        with self.assertRaisesRegex(RuntimeError, "changed the camera pitch"):
            self.report()

    def test_rejects_power_saving_during_measurement(self):
        path = self.output / "display-timeline.jsonl"
        def display(rows):
            path.write_text("".join(json.dumps(dict(atSeconds=at, state=state)) + "\n" for at, state in rows))
        display([(5099, "On"), (5100.12, "Off"), (5100.3, "On")])
        with self.assertRaisesRegex(RuntimeError, "DPMS power saving"):
            self.report()
        # Sleeping before warmup is safe once the display has woken before measurement.
        display([(5099, "Off"), (5100.05, "On")])
        self.report()


if __name__ == "__main__":
    unittest.main()
