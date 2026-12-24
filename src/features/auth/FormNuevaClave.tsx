import { useState, type FormEvent } from 'react'
import { useMutation } from '@tanstack/react-query'
import { Aviso, Boton, BotonIcono, Campo } from '@/components/ui'
import { IconoConfirmar, IconoMostrar, IconoOcultar } from '@/components/iconos'
import { mensajeDeError } from '@/lib/errores'
import { cambiarClave, LARGO_MINIMO_CLAVE } from '@/services/auth'

function CampoClave({ etiqueta, id, valor, onCambiar, autoComplete, ayuda, minimo }: { etiqueta: string; id: string; valor: string; onCambiar: (v: string) => void; autoComplete: string; ayuda?: string; minimo?: number }) {
  const [ver, setVer] = useState(false)
  return (
    <div className="relative">
      <Campo etiqueta={etiqueta} id={id} type={ver ? 'text' : 'password'} autoComplete={autoComplete} required minLength={minimo} maxLength={72} value={valor} onChange={(e) => onCambiar(e.target.value)} ayuda={ayuda} className="pr-12" />
      <BotonIcono icono={ver ? IconoOcultar : IconoMostrar} etiqueta={ver ? 'Ocultar contraseña' : 'Mostrar contraseña'} onClick={() => setVer((v) => !v)} className="absolute top-[27px] right-0.5" />
    </div>
  )
}

/** Contraseña nueva, con repetición. `pedirActual` cuando la persona ya está adentro (no al recuperarla por email). */
export function FormNuevaClave({ email, pedirActual, onListo }: { email: string; pedirActual: boolean; onListo: () => void }) {
  const [actual, setActual] = useState('')
  const [nueva, setNueva] = useState('')
  const [repetida, setRepetida] = useState('')
  const [distintas, setDistintas] = useState(false)
  const guardar = useMutation({ mutationFn: () => cambiarClave(nueva, pedirActual ? actual : undefined), onSuccess: onListo })

  function enviar(e: FormEvent) {
    e.preventDefault()
    setDistintas(nueva !== repetida)
    if (nueva === repetida) guardar.mutate()
  }

  return (
    <form onSubmit={enviar} className="flex flex-col gap-5">
      {/* Para que el administrador de contraseñas sepa de qué cuenta es */}
      <input type="email" autoComplete="username" value={email} readOnly hidden />
      {pedirActual && <CampoClave etiqueta="Contraseña actual" id="clave-actual" autoComplete="current-password" valor={actual} onCambiar={setActual} />}
      <CampoClave etiqueta="Contraseña nueva" id="clave-nueva" autoComplete="new-password" minimo={LARGO_MINIMO_CLAVE} valor={nueva} onCambiar={setNueva} ayuda={`Al menos ${LARGO_MINIMO_CLAVE} caracteres.`} />
      <CampoClave etiqueta="Repetí la contraseña nueva" id="clave-repetida" autoComplete="new-password" valor={repetida} onCambiar={setRepetida} />
      {distintas ? <Aviso>Las contraseñas nuevas no coinciden.</Aviso> : guardar.isError && <Aviso>{mensajeDeError(guardar.error)}</Aviso>}
      <Boton type="submit" tamano="lg" icono={IconoConfirmar} cargando={guardar.isPending}>
        Guardar contraseña
      </Boton>
    </form>
  )
}
