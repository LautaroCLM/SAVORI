import { useState, type FormEvent } from 'react'
import { Link } from 'react-router-dom'
import { useMutation } from '@tanstack/react-query'
import { Aviso, Boton, Campo } from '@/components/ui'
import { IconoEnviar } from '@/components/iconos'
import { mensajeDeError } from '@/lib/errores'
import { pedirRecuperacion } from '@/services/auth'
import { MarcoAcceso } from './LoginPage'

/** "Olvidé mi contraseña": manda un email con el enlace. Nunca revela si el email tiene cuenta. */
export function RecuperarPage() {
  const [email, setEmail] = useState('')
  const pedir = useMutation({ mutationFn: () => pedirRecuperacion(email) })

  function enviar(e: FormEvent) {
    e.preventDefault()
    pedir.mutate()
  }

  return (
    <MarcoAcceso titulo="Recuperá tu contraseña" descripcion="Te mandamos un enlace por email para elegir una nueva.">
      {pedir.isSuccess ? (
        <Aviso tono="exito" titulo="Revisá tu email">
          Si {email.trim()} tiene una cuenta, en unos minutos te llega un enlace que vence en 1 hora. Mirá también en spam. Si no llega, pedile una contraseña nueva a quien te creó la cuenta.
        </Aviso>
      ) : (
        <form onSubmit={enviar} className="flex flex-col gap-5">
          <Campo etiqueta="Email" id="email" type="email" autoComplete="username" required value={email} onChange={(e) => setEmail(e.target.value)} />
          {pedir.isError && <Aviso>{mensajeDeError(pedir.error)}</Aviso>}
          <Boton type="submit" tamano="lg" icono={IconoEnviar} cargando={pedir.isPending}>
            Enviar enlace
          </Boton>
        </form>
      )}
      <p className="mt-5 border-t border-borde pt-4 text-center">
        <Link to="/login" className="text-sm font-semibold text-marca-700 underline-offset-2 hover:underline">
          Volver al ingreso
        </Link>
      </p>
    </MarcoAcceso>
  )
}
