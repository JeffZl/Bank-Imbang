import { CloudOff, Inbox, TriangleAlert, type LucideIcon } from "lucide-react";
import { useTranslations } from "next-intl";
import { cn } from "@/lib/utils";

const icons = { empty: Inbox, error: TriangleAlert, offline: CloudOff } satisfies Record<
  string,
  LucideIcon
>;

/** The shared empty, error, and offline message. */
export function StateMessage({
  kind,
  title,
  body,
  action,
}: {
  kind: keyof typeof icons;
  title: string;
  body: string;
  action?: React.ReactNode;
}) {
  const Icon = icons[kind];
  return (
    <div
      role={kind === "error" ? "alert" : undefined}
      className="flex items-start gap-3 rounded-md border bg-surface p-4"
    >
      <Icon
        aria-hidden
        className={cn(
          "mt-0.5 size-5 shrink-0",
          kind === "error" ? "text-destructive" : "text-muted-foreground",
        )}
      />
      <div className="grid gap-1">
        <p className="font-semibold">{title}</p>
        <p className="max-w-prose text-muted-foreground">{body}</p>
        {action ? <div className="mt-2">{action}</div> : null}
      </div>
    </div>
  );
}

/** Rows that hold the place of a list while it loads. */
export function LoadingRows({ rows = 4 }: { rows?: number }) {
  const t = useTranslations("States");
  return (
    <div role="status" className="rounded-md border bg-surface">
      <span className="sr-only">{t("loading")}</span>
      {Array.from({ length: rows }, (_, i) => (
        <div
          key={i}
          aria-hidden
          className="flex items-center justify-between gap-4 border-b p-4 last:border-b-0"
        >
          <span className="h-3 w-2/5 animate-pulse rounded-sm bg-border" />
          <span className="h-3 w-1/5 animate-pulse rounded-sm bg-border" />
        </div>
      ))}
    </div>
  );
}
