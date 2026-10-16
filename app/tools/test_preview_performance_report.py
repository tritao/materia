import importlib.util
import json
from pathlib import Path
import unittest

spec = importlib.util.spec_from_file_location("preview_report", Path(__file__).with_name("preview-performance-report.py"))
report = importlib.util.module_from_spec(spec)
spec.loader.exec_module(report)


def sample(wall=10, sim=10, frames=301, state="running", **extra):
    value = {"wallSeconds": wall, "simulationSeconds": sim, "renderedFrames": frames,
             "state": state, "maximumFrameGapSeconds": 0.04, "mission": "Step 2 / 5"}
    value.update(extra)
    return report.PREFIX + json.dumps(value)


class PreviewReportTests(unittest.TestCase):
    def test_fast_rendering_does_not_hide_slow_physics(self):
        result = report.summarize(["unrelated output", sample(sim=2.8)])
        segment = result["segments"][0]
        self.assertAlmostEqual(segment["playback_ratio"], 0.28)
        self.assertTrue(segment["average_render_rate_at_least_30"])
        self.assertFalse(segment["speed_within_five_percent"])

    def test_good_partial_trace_never_proves_acceptance(self):
        result = report.summarize([sample(state="stopped")])
        self.assertEqual(result["acceptance"], "unverified")
        self.assertIn("full uninterrupted cycle completion", result["unmeasured"])
        self.assertIn("UI response latency", result["unmeasured"])

    def test_pause_and_reset_are_separate_segments(self):
        result = report.summarize([sample(), sample(wall=11, sim=11, frames=331, state="stopped"),
                                  sample(wall=2, sim=1, frames=61), sample(wall=1, sim=0.5, frames=31)])
        self.assertEqual([s["wall_seconds"] for s in result["segments"]], [11, 2, 1])

    def test_maximum_gap_retained_across_windows(self):
        result = report.summarize([sample(maximumFrameGapSeconds=2), sample(wall=11, frames=331)])
        self.assertEqual(result["segments"][0]["maximum_frame_gap_seconds"], 2)

    def test_zero_duration_has_no_rate(self):
        result = report.summarize([sample(wall=0, sim=0, frames=1)])
        self.assertIsNone(result["segments"][0]["playback_ratio"])
        self.assertIsNone(result["segments"][0]["frames_per_second"])

    def test_invalid_or_empty_evidence_is_rejected(self):
        for lines in ([], [report.PREFIX + "{"], [sample(wall=float("nan"))],
                      [sample(frames=0)], [sample(frames=True)], [sample(state="complete")],
                      [sample(), sample(wall=11, sim=9, frames=331)]):
            with self.subTest(lines=lines), self.assertRaises(ValueError):
                report.summarize(lines)


if __name__ == "__main__":
    unittest.main()
