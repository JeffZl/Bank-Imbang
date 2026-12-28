export type Progress = { done: number; succeeded: number; refused: number };

/**
 * Sends the numbers 1 to `size`, many at once. The server decides what each
 * number is, so asking again after a lost answer never sends a transfer twice.
 */
export async function sendAll({
  size,
  together,
  send,
  onProgress,
  until,
  pause = (ms) => new Promise((resolve) => setTimeout(resolve, ms)),
}: {
  size: number;
  together: number;
  /** Resolves with a code. "failed" means no answer came. */
  send: (number: number) => Promise<string>;
  onProgress: (progress: Progress) => void;
  /** Stops asking again when this turns false. */
  until: () => boolean;
  pause?: (ms: number) => Promise<unknown>;
}): Promise<Progress> {
  const progress = { done: 0, succeeded: 0, refused: 0 };
  let next = 1;
  async function worker() {
    while (next <= size && until()) {
      const number = next++;
      let code = await send(number);
      while (code === "failed" && until()) {
        await pause(1_000);
        code = await send(number);
      }
      if (code === "failed") return;
      progress.done += 1;
      if (code === "ok") progress.succeeded += 1;
      else progress.refused += 1;
      onProgress({ ...progress });
    }
  }
  await Promise.all(Array.from({ length: Math.min(together, size) }, worker));
  return progress;
}
