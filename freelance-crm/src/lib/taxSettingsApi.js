import { supabase } from "./supabase.js"

const RATE_PATTERN = /^\d+(\.\d{1,2})?$/

export function validateWorkspaceTaxSettings(rate, label) {
  const errors = {}
  const rateText = String(rate ?? "").trim()
  const labelText = String(label ?? "").trim()
  const rateNumber = Number(rateText)
  if (!RATE_PATTERN.test(rateText) || !Number.isFinite(rateNumber) || rateNumber < 0 || rateNumber > 100) {
    errors.defaultTaxRate = "Tax must be from 0 to 100, with up to 2 decimal places."
  }
  if (labelText.length < 1 || labelText.length > 40) {
    errors.taxLabel = "Enter a tax label of 1 to 40 characters."
  }
  return errors
}

export async function fetchWorkspaceTaxSettings() {
  if (!supabase) return { ok: false, message: "Supabase is not connected." }
  const { data, error } = await supabase
    .from("workspace_settings")
    .select("default_tax_rate, tax_label")
    .eq("id", 1)
    .maybeSingle()
  if (error) return { ok: false, message: taxSettingsMessage(error, "load") }
  if (!data) return { ok: false, message: "Tax settings are not available yet. Run supabase/tax_settings.sql, then reload this page." }
  return { ok: true, settings: normalizeTaxSettings(data) }
}

export async function updateWorkspaceTaxSettings(rate, label) {
  if (!supabase) return { ok: false, message: "Supabase is not connected." }
  const errors = validateWorkspaceTaxSettings(rate, label)
  if (Object.keys(errors).length) {
    return { ok: false, errors, message: "Check the tax settings, then save again." }
  }
  const { data, error } = await supabase
    .from("workspace_settings")
    .update({
      default_tax_rate: Number(String(rate).trim()),
      tax_label: String(label).trim(),
    })
    .eq("id", 1)
    .select("default_tax_rate, tax_label")
    .maybeSingle()
  if (error) return { ok: false, message: taxSettingsMessage(error, "save") }
  if (!data) return { ok: false, message: "This account cannot change tax settings." }
  return { ok: true, settings: normalizeTaxSettings(data) }
}

function normalizeTaxSettings(row) {
  const rate = String(row.default_tax_rate ?? "0").trim()
  const label = String(row.tax_label ?? "").trim()
  return {
    defaultTaxRate: RATE_PATTERN.test(rate) ? rate : "0",
    taxLabel: label || "Tax",
  }
}

function taxSettingsMessage(error, action) {
  const text = `${error?.code || ""} ${error?.message || ""} ${error?.details || ""}`
  if (/PGRST205|42P01|could not find the table/i.test(text)) {
    return "Tax settings are not available yet. Run supabase/tax_settings.sql, then reload this page."
  }
  if (/workspace_settings_tax_label_check|tax_label/i.test(text)) {
    return "Enter a tax label of 1 to 40 characters."
  }
  if (/workspace_settings_tax_rate|default_tax_rate|numeric field overflow/i.test(text)) {
    return "Tax must be from 0 to 100, with up to 2 decimal places."
  }
  if (error?.code === "42501") {
    return action === "save" ? "This account cannot change tax settings." : "This account cannot read tax settings."
  }
  return action === "save" ? "Tax settings could not be saved." : "Tax settings could not be loaded."
}
