-- =====================================================================
-- 0025 · Paquete 4 de ajustes del piloto: roles Decanato y Subdecanato
--   · Dos roles nuevos, «decanato» y «subdecanato», de solo lectura con el mismo acceso que
--     la coordinadora: ven todas las evidencias, archivos, ranking, informes, la lista de
--     miembros de la Comisión y pueden descargar la copia ZIP de un año (incluye cédulas).
--     No cargan ni modifican nada, no validan y no gestionan personas.
--   · La responsable del IPCT puede crearlos y editarlos (como a calidad, coordinadora y
--     director de investigación); asignar responsables y administradores sigue siendo
--     solo del administrador.
--   · Solo se agregan valores: los roles actuales y sus datos no cambian.
-- Ejecutar después de 0024. Es idempotente.
-- =====================================================================

alter table public.usuarios drop constraint if exists usuarios_rol_check;
alter table public.usuarios add constraint usuarios_rol_check
    check (rol in ('docente','responsable_ipct','calidad','coordinadora','director_investigacion','decanato','subdecanato','superadmin'));

-- Lectura de todo: responsable, calidad, coordinadora, director de investigación, decanato, subdecanato y superadmin.
create or replace function public.puede_leer_todo() returns boolean
language sql stable security definer set search_path = ''
as $$ select coalesce(public.mi_rol() in ('responsable_ipct','calidad','coordinadora','director_investigacion','decanato','subdecanato','superadmin'), false) $$;

-- La responsable gestiona a todos los roles de solo lectura (no a responsables ni administradores).
drop policy if exists usuarios_responsable_inserta on public.usuarios;
create policy usuarios_responsable_inserta on public.usuarios for insert to authenticated
    with check ((select public.mi_rol()) = 'responsable_ipct'
                and rol in ('docente','calidad','coordinadora','director_investigacion','decanato','subdecanato'));
drop policy if exists usuarios_responsable_actualiza on public.usuarios;
create policy usuarios_responsable_actualiza on public.usuarios for update to authenticated
    using ((select public.mi_rol()) = 'responsable_ipct'
           and rol in ('docente','calidad','coordinadora','director_investigacion','decanato','subdecanato'))
    with check ((select public.mi_rol()) = 'responsable_ipct'
                and rol in ('docente','calidad','coordinadora','director_investigacion','decanato','subdecanato'));
