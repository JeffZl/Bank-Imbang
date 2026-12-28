"use client";

import { keepPreviousData, useInfiniteQuery, useQuery } from "@tanstack/react-query";
import { useSandbox } from "@/components/sandbox-provider";
import type { Reply } from "@/lib/sandbox";
import { callApi, type ApiArgs, type ApiName } from "@/lib/supabase-browser";

/** What is on screen belongs to one person in one bank, so nothing leaks between roles. */
function useScope() {
  const { sandbox, refresh } = useSandbox();
  async function load<T>(name: ApiName, args?: ApiArgs) {
    const reply = await callApi<T>(name, args);
    if (reply.code === "failed") throw new Error("failed");
    // The sandbox ended or was replaced on another device.
    if (reply.code === "no_sandbox" || reply.code === "no_person") await refresh();
    return reply;
  }
  return { scope: sandbox?.code === "ok" ? (sandbox.channel ?? "") : "", load };
}

/** Loads one answer. `keep` leaves the last one on screen while the next loads. */
export function useBank<T>(
  name: ApiName,
  args?: ApiArgs,
  { enabled = true, keep = false, every }: { enabled?: boolean; keep?: boolean; every?: number } = {},
) {
  const { scope, load } = useScope();
  return useQuery<Reply<T>>({
    queryKey: [scope, name, args ?? {}],
    queryFn: () => load<T>(name, args),
    enabled: enabled && scope !== "",
    refetchInterval: every,
    placeholderData: keep ? keepPreviousData : undefined,
  });
}

type Page<Item, Next> = { items: Item[]; next: Next | null };

/** Loads a list page by page. `after` turns the server's "next" into arguments. */
export function useBankPages<Item, Next = number, Extra = object>(
  name: ApiName,
  args: ApiArgs,
  after: (next: Next) => ApiArgs,
) {
  const { scope, load } = useScope();
  return useInfiniteQuery({
    queryKey: [scope, name, args, "pages"],
    queryFn: ({ pageParam }) =>
      load<Page<Item, Next> & Extra>(name, { ...args, ...(pageParam == null ? {} : after(pageParam as Next)) }),
    initialPageParam: null as Next | null,
    getNextPageParam: (last) => ("next" in last ? last.next : null),
    enabled: scope !== "",
    placeholderData: keepPreviousData,
  });
}
