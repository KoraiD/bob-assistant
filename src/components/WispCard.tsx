import { useEffect, useState } from "react";
import { isTauri } from "../lib/appInfo";
import { VOICE_FUNCTIONS, wispApi, type WispSettings } from "../lib/wisp";
import { Button, Group, Row, Segmented, Toggle } from "./ui";

/** Settings > Wisp: the optional floating assistant (spec floating-assistant). Off by default. */
export function WispCard() {
  const [wisp, setWisp] = useState<WispSettings | null>(null);
  const [error, setError] = useState<string | null>(null);
  useEffect(() => {
    if (!isTauri()) return;
    wispApi.get().then(setWisp).catch((e) => setError(String(e)));
  }, []);
  if (!wisp) {
    return (
      <Group title="Wisp">
        <Row title={isTauri() ? "Loading..." : "Open the BOB app to change the Wisp."} />
      </Group>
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
    <Group
      title="Wisp"
      footer={
        <>
          A small floating ghost that stays above your apps, with quick switches for BOB's features and a field to ask BOB a question. While it is on, it shows
          dictation in place of the orb, and the dictation key does what you pick below. It reads nothing until you ask a question and attach something to it.
          Drag it anywhere; it remembers its place on each display.
          {error && (
            <span role="alert" className="mt-1 block" style={{ color: "var(--danger)" }}>
              {error}
            </span>
          )}
        </>
      }
    >
      <Row title="Show the Wisp" detail={wisp.enabled ? "On: the ghost is on your screen." : "Off: no ghost, and dictation shows the usual orb."}>
        <Toggle label="Show the Wisp" on={wisp.enabled} onChange={(v) => void save({ ...wisp, enabled: v })} />
      </Row>
      {wisp.enabled && (
        <>
          <Row title="The dictation key" detail={voice?.detail}>
            <Segmented
              label="The dictation key"
              value={wisp.voice_function}
              options={VOICE_FUNCTIONS.map((v) => ({ id: v.id, label: v.label }))}
              onChange={(id) => void save({ ...wisp, voice_function: id })}
            />
          </Row>
          <Row title="Hide from screen sharing and recordings" detail="The ghost and its panel do not appear in screenshots, recordings or shared screens.">
            <Toggle label="Hide from screen sharing" on={wisp.hide_for_sharing} onChange={(v) => void save({ ...wisp, hide_for_sharing: v })} />
          </Row>
          <Row title="Hide while BOB is paused" detail="The ghost comes back when you resume BOB.">
            <Toggle label="Hide while BOB is paused" on={wisp.hide_when_paused} onChange={(v) => void save({ ...wisp, hide_when_paused: v })} />
          </Row>
          <Row title="Reset its position" detail="Puts the ghost back at the bottom right of your main display.">
            <Button onClick={() => void wispApi.resetPosition().then(setWisp).catch((e) => setError(String(e)))}>Reset position</Button>
          </Row>
        </>
      )}
    </Group>
  );
}
