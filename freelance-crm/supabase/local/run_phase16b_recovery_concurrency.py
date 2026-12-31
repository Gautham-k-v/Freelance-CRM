#!/usr/bin/env python3
"""Concurrent failed-attempt and capture recording checks.

Cleans only this fixture. Safe on a populated working-local database.
Does not delete unrelated invoices, collections, receipts, notifications, or outbox rows.
"""
from __future__ import annotations

import subprocess
import threading
import urllib.request
from pathlib import Path

PSQL = [
    "/Applications/Docker.app/Contents/Resources/bin/docker",
    "exec", "-i", "supabase_db_freelance-crm-local",
    "psql", "-U", "postgres", "-d", "postgres", "-v", "ON_ERROR_STOP=1", "-qAt",
]
CLIENT_ID = "38766705-2897-452f-8ae0-295ac6214872"
ADMIN_ID = "a484b474-5ff0-49fd-a8cd-de47eaf9ce49"
GENUINE_RECEIPT = "RCT-2026-0008"
GENUINE_HASH = "4db2d3a3dae15736bea67c941dd20a0c16a8eb5b6fa9e1cd5f28021228787ea3"


def psql(sql: str) -> str:
    return subprocess.check_output(PSQL + ["-c", sql], text=True).strip()


def require_working_local() -> None:
    identity = psql("select current_database();")
    if identity != "postgres":
        raise SystemExit(f"PHASE16B RECOVERY CONCURRENCY REFUSED identity={identity}")


def delete_storage(path: str) -> None:
    env_path = Path("/Users/gautham/Desktop/Freelance-CRM/freelance-crm/supabase/functions/.env.local")
    key = ""
    for line in env_path.read_text().splitlines():
        if line.startswith("SUPABASE_SERVICE_ROLE_KEY="):
            key = line.split("=", 1)[1].strip()
            break
    if not key or not path:
        return
    request = urllib.request.Request(
        f"http://127.0.0.1:54321/storage/v1/object/payment-receipts/{path}",
        method="DELETE",
        headers={"apikey": key, "Authorization": f"Bearer {key}"},
    )
    try:
        urllib.request.urlopen(request).read()
    except Exception:
        pass


def cleanup(invoice_id: str | None, request_id: str | None) -> None:
    if not invoice_id:
        return
    paths = psql(
        f"select coalesce(string_agg(storage_path, ','), '') from public.payment_receipts where invoice_id = '{invoice_id}' and storage_path is not null;"
    )
    receipt_ids = psql(
        f"select coalesce(string_agg(id::text, ','), '') from public.payment_receipts where invoice_id = '{invoice_id}';"
    )
    capture_ids = psql(
        f"select coalesce(string_agg(id::text, ','), '') from public.payment_captures where invoice_id = '{invoice_id}';"
    )
    if receipt_ids:
        ids = ",".join(f"'{item}'" for item in receipt_ids.split(",") if item)
        psql(f"delete from public.payment_receipt_jobs where payment_receipt_id in ({ids});")
        psql(
            "delete from public.email_outbox where notification_id in ("
            f"select notification_id from public.payment_receipts where id in ({ids}) and notification_id is not null"
            ");"
        )
        psql(
            "delete from public.notifications where id in ("
            f"select notification_id from public.payment_receipts where id in ({ids}) and notification_id is not null"
            ");"
        )
        psql(f"update public.payment_receipts set notification_id = null where id in ({ids});")
        psql(f"delete from public.payment_receipts where id in ({ids});")
        psql(f"delete from public.payment_audit_events where entity_id in ({ids});")
    if paths:
        for path in paths.split(","):
            if path:
                delete_storage(path)
    if request_id:
        psql(
            "delete from public.email_outbox where notification_id in ("
            f"select id from public.notifications where source_id = '{request_id}'"
            ");"
        )
        psql(f"delete from public.notifications where source_id = '{request_id}';")
        psql(f"delete from public.payment_verified_events where invoice_id = '{invoice_id}';")
        psql(f"delete from public.payment_refunds where invoice_id = '{invoice_id}';")
        psql(f"delete from public.payment_reconciliations where invoice_id = '{invoice_id}';")
        psql(f"delete from public.payment_captures where invoice_id = '{invoice_id}';")
        psql(f"delete from public.payment_attempts where payment_request_id = '{request_id}';")
        psql(f"delete from public.payment_recovery_jobs where payment_request_id = '{request_id}';")
        psql(f"delete from public.payment_orders where payment_request_id = '{request_id}';")
        psql(f"delete from public.payment_audit_events where entity_id in ('{request_id}', '{invoice_id}');")
        psql(f"delete from public.payment_requests where id = '{request_id}';")
    if capture_ids:
        ids = ",".join(f"'{item}'" for item in capture_ids.split(",") if item)
        psql(f"delete from public.payment_audit_events where entity_id in ({ids});")
    if request_id:
        psql(f"delete from public.payment_audit_events where entity_id in ('{request_id}', '{invoice_id}');")
    payment_ids = psql(
        f"select coalesce(string_agg(id::text, ','), '') from public.invoice_payments where invoice_id = '{invoice_id}';"
    )
    if payment_ids:
        ids = ",".join(f"'{item}'" for item in payment_ids.split(",") if item)
        psql(
            "delete from public.email_outbox where notification_id in ("
            f"select id from public.notifications where source_id in ({ids})"
            ");"
        )
        psql(f"delete from public.notifications where source_id in ({ids});")
    psql(f"delete from public.invoice_payments where invoice_id = '{invoice_id}';")
    psql("alter table public.invoice_items disable trigger invoice_items_guard;")
    psql("alter table public.invoices disable trigger invoices_guard_delete;")
    psql(f"delete from public.invoices where id = '{invoice_id}';")
    psql("alter table public.invoices enable trigger invoices_guard_delete;")
    psql("alter table public.invoice_items enable trigger invoice_items_guard;")


def main() -> None:
    require_working_local()
    genuine_before = psql(
        f"select coalesce(file_sha256, '') from public.payment_receipts where receipt_number = '{GENUINE_RECEIPT}';"
    )
    invoice_id = None
    request_id = None
    try:
        invoice_id = psql(
            "insert into public.invoices (client_user_id, due_date, tax_rate, notes) "
            f"values ('{CLIENT_ID}', (timezone('utc', now()))::date + 7, 0, 'phase16bd-concurrency') returning id;"
        )
        psql(
            "insert into public.invoice_items (invoice_id, description, quantity, unit_price) "
            f"values ('{invoice_id}', 'Phase 16B-D concurrency fixture', 1, 40.00);"
        )
        psql(f"update public.invoices set status = 'sent' where id = '{invoice_id}';")
        request_id = psql(
            "select set_config('request.jwt.claim.sub', '{admin}', false); "
            "select set_config('request.jwt.claim.role', 'authenticated', false); "
            "select set_config('request.jwt.claims', '{claims}', false); "
            "select (public.create_payment_request('{client}'::uuid, null, '{invoice}'::uuid, 'partial', 15.00, null, null, 'phase16bd-conc-2')).id;".format(
                admin=ADMIN_ID,
                claims='{"sub":"%s","role":"authenticated"}' % ADMIN_ID,
                client=CLIENT_ID,
                invoice=invoice_id,
            )
        ).splitlines()[-1]
        psql(
            "insert into public.payment_orders ("
            "payment_request_id, invoice_id, receipt, razorpay_order_id, amount, amount_paise, currency, status"
            f") values ('{request_id}', '{invoice_id}', 'p16bdconc0001', 'order_TESTBDCONC1', 15.00, 1500, 'INR', 'created');"
        )

        errors: list[str] = []

        def fail() -> None:
            try:
                psql("select public.mark_razorpay_payment_failed('pay_TESTBDFAIL1', 'order_TESTBDCONC1', 1500, 'BAD_REQUEST_ERROR', 'payment_failed');")
            except subprocess.CalledProcessError as error:
                errors.append(str(error))

        def capture() -> None:
            try:
                psql("select public.record_verified_razorpay_payment('pay_TESTBDCAP1', 'order_TESTBDCONC1', 1500, 'INR', 'card', 'captured');")
            except subprocess.CalledProcessError as error:
                errors.append(str(error))

        threads = [
            threading.Thread(target=fail),
            threading.Thread(target=capture),
            threading.Thread(target=fail),
            threading.Thread(target=capture),
        ]
        for thread in threads:
            thread.start()
        for thread in threads:
            thread.join()

        failed = psql("select count(*) from public.payment_attempts where razorpay_payment_id = 'pay_TESTBDFAIL1';")
        captured = psql("select count(*) from public.payment_attempts where razorpay_payment_id = 'pay_TESTBDCAP1' and status = 'captured';")
        collections = psql(f"select count(*) from public.invoice_payments where invoice_id = '{invoice_id}' and status = 'recorded';")
        receipts = psql(f"select count(*) from public.payment_verified_events where invoice_id = '{invoice_id}';")
        notices = psql(f"select count(*) from public.notifications where event_type = 'payment.succeeded' and source_id = '{request_id}';")
        status = psql(f"select status from public.payment_requests where id = '{request_id}';")
        if status != "recorded":
            raise SystemExit(f"PHASE16B RECOVERY CONCURRENCY FAILED status_before_refund={status}")

        capture_id = psql("select id from public.payment_captures where razorpay_payment_id = 'pay_TESTBDCAP1';")
        refund_id = psql(
            "insert into public.payment_refunds (payment_capture_id, invoice_id, amount, amount_paise, status, idempotency_key) "
            f"values ('{capture_id}', '{invoice_id}', 5.00, 500, 'pending', 'phase16bd-refund-1') returning id;"
        )
        psql(f"select public.complete_payment_refund('{refund_id}', 'rfnd_TESTBD1', 'processed');")
        psql(f"select public.complete_payment_refund('{refund_id}', 'rfnd_TESTBD1', 'processed');")
        refunds = psql(f"select count(*) from public.payment_refunds where id = '{refund_id}' and status = 'processed';")
        refund_notices = psql(f"select count(*) from public.notifications where event_type = 'payment.refunded' and source_id = '{request_id}';")
        status = psql(f"select status from public.payment_requests where id = '{request_id}';")

        print(
            f"failed_rows={failed} captured_rows={captured} collections={collections} "
            f"receipts={receipts} notices={notices} status={status} refunds={refunds} "
            f"refund_notices={refund_notices} errors={len(errors)}"
        )
        if (
            failed != "1"
            or captured != "1"
            or collections != "1"
            or receipts != "1"
            or notices != "1"
            or refunds != "1"
            or refund_notices != "1"
            or status != "partially_refunded"
            or errors
        ):
            raise SystemExit("PHASE16B RECOVERY CONCURRENCY FAILED")
        print("PHASE16B RECOVERY CONCURRENCY PASSED")
    finally:
        cleanup(invoice_id, request_id)
        leftover_invoice = psql(
            "select count(*) from public.invoices where notes = 'phase16bd-concurrency';"
        )
        leftover_pay = psql(
            "select count(*) from public.payment_attempts where razorpay_payment_id in ('pay_TESTBDCAP1','pay_TESTBDFAIL1');"
        )
        genuine_after = psql(
            f"select coalesce(file_sha256, '') from public.payment_receipts where receipt_number = '{GENUINE_RECEIPT}';"
        )
        if leftover_invoice != "0" or leftover_pay != "0":
            raise SystemExit(
                "PHASE16B RECOVERY CONCURRENCY CLEANUP FAILED "
                f"invoice={leftover_invoice} payments={leftover_pay}"
            )
        if genuine_before and genuine_after != genuine_before:
            raise SystemExit("PHASE16B RECOVERY CONCURRENCY CHANGED PRESERVED RECEIPT EVIDENCE")
        if genuine_before == GENUINE_HASH and genuine_after != GENUINE_HASH:
            raise SystemExit("PHASE16B RECOVERY CONCURRENCY CHANGED GENUINE RECEIPT HASH")
        print("PHASE16B RECOVERY CONCURRENCY CLEANUP PASSED")


if __name__ == "__main__":
    main()
