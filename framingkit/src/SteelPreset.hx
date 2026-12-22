package framingkit;

import steelkit.Channel;
import steelkit.ChannelCatalog;

/** Section stock with the framing layout defaults used by this workbench. */
class SteelPreset extends Channel {
  public final spacing:Float;
  public function new(profile:String,web:Float,flange:Float,lip:Float,thickness:Float,spacing:Float) {
    super(profile,web,flange,lip,thickness);
    this.spacing = spacing;
  }

  public function sku():String return "lsf_profile_" + profile.toLowerCase();
  static final sections = [for (s in ChannelCatalog.freecad.all())
    new SteelPreset(s.profile,s.web,s.flange,s.lip,s.thickness,400)];
  public static final DEFAULT = sections[0];
  public static function catalog():Array<SteelPreset> return sections.copy();
  public static function studs():Array<SteelPreset> return sections.filter(s -> s.lipped());
  public static function floors():Array<SteelPreset> return sections.filter(s -> s.lipped() && s.flange == 41);
  public static function compatible(stud:SteelPreset,track:SteelPreset):Bool
    return stud.lipped() && (stud.profile == track.profile ||
      (!track.lipped() && track.flange == stud.flange && track.thickness == stud.thickness
        && track.inside() >= stud.web && track.inside()-stud.web <= 2));
}
