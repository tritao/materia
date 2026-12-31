package app.core.workbench;

import app.core.ui.CatalogBrowser;
import app.core.ui.SimulationPlaybackHost;
import haxeon.platform.event.EventPump;
import app.core.workbench.ExtensionSlots.ExtensionKey;
import haxeon.ui.core.BuildContext;
import haxeon.ui.core.View;
import haxeon.ui.properties.PropertyInspector;
import haxeon.ui.properties.PropertyInspector.PropertyInspectorController;
import std.bytes.Bytes;
import std.rpc.ServiceDispatch.ServiceMethodInfo;

/** Opens the drawing panels (2D plan, sheets, source code) of the active document domain. */
interface PanelHostService {
  /** Switches to Design mode when needed and shows the active domain's panel `id`; does nothing without a domain. */
  public function openDrawingPanel(id:String):Void;
}

/** Renders the project browser of the active document domain. */
interface ProjectBrowserService {
  /** The browser of the open document, or null when its domain contributes no sections. */
  public function buildProjectBrowser(context:BuildContext):Null<View>;
}

/** Escape routing for a document domain's popovers and drawing tools. */
interface PlanToolService {
  /** Whether Escape may close a popover or leave a tool now, considering overlays, drags, and keyboard focus. */
  public function canLeavePlanTool():Bool;
  public function leavePlanTool():Void;
}

/** Pointer gestures in the host's main 3D viewport. Without a viewport nothing drags and there is nothing to cancel. */
interface ViewportHostService {
  public function isViewportDragging():Bool;
  public function cancelViewportPointPick():Void;
}

/** Retained state of the property inspectors that workbenches render in the Inspector dock. */
interface InspectorHostService {
  /** The drafts, open sections, and scroll position kept under `key`, so a reselected object shows them as they were. */
  public function inspectorController(key:String):PropertyInspectorController;

  /** Tells the host which inspector is shown now. */
  public function inspectorBuilt(inspector:PropertyInspector):Void;
}

/** The host's document tabs, edit locks, and viewport point picking. */
interface DocumentTabsHostService {
  public function requestNewSceneTab():Void;
  public function isEmptyUntitledTab():Bool;
  public function hasOpenDocumentPath(path:String):Bool;
  /** Opens a generated, not yet saved, document in its own tab. */
  public function openGeneratedArtifact(bytes:Bytes, path:String):Void;
  /** Whether the document that `surface` reads is still open in a tab. */
  public function isDocumentSurfaceOpen(surface:Any):Bool;
  /** Why the document cannot be edited now, or null. */
  public function documentEditLock():Null<String>;
  /** Why an edit has to wait, or null. */
  public function pendingDocumentReason():Null<String>;
  public function beginPointPick(onPick:(String, Array<Float>) -> Bool, onCancel:() -> Void, ?prompt:String):Void;
  public function cancelPointPick():Void;
  /** Event pump that device links report on, or null when running headless. */
  public function eventPump():Null<EventPump>;
}

/** A modal confirmation requested by a workbench, displayed by the shell over the workspace. */
struct HostConfirmationRequest {
  public final title:String;
  public final detail:String;
  public final confirmLabel:String;
  public final dismissLabel:String;
  public final onConfirm:() -> Void;
  public final onDismiss:() -> Void;
}

/** Lets workbenches contribute a generic modal confirmation dialog without coupling shell menus to domain state. */
interface ConfirmationDialogService {
  /** Registers or replaces a provider returning the confirmation to show now, or null. */
  public function registerProvider(key:String, escaping provider:() -> Null<HostConfirmationRequest>):Void;
  /** The first pending confirmation from registered providers, or null. */
  public function pendingConfirmation():Null<HostConfirmationRequest>;
}

/**
 * Registry of typed domain RPC services (e.g. `cad.*`, `aec.*`, `project.*`) contributed by built-in
 * workbenches and exposed to desktop runtime `.hx` extensions through capability-checked `EditorHost` dispatch.
 */
interface DomainServicesHost {
  /** Registers or replaces the service method builder contributed under `domain`. */
  public function registerDomain(domain:String, escaping build:() -> Array<ServiceMethodInfo>):Void;

  /** Returns all currently registered domain `ServiceMethodInfo` entries. */
  public function methods():Array<ServiceMethodInfo>;

  /** Returns the registered domain names in registration order. */
  public function domains():Array<String>;
}

/**
 * Slots of `WorkbenchHost.extensions` for the shell services several workbenches share. A host registers them once,
 * before any workbench command or panel; a workbench reads them where it needs them and does without an absent one.
 * Services that name domain types declare their own keys in their domain's UI kit.
 *
 * `ExtensionMap` disposes what it holds, so register service objects made for the slot rather than the host itself or
 * a `Disposable` that something else owns.
 */
class HostServices {
  public static final PANELS = ExtensionKey<PanelHostService>("host.panels", raw -> raw as? PanelHostService);
  public static final PROJECT_BROWSER = ExtensionKey<ProjectBrowserService>("host.project-browser",
    raw -> raw as? ProjectBrowserService);
  public static final PLAN_TOOL = ExtensionKey<PlanToolService>("host.plan-tool", raw -> raw as? PlanToolService);
  public static final VIEWPORT = ExtensionKey<ViewportHostService>("host.viewport",
    raw -> raw as? ViewportHostService);
  public static final INSPECTOR = ExtensionKey<InspectorHostService>("host.inspector",
    raw -> raw as? InspectorHostService);
  public static final TABS = ExtensionKey<DocumentTabsHostService>("host.document-tabs",
    raw -> raw as? DocumentTabsHostService);
  /** The host's catalog browser itself, to which workbenches add their sources. */
  public static final CATALOG = ExtensionKey<CatalogBrowser>("host.catalog", raw -> raw as? CatalogBrowser);
  /** Generic modal confirmation dialog requests contributed by workbenches. */
  public static final CONFIRMATION = ExtensionKey<ConfirmationDialogService>("host.confirmation-dialog",
    raw -> raw as? ConfirmationDialogService);
  /** Optional simulation/playback host driving transport chrome, frame sampling, and lifecycle jobs. */
  public static final PLAYBACK = ExtensionKey<SimulationPlaybackHost>("host.playback",
    raw -> raw as? SimulationPlaybackHost);
  /** Domain RPC service registry exposing typed domain `@:service` methods to desktop extensions. */
  public static final DOMAIN_SERVICES = ExtensionKey<DomainServicesHost>("host.domain-services",
    raw -> raw as? DomainServicesHost);
}
