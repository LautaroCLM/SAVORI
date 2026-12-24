-- =============================================================================
-- 0009 · Cobros sin conexión, totales protegidos y ventas cobradas en ganancias
-- =============================================================================
--   1. Cerrar una cuenta desde la cola offline: la hora del cobro la pone el dispositivo y puede ser
--      anterior a la apertura (si el pedido se sincronizó después) o futura (reloj mal puesto).
--      Se ajusta al rango [abierta_at, ahora] en lugar de rechazar el cobro.
--   2. El total de un pedido y de una cuenta sale SIEMPRE de los items: nadie lo escribe a mano.
--      El mozo no puede mover un pedido de cuenta ni tocar sus items por fuera de las RPC.
--   3. Ganancias cuenta lo entregado Y lo que ya se cobró (cuenta cerrada), aunque nadie haya marcado
--      el pedido como entregado. Los cancelados nunca cuentan.
-- =============================================================================

-- -----------------------------------------------------------------------------
-- 1) y 2) Cuentas: hora de cierre válida y total siempre calculado
-- -----------------------------------------------------------------------------
create or replace function public.tg_sesion_antes_de_actualizar()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if old.cerrada_at is not null then
    raise exception 'La sesión ya está cerrada' using errcode = '42501';
  end if;
  if new.mesa_id <> old.mesa_id or new.restaurante_id <> old.restaurante_id then
    raise exception 'No se puede cambiar la mesa de una sesión' using errcode = '42501';
  end if;
  if new.cerrada_at is not null then
    new.cerrada_at := greatest(least(new.cerrada_at, now()), new.abierta_at);
  end if;
  new.total := coalesce((select sum(p.total) from public.pedidos p
                         where p.sesion_id = new.id and p.estado <> 'cancelado'), 0);
  return new;
end;
$$;

-- -----------------------------------------------------------------------------
-- 2) Pedidos: el total no se escribe a mano y el mozo no mueve pedidos de cuenta
-- -----------------------------------------------------------------------------
create or replace function public.tg_proteger_pedido()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  if tg_op = 'INSERT' then
    new.total := 0;  -- lo calcula el trigger de pedido_items al agregar los items
    return new;
  end if;

  if public.mi_rol() = 'cocina'
     and (new.restaurante_id, new.mesa_id, new.sesion_id, new.origen, new.notas, new.total, new.creado_por, new.created_at)
         is distinct from
         (old.restaurante_id, old.mesa_id, old.sesion_id, old.origen, old.notas, old.total, old.creado_por, old.created_at) then
    raise exception 'La cocina solo puede cambiar el estado del pedido' using errcode = '42501';
  end if;
  if public.mi_rol() = 'mozo'
     and (new.restaurante_id, new.mesa_id, new.sesion_id, new.origen, new.creado_por, new.created_at)
         is distinct from
         (old.restaurante_id, old.mesa_id, old.sesion_id, old.origen, old.creado_por, old.created_at) then
    raise exception 'El mozo no puede mover el pedido a otra cuenta' using errcode = '42501';
  end if;
  if new.total is distinct from old.total
     and new.total <> coalesce((select sum(i.precio_unitario * i.cantidad)
                                  from public.pedido_items i where i.pedido_id = new.id), 0) then
    raise exception 'El total del pedido se calcula con sus items' using errcode = '42501';
  end if;
  return new;
end;
$$;

drop trigger proteger_pedido on public.pedidos;
create trigger proteger_pedido before insert or update on public.pedidos
  for each row execute function public.tg_proteger_pedido();

-- Los items se cargan por las RPC (crear_pedido_mozo / crear_pedido_qr). Escribirlos directo, que
-- permitiría bajar una cuenta sin cancelar nada, queda solo para el admin.
drop policy pedido_items_write on public.pedido_items;
create policy pedido_items_admin_all on public.pedido_items
  for all to authenticated
  using      (restaurante_id = (select public.mi_restaurante_id()) and (select public.mi_rol()) = 'admin')
  with check (restaurante_id = (select public.mi_restaurante_id()) and (select public.mi_rol()) = 'admin');

-- -----------------------------------------------------------------------------
-- 3) Ganancias: entregado o ya cobrado
-- -----------------------------------------------------------------------------
create or replace function public.resumen_ganancias(p_desde date, p_hasta date, p_agrupar text default 'dia')
returns table (periodo date, pedidos bigint, unidades bigint, ingresos numeric, costos numeric, ganancia numeric)
language plpgsql
stable
security definer
set search_path = ''
as $$
#variable_conflict use_column
declare
  c_tz constant text := 'America/Argentina/Buenos_Aires';
  v_resto uuid := public.mi_restaurante_id();
begin
  if v_resto is null or public.mi_rol() is distinct from 'admin' then
    raise exception 'NO_AUTORIZADO' using errcode = '42501';
  end if;
  if p_agrupar not in ('dia', 'semana', 'mes') then
    raise exception 'AGRUPACION_INVALIDA' using errcode = 'P0001';
  end if;
  if p_desde is null or p_hasta is null or p_hasta < p_desde or p_hasta - p_desde > 1100 then
    raise exception 'RANGO_INVALIDO' using errcode = 'P0001';
  end if;

  return query
  select date_trunc(case p_agrupar when 'dia' then 'day' when 'semana' then 'week' else 'month' end,
                    p.created_at at time zone c_tz)::date,
         count(distinct p.id),
         coalesce(sum(i.cantidad), 0)::bigint,
         coalesce(sum(i.precio_unitario * i.cantidad), 0),
         coalesce(sum(i.costo_unitario * i.cantidad), 0),
         coalesce(sum((i.precio_unitario - i.costo_unitario) * i.cantidad), 0)
    from public.pedidos p
    join public.pedido_items i on i.pedido_id = p.id
    left join public.sesiones_mesa s on s.id = p.sesion_id
   where p.restaurante_id = v_resto
     and p.estado <> 'cancelado'
     and (p.estado = 'entregado' or s.cerrada_at is not null)
     and (p.created_at at time zone c_tz)::date between p_desde and p_hasta
   group by 1
   order by 1;
end;
$$;

create or replace function public.productos_mas_vendidos(p_desde date, p_hasta date, p_limite integer default 10)
returns table (nombre text, unidades bigint, ingresos numeric, ganancia numeric)
language plpgsql
stable
security definer
set search_path = ''
as $$
#variable_conflict use_column
declare
  c_tz constant text := 'America/Argentina/Buenos_Aires';
  v_resto uuid := public.mi_restaurante_id();
begin
  if v_resto is null or public.mi_rol() is distinct from 'admin' then
    raise exception 'NO_AUTORIZADO' using errcode = '42501';
  end if;
  if p_desde is null or p_hasta is null or p_hasta < p_desde or p_hasta - p_desde > 1100 then
    raise exception 'RANGO_INVALIDO' using errcode = 'P0001';
  end if;

  return query
  select i.nombre_snapshot,
         sum(i.cantidad)::bigint,
         sum(i.precio_unitario * i.cantidad),
         sum((i.precio_unitario - i.costo_unitario) * i.cantidad)
    from public.pedidos p
    join public.pedido_items i on i.pedido_id = p.id
    left join public.sesiones_mesa s on s.id = p.sesion_id
   where p.restaurante_id = v_resto
     and p.estado <> 'cancelado'
     and (p.estado = 'entregado' or s.cerrada_at is not null)
     and (p.created_at at time zone c_tz)::date between p_desde and p_hasta
   group by i.nombre_snapshot
   order by 2 desc, 3 desc
   limit greatest(1, least(coalesce(p_limite, 10), 100));
end;
$$;
