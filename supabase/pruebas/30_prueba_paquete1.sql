-- Pruebas del paquete 1: DOI obligatorio y normalizado, excepción de la Comisión y
-- corrección de datos por la responsable con historial. Se ejecuta tras 20_prueba_etapa5b.sql.
\set ON_ERROR_STOP on
\set QUIET on

-- ===== DOI obligatorio y normalizado =====
select pruebas.como('d1@unesum.edu.ec') \g /dev/null
set role authenticated;
do $$
declare yo uuid := public.mi_usuario_id(); ev uuid;
begin
  -- Sin DOI no se registra un artículo (ni con una «excepción» escrita por el docente)
  perform pruebas.debe_fallar($q$insert into public.evidencias (docente_id,tipo_id,anio,datos)
     values (public.mi_usuario_id(),'q2',2026,'{"deriva_proyecto":"No","titulo":"Sin DOI","revista":"R"}')$q$, '23514');
  perform pruebas.debe_fallar($q$insert into public.evidencias (docente_id,tipo_id,anio,datos)
     values (public.mi_usuario_id(),'q2',2026,'{"deriva_proyecto":"No","titulo":"Sin DOI","revista":"R","doi_excepcion":"no tiene"}')$q$, '23514');
  -- Formato incorrecto
  perform pruebas.debe_fallar($q$insert into public.evidencias (docente_id,tipo_id,anio,datos)
     values (public.mi_usuario_id(),'q2',2026,'{"deriva_proyecto":"No","titulo":"DOI malo","revista":"R","doi":"no tengo"}')$q$, '23514');
  -- Se normaliza: «doi:» y la URL quedan como el código
  insert into public.evidencias (docente_id, tipo_id, anio, datos)
    values (yo, 'q2', 2026, '{"deriva_proyecto":"No","titulo":"Artículo uno","revista":"R","doi":"https://doi.org/10.4444/Norm.1"}') returning id into ev;
  assert (select datos ->> 'doi' from public.evidencias where id = ev) = '10.4444/Norm.1', 'DOI normalizado (URL)';
  insert into pruebas.ids values ('p1_art', ev);
  insert into public.evidencias (docente_id, tipo_id, anio, datos)
    values (yo, 'scielo', 2026, '{"deriva_proyecto":"No","titulo":"Artículo dos","revista":"R","doi":"Doi: 10.4444/norm.2"}') returning id into ev;
  assert (select datos ->> 'doi' from public.evidencias where id = ev) = '10.4444/norm.2', 'DOI normalizado (prefijo doi:)';
  insert into pruebas.ids values ('p1_art2', ev);
  -- Duplicado aunque venga escrito distinto
  perform pruebas.debe_fallar($q$insert into public.evidencias (docente_id,tipo_id,anio,datos)
     values (public.mi_usuario_id(),'q3',2026,'{"deriva_proyecto":"No","titulo":"Otro","revista":"R","doi":"doi:10.4444/NORM.1"}')$q$, '23505');
  -- Un coautor para probar la copia de las correcciones
  perform public.agregar_coautor((select id from pruebas.ids where clave = 'p1_art'),
                                 (select id from pruebas.ids where clave = 'u_d2'), 2, 'Coautor');
end $$;
reset role;

-- ===== Corrección de datos por la responsable =====
select pruebas.como('resp@unesum.edu.ec') \g /dev/null
set role authenticated;
do $$
declare ev uuid := (select id from pruebas.ids where clave = 'p1_art');
        ev2 uuid := (select id from pruebas.ids where clave = 'p1_art2');
        d2 uuid := (select id from pruebas.ids where clave = 'u_d2');
        texto text; validada uuid;
begin
  -- Sin cambios no hay nada que guardar
  perform pruebas.debe_fallar(format($q$select public.corregir_evidencia('%s', (select datos from public.evidencias where id = '%s'))$q$, ev, ev), '23514');
  -- Corrige el enlace y el DOI mal escrito (se normaliza)
  perform public.corregir_evidencia(ev,
    '{"deriva_proyecto":"No","titulo":"Artículo uno","revista":"R","doi":"doi:10.4444/Norm.1","url":"https://revista.example/art/1"}'::jsonb,
    'El enlace estaba incompleto');
  assert (select datos ->> 'url' from public.evidencias where id = ev) = 'https://revista.example/art/1', 'enlace corregido';
  assert (select estado from public.evidencias where id = ev) = 'pendiente', 'sigue pendiente';
  assert (select dedup_key from public.evidencias where id = ev) = 'articulo:|104444norm1', 'clave anti-duplicado a partir del DOI normalizado';
  -- Queda registrada: quién, qué campo, antes y después, y el motivo
  select comentario into texto from public.historial where evidencia_id = ev and comentario like 'Datos corregidos por la Comisión%' order by id desc limit 1;
  assert texto like '%Enlace al artículo: «(vacío)» → «https://revista.example/art/1»%', 'historial con el campo: ' || coalesce(texto, 'NULL');
  assert texto like '%Motivo: El enlace estaba incompleto%', 'historial con el motivo';
  assert (select actor_id from public.historial where evidencia_id = ev and comentario like 'Datos corregidos%' order by id desc limit 1) = public.mi_usuario_id(), 'historial con quien corrigió';
  -- No queda además la línea genérica «editados por el docente»
  assert not exists (select 1 from public.historial where evidencia_id = ev and comentario = 'Datos editados por el docente' and actor_id = public.mi_usuario_id()), 'sin línea genérica';
  -- La copia del coautor recibe la corrección y su propio historial
  assert (select datos ->> 'url' from public.evidencias where titular_id = ev and docente_id = d2) = 'https://revista.example/art/1', 'copia del coautor';
  assert exists (select 1 from public.historial h join public.evidencias c on c.id = h.evidencia_id
                 where c.titular_id = ev and h.comentario like 'Datos corregidos por la Comisión%'), 'historial del coautor';
  -- DOI repetido de otra evidencia del mismo docente
  perform pruebas.debe_fallar(format($q$select public.corregir_evidencia('%s', '{"deriva_proyecto":"No","titulo":"Artículo dos","revista":"R","doi":"10.4444/norm.1"}'::jsonb)$q$, ev2), '23505');
  -- Falta un campo obligatorio y formato de DOI
  perform pruebas.debe_fallar(format($q$select public.corregir_evidencia('%s', '{"deriva_proyecto":"No","revista":"R","doi":"10.4444/norm.2"}'::jsonb)$q$, ev2), '23514');
  perform pruebas.debe_fallar(format($q$select public.corregir_evidencia('%s', '{"deriva_proyecto":"No","titulo":"Artículo dos","revista":"R","doi":"no es doi"}'::jsonb)$q$, ev2), '23514');
  -- Sin DOI solo con una excepción escrita por la Comisión
  perform pruebas.debe_fallar(format($q$select public.corregir_evidencia('%s', '{"deriva_proyecto":"No","titulo":"Artículo dos","revista":"R"}'::jsonb)$q$, ev2), '23514');
  perform public.corregir_evidencia(ev2, '{"deriva_proyecto":"No","titulo":"Artículo dos","revista":"R","doi_excepcion":"La revista no asigna DOI"}'::jsonb);
  assert (select datos ->> 'doi_excepcion' from public.evidencias where id = ev2) = 'La revista no asigna DOI', 'excepción registrada';
  assert not (select datos ? 'doi' from public.evidencias where id = ev2), 'sin DOI por excepción';
  -- Una evidencia observada también se corrige; una validada no
  update public.evidencias set estado = 'observada', comentario = 'Revise el PDF' where id = ev2;
  perform public.corregir_evidencia(ev2, '{"deriva_proyecto":"No","titulo":"Artículo dos corregido","revista":"R","doi":"10.4444/norm.2"}'::jsonb);
  assert (select estado from public.evidencias where id = ev2) = 'observada', 'sigue observada';
  select id into validada from public.evidencias where estado = 'validada' and titular_id is null limit 1;
  if validada is not null then
    perform pruebas.debe_fallar(format($q$select public.corregir_evidencia('%s', '{"titulo":"x"}'::jsonb)$q$, validada), '23514');
  end if;
  -- Datos inválidos
  perform pruebas.debe_fallar(format($q$select public.corregir_evidencia('%s', '[]'::jsonb)$q$, ev), '23514');
end $$;
-- La responsable no corrige lo suyo
do $$
declare yo uuid := public.mi_usuario_id(); mia uuid;
begin
  insert into public.evidencias (docente_id, tipo_id, anio, datos)
    values (yo, 'q2', 2026, '{"deriva_proyecto":"No","titulo":"De la responsable","revista":"R","doi":"10.4444/resp.1"}') returning id into mia;
  perform pruebas.debe_fallar(format($q$select public.corregir_evidencia('%s', '{"deriva_proyecto":"No","titulo":"Cambiado","revista":"R","doi":"10.4444/resp.1"}'::jsonb)$q$, mia), '42501');
end $$;
reset role;

-- ===== El docente ve las correcciones y no puede corregir como la Comisión =====
select pruebas.como('d1@unesum.edu.ec') \g /dev/null
set role authenticated;
do $$
declare ev uuid := (select id from pruebas.ids where clave = 'p1_art');
begin
  assert exists (select 1 from public.historial where evidencia_id = ev and comentario like 'Datos corregidos por la Comisión%'), 'el docente ve la corrección en su historial';
  perform pruebas.debe_fallar(format($q$select public.corregir_evidencia('%s', '{"deriva_proyecto":"No","titulo":"Hackeo","revista":"R","doi":"10.4444/norm.1"}'::jsonb)$q$, ev), '42501');
  -- El docente tampoco puede dejar una excepción de DOI por su cuenta al editar
  perform pruebas.debe_fallar(format($q$update public.evidencias set datos = '{"deriva_proyecto":"No","titulo":"Artículo uno","revista":"R","doi_excepcion":"quiero"}' where id = '%s'$q$, ev), '23514');
end $$;
reset role;

-- La corrección conserva el DOI normalizado en los datos
do $$
begin
  assert (select count(*) from public.evidencias where datos ? 'doi' and datos ->> 'doi' ~* '^(doi:|https?://)') = 0, 'ningún DOI nuevo con prefijo';
end $$;

\echo Pruebas del paquete 1: correctas
