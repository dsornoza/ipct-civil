-- Pruebas del paquete 3: miembros de la Comisión por período con cargo e historial.
-- Se ejecuta tras 40_prueba_paquete2.sql. Variable de psql «migraciones»: carpeta de las migraciones.
\set ON_ERROR_STOP on
\set QUIET on

-- ===== Paso de la lista anterior (ajustes) a la tabla nueva =====
insert into pruebas.ids select 'u_admin', id from public.usuarios where email = 'admin@unesum.edu.ec' on conflict (clave) do nothing;
insert into pruebas.ids select 'u_cal', id from public.usuarios where email = 'cal@unesum.edu.ec' on conflict (clave) do nothing;
update public.usuarios set activo = true where email in ('d1@unesum.edu.ec','d2@unesum.edu.ec','d3@unesum.edu.ec','resp@unesum.edu.ec');
delete from public.comision_periodos;
insert into public.ajustes (clave, valor)
  select 'comision_miembros_PI-2026', to_json(array[(select id from pruebas.ids where clave = 'u_d1'), (select id from pruebas.ids where clave = 'u_resp'),
                                                    (select id from pruebas.ids where clave = 'u_d2')])::text
  on conflict (clave) do update set valor = excluded.valor;
\set migracion :migraciones '/0024_miembros_comision_historial.sql'
\i :migracion
do $$
declare lista jsonb;
begin
  select miembros into lista from public.comision_periodos where periodo = 'PI-2026';
  assert lista is not null, 'la lista anterior pasó a la tabla';
  assert jsonb_array_length(lista) = 3, 'con sus tres miembros';
  assert (select count(*) from jsonb_array_elements(lista) x where x ->> 'cargo' = 'responsable') = 1, 'un solo responsable';
  assert (select x ->> 'usuario_id' from jsonb_array_elements(lista) x where x ->> 'cargo' = 'responsable')::uuid = (select id from pruebas.ids where clave = 'u_resp'), 'el responsable es quien tiene el rol de responsable';
  assert (select count(*) from public.comision_periodos where periodo = 'PI-2026') = 1, 'se pasa una sola vez';
end $$;
\i :migracion
do $$ begin
  assert (select count(*) from public.comision_periodos where periodo = 'PI-2026') = 1, 'sin duplicar al repetir la migración';
end $$;

-- ===== La responsable define los miembros con cargo =====
select pruebas.como('resp@unesum.edu.ec') \g /dev/null
set role authenticated;
do $$
declare d1 uuid := (select id from pruebas.ids where clave = 'u_d1'); d2 uuid := (select id from pruebas.ids where clave = 'u_d2');
        d3 uuid := (select id from pruebas.ids where clave = 'u_d3'); resp uuid := public.mi_usuario_id(); n integer;
begin
  perform public.fijar_comision('PII-2026', jsonb_build_array(
      jsonb_build_object('usuario_id', resp, 'cargo', 'responsable'),
      jsonb_build_object('usuario_id', d1, 'cargo', 'revisor'),
      jsonb_build_object('usuario_id', d2, 'cargo', 'revisor'),
      jsonb_build_object('usuario_id', d3, 'cargo', 'revisor')), 'Inicio del período');
  assert (select count(*) from public.comision_periodos where periodo = 'PII-2026') = 1, 'primera versión';
  assert (select motivo from public.comision_periodos where periodo = 'PII-2026') = 'Inicio del período', 'con su motivo';
  assert (select definido_por from public.comision_periodos where periodo = 'PII-2026') = resp, 'y quién la definió';
  assert (select x ->> 'cargo' from public.comision_periodos c, jsonb_array_elements(c.miembros) x where c.periodo = 'PII-2026' limit 1) = 'responsable', 'el responsable va primero';
  -- Sin cambios no se guarda otra versión
  perform pruebas.debe_fallar(format($q$select public.fijar_comision('PII-2026', jsonb_build_array(
      jsonb_build_object('usuario_id','%s','cargo','revisor'), jsonb_build_object('usuario_id','%s','cargo','revisor'),
      jsonb_build_object('usuario_id','%s','cargo','responsable'), jsonb_build_object('usuario_id','%s','cargo','revisor')))$q$, d3, d2, resp, d1), '23514');
  -- Un cambio (otro responsable) crea una versión nueva: queda el historial
  perform public.fijar_comision('PII-2026', jsonb_build_array(
      jsonb_build_object('usuario_id', resp, 'cargo', 'revisor'),
      jsonb_build_object('usuario_id', d1, 'cargo', 'responsable'),
      jsonb_build_object('usuario_id', d2, 'cargo', 'revisor'),
      jsonb_build_object('usuario_id', d3, 'cargo', 'revisor')));
  assert (select count(*) from public.comision_periodos where periodo = 'PII-2026') = 2, 'el historial conserva las dos versiones';
  assert (select count(*) from public.bitacora where accion = 'miembros_comision') >= 2, 'queda en la bitácora';
  -- Reglas
  perform pruebas.debe_fallar(format($q$select public.fijar_comision('PII-2026', jsonb_build_array(
      jsonb_build_object('usuario_id','%s','cargo','revisor'), jsonb_build_object('usuario_id','%s','cargo','revisor')))$q$, d1, d2), '23514');           -- sin responsable
  perform pruebas.debe_fallar(format($q$select public.fijar_comision('PII-2026', jsonb_build_array(
      jsonb_build_object('usuario_id','%s','cargo','responsable'), jsonb_build_object('usuario_id','%s','cargo','responsable')))$q$, d1, d2), '23514');     -- dos responsables
  perform pruebas.debe_fallar(format($q$select public.fijar_comision('PII-2026', jsonb_build_array(
      jsonb_build_object('usuario_id','%s','cargo','responsable'), jsonb_build_object('usuario_id','%s','cargo','revisor'), jsonb_build_object('usuario_id','%s','cargo','revisor')))$q$, d1, d2, d2), '23514');  -- repetido
  perform pruebas.debe_fallar(format($q$select public.fijar_comision('PII-2026', jsonb_build_array(
      jsonb_build_object('usuario_id','%s','cargo','responsable'), jsonb_build_object('usuario_id','00000000-0000-0000-0000-000000000001','cargo','revisor')))$q$, d1), '23514');  -- no existe
  perform pruebas.debe_fallar(format($q$select public.fijar_comision('PII-2026', jsonb_build_array(jsonb_build_object('usuario_id','%s','cargo','jefe')))$q$, d1), '23514');
  perform pruebas.debe_fallar($q$select public.fijar_comision('PII-2026', '[]'::jsonb)$q$, '23514');
  perform pruebas.debe_fallar(format($q$select public.fijar_comision('PI-1999', jsonb_build_array(jsonb_build_object('usuario_id','%s','cargo','responsable')))$q$, d1), '23514');
  perform pruebas.debe_fallar(format($q$select public.fijar_comision('PIII-2026', jsonb_build_array(jsonb_build_object('usuario_id','%s','cargo','responsable')))$q$, d1), '23514');
  -- La responsable lee el historial
  select count(*) into n from public.comision_periodos;
  assert n >= 3, 'la responsable lee las versiones';
end $$;
reset role;

-- Una persona desactivada no puede ser miembro
update public.usuarios set activo = false where email = 'd3@unesum.edu.ec';
select pruebas.como('resp@unesum.edu.ec') \g /dev/null
set role authenticated;
do $$
declare d1 uuid := (select id from pruebas.ids where clave = 'u_d1'); d3 uuid := (select id from pruebas.ids where clave = 'u_d3');
begin
  perform pruebas.debe_fallar(format($q$select public.fijar_comision('PII-2026', jsonb_build_array(
      jsonb_build_object('usuario_id','%s','cargo','responsable'), jsonb_build_object('usuario_id','%s','cargo','revisor')))$q$, d1, d3), '23514');
end $$;
reset role;
update public.usuarios set activo = true where email = 'd3@unesum.edu.ec';

-- ===== El administrador también; docentes y roles de lectura no =====
select pruebas.como('admin@unesum.edu.ec') \g /dev/null
set role authenticated;
do $$
declare d1 uuid := (select id from pruebas.ids where clave = 'u_d1');
begin
  perform public.fijar_comision('PI-2027', jsonb_build_array(jsonb_build_object('usuario_id', d1, 'cargo', 'responsable')));
  assert exists (select 1 from public.comision_periodos where periodo = 'PI-2027'), 'el administrador define y lee';
  assert (select count(*) from public.comision_periodos) >= 4, 'y ve todo el historial';
end $$;
reset role;

select pruebas.como('d1@unesum.edu.ec') \g /dev/null
set role authenticated;
do $$
declare d1 uuid := public.mi_usuario_id();
begin
  perform pruebas.debe_fallar(format($q$select public.fijar_comision('PII-2026', jsonb_build_array(jsonb_build_object('usuario_id','%s','cargo','responsable')))$q$, d1), '42501');
  assert (select count(*) from public.comision_periodos) = 0, 'un docente no ve la lista ni el historial';
  perform pruebas.debe_fallar($q$insert into public.comision_periodos (periodo, miembros) values ('PII-2026', '[]')$q$, '42501');
end $$;
reset role;

select pruebas.como('cal@unesum.edu.ec') \g /dev/null
set role authenticated;
do $$
declare d1 uuid := (select id from pruebas.ids where clave = 'u_d1');
begin
  perform pruebas.debe_fallar(format($q$select public.fijar_comision('PII-2026', jsonb_build_array(jsonb_build_object('usuario_id','%s','cargo','responsable')))$q$, d1), '42501');
  assert (select count(*) from public.comision_periodos) >= 4, 'calidad (solo lectura) ve la lista';
end $$;
reset role;

-- El respaldo incluye el historial
select pruebas.como('admin@unesum.edu.ec') \g /dev/null
set role authenticated;
do $$ begin
  assert jsonb_array_length(public.exportar_respaldo() -> 'comision_periodos') >= 4, 'el respaldo trae el historial de la Comisión';
end $$;
reset role;

\echo Pruebas del paquete 3: correctas
