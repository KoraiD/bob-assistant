import { invoke } from "@tauri-apps/api/core";
// Mirrors src-tauri/src/update_check.rs.
export type UpdateStatus =
  | { state: "up_to_date"; current: string }
  | { state: "available"; version: string; url: string; prerelease: boolean };
export interface UpdateReport {
  /** Unix seconds. */
  at: number;
  status: UpdateStatus | null;
  error: string | null;
}
export const updatesApi = {
  check: () => invoke<UpdateStatus>("update_check"),
  last: () => invoke<UpdateReport | null>("update_last"),
  open: (url: string) => invoke<void>("update_open", { url }),
};
/** The plain result line under the button. */
export function updateLabel(s: UpdateStatus): string {
  return s.state === "up_to_date"
    ? `BOB ${s.current} is up to date.`
    : `Version ${s.version}${s.prerelease ? " (beta)" : ""} is available.`;
}
