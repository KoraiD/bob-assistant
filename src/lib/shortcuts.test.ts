import { formatHotkey, hotkeyFromKeyboardEvent, howText, shortcutGroup, type ShortcutEntry } from "./shortcuts";

const ev = (code: string, mods: Partial<{ metaKey: boolean; shiftKey: boolean; altKey: boolean; ctrlKey: boolean }> = {}) => ({
  code,
  metaKey: false,
  shiftKey: false,
  altKey: false,
  ctrlKey: false,
  ...mods,
});

describe("formatHotkey", () => {
  it.each([
    [{ key_code: 38, modifiers: ["cmd", "shift"] }, "⌘⇧J"],
    [{ key_code: 49, modifiers: ["option"] }, "⌥Space"],
    [{ key_code: 49, modifiers: ["control", "option"] }, "⌃⌥Space"],
    [{ key_code: 48, modifiers: [] }, "⇥"],
    [{ key_code: 48, modifiers: ["shift"] }, "⇧⇥"],
    [{ key_code: 53, modifiers: [] }, "⎋"],
    [{ key_code: 36, modifiers: [] }, "⏎"],
    [{ key_code: 122, modifiers: [] }, "F1"],
    [{ key_code: 90, modifiers: ["Command", "Alt"] }, "⌘⌥F20"],
    [{ key_code: 2, modifiers: ["control", "option"] }, "⌃⌥D"],
    [{ key_code: 999, modifiers: [] }, "Key 999"],
  ])("%j is %s", (h, label) => expect(formatHotkey(h)).toBe(label));
  it("says Off for no shortcut", () => {
    expect(formatHotkey(null)).toBe("Off");
    expect(formatHotkey(undefined)).toBe("Off");
  });
});

describe("hotkeyFromKeyboardEvent", () => {
  it.each([
    ["KeyJ", { metaKey: true, shiftKey: true }, { key_code: 38, modifiers: ["cmd", "shift"] }],
    ["Space", { altKey: true }, { key_code: 49, modifiers: ["option"] }],
    ["Tab", {}, { key_code: 48, modifiers: [] }],
    ["Tab", { shiftKey: true }, { key_code: 48, modifiers: ["shift"] }],
    ["Digit1", { ctrlKey: true, altKey: true }, { key_code: 18, modifiers: ["option", "control"] }],
    ["Digit5", {}, { key_code: 23, modifiers: [] }],
    ["Escape", {}, { key_code: 53, modifiers: [] }],
    ["F20", {}, { key_code: 90, modifiers: [] }],
    ["ArrowUp", {}, { key_code: 126, modifiers: [] }],
  ])("%s with %j", (code, mods, want) => expect(hotkeyFromKeyboardEvent(ev(code, mods))).toEqual(want));
  it.each(["MetaLeft", "ShiftRight", "AltLeft", "ControlLeft", "CapsLock", "Unidentified"])("ignores %s", (code) =>
    expect(hotkeyFromKeyboardEvent(ev(code, { metaKey: true }))).toBeNull(),
  );
});

describe("howText and shortcutGroup", () => {
  const entry = (id: string, hotkey: ShortcutEntry["hotkey"], group = "Ghost Text"): ShortcutEntry => ({ id, label: id, group, hotkey, default: hotkey, fixed: false });
  it("builds the Overview text from the saved shortcuts", () => {
    const list = [entry("ghost.accept_word", { key_code: 48, modifiers: [] }), entry("selection.menu", { key_code: 14, modifiers: ["cmd", "shift"] }), entry("dictation.hold", null)];
    expect(howText("ghost", list)).toBe("Pause, then ⇥");
    expect(howText("selection", list)).toBe("Select, then ⌘⇧E");
    expect(howText("dictation", list)).toBe("Shortcut off");
  });
  it("uses the defaults only outside the app", () => {
    expect(howText("dictation", null)).toBe("Hold ⌥Space");
    expect(howText("selection", null)).toBe("Select, then ⌘⇧J");
  });
  it("puts custom actions and unknown groups in their own groups", () => {
    expect(shortcutGroup(entry("action.0", null, "Selection Actions"))).toBe("Custom actions");
    expect(shortcutGroup(entry("fixed.quit", null, "General"))).toBe("General");
    expect(shortcutGroup(entry("dictation.hold", null, "Voice Dictation"))).toBe("Voice Dictation");
  });
});
