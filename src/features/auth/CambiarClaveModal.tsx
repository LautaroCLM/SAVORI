import { useState } from 'react'
import { Modal } from '@/components/Modal'
import { Aviso, Boton } from '@/components/ui'
import { useAuth } from './AuthProvider'
import { FormNuevaClave } from './FormNuevaClave'

export function CambiarClaveModal({ abierto, onCerrar }: { abierto: boolean; onCerrar: () => void }) {
  const { session } = useAuth()
  const [listo, setListo] = useState(false)
  function cerrar() {
    setListo(false)
    onCerrar()
  }
  return (
    <Modal abierto={abierto} onCerrar={cerrar} titulo="Cambiar contraseña" descripcion={session?.user.email} ancho="max-w-md">
      {listo ? (
        <div className="flex flex-col gap-5">
          <Aviso tono="exito" titulo="Contraseña cambiada">
            Se cerró tu sesión en los demás dispositivos. Ahí vas a tener que ingresar con la nueva.
          </Aviso>
          <Boton onClick={cerrar}>Listo</Boton>
        </div>
      ) : (
        <FormNuevaClave email={session?.user.email ?? ''} pedirActual onListo={() => setListo(true)} />
      )}
    </Modal>
  )
}
