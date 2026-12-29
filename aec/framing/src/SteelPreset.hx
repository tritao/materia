package materia.framing;

import std.collections.ReadonlyArray;
import steelkit.Channel;
import steelkit.Channel.ChannelOrigin;
import steelkit.ChannelCatalog;

/** Section stock with the framing layout defaults used by this workbench. */
class SteelPreset extends Channel {
  public function new(profile:String, web:Float, flange:Float, lip:Float, thickness:Float, public final spacing:Float,
      ?origin:ChannelOrigin) {
    super(profile, web, flange, lip, thickness, origin);
  }

  public function sku():String return "lsf_profile_" + profile.toLowerCase();
  static final sections:ReadonlyArray<SteelPreset> =
    [for (s in ChannelCatalog.freecad.all().concat(ChannelCatalog.fermac.all()))
    SteelPreset(s.profile, s.web, s.flange, s.lip, s.thickness, 400, {
      manufacturer: s.manufacturer,
      product: s.product
    })];
  public static final DEFAULT = sections[0];
  public static function catalog():ReadonlyArray<SteelPreset> return sections;
  public static function studs():Array<SteelPreset> return sections.filter(s -> s.lipped());
  public static function floors():Array<SteelPreset> return sections.filter(s -> s.lipped() && s.flange == 41);
  public static function compatible(stud:SteelPreset, track:SteelPreset):Bool
    return stud.lipped() && (stud.profile == track.profile
      || (!track.lipped() && track.flange == stud.flange && track.thickness == stud.thickness
      && track.inside() >= stud.web && track.inside() - stud.web <= 2));
}
