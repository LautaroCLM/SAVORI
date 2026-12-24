/** Une clases condicionales (lo usan los iconos animados y los componentes de UI). */
export function cn(...clases: Array<string | false | null | undefined>): string {
  return clases.filter(Boolean).join(' ')
}

/**
 * Dirección pública del sitio, sin barra final. En la web es el propio origen; en la app de escritorio
 * (Tauri) el origen es interno, así que se usa VITE_PUBLIC_URL (ver .env.tauri).
 */
export function origenPublico(): string {
  return (import.meta.env.VITE_PUBLIC_URL || window.location.origin).replace(/\/+$/, '')
}

/** UUID v4. Usa getRandomValues si falta `crypto.randomUUID` (celulares viejos o páginas sin https). */
export function nuevoId(): string {
  if (typeof crypto.randomUUID === 'function') return crypto.randomUUID()
  const b = crypto.getRandomValues(new Uint8Array(16))
  b[6] = (b[6] & 0x0f) | 0x40
  b[8] = (b[8] & 0x3f) | 0x80
  const h = [...b].map((x) => x.toString(16).padStart(2, '0')).join('')
  return `${h.slice(0, 8)}-${h.slice(8, 12)}-${h.slice(12, 16)}-${h.slice(16, 20)}-${h.slice(20)}`
}
