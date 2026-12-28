"use client";

import { QueryClient, QueryClientProvider, useQueryClient } from "@tanstack/react-query";
import { useEffect, useState } from "react";
import { useSandbox } from "@/components/sandbox-provider";
import { listen } from "@/lib/supabase-browser";

/** Loads bank data, keeps it for the visit, and refreshes it live. */
export function BankProvider({ children }: { children: React.ReactNode }) {
  const [client] = useState(
    () => new QueryClient({ defaultOptions: { queries: { retry: 2, retryDelay: 1_000, staleTime: 2_000 } } }),
  );
  return (
    <QueryClientProvider client={client}>
      <LiveUpdates />
      {children}
    </QueryClientProvider>
  );
}

function LiveUpdates() {
  const client = useQueryClient();
  const { sandbox } = useSandbox();
  const channel = sandbox?.code === "ok" ? sandbox.channel : null;
  useEffect(() => {
    if (!channel) return;
    // Everything on screen is loaded again. That is a few small requests.
    return listen(channel, () => void client.invalidateQueries());
  }, [channel, client]);
  return null;
}
