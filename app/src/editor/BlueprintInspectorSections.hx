package app.editor;

import app.BlueprintAssemblySession;
import app.BlueprintAssemblySession.KinematicJointState;
import app.BlueprintQuantityInput;
import app.BlueprintQuantityInput.DisplayUnitSystem;
import haxeon.ui.Color;
import haxeon.ui.CornerRadii;
import haxeon.ui.Insets;
import haxeon.ui.LayoutAxis;
import haxeon.ui.LayoutStyle;
import haxeon.ui.Length;
import haxeon.ui.core.TextStyleOverride;
import haxeon.ui.core.View;
import haxeon.ui.theme.ThemeTokens;
import haxeon.ui.widgets.Keyed;
import haxeon.ui.widgets.controls.Button;
import haxeon.ui.widgets.controls.Button.ButtonVariant;
import haxeon.ui.widgets.controls.Select;
import haxeon.ui.widgets.controls.Select.SelectOption;
import haxeon.ui.widgets.controls.Slider;
import haxeon.ui.widgets.layout.Column;
import haxeon.ui.widgets.layout.Row;
import haxeon.ui.widgets.text.Text;
import projectkit.authoring.ComponentAssembly.EvaluatedAssembly;
import projectkit.authoring.ComponentAssembly.ResolvedOccurrence;

/**
 * Modular inspector sections for ADR-006 `BlueprintInspectorPanel`:
 * display unit toggle, occurrence pose-solve mode toggle, rigid port-to-port snap mating,
 * and live kinematic joint sliders with Home / Apply-to-File controls.
 */
class BlueprintInspectorSections {
  /** Metric ↔ Imperial display unit system toggle bar. */
  public static function buildDisplayUnitBar(session:BlueprintAssemblySession, enabled:Bool, tokens:ThemeTokens,
      caption:TextStyleOverride):View {
    final system = session.displayUnitSystem;
    final nextLabel = switch system {
      case Metric: "Switch to Imperial";
      case Imperial: "Switch to Metric";
    };
    return new Row([new Keyed("unit-info", new Column([
      new Keyed("title", new Text("Display Units", null, tokens.textPrimary)),
      new Keyed("summary", new Text(BlueprintQuantityInput.systemSummary(system), null, tokens.textSecondary, caption))
    ], new LayoutStyle {
      width = LayoutAxis.grow(),
      height = LayoutAxis.fit(),
      childGap = 1.0
    })),
      new Keyed("toggle-units", new Button(nextLabel, null, () -> {
        _ = session.toggleDisplayUnitSystem();
      }, enabled, ButtonVariant.Secondary, accessibilityLabel: "Toggle Display Unit System"))], rowStyle(6.0));
  }

  /** Occurrence pose-mode indicator (`Auto-Posed` vs `Pinned Pose`) with one-click Auto-Solve / Pin toggle. */
  public static function buildPoseModeRow(session:BlueprintAssemblySession, resolved:ResolvedOccurrence,
      enabled:Bool, tokens:ThemeTokens, caption:TextStyleOverride):View {
    final unitSystem = session.displayUnitSystem;
    final autoPosed = session.isAutoPosed(resolved.id);
    final statusText = resolved.hasExplicitPose ? "Pinned Pose" : (autoPosed ? "Auto-Posed" : "Origin");
    final statusColor = resolved.hasExplicitPose ? tokens.accent : (autoPosed ? tokens.success : tokens.border);
    final xStr = BlueprintQuantityInput.formatQuantity(resolved.pose.ox, "length", unitSystem, "mm", false);
    final yStr = BlueprintQuantityInput.formatQuantity(resolved.pose.oy, "length", unitSystem, "mm", false);
    final zStr = BlueprintQuantityInput.formatQuantity(resolved.pose.oz, "length", unitSystem, "mm", false);
    final lenUnit = BlueprintQuantityInput.displayUnit("length", unitSystem, "mm");
    final actionLabel = resolved.hasExplicitPose ? "Auto-Solve Pose" : "Pin Pose";

    return new Column([new Keyed("pose-header", new Row([new Keyed("label", new Text("Pose", null, tokens.textPrimary)),
      new Keyed("badge", badge(statusText, statusColor, tokens)),
      new Keyed("action", new Button(actionLabel, null, () -> {
        if (resolved.hasExplicitPose) _ = session.clearPose(resolved.id);
        else _ = session.pinPose(resolved.id);
      }, enabled, ButtonVariant.Secondary, accessibilityLabel: '$actionLabel for ${resolved.label}'))], rowStyle(6.0))),
        new Keyed("pose-coords",
        new Text('($xStr, $yStr, $zStr) $lenUnit', null, tokens.textSecondary, caption))], cardStyle(tokens));
  }

  /**
   * Live Kinematic Joints section (automatically visible when the assembly has 1+ kinematic mates).
   * Scrubs poses via `session.setJointPreview` without dirtying `.assembly.hxon`, with per-joint Home,
   * Home All, and Apply to File controls.
   */
  public static function buildJointsSection(session:BlueprintAssemblySession, enabled:Bool, tokens:ThemeTokens,
      caption:TextStyleOverride):Null<View> {
    final joints = session.kinematicJoints();
    if (joints.length == 0) return null;

    final unitSystem = session.displayUnitSystem;
    final hasDirty = session.hasDirtyJointPreview();
    final rows:Array<Keyed> = [
      new Keyed("joints-header", new Row([
        new Keyed("heading", new Text("Joints", null, tokens.textPrimary)),
        new Keyed("count", badge('${joints.length} DOF', tokens.accent, tokens))
      ], rowStyle(6.0)))
    ];

    for (i in 0...joints.length) {
      rows.push(new Keyed('joint-$i-${joints[i].key}',
        buildJointCard(session, joints[i], unitSystem, enabled, tokens, caption)));
    }

    rows.push(new Keyed("joints-actions", new Row([new Keyed("home-all", new Button("Home All", null, () -> {
      _ = session.resetJointsToHome();
    }, enabled, ButtonVariant.Secondary)),
      new Keyed("apply-file", new Button("Apply to File", null, () -> {
      _ = session.commitJointValues();
    }, enabled && hasDirty, ButtonVariant.Secondary))], rowStyle(6.0))));

    return new Column(rows, compactColumnStyle(5.0));
  }

  /** Assembly Mates list + Snap Fixed Mate (Auto-Pose) port-to-port creator. */
  public static function buildMatesSection(session:BlueprintAssemblySession, assembly:EvaluatedAssembly,
      enabled:Bool, tokens:ThemeTokens, wrap:TextStyleOverride, caption:TextStyleOverride):View {
    final rows:Array<Keyed> = [
      new Keyed("mates-header", new Row([
        new Keyed("heading", new Text("Mates", null, tokens.textPrimary)),
        new Keyed("count", badge('${assembly.mates.length}', tokens.info, tokens))
      ], rowStyle(6.0)))
    ];

    if (assembly.mates.length == 0) {
      rows.push(new Keyed("mates-empty", new Text("No mates authored.", null, tokens.textSecondary, caption)));
    } else {
      for (i in 0...assembly.mates.length) {
        final mate = assembly.mates[i];
        final mateIndex = i;
        final title = mate.label.trim() != "" ? mate.label.trim() : (mate.id ?? 'Mate ${i + 1}');
        final toOccId = splitPortRef(mate.to)?.occId;
        final toOcc = toOccId == null ? null : assembly.occurrence(toOccId);
        final poseTag = toOcc == null ? ""
          : (toOcc.hasExplicitPose ? " · Pinned Pose" : " · Auto-Posed");
        final kindColor = mate.isKinematic() ? tokens.accent : tokens.info;
        rows.push(new Keyed('mate-$i', new Column([new Keyed("top", new Row([
          new Keyed("title", new Text(title, null, tokens.textPrimary)),
          new Keyed("kind", badge(mate.kind, kindColor, tokens))
        ], rowStyle(4.0))),
          new Keyed("endpoints",
          new Text('${mate.from} -> ${mate.to}$poseTag', null, tokens.textSecondary, wrap)),
          new Keyed("actions", new Row([new Keyed("remove", new Button("Remove", null, () -> {
            _ = session.removeMate(mateIndex);
          }, enabled, ButtonVariant.Secondary, accessibilityLabel: 'Remove mate $title'))], rowStyle(4.0)))],
            cardStyle(tokens))));
      }
    }

    final portRefs = session.availablePortRefs();
    final defaults = resolveDefaultSnapPair(session, portRefs);
    if (defaults != null) {
      final fromRef = defaults.fromRef;
      final toRef = defaults.toRef;
      final options = [for (ref in portRefs) new SelectOption<String>(ref, ref, ref)];
      final canSnap = enabled && splitPortRef(fromRef)?.occId != splitPortRef(toRef)?.occId;

      rows.push(new Keyed("snap-card",
        new Column([new Keyed("snap-title", new Text("Snap Fixed Mate (Auto-Pose)", null, tokens.textPrimary)),
        new Keyed("snap-from-label", new Text("From port", null, tokens.textSecondary, caption)),
        new Keyed("snap-from", new Select<String>(options, fromRef, next -> {
          session.setSnapFromPort(next);
        }, selectStyle(), enabled, accessibilityLabel: "Snap mate from port")),
          new Keyed("snap-to-label", new Text("To port (auto-positioned)", null, tokens.textSecondary, caption)),
          new Keyed("snap-to", new Select<String>(options, toRef, next -> {
        session.setSnapToPort(next);
      }, selectStyle(), enabled, accessibilityLabel: "Snap mate to port")),
        new Keyed("snap-action", new Button("Snap Fixed Mate (Auto-Pose)", null, () -> {
        final fromParsed = splitPortRef(fromRef);
        final toParsed = splitPortRef(toRef);
        if (fromParsed != null && toParsed != null) {
          _ = session.snapMate(fromParsed.occId, fromParsed.portName, toParsed.occId, toParsed.portName);
        }
      }, canSnap, ButtonVariant.Secondary))], cardStyle(tokens))));
    }

    return new Column(rows, compactColumnStyle(5.0));
  }

  static function buildJointCard(session:BlueprintAssemblySession, joint:KinematicJointState,
      unitSystem:DisplayUnitSystem, enabled:Bool, tokens:ThemeTokens, caption:TextStyleOverride):View {
    final dim = joint.kind == "prismatic" ? "length" : "angle";
    final liveText = BlueprintQuantityInput.formatQuantity(joint.previewValue, dim, unitSystem, joint.unit, true);
    final homeText = BlueprintQuantityInput.formatQuantity(joint.home, dim, unitSystem, joint.unit, true);
    final minText = BlueprintQuantityInput.formatQuantity(joint.sliderMin, dim, unitSystem, joint.unit, false);
    final maxText = BlueprintQuantityInput.formatQuantity(joint.sliderMax, dim, unitSystem, joint.unit, true);
    final range = joint.sliderMax - joint.sliderMin;
    final step = Math.max(0.1, range >= 20.0 ? 1.0 : range / 100.0);
    final sliderStyle = new LayoutStyle {width = LayoutAxis.grow()};
    final valueColor = joint.isPreviewDirty ? tokens.accent : tokens.textPrimary;

    return new Column([new Keyed("head", new Row([
      new Keyed("label", new Text(joint.label, null, tokens.textPrimary)),
      new Keyed("kind", badge('${joint.kind} · ${joint.axis}', tokens.info, tokens)),
      new Keyed("value", new Text(liveText, null, valueColor))
    ], rowStyle(6.0))),
      new Keyed("slider", new Slider(joint.label, joint.previewValue, joint.sliderMin, joint.sliderMax, step, next -> {
        if (enabled) _ = session.setJointPreview(joint.key, next);
      }, sliderStyle, enabled)),
        new Keyed("foot", new Row([new Keyed("limits",
        new Text('$minText..$maxText · home $homeText', null, tokens.textSecondary, caption)),
        new Keyed("home", new Button("Home", null, () -> {
          _ = session.resetJointToHome(joint.key);
        }, enabled, ButtonVariant.Secondary, accessibilityLabel: 'Home ${joint.label}'))], rowStyle(6.0)))],
          cardStyle(tokens));
  }

  static function resolveDefaultSnapPair(session:BlueprintAssemblySession,
      portRefs:Array<String>):Null<{
        fromRef:String,
        toRef:String
      }> {
    if (portRefs.length < 2) return null;
    final first = portRefs[0];
    final firstOcc = splitPortRef(first)?.occId;
    var second:Null<String> = null;
    for (ref in portRefs) {
      if (splitPortRef(ref)?.occId != firstOcc) {
        second = ref;
        break;
      }
    }
    if (second == null) return null;
    final fromRef = (session.snapFromPort != null && portRefs.contains(session.snapFromPort))
      ? session.snapFromPort : first;
    final toRef = (session.snapToPort != null && portRefs.contains(session.snapToPort))
      ? session.snapToPort : second;
    return {fromRef: fromRef, toRef: toRef};
  }

  static function splitPortRef(ref:String):Null<{occId:String, portName:String}> {
    final pair = ref.trim().splitOnce(".");
    if (pair == null || pair.before.trim() == "" || pair.after.trim() == "") return null;
    return {occId: pair.before.trim(), portName: pair.after.trim()};
  }

  static function badge(label:String, accentTint:Color, tokens:ThemeTokens):View {
    return new Row([
      new Keyed("dot", new StyledBox(LayoutAxis.fixed(6.0), LayoutAxis.fixed(6.0), accentTint, 3.0)),
      new Keyed("text", new Text(label, null, tokens.textPrimary, TextStyleOverride.text(Length.px(11.0))))
    ], new LayoutStyle {
      width = LayoutAxis.fit(),
      height = LayoutAxis.fit(),
      padding = new Insets(5.0, 2.0, 5.0, 2.0),
      childGap = 4.0,
      background = tokens.surfaceSunken,
      radius = CornerRadii.all(tokens.radiusSmall)
    });
  }

  static function rowStyle(gap:Float):LayoutStyle {
    return new LayoutStyle {
      width = LayoutAxis.stretch(),
      height = LayoutAxis.fit(),
      childGap = gap
    };
  }

  static function compactColumnStyle(gap:Float):LayoutStyle {
    return new LayoutStyle {
      width = LayoutAxis.stretch(),
      height = LayoutAxis.fit(),
      childGap = gap
    };
  }

  static function cardStyle(tokens:ThemeTokens):LayoutStyle {
    return new LayoutStyle {
      width = LayoutAxis.stretch(),
      height = LayoutAxis.fit(),
      padding = new Insets(6.0, 6.0, 6.0, 6.0),
      childGap = 4.0,
      background = tokens.surfaceRaised,
      radius = CornerRadii.all(tokens.radiusSmall)
    };
  }

  static function selectStyle():LayoutStyle {
    return new LayoutStyle {
      width = LayoutAxis.grow(),
      height = LayoutAxis.fixed(30.0)
    };
  }
}
