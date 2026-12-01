-- =====================================================================
-- 0024 · Paquete 3 de ajustes del piloto: miembros de la Comisión con cargo e historial
--   · Cada período académico (PI-AAAA, PII-AAAA) guarda quiénes son los miembros de la Comisión
--     y su cargo: exactamente un «Responsable de la Comisión» y los demás «Revisores».
--   · Cada vez que se define o cambia la lista se guarda una versión nueva (quién, cuándo y
--     el motivo si se escribió): así queda el historial de miembros por período.
--   · Los define la responsable del IPCT o el administrador, desde Gestión o desde el aval; los
--     dos lugares usan la misma función (public.fijar_comision).
--   · La lista que ya estaba definida en «ajustes» (migración 0019) se pasa a la tabla nueva.
--     El cargo de Responsable se asigna a quien tiene el rol «responsable del IPCT»; revíselo en Gestión.
-- Ejecutar después de 0023. Es idempotente.
-- =====================================================================

create table if not exists public.comision_periodos (
    id           bigint generated always as identity primary key,
    periodo      text not null check (periodo ~ '^PII?-[0-9]{4}$'),
    miembros     jsonb not null,            -- [{usuario_id, nombre, cargo}] con cargo = 'responsable' | 'revisor'
    definido_por uuid references public.usuarios(id),
    definido_en  timestamptz not null default now(),
    motivo       text
);
create index if not exists comision_periodos_periodo_idx on public.comision_periodos (periodo, id desc);

alter table public.comision_periodos enable row level security;
drop policy if exists comision_periodos_lee on public.comision_periodos;
create policy comision_periodos_lee on public.comision_periodos for select to authenticated
    using ((select public.puede_leer_todo()));
grant select on public.comision_periodos to authenticated;

-- Pasa a la tabla las listas que estaban en «ajustes» (una sola vez por período).
with l as (
    select substring(a.clave from '^comision_miembros_(PII?-[0-9]{4})$') as periodo, a.valor::jsonb as ids
      from public.ajustes a
     where a.clave ~ '^comision_miembros_PII?-[0-9]{4}$' and a.valor ~ '^\['
), e as (
    select l.periodo, x.id::uuid as uid, x.ord
      from l, jsonb_array_elements_text(l.ids) with ordinality as x(id, ord)
), m as (
    select e.periodo, e.uid, u.nombre, e.ord,
           case when u.rol = 'responsable_ipct'
                     and row_number() over (partition by e.periodo, (u.rol = 'responsable_ipct') order by e.ord) = 1
                then 'responsable' else 'revisor' end as cargo
      from e join public.usuarios u on u.id = e.uid
)
insert into public.comision_periodos (periodo, miembros, motivo)
select m.periodo,
       jsonb_agg(jsonb_build_object('usuario_id', m.uid, 'nombre', m.nombre, 'cargo', m.cargo)
                 order by (m.cargo = 'revisor'), m.nombre),
       'Pasada de la lista anterior (no se guardó quién la definió)'
  from m
 group by m.periodo
having not exists (select 1 from public.comision_periodos c where c.periodo = m.periodo);

-- La función anterior (solo ids, sin cargo) se reemplaza por la nueva.
drop function if exists public.fijar_miembros_comision(text, uuid[]);

create or replace function public.fijar_comision(p_periodo text, p_miembros jsonb, p_motivo text default null)
returns void
language plpgsql volatile security definer set search_path = ''
as $$
declare
    m        jsonb;
    u        public.usuarios;
    cargo    text;
    ids      uuid[] := '{}';
    lista    jsonb := '[]'::jsonb;
    ordenada jsonb;
    anterior jsonb;
    resp     integer := 0;
begin
    if not public.puede_validar() then
        raise exception 'Solo la responsable del IPCT o el administrador pueden definir los miembros de la Comisión' using errcode = '42501';
    end if;
    if p_periodo !~ '^PII?-[0-9]{4}$'
       or split_part(p_periodo, '-', 2)::integer < interno.ajuste_int('anio_inicio', 2000)
       or split_part(p_periodo, '-', 2)::integer > extract(year from now())::integer + 5 then
        raise exception 'Período fuera del rango permitido' using errcode = '23514';
    end if;
    if p_miembros is null or jsonb_typeof(p_miembros) <> 'array' or jsonb_array_length(p_miembros) = 0 then
        raise exception 'Indique al menos un miembro de la Comisión' using errcode = '23514';
    end if;
    for m in select * from jsonb_array_elements(p_miembros) loop
        cargo := m ->> 'cargo';
        if cargo is null or cargo not in ('responsable', 'revisor') then
            raise exception 'El cargo debe ser Responsable de la Comisión o Revisor' using errcode = '23514';
        end if;
        select * into u from public.usuarios x where x.id::text = m ->> 'usuario_id' and x.activo;
        if u.id is null then
            raise exception 'Todos los miembros deben ser personas activas del sistema' using errcode = '23514';
        end if;
        if u.id = any(ids) then
            raise exception 'Un miembro está repetido en la lista' using errcode = '23514';
        end if;
        ids := ids || u.id;
        if cargo = 'responsable' then resp := resp + 1; end if;
        lista := lista || jsonb_build_object('usuario_id', u.id, 'nombre', u.nombre, 'cargo', cargo);
    end loop;
    if resp <> 1 then
        raise exception 'Debe haber exactamente un Responsable de la Comisión (hay %)', resp using errcode = '23514';
    end if;

    select jsonb_agg(x order by ((x ->> 'cargo') = 'revisor'), x ->> 'nombre') into ordenada from jsonb_array_elements(lista) x;
    select c.miembros into anterior from public.comision_periodos c where c.periodo = p_periodo order by c.id desc limit 1;
    if anterior is not null and (select jsonb_agg(x order by x ->> 'usuario_id') from jsonb_array_elements(anterior) x)
                                  = (select jsonb_agg(x order by x ->> 'usuario_id') from jsonb_array_elements(ordenada) x) then
        raise exception 'No hay cambios que guardar en la lista de ese período' using errcode = '23514';
    end if;

    insert into public.comision_periodos (periodo, miembros, definido_por, motivo)
    values (p_periodo, ordenada, public.mi_usuario_id(), nullif(btrim(coalesce(p_motivo, '')), ''));
    insert into public.bitacora (actor_id, accion, detalle)
    values (public.mi_usuario_id(), 'miembros_comision', jsonb_build_object('periodo', p_periodo, 'miembros', ordenada));
end;
$$;
revoke all on function public.fijar_comision(text, jsonb, text) from public, anon;
grant execute on function public.fijar_comision(text, jsonb, text) to authenticated;

-- El respaldo incluye el historial de miembros de la Comisión.
create or replace function public.exportar_respaldo() returns jsonb
language plpgsql stable security definer set search_path = ''
as $$
begin
    if not public.es_superadmin() then
        raise exception 'Solo el superadmin puede exportar el respaldo' using errcode = '42501';
    end if;
    return jsonb_build_object(
        'generado_en',      now(),
        'ajustes',          (select coalesce(jsonb_agg(to_jsonb(x)), '[]') from public.ajustes x),
        'niveles',          (select coalesce(jsonb_agg(to_jsonb(x)), '[]') from public.niveles x),
        'tipos_evidencia',  (select coalesce(jsonb_agg(to_jsonb(x)), '[]') from public.tipos_evidencia x),
        'usuarios',         (select coalesce(jsonb_agg(to_jsonb(x)), '[]') from public.usuarios x),
        'usuarios_anios',   (select coalesce(jsonb_agg(to_jsonb(x)), '[]') from public.usuarios_anios x),
        'evidencias',       (select coalesce(jsonb_agg(to_jsonb(x)), '[]') from public.evidencias x),
        'archivos',         (select coalesce(jsonb_agg(to_jsonb(x)), '[]') from public.archivos x),
        'historial',        (select coalesce(jsonb_agg(to_jsonb(x)), '[]') from public.historial x),
        'periodos',         (select coalesce(jsonb_agg(to_jsonb(x)), '[]') from public.periodos x),
        'comision_periodos',(select coalesce(jsonb_agg(to_jsonb(x)), '[]') from public.comision_periodos x),
        'bitacora',         (select coalesce(jsonb_agg(to_jsonb(x)), '[]') from public.bitacora x)
    );
end;
$$;
revoke all on function public.exportar_respaldo() from public, anon;
grant execute on function public.exportar_respaldo() to authenticated;
