import { useEffect, useRef, useState, type KeyboardEvent as ReactKeyboardEvent } from "react";
import { isTauri } from "../lib/appInfo";
import type { HotkeySetting } from "../lib/selection";
import { formatHotkey, hotkeyFromKeyboardEvent, SHORTCUT_GROUPS, shortcutGroup, shortcutsApi, type ShortcutEntry } from "../lib/shortcuts";
import { Button, Group, Row } from "./ui";

const muted = { color: "var(--text-muted)" } as const;
const same = (a: HotkeySetting | null, b: HotkeySetting | null) =>
  a === b || (!!a && !!b && a.key_code === b.key_code && a.modifiers.length === b.modifiers.length && a.modifiers.every((m) => b.modifiers.includes(m)));

/** Settings > Shortcuts: every BOB shortcut in one list. Rust validates and stores; this only records a key. */
export function ShortcutsCard() {
  const [entries, setEntries] = useState<ShortcutEntry[] | null>(null);
  const [recording, setRecording] = useState<string | null>(null);
  const [errors, setErrors] = useState<Record<string, string>>({});
  const list = useRef<HTMLDivElement>(null);

  useEffect(() => {
    if (!isTauri()) return;
    let alive = true;
    shortcutsApi
      .get()
      .then((e) => alive && setEntries(e))
      .catch(() => {});
    return () => {
      alive = false;
    };
  }, []);

  const apply = async (id: string, f: () => Promise<ShortcutEntry[]>) => {
    try {
      setEntries(await f());
      setErrors((x) => ({ ...x, [id]: "" }));
    } catch (e) {
      setErrors((x) => ({ ...x, [id]: String(e) }));
    }
  };

  // The recorder listens only while a row is in recording mode, only inside this window.
  useEffect(() => {
    if (!recording) return;
    const id = recording;
    const onKey = (e: KeyboardEvent) => {
      if (e.repeat) return;
      if (e.code === "Escape" && !e.metaKey && !e.ctrlKey && !e.altKey && !e.shiftKey) {
        e.preventDefault();
        e.stopPropagation();
        setRecording(null);
        return;
      }
      const hotkey = hotkeyFromKeyboardEvent(e);
      e.preventDefault();
      e.stopPropagation();
      if (!hotkey) return; // a modifier alone: keep waiting
      setRecording(null);
      void apply(id, () => shortcutsApi.set(id, hotkey));
    };
    window.addEventListener("keydown", onKey, true);
    return () => window.removeEventListener("keydown", onKey, true);
  }, [recording]);

  // Up and Down move between the rows' buttons of the same kind.
  const arrows = (e: ReactKeyboardEvent<HTMLElement>) => {
    const step = e.key === "ArrowDown" ? 1 : e.key === "ArrowUp" ? -1 : 0;
    if (step === 0) return;
    const el = e.target as HTMLElement;
    if (el.tagName !== "BUTTON") return;
    const peers = Array.from(list.current?.querySelectorAll<HTMLButtonElement>("button") ?? []).filter((b) => b.dataset.kind === el.dataset.kind && !b.disabled);
    const next = peers[peers.indexOf(el as HTMLButtonElement) + step];
    if (next) {
      e.preventDefault();
      next.focus();
    }
  };

  if (!entries) {
    return (
      <Group title="Shortcuts">
        <Row title={isTauri() ? "Loading..." : "Open the BOB app to change shortcuts."} />
      </Group>
    );
  }
  return (
    <div ref={list} onKeyDown={arrows} data-testid="shortcuts">
      {SHORTCUT_GROUPS.map((g, gi) => {
        const rows = entries.filter((e) => shortcutGroup(e) === g);
        if (rows.length === 0) return null;
        return (
          <Group
            key={g}
            title={gi === 0 ? "Shortcuts" : undefined}
            label={`${g} shortcuts`}
            footer={gi === 0 ? "Change records the next key you press in this window. Esc cancels. Ghost Text keys and the menu key need Command, Control or Option, except Tab, Esc and the function keys." : undefined}
          >
            <h3 className="mac-row-detail px-4 pt-2 font-medium">{g}</h3>
            {rows.map((e) => (
              <ShortcutRow
                key={e.id}
                entry={e}
                recording={recording === e.id}
                error={errors[e.id] ?? ""}
                onChange={() => {
                  setErrors((x) => ({ ...x, [e.id]: "" }));
                  setRecording(e.id);
                }}
                onCancel={() => setRecording(null)}
                onOff={() => void apply(e.id, () => shortcutsApi.set(e.id, null))}
                onOn={() => void apply(e.id, () => shortcutsApi.reset(e.id))}
                onReset={() => void apply(e.id, () => shortcutsApi.reset(e.id))}
              />
            ))}
          </Group>
        );
      })}
    </div>
  );
}

function ShortcutRow({
  entry,
  recording,
  error,
  onChange,
  onCancel,
  onOff,
  onOn,
  onReset,
}: {
  entry: ShortcutEntry;
  recording: boolean;
  error: string;
  onChange: () => void;
  onCancel: () => void;
  onOff: () => void;
  onOn: () => void;
  onReset: () => void;
}) {
  const off = entry.hotkey === null;
  const atDefault = same(entry.hotkey, entry.default);
  return (
    <div data-testid={`shortcut-${entry.id}`} role="group" aria-label={entry.label}>
      <Row title={entry.label}>
        {recording ? (
          <>
            <span role="status" style={muted}>
              Press the new shortcut…
            </span>
            <Button data-kind="cancel" onClick={onCancel}>
              Cancel
            </Button>
          </>
        ) : (
          <>
            <kbd aria-label={off ? "Off" : `Shortcut ${formatHotkey(entry.hotkey)}`}>{formatHotkey(entry.hotkey)}</kbd>
            {!entry.fixed && (
              <>
                <Button data-kind="change" aria-label={`Change ${entry.label}`} onClick={onChange}>
                  Change
                </Button>
                {off ? (
                  entry.default && (
                    <Button data-kind="toggle" aria-label={`Turn on ${entry.label}`} onClick={onOn}>
                      Turn on
                    </Button>
                  )
                ) : (
                  <Button data-kind="toggle" aria-label={`Turn off ${entry.label}`} onClick={onOff}>
                    Turn off
                  </Button>
                )}
                <Button data-kind="reset" aria-label={`Reset ${entry.label}`} disabled={atDefault || (!entry.default && off)} onClick={onReset}>
                  Reset
                </Button>
              </>
            )}
          </>
        )}
      </Row>
      {error && (
        <p role="alert" className="mac-row-detail px-4 pb-2" style={{ color: "var(--danger)" }}>
          {error}
        </p>
      )}
    </div>
  );
}
