package app.core.ui;

import app.core.editor.chrome.EditorGrid;
import haxeon.ui.properties.PropertyValue;
import haxeon.ui.properties.PropertyValue.PropertyOption;
import haxeon.ui.properties.PropertyValue.PropertyType;
import haxeon.ui.settings.SettingDefinition.SettingOptions;
import haxeon.ui.settings.SettingsRegistry;
import std.collections.ReadonlyArray;

/** Core app-shell settings defined by Materia; domain extensions register vertical settings via `EditorPluginBundle.withSettingsContributor`. */
class AppSettings {
  public static inline final SHOW_START_PAGE:String = "interface/start_page/show_at_startup";
  /** Samples per pixel for the 3D viewport; one means anti-aliasing is off. */
  public static inline final ANTIALIASING:String = "editors/3d/antialiasing_samples";
  /** "light" or "dark". */
  public static inline final COLOR_SCHEME:String = "interface/theme/color_scheme";
  /** One of LIGHTING_PRESETS; its index is the viewport's preset number. */
  public static inline final LIGHTING:String = "editors/3d/lighting";
  public static inline final GRID_VISIBLE:String = "editors/3d/grid/show_grid";
  public static inline final GRID_SNAP:String = "editors/3d/grid/snap_to_grid";
  /** Metres between grid lines, and the snapping step. */
  public static inline final GRID_SPACING:String = "editors/3d/grid/spacing";

  public static final LIGHTING_PRESETS:ReadonlyArray<String> = haxeon.editor.ViewportLook.PresetNames;

  /** A registry holding the core app-shell settings. */
  public static function registry():SettingsRegistry {
    final registry = SettingsRegistry();
    define(registry);
    return registry;
  }

  public static function define(registry:SettingsRegistry):Void {
    final startPage = SettingOptions();
    startPage.tooltip = "Open the Start page when Materia starts without a file to open.";
    registry.define(SHOW_START_PAGE, PropertyType.Bool, PropertyValue.Bool(true), startPage);

    final antialiasing = SettingOptions {
      label = "Anti-Aliasing Samples",
      tooltip = "Samples per pixel for edges in the 3D viewport; 1 turns anti-aliasing off.",
      minimum = 1,
      maximum = 16,
      step = 1
    };
    registry.define(ANTIALIASING,
      PropertyType.Int,
      PropertyValue.Int(AppPreferences.DEFAULT_ANTIALIASING),
      antialiasing);

    final scheme = SettingOptions();
    scheme.options = [PropertyOption("light", "Light"), PropertyOption("dark", "Dark")];
    registry.define(COLOR_SCHEME, PropertyType.Enum, PropertyValue.Enum("light"), scheme);

    final lighting = SettingOptions {
      tooltip = "How the 3D viewport lights the scene.",
      options = [
        PropertyOption("studio", "Studio"),
        PropertyOption("soft", "Soft"),
        PropertyOption("contrast", "Contrast")
      ]
    };
    registry.define(LIGHTING, PropertyType.Enum, PropertyValue.Enum("studio"), lighting);

    registry.define(GRID_VISIBLE, PropertyType.Bool, PropertyValue.Bool(true));
    final snap = SettingOptions();
    snap.tooltip = "Round dragged and placed objects to the grid spacing.";
    registry.define(GRID_SNAP, PropertyType.Bool, PropertyValue.Bool(false), snap);
    final spacing = SettingOptions {minimum = 0.01, maximum = 10.0, step = 0.01, unit = "m"};
    registry.define(GRID_SPACING, PropertyType.Float, PropertyValue.Float(EditorGrid.STEP), spacing);
  }
}
