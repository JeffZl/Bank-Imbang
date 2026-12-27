import { cn } from "@/lib/utils";

/** Two equal sides meeting at a center line: the slip, reduced to a mark. */
export function BrandMark({ className }: { className?: string }) {
  return (
    <svg viewBox="0 0 24 24" aria-hidden className={cn("size-6 text-primary", className)}>
      <path fill="currentColor" d="M11 2h2v20h-2zM2 8h7v8H2zM15 8h7v8h-7z" />
    </svg>
  );
}
