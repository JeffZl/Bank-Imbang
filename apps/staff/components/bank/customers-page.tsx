"use client";

import { Search, UserRoundPlus } from "lucide-react";
import Link from "next/link";
import { useRouter } from "next/navigation";
import { useTranslations } from "next-intl";
import { useDeferredValue, useState } from "react";
import { Details, Field, Loaded, MoreButton, Page, Panel } from "@/components/bank/page";
import { useCodeText, useDates, useProductText } from "@/components/bank/text";
import { useBank, useBankPages } from "@/components/bank/use-bank";
import { StateMessage } from "@/components/states";
import { StatusLabel } from "@/components/status-label";
import { Button } from "@/components/ui/button";
import { Input } from "@/components/ui/input";
import type { CustomerRow, Product } from "@/lib/bank";
import type { Reply } from "@/lib/sandbox";
import { callApi } from "@/lib/supabase-browser";

type Answer = { items: CustomerRow[]; next: number | null; canRegister: boolean };

export function CustomersPage() {
  const t = useTranslations("Customers");
  const nav = useTranslations("Navigation");
  const product = useProductText();
  const [text, setText] = useState("");
  const search = useDeferredValue(text.trim());
  const query = useBankPages<CustomerRow, number, { canRegister: boolean }>(
    "search_customers",
    { p_search: search },
    (next) => ({ p_after: next }),
  );
  const first = query.data?.pages[0] as Reply<Answer> | undefined;
  const rows = query.data?.pages.flatMap((page) => ("items" in page ? page.items : [])) ?? [];
  return (
    <Page
      title={nav("customers")}
      actions={
        first && "canRegister" in first && first.canRegister ? (
          <Button asChild>
            <Link href="/customers/new">
              <UserRoundPlus aria-hidden />
              {t("register")}
            </Link>
          </Button>
        ) : null
      }
    >
      <Loaded query={{ ...query, data: first }} page="customers" rows={8}>
        {() => (
          <div className="grid max-w-4xl grid-cols-1 gap-4">
            <div className="relative">
              <Search aria-hidden className="absolute top-1/2 left-3 size-4 -translate-y-1/2 text-muted-foreground" />
              <Input
                type="search"
                aria-label={t("search")}
                placeholder={t("search")}
                className="pl-9"
                autoComplete="off"
                value={text}
                onChange={(event) => setText(event.target.value)}
              />
            </div>
            {rows.length === 0 ? (
              <StateMessage kind="empty" title={t("noneTitle")} body={t("noneBody")} />
            ) : (
              <Panel className="overflow-hidden">
                <ul>
                  {rows.map((customer) => (
                    <li key={customer.id} className="border-b last:border-b-0">
                      <Link
                        href={`/customers/${customer.id}`}
                        className="grid min-h-14 items-center gap-x-6 gap-y-1 px-4 py-2 -outline-offset-2 transition-colors hover:bg-primary-subtle md:grid-cols-2"
                      >
                        <span className="min-w-0">
                          <span className="block font-semibold wrap-break-word">{customer.name}</span>
                          <span className="text-xs text-muted-foreground tabular-nums">{customer.cif}</span>
                        </span>
                        <span className="grid gap-1 text-xs text-muted-foreground tabular-nums">
                          {customer.accounts.map((account) => (
                            <span key={account.number} className="flex flex-wrap items-center gap-2">
                              {product(account.product)} {account.number}
                              {account.status === "active" ? null : <StatusLabel status={account.status} />}
                            </span>
                          ))}
                        </span>
                      </Link>
                    </li>
                  ))}
                </ul>
                <MoreButton query={query} />
              </Panel>
            )}
          </div>
        )}
      </Loaded>
    </Page>
  );
}

const newSeed = () => crypto.getRandomValues(new Uint32Array(1))[0] >>> 1;

/** Registers an invented person. There is no field for real details on purpose. */
export function RegisterPage() {
  const t = useTranslations("Customers");
  const product = useProductText();
  const dates = useDates();
  const codeText = useCodeText();
  const router = useRouter();
  const [seed, setSeed] = useState(newSeed);
  const [choice, setChoice] = useState<Product>("savings");
  const [sending, setSending] = useState(false);
  const [message, setMessage] = useState<string | null>(null);
  // Asks as customer service would, so another role sees why it cannot.
  const access = useBank("search_customers", { p_search: "-" });
  const allowed = access.data && "canRegister" in access.data ? access.data.canRegister : undefined;
  const query = useBank<{ name: string; birthDate: string; nationalId: string }>(
    "new_identity",
    { p_seed: seed },
    { keep: true },
  );

  async function register() {
    setSending(true);
    setMessage(null);
    // The same seed never makes a second customer, so this may be repeated.
    const reply = await callApi<{ customerId: number }>("register_customer", { p_seed: seed, p_product: choice });
    if ("customerId" in reply) router.push(`/customers/${reply.customerId}`);
    else {
      setMessage(codeText(reply.code));
      setSending(false);
    }
  }

  return (
    <Page title={t("registerTitle")} intro={t("registerBody")}>
      <Loaded query={allowed === false ? { ...query, data: { code: "not_allowed" } } : query} page="register">
        {(person) => (
          <form
            className="grid max-w-xl grid-cols-1 gap-4"
            onSubmit={(event) => {
              event.preventDefault();
              void register();
            }}
          >
            <Panel className="grid gap-4 p-4">
              <p className="text-base font-semibold" aria-live="polite">
                {person.name}
              </p>
              <Details
                rows={[
                  [t("birthDate"), dates.date(person.birthDate)],
                  [t("nationalId"), <span key="id" className="tabular-nums">{person.nationalId}</span>],
                ]}
              />
              <Button variant="outline" className="justify-self-start" disabled={sending} onClick={() => setSeed(newSeed())}>
                {t("another")}
              </Button>
            </Panel>
            <ProductField value={choice} onChange={setChoice} label={t("firstAccount")} name={product} />
            <p className="text-muted-foreground">{t("pinNote")}</p>
            <p role="alert" className="text-destructive empty:hidden">
              {message}
            </p>
            <Button type="submit" className="justify-self-start max-sm:w-full" disabled={sending}>
              {sending ? t("registering") : t("registerName", { name: person.name })}
            </Button>
          </form>
        )}
      </Loaded>
    </Page>
  );
}

export function ProductField({
  value,
  onChange,
  label,
  name,
}: {
  value: Product;
  onChange: (product: Product) => void;
  label: string;
  name: (product: Product) => string;
}) {
  return (
    <Field id="product" label={label}>
      <select
        id="product"
        value={value}
        onChange={(event) => onChange(event.target.value as Product)}
        className="h-9 w-full rounded-md border border-input bg-surface px-3 max-md:h-11 max-md:text-base pointer-coarse:h-11"
      >
        {(["savings", "current"] as const).map((option) => (
          <option key={option} value={option}>
            {name(option)}
          </option>
        ))}
      </select>
    </Field>
  );
}
