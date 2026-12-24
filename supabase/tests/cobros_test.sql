-- =============================================================================
-- Tests de cobros offline, totales protegidos y ventas cobradas en ganancias (pgTAP)
-- =============================================================================
begin;
create extension if not exists pgtap with schema extensions;
select plan(16);

insert into auth.users (id, email, aud, role) values
  ('f1000000-0000-4000-a000-000000000001', 'admin-c@test.test', 'authenticated', 'authenticated'),
  ('f1000000-0000-4000-a000-000000000002', 'mozo-c@test.test',  'authenticated', 'authenticated');
insert into public.restaurantes (id, nombre, slug) values ('f1111111-1111-4000-a000-000000000000', 'Resto C', 'resto-c-test');
insert into public.perfiles (id, restaurante_id, nombre, rol) values
  ('f1000000-0000-4000-a000-000000000001', 'f1111111-1111-4000-a000-000000000000', 'Admin C', 'admin'),
  ('f1000000-0000-4000-a000-000000000002', 'f1111111-1111-4000-a000-000000000000', 'Mozo C',  'mozo');
insert into public.salones (id, restaurante_id, nombre) values ('f1aaaaaa-0000-4000-a000-000000000000', 'f1111111-1111-4000-a000-000000000000', 'Salón C');
insert into public.mesas (id, restaurante_id, salon_id, numero) values
  ('f1bbbbbb-0000-4000-a000-000000000001', 'f1111111-1111-4000-a000-000000000000', 'f1aaaaaa-0000-4000-a000-000000000000', 1),
  ('f1bbbbbb-0000-4000-a000-000000000002', 'f1111111-1111-4000-a000-000000000000', 'f1aaaaaa-0000-4000-a000-000000000000', 2);
insert into public.categorias (id, restaurante_id, nombre) values ('f1cccccc-0000-4000-a000-000000000000', 'f1111111-1111-4000-a000-000000000000', 'Cat C');
insert into public.productos (id, restaurante_id, categoria_id, nombre, precio, costo) values
  ('f1dddddd-0000-4000-a000-000000000000', 'f1111111-1111-4000-a000-000000000000', 'f1cccccc-0000-4000-a000-000000000000', 'Prod C', 1000, 400);

set local role authenticated;
set local request.jwt.claims to '{"sub":"f1000000-0000-4000-a000-000000000002","role":"authenticated"}';
select public.crear_pedido_mozo('f1bbbbbb-0000-4000-a000-000000000001', '[{"producto_id":"f1dddddd-0000-4000-a000-000000000000","cantidad":2}]', null, 'f1eeeeee-0000-4000-a000-000000000001');
select public.crear_pedido_mozo('f1bbbbbb-0000-4000-a000-000000000001', '[{"producto_id":"f1dddddd-0000-4000-a000-000000000000","cantidad":1}]', null, 'f1eeeeee-0000-4000-a000-000000000002');
select public.crear_pedido_mozo('f1bbbbbb-0000-4000-a000-000000000002', '[{"producto_id":"f1dddddd-0000-4000-a000-000000000000","cantidad":5}]', null, 'f1eeeeee-0000-4000-a000-000000000003');

-- ----------------------------------------------------------------------------- el mozo no altera importes
select throws_ok($$ update public.pedidos set total = 1 where id = 'f1eeeeee-0000-4000-a000-000000000001' $$, '42501', null, 'El mozo no cambia el total de un pedido');
select throws_ok($$ update public.pedidos set sesion_id = null where id = 'f1eeeeee-0000-4000-a000-000000000001' $$, '42501', null, 'El mozo no saca un pedido de su cuenta');
select is_empty($$ update public.pedido_items set producto_id = null, precio_unitario = 1 where pedido_id = 'f1eeeeee-0000-4000-a000-000000000001' returning 1 $$, 'El mozo no cambia el precio de un item');
select is_empty($$ delete from public.pedido_items where pedido_id = 'f1eeeeee-0000-4000-a000-000000000001' returning 1 $$, 'El mozo no quita items por fuera de la app');
update public.sesiones_mesa set total = 1 where mesa_id = 'f1bbbbbb-0000-4000-a000-000000000001';
select is((select total from public.sesiones_mesa where mesa_id = 'f1bbbbbb-0000-4000-a000-000000000001'), 3000::numeric, 'El total de la cuenta abierta se recalcula');
insert into public.pedidos (id, mesa_id, origen, total) values ('f1eeeeee-0000-4000-a000-000000000009', 'f1bbbbbb-0000-4000-a000-000000000002', 'mozo', 99999);
select is((select total from public.pedidos where id = 'f1eeeeee-0000-4000-a000-000000000009'), 0::numeric, 'Un pedido nuevo no puede traer un total inventado');
select lives_ok($$ update public.pedidos set notas = 'sin sal' where id = 'f1eeeeee-0000-4000-a000-000000000001' $$, 'El mozo sí puede editar las notas');

-- ----------------------------------------------------------------------------- ganancias antes de cobrar
set local request.jwt.claims to '{"sub":"f1000000-0000-4000-a000-000000000001","role":"authenticated"}';
select is_empty($$ select * from public.resumen_ganancias(current_date - 1, current_date + 1) $$, 'Lo pendiente sin cobrar no cuenta');
select throws_ok($$ update public.pedidos set total = 1 where id = 'f1eeeeee-0000-4000-a000-000000000001' $$, '42501', null, 'Tampoco el admin escribe el total a mano');

-- ----------------------------------------------------------------------------- cobro desde la cola offline
set local request.jwt.claims to '{"sub":"f1000000-0000-4000-a000-000000000002","role":"authenticated"}';
update public.pedidos set estado = 'cancelado' where id = 'f1eeeeee-0000-4000-a000-000000000002';
select lives_ok($$ update public.sesiones_mesa set cerrada_at = now() - interval '10 minutes', metodo_pago = 'efectivo'
                    where mesa_id = 'f1bbbbbb-0000-4000-a000-000000000001' and cerrada_at is null $$, 'Un cobro con hora anterior a la apertura se acepta');
select is((select cerrada_at from public.sesiones_mesa where mesa_id = 'f1bbbbbb-0000-4000-a000-000000000001'),
          (select abierta_at from public.sesiones_mesa where mesa_id = 'f1bbbbbb-0000-4000-a000-000000000001'), '…y queda con la hora de apertura');
select is((select total from public.sesiones_mesa where mesa_id = 'f1bbbbbb-0000-4000-a000-000000000001'), 2000::numeric, 'Se cobra lo vigente, sin el pedido cancelado');
select is((select estado::text from public.mesas where id = 'f1bbbbbb-0000-4000-a000-000000000001'), 'libre', 'La mesa queda libre');
update public.sesiones_mesa set cerrada_at = now() + interval '3 hours', metodo_pago = 'efectivo' where mesa_id = 'f1bbbbbb-0000-4000-a000-000000000002' and cerrada_at is null;
select ok((select cerrada_at <= now() from public.sesiones_mesa where mesa_id = 'f1bbbbbb-0000-4000-a000-000000000002'), 'Un reloj adelantado no deja un cobro en el futuro');

-- ----------------------------------------------------------------------------- ganancias después de cobrar (nadie marcó "entregado")
set local request.jwt.claims to '{"sub":"f1000000-0000-4000-a000-000000000001","role":"authenticated"}';
select is((select sum(ingresos) from public.resumen_ganancias(current_date - 1, current_date + 1)),
          (select sum(total) from public.sesiones_mesa), 'Lo cobrado sin entregar cuenta en ganancias y coincide con los cobros (sin cancelados)');
select is((select unidades from public.productos_mas_vendidos(current_date - 1, current_date + 1)), 7::bigint, 'Y en los productos más vendidos');

select * from finish();
rollback;
