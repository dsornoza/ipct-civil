-- Pruebas del paquete 2: la Comisión agrega, quita y corrige coautores (y la posición del autor
-- titular), con historial. Se ejecuta tras 30_prueba_paquete1.sql.
\set ON_ERROR_STOP on
\set QUIET on

insert into pruebas.ids select 'u_d3', id from public.usuarios where email = 'd3@unesum.edu.ec' on conflict (clave) do nothing;

-- Una evidencia del docente 1 (artículo) para probar
select pruebas.como('d1@unesum.edu.ec') \g /dev/null
set role authenticated;
do $$
declare ev uuid;
begin
  insert into public.evidencias (docente_id, tipo_id, anio, datos)
    values (public.mi_usuario_id(), 'q2', 2026, '{"deriva_proyecto":"No","titulo":"Sin coautores declarados","revista":"R","doi":"10.5555/p2.1"}') returning id into ev;
  insert into pruebas.ids values ('p2_art', ev);
  insert into public.evidencias (docente_id, tipo_id, anio, datos)
    values (public.mi_usuario_id(), 'revisor', 2026, '{"institucion":"Universidad X","revista":"Revista Y","referencia":"REV-2026-1"}') returning id into ev;
  insert into pruebas.ids values ('p2_rev', ev);
end $$;
reset role;

-- ===== La Comisión agrega y corrige coautores =====
select pruebas.como('resp@unesum.edu.ec') \g /dev/null
set role authenticated;
do $$
declare ev uuid := (select id from pruebas.ids where clave = 'p2_art');
        d1 uuid := (select id from pruebas.ids where clave = 'u_d1');
        d2 uuid := (select id from pruebas.ids where clave = 'u_d2');
        d3 uuid := (select id from pruebas.ids where clave = 'u_d3');
        yo uuid := public.mi_usuario_id();
        copia uuid; texto text;
begin
  -- Agrega coautores que el docente no declaró
  copia := public.agregar_coautor(ev, d2, 2, 'Coautor');
  perform public.agregar_coautor(ev, d3, 3, 'Coautor');
  assert (select count(*) from public.evidencias where titular_id = ev) = 2, 'dos coautores';
  assert (select estado from public.evidencias where id = copia) = 'pendiente', 'la copia hereda el estado';
  assert (select datos ->> 'doi' from public.evidencias where id = copia) = '10.5555/p2.1', 'la copia hereda los datos';
  assert (select registrada_por from public.evidencias where id = copia) = yo, 'la copia queda marcada como agregada por la Comisión';
  assert exists (select 1 from public.historial where evidencia_id = ev and comentario like 'La Comisión agregó a % como coautor%'), 'historial del titular';
  assert exists (select 1 from public.historial where evidencia_id = copia and comentario = 'Agregada como coautoría por la Comisión de Investigación'), 'historial de la copia';
  -- No se agrega a sí misma, ni al titular, ni repite
  perform pruebas.debe_fallar(format($q$select public.agregar_coautor('%s','%s',9,'Coautor')$q$, ev, yo), '42501');
  perform pruebas.debe_fallar(format($q$select public.agregar_coautor('%s','%s',9,'Coautor')$q$, ev, d1), '23514');
  perform pruebas.debe_fallar(format($q$select public.agregar_coautor('%s','%s',9,'Coautor')$q$, ev, d2), '23514');
  -- Corrige posición y participación de un coautor y del autor titular
  perform public.actualizar_autoria(ev, d2, 5, 'Autor');
  assert (select autoria ->> 'posicion' from public.evidencias where id = copia) = '5', 'posición del coautor';
  assert (select autoria ->> 'participacion' from public.evidencias where id = copia) = 'Autor', 'participación del coautor';
  perform public.actualizar_autoria(ev, d1, 1, 'Autor');
  assert (select autoria ->> 'posicion' from public.evidencias where id = ev) = '1', 'posición del titular';
  select comentario into texto from public.historial where evidencia_id = ev and comentario like 'La Comisión cambió la autoría%' order by id desc limit 1;
  assert texto like '%posición — → 1%', 'historial de la autoría del titular: ' || coalesce(texto, 'NULL');
  assert (select count(*) from public.historial where evidencia_id = ev and comentario like 'La Comisión cambió la autoría%') = 2, 'dos cambios registrados';
  -- Sin cambios reales no hay línea nueva
  perform public.actualizar_autoria(ev, d1, 1, 'Autor');
  assert (select count(*) from public.historial where evidencia_id = ev and comentario like 'La Comisión cambió la autoría%') = 2, 'sin cambios no se registra';
  -- Valores inválidos
  perform pruebas.debe_fallar(format($q$select public.actualizar_autoria('%s','%s',0,'Autor')$q$, ev, d2), '23514');
  perform pruebas.debe_fallar(format($q$select public.actualizar_autoria('%s','%s',2,'Otro')$q$, ev, d2), '23514');
  -- Una persona que no es coautora
  perform pruebas.debe_fallar(format($q$select public.actualizar_autoria('%s','%s',2,'Autor')$q$, ev, (select id from public.usuarios where email = 'resp@unesum.edu.ec')), '23514');
  -- Quita un coautor
  perform public.quitar_coautor(ev, d3);
  assert (select count(*) from public.evidencias where titular_id = ev) = 1, 'queda un coautor';
  assert exists (select 1 from public.historial where evidencia_id = ev and comentario like 'La Comisión quitó a %'), 'historial de la baja';
  assert not exists (select 1 from public.historial where evidencia_id = ev and comentario = 'Un coautor se retiró de la evidencia' and actor_id = yo), 'sin la línea genérica de retiro';
  -- Una corrección de datos (paquete 1) llega a los coautores y su posición se conserva
  perform public.corregir_evidencia(ev, '{"deriva_proyecto":"No","titulo":"Sin coautores declarados","revista":"R","doi":"10.5555/p2.1","url":"https://r.example/1"}'::jsonb);
  assert (select autoria ->> 'posicion' from public.evidencias where id = copia) = '5', 'la corrección no altera la autoría';
  -- Tipos que no admiten coautores
  perform pruebas.debe_fallar(format($q$select public.agregar_coautor('%s','%s',2,'Coautor')$q$,
          (select id from pruebas.ids where clave = 'p2_rev'), d3), '23514');
end $$;
reset role;

-- ===== Reglas de separación =====
-- Un coautor no gestiona la autoría
select pruebas.como('d2@unesum.edu.ec') \g /dev/null
set role authenticated;
do $$
declare ev uuid := (select id from pruebas.ids where clave = 'p2_art'); d3 uuid := (select id from pruebas.ids where clave = 'u_d3');
begin
  perform pruebas.debe_fallar(format($q$select public.agregar_coautor('%s','%s',2,'Coautor')$q$, ev, d3), '42501');
  perform pruebas.debe_fallar(format($q$select public.actualizar_autoria('%s','%s',2,'Coautor')$q$, ev, public.mi_usuario_id()), '42501');
  -- Ve la evidencia agregada por la Comisión y su historial
  assert exists (select 1 from public.evidencias where titular_id = ev and docente_id = public.mi_usuario_id() and registrada_por is not null), 've su coautoría marcada';
end $$;
reset role;

-- El autor titular puede cambiar la posición de un coautor guardado (antes fallaba)
select pruebas.como('d1@unesum.edu.ec') \g /dev/null
set role authenticated;
do $$
declare ev uuid := (select id from pruebas.ids where clave = 'p2_art'); d2 uuid := (select id from pruebas.ids where clave = 'u_d2');
        d3 uuid := (select id from pruebas.ids where clave = 'u_d3');
begin
  perform public.actualizar_autoria(ev, d2, 3, 'Coautor');
  assert (select posicion from public.coautorias(2026) where grupo_id = ev and docente_id = d2) = 3, 'el titular cambia la posición';
  assert not exists (select 1 from public.historial where evidencia_id = ev and comentario like 'La Comisión cambió%' and actor_id = public.mi_usuario_id()), 'sin línea de la Comisión';
  perform public.agregar_coautor(ev, d3, 4, 'Coautor');
  perform public.quitar_coautor(ev, d3);
  -- El docente ve lo que hizo la Comisión
  assert exists (select 1 from public.historial where evidencia_id = ev and comentario like 'La Comisión agregó a %'), 'el docente ve el historial';
  -- La responsable pasa a ser coautora de otra evidencia: entonces no puede gestionarla
  insert into public.evidencias (docente_id, tipo_id, anio, datos)
    values (public.mi_usuario_id(), 'q2', 2026, '{"deriva_proyecto":"No","titulo":"Con la responsable como coautora","revista":"R","doi":"10.5555/p2.2"}');
  insert into pruebas.ids values ('p2_resp', (select id from public.evidencias where datos ->> 'doi' = '10.5555/p2.2'));
  perform public.agregar_coautor((select id from pruebas.ids where clave = 'p2_resp'), (select id from pruebas.ids where clave = 'u_resp'), 2, 'Coautor');
end $$;
reset role;

select pruebas.como('resp@unesum.edu.ec') \g /dev/null
set role authenticated;
do $$
declare ev uuid := (select id from pruebas.ids where clave = 'p2_resp'); d3 uuid := (select id from pruebas.ids where clave = 'u_d3');
        validada uuid;
begin
  perform pruebas.debe_fallar(format($q$select public.agregar_coautor('%s','%s',3,'Coautor')$q$, ev, d3), '42501');
  perform pruebas.debe_fallar(format($q$select public.actualizar_autoria('%s','%s',3,'Coautor')$q$, ev, d3), '42501');
  -- Lo validado no se toca
  select id into validada from public.evidencias where estado = 'validada' and titular_id is null and tipo_id in ('q1','q2','q3','q4','scielo','latindex')
    and docente_id <> public.mi_usuario_id() limit 1;
  if validada is not null then
    perform pruebas.debe_fallar(format($q$select public.agregar_coautor('%s','%s',3,'Coautor')$q$, validada, d3), '23514');
    perform pruebas.debe_fallar(format($q$select public.actualizar_autoria('%s','%s',3,'Coautor')$q$, validada, d3), '23514');
    perform pruebas.debe_fallar(format($q$select public.quitar_coautor('%s','%s')$q$, validada, d3), '23514');
  end if;
  -- Rechazada: la Comisión solo gestiona autores de evidencias pendientes u observadas
  update public.evidencias set estado = 'rechazada', comentario = 'Prueba' where id = (select id from pruebas.ids where clave = 'p2_art');
  perform pruebas.debe_fallar(format($q$select public.agregar_coautor('%s','%s',6,'Coautor')$q$, (select id from pruebas.ids where clave = 'p2_art'), d3), '23514');
  update public.evidencias set estado = 'observada', comentario = 'Prueba' where id = (select id from pruebas.ids where clave = 'p2_art');
end $$;
reset role;

-- ===== Observada sí; año cerrado: la Comisión sí, el autor no; años archivados no =====
select pruebas.como('resp@unesum.edu.ec') \g /dev/null
set role authenticated;
do $$
declare ev uuid := (select id from pruebas.ids where clave = 'p2_art'); d3 uuid := (select id from pruebas.ids where clave = 'u_d3');
begin
  update public.evidencias set estado = 'observada', comentario = 'Revise' where id = ev;
  perform public.agregar_coautor(ev, d3, 6, 'Coautor');
  perform public.quitar_coautor(ev, d3);
end $$;
select public.fijar_periodo(2026, false) \g /dev/null
do $$
declare ev uuid := (select id from pruebas.ids where clave = 'p2_art'); d3 uuid := (select id from pruebas.ids where clave = 'u_d3');
begin
  perform public.agregar_coautor(ev, d3, 6, 'Coautor');             -- la Comisión puede con la carga cerrada
  perform public.actualizar_autoria(ev, d3, 7, 'Coautor');
  perform public.quitar_coautor(ev, d3);
  assert (select count(*) from public.evidencias where titular_id = ev) = 1, 'queda el coautor original';
end $$;
reset role;

select pruebas.como('d1@unesum.edu.ec') \g /dev/null
set role authenticated;
do $$
declare ev uuid := (select id from pruebas.ids where clave = 'p2_art'); d3 uuid := (select id from pruebas.ids where clave = 'u_d3');
begin
  perform pruebas.debe_fallar(format($q$select public.agregar_coautor('%s','%s',6,'Coautor')$q$, ev, d3), '23514');   -- el autor, con la carga cerrada, no
end $$;
reset role;

select pruebas.como('resp@unesum.edu.ec') \g /dev/null
select public.fijar_periodo(2026, true) \g /dev/null
reset role;

\echo Pruebas del paquete 2: correctas
