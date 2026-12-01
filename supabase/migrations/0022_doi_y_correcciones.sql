-- =====================================================================
-- 0022 · Paquete 1 de ajustes del piloto
--   · DOI obligatorio en los artículos (con ejemplo en el texto del campo). Se normaliza
--     al guardar: «doi:10.…» o «https://doi.org/10.…» quedan como «10.…», para que la
--     detección de duplicados funcione. Las evidencias ya registradas sin DOI no se tocan
--     y se pueden validar igual; el DOI se exige al registrar o al corregir.
--   · Excepción de DOI: solo la Comisión puede registrar el motivo (datos.doi_excepcion)
--     cuando una revista no tiene DOI.
--   · La responsable del IPCT y el administrador pueden corregir los datos que cargó el
--     docente (enlaces, DOI, títulos, proyecto…) mientras la evidencia esté pendiente u
--     observada, sin devolverla. Queda registrada cada modificación (campo, valor anterior
--     y nuevo, quién, cuándo y el motivo si se escribió) en el historial de la evidencia,
--     que ve también el docente. Si el PDF está mal, se sigue observando la evidencia.
-- Ejecutar después de 0021. Es idempotente.
-- =====================================================================

-- ---------------------------------------------------------------------
-- 1. DOI: normalización
-- ---------------------------------------------------------------------
create or replace function interno.normalizar_doi(p text) returns text
language sql immutable set search_path = ''
as $$
    select btrim(regexp_replace(btrim(coalesce(p, '')), '^(doi:[[:space:]]*|https?://(dx\.)?doi\.org/)', '', 'i'))
$$;

-- ---------------------------------------------------------------------
-- 2. preparar_evidencia: normaliza el DOI, valida su formato y admite la excepción de la Comisión
-- ---------------------------------------------------------------------
create or replace function interno.preparar_evidencia(p public.evidencias)
returns public.evidencias
language plpgsql security definer set search_path = ''
as $$
declare
    t        public.tipos_evidencia;
    campo    jsonb;
    grupo    jsonb;
    nom      text;
    completo boolean;
    clave    text;
begin
    select * into t from public.tipos_evidencia where id = p.tipo_id and activo;
    if t.id is null then
        raise exception 'Tipo de evidencia inexistente o inactivo' using errcode = '23514';
    end if;

    if p.anio < interno.ajuste_int('anio_inicio', 2000) then
        raise exception 'Año de evaluación fuera del rango permitido (desde %)',
            interno.ajuste_int('anio_inicio', 2000) using errcode = '23514';
    end if;

    -- DOI: se guarda normalizado (solo el código que empieza con «10.»)
    if p.datos ? 'doi' then
        p.datos := jsonb_set(p.datos, '{doi}', to_jsonb(interno.normalizar_doi(p.datos ->> 'doi')));
        if p.datos ->> 'doi' = '' then
            p.datos := p.datos - 'doi';
        elsif p.datos ->> 'doi' !~ '^10\.[0-9]+(\.[0-9]+)*/[^[:space:]]+$' then
            raise exception 'El DOI no tiene el formato correcto. Ejemplo: 10.1016/j.conbuildmat.2026.130001 (solo el código, sin https://doi.org/)'
                using errcode = '23514';
        end if;
    end if;
    -- La excepción de DOI solo la registra la Comisión (o se copia a los coautores)
    if p.datos ? 'doi_excepcion'
       and (btrim(coalesce(p.datos ->> 'doi_excepcion', '')) = ''
            or not (public.puede_validar() or coalesce(current_setting('ipct.propagando', true), '') = '1')) then
        p.datos := p.datos - 'doi_excepcion';
    end if;

    for campo in select * from jsonb_array_elements(t.esquema -> 'campos') loop
        if (campo ->> 'requerido')::boolean is true
           and (not (campo ? 'mostrar_si')
                or (p.datos ->> (campo -> 'mostrar_si' ->> 'campo')) in
                   (select jsonb_array_elements_text(campo -> 'mostrar_si' -> 'en')))
           and not (campo ->> 'nombre' = 'doi' and p.datos ? 'doi_excepcion')
           and btrim(coalesce(p.datos ->> (campo ->> 'nombre'), '')) = '' then
            raise exception 'Falta el campo obligatorio: %', campo ->> 'etiqueta' using errcode = '23514';
        end if;
    end loop;

    p.dedup_key := null;
    for grupo in select * from jsonb_array_elements(coalesce(t.esquema -> 'dedup' -> 'grupos', '[]'::jsonb)) loop
        completo := true;
        clave := '';
        for nom in select * from jsonb_array_elements_text(grupo) loop
            if btrim(coalesce(p.datos ->> nom, '')) = '' then
                completo := false;
                exit;
            end if;
            clave := clave || '|' || interno.normalizar_clave(p.datos ->> nom);
        end loop;
        if completo then
            p.dedup_key := t.grupo_dedup || ':' || clave;
            if (t.esquema -> 'dedup' ->> 'incluye_anio')::boolean is true then
                p.dedup_key := p.dedup_key || '|' || p.anio;
            end if;
            exit;
        end if;
    end loop;
    return p;
end;
$$;

-- ---------------------------------------------------------------------
-- 3. Catálogo: DOI obligatorio en los artículos, con un ejemplo
-- ---------------------------------------------------------------------
update public.tipos_evidencia t
   set esquema = jsonb_set(t.esquema, '{campos}', (
         select jsonb_agg(
                  case when c ->> 'nombre' = 'doi'
                       then jsonb_build_object('nombre', 'doi', 'etiqueta', 'DOI', 'tipo', 'texto', 'requerido', true,
                              'ayuda', 'Obligatorio. Ejemplo: 10.1016/j.conbuildmat.2026.130001 (solo el código, sin https://doi.org/). Evita duplicados.')
                       else c end
                  order by ord)
           from jsonb_array_elements(t.esquema -> 'campos') with ordinality as x(c, ord)))
 where t.grupo_dedup = 'articulo';

-- ---------------------------------------------------------------------
-- 4. Triggers: la corrección de la Comisión (solo mediante public.corregir_evidencia)
-- ---------------------------------------------------------------------
create or replace function interno.evidencias_antes_update() returns trigger
language plpgsql security definer set search_path = ''
as $$
declare
    yo   uuid := public.mi_usuario_id();
    prop boolean := current_setting('ipct.propagando', true) = '1';
begin
    new.id := old.id;
    new.docente_id := old.docente_id;
    new.creado_en := old.creado_en;
    new.titular_id := old.titular_id;
    new.registrada_por := old.registrada_por;
    new.actualizado_en := now();

    if prop then
        return interno.preparar_evidencia(new);
    end if;

    -- Corrección de datos por la Comisión: solo cambian los datos (y la clave anti-duplicado).
    if current_setting('ipct.corrigiendo', true) = '1' and public.puede_validar() then
        new.tipo_id := old.tipo_id;
        new.anio := old.anio;
        new.estado := old.estado;
        new.comentario := old.comentario;
        new.validado_por := old.validado_por;
        new.validado_en := old.validado_en;
        new.datos_validacion := old.datos_validacion;
        new.verificacion := old.verificacion;
        new.autoria := old.autoria;
        return new;
    end if;

    -- La Comisión corrige los datos de lo que registró mientras no esté validado (como lo haría el docente).
    if old.registrada_por is not null and old.registrada_por = yo and old.titular_id is null
       and old.estado <> 'validada' and public.puede_validar()
       and (new.datos is distinct from old.datos or new.anio <> old.anio or new.tipo_id <> old.tipo_id) then
        new.estado := 'pendiente';
        new.validado_por := null;
        new.validado_en := null;
        new.comentario := null;
        new.datos_validacion := old.datos_validacion;
        new.verificacion := '[]'::jsonb;
        return interno.preparar_evidencia(new);
    end if;

    if public.puede_validar() and old.docente_id <> yo then
        if old.titular_id is not null then
            raise exception 'Es una coautoría: valide la evidencia del autor titular' using errcode = '42501';
        end if;
        if exists (select 1 from public.evidencias c where c.titular_id = old.id and c.docente_id = yo) then
            raise exception 'No puede validar una evidencia en la que usted es coautor' using errcode = '42501';
        end if;
        -- Quien registró la evidencia a nombre de otro no la resuelve: debe hacerlo otra persona.
        if old.registrada_por = yo and new.estado is distinct from old.estado then
            raise exception 'No puede validar, observar ni rechazar una evidencia que usted registró: debe resolverla otra persona' using errcode = '42501';
        end if;
        new.anio := old.anio;
        new.datos := old.datos;
        new.autoria := old.autoria;
        new.dedup_key := old.dedup_key;
        if new.tipo_id <> old.tipo_id and not exists (
               select 1 from public.tipos_evidencia a, public.tipos_evidencia b
               where a.id = old.tipo_id and b.id = new.tipo_id and b.activo and a.grupo_dedup = b.grupo_dedup) then
            raise exception 'Solo se puede reclasificar dentro del mismo tipo de producto' using errcode = '23514';
        end if;
        -- Guardar los datos sin resolver (pendiente -> pendiente) está permitido; devolver a pendiente algo ya resuelto, no.
        if new.estado = 'pendiente' and old.estado <> 'pendiente' then
            raise exception 'Solo el docente puede reenviar una evidencia a pendiente' using errcode = '42501';
        end if;
        if new.estado in ('observada','rechazada') and btrim(coalesce(new.comentario, '')) = '' then
            raise exception 'El comentario es obligatorio al observar o rechazar' using errcode = '23514';
        end if;
        if new.estado = 'validada' then
            perform interno.exigir_requisitos_validacion(new);
            new.validado_por := yo;
            new.validado_en := now();
        else
            new.validado_por := null;
            new.validado_en := null;
        end if;
        return new;
    end if;

    if old.docente_id = yo and old.estado <> 'validada' then
        if old.titular_id is not null then
            raise exception 'Los datos de una coautoría los edita el autor titular' using errcode = '42501';
        end if;
        perform interno.exigir_periodo_abierto(old.anio);
        perform interno.exigir_periodo_abierto(new.anio);
        new.estado := 'pendiente';
        new.validado_por := null;
        new.validado_en := null;
        new.comentario := null;
        new.datos_validacion := old.datos_validacion;
        new.verificacion := '[]'::jsonb;
        return interno.preparar_evidencia(new);
    end if;

    raise exception 'Operación no permitida sobre esta evidencia' using errcode = '42501';
end;
$$;

create or replace function interno.evidencias_historial() returns trigger
language plpgsql security definer set search_path = ''
as $$
declare
    es_val boolean;
    titular public.evidencias;
begin
    if tg_op = 'INSERT' then
        insert into public.historial (evidencia_id, docente_id, tipo_id, estado_anterior, estado_nuevo, actor_id, comentario)
        values (new.id, new.docente_id, new.tipo_id, null, new.estado, public.mi_usuario_id(),
                case when new.titular_id is not null then 'Agregada como coautoría por el autor titular'
                     when new.registrada_por is not null then 'Registrada por la Comisión de Investigación a nombre del docente'
                     else 'Evidencia registrada' end);
    elsif tg_op = 'UPDATE' then
        es_val := public.puede_validar() and old.docente_id is distinct from public.mi_usuario_id();
        if old.estado is distinct from new.estado then
            insert into public.historial (evidencia_id, docente_id, tipo_id, estado_anterior, estado_nuevo, actor_id, comentario)
            values (new.id, new.docente_id, new.tipo_id, old.estado, new.estado, public.mi_usuario_id(),
                    coalesce(new.comentario, case when old.registrada_por = public.mi_usuario_id() then 'Corregida por la Comisión'
                                                  else 'Reenviada por el docente' end));
        elsif current_setting('ipct.corrigiendo', true) is distinct from '1'
              and (old.datos is distinct from new.datos or old.anio <> new.anio or (old.tipo_id <> new.tipo_id and not es_val)
                   or (old.tipo_id <> new.tipo_id and old.registrada_por = public.mi_usuario_id())) then
            insert into public.historial (evidencia_id, docente_id, tipo_id, estado_anterior, estado_nuevo, actor_id, comentario)
            values (new.id, new.docente_id, new.tipo_id, old.estado, new.estado, public.mi_usuario_id(),
                    case when old.registrada_por is not null and old.registrada_por = public.mi_usuario_id()
                         then 'Datos corregidos por la Comisión (evidencia registrada por ella)'
                         else 'Datos editados por el docente' end);
        end if;
        if old.tipo_id <> new.tipo_id and es_val and old.registrada_por is distinct from public.mi_usuario_id() then
            insert into public.historial (evidencia_id, docente_id, tipo_id, estado_anterior, estado_nuevo, actor_id, comentario)
            values (new.id, new.docente_id, new.tipo_id, old.estado, new.estado, public.mi_usuario_id(),
                    'Reclasificada por la Comisión: ' ||
                    (select nombre from public.tipos_evidencia where id = old.tipo_id) || ' → ' ||
                    (select nombre from public.tipos_evidencia where id = new.tipo_id));
        end if;
    elsif tg_op = 'DELETE' then
        insert into public.historial (evidencia_id, docente_id, tipo_id, estado_anterior, estado_nuevo, actor_id, comentario)
        values (old.id, old.docente_id, old.tipo_id, old.estado, 'eliminada', public.mi_usuario_id(),
                case when old.titular_id is null then 'Evidencia eliminada'
                     else 'Se retiró de la coautoría' end);
        if old.titular_id is not null then
            select * into titular from public.evidencias where id = old.titular_id;
            if found then
                insert into public.historial (evidencia_id, docente_id, tipo_id, estado_anterior, estado_nuevo, actor_id, comentario)
                values (titular.id, titular.docente_id, titular.tipo_id, titular.estado, titular.estado, public.mi_usuario_id(),
                        'Un coautor se retiró de la evidencia');
            end if;
        end if;
        return old;
    end if;
    return new;
end;
$$;

-- ---------------------------------------------------------------------
-- 5. Corregir los datos de una evidencia (responsable del IPCT o administrador)
-- ---------------------------------------------------------------------
create or replace function public.corregir_evidencia(p_evidencia uuid, p_datos jsonb, p_motivo text default null)
returns void
language plpgsql volatile security definer set search_path = ''
as $$
declare
    yo      uuid := public.mi_usuario_id();
    e       public.evidencias;
    nuevo   public.evidencias;
    t       public.tipos_evidencia;
    k       text;
    etq     text;
    antes   text;
    despues text;
    cambios text := '';
    texto   text;
begin
    if not public.puede_validar() then
        raise exception 'Solo la responsable del IPCT o el administrador pueden corregir los datos de una evidencia' using errcode = '42501';
    end if;
    if p_datos is null or jsonb_typeof(p_datos) <> 'object' then
        raise exception 'Datos inválidos' using errcode = '23514';
    end if;
    select * into e from public.evidencias where id = p_evidencia for update;
    if not found then
        raise exception 'La evidencia no existe' using errcode = '23514';
    end if;
    if e.titular_id is not null then
        raise exception 'Es una coautoría: corrija la evidencia del autor titular' using errcode = '42501';
    end if;
    if e.docente_id = yo or exists (select 1 from public.evidencias c where c.titular_id = e.id and c.docente_id = yo) then
        raise exception 'No puede corregir una evidencia en la que usted es autor o coautor' using errcode = '42501';
    end if;
    if e.estado not in ('pendiente', 'observada') then
        raise exception 'Solo se pueden corregir evidencias pendientes u observadas' using errcode = '23514';
    end if;
    if exists (select 1 from public.archivos a join public.evidencias x on x.id = a.evidencia_id
               where x.anio = e.anio and a.archivado_en is not null) then
        raise exception 'El año % ya fue archivado: no se pueden corregir sus evidencias', e.anio using errcode = '23514';
    end if;

    select * into t from public.tipos_evidencia where id = e.tipo_id;
    nuevo := e;
    nuevo.datos := p_datos;
    nuevo := interno.preparar_evidencia(nuevo);          -- obligatorios, DOI y clave anti-duplicado

    for k in select key from (select jsonb_object_keys(e.datos) as key union select jsonb_object_keys(nuevo.datos)) s order by key loop
        antes := coalesce(e.datos ->> k, '');
        despues := coalesce(nuevo.datos ->> k, '');
        if antes <> despues then
            etq := coalesce((select c ->> 'etiqueta' from jsonb_array_elements(t.esquema -> 'campos') c where c ->> 'nombre' = k),
                            case when k = 'doi_excepcion' then 'Motivo de la excepción de DOI' else k end);
            cambios := cambios || case when cambios = '' then '' else '; ' end ||
                       etq || ': «' || coalesce(nullif(left(antes, 150), ''), '(vacío)') || '» → «' || coalesce(nullif(left(despues, 150), ''), '(vacío)') || '»';
        end if;
    end loop;
    if cambios = '' then
        raise exception 'No hay cambios que guardar' using errcode = '23514';
    end if;

    perform set_config('ipct.corrigiendo', '1', true);
    update public.evidencias set datos = nuevo.datos, dedup_key = nuevo.dedup_key where id = e.id;
    perform set_config('ipct.corrigiendo', '0', true);

    texto := 'Datos corregidos por la Comisión: ' || cambios
             || coalesce(' · Motivo: ' || nullif(btrim(p_motivo), ''), '');
    insert into public.historial (evidencia_id, docente_id, tipo_id, estado_anterior, estado_nuevo, actor_id, comentario)
    select x.id, x.docente_id, x.tipo_id, x.estado, x.estado, yo, texto
      from public.evidencias x
     where x.id = e.id or x.titular_id = e.id;
end;
$$;
revoke all on function public.corregir_evidencia(uuid, jsonb, text) from public, anon;
grant execute on function public.corregir_evidencia(uuid, jsonb, text) to authenticated;
