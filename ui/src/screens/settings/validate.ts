import Ajv2020 from 'ajv/dist/2020.js'
import addFormats from 'ajv-formats'
import schema from '../../../../contracts/schema/settings.json'

export type ValidationError = { path: string; message: string }
export type ValidationResult = { ok: true } | { ok: false; errors: ValidationError[] }

// Compiled once; the schema is the contract's settings.json, the same one the server enforces.
const ajv = new Ajv2020({ strict: true, allErrors: true })
addFormats(ajv)
const check = ajv.compile(schema)

export function validateSettings(v: unknown): ValidationResult {
  if (check(v)) return { ok: true }
  const errors = (check.errors ?? []).map((e): ValidationError => {
    let path = e.instancePath
    if (e.keyword === 'additionalProperties') path += `/${String(e.params.additionalProperty)}`
    else if (e.keyword === 'required') path += `/${String(e.params.missingProperty)}`
    if (path === '/countdown/date') return { path, message: 'Choose a valid date.' }
    return { path, message: e.keyword === 'pattern' ? 'Must be a single line' : (e.message ?? 'Invalid value') }
  })
  return { ok: false, errors }
}
