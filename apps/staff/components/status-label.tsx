import {
  CircleCheck,
  CircleX,
  Clock,
  Hourglass,
  LoaderCircle,
  Snowflake,
  Undo2,
  type LucideIcon,
} from "lucide-react";
import { useTranslations } from "next-intl";
import { cn } from "@/lib/utils";

const styles = {
  pending: { icon: Hourglass, className: "bg-waiting-subtle text-waiting" },
  approved: { icon: CircleCheck, className: "bg-success-subtle text-success" },
  completed: { icon: CircleCheck, className: "bg-success-subtle text-success" },
  held: { icon: Hourglass, className: "bg-waiting-subtle text-waiting" },
  processing: { icon: LoaderCircle, className: "bg-waiting-subtle text-waiting" },
  rejected: { icon: CircleX, className: "bg-destructive-subtle text-destructive" },
  failed: { icon: CircleX, className: "bg-destructive-subtle text-destructive" },
  returned: { icon: Undo2, className: "bg-primary-subtle text-primary" },
  expired: { icon: Clock, className: "bg-background text-muted-foreground" },
  posted: { icon: CircleCheck, className: "bg-success-subtle text-success" },
  reversed: { icon: Undo2, className: "bg-primary-subtle text-primary" },
  active: { icon: CircleCheck, className: "bg-success-subtle text-success" },
  dormant: { icon: Clock, className: "bg-background text-muted-foreground" },
  closed: { icon: CircleX, className: "bg-background text-muted-foreground" },
  open: { icon: CircleCheck, className: "bg-success-subtle text-success" },
  closing: { icon: LoaderCircle, className: "bg-waiting-subtle text-waiting" },
  counting: { icon: Hourglass, className: "bg-waiting-subtle text-waiting" },
  cleared: { icon: CircleCheck, className: "bg-success-subtle text-success" },
  waiting: { icon: Hourglass, className: "bg-waiting-subtle text-waiting" },
  sent: { icon: LoaderCircle, className: "bg-waiting-subtle text-waiting" },
  stuck: { icon: CircleX, className: "bg-destructive-subtle text-destructive" },
  accepted: { icon: CircleCheck, className: "bg-success-subtle text-success" },
  blocked: { icon: CircleX, className: "bg-destructive-subtle text-destructive" },
  review: { icon: Hourglass, className: "bg-waiting-subtle text-waiting" },
  cancelled: { icon: CircleX, className: "bg-background text-muted-foreground" },
  running: { icon: CircleCheck, className: "bg-success-subtle text-success" },
  paid: { icon: CircleCheck, className: "bg-success-subtle text-success" },
  written_off: { icon: CircleX, className: "bg-destructive-subtle text-destructive" },
  frozen: { icon: Snowflake, className: "bg-destructive-subtle text-destructive" },
} satisfies Record<string, { icon: LucideIcon; className: string }>;

export type Status = keyof typeof styles;
export const statuses = Object.keys(styles) as Status[];

export function StatusLabel({ status }: { status: Status }) {
  const t = useTranslations("Status");
  const { icon: Icon, className } = styles[status];
  return (
    <span
      className={cn(
        "inline-flex items-center gap-1.5 rounded-sm px-2 py-0.5 text-xs font-semibold whitespace-nowrap",
        className,
      )}
    >
      <Icon className="size-3.5 shrink-0" aria-hidden />
      {t(status)}
    </span>
  );
}
