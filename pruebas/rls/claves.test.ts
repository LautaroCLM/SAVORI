/**
 * Cambio y recuperación de contraseña contra Supabase LOCAL. Usa un usuario propio que se borra al final;
 * los emails se leen de Mailpit (no sale ninguno de verdad).
 */
import { createClient } from '@supabase/supabase-js'
import { afterAll, beforeAll, describe, expect, it } from 'vitest'
import { anonimo, env, opciones, servicio, sesion, URL_API } from './_local'

const EMAIL = `claves-${Date.now().toString(36)}@prueba.test`
const INICIAL = 'Inicial-prueba-1'
const CAMBIADA = 'Cambiada-prueba-2'
const RECUPERADA = 'Recuperada-prueba-3'
const MAILPIT = (env.MAILPIT_URL ?? env.INBUCKET_URL ?? 'http://127.0.0.1:54324').replace(/\/$/, '')
let usuarioId = ''

beforeAll(async () => {
  const { data, error } = await servicio.auth.admin.createUser({ email: EMAIL, password: INICIAL, email_confirm: true })
  if (error) throw error
  usuarioId = data.user.id
})
afterAll(async () => {
  if (usuarioId) await servicio.auth.admin.deleteUser(usuarioId)
})

async function ultimoEmail(): Promise<{ asunto: string; html: string } | null> {
  for (let i = 0; i < 20; i++) {
    const r = await fetch(`${MAILPIT}/api/v1/search?query=${encodeURIComponent(`to:${EMAIL}`)}`)
    const { messages } = (await r.json()) as { messages: { ID: string }[] }
    if (messages.length) {
      const m = (await (await fetch(`${MAILPIT}/api/v1/message/${messages[0].ID}`)).json()) as { Subject: string; HTML: string }
      return { asunto: m.Subject, html: m.HTML }
    }
    await new Promise((ok) => setTimeout(ok, 250))
  }
  return null
}

describe('Cambiar la contraseña estando adentro', () => {
  it('no la cambia si la actual es incorrecta o falta', async () => {
    const c = await sesion(EMAIL, INICIAL)
    const mala = await c.auth.updateUser({ password: CAMBIADA, current_password: 'no-es-esta' })
    expect(mala.error?.code).toBe('current_password_invalid')
    const sin = await c.auth.updateUser({ password: CAMBIADA })
    expect(sin.error?.code).toBe('current_password_required')
    await expect(sesion(EMAIL, INICIAL)).resolves.toBeTruthy()
  })

  it('rechaza una contraseña corta', async () => {
    const c = await sesion(EMAIL, INICIAL)
    const { error } = await c.auth.updateUser({ password: 'corta12', current_password: INICIAL })
    expect(error?.code).toBe('weak_password')
  })

  it('con la actual correcta la cambia y cierra las otras sesiones', async () => {
    const c = await sesion(EMAIL, INICIAL)
    const otra = await sesion(EMAIL, INICIAL)
    const { error } = await c.auth.updateUser({ password: CAMBIADA, current_password: INICIAL })
    expect(error).toBeNull()
    await c.auth.signOut({ scope: 'others' })
    expect((await otra.auth.refreshSession()).error).not.toBeNull()
    expect((await c.auth.refreshSession()).error).toBeNull()
    await expect(sesion(EMAIL, INICIAL)).rejects.toThrow()
    await expect(sesion(EMAIL, CAMBIADA)).resolves.toBeTruthy()
  })
})

describe('Recuperarla por email', () => {
  it('no revela si un email tiene cuenta', async () => {
    const { error } = await anonimo.auth.resetPasswordForEmail(`nadie-${EMAIL}`)
    expect(error).toBeNull()
  })

  it('el enlace permite elegir una nueva sin la anterior y sirve una sola vez', async () => {
    const { error } = await anonimo.auth.resetPasswordForEmail(EMAIL, { redirectTo: 'http://localhost:5173/restablecer' })
    expect(error).toBeNull()
    const email = await ultimoEmail()
    expect(email?.asunto).toBe('Recuperá tu contraseña de Savori')
    const enlace = email!.html.match(/href="([^"]+)"/)![1].replace(/&amp;/g, '&')

    const destino = new URL((await fetch(enlace, { redirect: 'manual' })).headers.get('location')!)
    expect(destino.origin + destino.pathname).toBe('http://localhost:5173/restablecer')
    const p = new URLSearchParams(destino.hash.slice(1))
    expect(p.get('type')).toBe('recovery')

    const c = createClient(URL_API, env.ANON_KEY, opciones)
    await c.auth.setSession({ access_token: p.get('access_token')!, refresh_token: p.get('refresh_token')! })
    expect((await c.auth.updateUser({ password: RECUPERADA })).error).toBeNull()

    // La app reemplaza la sesión del enlace por una normal, que sí exige la contraseña actual
    const normal = await sesion(EMAIL, RECUPERADA)
    await normal.auth.signOut({ scope: 'others' })
    expect((await c.auth.refreshSession()).error).not.toBeNull()
    const mala = await normal.auth.updateUser({ password: CAMBIADA, current_password: 'no-es-esta' })
    expect(mala.error?.code).toBe('current_password_invalid')

    const segundo = (await fetch(enlace, { redirect: 'manual' })).headers.get('location')!
    expect(segundo).toContain('otp_expired')
    expect(segundo).not.toContain('access_token')
  })
})
