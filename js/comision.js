/* Miembros de la Comisión de Investigación por período académico ordinario (PI-AAAA y PII-AAAA), con su
   cargo y el historial de cambios. Lógica pura (se prueba con node). Los datos están en la tabla
   «comision_periodos»: cada vez que se define o cambia la lista se guarda una versión nueva. */

export const CARGOS = { responsable: "Responsable de la Comisión", revisor: "Revisor" };

export const ordenPeriodo = p => Number(p.split("-")[1]) * 2 + (p.startsWith("PII-") ? 1 : 0);

export function periodoSiguiente(p) {
    const y = Number(p.split("-")[1]);
    return p.startsWith("PII-") ? `PI-${y + 1}` : `PII-${y}`;
}

export function periodoAnterior(p) {
    const y = Number(p.split("-")[1]);
    return p.startsWith("PII-") ? `PI-${y}` : `PII-${y - 1}`;
}

// Versiones guardadas de un período, de la más reciente a la más antigua.
export const versionesDe = (filas, periodo) => (filas || []).filter(f => f.periodo === periodo).sort((a, b) => b.id - a.id);

// Períodos que tienen alguna lista guardada, del más reciente al más antiguo.
export const periodosRegistrados = filas =>
    [...new Set((filas || []).map(f => f.periodo))].sort((a, b) => ordenPeriodo(b) - ordenPeriodo(a));

/* Miembros que rigen en un período: la última versión del propio período o, si no tiene lista, la del período
   anterior más reciente (heredado = true). Cada miembro: {usuario_id, nombre, cargo}. */
export function miembrosVigentes(filas, periodo) {
    const propias = versionesDe(filas, periodo);
    if (propias.length) return { miembros: propias[0].miembros || [], origen: periodo, version: propias[0], heredado: false };
    const previos = periodosRegistrados(filas).filter(p => ordenPeriodo(p) < ordenPeriodo(periodo));
    if (previos.length) {
        const v = versionesDe(filas, previos[0])[0];
        return { miembros: v.miembros || [], origen: previos[0], version: v, heredado: true };
    }
    return { miembros: [], origen: null, version: null, heredado: false };
}

// Mensaje de error si la lista no se puede guardar (vacío si está bien). lista: [{usuario_id, cargo}].
export function validarMiembros(lista) {
    if (!lista.length) return "Marque al menos un miembro de la Comisión.";
    const ids = lista.map(m => m.usuario_id);
    if (new Set(ids).size !== ids.length) return "Hay un miembro repetido en la lista.";
    const resp = lista.filter(m => m.cargo === "responsable").length;
    if (resp === 0) return "Elija quién es el Responsable de la Comisión: debe haber exactamente uno.";
    if (resp > 1) return "Solo puede haber un Responsable de la Comisión: los demás deben ser revisores.";
    return "";
}

// Advertencia (no impide guardar): el aval lleva cuatro firmas, tres revisores y el responsable.
export function avisoDeMiembros(lista) {
    const rev = lista.filter(m => m.cargo === "revisor").length;
    return rev < 3 ? "El aval lleva tres revisores y el responsable de la Comisión: hasta ahora hay " + rev + " revisor" + (rev === 1 ? "" : "es") + ". Si faltan, se agregan al generar cada aval." : "";
}

export function resumenMiembros(miembros) {
    const r = (miembros || []).find(m => m.cargo === "responsable");
    const rev = (miembros || []).filter(m => m.cargo === "revisor").map(m => m.nombre);
    return `${CARGOS.responsable}: ${r ? r.nombre : "—"} · Revisores: ${rev.length ? rev.join(", ") : "—"}`;
}
