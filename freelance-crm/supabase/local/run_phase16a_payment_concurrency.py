#!/usr/bin/env python3
"""Concurrent invoice payment check. Cleans fixture rows. Does not print secrets."""
from __future__ import annotations

import subprocess
import threading

PSQL = [
    "/Applications/Docker.app/Contents/Resources/bin/docker",
    "exec", "-i", "supabase_db_freelance-crm-local",
    "psql", "-U", "postgres", "-d", "postgres", "-v", "ON_ERROR_STOP=1", "-qAt",
]
ORIGINAL_NOTIFICATIONS = (
    "3f5a1067-04d7-46c7-9723-b2c665925c7d",
    "10c30cf7-6e4b-4d2a-82bb-5d6252ed2cfa",
    "15ac9924-0779-4c71-b8ed-95534c0cd8a1",
    "3fb2a52d-7c58-4c40-a4dd-1d029a10344a",
    "ae4f7130-a6c6-4141-999b-59758c1d63df",
    "f02d9e79-0aa9-4786-8d80-b53210915d15",
)
ORIGINAL_OUTBOX = (
    "bc163ffc-ea46-457b-b734-d7a61a2e5b69",
    "4347cf5f-32f6-401f-8730-49937cc3ec9b",
    "be380aa5-5bd6-4418-8ca5-853b84deb5f8",
    "26f49b2e-9a89-4b6e-bc8b-6cd8bfad736a",
    "d24a2182-4fd0-49aa-b3a2-ee818d0582fd",
    "0929b83b-e97d-4d35-ab72-2afba6228f01",
)


def psql(sql: str) -> str:
    return subprocess.check_output(PSQL + ["-c", sql], text=True).strip()


def require_working_local() -> None:
    identity = psql("select current_database();")
    if identity != "postgres":
        raise SystemExit(f"PHASE16A CONCURRENCY REFUSED identity={identity}")


def cleanup(invoice_id: str | None) -> None:
    if not invoice_id:
        return
    payment_ids = psql(
        f"select coalesce(string_agg(id::text, ','), '') from public.invoice_payments where invoice_id = '{invoice_id}';"
    )
    source_ids = [invoice_id]
    if payment_ids:
        source_ids.extend(item for item in payment_ids.split(",") if item)
    sources = ",".join(f"'{item}'" for item in source_ids)
    psql(
        "delete from public.email_outbox where notification_id in ("
        f"select id from public.notifications where source_id in ({sources})"
        ");"
    )
    psql(f"delete from public.notifications where source_id in ({sources});")
    psql(f"delete from public.invoice_payments where invoice_id = '{invoice_id}';")
    psql("alter table public.invoice_items disable trigger invoice_items_guard;")
    psql("alter table public.invoices disable trigger invoices_guard_delete;")
    psql(f"delete from public.invoices where id = '{invoice_id}';")
    psql("alter table public.invoices enable trigger invoices_guard_delete;")
    psql("alter table public.invoice_items enable trigger invoice_items_guard;")


def main() -> None:
    require_working_local()
    invoice_id = None
    original_notifications = psql("select count(*) from public.notifications;")
    original_outbox = psql(
        "select count(*) from public.email_outbox where id in ("
        + ",".join(f"'{item}'" for item in ORIGINAL_OUTBOX)
        + ") and status = 'pending' and attempt_count = 0;"
    )
    try:
        client_id = psql("select user_id from public.clients order by created_at limit 1;")
        invoice_id = psql(
            "insert into public.invoices (client_user_id, due_date, tax_rate, notes) "
            f"values ('{client_id}', (timezone('utc', now()))::date + 7, 0, 'phase16a-concurrency') returning id;"
        )
        psql(
            "insert into public.invoice_items (invoice_id, description, quantity, unit_price) "
            f"values ('{invoice_id}', 'Phase 16A concurrency fixture', 1, 100.00);"
        )
        psql(f"update public.invoices set status = 'sent' where id = '{invoice_id}';")

        results: list[str] = []

        def record(label: str) -> None:
            try:
                psql(
                    "insert into public.invoice_payments (invoice_id, client_user_id, amount, paid_on, method, reference) "
                    f"values ('{invoice_id}', '{client_id}', 60.00, (timezone('utc', now()))::date, 'cash', '{label}');"
                )
                results.append("ok")
            except subprocess.CalledProcessError:
                results.append("rejected")

        threads = [threading.Thread(target=record, args=(f"P16A-CON-{index}",)) for index in range(2)]
        for thread in threads:
            thread.start()
        for thread in threads:
            thread.join()

        recorded = psql(
            "select coalesce(sum(amount),0)::text || ' ' || count(*)::text "
            f"from public.invoice_payments where invoice_id = '{invoice_id}' and status = 'recorded';"
        )
        amount, count = recorded.split()
        if results.count("ok") != 1 or results.count("rejected") != 1 or amount != "60.00" or count != "1":
            raise SystemExit(f"PHASE16A CONCURRENCY FAILED {results} {recorded}")
        print("PHASE16A CONCURRENCY PASSED")
    finally:
        cleanup(invoice_id)
        leftover_invoice = psql("select count(*) from public.invoices where notes = 'phase16a-concurrency';")
        leftover_payments = (
            psql(f"select count(*) from public.invoice_payments where invoice_id = '{invoice_id}';")
            if invoice_id
            else "0"
        )
        notifications = psql("select count(*) from public.notifications;")
        outbox = psql(
            "select count(*) from public.email_outbox where id in ("
            + ",".join(f"'{item}'" for item in ORIGINAL_OUTBOX)
            + ") and status = 'pending' and attempt_count = 0;"
        )
        if leftover_invoice != "0" or leftover_payments != "0" or notifications != original_notifications or outbox != original_outbox:
            raise SystemExit(
                "PHASE16A CONCURRENCY CLEANUP FAILED "
                f"invoice={leftover_invoice} payments={leftover_payments} "
                f"notifications={notifications} outbox={outbox}"
            )


if __name__ == "__main__":
    main()
