import { QueryClient } from '@tanstack/react-query'
import { describe, expect, it } from 'vitest'
import type { PedidoConItems, SesionAbierta } from '@/services/pedidos'
import { esSesionLocal, mostrarPedidoEncolado } from './pedidoLocal'

function preparar(sesiones: SesionAbierta[] = []) {
  const qc = new QueryClient()
  qc.setQueryData(['productos'], [{ id: 'p1', nombre: 'Empanada', precio: 2500 }])
  qc.setQueryData(['mesas'], [{ id: 'm1', numero: 3, estado: 'libre' }, { id: 'm2', numero: 4, estado: 'libre' }])
  qc.setQueryData(['sesiones', 'abiertas'], sesiones)
  return qc
}
const pedido = (id: string, cantidad = 1) => ({ id, mesaId: 'm1', items: [{ producto_id: 'p1', cantidad }], notas: '' })
const sesiones = (qc: QueryClient) => qc.getQueryData<SesionAbierta[]>(['sesiones', 'abiertas'])!
const deSesion = (qc: QueryClient, id: string) => qc.getQueryData<PedidoConItems[]>(['pedidos', 'sesion', id])

describe('mostrarPedidoEncolado', () => {
  it('abre una cuenta local en una mesa libre y la deja ocupada', () => {
    const qc = preparar()
    mostrarPedidoEncolado(qc, pedido('a', 2))
    const [s] = sesiones(qc)
    expect(esSesionLocal(s.id)).toBe(true)
    expect(s).toMatchObject({ mesa_id: 'm1', total: 5000 })
    expect(deSesion(qc, s.id)).toMatchObject([{ id: 'a', total: 5000, estado: 'pendiente', mesas: { numero: 3 } }])
    expect(qc.getQueryData(['mesas'])).toMatchObject([{ estado: 'ocupada' }, { estado: 'libre' }])
  })

  it('un segundo pedido se suma a la misma cuenta local', () => {
    const qc = preparar()
    mostrarPedidoEncolado(qc, pedido('a'))
    mostrarPedidoEncolado(qc, pedido('b'))
    expect(sesiones(qc)).toHaveLength(1)
    expect(sesiones(qc)[0].total).toBe(5000)
    expect(deSesion(qc, sesiones(qc)[0].id)).toHaveLength(2)
  })

  it('usa la cuenta del servidor si ya estaba abierta y no inventa una lista incompleta', () => {
    const qc = preparar([{ id: 's1', mesa_id: 'm1', abierta_at: '2026-01-01T00:00:00Z', total: 1000 }])
    mostrarPedidoEncolado(qc, pedido('a'))
    expect(sesiones(qc)).toMatchObject([{ id: 's1', total: 3500 }])
    expect(deSesion(qc, 's1')).toBeUndefined()
  })
})
