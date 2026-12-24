// Standalone cross-platform contract shared by the macOS and Windows 11 native
// shells, the portable Engine/ runtime, the Rive .riv ambient asset, and the
// 5-layer context.sqlite database (including a future Rust saga-core crate).
//
// Intentionally imports nothing from Engine/overlay.ts or platform SDKs so it
// compiles cleanly in isolation and stays zero-dependency.

export const CONTEXT_SCHEMA_VERSION = 1 as const;
export const CONTEXT_DB_FILENAME = "context.sqlite" as const;
export const RIVE_NOTCH_STATE_MACHINE = "SagaNotch" as const;

export const CONTEXT_SCHEMA_LAYERS = [
  "l0_ram_ring",
  "l1_fts_prefetch",
  "l2_snapshots",
  "l3_wiki_pages",
  "l4_chronicles_promises",
] as const;

export type ContextSchemaLayer = (typeof CONTEXT_SCHEMA_LAYERS)[number];

/** Ambient chrome geometry across macOS and Windows 11 shells. */
export type NotchSurfaceMode =
  | "mac-notch"
  | "mac-island"
  | "win-top-lip"
  | "win-bottom-pill";

/** Single shared Rive .riv state-machine mode input. */
export type NotchMotionMode = "idle" | "listening" | "thinking" | "confirm";

/** Inputs driving the single shared Rive .riv state machine on Mac & Windows. */
export interface NotchMotionInputs {
  readonly mode: NotchMotionMode;
  /** Normalized microphone energy in [0, 1]. Zero when mode is "idle". */
  readonly audioLevel: number;
  readonly screenOn: boolean;
  readonly invisibleOnShare: boolean;
}

export const RIVE_NOTCH_INPUT_NAMES = {
  mode: "mode",
  audioLevel: "audioLevel",
  screenOn: "screenOn",
  invisibleOnShare: "invisibleOnShare",
} as const;

/** Enforce invariant bounds before sending motion inputs to native renderers. */
export function normalizeNotchMotionInputs(inputs: NotchMotionInputs): NotchMotionInputs {
  const clamped = Number.isFinite(inputs.audioLevel)
    ? Math.max(0, Math.min(1, inputs.audioLevel))
    : 0;
  return {
    mode: inputs.mode,
    audioLevel: inputs.mode === "idle" ? 0 : clamped,
    screenOn: inputs.screenOn,
    invisibleOnShare: inputs.invisibleOnShare,
  };
}

export type PlatformOS = "macos" | "windows";
export type CaptureBackend = "screencapturekit" | "windows-graphics-capture" | "none";
export type AccessibilityBackend = "ax-ui-element" | "ui-automation" | "none";
export type OverlayBackend = "ns-panel" | "win32-layered-window" | "none";
export type GlassMaterialBackend =
  | "ns-visual-effect-hud"
  | "desktop-acrylic"
  | "mica"
  | "solid-fallback";
export type ExcludeFromCaptureBackend =
  | "nswindow-sharing-none"
  | "wda-exclude-from-capture"
  | "unsupported";

/** Declared once per shell launch so Engine/ can adapt without OS branching. */
export interface PlatformCapabilities {
  readonly os: PlatformOS;
  readonly surface: NotchSurfaceMode;
  readonly capture: CaptureBackend;
  readonly accessibility: AccessibilityBackend;
  readonly overlay: OverlayBackend;
  readonly glassMaterial: GlassMaterialBackend;
  readonly excludeFromCapture: ExcludeFromCaptureBackend;
  readonly supportsExcludeFromCapture: boolean;
  readonly riveRenderer?: "metal" | "directx" | "native-fallback";
  readonly supportsHardwareNotch?: boolean;
}

// ---------------------------------------------------------------------------
// Portable 5-layer context.sqlite row interfaces (v1)
// Mirrors Swift ContextStore and the future Rust saga-core crate column-for-column.
// ---------------------------------------------------------------------------

/** Row in `snapshots` (L2 verbatim store, deduplicated in place by content_hash). */
export interface SnapshotRow {
  readonly id: string;
  readonly app_bundle: string;
  readonly app_name: string;
  readonly window_title: string;
  readonly url_or_path: string;
  readonly focused_name: string;
  readonly focused_role: string;
  readonly focused_path: string;
  readonly content_hash: string;
  readonly body: string;
  /** Unix epoch seconds at first capture (preserved across deduplicated hits). */
  readonly captured_at: number;
  /** Unix epoch seconds of most recent observation. */
  readonly last_seen_at: number;
}

/** Row in `wiki_pages` (L3 local Markdown entity/topic wiki). */
export interface WikiPageRow {
  readonly slug: string;
  readonly kind: string;
  readonly title: string;
  readonly summary_md: string;
  /** JSON-encoded string[] stored in SQLite TEXT column. */
  readonly aliases: string;
  /** JSON-encoded string[] of SnapshotRow.id citations. */
  readonly cited_snapshot_ids: string;
  /** Unix epoch seconds. */
  readonly updated_at: number;
}

export type ChronicleLevel = "hour" | "day" | "week" | "month" | "session";

/** Row in `chronicles` (L4 periodic rollups keyed by (level, period_key)). */
export interface ChronicleRow {
  readonly level: ChronicleLevel;
  readonly period_key: string;
  readonly summary: string;
  /** JSON-encoded string[] of SnapshotRow.id citations. */
  readonly cited_snapshot_ids: string;
  /** Unix epoch seconds. */
  readonly updated_at: number;
}

export type PromiseStatus = "open" | "done" | "cancelled" | "snoozed";

/** Row in `promises` (L4 tracked commitments linked to one snapshot citation). */
export interface PromiseRow {
  readonly id: string;
  readonly subject: string;
  readonly summary: string;
  readonly status: PromiseStatus;
  readonly cited_snapshot_id: string;
  /** Unix epoch seconds. */
  readonly updated_at: number;
}

// ---------------------------------------------------------------------------
// Structural overlay payload (decoupled from Engine/overlay.ts Zod definitions)
// ---------------------------------------------------------------------------

export type OverlayPrimitiveKind =
  | "bubble"
  | "spotlight"
  | "callout"
  | "arrow"
  | "highlight"
  | "checklist"
  | "sticky"
  | "sketch"
  | "point";

export interface OverlayPrimitivePayload {
  readonly id: string;
  readonly kind: OverlayPrimitiveKind;
  readonly [key: string]: unknown;
}

/** Minimal structural shape satisfied by parsed OverlayScene JSON objects. */
export interface OverlayScenePayload {
  readonly sceneId?: string;
  readonly version?: number;
  readonly primitives: readonly OverlayPrimitivePayload[];
}

export interface OverlayBubbleUpdatePayload {
  readonly id: string;
  readonly text: string;
  readonly sourceText?: string;
}

export interface PrefetchedContextPayload {
  readonly promptBlock: string;
  readonly tokenEstimate: number;
  readonly citedSnapshotIDs: readonly string[];
  readonly elapsedMs: number;
}

// ---------------------------------------------------------------------------
// IPC events exchanged between portable Engine/ and the native shell
// ---------------------------------------------------------------------------

export interface OverlayRenderEvent {
  readonly type: "overlay.render";
  readonly scene: OverlayScenePayload;
  readonly targetWindowId?: string;
  readonly invisibleOnShare?: boolean;
}

export interface OverlayUpdateEvent {
  readonly type: "overlay.update";
  readonly bubble?: OverlayBubbleUpdatePayload;
  readonly scenePatch?: Partial<OverlayScenePayload>;
}

export interface OverlayClearEvent {
  readonly type: "overlay.clear";
  /** Omit to clear every active overlay primitive. */
  readonly id?: string;
}

export interface NotchMotionEvent {
  readonly type: "notch.motion";
  readonly inputs: NotchMotionInputs;
}

export interface SnapshotReadRequestEvent {
  readonly type: "context.snapshot.read";
  readonly requestId: string;
  readonly snapshotId: string;
}

export type EngineToShellEvent =
  | OverlayRenderEvent
  | OverlayUpdateEvent
  | OverlayClearEvent
  | NotchMotionEvent
  | SnapshotReadRequestEvent;

export interface ContextPrefetchEvent {
  readonly type: "context.prefetch";
  readonly payload: PrefetchedContextPayload;
}

export type SnapshotReadError = "not_found" | "blocked_privacy" | "unavailable";

export interface SnapshotReadResultEvent {
  readonly type: "context.snapshot.result";
  readonly requestId: string;
  readonly found: boolean;
  readonly snapshot?: SnapshotRow;
  readonly error?: SnapshotReadError;
}

export interface PlatformCapabilitiesEvent {
  readonly type: "platform.capabilities";
  readonly capabilities: PlatformCapabilities;
}

export interface ChecklistToggleEvent {
  readonly type: "overlay.checklist.toggle";
  readonly primitiveId: string;
  readonly itemId: string;
  readonly done: boolean;
}

export type ShellToEngineEvent =
  | ContextPrefetchEvent
  | SnapshotReadResultEvent
  | PlatformCapabilitiesEvent
  | ChecklistToggleEvent;

export type PlatformIpcEvent = EngineToShellEvent | ShellToEngineEvent;
