/* Editor de los miembros de la Comisión: una fila por persona con casilla y cargo. Lo usan «Gestión» y el aval
   (los dos guardan con la misma función de la base de datos). */
import { el } from "./ui.js";
import { CARGOS } from "./comision.js";

// usuarios: personas activas {id, nombre}; miembros: [{usuario_id, cargo}] marcados al inicio.
export function pintarEditor(contenedor, usuarios, miembros) {
    const cargos = new Map((miembros || []).map(m => [m.usuario_id, m.cargo]));
    contenedor.replaceChildren(...usuarios.map(u => {
        const marca = el("input", { type: "checkbox", value: u.id, "aria-label": u.nombre });
        marca.checked = cargos.has(u.id);
        const cargo = el("select", { class: "campo", "aria-label": `Cargo de ${u.nombre}` },
            el("option", { value: "revisor" }, CARGOS.revisor), el("option", { value: "responsable" }, CARGOS.responsable));
        cargo.value = cargos.get(u.id) || "revisor";
        cargo.hidden = !marca.checked;
        marca.addEventListener("change", () => { cargo.hidden = !marca.checked; });
        const fila = el("div", { class: "fila-miembro" }, el("label", {}, marca, " ", u.nombre), cargo);
        fila.dataset.nombre = u.nombre.toLowerCase();
        return fila;
    }));
}

// Lo marcado: [{usuario_id, cargo}].
export function leerEditor(contenedor) {
    return [...contenedor.querySelectorAll(".fila-miembro")]
        .filter(f => f.querySelector("input").checked)
        .map(f => ({ usuario_id: f.querySelector("input").value, cargo: f.querySelector("select").value }));
}

// Muestra solo las filas cuyo nombre contiene el texto (las marcadas siempre se ven).
export function filtrarEditor(contenedor, texto) {
    const q = (texto || "").trim().toLowerCase();
    for (const f of contenedor.querySelectorAll(".fila-miembro")) {
        f.hidden = Boolean(q) && !f.dataset.nombre.includes(q) && !f.querySelector("input").checked;
    }
}
