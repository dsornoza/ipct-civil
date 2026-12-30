/* Página «Mis evidencias»: menú de tipos, formulario dinámico con PDF y lista propia. */
import { sb } from "./cliente.js";
import { el, aviso, fechaCorta, fechaHora } from "./ui.js";
import { etiquetaCorta, construirMenuTipos, construirArchivos, filaCoautor, construirAutoria, construirCampos, leerFormulario } from "./formulario.js";
import { iniciarPagina } from "./comun.js";
import { ESTADOS, puedeCargar, resumenEvidencia, resumenExtra, mensajeError, agruparCoautorias, textoPeriodo }
    from "./catalogo.js";
import { cargarEvolucion, cargarDetalle, cargarNiveles, cargarFuente, agruparDetalle, siguienteNivel, estimulosDe, porcentajeBarra, INDICADORES }
    from "./puntaje.js";
import { generarReporteDocente } from "./pdf.js";
import { cargarCatalogo, listarMias, crearEvidencia, actualizarEvidencia, eliminarEvidencia, urlFirmada,
         buscarDocentes, cargarCoautorias, aniosVisibles, historialDe }
    from "./evidencias.js";

const CFG = window.IPCT_CONFIG;
const $ = id => document.getElementById(id);
const anioActual = new Date().getFullYear();

let perfil, catalogo = [], tiposPorId = {}, niveles = [], fuente = "";
let puntajeActual = null;           // datos del año mostrado, para el PDF
let editando = null;                 // evidencia en edición o null si se registra una nueva
let docentes = [];                   // docentes a quienes se puede agregar como coautores
let grupos = {};                     // coautorías del año mostrado, por grupo
let periodo = { abierto: true };     // estado de la carga del año de la lista
let anios = [];                      // años habilitados alguna vez: {anio, abierto, cierra_el}

function abrirFormulario(tipo, evidencia) {
    editando = evidencia || null;
    const datos = (evidencia && evidencia.datos) || {};
    construirCampos(tipo, datos);
    $("titulo-form").textContent = (evidencia ? "Corregir: " : "Nueva evidencia: ") + tipo.nombre;
    construirArchivos(tipo, evidencia);
    construirAutoria(tipo, evidencia, docentes);
    $("btn-guardar").textContent = evidencia ? "Guardar y reenviar a validación" : "Guardar evidencia";
    $("sel-tipo").value = tipo.id;
    $("sel-tipo").disabled = Boolean(evidencia);
    if (evidencia) $("sel-anio-form").value = String(evidencia.anio);
    else if ([...$("sel-anio-form").options].some(o => o.value === $("sel-anio").value)) $("sel-anio-form").value = $("sel-anio").value;
    aviso("mensaje-form", "");
    $("formulario").hidden = false;
    $("formulario").scrollIntoView({ behavior: "smooth", block: "start" });
}

function cerrarFormulario() {
    editando = null;
    $("formulario").hidden = true;
    $("sel-tipo").disabled = !anios.some(a => a.abierto);
    $("sel-tipo").value = "";
    $("info-tipo").textContent = "";
}

async function guardar(ev) {
    ev.preventDefault();
    const tipo = tiposPorId[$("sel-tipo").value];
    if (!tipo) return aviso("mensaje-form", "Seleccione el tipo de actividad.");
    const lectura = await leerFormulario(tipo, { editando, docentes, maxBytes: CFG.MAX_PDF_BYTES });
    if (!lectura) return;
    const { datos, archivos, autoria, coautores } = lectura;
    const anio = parseInt($("sel-anio-form").value, 10);

    $("btn-guardar").disabled = true;
    aviso("mensaje-form", "Guardando…", "ok");
    try {
        if (editando) await actualizarEvidencia(sb, CFG, { evidencia: editando, anio, datos, autoria, archivos, coautores });
        else await crearEvidencia(sb, CFG, { perfilId: perfil.id, tipoId: tipo.id, anio, datos, autoria, archivos, coautores: coautores || [] });
        const hecho = editando ? "Evidencia corregida y enviada a validación." : "Evidencia registrada. Quedó pendiente de validación.";
        cerrarFormulario();
        $("sel-anio").value = String(anio);
        await refrescarLista();
        aviso("mensaje-lista", hecho, "ok");
    } catch (e) {
        if (e.creada) {          // la evidencia se guardó; solo falló algo secundario
            cerrarFormulario();
            await refrescarLista();
            aviso("mensaje-lista", `${e.parcial} ${mensajeError(e)}`);
        } else {
            aviso("mensaje-form", (e.parcial ? e.parcial + " " : "") + mensajeError(e));
        }
    } finally {
        $("btn-guardar").disabled = false;
    }
}

// ---------- lista ----------
const etiquetaDeRol = (e, a) => {
    const def = ((e.tipo && e.tipo.esquema && e.tipo.esquema.archivos) || []).find(x => x.rol === a.rol);
    return def ? etiquetaCorta(def.etiqueta) : (a.origen === "validador" ? "Adjunto" : "Archivo");
};

function filaEvidencia(e) {
    const miGrupo = grupos[e.titular_id || e.id] || [];
    const titular = miGrupo.find(m => m.es_titular);
    const coautoria = Boolean(e.titular_id);
    const puedeEditar = e.estado !== "validada" && periodo.abierto && !coautoria;
    const acciones = el("td", { class: "acciones" });
    if (puedeEditar) {
        acciones.append(
            el("button", { class: "boton boton-secundario boton-chico", type: "button", onclick: () => abrirFormulario(tiposPorId[e.tipo_id], conCoautores(e, miGrupo)) }, e.estado === "pendiente" ? "Editar" : "Corregir"),
            " ",
            el("button", { class: "boton boton-peligro boton-chico", type: "button", onclick: () => borrar(e) }, "Eliminar"));
    } else if (coautoria && e.estado !== "validada" && periodo.abierto) {
        acciones.append(el("button", { class: "boton boton-peligro boton-chico", type: "button", onclick: () => borrar(e, true) }, "No soy coautor"));
    }
    const detalle = el("div", {}, resumenEvidencia(e.datos, e.tipo && e.tipo.esquema));
    const extra = resumenExtra(e.datos, e.tipo);
    if (extra) detalle.append(el("div", { class: "nota" }, extra));
    if (e.registrada_por && !coautoria) detalle.append(el("div", { class: "nota" }, "Registrada por la Comisión de Investigación a su nombre."));
    if (coautoria && titular) {
        const quien = e.registrada_por ? "la Comisión de Investigación" : titular.nombre;
        detalle.append(el("div", { class: "nota" }, `Coautoría agregada por ${quien}. Titular: ${titular.nombre}. Su posición: ${(e.autoria && e.autoria.posicion) || "—"}.`));
    }
    else if (miGrupo.length > 1) {
        const otros = miGrupo.filter(m => !m.es_titular).map(m => `${m.nombre} (${m.posicion || "—"})`).join(", ");
        detalle.append(el("div", { class: "nota" }, `Coautores: ${otros}.`));
    }
    const tr = el("tr", {},
        el("td", {}, e.tipo ? e.tipo.nombre : e.tipo_id),
        el("td", {}, detalle),
        el("td", {}, e.tipo ? String(e.tipo.puntos) : ""),
        el("td", {}, el("span", { class: "estado estado-" + e.estado }, ESTADOS[e.estado] || e.estado)),
        acciones);
    const filas = [tr];

    // Archivos propios y adjuntos de la Comisión
    if (e.archivos.length) {
        const caja = el("div", { class: "fila-botones" }, el("strong", {}, "Archivos: "));
        for (const a of e.archivos) {
            caja.append(el("button", { class: "boton boton-secundario boton-chico", type: "button", onclick: () => verArchivo(a) },
                (a.origen === "validador" ? "Comisión · " : "") + etiquetaDeRol(e, a) + (a.archivado_en ? " (archivado)" : "")));
        }
        filas.push(el("tr", { class: "comentario" }, el("td", { colspan: "5" }, caja)));
    }
    if (e.comentario) {
        filas.push(el("tr", { class: "comentario" },
            el("td", { colspan: "5" }, el("strong", {}, "Comentario de la validación: "), e.comentario)));
    }
    filas.push(filaHistorial(e));
    return filas;
}

// Historial de la evidencia (cambios de estado y correcciones de la Comisión), que se carga al abrirlo.
function filaHistorial(e) {
    const lista = el("ul", { class: "historial" }, el("li", {}, "Cargando…"));
    const detalles = el("details", {}, el("summary", {}, "Historial de la evidencia"), lista);
    let cargado = false;
    detalles.addEventListener("toggle", async () => {
        if (!detalles.open || cargado) return;
        cargado = true;
        try {
            const hist = await historialDe(sb, e.id);
            lista.replaceChildren(...hist.map(h => el("li", {},
                `${fechaHora(h.fecha)} · ${h.actor_id === perfil.id ? "Usted" : "Comisión o sistema"} · `,
                h.estado_anterior && h.estado_anterior !== h.estado_nuevo ? `${ESTADOS[h.estado_anterior] || h.estado_anterior} → ` : "",
                ESTADOS[h.estado_nuevo] || h.estado_nuevo,
                h.comentario ? ` · ${h.comentario}` : "")));
        } catch (err) {
            cargado = false;
            lista.replaceChildren(el("li", {}, "No se pudo cargar el historial. " + mensajeError(err)));
        }
    });
    return el("tr", { class: "comentario" }, el("td", { colspan: "5" }, detalles));
}

// Agrega a la evidencia la lista de coautores guardados (para editarla en el formulario).
function conCoautores(e, miGrupo) {
    return { ...e, coautores: miGrupo.filter(m => !m.es_titular).map(m => ({
        docente_id: m.docente_id, nombre: m.nombre, posicion: m.posicion, participacion: m.participacion })) };
}

// Años que el docente puede ver (los habilitados alguna vez) y años en que puede registrar (los abiertos).
async function refrescarAnios() {
    try { anios = await aniosVisibles(sb); } catch { anios = []; }
    if (!anios.length) anios = [{ anio: anioActual, abierto: false, cierra_el: null }];
    const abiertos = anios.filter(a => a.abierto && a.participa !== false);
    const lista = $("sel-anio"), form = $("sel-anio-form");
    const listaPrevia = lista.value, formPrevio = form.value;

    lista.replaceChildren(...anios.map(a => el("option", { value: a.anio }, a.anio + (a.abierto ? "" : " (cerrado)"))));
    form.replaceChildren(...abiertos.map(a => el("option", { value: a.anio }, String(a.anio))));
    lista.value = anios.some(a => String(a.anio) === listaPrevia) ? listaPrevia : String((abiertos[0] || anios[0]).anio);
    if (abiertos.some(a => String(a.anio) === formPrevio)) form.value = formPrevio;

    const sinAbiertos = abiertos.length === 0;
    $("sel-tipo").disabled = sinAbiertos;
    form.disabled = sinAbiertos;
    const sinParticipar = sinAbiertos && anios.some(a => a.abierto);
    const texto = sinParticipar ? "Usted no figura entre los participantes de ningún año abierto. Si debería figurar, avise a la responsable del IPCT."
                : sinAbiertos ? "No hay años habilitados para registrar evidencias. La responsable del IPCT los habilita."
                              : textoPeriodo(abiertos.find(a => String(a.anio) === form.value) || abiertos[0], (abiertos.find(a => String(a.anio) === form.value) || abiertos[0]).anio);
    $("aviso-periodo").textContent = texto || "";
    $("aviso-periodo").hidden = !texto;
    $("aviso-periodo").className = "aviso " + (sinAbiertos ? "aviso-error" : "");
    if (sinAbiertos) cerrarFormulario();
}

async function refrescarLista() {
    try {
        await refrescarAnios();
        const anio = parseInt($("sel-anio").value, 10);
        periodo = anios.find(a => a.anio === anio) || { abierto: false };
        const [lista, coautorias] = await Promise.all([listarMias(sb, perfil.id, anio), cargarCoautorias(sb, anio)]);
        grupos = agruparCoautorias(coautorias);
        $("filas").replaceChildren(...lista.flatMap(filaEvidencia));
        $("vacio").hidden = lista.length > 0;
        aviso("mensaje-lista", "");
    } catch (e) {
        aviso("mensaje-lista", "No se pudo cargar la lista. " + mensajeError(e));
    }
    refrescarPuntaje();
}

async function verArchivo(a) {
    if (a.archivado_en) {
        return aviso("mensaje-lista", `Este archivo se archivó fuera del sistema el ${fechaCorta(a.archivado_en)} para liberar espacio. Si lo necesita, pídalo a la Comisión de Investigación.`);
    }
    // Se abre la pestaña antes de la petición para que el navegador no la bloquee.
    const ventana = window.open("", "_blank");
    try {
        const url = await urlFirmada(sb, CFG, a.ruta);
        if (ventana) { ventana.opener = null; ventana.location.href = url; } else window.location.href = url;
    } catch (err) {
        if (ventana) ventana.close();
        aviso("mensaje-lista", "No se pudo abrir el archivo. " + mensajeError(err));
    }
}

async function borrar(e, retiro = false) {
    const pregunta = retiro
        ? "¿Retirarse de esta coautoría? La evidencia dejará de aparecer en su cuenta y el autor será avisado."
        : "¿Eliminar esta evidencia y sus archivos? Esta acción no se puede deshacer.";
    if (!window.confirm(pregunta)) return;
    try {
        await eliminarEvidencia(sb, CFG, e);
        if (editando && editando.id === e.id) cerrarFormulario();
        await refrescarLista();
        aviso("mensaje-lista", retiro ? "Se retiró de la coautoría." : "Evidencia eliminada.", "ok");
    } catch (err) {
        aviso("mensaje-lista", "No se pudo completar la acción. " + mensajeError(err));
    }
}

// ---------- puntaje validado ----------
async function refrescarPuntaje() {
    const anio = parseInt($("sel-anio").value, 10);
    $("puntaje-anio").textContent = `· ${anio}`;
    try {
        const [evolucion, detalle] = await Promise.all([cargarEvolucion(sb, perfil.id), cargarDetalle(sb, perfil.id, anio)]);
        const fila = evolucion.find(e => e.anio === anio) || { ii: 0, iid: 0, ivs: 0, total: 0, nivel: "Sin nivel" };
        const grupos = agruparDetalle(detalle, tiposPorId);
        puntajeActual = { anio, fila, grupos };
        pintarPuntaje(fila, grupos);
        pintarEvolucion(evolucion, anio);
        aviso("mensaje-puntaje", "");
    } catch (e) {
        aviso("mensaje-puntaje", "No se pudo cargar su puntaje. " + mensajeError(e));
    }
}

function pintarPuntaje(fila, grupos) {
    $("p-total").textContent = String(fila.total);
    $("p-nivel").textContent = fila.nivel;
    $("p-nivel").className = "estado " + (fila.nivel === "Sin nivel" ? "estado-pendiente" : "estado-validada");

    const sig = siguienteNivel(fila.total, niveles);
    if (sig) {
        const previos = niveles.map(n => n.min_puntos).filter(m => m < sig.min);
        const desde = previos.length ? Math.max(...previos) : 0;
        $("p-progreso").style.width = Math.min(100, Math.max(0, ((fila.total - desde) / (sig.min - desde)) * 100)) + "%";
        $("p-siguiente").textContent = `Le faltan ${sig.faltan} puntos para el ${sig.nombre} (${sig.min} pts).`;
    } else {
        $("p-progreso").style.width = "100%";
        $("p-siguiente").textContent = "Alcanzó el nivel máximo.";
    }

    $("p-desglose").replaceChildren(...["Ii", "IiD", "IVs"].map(id => {
        const puntos = fila[id.toLowerCase()];
        const pct = fila.total > 0 ? (puntos / fila.total) * 100 : 0;
        return el("div", {}, el("div", { class: "linea" }, el("span", {}, INDICADORES[id].nombre), el("strong", {}, `${puntos} pts`)),
            el("div", { class: "barra", "aria-hidden": "true" }, el("span", { style: `width:${pct}%` })));
    }));

    const notas = grupos.flatMap(g => g.bloques.filter(b => b.nota));
    $("p-notas").replaceChildren(...notas.map(b => el("p", { class: "aviso", style: "margin:var(--space-3) 0 0" }, el("strong", {}, "Tope aplicado. "), b.nota)));

    const est = estimulosDe(fila.nivel, niveles);
    const minimo = niveles.length ? Math.min(...niveles.map(n => n.min_puntos)) : 0;
    $("p-estimulos").replaceChildren(...(est.length ? est : [`Se requieren al menos ${minimo} puntos para acceder a un nivel.`]).map(t => el("li", {}, t)));
}

function pintarEvolucion(evolucion, anioSeleccionado) {
    const filas = [...evolucion];
    if (!filas.some(e => e.anio === anioSeleccionado)) filas.push({ anio: anioSeleccionado, total: 0, nivel: "Sin nivel" });
    filas.sort((a, b) => b.anio - a.anio);
    const totales = filas.map(f => f.total);
    $("p-evolucion").replaceChildren(...filas.map(f => el("tr", {},
        el("td", {}, el("strong", {}, String(f.anio))),
        el("td", { class: "barra-celda" }, el("div", { class: "barra", "aria-hidden": "true" }, el("span", { style: `width:${porcentajeBarra(f.total, niveles, totales)}%` }))),
        el("td", {}, `${f.total} pts · ${f.nivel}`))));
}

async function descargarPdf() {
    if (!puntajeActual) return;
    const { anio, fila, grupos } = puntajeActual;
    $("btn-pdf").disabled = true;
    try {
        await generarReporteDocente({
            nombre: perfil.nombre, anio, fecha: new Date(), total: fila.total, nivel: fila.nivel,
            ii: fila.ii, iid: fila.iid, ivs: fila.ivs, indicadores: grupos,
            estimulos: estimulosDe(fila.nivel, niveles), fuente,
            minimoNivel: niveles.length ? Math.min(...niveles.map(n => n.min_puntos)) : 0,
            rutaLogo: "assets/logo-comision-investigacion-color.png",
        });
    } catch (e) {
        aviso("mensaje-puntaje", "No se pudo generar el PDF. " + mensajeError(e));
    } finally {
        $("btn-pdf").disabled = false;
    }
}

// ---------- inicio ----------
async function iniciar() {
    perfil = await iniciarPagina();
    if (!perfil) return;
    $("cargando").hidden = true;
    if (!puedeCargar(perfil)) { $("sin-permiso").hidden = false; return; }

    try {
        catalogo = await cargarCatalogo(sb);
        tiposPorId = Object.fromEntries(catalogo.map(t => [t.id, t]));
        [niveles, fuente, docentes] = await Promise.all([cargarNiveles(sb), cargarFuente(sb), buscarDocentes(sb)]);
    } catch (e) {
        $("cargando").hidden = false;
        $("cargando").textContent = "No se pudo cargar el catálogo. " + mensajeError(e);
        return;
    }
    construirMenuTipos($("sel-tipo"), catalogo);
    $("contenido").hidden = false;

    $("sel-tipo").addEventListener("change", () => {
        const t = tiposPorId[$("sel-tipo").value];
        if (!t) { cerrarFormulario(); return; }
        $("info-tipo").textContent = `${t.puntos} puntos por unidad` + (t.tope ? `. Se computan como máximo ${t.tope} por año en este bloque, priorizando los de mayor puntaje.` : ".");
        abrirFormulario(t, null);
    });
    $("sel-anio").addEventListener("change", refrescarLista);
    $("formulario").addEventListener("submit", guardar);
    $("btn-cancelar").addEventListener("click", cerrarFormulario);
    $("btn-agregar-coautor").addEventListener("click", () => $("lista-coautores").append(filaCoautor(docentes)));
    $("btn-puntaje").addEventListener("click", refrescarPuntaje);
    $("btn-pdf").addEventListener("click", descargarPdf);
    // El puntaje se actualiza solo cada minuto (por si la responsable valida mientras la página está abierta).
    setInterval(() => { if (document.visibilityState === "visible") refrescarLista(); }, 60_000);   // también refresca el puntaje
    await refrescarLista();
}

iniciar();
