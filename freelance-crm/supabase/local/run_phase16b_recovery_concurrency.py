#!/usr/bin/env python3
"""Concurrent failed-attempt and capture recording checks. Cleans only its fixture."""
from __future__ import annotations

import subprocess
import threading

PSQL = [
    "/Applications/Docker.app/Contents/Resources/bin/docker",
    "exec", "-i", "supabase_db_freelance-crm-local",
    "psql", "-U", "postgres", "-d", "postgres", "-v", "ON_ERROR_STOP=1", "-qAt",
]
CLIENT_ID = "38766705-2897-452f-8ae0-295ac6214872"
ADMIN_ID = "a484b474-5ff0-49fd-a8cd-de47eaf9ce49"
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


def cleanup(invoice_id: str | None, request_id: str | None) -> None:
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
    if invoice_id:
        psql(f"delete from public.invoice_payments where invoice_id = '{invoice_id}';")
        psql("alter table public.invoices disable trigger invoices_guard_delete;")
        psql(f"delete from public.invoices where id = '{invoice_id}';")
        psql("alter table public.invoices enable trigger invoices_guard_delete;")


def main() -> None:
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
        notifications = ",".join(f"'{item}'" for item in ORIGINAL_NOTIFICATIONS)
        outbox = ",".join(f"'{item}'" for item in ORIGINAL_OUTBOX)
        psql(
            "delete from public.email_outbox where notification_id in ("
            f"select id from public.notifications where id not in ({notifications})"
            ");"
        )
        psql(f"delete from public.notifications where id not in ({notifications});")
        leftover_invoices = psql("select count(*) from public.invoices;")
        leftover_payments = psql("select count(*) from public.invoice_payments;")
        leftover_jobs = psql("select count(*) from public.payment_recovery_jobs;")
        notifications = ",".join(f"'{item}'" for item in ORIGINAL_NOTIFICATIONS)
        outbox = ",".join(f"'{item}'" for item in ORIGINAL_OUTBOX)
        extra_notifications = psql(f"select count(*) from public.notifications where id not in ({notifications});")
        extra_outbox = psql(f"select count(*) from public.email_outbox where id not in ({outbox});")
        if leftover_invoices != "0" or leftover_payments != "0" or leftover_jobs != "0" or extra_notifications != "0" or extra_outbox != "0":
            raise SystemExit(
                "PHASE16B RECOVERY CONCURRENCY CLEANUP FAILED "
                f"invoices={leftover_invoices} payments={leftover_payments} jobs={leftover_jobs} "
                f"notifications={extra_notifications} outbox={extra_outbox}"
            )


if __name__ == "__main__":
    main()
