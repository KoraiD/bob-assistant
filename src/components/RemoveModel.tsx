import { useState } from "react";
import { api } from "../lib/brains";
import { Button } from "./ui";

/** "Remove" for a downloaded model, with a short confirmation. The model can be downloaded again later. */
export function RemoveModel({
  id,
  name,
  inUse,
  onRemoved,
  onError,
}: {
  id: string;
  name: string;
  /** Said in the confirmation when removing this model switches something off. */
  inUse?: string;
  onRemoved: () => void;
  onError: (message: string) => void;
}) {
  const [asking, setAsking] = useState(false);
  const [busy, setBusy] = useState(false);
  const remove = async () => {
    setBusy(true);
    try {
      await api.removeModel(id);
      onRemoved();
    } catch (e) {
      onError(String(e));
    } finally {
      setBusy(false);
      setAsking(false);
    }
  };
  if (!asking) {
    return (
      <Button aria-label={`Remove ${name}`} onClick={() => setAsking(true)}>
        Remove
      </Button>
    );
  }
  return (
    <span role="group" aria-label={`Remove ${name}?`} className="flex shrink-0 items-center gap-2 text-xs">
      <span style={{ color: "var(--text-muted)" }}>{inUse ?? "Deletes the file. You can download it again."}</span>
      <Button variant="danger" aria-label={`Confirm removing ${name}`} disabled={busy} onClick={() => void remove()}>
        {busy ? "Removing..." : "Remove"}
      </Button>
      <Button disabled={busy} onClick={() => setAsking(false)}>
        Keep
      </Button>
    </span>
  );
}
