import { describe, expect, it } from "vitest"
import {
  inspectBrowserReceiptSignedUrl,
  resolvePublicSupabaseOrigin,
  rewritePaymentReceiptSignedUrl,
} from "../../supabase/functions/_shared/publicSignedUrl.js"

const INTERNAL = "http://kong:8000"
const LOCAL_PUBLIC = "http://127.0.0.1:54321"
const HOSTED = "https://example.supabase.co"
const PATH = "/storage/v1/object/sign/payment-receipts/receipts/77a92e82-44e4-4a17-9453-8152deb18689/RCT-2026-0008.pdf"
const TOKEN = "token=abc.def.ghi&download=RCT-2026-0008.pdf"

describe("public signed URL resolution", () => {
  it("uses the configured local browser origin when the runtime URL is internal", () => {
    expect(resolvePublicSupabaseOrigin({ internalUrl: INTERNAL, publicUrl: LOCAL_PUBLIC })).toEqual({
      ok: true,
      origin: LOCAL_PUBLIC,
      reason: "configured_public_origin",
    })
  })

  it("keeps a hosted public SUPABASE_URL when no override is configured", () => {
    expect(resolvePublicSupabaseOrigin({ internalUrl: HOSTED, publicUrl: "" })).toEqual({
      ok: true,
      origin: HOSTED,
      reason: "internal_url_already_public",
    })
  })

  it("fails closed when only an internal Docker origin is available", () => {
    expect(resolvePublicSupabaseOrigin({ internalUrl: INTERNAL, publicUrl: "" }).ok).toBe(false)
    expect(resolvePublicSupabaseOrigin({ internalUrl: INTERNAL, publicUrl: INTERNAL }).reason).toBe("internal_public_origin")
  })

  it("rewrites the origin while preserving the signed path and token", () => {
    const rewritten = rewritePaymentReceiptSignedUrl(`${INTERNAL}${PATH}?${TOKEN}`, {
      internalUrl: INTERNAL,
      publicUrl: LOCAL_PUBLIC,
    })
    expect(rewritten.ok).toBe(true)
    expect(rewritten.url).toBe(`${LOCAL_PUBLIC}${PATH}?${TOKEN}`)
  })

  it("rejects unexpected origins, traversal, and untrusted browser URLs", () => {
    expect(rewritePaymentReceiptSignedUrl(`https://evil.example${PATH}?${TOKEN}`, {
      internalUrl: INTERNAL,
      publicUrl: LOCAL_PUBLIC,
    }).reason).toBe("unexpected_signed_origin")
    expect(rewritePaymentReceiptSignedUrl(`${INTERNAL}/storage/v1/object/sign/payment-receipts/receipts/../secret.pdf?${TOKEN}`, {
      internalUrl: INTERNAL,
      publicUrl: LOCAL_PUBLIC,
    }).ok).toBe(false)
    expect(inspectBrowserReceiptSignedUrl(`${INTERNAL}${PATH}?${TOKEN}`, LOCAL_PUBLIC).ok).toBe(false)
    expect(inspectBrowserReceiptSignedUrl(`${LOCAL_PUBLIC}${PATH}?${TOKEN}`, LOCAL_PUBLIC).ok).toBe(true)
  })
})
