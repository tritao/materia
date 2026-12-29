package materia.bim.ui;

import haxeon.ui.widgets.layout.Box;
import app.core.ui.SceneSurface;
import materia.bim.IfcReader.IfcPropertySetInfo;
import materia.bim.IfcReader.IfcQuantityInfo;
import materia.bim.IfcReader.IfcQuantitySetInfo;
import materia.bim.IfcReader.IfcReadPropertyValue;
import haxeon.ui.CornerRadii;
import haxeon.ui.Insets;
import haxeon.ui.LayoutAxis;
import haxeon.ui.LayoutStyle;
import haxeon.ui.LayoutStyle.LayoutAlignmentY;
import haxeon.ui.LayoutStyle.LayoutDirection;
import haxeon.ui.LayoutStyle.LayoutWrapMode;
import haxeon.ui.Length;
import haxeon.ui.TextStyle.TextWrap;
import haxeon.ui.core.TextStyleOverride;
import haxeon.ui.core.View;
import haxeon.ui.theme.ThemeTokens;
import haxeon.ui.widgets.Keyed;
import haxeon.ui.widgets.controls.Button;
import haxeon.ui.widgets.controls.Button.ButtonVariant;
import haxeon.ui.widgets.layout.Column;
import haxeon.ui.widgets.layout.Row;
import haxeon.ui.widgets.scroll.ScrollView;
import haxeon.ui.widgets.scroll.ScrollView.ScrollAxis;
import haxeon.ui.widgets.text.Text;
import std.text.Numbers;

/** Inspector of an open `.ifc` document: overview, STEP header, validation result and the selected entity. */
class IfcInspectorPanel {
  static inline final SHOWN_DIAGNOSTICS = 50;

  /** Builds the panel. With `scene`, a diagnostic's entity is also selected in the scene and hierarchy. */
  public static function build(session:IfcSession, tokens:ThemeTokens, ?scene:SceneSurface):View {
    final rows:Array<Keyed> = [];
    appendOverview(rows, session, tokens);
    appendSelection(rows, session, tokens);
    appendValidation(rows, session, tokens, scene);
    appendHeader(rows, session, tokens);
    return ScrollView(Column(rows, LayoutStyle {
      width = LayoutAxis.stretch(),
      height = LayoutAxis.fit(),
      padding = Insets(10.0, 10.0, 10.0, 10.0),
      childGap = 8.0,
      background = tokens.surface
    }), LayoutStyle {
      width = LayoutAxis.stretch(),
      height = LayoutAxis.grow(),
      background = tokens.surface
    }, ScrollAxis.Vertical);
  }

  static function appendOverview(rows:Array<Keyed>, session:IfcSession, tokens:ThemeTokens):Void {
    final document = session.document;
    final project = document.project;
    rows.push(Keyed("title", Text(project == null ? "IFC Model" : IfcSession.spatialLabel(project), null,
      tokens.textPrimary, paragraph())));
    rows.push(Keyed("subtitle", Text("IFC model · Read-only", null, tokens.textSecondary, caption())));
    rows.push(Keyed("kpis", Row([
      Keyed("schema", metricCard("Schema", session.schemaLabel(), tokens)),
      Keyed("entities", metricCard("Entities", '${document.entityCount()}', tokens)),
      Keyed("elements", metricCard("Elements", '${document.elements.length}', tokens)),
      Keyed("psets", metricCard("Property sets", '${session.propertySetCount}', tokens)),
      Keyed("quantities", metricCard("Quantity sets", '${session.quantitySetCount}', tokens)),
      Keyed("size", metricCard("File size", fileSize(session.fileSizeBytes), tokens))
    ], LayoutStyle {
      width = LayoutAxis.stretch(),
      height = LayoutAxis.fit(),
      childGap = 6.0,
      rowGap = 6.0,
      wrapMode = LayoutWrapMode.Wrap
    })));
  }

  static function appendHeader(rows:Array<Keyed>, session:IfcSession, tokens:ThemeTokens):Void {
    final header = session.document.header;
    section(rows, "header", "STEP Header", tokens);
    rows.push(field("header-file", "File name", header.fileName, tokens));
    rows.push(field("header-time", "Time stamp", header.timestamp, tokens));
    rows.push(field("header-author", "Author", joined(header.authors), tokens));
    rows.push(field("header-organization", "Organization", joined(header.organizations), tokens));
    rows.push(field("header-system", "Originating system", header.originatingSystem, tokens));
    rows.push(field("header-preprocessor", "Preprocessor", header.preprocessorVersion, tokens));
  }

  static function appendValidation(rows:Array<Keyed>, session:IfcSession, tokens:ThemeTokens,
      scene:Null<SceneSurface>):Void {
    section(rows, "validation", "Validation", tokens);
    final errors = session.errorCount;
    final warnings = session.warningCount;
    final accent = if (errors > 0) tokens.danger else if (warnings > 0) tokens.warning else tokens.success;
    final headline = if (errors > 0) "Validation Failed"
      else if (warnings > 0) "Validation Passed with Warnings"
      else "Validation Passed";
    rows.push(Keyed("verdict", Column([
      Keyed("verdict-row", Row([
        Keyed("dot", Box(LayoutAxis.fixed(8.0), LayoutAxis.fixed(8.0), accent, 4.0)),
        Keyed("headline", Text(headline, null, tokens.textPrimary))
      ], centredRow())),
      Keyed("counts", Text(plural(errors, "error") + " · " + plural(warnings, "warning"), null, tokens.textSecondary,
        caption()))
    ], cardStyle(tokens))));

    final issues = session.diagnostics;
    final shown = issues.length < SHOWN_DIAGNOSTICS ? issues.length : SHOWN_DIAGNOSTICS;
    // Errors come first, so that a long list of warnings does not push them past the limit.
    final ordered = issues.filter(issue -> issue.severity == Error)
      .concat(issues.filter(issue -> issue.severity == Warning));
    for (index in 0...shown) {
      final issue = ordered[index];
      rows.push(diagnosticRow('issue-$index', issue.message, issue.entityId,
        issue.severity == Error ? tokens.danger : tokens.warning, session, scene));
    }
    if (issues.length > shown) {
      rows.push(Keyed("issues-more", Text('… and ${issues.length - shown} more', null, tokens.textSecondary,
        caption())));
    }
  }

  static function diagnosticRow(key:String, message:String, entityId:Null<Int>, color:haxeon.ui.Color,
      session:IfcSession, scene:Null<SceneSurface>):Keyed {
    final text = Text(message, LayoutStyle {width = LayoutAxis.grow(0.0, 0.0, 1.0, 0.0)}, color, paragraph());
    final cells:Array<Keyed> = [Keyed("text", text)];
    if (entityId != null) {
      final target:Int = entityId;
      cells.push(Keyed("select", Button('#$target', LayoutStyle {
        height = LayoutAxis.fixed(22.0),
        padding = Insets(6.0, 0.0, 6.0, 0.0)
      }, () -> select(session, target, scene), true, ButtonVariant.Secondary)));
    }
    return Keyed(key, Row(cells, centredRow()));
  }

  /** Selects an entity here and in the scene. One without a scene object clears the scene's selection. */
  static function select(session:IfcSession, entityId:Int, scene:Null<SceneSurface>):Void {
    if (!session.selectEntity(entityId) || scene == null) return;
    final key = IfcSession.keyOf(entityId);
    _ = scene.select(scene.sceneObject(key) == null ? "scene" : key);
  }

  static function appendSelection(rows:Array<Keyed>, session:IfcSession, tokens:ThemeTokens):Void {
    section(rows, "selection", "Selected Entity", tokens);
    final id = session.selectedEntityId;
    final entity = id == null ? null : session.document.getEntity(id);
    if (id == null || entity == null) {
      rows.push(Keyed("selection-empty", Text("Select an entity in the hierarchy to see its properties.", null,
        tokens.textSecondary, paragraph())));
      return;
    }
    final element = session.document.elementById(id);
    final node = session.spatialNode(id);
    rows.push(field("entity-id", "STEP ID", '#$id', tokens));
    rows.push(field("entity-type", "Entity type", IfcSession.typeLabel(entity.typeName), tokens));
    if (element != null) {
      rows.push(field("entity-guid", "GlobalId", element.globalId, tokens));
      rows.push(field("entity-name", "Name", element.name, tokens));
      rows.push(field("entity-predefined", "Predefined type", element.predefinedType, tokens));
      rows.push(field("entity-object-type", "Object type", element.objectType, tokens));
      // The attribute at the tag's position is the long name of a space.
      rows.push(field("entity-tag", element.entityType == "IFCSPACE" ? "Long name" : "Tag", element.tag, tokens));
      rows.push(field("entity-storey", "Storey", element.storeyName, tokens));
    } else if (node != null) {
      rows.push(field("entity-guid", "GlobalId", node.globalId, tokens));
      rows.push(field("entity-name", "Name", node.name, tokens));
      rows.push(field("entity-long-name", "Long name", node.longName, tokens));
      final elevation = node.elevation;
      // In the file's length unit, which the reader does not resolve.
      if (elevation != null) rows.push(field("entity-elevation", "Elevation", number(elevation), tokens));
    }
    for (set in session.document.getPropertySets(id)) rows.push(propertyTable(set, tokens));
    for (set in session.document.getQuantities(id)) rows.push(quantityTable(set, tokens));
  }

  static function propertyTable(set:IfcPropertySetInfo, tokens:ThemeTokens):Keyed {
    final rows = [Keyed("name", Text(set.name == "" ? "Property set" : set.name, null, tokens.textPrimary,
      paragraph()))];
    for (index in 0...set.properties.length) {
      final property = set.properties[index];
      rows.push(field('property-$index', property.name, propertyText(property.value), tokens));
    }
    return Keyed('pset-${set.entityId}', Column(rows, cardStyle(tokens)));
  }

  static function quantityTable(set:IfcQuantitySetInfo, tokens:ThemeTokens):Keyed {
    final rows = [Keyed("name", Text(set.name == "" ? "Quantities" : set.name, null, tokens.textPrimary,
      paragraph()))];
    for (index in 0...set.quantities.length) {
      final quantity = set.quantities[index];
      rows.push(field('quantity-$index', quantity.name, quantityText(quantity), tokens));
    }
    return Keyed('quantities-${set.entityId}', Column(rows, cardStyle(tokens)));
  }

  static function propertyText(value:IfcReadPropertyValue):String return switch value {
    case Text(text) | Label(text) | EnumVal(text) | Raw(text): text;
    case Boolean(flag): flag ? "True" : "False";
    case Integer(whole): '$whole';
    case Real(real): number(real);
    case LengthM(metres): number(metres) + " m";
    case AreaM2(area): number(area) + " m²";
    case VolumeM3(volume): number(volume) + " m³";
    case AngleRad(angle): number(angle) + " rad";
    case NullVal: "";
  };

  static function quantityText(quantity:IfcQuantityInfo):String {
    final unit = quantity.unit ?? switch quantity.kind {
      case Length: "m";
      case Area: "m²";
      case Volume: "m³";
      case Weight: "kg";
      case Time: "s";
      case Count | Other(_): "";
    };
    return unit == "" ? number(quantity.value) : number(quantity.value) + " " + unit;
  }

  static function number(value:Float):String return '${value.roundTo(4)}';

  static function joined(values:Array<String>):String return values.filter(value -> value != "").join(", ");

  static function plural(count:Int, noun:String):String return count + " " + noun + (count == 1 ? "" : "s");

  static function fileSize(bytes:Int):String {
    if (bytes < 1024) return bytes + " B";
    if (bytes < 1024 * 1024) return Numbers.fixed(bytes / 1024.0, 1) + " KB";
    return Numbers.fixed(bytes / (1024.0 * 1024.0), 1) + " MB";
  }

  static function section(rows:Array<Keyed>, key:String, title:String, tokens:ThemeTokens):Void {
    rows.push(Keyed(key + "-divider", Box(LayoutAxis.stretch(), LayoutAxis.fixed(1.0), tokens.border)));
    rows.push(Keyed(key + "-heading", Text(title, null, tokens.textPrimary)));
  }

  static function field(key:String, label:String, value:Null<String>, tokens:ThemeTokens):Keyed {
    final shown = value == null || value == "" ? "—" : value;
    return Keyed(key, Row([
      Keyed("label", Text(label, LayoutStyle {width = LayoutAxis.fixed(116.0)}, tokens.textSecondary, paragraph())),
      Keyed("value", Text(shown, LayoutStyle {width = LayoutAxis.grow(0.0, 0.0, 1.0, 0.0)}, tokens.textPrimary,
        paragraph()))
    ], LayoutStyle {
      width = LayoutAxis.stretch(),
      height = LayoutAxis.fit(),
      childGap = 6.0
    }));
  }

  static function metricCard(label:String, value:String, tokens:ThemeTokens):View {
    final style = cardStyle(tokens);
    style.width = LayoutAxis.grow(78.0);
    return Column([
      Keyed("label", Text(label, null, tokens.textSecondary, caption())),
      Keyed("value", Text(value, null, tokens.textPrimary, TextStyleOverride.text(Length.px(13.0))))
    ], style);
  }

  static function cardStyle(tokens:ThemeTokens):LayoutStyle
    return LayoutStyle {
      width = LayoutAxis.stretch(),
      height = LayoutAxis.fit(),
      direction = LayoutDirection.TopToBottom,
      childGap = 3.0,
      padding = Insets(8.0, 6.0, 8.0, 6.0),
      background = tokens.surfaceRaised,
      radius = CornerRadii.all(tokens.radiusSmall)
    };

  static function centredRow():LayoutStyle
    return LayoutStyle {
      width = LayoutAxis.stretch(),
      height = LayoutAxis.fit(),
      childGap = 6.0,
      childAlignY = LayoutAlignmentY.Center
    };

  static function paragraph():TextStyleOverride return TextStyleOverride.paragraph(TextWrap.WordCharacter);

  static function caption():TextStyleOverride return TextStyleOverride.text(Length.px(11.0));
}
