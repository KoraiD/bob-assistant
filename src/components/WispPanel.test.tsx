import { render, screen, waitFor } from "@testing-library/react";
import userEvent from "@testing-library/user-event";
import { vi } from "vitest";
import type { WispSettings } from "../lib/wisp";
const invoke = vi.fn();
vi.mock("@tauri-apps/api/core", () => ({ invoke: (...a: unknown[]) => invoke(...a) }));
let shellChanged: () => void = () => {};
vi.mock("@tauri-apps/api/event", () => ({
  listen: async (_name: string, cb: (e: { payload: unknown }) => void) => {
    shellChanged = () => cb({ payload: null });
    return () => {};
  },
}));
import { WispPanel } from "./WispPanel";

let wisp: WispSettings;
beforeEach(() => {
  wisp = { enabled: false, voice_function: "dictate", hide_for_sharing: false, hide_when_paused: false, notify_tasks: false, hotkey: { key_code: 49, modifiers: ["control", "option"] }, positions: [{ display: "d1", x: 1, y: 2 }] };
  invoke.mockReset();
  invoke.mockImplementation(async (cmd: string, args?: Record<string, unknown>) => {
    switch (cmd) {
      case "wisp_get":
        return wisp;
      case "wisp_set":
        wisp = args!.settings as WispSettings;
        return wisp;
      case "wisp_reset_position":
        wisp = { ...wisp, positions: [] };
        return wisp;
      default:
        return undefined;
    }
  });
  (window as unknown as Record<string, unknown>).__TAURI_INTERNALS__ = {};
});
afterEach(() => {
  delete (window as unknown as Record<string, unknown>).__TAURI_INTERNALS__;
});

describe("WispPanel", () => {
  it("is off by default and shows only the switch", async () => {
    render(<WispPanel />);
    const toggle = await screen.findByRole("switch", { name: "Show the Wisp" });
    expect(toggle).toHaveAttribute("aria-checked", "false");
    expect(screen.queryByRole("radiogroup", { name: "The dictation key" })).not.toBeInTheDocument();
    expect(screen.getByText(/dictation shows the usual orb/)).toBeInTheDocument();
  });

  it("turns on, then shows the voice function and the privacy options", async () => {
    render(<WispPanel />);
    await userEvent.click(await screen.findByRole("switch", { name: "Show the Wisp" }));
    await waitFor(() => expect(invoke).toHaveBeenCalledWith("wisp_set", { settings: expect.objectContaining({ enabled: true }) }));
    expect(await screen.findByRole("radiogroup", { name: "The dictation key" })).toBeInTheDocument();
    await userEvent.click(screen.getByRole("radio", { name: "Edit selection" }));
    await waitFor(() => expect(wisp.voice_function).toBe("edit_selection"));
    expect(await screen.findByText(/instruction for the selected text/)).toBeInTheDocument();
    await userEvent.click(screen.getByRole("switch", { name: "Hide from screen sharing" }));
    await waitFor(() => expect(wisp.hide_for_sharing).toBe(true));
    await userEvent.click(screen.getByRole("switch", { name: "Hide while BOB is paused" }));
    await waitFor(() => expect(wisp.hide_when_paused).toBe(true));
    await userEvent.click(screen.getByRole("switch", { name: "Tell me when a task needs me or is done" }));
    await waitFor(() => expect(wisp.notify_tasks).toBe(true));
  });

  it("follows the close button on the ghost (the setting must not stay on)", async () => {
    wisp.enabled = true;
    render(<WispPanel />);
    const toggle = await screen.findByRole("switch", { name: "Show the Wisp" });
    expect(toggle).toHaveAttribute("aria-checked", "true");
    // The core turned the Wisp off because the user clicked × on the ghost, then announced the change.
    wisp = { ...wisp, enabled: false };
    shellChanged();
    await waitFor(() => expect(screen.getByRole("switch", { name: "Show the Wisp" })).toHaveAttribute("aria-checked", "false"));
    expect(screen.queryByRole("radiogroup", { name: "The dictation key" })).not.toBeInTheDocument();
  });

  it("resets the position", async () => {
    wisp.enabled = true;
    render(<WispPanel />);
    await userEvent.click(await screen.findByRole("button", { name: "Reset position" }));
    await waitFor(() => expect(wisp.positions).toEqual([]));
  });

  it("shows a refusal from the core", async () => {
    invoke.mockImplementation(async (cmd: string) => {
      if (cmd === "wisp_get") return wisp;
      throw "cannot save the settings: disk full";
    });
    render(<WispPanel />);
    await userEvent.click(await screen.findByRole("switch", { name: "Show the Wisp" }));
    expect(await screen.findByRole("alert")).toHaveTextContent("disk full");
  });
});
