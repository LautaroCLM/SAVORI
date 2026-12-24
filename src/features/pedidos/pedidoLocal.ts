import type { QueryClient } from '@tanstack/react-query'
import type { Producto } from '@/services/carta'
import type { Mesa } from '@/services/mesas'
import type { ItemNuevo, PedidoConItems, SesionAbierta } from '@/services/pedidos'

/** Cuenta abierta sin conexión: todavía no existe en el servidor (al sincronizar la reemplaza la real). */
const PREFIJO_LOCAL = 'local-'
export const esSesionLocal = (id: string) => id.startsWith(PREFIJO_LOCAL)

/**
 * Muestra en pantalla un pedido que quedó en la cola: la mesa pasa a ocupada, con su cuenta y el pedido,
 * y se puede cobrar sin esperar a que vuelva internet. Al sincronizar se descarta todo esto y vale lo del servidor.
 */
export function mostrarPedidoEncolado(
  qc: QueryClient,
  { id, mesaId, items, notas }: { id: string; mesaId: string; items: ItemNuevo[]; notas: string },
): void {
  const productos = qc.getQueryData<Producto[]>(['productos']) ?? []
  const lineas = items.map((i, n) => {
    const p = productos.find((x) => x.id === i.producto_id)
    return { id: `${id}-${n}`, nombre_snapshot: p?.nombre ?? 'Producto', precio_unitario: Number(p?.precio ?? 0), cantidad: i.cantidad, notas: null }
  })
  const total = lineas.reduce((s, l) => s + l.precio_unitario * l.cantidad, 0)
  const ahora = new Date().toISOString()

  const sesiones = qc.getQueryData<SesionAbierta[]>(['sesiones', 'abiertas']) ?? []
  const abierta = sesiones.find((s) => s.mesa_id === mesaId)
  const sesionId = abierta?.id ?? `${PREFIJO_LOCAL}${id}`
  qc.setQueryData<SesionAbierta[]>(
    ['sesiones', 'abiertas'],
    abierta
      ? sesiones.map((s) => (s.id === sesionId ? { ...s, total: Number(s.total) + total } : s))
      : [...sesiones, { id: sesionId, mesa_id: mesaId, abierta_at: ahora, total }],
  )

  const pedido: PedidoConItems = {
    id,
    mesa_id: mesaId,
    sesion_id: sesionId,
    origen: 'mozo',
    estado: 'pendiente',
    total,
    notas: notas.trim() || null,
    created_at: ahora,
    mesas: { numero: qc.getQueryData<Mesa[]>(['mesas'])?.find((m) => m.id === mesaId)?.numero ?? 0 },
    pedido_items: lineas,
  }
  qc.setQueryData<PedidoConItems[]>(['pedidos', 'activos'], (v) => [...(v ?? []), pedido])
  // Si la cuenta ya existía y sus pedidos no están en la caché, no se inventa una lista incompleta
  qc.setQueryData<PedidoConItems[]>(['pedidos', 'sesion', sesionId], (v) => (v || !abierta ? [...(v ?? []), pedido] : undefined))
  qc.setQueryData<Mesa[]>(['mesas'], (v) => v?.map((m) => (m.id === mesaId ? { ...m, estado: 'ocupada' } : m)))
}
