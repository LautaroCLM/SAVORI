import type { Session } from '@supabase/supabase-js'
import { supabase } from '@/lib/supabase'
import { origenPublico } from '@/lib/utils'
import type { Database } from '@/types/database'

export type Rol = Database['public']['Enums']['rol_usuario']

export interface ContextoUsuario {
  usuario_id: string
  nombre: string
  rol: Rol
  perfil_activo: boolean
  restaurante_id: string
  restaurante_nombre: string
  restaurante_activo: boolean
}

export async function iniciarSesion(email: string, password: string): Promise<void> {
  const { error } = await supabase.auth.signInWithPassword({ email: email.trim(), password })
  if (error) throw error
}

export async function cerrarSesion(): Promise<void> {
  const { error } = await supabase.auth.signOut()
  if (error) throw error
}

// --- Contraseña -----------------------------------------------------------------

/** El mismo mínimo que `minimum_password_length` en Supabase Auth. */
export const LARGO_MINIMO_CLAVE = 8

/** Cambia la contraseña del usuario con sesión y cierra sus otras sesiones. `actual` la verifica el servidor. */
export async function cambiarClave(nueva: string, actual?: string): Promise<void> {
  const { data, error } = await supabase.auth.updateUser({ password: nueva, ...(actual !== undefined && { current_password: actual }) })
  if (error) throw error
  if (actual === undefined && data.user.email) {
    // Una sesión abierta con el enlace del email puede cambiar la contraseña sin saber la actual. No se deja
    // activa: se reemplaza por una sesión normal (la del enlace se cierra abajo, junto con las demás).
    const { error: e2 } = await supabase.auth.signInWithPassword({ email: data.user.email, password: nueva })
    if (e2) {
      await supabase.auth.signOut()
      return
    }
  }
  await supabase.auth.signOut({ scope: 'others' }) // si falla, la contraseña ya cambió igual
}

/** Manda el email con el enlace a /restablecer. No informa si el email existe. */
export async function pedirRecuperacion(email: string): Promise<void> {
  const { error } = await supabase.auth.resetPasswordForEmail(email.trim(), { redirectTo: `${origenPublico()}/restablecer` })
  if (error) throw error
}

/** Abre la sesión del enlace de recuperación (`#access_token=…&type=recovery`). `null` si no es válido. */
export async function abrirEnlaceRecuperacion(fragmento: string): Promise<string | null> {
  const p = new URLSearchParams(fragmento.replace(/^#/, ''))
  const access_token = p.get('access_token')
  const refresh_token = p.get('refresh_token')
  if (p.get('type') !== 'recovery' || !access_token || !refresh_token) return null
  const { data, error } = await supabase.auth.setSession({ access_token, refresh_token })
  if (error) return null
  return data.user?.email ?? null
}

export async function obtenerSesion(): Promise<Session | null> {
  const { data } = await supabase.auth.getSession()
  return data.session
}

/** Se suscribe a cambios de sesión. Devuelve la función para desuscribirse. */
export function escucharSesion(callback: (session: Session | null) => void): () => void {
  const { data } = supabase.auth.onAuthStateChange((_evento, session) => callback(session))
  return () => data.subscription.unsubscribe()
}

/** Perfil + restaurante del usuario logueado (null si no tiene perfil asignado). */
export async function obtenerContexto(): Promise<ContextoUsuario | null> {
  const { data, error } = await supabase.rpc('mi_contexto')
  if (error) throw error
  return (data as ContextoUsuario | null) ?? null
}
