import { invoke } from "@tauri-apps/api/core";
import type { HotkeySetting } from "./selection";

// Mirrors src-tauri/src/shortcuts.rs. Rust validates and stores; this file only shows and records keys.
export interface ShortcutEntry {
  /** "ghost.accept_word", "selection.menu", "dictation.hold", "action.<n>" or "fixed.<name>". */
  id: string;
  label: string;
  group: string;
  hotkey: HotkeySetting | null;
  /** What "Reset" restores. Null when the shortcut is off by default. */
  default: HotkeySetting | null;
  /** Shown, not editable. */
  fixed: boolean;
}

export const shortcutsApi = {
  get: () => invoke<ShortcutEntry[]>("shortcuts_get"),
  set: (id: string, hotkey: HotkeySetting | null) => invoke<ShortcutEntry[]>("shortcuts_set", { id, hotkey }),
  reset: (id: string) => invoke<ShortcutEntry[]>("shortcuts_reset", { id }),
};

/** The shortcut shown when the app is not running (browser preview). */
export const PREVIEW_SHORTCUTS: Record<string, HotkeySetting> = {
  "ghost.accept_word": { key_code: 48, modifiers: [] },
  "selection.menu": { key_code: 38, modifiers: ["cmd", "shift"] },
  "dictation.hold": { key_code: 49, modifiers: ["option"] },
};

/** macOS virtual key code per `KeyboardEvent.code` (physical key, the same on every layout), with its label. */
const KEYS: Record<string, { code: number; name: string }> = {
  KeyA: { code: 0, name: "A" }, KeyS: { code: 1, name: "S" }, KeyD: { code: 2, name: "D" }, KeyF: { code: 3, name: "F" },
  KeyH: { code: 4, name: "H" }, KeyG: { code: 5, name: "G" }, KeyZ: { code: 6, name: "Z" }, KeyX: { code: 7, name: "X" },
  KeyC: { code: 8, name: "C" }, KeyV: { code: 9, name: "V" }, KeyB: { code: 11, name: "B" }, KeyQ: { code: 12, name: "Q" },
  KeyW: { code: 13, name: "W" }, KeyE: { code: 14, name: "E" }, KeyR: { code: 15, name: "R" }, KeyY: { code: 16, name: "Y" },
  KeyT: { code: 17, name: "T" }, Digit1: { code: 18, name: "1" }, Digit2: { code: 19, name: "2" }, Digit3: { code: 20, name: "3" },
  Digit4: { code: 21, name: "4" }, Digit6: { code: 22, name: "6" }, Digit5: { code: 23, name: "5" }, Equal: { code: 24, name: "=" },
  Digit9: { code: 25, name: "9" }, Digit7: { code: 26, name: "7" }, Minus: { code: 27, name: "-" }, Digit8: { code: 28, name: "8" },
  Digit0: { code: 29, name: "0" }, BracketRight: { code: 30, name: "]" }, KeyO: { code: 31, name: "O" }, KeyU: { code: 32, name: "U" },
  BracketLeft: { code: 33, name: "[" }, KeyI: { code: 34, name: "I" }, KeyP: { code: 35, name: "P" }, Enter: { code: 36, name: "⏎" },
  KeyL: { code: 37, name: "L" }, KeyJ: { code: 38, name: "J" }, Quote: { code: 39, name: "'" }, KeyK: { code: 40, name: "K" },
  Semicolon: { code: 41, name: ";" }, Backslash: { code: 42, name: "\\" }, Comma: { code: 43, name: "," }, Slash: { code: 44, name: "/" },
  KeyN: { code: 45, name: "N" }, KeyM: { code: 46, name: "M" }, Period: { code: 47, name: "." }, Tab: { code: 48, name: "⇥" },
  Space: { code: 49, name: "Space" }, Backquote: { code: 50, name: "`" }, Backspace: { code: 51, name: "⌫" }, Escape: { code: 53, name: "⎋" },
  F5: { code: 96, name: "F5" }, F6: { code: 97, name: "F6" }, F7: { code: 98, name: "F7" }, F3: { code: 99, name: "F3" },
  F8: { code: 100, name: "F8" }, F9: { code: 101, name: "F9" }, F11: { code: 103, name: "F11" }, F13: { code: 105, name: "F13" },
  F16: { code: 106, name: "F16" }, F14: { code: 107, name: "F14" }, F10: { code: 109, name: "F10" }, F12: { code: 111, name: "F12" },
  F15: { code: 113, name: "F15" }, F4: { code: 118, name: "F4" }, F2: { code: 120, name: "F2" }, F1: { code: 122, name: "F1" },
  F17: { code: 64, name: "F17" }, F18: { code: 79, name: "F18" }, F19: { code: 80, name: "F19" }, F20: { code: 90, name: "F20" },
  ArrowLeft: { code: 123, name: "←" }, ArrowRight: { code: 124, name: "→" }, ArrowDown: { code: 125, name: "↓" }, ArrowUp: { code: 126, name: "↑" },
};
const CODE_NAMES = new Map(Object.values(KEYS).map((k) => [k.code, k.name]));
const MODIFIER_CODES = new Set(["MetaLeft", "MetaRight", "ShiftLeft", "ShiftRight", "AltLeft", "AltRight", "ControlLeft", "ControlRight", "CapsLock", "Fn"]);

/** Modifier symbols in the order the existing labels use: ⌃ ⌘ ⌥ ⇧. */
const MODIFIER_ORDER: [string[], string][] = [
  [["control", "ctrl"], "⌃"],
  [["cmd", "command"], "⌘"],
  [["option", "alt"], "⌥"],
  [["shift"], "⇧"],
];

/** "⌘⇧J", "⌥Space", "⇥", "⇧⇥", "⎋"; "Off" for no shortcut. */
export function formatHotkey(h: HotkeySetting | null | undefined): string {
  if (!h) return "Off";
  const mods = h.modifiers.map((m) => m.toLowerCase());
  const symbols = MODIFIER_ORDER.filter(([names]) => names.some((n) => mods.includes(n))).map(([, s]) => s);
  return `${symbols.join("")}${CODE_NAMES.get(h.key_code) ?? `Key ${h.key_code}`}`;
}

/** The hotkey a keydown stands for, or null for a modifier alone or a key BOB has no code for. */
export function hotkeyFromKeyboardEvent(e: Pick<KeyboardEvent, "code" | "metaKey" | "shiftKey" | "altKey" | "ctrlKey">): HotkeySetting | null {
  if (MODIFIER_CODES.has(e.code)) return null;
  const key = KEYS[e.code];
  if (!key) return null;
  const modifiers: string[] = [];
  if (e.metaKey) modifiers.push("cmd");
  if (e.shiftKey) modifiers.push("shift");
  if (e.altKey) modifiers.push("option");
  if (e.ctrlKey) modifiers.push("control");
  return { key_code: key.code, modifiers };
}

/** Rows of the Shortcuts list, grouped for display. Custom actions get their own group. */
export const SHORTCUT_GROUPS = ["Ghost Text", "Selection Actions", "Voice Dictation", "Wisp", "Custom actions", "General"] as const;
export function shortcutGroup(e: ShortcutEntry): (typeof SHORTCUT_GROUPS)[number] {
  if (e.id.startsWith("action.")) return "Custom actions";
  return (SHORTCUT_GROUPS as readonly string[]).includes(e.group) ? (e.group as (typeof SHORTCUT_GROUPS)[number]) : "General";
}

/** What an Overview row says about how to use a capability, from the saved shortcuts. */
export function howText(id: "ghost" | "selection" | "dictation", entries: ShortcutEntry[] | null): string {
  const find = (key: string) => entries?.find((e) => e.id === key)?.hotkey ?? (entries ? null : PREVIEW_SHORTCUTS[key]);
  if (id === "ghost") {
    const h = find("ghost.accept_word");
    return h ? `Pause, then ${formatHotkey(h)}` : "Shortcut off";
  }
  if (id === "selection") {
    const h = find("selection.menu");
    return h ? `Select, then ${formatHotkey(h)}` : "Shortcut off";
  }
  const h = find("dictation.hold");
  return h ? `Hold ${formatHotkey(h)}` : "Shortcut off";
}
