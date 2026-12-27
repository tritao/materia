package app.core.ui;

enum EditorToolbarDensity {
  Full;
  Compact;
  Minimal;
}

/** Responsive toolbar policy, with room around each content-fit breakpoint. */
class EditorToolbarLayout {
  // Preferred widths of the full and compact toolbar compositions.
  static inline final FULL_FIT_WIDTH:Float = 960.0;
  static inline final COMPACT_FIT_WIDTH:Float = 650.0;
  static inline final RESIZE_MARGIN:Float = 24.0;

  public static function forWidth(previous:EditorToolbarDensity, width:Float):EditorToolbarDensity {
    return switch (previous) {
      case Full:
        if (width < COMPACT_FIT_WIDTH - RESIZE_MARGIN) Minimal else if (width
          < FULL_FIT_WIDTH - RESIZE_MARGIN) Compact else Full;
      case Compact:
        if (width < COMPACT_FIT_WIDTH - RESIZE_MARGIN) Minimal else if (width
          > FULL_FIT_WIDTH + RESIZE_MARGIN) Full else Compact;
      case Minimal:
        if (width > FULL_FIT_WIDTH + RESIZE_MARGIN) Full else if (width
          > COMPACT_FIT_WIDTH + RESIZE_MARGIN) Compact else Minimal;
    };
  }
}
