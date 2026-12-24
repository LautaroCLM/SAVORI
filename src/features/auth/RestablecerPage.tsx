import { useEffect, useState } from 'react'
import { Link, useNavigate } from 'react-router-dom'
import { Aviso, PantallaCargando, estiloBoton } from '@/components/ui'
import { abrirEnlaceRecuperacion } from '@/services/auth'
import { FormNuevaClave } from './FormNuevaClave'
import { MarcoAcceso } from './LoginPage'

/** Destino del enlace del email de recuperación: valida el enlace y pide la contraseña nueva. */
export function RestablecerPage() {
  const navigate = useNavigate()
  const [fragmento] = useState(() => window.location.hash)
  // undefined = validando · null = enlace vencido, usado o incompleto
  const [email, setEmail] = useState<string | null>()

  useEffect(() => {
    let activo = true
    // El enlace trae credenciales: que no queden en la barra de direcciones ni en el historial
    window.history.replaceState(window.history.state, '', window.location.pathname)
    abrirEnlaceRecuperacion(fragmento)
      .catch(() => null)
      .then((e) => activo && setEmail(e))
    return () => {
      activo = false
    }
  }, [fragmento])

  if (email === undefined) return <PantallaCargando />

  if (email === null) {
    return (
      <MarcoAcceso titulo="El enlace no sirve" descripcion="Puede haber vencido o ya se usó.">
        <div className="flex flex-col gap-5">
          <Aviso>Los enlaces para recuperar la contraseña duran 1 hora y se usan una sola vez.</Aviso>
          <Link to="/recuperar" className={estiloBoton('primario', 'lg')}>
            Pedir otro enlace
          </Link>
        </div>
      </MarcoAcceso>
    )
  }

  return (
    <MarcoAcceso titulo="Elegí tu contraseña nueva" descripcion={email}>
      <FormNuevaClave email={email} pedirActual={false} onListo={() => navigate('/', { replace: true })} />
    </MarcoAcceso>
  )
}
