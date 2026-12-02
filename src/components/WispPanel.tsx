import { useCallback, useEffect, useState } from "react";
import { isTauri } from "../lib/appInfo";
import { SHELL_EVENT } from "../lib/general";
import { useTauriEvent } from "../lib/useTauriEvent";
import { VOICE_FUNCTIONS, wispApi, type WispSettings } from "../lib/wisp";
import { Button, Group, Row, Segmented, Toggle } from "./ui";

const muted = { color: "var(--text-muted)" } as const;

/** The Wisp page (spec floating-assistant): turn it on, choose what the dictation key does, privacy options. */
export function WispPanel({ go }: { go?: (panel: "brains" | "settings") => void }) {
  const [wisp, setWisp] = useState<WispSettings | null>(null);
  const [error, setError] = useState<string | null>(null);
  const refresh = useCallback(() => {
    if (isTauri()) wispApi.get().then(setWisp).catch((e) => setError(String(e)));
  }, []);
  useEffect(refresh, [refresh]);
  // The close button on the ghost turns the Wisp off from outside this page: follow it.
  useTauriEvent(SHELL_EVENT, refresh);
  if (!wisp) {
    return (
      <div className="space-y-6">
        <Group title="Wisp">
          <Row title={isTauri() ? "Loading..." : "Open the BOB app to change the Wisp."} />
        </Group>
      </div>
    );
  }
  const save = async (next: WispSettings) => {
    setError(null);
    try {
      setWisp(await wispApi.set(next));
    } catch (e) {
      setError(String(e));
    }
  };
  const voice = VOICE_FUNCTIONS.find((v) => v.id === wisp.voice_function);
  return (
    <div className="space-y-6">
      <Group
        title="Wisp"
        footer={
          <>
            A small ghost that floats above your apps. Click it, or press its shortcut, for quick switches, and a field to ask BOB about what you are
            looking at. While it is on, it shows dictation in place of the orb.
            {error && (
              <span role="alert" className="mt-1 block" style={{ color: "var(--danger)" }}>
                {error}
              </span>
            )}
          </>
        }
      >
        <Row title="Show the Wisp" detail={wisp.enabled ? "On: the ghost is on your screen. Hover over it and click × to turn it off." : "Off: no ghost, and dictation shows the usual orb."}>
          <Toggle label="Show the Wisp" on={wisp.enabled} onChange={(v) => void save({ ...wisp, enabled: v })} />
        </Row>
      </Group>
      {wisp.enabled && (
        <>
          <Group title="Dictation key" footer="With the Wisp on, the key you hold to dictate does what you pick here. Change the key itself in Settings > Shortcuts.">
            <Row title="When I press it" detail={voice?.detail}>
              <Segmented
                label="The dictation key"
                value={wisp.voice_function}
                options={VOICE_FUNCTIONS.map((v) => ({ id: v.id, label: v.label }))}
                onChange={(id) => void save({ ...wisp, voice_function: id })}
              />
            </Row>
          </Group>
          <Group title="Ghost">
            <Row title="Hide from screen sharing and recordings" detail="The ghost and its panel do not appear in screenshots, recordings or shared screens.">
              <Toggle label="Hide from screen sharing" on={wisp.hide_for_sharing} onChange={(v) => void save({ ...wisp, hide_for_sharing: v })} />
            </Row>
            <Row title="Hide while BOB is paused" detail="The ghost comes back when you resume BOB.">
              <Toggle label="Hide while BOB is paused" on={wisp.hide_when_paused} onChange={(v) => void save({ ...wisp, hide_when_paused: v })} />
            </Row>
            <Row title="Reset its position" detail="Puts the ghost back at the bottom right of your main display.">
              <Button onClick={() => void wispApi.resetPosition().then(setWisp).catch((e) => setError(String(e)))}>Reset position</Button>
            </Row>
          </Group>
          <Group title="Tasks">
            <Row title="Notify me when I am not looking" detail="A macOS notification with fixed text (never the content of the task) when a task needs your answer or is done while the panel is closed. Tasks and watches run from the Tasks tab of the panel and need tools switched on for the brain in Brains.">
              <Toggle label="Tell me when a task needs me or is done" on={wisp.notify_tasks} onChange={(v) => void save({ ...wisp, notify_tasks: v })} />
            </Row>
          </Group>
          <Group title="Asking BOB">
            <Row title="Which brain answers" detail="The brain you chose for Selection Actions. Answers from a cloud brain are labeled in the panel.">
              {go && <Button onClick={() => go("brains")}>Open Brains</Button>}
            </Row>
            <Row title="What it can see" detail={<span style={muted}>Only what you attach to a question: the selected text, the text around the cursor, the window title and text recognized on your screen. Screen text is off every time and, for a cloud brain, needs your permission in Brains.</span>} />
            <Row title="What it can do" detail={<span style={muted}>Write an answer. It never clicks, types or opens anything: you press Insert or Copy.</span>} />
          </Group>
        </>
      )}
    </div>
  );
}
