import { act, fireEvent, render, screen, within } from "@testing-library/react";
import userEvent from "@testing-library/user-event";
import { vi } from "vitest";
import type { ShortcutEntry } from "../lib/shortcuts";

const invoke = vi.fn();
vi.mock("@tauri-apps/api/core", () => ({ invoke: (...a: unknown[]) => invoke(...a) }));
import { ShortcutsCard } from "./ShortcutsCard";

const e = (id: string, label: string, group: string, hotkey: ShortcutEntry["hotkey"], def: ShortcutEntry["default"], fixed = false): ShortcutEntry => ({ id, label, group, hotkey, default: def, fixed });
const TAB = { key_code: 48, modifiers: [] };
const SHIFT_TAB = { key_code: 48, modifiers: ["shift"] };
const ESC = { key_code: 53, modifiers: [] };
const MENU = { key_code: 38, modifiers: ["cmd", "shift"] };
const HOLD = { key_code: 49, modifiers: ["option"] };
let list: ShortcutEntry[];
let refusal: string | null;

beforeEach(() => {
  refusal = null;
  list = [
    e("ghost.accept_word", "Accept next word", "Ghost Text", TAB, TAB),
    e("ghost.accept_all", "Accept whole suggestion", "Ghost Text", SHIFT_TAB, SHIFT_TAB),
    e("ghost.dismiss", "Dismiss suggestion", "Ghost Text", ESC, ESC),
    e("selection.menu", "Open the actions menu", "Selection Actions", MENU, MENU),
    e("action.0", "Reply politely", "Selection Actions", null, null),
    e("dictation.hold", "Hold to dictate", "Voice Dictation", HOLD, HOLD),
    e("fixed.menu_choose", "Menu: choose", "Selection Actions", { key_code: 36, modifiers: [] }, { key_code: 36, modifiers: [] }, true),
    e("fixed.quit", "Quit BOB", "General", { key_code: 12, modifiers: ["cmd"] }, { key_code: 12, modifiers: ["cmd"] }, true),
  ];
  invoke.mockReset();
  invoke.mockImplementation(async (cmd: string, args?: Record<string, unknown>) => {
    if (cmd === "shortcuts_get") return list;
    if (cmd === "shortcuts_set") {
      if (refusal) throw refusal;
      list = list.map((x) => (x.id === args!.id ? { ...x, hotkey: args!.hotkey as ShortcutEntry["hotkey"] } : x));
      return list;
    }
    if (cmd === "shortcuts_reset") {
      list = list.map((x) => (x.id === args!.id ? { ...x, hotkey: x.default } : x));
      return list;
    }
    return undefined;
  });
  (window as unknown as Record<string, unknown>).__TAURI_INTERNALS__ = {};
});
afterEach(() => {
  delete (window as unknown as Record<string, unknown>).__TAURI_INTERNALS__;
});

const row = (id: string) => screen.getByTestId(`shortcut-${id}`);
const keydown = (code: string, init: KeyboardEventInit = {}) => act(() => void fireEvent.keyDown(window, { code, ...init }));

describe("ShortcutsCard", () => {
  it("lists every shortcut by area, with fixed ones read-only", async () => {
    render(<ShortcutsCard />);
    await screen.findByText("Accept next word");
    for (const g of ["Ghost Text", "Selection Actions", "Voice Dictation", "Custom actions", "General"]) {
      expect(screen.getByRole("heading", { name: g })).toBeInTheDocument();
    }
    expect(within(row("ghost.accept_all")).getByText("⇧⇥")).toBeInTheDocument();
    expect(within(row("selection.menu")).getByText("⌘⇧J")).toBeInTheDocument();
    expect(within(row("action.0")).getByText("Off")).toBeInTheDocument();
    expect(within(row("fixed.quit")).getByText("⌘Q")).toBeInTheDocument();
    expect(within(row("fixed.quit")).queryByRole("button")).toBeNull();
    expect(within(row("fixed.menu_choose")).queryByRole("button")).toBeNull();
  });

  it("records the next key and saves it through Rust", async () => {
    const user = userEvent.setup();
    render(<ShortcutsCard />);
    await user.click(await screen.findByRole("button", { name: "Change Open the actions menu" }));
    expect(screen.getByRole("status")).toHaveTextContent("Press the new shortcut");
    keydown("ShiftLeft", { shiftKey: true });
    expect(invoke).not.toHaveBeenCalledWith("shortcuts_set", expect.anything());
    keydown("KeyE", { metaKey: true, shiftKey: true });
    expect(await within(row("selection.menu")).findByText("⌘⇧E")).toBeInTheDocument();
    expect(invoke).toHaveBeenCalledWith("shortcuts_set", { id: "selection.menu", hotkey: { key_code: 14, modifiers: ["cmd", "shift"] } });
  });

  it("listens only while a row is recording", async () => {
    const user = userEvent.setup();
    render(<ShortcutsCard />);
    await screen.findByText("Accept next word");
    keydown("KeyE", { metaKey: true });
    expect(invoke).not.toHaveBeenCalledWith("shortcuts_set", expect.anything());
    await user.click(screen.getByRole("button", { name: "Change Hold to dictate" }));
    keydown("Escape");
    expect(screen.queryByRole("status")).toBeNull();
    keydown("KeyE", { metaKey: true });
    expect(invoke).not.toHaveBeenCalledWith("shortcuts_set", expect.anything());
  });

  it("shows Rust's refusal under the row and keeps the old key", async () => {
    const user = userEvent.setup();
    refusal = 'Already used by "Hold to dictate". Change or turn off that shortcut first.';
    render(<ShortcutsCard />);
    await user.click(await screen.findByRole("button", { name: "Change Open the actions menu" }));
    keydown("Space", { altKey: true });
    expect(await within(row("selection.menu")).findByRole("alert")).toHaveTextContent("Already used by");
    expect(within(row("selection.menu")).getByText("⌘⇧J")).toBeInTheDocument();
  });

  it("turns a shortcut off, turns it on again (default) and resets", async () => {
    const user = userEvent.setup();
    render(<ShortcutsCard />);
    await user.click(await screen.findByRole("button", { name: "Turn off Hold to dictate" }));
    expect(invoke).toHaveBeenCalledWith("shortcuts_set", { id: "dictation.hold", hotkey: null });
    expect(await within(row("dictation.hold")).findByText("Off")).toBeInTheDocument();
    await user.click(screen.getByRole("button", { name: "Turn on Hold to dictate" }));
    expect(await within(row("dictation.hold")).findByText("⌥Space")).toBeInTheDocument();
    expect(invoke).toHaveBeenCalledWith("shortcuts_reset", { id: "dictation.hold" });
    // Reset is only enabled when the value differs from the default.
    expect(screen.getByRole("button", { name: "Reset Hold to dictate" })).toBeDisabled();
    await user.click(screen.getByRole("button", { name: "Change Hold to dictate" }));
    keydown("KeyD", { ctrlKey: true, altKey: true });
    await within(row("dictation.hold")).findByText("⌃⌥D");
    await user.click(screen.getByRole("button", { name: "Reset Hold to dictate" }));
    expect(await within(row("dictation.hold")).findByText("⌥Space")).toBeInTheDocument();
  });

  it("has no Turn on for a custom action that is off by default", async () => {
    render(<ShortcutsCard />);
    await screen.findByText("Reply politely");
    expect(screen.queryByRole("button", { name: "Turn on Reply politely" })).toBeNull();
    expect(screen.getByRole("button", { name: "Reset Reply politely" })).toBeDisabled();
  });

  it("moves between rows with the arrow keys", async () => {
    const user = userEvent.setup();
    render(<ShortcutsCard />);
    const first = await screen.findByRole("button", { name: "Change Accept next word" });
    first.focus();
    await user.keyboard("{ArrowDown}");
    expect(screen.getByRole("button", { name: "Change Accept whole suggestion" })).toHaveFocus();
    await user.keyboard("{ArrowUp}");
    expect(first).toHaveFocus();
  });
});
