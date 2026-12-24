-- =============================================================================
-- 0010 · Ajustes de la auditoría
-- =============================================================================
--   1. Cancelar un pedido de una cuenta ya cobrada corrige el total cobrado. Solo lo puede hacer el admin.
--   2. Liberar una mesa sin consumo cierra la cuenta sin medio de pago; con consumo, el medio es obligatorio.
--   3. Los costos solo los ve el admin (listar_costos y los reportes de ganancias).
--   4. stock_actual solo cambia por pedidos o por registrar_movimiento_stock: siempre queda el movimiento.
--   5. crear_pedido_qr acepta un ID del cliente: reintentar un envío no duplica el pedido.
--
-- Errores nuevos (campo `message`): CUENTA_COBRADA, FALTA_MEDIO_PAGO, ID_EN_USO
-- =============================================================================

-- -----------------------------------------------------------------------------
-- 1) y 2) Cuentas
-- -----------------------------------------------------------------------------
create or replace function public.tg_sesion_antes_de_actualizar()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if old.cerrada_at is not null and (
       pg_trigger_depth() < 2  -- escritura directa: una cuenta cerrada no se toca
       or (new.cerrada_at, new.metodo_pago, new.abierta_at) is distinct from (old.cerrada_at, old.metodo_pago, old.abierta_at)
     ) then
    raise exception 'La sesión ya está cerrada' using errcode = '42501';
  end if;
  if new.mesa_id <> old.mesa_id or new.restaurante_id <> old.restaurante_id then
    raise exception 'No se puede cambiar la mesa de una sesión' using errcode = '42501';
  end if;
  new.total := coalesce((select sum(p.total) from public.pedidos p
                         where p.sesion_id = new.id and p.estado <> 'cancelado'), 0);
  if old.cerrada_at is null and new.cerrada_at is not null then
    new.cerrada_at := greatest(least(new.cerrada_at, now()), new.abierta_at);
    if new.metodo_pago is null and new.total > 0 then
      raise exception 'FALTA_MEDIO_PAGO' using errcode = 'P0001';
    end if;
  end if;
  return new;
end;
$$;

-- El total de la cuenta sigue a sus pedidos, también después de cobrada (una cancelación es una devolución)
create or replace function public.tg_total_sesion_abierta()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if new.sesion_id is not null then
    update public.sesiones_mesa s
       set total = coalesce((select sum(p.total) from public.pedidos p
                              where p.sesion_id = s.id and p.estado <> 'cancelado'), 0)
     where s.id = new.sesion_id;
  end if;
  return null;
end;
$$;

create or replace function public.tg_cancelar_pedido_cobrado()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  -- mi_rol() es NULL para service_role: no aplica
  if public.mi_rol() <> 'admin'
     and exists (select 1 from public.sesiones_mesa s where s.id = new.sesion_id and s.cerrada_at is not null) then
    raise exception 'CUENTA_COBRADA' using errcode = 'P0001';
  end if;
  return new;
end;
$$;
revoke execute on function public.tg_cancelar_pedido_cobrado() from public, anon, authenticated;

create trigger cancelar_pedido_cobrado before update of estado on public.pedidos
  for each row when (new.estado = 'cancelado' and old.estado <> 'cancelado')
  execute function public.tg_cancelar_pedido_cobrado();

-- -----------------------------------------------------------------------------
-- 3) y 4) Permisos por columna
-- OJO: una columna nueva en productos o pedido_items necesita su propio GRANT, y desde la app no se puede
-- usar select('*') en estas tablas.
-- -----------------------------------------------------------------------------
revoke select, insert, update on public.productos from authenticated;
grant select (id, restaurante_id, categoria_id, nombre, descripcion, precio, imagen_url, disponible,
              controla_stock, stock_actual, stock_minimo, orden, created_at, updated_at)
  on public.productos to authenticated;
grant insert (id, restaurante_id, categoria_id, nombre, descripcion, precio, costo, imagen_url, disponible,
              controla_stock, stock_minimo, orden)
  on public.productos to authenticated;
grant update (categoria_id, nombre, descripcion, precio, costo, imagen_url, disponible,
              controla_stock, stock_minimo, orden)
  on public.productos to authenticated;

revoke select on public.pedido_items from authenticated;
grant select (id, restaurante_id, pedido_id, producto_id, nombre_snapshot, precio_unitario, cantidad, notas, created_at)
  on public.pedido_items to authenticated;

-- Costos del restaurante. Para mozo y cocina devuelve vacío (la app llama igual para todos los roles).
create or replace function public.listar_costos()
returns table (producto_id uuid, costo numeric)
language sql
stable
security definer
set search_path = ''
as $$
  select p.id, p.costo
    from public.productos p
   where p.restaurante_id = (select public.mi_restaurante_id())
     and (select public.mi_rol()) = 'admin';
$$;
revoke execute on function public.listar_costos() from public, anon;
grant  execute on function public.listar_costos() to authenticated;

-- -----------------------------------------------------------------------------
-- 5) Pedido por QR idempotente
-- -----------------------------------------------------------------------------
drop function public.crear_pedido_qr(text, jsonb, text);

create or replace function public.crear_pedido_qr(
  p_token text,
  p_items jsonb,
  p_notas text default null,
  p_id uuid default null
)
returns jsonb
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  -- Anti-spam: máximo N pedidos QR por mesa dentro de la ventana
  c_max_pedidos  constant integer  := 5;
  c_ventana      constant interval := interval '10 minutes';
  c_max_items    constant integer  := 30;
  c_max_cantidad constant integer  := 50;

  v_mesa      record;
  v_previo    record;
  v_sesion_id uuid;
  v_pedido_id uuid;
  v_total     numeric(12,2);
  v_n_items   integer;
  v_n_validos integer;
begin
  -- 1) Mesa + restaurante activo. FOR UPDATE serializa pedidos simultáneos de
  --    la misma mesa (anti-spam exacto y una sola sesión abierta).
  select m.id, m.restaurante_id
    into v_mesa
    from public.mesas m
    join public.restaurantes r on r.id = m.restaurante_id
   where m.qr_token = p_token
     and r.activo
     for update of m;

  if not found then
    raise exception 'QR_INVALIDO' using errcode = 'P0001';
  end if;

  -- Idempotencia: si ese pedido ya entró en esta mesa (reintento), se devuelve tal cual
  if p_id is not null then
    select id, total, mesa_id into v_previo from public.pedidos where id = p_id;
    if found then
      if v_previo.mesa_id <> v_mesa.id then
        raise exception 'ID_EN_USO' using errcode = 'P0001';
      end if;
      return jsonb_build_object('pedido_id', v_previo.id, 'total', v_previo.total, 'repetido', true);
    end if;
  end if;

  -- 2) Anti-spam
  if (select count(*) from public.pedidos
       where mesa_id = v_mesa.id
         and origen = 'qr'
         and created_at > now() - c_ventana) >= c_max_pedidos then
    raise exception 'DEMASIADOS_PEDIDOS' using errcode = 'P0001',
      hint = format('Máximo %s pedidos cada %s', c_max_pedidos, c_ventana);
  end if;

  -- 3) Validar forma de los items
  if p_items is null or jsonb_typeof(p_items) <> 'array' then
    raise exception 'ITEMS_INVALIDOS' using errcode = 'P0001';
  end if;
  v_n_items := jsonb_array_length(p_items);
  if v_n_items = 0 or v_n_items > c_max_items then
    raise exception 'ITEMS_INVALIDOS' using errcode = 'P0001';
  end if;
  if exists (
    select 1 from jsonb_array_elements(p_items) e
    where case  -- CASE garantiza el orden de evaluación (evita errores de cast)
      when jsonb_typeof(e) is distinct from 'object' then true
      when jsonb_typeof(e -> 'producto_id') is distinct from 'string' then true
      when (e ->> 'producto_id') !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' then true
      when jsonb_typeof(e -> 'cantidad') is distinct from 'number' then true
      when e ? 'notas' and jsonb_typeof(e -> 'notas') not in ('string', 'null') then true
      else (e ->> 'cantidad')::numeric <> floor((e ->> 'cantidad')::numeric)
           or (e ->> 'cantidad')::numeric not between 1 and c_max_cantidad
    end
  ) then
    raise exception 'ITEMS_INVALIDOS' using errcode = 'P0001';
  end if;

  -- 4) Todos los productos deben ser de ESTE restaurante, estar disponibles
  --    y pertenecer a una categoría activa
  select count(*)
    into v_n_validos
    from jsonb_array_elements(p_items) e
    join public.productos p
      on p.id = (e ->> 'producto_id')::uuid
     and p.restaurante_id = v_mesa.restaurante_id
     and p.disponible
    join public.categorias c on c.id = p.categoria_id and c.activa;

  if v_n_validos <> v_n_items then
    raise exception 'PRODUCTO_NO_DISPONIBLE' using errcode = 'P0001';
  end if;

  -- 5) Stock (solo productos con controla_stock). El descuento lo hace el trigger stock_items.
  if exists (
    select 1
      from (select (e ->> 'producto_id')::uuid as producto_id,
                   sum((e ->> 'cantidad')::integer) as cantidad
              from jsonb_array_elements(p_items) e
             group by 1) pedido
      join public.productos p on p.id = pedido.producto_id
     where p.controla_stock and p.stock_actual < pedido.cantidad
  ) then
    raise exception 'SIN_STOCK' using errcode = 'P0001';
  end if;

  -- 6) Sesión de mesa: reutiliza la abierta o abre una nueva
  select id into v_sesion_id
    from public.sesiones_mesa
   where mesa_id = v_mesa.id and cerrada_at is null;

  if v_sesion_id is null then
    insert into public.sesiones_mesa (restaurante_id, mesa_id)
    values (v_mesa.restaurante_id, v_mesa.id)
    returning id into v_sesion_id;
  end if;

  -- La mesa queda ocupada aunque alguien la haya marcado libre a mano
  update public.mesas set estado = 'ocupada' where id = v_mesa.id and estado <> 'ocupada';

  -- 7) Pedido + items. Precio/costo/nombre los completa el trigger desde la base.
  insert into public.pedidos (id, restaurante_id, mesa_id, sesion_id, origen, notas)
  values (coalesce(p_id, gen_random_uuid()), v_mesa.restaurante_id, v_mesa.id, v_sesion_id, 'qr',
          nullif(left(trim(p_notas), 500), ''))
  returning id into v_pedido_id;

  insert into public.pedido_items (pedido_id, producto_id, cantidad, notas,
                                   nombre_snapshot, precio_unitario)
  select v_pedido_id,
         (e ->> 'producto_id')::uuid,
         (e ->> 'cantidad')::integer,
         nullif(left(trim(e ->> 'notas'), 200), ''),
         '', 0   -- placeholders: los pisa el trigger preparar_pedido_item
    from jsonb_array_elements(p_items) e;

  select total into v_total from public.pedidos where id = v_pedido_id;

  return jsonb_build_object('pedido_id', v_pedido_id, 'total', v_total, 'repetido', false);
end;
$$;

revoke execute on function public.crear_pedido_qr(text, jsonb, text, uuid) from public;
grant  execute on function public.crear_pedido_qr(text, jsonb, text, uuid) to anon, authenticated;
