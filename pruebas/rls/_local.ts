/** Conexión de las pruebas a Supabase LOCAL (se niegan a correr contra cualquier otra cosa). */
import { execSync } from 'node:child_process'
import { createClient, type SupabaseClient } from '@supabase/supabase-js'

// --- Entorno local ---------------------------------------------------------------
function entornoLocal(): Record<string, string> {
  let salida: string
  try {
    salida = execSync('npx supabase status -o env', { stdio: ['ignore', 'pipe', 'ignore'] }).toString()
  } catch {
    throw new Error('Supabase local no está corriendo. Levantalo con `npx supabase start`.')
  }
  return Object.fromEntries(
    salida
      .split('\n')
      .filter((l) => l.includes('='))
      .map((l) => {
        const i = l.indexOf('=')
        return [l.slice(0, i), l.slice(i + 1).replace(/^"|"$/g, '')]
      }),
  )
}

export const env = entornoLocal()
export const URL_API = env.API_URL
if (!/^http:\/\/(127\.0\.0\.1|localhost)/.test(URL_API)) throw new Error('Estas pruebas solo corren contra Supabase LOCAL')

export const opciones = { auth: { persistSession: false, autoRefreshToken: false } }
/** Cliente con privilegios totales: solo para preparar datos y verificar el estado real. */
export const servicio = createClient(URL_API, env.SERVICE_ROLE_KEY, opciones)
export const anonimo = createClient(URL_API, env.ANON_KEY, opciones)

export async function sesion(email: string, clave = 'demo1234'): Promise<SupabaseClient> {
  const c = createClient(URL_API, env.ANON_KEY, opciones)
  const { error } = await c.auth.signInWithPassword({ email, password: clave })
  if (error) throw new Error(`No se pudo iniciar sesión como ${email}: ${error.message}`)
  return c
}
