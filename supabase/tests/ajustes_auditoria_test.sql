-- =============================================================================
-- Tests de los ajustes de la auditoría (pgTAP)
-- =============================================================================
begin;
create extension if not exists pgtap with schema extensions;
select plan(27);

insert into auth.users (id, email, aud, role) values
  ('a7000000-0000-4000-a000-000000000001', 'admin-z@test.test',  'authenticated', 'authenticated'),
  ('a7000000-0000-4000-a000-000000000002', 'mozo-z@test.test',   'authenticated', 'authenticated'),
  ('a7000000-0000-4000-a000-000000000003', 'cocina-z@test.test', 'authenticated', 'authenticated');
insert into public.restaurantes (id, nombre, slug) values ('a7111111-1111-4000-a000-000000000000', 'Resto Z', 'resto-z-test');
insert into public.perfiles (id, restaurante_id, nombre, rol) values
  ('a7000000-0000-4000-a000-000000000001', 'a7111111-1111-4000-a000-000000000000', 'Admin Z',  'admin'),
  ('a7000000-0000-4000-a000-000000000002', 'a7111111-1111-4000-a000-000000000000', 'Mozo Z',   'mozo'),
  ('a7000000-0000-4000-a000-000000000003', 'a7111111-1111-4000-a000-000000000000', 'Cocina Z', 'cocina');
insert into public.salones (id, restaurante_id, nombre) values ('a7aaaaaa-0000-4000-a000-000000000000', 'a7111111-1111-4000-a000-000000000000', 'Salón Z');
insert into public.mesas (id, restaurante_id, salon_id, numero, qr_token) values
  ('a7bbbbbb-0000-4000-a000-000000000001', 'a7111111-1111-4000-a000-000000000000', 'a7aaaaaa-0000-4000-a000-000000000000', 1, 'test-token-z-mesa-1'),
  ('a7bbbbbb-0000-4000-a000-000000000002', 'a7111111-1111-4000-a000-000000000000', 'a7aaaaaa-0000-4000-a000-000000000000', 2, 'test-token-z-mesa-2');
insert into public.categorias (id, restaurante_id, nombre) values ('a7cccccc-0000-4000-a000-000000000000', 'a7111111-1111-4000-a000-000000000000', 'Cat Z');
insert into public.productos (id, restaurante_id, categoria_id, nombre, precio, costo) values
  ('a7dddddd-0000-4000-a000-000000000000', 'a7111111-1111-4000-a000-000000000000', 'a7cccccc-0000-4000-a000-000000000000', 'Prod Z', 1000, 400);

-- ----------------------------------------------------------------------------- pedido por QR idempotente
set local role anon;
set local request.jwt.claims to '{"role":"anon"}';
select is((public.crear_pedido_qr('test-token-z-mesa-1', '[{"producto_id":"a7dddddd-0000-4000-a000-000000000000","cantidad":2}]', null, 'a7eeeeee-0000-4000-a000-000000000001') ->> 'repetido')::boolean, false, 'Primer envío por QR');
select is((public.crear_pedido_qr('test-token-z-mesa-1', '[{"producto_id":"a7dddddd-0000-4000-a000-000000000000","cantidad":2}]', null, 'a7eeeeee-0000-4000-a000-000000000001') ->> 'repetido')::boolean, true, 'El reintento devuelve el mismo pedido');
select throws_ok($$ select public.crear_pedido_qr('test-token-z-mesa-2', '[{"producto_id":"a7dddddd-0000-4000-a000-000000000000","cantidad":1}]', null, 'a7eeeeee-0000-4000-a000-000000000001') $$, 'P0001', 'ID_EN_USO', 'Desde otra mesa no se accede a ese pedido');
select throws_ok('select * from public.listar_costos()', '42501', null, 'anon no lista costos');
reset role;
select is((select count(*)::int from public.pedidos where mesa_id = 'a7bbbbbb-0000-4000-a000-000000000001'), 1, 'No se duplicó el pedido');
select is((select total from public.sesiones_mesa where mesa_id = 'a7bbbbbb-0000-4000-a000-000000000001'), 2000::numeric, 'Ni la cuenta');

-- ----------------------------------------------------------------------------- costos y stock
set local role authenticated;
set local request.jwt.claims to '{"sub":"a7000000-0000-4000-a000-000000000002","role":"authenticated"}';
select throws_ok('select costo from public.productos', '42501', null, 'El mozo no lee el costo de los productos');
select throws_ok('select costo_unitario from public.pedido_items', '42501', null, 'Ni el de los pedidos');
select is_empty('select * from public.listar_costos()', 'listar_costos no le devuelve nada');
select isnt_empty('select id, nombre, precio, stock_actual from public.productos', 'Sí ve lo que necesita para tomar pedidos');
set local request.jwt.claims to '{"sub":"a7000000-0000-4000-a000-000000000003","role":"authenticated"}';
select is_empty('select * from public.listar_costos()', 'La cocina tampoco ve costos');
set local request.jwt.claims to '{"sub":"a7000000-0000-4000-a000-000000000001","role":"authenticated"}';
select results_eq('select costo from public.listar_costos()', array[400::numeric], 'El admin ve los costos de su restaurante');
select lives_ok($$ update public.productos set costo = 450, precio = 1100 where id = 'a7dddddd-0000-4000-a000-000000000000' $$, 'El admin edita costo y precio');
select lives_ok($$ insert into public.productos (restaurante_id, categoria_id, nombre, precio, costo) values ('a7111111-1111-4000-a000-000000000000', 'a7cccccc-0000-4000-a000-000000000000', 'Nuevo', 10, 5) $$, 'El admin crea productos');
select throws_ok($$ insert into public.productos (restaurante_id, categoria_id, nombre, precio, stock_actual) values ('a7111111-1111-4000-a000-000000000000', 'a7cccccc-0000-4000-a000-000000000000', 'Trucho', 10, 50) $$, '42501', null, 'No se crea un producto con stock sin movimiento');

-- ----------------------------------------------------------------------------- cancelar después de cobrar
set local request.jwt.claims to '{"sub":"a7000000-0000-4000-a000-000000000002","role":"authenticated"}';
select public.crear_pedido_mozo('a7bbbbbb-0000-4000-a000-000000000001', '[{"producto_id":"a7dddddd-0000-4000-a000-000000000000","cantidad":1}]', null, 'a7eeeeee-0000-4000-a000-000000000002');
select throws_ok($$ update public.sesiones_mesa set cerrada_at = now() where mesa_id = 'a7bbbbbb-0000-4000-a000-000000000001' $$, 'P0001', 'FALTA_MEDIO_PAGO', 'Una cuenta con consumo no se cierra sin medio de pago');
update public.sesiones_mesa set cerrada_at = now(), metodo_pago = 'efectivo' where mesa_id = 'a7bbbbbb-0000-4000-a000-000000000001';
select throws_ok($$ update public.pedidos set estado = 'cancelado' where id = 'a7eeeeee-0000-4000-a000-000000000002' $$, 'P0001', 'CUENTA_COBRADA', 'El mozo no cancela un pedido ya cobrado');
select lives_ok($$ update public.pedidos set estado = 'entregado' where id = 'a7eeeeee-0000-4000-a000-000000000001' $$, 'Pero sí lo marca como entregado');
set local request.jwt.claims to '{"sub":"a7000000-0000-4000-a000-000000000001","role":"authenticated"}';
select lives_ok($$ update public.pedidos set estado = 'cancelado' where id = 'a7eeeeee-0000-4000-a000-000000000002' $$, 'El admin sí lo cancela');
select is((select total from public.sesiones_mesa where mesa_id = 'a7bbbbbb-0000-4000-a000-000000000001'), 2000::numeric, 'El total cobrado se corrige (3100 → 2000)');
select is((select metodo_pago::text from public.sesiones_mesa where mesa_id = 'a7bbbbbb-0000-4000-a000-000000000001' and cerrada_at is not null), 'efectivo', 'La cuenta sigue cerrada, con su medio de pago');
select is((select estado::text from public.mesas where id = 'a7bbbbbb-0000-4000-a000-000000000001'), 'libre', 'Y la mesa sigue libre');
select throws_ok($$ update public.sesiones_mesa set metodo_pago = 'otro' where mesa_id = 'a7bbbbbb-0000-4000-a000-000000000001' $$, '42501', null, 'Una cuenta cerrada no se edita directo');

-- ----------------------------------------------------------------------------- liberar una mesa sin consumo
set local request.jwt.claims to '{"sub":"a7000000-0000-4000-a000-000000000002","role":"authenticated"}';
select public.crear_pedido_mozo('a7bbbbbb-0000-4000-a000-000000000002', '[{"producto_id":"a7dddddd-0000-4000-a000-000000000000","cantidad":1}]', null, 'a7eeeeee-0000-4000-a000-000000000003');
select lives_ok($$ update public.pedidos set estado = 'cancelado' where id = 'a7eeeeee-0000-4000-a000-000000000003' $$, 'El mozo cancela el único pedido de una cuenta abierta');
select lives_ok($$ update public.sesiones_mesa set cerrada_at = now() where mesa_id = 'a7bbbbbb-0000-4000-a000-000000000002' $$, 'Una cuenta sin consumo se cierra sin medio de pago');
select is((select estado::text from public.mesas where id = 'a7bbbbbb-0000-4000-a000-000000000002'), 'libre', 'Y la mesa queda libre');
reset role;
select lives_ok($$ delete from auth.users where id = 'a7000000-0000-4000-a000-000000000002' $$, 'Se puede borrar un usuario que abrió cuentas ya cerradas');

select * from finish();
rollback;
