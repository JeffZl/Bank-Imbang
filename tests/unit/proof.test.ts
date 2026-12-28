import { expect, test } from "vitest";
import { sendAll } from "../../apps/staff/lib/proof";

const quiet = { onProgress: () => {}, pause: async () => {} };

test("every number is sent, never more at once than allowed", async () => {
  let open = 0;
  let most = 0;
  const seen: number[] = [];
  const result = await sendAll({
    ...quiet, size: 100, together: 7, until: () => true,
    send: async (number) => {
      most = Math.max(most, ++open);
      await new Promise((resolve) => setTimeout(resolve, 0));
      open--;
      seen.push(number);
      return number % 4 === 0 ? "insufficient_funds" : "ok";
    },
  });
  expect(result).toEqual({ done: 100, succeeded: 75, refused: 25 });
  expect(new Set(seen).size).toBe(100);
  expect(most).toBe(7);
});

test("a lost answer is asked for again with the same number, until time is up", async () => {
  const asked: number[] = [];
  const again = await sendAll({
    ...quiet, size: 3, together: 1, until: () => true,
    send: async (number) => (asked.push(number), number === 2 && asked.filter((n) => n === 2).length < 3 ? "failed" : "ok"),
  });
  expect(asked).toEqual([1, 2, 2, 2, 3]);
  expect(again.succeeded).toBe(3);
  let left = 5;
  const stopped = await sendAll({ ...quiet, size: 10, together: 2, until: () => left-- > 0, send: async () => "failed" });
  expect(stopped.done).toBe(0);
});
