/** A place where a gripper of the tending cell works. Tray rows and columns count from the tray's first slot. */
enum TendingSite {
  Infeed(row:Int, column:Int);
  Outfeed(row:Int, column:Int);
  /** The vise, unloading a finished part. */
  Vise;
  /** The vise, loading a blank. */
  ViseLoad;
}

/** Where the TCP is relative to its site. */
enum TendingStance {
  /** At the grasp: the fingers around the part. */
  Contact;
  /** Straight out along the grasp axis by the handling approach. */
  Approach;
  /** Above a tray slot by the tray clearance, clear of the seated blank. */
  Clearance;
}

/** The fixed guide poses through the doorway and inside the enclosure. */
enum TendingGuide {
  OutsideStaging;
  OutsideDoor;
  DoorwayCenter;
  DoorwayInner;
  InsideDoorway;
  InsideDoor;
  ViseTransfer;
  ViseTransferInner;
}

/** A tray the wrist camera reads. */
enum TendingTray {
  InfeedTray;
  OutfeedTray;
}

/** A tool pose of the reach study. */
enum TendingPose {
  /** The arm's ready posture, where production starts. */
  Ready;
  At(site:TendingSite, stance:TendingStance);
  Guide(guide:TendingGuide);
  /**
   * The wrist camera over a tray. View 0 looks straight down over the tray's centre to measure it; views 1 to
   * `TendingPoses.CALIBRATION_VIEWS` tilt the camera about different axes, still aimed at the tray, for its
   * hand-eye calibration.
   */
  Look(tray:TendingTray, view:Int);
}

/**
 * Comparison, queries and the stored names of tending poses. Names exist only for the stored reach layout
 * and messages: `name` writes one and `parse` reads it back, and nothing else reads them.
 */
class TendingPoses {
  /** Tilted views the camera calibrates from, besides its straight-down view. */
  public static inline final CALIBRATION_VIEWS:Int = 4;

  public static final GUIDES:Array<TendingGuide> = [
    OutsideStaging,
    OutsideDoor,
    DoorwayCenter,
    DoorwayInner,
    InsideDoorway,
    InsideDoor,
    ViseTransfer,
    ViseTransferInner
  ];

  public static function sameSite(a:TendingSite, b:TendingSite):Bool return switch [a, b] {
    case [Infeed(r, c), Infeed(otherRow, otherColumn)]: r == otherRow && c == otherColumn;
    case [Outfeed(r, c), Outfeed(otherRow, otherColumn)]: r == otherRow && c == otherColumn;
    case [Vise, Vise] | [ViseLoad, ViseLoad]: true;
    case _: false;
  };

  public static function same(a:TendingPose, b:TendingPose):Bool return switch [a, b] {
    case [Ready, Ready]: true;
    case [At(site, stance), At(otherSite, otherStance)]: stance == otherStance && sameSite(site, otherSite);
    case [Guide(guide), Guide(other)]: guide == other;
    case [Look(tray, view), Look(otherTray, otherView)]: tray == otherTray && view == otherView;
    case _: false;
  };

  public static function sameOptionalSite(a:Null<TendingSite>, b:Null<TendingSite>):Bool
    return a == null || b == null ? a == null && b == null : sameSite(a, b);

  /** Whether `site` is a tray slot. */
  public static function tray(site:TendingSite):Bool return switch site {
    case Infeed(_, _) | Outfeed(_, _): true;
    case _: false;
  };

  public static function vise(site:TendingSite):Bool return switch site {
    case Vise | ViseLoad: true;
    case _: false;
  };

  /** The tray site a pose stands at, or null. */
  public static function traySite(pose:TendingPose):Null<TendingSite> return switch pose {
    case At(site, _) if (tray(site)): site;
    case _: null;
  };

  /** Whether the gripper is at its grasp, around the part. */
  public static function contact(pose:TendingPose):Bool return switch pose {
    case At(_, Contact): true;
    case _: false;
  };

  /** Whether the gripper grasps at the vise. */
  public static function viseContact(pose:TendingPose):Bool return switch pose {
    case At(site, Contact): vise(site);
    case _: false;
  };

  /** Whether the gripper stands in front of the vise, ready to insert. */
  public static function viseApproach(pose:TendingPose):Bool return switch pose {
    case At(site, Approach): vise(site);
    case _: false;
  };

  /** The contact pose straight in from an approach, or null when `pose` is no approach. */
  public static function contactOf(pose:TendingPose):Null<TendingPose> return switch pose {
    case At(site, Approach): At(site, Contact);
    case _: null;
  };

  /** The stored name, as it reads in the reach layout and messages. */
  public static function name(pose:TendingPose):String return switch pose {
    case Ready: "ready";
    case At(site, Contact): siteName(site);
    case At(site, Approach): siteName(site) + "-approach";
    case At(site, Clearance): siteName(site) + "-clearance";
    case Guide(guide): guideName(guide);
    case Look(tray, view): '${trayName(tray)} look-$view';
  };

  public static function trayName(tray:TendingTray):String return switch tray {
    case InfeedTray: "infeed";
    case OutfeedTray: "outfeed";
  };

  public static function siteName(site:TendingSite):String return switch site {
    case Infeed(row, column): 'infeed-$row-$column';
    case Outfeed(row, column): 'outfeed-$row-$column';
    case Vise: "vise";
    case ViseLoad: "vise-load";
  };

  /** Reads a stored pose name. */
  public static function parse(name:String):TendingPose {
    if (name == "ready") return Ready;
    for (guide in GUIDES) {
      if (guideName(guide) == name) return Guide(guide);
    }
    for (tray in [InfeedTray, OutfeedTray]) {
      final prefix = trayName(tray) + " look-";
      if (name.startsWith(prefix)) {
        final view = (switch Int.parse(name.removePrefix(prefix).trim()) {
          case Ok(v): v;
          case Err(_): null;
        });
        if (view == null || view < 0 || view > CALIBRATION_VIEWS || '$prefix$view' != name)
          throw 'Unknown tending pose "$name"';
        return Look(tray, view);
      }
    }
    for (suffix in [{text: "-approach", stance: Approach}, {text: "-clearance", stance: Clearance}]) {
      if (name.endsWith(suffix.text))
        return At(parseSite(name.removeSuffix(suffix.text)), suffix.stance);
    }
    return At(parseSite(name), Contact);
  }

  /** Reads a stored site name. */
  public static function parseSite(name:String):TendingSite {
    if (name == "vise") return Vise;
    if (name == "vise-load") return ViseLoad;
    for (prefix in ["infeed-", "outfeed-"]) {
      if (name.startsWith(prefix)) {
        final rest = name.removePrefix(prefix);
        final parts = rest.split("-");
        final row = parts.length == 2 ? (switch Int.parse(parts[0].trim()) {
          case Ok(v): v;
          case Err(_): null;
        }) : null;
        final column = parts.length == 2 ? (switch Int.parse(parts[1].trim()) {
          case Ok(v): v;
          case Err(_): null;
        }) : null;
        if (row == null || column == null || row < 0 || column < 0 || '$row-$column' != rest)
          throw 'Unknown tending site "$name"';
        return prefix == "infeed-" ? Infeed(row, column) : Outfeed(row, column);
      }
    }
    throw 'Unknown tending site "$name"';
  }

  static function guideName(guide:TendingGuide):String return switch guide {
    case OutsideStaging: "outside staging";
    case OutsideDoor: "outside door";
    case DoorwayCenter: "doorway center";
    case DoorwayInner: "doorway-inner";
    case InsideDoorway: "inside doorway";
    case InsideDoor: "inside door";
    case ViseTransfer: "vise-transfer";
    case ViseTransferInner: "vise-transfer-inner";
  };
}
