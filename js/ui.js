/* Utilidades de interfaz compartidas. Los textos siempre se insertan como
   texto (nunca como HTML) para evitar inyección de código. */

// Crea un elemento: el("button", { class: "boton", onclick: fn }, "Texto")
export function el(tag, props = {}, ...hijos) {
    const e = document.createElement(tag);
    for (const [k, v] of Object.entries(props)) {
        if (k === "class") e.className = v;
        else if (k.startsWith("on")) e.addEventListener(k.slice(2), v);
        else e.setAttribute(k, v);
    }
    for (const h of hijos) e.append(h);
    return e;
}

// Muestra un mensaje en el párrafo con el id dado ("ok" en verde; si no, error). Texto vacío lo oculta.
export function aviso(id, texto, tipo) {
    const p = document.getElementById(id);
    p.textContent = texto || "";
    p.hidden = !texto;
    p.className = tipo === "ok" ? "aviso aviso-ok" : "aviso aviso-error";
}

// Llena un selector de años, del más reciente al más antiguo.
export function llenarAnios(select, desde, valor, hasta = new Date().getFullYear()) {
    select.replaceChildren();
    for (let a = hasta; a >= desde; a--) select.append(el("option", { value: a }, String(a)));
    select.value = String(valor);
}

export const fechaCorta = iso => new Date(iso).toLocaleDateString("es-EC", { year: "numeric", month: "short", day: "numeric" });
export const fechaHora = iso => new Date(iso).toLocaleString("es-EC", { dateStyle: "medium", timeStyle: "short" });

// Campo de formulario según su definición {nombre, etiqueta, tipo, requerido, opciones, ayuda}.
// El id es «prefijo + nombre» (por defecto «campo-»).
export function campoFormulario(c, valor, prefijo = "campo-") {
    const id = prefijo + c.nombre;
    let input;
    if (c.tipo === "textarea") input = el("textarea", { id, class: "campo", rows: "3" });
    else if (c.tipo === "select") {
        input = el("select", { id, class: "campo" }, el("option", { value: "" }, "Seleccione…"));
        for (const o of c.opciones || []) input.append(el("option", { value: o }, o));
    } else {
        const tipo = { url: "url", fecha: "date", numero: "number" }[c.tipo] || "text";
        input = el("input", { id, class: "campo", type: tipo });
    }
    input.name = c.nombre;
    if (c.requerido) input.required = true;
    if (valor !== undefined) input.value = valor;

    const etq = el("label", { class: "etiqueta-campo", for: id }, c.etiqueta);
    if (c.requerido) etq.append(" ", el("span", { class: "obligatorio", "aria-hidden": "true" }, "*"));
    const caja = el("div", {}, etq, input);
    if (c.ayuda) caja.append(el("p", { class: "nota" }, c.ayuda));
    if (c.tipo === "textarea") caja.style.gridColumn = "1 / -1";
    return caja;
}

// Descarga un texto como archivo. Con «bom» los CSV se abren bien (tildes) en Excel.
export function descargarTexto(nombre, contenido, mime = "text/plain", bom = false) {
    const blob = new Blob([bom ? "\ufeff" : "", contenido], { type: mime + ";charset=utf-8" });
    const url = URL.createObjectURL(blob);
    const a = el("a", { href: url, download: nombre });
    document.body.append(a);
    a.click();
    a.remove();
    setTimeout(() => URL.revokeObjectURL(url), 10_000);
}

// Descarga un Blob (p. ej. un ZIP) como archivo.
export function descargarBlob(nombre, blob) {
    const url = URL.createObjectURL(blob);
    const a = el("a", { href: url, download: nombre });
    document.body.append(a);
    a.click();
    a.remove();
    setTimeout(() => URL.revokeObjectURL(url), 60_000);
}

/* Convierte las secciones de una página (section.seccion con un h2) en bloques que se contraen y expanden.
   Recuerda en este navegador cuáles dejó abiertas. cerradas: ids de las secciones que empiezan contraídas.
   Una sección con data-fijo no se toca. Con #id en la dirección, esa sección se abre. */
export function hacerPlegables(contenedor, { pagina, cerradas = [] } = {}) {
    const hash = (window.location.hash || "").slice(1);
    const secciones = [...contenedor.querySelectorAll("section.seccion:not([data-fijo])")];
    for (const sec of secciones) {
        const h2 = sec.querySelector("h2");
        if (!h2) continue;
        const id = sec.id || h2.id;
        const clave = `plegable:${pagina}:${id}`;
        let abierta = !cerradas.includes(id);
        try { const g = localStorage.getItem(clave); if (g !== null) abierta = g === "1"; } catch { /* sin almacenamiento */ }
        if (id === hash) abierta = true;
        const resumen = el("summary", {}, h2, el("span", { class: "resumen" }));
        const cuerpo = el("div", { class: "plegable-cuerpo" }, ...sec.childNodes);
        const det = el("details", { class: "plegable" }, resumen, cuerpo);
        det.open = abierta;
        det.addEventListener("toggle", () => { try { localStorage.setItem(clave, det.open ? "1" : "0"); } catch { /* sin almacenamiento */ } });
        sec.append(det);
        sec.dataset.plegable = id;
    }
    // Índice para saltar a cada sección (la abre y baja hasta ella).
    const indice = el("ul", { class: "indice", "aria-label": "Secciones de la página" });
    for (const sec of secciones.filter(x => x.dataset.plegable)) {
        const h2 = sec.querySelector("h2");
        indice.append(el("li", {}, el("a", { href: "#" + sec.dataset.plegable, onclick: ev => {
            ev.preventDefault();
            sec.querySelector("details").open = true;
            sec.scrollIntoView({ behavior: "smooth", block: "start" });
        } }, h2.textContent)));
    }
    contenedor.prepend(indice);
}

// Texto breve junto al título de una sección plegable (por ejemplo, cuántas personas hay).
export function resumenDeSeccion(id, texto) {
    const sec = document.querySelector(`[data-plegable="${id}"]`);
    const r = sec && sec.querySelector("summary .resumen");
    if (r) r.textContent = texto ? "· " + texto : "";
}
