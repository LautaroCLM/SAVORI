/**
 * Pone una contraseña nueva a un usuario que no puede recuperarla por email.
 *
 *   npm run restablecer-clave -- --email juan@laparrilla.com [--password "..."]
 */
import { parseArgs } from 'node:util'
import { clienteAdmin, fallar, generarPassword, validarEmail, validarPassword } from './_admin.ts'

const { values } = parseArgs({ options: { email: { type: 'string' }, password: { type: 'string' } } })

const email = values.email?.trim().toLowerCase()
if (!email) fallar('Uso: npm run restablecer-clave -- --email x@y.com [--password ...]')
validarEmail(email)
const password = values.password ?? generarPassword()
validarPassword(password)

const supabase = clienteAdmin()

let usuarioId: string | undefined
for (let page = 1; !usuarioId; page++) {
  const { data, error } = await supabase.auth.admin.listUsers({ page, perPage: 1000 })
  if (error) fallar(error.message)
  usuarioId = data.users.find((u) => u.email?.toLowerCase() === email)?.id
  if (data.users.length < 1000) break
}
if (!usuarioId) fallar(`No existe un usuario con el email ${email}.`)

const { error } = await supabase.auth.admin.updateUserById(usuarioId, { password })
if (error) fallar(`No se pudo cambiar la contraseña: ${error.message}`)

console.log(`
✔ Contraseña cambiada
  Email:      ${email}
  ${values.password ? 'Contraseña: (la que indicaste)' : `Contraseña: ${password}   ← guardala, no se vuelve a mostrar`}
  Pedile que la cambie al ingresar (botón "Cambiar contraseña").
`)
