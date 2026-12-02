import { invoke } from "@tauri-apps/api/core";
import type { HotkeySetting } from "./selection";

// Mirrors src-tauri/src/wisp.rs.
export type VoiceFunction = "dictate" | "edit_selection" | "ask";
export interface WispPosition {
  display: string;
  x: number;
  y: number;
}
export interface WispSettings {
  enabled: boolean;
  voice_function: VoiceFunction;
  hide_for_sharing: boolean;
  hide_when_paused: boolean;
  notify_tasks: boolean;
  hotkey: HotkeySetting | null;
  positions: WispPosition[];
}

export const wispApi = {
  get: () => invoke<WispSettings>("wisp_get"),
  set: (settings: WispSettings) => invoke<WispSettings>("wisp_set", { settings }),
  resetPosition: () => invoke<WispSettings>("wisp_reset_position"),
};

/** What the dictation key does for each voice function, in the Wisp's words. */
export const VOICE_FUNCTIONS: { id: VoiceFunction; label: string; detail: string }[] = [
  { id: "dictate", label: "Dictate", detail: "The dictation key types what you say at the cursor." },
  { id: "edit_selection", label: "Edit selection", detail: "The dictation key turns what you say into an instruction for the selected text." },
  { id: "ask", label: "Ask BOB", detail: "The dictation key asks BOB what you say. The answer appears in the Wisp's panel; nothing is typed." },
];
