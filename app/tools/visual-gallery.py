#!/usr/bin/env python3
"""Run headless GPU usability captures (screenshots + videos), build a static HTML review gallery,
narrate walkthroughs with offline Kokoro TTS, audit video pacing, serve with HTTP Range support,
and export curated visual documentation shots and clips.
"""

from pathlib import Path
import sys

_TOOLS_DIR = str(Path(__file__).resolve().parent)
if _TOOLS_DIR not in sys.path:
    sys.path.insert(0, _TOOLS_DIR)

from visual_gallery.audit import audit_capture_dir, audit_journey, cmd_audit  # noqa: E402
from visual_gallery.cli import cmd_gallery, cmd_lab, cmd_narrate, main  # noqa: E402
from visual_gallery.config import (  # noqa: E402
    DEFAULT_OUT,
    DEFAULT_TTS_CACHE,
    DOMAIN_ORDER,
    HAXEON,
    JOURNEY_CATALOG,
    JOURNEY_ORDER,
    NARRATION_BREATH_SECONDS,
    QA_JOURNEYS,
    ROOT,
    SUBCATEGORY_ORDER,
    USABILITY_PROJECT,
    classify_journey,
    domain_of,
    humanize_journey_name,
    load_json,
)
from visual_gallery.export_docs import (  # noqa: E402
    burn_captions,
    burn_capture_videos,
    check_docs_manifest,
    cmd_export_docs,
    export_one_clip,
    export_one_shot,
    find_step,
    resolve_crop,
    suffix_dark,
    write_media_manifest,
)
from visual_gallery.gallery import (  # noqa: E402
    build_gallery_data,
    compute_diff,
    write_gallery,
    write_lab_gallery,
)
from visual_gallery.narrate import (  # noqa: E402
    NarrationPlan,
    build_narration_plan,
    default_tts_voice,
    mux_narrated_video,
    narrate_capture_dir,
    narrate_capture_dirs,
    narrate_journey,
    parse_vtt,
    synthesize_mock_wav,
    synthesize_tts_clip,
    tts_cache_wav,
)
from visual_gallery.runner import cmd_run, merge_capture_dir, run_suite  # noqa: E402
from visual_gallery.server import RangeRequestHandler, cmd_serve, make_gallery_server  # noqa: E402

if __name__ == "__main__":
    sys.exit(main())
