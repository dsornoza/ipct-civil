-- Pruebas del paquete 4: roles Decanato y Subdecanato (solo lectura, como la coordinadora).
-- Se ejecuta tras 50_prueba_paquete3.sql.
\set ON_ERROR_STOP on
\set QUIET on

insert into auth.users (email) values ('deca@unesum.edu.ec'), ('subd@unesum.edu.ec'), ('coord@unesum.edu.ec');

-- La responsable crea al Decanato y a la Subdecanato; la coordinadora existe para comparar
select pruebas.como('resp@unesum.edu.ec') \g /dev/null
set role authenticated;
do $$ begin
  insert into public.usuarios (email, nombre, rol, evaluado) values ('deca@unesum.edu.ec', 'Decano', 'decanato', false);
  insert into public.usuarios (email, nombre, rol, evaluado) values ('subd@unesum.edu.ec', 'Subdecana', 'subdecanato', false);
  insert into public.usuarios (email, nombre, rol, evaluado) values ('coord@unesum.edu.ec', 'Coordinadora', 'coordinadora', false);
  -- Puede editarlos, pero no convertirlos en responsables ni administradores
  assert pruebas.filas($q$update public.usuarios set nombre = 'Decano de la Facultad' where email = 'deca@unesum.edu.ec'$q$) = 1, 'la responsable edita al Decanato';
  perform pruebas.debe_fallar($q$update public.usuarios set rol = 'superadmin' where email = 'subd@unesum.edu.ec'$q$, '42501');
  perform pruebas.debe_fallar($q$update public.usuarios set rol = 'responsable_ipct' where email = 'deca@unesum.edu.ec'$q$, '42501');
  perform pruebas.debe_fallar($q$insert into public.usuarios (email,nombre,rol) values ('x7@unesum.edu.ec','X','rol_inexistente')$q$, '42501');
end $$;
reset role;

-- Cada rol nuevo ve lo mismo que la coordinadora y no puede modificar nada
select pruebas.como('coord@unesum.edu.ec') \g /dev/null
set role authenticated;
create temp table ref as select (select count(*) from public.evidencias) as ev, (select count(*) from public.usuarios) as us,
       (select count(*) from public.ranking(2026)) as rk, (select count(*) from public.historial) as hi,
       (select count(*) from public.comision_periodos) as co, (select count(*) from public.archivos) as ar;
grant select on ref to public;
reset role;

select pruebas.como('deca@unesum.edu.ec') \g /dev/null
set role authenticated;
do $$ begin
  assert (select count(*) from public.vincular_sesion()) = 1, 'el Decanato se vincula';
  assert (select rol from public.vincular_sesion()) = 'decanato', 'con su rol';
  assert public.puede_leer_todo() and not public.puede_cargar() and not public.puede_validar(), 'solo lectura';
  assert (select count(*) from public.evidencias) = (select ev from ref), 've las mismas evidencias que la coordinadora';
  assert (select count(*) from public.usuarios) = (select us from ref), 'y las mismas personas';
  assert (select count(*) from public.archivos) = (select ar from ref), 'y los mismos archivos';
  assert (select count(*) from public.historial) = (select hi from ref), 'y el mismo historial';
  assert (select count(*) from public.comision_periodos) = (select co from ref), 'y la lista de la Comisión';
  assert (select count(*) from public.ranking(2026)) = (select rk from ref), 've el ranking';
  assert (select count(*) from public.archivos_anio(2026)) >= 1, 'puede pedir la copia del año';
  assert (public.datos_anio(2026) ->> 'anio')::integer = 2026, 'y sus datos';
  assert pruebas.filas($q$update public.evidencias set estado = 'validada'$q$) = 0, 'no valida';
  assert pruebas.filas($q$delete from public.evidencias$q$) = 0, 'no borra';
  perform pruebas.debe_fallar($q$insert into public.evidencias (docente_id,tipo_id,anio,datos)
     values (public.mi_usuario_id(),'red',2026,'{"nombre":"R","institucion":"I"}')$q$, '23514');
  perform pruebas.debe_fallar($q$insert into public.usuarios (email,nombre,rol) values ('x6@unesum.edu.ec','X','docente')$q$, '42501');
  assert pruebas.filas($q$update public.usuarios set rol = 'superadmin' where email = 'deca@unesum.edu.ec'$q$) = 0, 'no se cambia el rol a sí mismo';
  perform pruebas.debe_fallar('select public.exportar_respaldo()', '42501');
  perform pruebas.debe_fallar('select public.fijar_periodo(2026, true)', '42501');
  perform pruebas.debe_fallar($q$select public.fijar_comision('PII-2026', jsonb_build_array(jsonb_build_object('usuario_id', public.mi_usuario_id(), 'cargo', 'responsable')))$q$, '42501');
  perform pruebas.debe_fallar(format($q$select public.corregir_evidencia('%s', '{"titulo":"x"}'::jsonb)$q$, (select id from public.evidencias limit 1)), '42501');
  perform pruebas.debe_fallar(format($q$select public.agregar_coautor('%s','%s',2,'Coautor')$q$, (select id from public.evidencias where titular_id is null limit 1), (select id from pruebas.ids where clave = 'u_d1')), '42501');
  perform pruebas.debe_fallar('select public.marcar_archivados(array[gen_random_uuid()])', '42501');
end $$;
reset role;

select pruebas.como('subd@unesum.edu.ec') \g /dev/null
set role authenticated;
do $$ begin
  assert (select rol from public.vincular_sesion()) = 'subdecanato', 'la Subdecanato se vincula';
  assert public.puede_leer_todo() and not public.puede_cargar() and not public.puede_validar(), 'solo lectura';
  assert (select count(*) from public.evidencias) = (select ev from ref), 've lo mismo que la coordinadora';
  assert (select count(*) from public.archivos_anio(2026)) >= 1, 'puede pedir la copia del año';
  assert pruebas.filas($q$update public.evidencias set estado = 'validada'$q$) = 0, 'no valida';
  perform pruebas.debe_fallar($q$insert into public.usuarios (email,nombre,rol) values ('x5@unesum.edu.ec','X','decanato')$q$, '42501');
end $$;
reset role;

-- Un docente no ve ni gestiona nada de esto; el administrador sí asigna los roles
select pruebas.como('d1@unesum.edu.ec') \g /dev/null
set role authenticated;
do $$ begin
  perform pruebas.debe_fallar($q$insert into public.usuarios (email,nombre,rol) values ('x4@unesum.edu.ec','X','decanato')$q$, '42501');
  perform pruebas.debe_fallar('select * from public.archivos_anio(2026)', '42501');
end $$;
reset role;

select pruebas.como('admin@unesum.edu.ec') \g /dev/null
set role authenticated;
do $$ begin
  insert into public.usuarios (email, nombre, rol, evaluado) values ('deca2@unesum.edu.ec', 'Otro Decano', 'decanato', false);
  assert (select count(*) from public.usuarios where rol in ('decanato','subdecanato')) = 3, 'el administrador también los crea';
end $$;
reset role;

-- Una cuenta de Decanato desactivada o vencida deja de funcionar
update public.usuarios set activo = false where email = 'subd@unesum.edu.ec';
select pruebas.como('subd@unesum.edu.ec') \g /dev/null
set role authenticated;
do $$ begin
  assert (select count(*) from public.vincular_sesion()) = 0, 'desactivada: no entra';
end $$;
reset role;
update public.usuarios set activo = true where email = 'subd@unesum.edu.ec';

\echo Pruebas del paquete 4: correctas
