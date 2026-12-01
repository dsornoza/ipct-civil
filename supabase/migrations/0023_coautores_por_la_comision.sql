-- =====================================================================
-- 0023 · Paquete 2 de ajustes del piloto
--   · El texto del campo DOI de los artículos muestra la dirección completa
--     (https://doi.org/10.…) y aclara que también se puede pegar solo el código.
--   · La responsable del IPCT y el administrador pueden agregar, quitar y corregir
--     coautores (posición y participación, también la del autor titular) en cualquier
--     evidencia pendiente u observada, aunque el docente no los haya declarado.
--     Reglas: no pueden gestionar la autoría de evidencias en las que son autores o
--     coautores, ni agregarse a sí mismos, y no se toca lo ya validado. Cada cambio queda
--     en el historial de la evidencia. El coautor agregado la ve en su cuenta marcada
--     como «agregada por la Comisión». Pueden hacerlo aunque la carga del año esté cerrada
--     (no en años archivados).
--   · Se corrige que el autor no podía cambiar la posición de un coautor ya guardado:
--     el cambio de autoría pasa por public.actualizar_autoria, que ahora lo permite al trigger.
-- Ejecutar después de 0022. Es idempotente.
-- =====================================================================

-- ---------------------------------------------------------------------
-- 1. DOI: texto del campo y del error
-- ---------------------------------------------------------------------
update public.tipos_evidencia t
   set esquema = jsonb_set(t.esquema, '{campos}', (
         select jsonb_agg(
                  case when c ->> 'nombre' = 'doi'
                       then jsonb_set(c, '{ayuda}', to_jsonb('Obligatorio. Ejemplo: https://doi.org/10.1016/j.conbuildmat.2026.130001 (puede pegar la dirección completa o solo el código que empieza con 10.). Evita duplicados.'::text))
                       else c end
                  order by ord)
           from jsonb_array_elements(t.esquema -> 'campos') with ordinality as x(c, ord)))
 where t.grupo_dedup = 'articulo';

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
            raise exception 'El DOI no tiene el formato correcto. Ejemplo: https://doi.org/10.1016/j.conbuildmat.2026.130001 o solo el código 10.1016/j.conbuildmat.2026.130001'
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
-- 2. Triggers: autoría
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

    -- Cambio de la autoría (posición y participación) mediante public.actualizar_autoria: solo cambia «autoria».
    if current_setting('ipct.autoria', true) = '1' then
        new.tipo_id := old.tipo_id;
        new.anio := old.anio;
        new.datos := old.datos;
        new.dedup_key := old.dedup_key;
        new.estado := old.estado;
        new.comentario := old.comentario;
        new.validado_por := old.validado_por;
        new.validado_en := old.validado_en;
        new.datos_validacion := old.datos_validacion;
        new.verificacion := old.verificacion;
        return new;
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
                case when new.titular_id is not null and new.registrada_por is not null then 'Agregada como coautoría por la Comisión de Investigación'
                     when new.titular_id is not null then 'Agregada como coautoría por el autor titular'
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
        if old.titular_id is not null and current_setting('ipct.autoria', true) is distinct from '1' then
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

-- Los coautores que gestiona la Comisión se pueden quitar aunque la carga del año esté cerrada.
create or replace function interno.evidencias_antes_borrar() returns trigger
language plpgsql security definer set search_path = ''
as $$
begin
    if old.registrada_por is distinct from public.mi_usuario_id()
       and current_setting('ipct.autoria', true) is distinct from '1' then
        perform interno.exigir_periodo_abierto(old.anio);
    end if;
    return old;
end;
$$;

-- ---------------------------------------------------------------------
-- 3. Quién puede gestionar la autoría de una evidencia
--    'autor'    : el autor titular (mientras la carga del año esté abierta)
--    'comision' : quien la registró a nombre del docente, o la responsable del IPCT / el
--                 administrador si no son autores ni coautores (las funciones exigen además que la
--                 evidencia esté pendiente u observada y que no esté validada)
-- ---------------------------------------------------------------------
create or replace function interno.rol_gestion_autoria(e public.evidencias) returns text
language sql stable security definer set search_path = ''
as $$
    select case
        when e.id is null or e.titular_id is not null then null
        when e.docente_id = public.mi_usuario_id() then 'autor'
        when e.registrada_por is not null and e.registrada_por = public.mi_usuario_id() and public.puede_validar() then 'comision'
        when public.puede_validar() and e.docente_id <> public.mi_usuario_id()
             and not exists (select 1 from public.evidencias c where c.titular_id = e.id and c.docente_id = public.mi_usuario_id())
        then 'comision'
        else null end
$$;

-- ---------------------------------------------------------------------
-- 4. Agregar, quitar y corregir coautores
-- ---------------------------------------------------------------------
create or replace function public.agregar_coautor(p_evidencia uuid, p_docente uuid, p_posicion integer,
                                                  p_participacion text default 'Coautor')
returns uuid
language plpgsql volatile security definer set search_path = ''
as $$
declare
    e     public.evidencias;
    t     public.tipos_evidencia;
    nuevo uuid;
    yo    uuid := public.mi_usuario_id();
    quien text;
    comision boolean;
    nombre text;
begin
    select * into e from public.evidencias where id = p_evidencia;
    quien := interno.rol_gestion_autoria(e);
    if quien is null then
        raise exception 'Solo el autor que registró la evidencia, o la Comisión (si no es autora ni coautora), pueden agregar coautores' using errcode = '42501';
    end if;
    comision := quien = 'comision';
    if e.estado = 'validada' then
        raise exception 'La evidencia ya fue validada: no se pueden agregar coautores' using errcode = '23514';
    end if;
    if quien = 'comision' and e.estado = 'rechazada' and e.registrada_por is distinct from public.mi_usuario_id() then
        raise exception 'La Comisión solo gestiona los autores de evidencias pendientes u observadas' using errcode = '23514';
    end if;
    if not comision then
        perform interno.exigir_periodo_abierto(e.anio);
    elsif exists (select 1 from public.archivos a join public.evidencias x on x.id = a.evidencia_id
                  where x.anio = e.anio and a.archivado_en is not null) then
        raise exception 'El año % ya fue archivado: no se pueden agregar coautores', e.anio using errcode = '23514';
    end if;
    select * into t from public.tipos_evidencia where id = e.tipo_id;
    if not coalesce((t.esquema ->> 'coautores')::boolean, false) then
        raise exception 'Este tipo de evidencia no admite coautores' using errcode = '23514';
    end if;
    if p_docente = e.docente_id then
        raise exception 'Esa persona ya es la autora titular de esta evidencia' using errcode = '23514';
    end if;
    if comision and p_docente = yo then
        raise exception 'No puede agregarse a sí misma como coautora: la validación de lo propio la hace otra persona' using errcode = '42501';
    end if;
    if not exists (select 1 from public.usuarios u
                   where u.id = p_docente and u.evaluado
                     and u.rol in ('docente','responsable_ipct','superadmin')) then
        raise exception 'La persona elegida no existe o no es evaluada por el IPCT' using errcode = '23514';
    end if;
    if not interno.participa(p_docente, e.anio) then
        raise exception 'Esa persona no figura entre los participantes del año %', e.anio using errcode = '23514';
    end if;
    if exists (select 1 from public.evidencias c where c.titular_id = e.id and c.docente_id = p_docente) then
        raise exception 'Esa persona ya figura como coautora' using errcode = '23514';
    end if;
    if p_participacion not in ('Autor','Coautor') then
        raise exception 'La participación debe ser Autor o Coautor' using errcode = '23514';
    end if;

    perform set_config('ipct.coautoria', '1', true);
    if comision then perform set_config('ipct.registro_comision', '1', true); end if;
    begin
        insert into public.evidencias (docente_id, tipo_id, anio, datos, titular_id, autoria)
        values (p_docente, e.tipo_id, e.anio, e.datos, e.id,
                jsonb_build_object('posicion', p_posicion, 'participacion', p_participacion))
        returning id into nuevo;
    exception when unique_violation then
        perform set_config('ipct.coautoria', '0', true);
        perform set_config('ipct.registro_comision', '0', true);
        raise exception 'Esa persona ya registró esta publicación por su cuenta (mismo DOI o título). Pídale que la elimine de su lista y vuelva a agregarla.'
            using errcode = '23514';
    end;
    perform set_config('ipct.coautoria', '0', true);
    perform set_config('ipct.registro_comision', '0', true);

    perform set_config('ipct.propagando', '1', true);
    update public.evidencias set estado = e.estado, comentario = e.comentario,
                                 datos_validacion = e.datos_validacion, verificacion = e.verificacion
     where id = nuevo;
    perform set_config('ipct.propagando', '0', true);

    if comision then
        select coalesce(u.apellidos_nombres, u.nombre) into nombre from public.usuarios u where u.id = p_docente;
        insert into public.historial (evidencia_id, docente_id, tipo_id, estado_anterior, estado_nuevo, actor_id, comentario)
        values (e.id, e.docente_id, e.tipo_id, e.estado, e.estado, yo,
                'La Comisión agregó a ' || nombre || ' como coautor (posición ' || p_posicion || ', ' || p_participacion || ')');
    end if;
    return nuevo;
end;
$$;

create or replace function public.quitar_coautor(p_evidencia uuid, p_docente uuid)
returns void
language plpgsql volatile security definer set search_path = ''
as $$
declare
    e public.evidencias;
    quien text;
    nombre text;
    borrados integer;
begin
    select * into e from public.evidencias where id = p_evidencia;
    quien := interno.rol_gestion_autoria(e);
    if quien is null then
        raise exception 'Solo el autor que registró la evidencia, o la Comisión (si no es autora ni coautora), pueden quitar coautores' using errcode = '42501';
    end if;
    if e.estado = 'validada' then
        raise exception 'La evidencia ya fue validada: no se pueden quitar coautores' using errcode = '23514';
    end if;
    if quien = 'comision' and e.estado = 'rechazada' and e.registrada_por is distinct from public.mi_usuario_id() then
        raise exception 'La Comisión solo gestiona los autores de evidencias pendientes u observadas' using errcode = '23514';
    end if;
    if quien = 'comision' then
        perform set_config('ipct.autoria', '1', true);
        delete from public.evidencias where titular_id = p_evidencia and docente_id = p_docente;
        get diagnostics borrados = row_count;
        perform set_config('ipct.autoria', '0', true);
        if borrados > 0 then
            select coalesce(u.apellidos_nombres, u.nombre) into nombre from public.usuarios u where u.id = p_docente;
            insert into public.historial (evidencia_id, docente_id, tipo_id, estado_anterior, estado_nuevo, actor_id, comentario)
            values (e.id, e.docente_id, e.tipo_id, e.estado, e.estado, public.mi_usuario_id(),
                    'La Comisión quitó a ' || nombre || ' de los coautores');
        end if;
    else
        delete from public.evidencias where titular_id = p_evidencia and docente_id = p_docente;
    end if;
end;
$$;

create or replace function public.actualizar_autoria(p_evidencia uuid, p_docente uuid, p_posicion integer, p_participacion text)
returns void
language plpgsql volatile security definer set search_path = ''
as $$
declare
    e public.evidencias;
    quien text;
    antes jsonb;
    nombre text;
    filas integer;
begin
    select * into e from public.evidencias where id = p_evidencia;
    quien := interno.rol_gestion_autoria(e);
    if quien is null then
        raise exception 'Solo el autor que registró la evidencia, o la Comisión (si no es autora ni coautora), pueden cambiar la autoría' using errcode = '42501';
    end if;
    if e.estado = 'validada' then
        raise exception 'La evidencia ya fue validada' using errcode = '23514';
    end if;
    if quien = 'comision' and e.estado = 'rechazada' and e.registrada_por is distinct from public.mi_usuario_id() then
        raise exception 'La Comisión solo gestiona los autores de evidencias pendientes u observadas' using errcode = '23514';
    end if;
    if quien = 'autor' then
        perform interno.exigir_periodo_abierto(e.anio);
    end if;
    if p_participacion not in ('Autor','Coautor') then
        raise exception 'La participación debe ser Autor o Coautor' using errcode = '23514';
    end if;
    if p_posicion is null or p_posicion < 1 or p_posicion > 99 then
        raise exception 'La posición debe estar entre 1 y 99' using errcode = '23514';
    end if;

    perform set_config('ipct.autoria', '1', true);
    if p_docente = e.docente_id then
        antes := e.autoria;
        update public.evidencias set autoria = jsonb_build_object('posicion', p_posicion, 'participacion', p_participacion)
         where id = e.id;
    else
        select c.autoria into antes from public.evidencias c where c.titular_id = e.id and c.docente_id = p_docente;
        update public.evidencias
           set autoria = jsonb_build_object('posicion', p_posicion, 'participacion', p_participacion)
         where titular_id = p_evidencia and docente_id = p_docente;
        get diagnostics filas = row_count;
        if filas = 0 then
            perform set_config('ipct.autoria', '0', true);
            raise exception 'Esa persona no figura como coautora' using errcode = '23514';
        end if;
    end if;
    perform set_config('ipct.autoria', '0', true);

    if quien = 'comision' and (antes ->> 'posicion' is distinct from p_posicion::text or antes ->> 'participacion' is distinct from p_participacion) then
        select coalesce(u.apellidos_nombres, u.nombre) into nombre from public.usuarios u where u.id = p_docente;
        insert into public.historial (evidencia_id, docente_id, tipo_id, estado_anterior, estado_nuevo, actor_id, comentario)
        values (e.id, e.docente_id, e.tipo_id, e.estado, e.estado, public.mi_usuario_id(),
                'La Comisión cambió la autoría de ' || nombre || ': posición ' || coalesce(antes ->> 'posicion', '—') || ' → ' || p_posicion
                || ', participación ' || coalesce(antes ->> 'participacion', '—') || ' → ' || p_participacion);
    end if;
end;
$$;
