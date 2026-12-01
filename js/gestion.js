/* Página «Gestión»: personas (alta, edición, cédulas, roles), carga desde tabla,
   uso del almacenamiento y respaldo. La usan la responsable del IPCT y el superadmin;
   los permisos reales están en la base de datos. */
import { sb } from "./cliente.js";
import { iniciarPagina } from "./comun.js";
import { el, aviso, descargarTexto, fechaHora, hacerPlegables, resumenDeSeccion } from "./ui.js";
import { ROLES_VALIDA, mensajeError } from "./catalogo.js";
import { cargarUsuariosCompleto, cargarComisionPeriodos, fijarComision } from "./evidencias.js";
import { miembrosVigentes, versionesDe, periodosRegistrados, validarMiembros, avisoDeMiembros, resumenMiembros, periodoSiguiente, ordenPeriodo, CARGOS } from "./comision.js";
import { pintarEditor, leerEditor, filtrarEditor } from "./comision_editor.js";
import { periodoDe, etiquetaPeriodo } from "./aval.js";
import { ETIQUETAS_ROL, rolesAsignables, puedeGestionar, validarUsuario, normalizarCorreo, parsearTabla, planImportacion,
         guardarUsuario, aplicarImportacion, usoAlmacenamiento, exportarRespaldo, textoTamano, mensajeUsuario,
         filasPlantilla, INSTRUCCIONES_PLANTILLA, evaluables, cargarAniosHabilitados, cargarParticipantes, aniosPorUsuario,
         anioAnterior, fijarParticipacion, copiarParticipantes, DESCRIPCION_ROLES, cambiosDeEdicion }
    from "./usuarios.js";
import { descargarExcel, leerExcel } from "./excel.js";
import { liberarEspacio, resumenAnio, cargarArchivosAnio } from "./archivo_anio.js";
import { generarCopia } from "./copia_anio.js";

const $ = id => document.getElementById(id);
const CFG = window.IPCT_CONFIG;
let perfil, usuarios = [], dominio = "", editando = null, plan = null;
let aniosHab = [], participantes = [];   // años habilitados y filas (usuario, año)
let comisionFilas = [];                  // versiones de los miembros de la Comisión (todos los períodos)

// ---------- Comisión de Investigación: miembros por período, con historial ----------
const nombreDe = id => (usuarios.find(u => u.id === id) || {}).nombre || "—";

function periodosParaElegir() {
    const hoy = periodoDe(new Date());
    return [...new Set([periodoSiguiente(hoy), hoy, ...periodosRegistrados(comisionFilas)])].sort((a, b) => ordenPeriodo(b) - ordenPeriodo(a));
}

function pintarComision() {
    const sel = $("c-periodo");
    const previo = sel.value;
    const periodos = periodosParaElegir();
    sel.replaceChildren(...periodos.map(p => el("option", { value: p }, etiquetaPeriodo(p))));
    sel.value = periodos.includes(previo) ? previo : periodoDe(new Date());
    const periodo = sel.value;
    const vig = miembrosVigentes(comisionFilas, periodo);
    const miembros = [...vig.miembros].sort((a, b) => (a.cargo === "revisor") - (b.cargo === "revisor") || a.nombre.localeCompare(b.nombre, "es"));
    $("c-filas").replaceChildren(...miembros.map(m => el("tr", {}, el("td", {}, m.nombre), el("td", {}, CARGOS[m.cargo] || m.cargo))));
    $("c-vacio").hidden = miembros.length > 0;
    $("c-origen").textContent = !vig.version ? ""
        : vig.heredado ? `Este período aún no tiene lista propia: rige la del período ${etiquetaPeriodo(vig.origen)}. Al guardar una lista, empieza a regir la nueva.`
                       : `Versión vigente definida el ${fechaHora(vig.version.definido_en)}${vig.version.definido_por ? " por " + nombreDe(vig.version.definido_por) : ""}.`;
    const hist = versionesDe(comisionFilas, periodo);
    $("c-historial").replaceChildren(...hist.map(v => el("tr", {},
        el("td", {}, fechaHora(v.definido_en)), el("td", {}, v.definido_por ? nombreDe(v.definido_por) : "—"),
        el("td", {}, resumenMiembros(v.miembros)), el("td", {}, v.motivo || ""))));
    $("c-sin-historial").hidden = hist.length > 0;
    const resp = miembros.find(m => m.cargo === "responsable");
    resumenDeSeccion("comision", `${periodo}${resp ? " · responsable: " + resp.nombre : " · sin miembros definidos"}`);
    if (miembros.length && !resp) aviso("mensaje-comision", "Falta definir quién es el Responsable de la Comisión de este período.");
    else if (!$("c-panel").hidden) return;
    else aviso("mensaje-comision", "");
}

function abrirEditorComision() {
    const periodo = $("c-periodo").value;
    const vig = miembrosVigentes(comisionFilas, periodo);
    $("c-etiqueta").textContent = etiquetaPeriodo(periodo);
    pintarEditor($("c-editor"), usuarios.filter(u => u.activo), vig.miembros);
    $("c-buscar").value = "";
    $("c-motivo").value = "";
    $("c-aviso").textContent = avisoDeMiembros(vig.miembros);
    $("c-panel").hidden = false;
    aviso("mensaje-comision", "");
}

async function guardarComision() {
    const periodo = $("c-periodo").value;
    const lista = leerEditor($("c-editor"));
    const error = validarMiembros(lista);
    if (error) return aviso("mensaje-comision", error);
    $("btn-c-guardar").disabled = true;
    aviso("mensaje-comision", "Guardando…", "ok");
    try {
        await fijarComision(sb, periodo, lista, $("c-motivo").value);
        comisionFilas = await cargarComisionPeriodos(sb);
        $("c-panel").hidden = true;
        pintarComision();
        aviso("mensaje-comision", `Miembros del período ${etiquetaPeriodo(periodo)} guardados. Quedó una versión nueva en el historial.`, "ok");
    } catch (e) {
        aviso("mensaje-comision", mensajeError(e));
    } finally {
        $("btn-c-guardar").disabled = false;
    }
}

// ---------- lista ----------
function filtradas() {
    const q = $("f-texto").value.trim().toLowerCase();
    return usuarios.filter(u => !q || [u.nombre, u.apellidos_nombres, u.email, u.cedula].some(v => (v || "").toLowerCase().includes(q)));
}

function pintarLista() {
    const lista = filtradas();
    resumenDeSeccion("t-personas", `${usuarios.length} registradas${lista.length !== usuarios.length ? ` (${lista.length} con el filtro)` : ""}`);
    $("filas").replaceChildren(...lista.map(u => {
        const accion = puedeGestionar(perfil, u)
            ? el("button", { class: "boton boton-secundario boton-chico", type: "button", onclick: () => abrirFormulario(u) }, "Editar")
            : el("span", { class: "nota" }, "Solo el administrador");
        const estado = [u.activo ? "Activo" : "Inactivo", u.evaluado ? "evaluado" : "no evaluado"].join(" · ");
        return el("tr", {},
            el("td", {}, el("strong", {}, u.nombre), el("div", { class: "nota" }, u.email),
                u.apellidos_nombres ? el("div", { class: "nota" }, u.apellidos_nombres) : ""),
            el("td", {}, ETIQUETAS_ROL[u.rol] || u.rol, u.acceso_hasta ? el("div", { class: "nota" }, `Acceso hasta ${u.acceso_hasta.split("-").reverse().join("/")}`) : ""),
            el("td", {}, u.cedula || el("span", { class: "nota" }, "falta")),
            el("td", {}, `${u.facultad || "—"} · ${u.programa || "—"}`),
            el("td", {}, el("span", { class: "estado " + (u.activo ? "estado-validada" : "estado-pendiente") }, estado)),
            el("td", { class: "acciones" }, accion));
    }));
    $("vacio").hidden = lista.length > 0;
}

// ---------- participantes por año ----------
function pintarAnios() {
    const sel = $("p-anio");
    const previo = sel.value;
    sel.replaceChildren(...aniosHab.map(a => el("option", { value: a.anio }, String(a.anio) + (a.abierto ? "" : " (cerrado)"))));
    $("vacio-anios").hidden = aniosHab.length > 0;
    if (!aniosHab.length) { $("filas-anios").replaceChildren(); $("btn-copiar").disabled = true; $("p-conteo").textContent = ""; return; }
    sel.value = aniosHab.some(a => String(a.anio) === previo) ? previo : String(aniosHab[0].anio);
    const anio = parseInt(sel.value, 10);
    const porUsuario = aniosPorUsuario(participantes);
    const personas = evaluables(usuarios);
    const prev = anioAnterior(aniosHab, anio);
    $("btn-copiar").textContent = prev ? `Copiar participantes de ${prev}` : "Copiar participantes";
    $("btn-copiar").disabled = !prev;
    $("p-conteo").textContent = `${personas.filter(u => (porUsuario[u.id] || []).includes(anio)).length} de ${personas.length} personas figuran en ${anio}.`;
    resumenDeSeccion("t-anios", `${anio}: ${$("p-conteo").textContent.replace(" personas figuran en " + anio + ".", " participan")}`);
    $("filas-anios").replaceChildren(...personas.map(u => {
        const marca = el("input", { type: "checkbox", "aria-label": `${u.nombre} participa en ${anio}` });
        marca.checked = (porUsuario[u.id] || []).includes(anio);
        marca.addEventListener("change", () => cambiarParticipacion(u, anio, marca));
        return el("tr", {}, el("td", {}, marca),
            el("td", {}, u.nombre, u.activo ? "" : el("span", { class: "nota" }, " (inactivo)")),
            el("td", {}, (porUsuario[u.id] || []).join(", ") || "—"));
    }));
}

async function cambiarParticipacion(u, anio, marca) {
    marca.disabled = true;
    try {
        await fijarParticipacion(sb, u.id, anio, marca.checked);
        participantes = await cargarParticipantes(sb);
        aviso("mensaje-anios", `${u.nombre} ${marca.checked ? "ahora figura" : "ya no figura"} en ${anio}.`, "ok");
        pintarAnios();
    } catch (e) {
        marca.checked = !marca.checked;
        marca.disabled = false;
        aviso("mensaje-anios", mensajeUsuario(e));
    }
}

async function copiar() {
    const anio = parseInt($("p-anio").value, 10);
    const prev = anioAnterior(aniosHab, anio);
    if (!prev) return;
    $("btn-copiar").disabled = true;
    try {
        const n = await copiarParticipantes(sb, prev, anio);
        participantes = await cargarParticipantes(sb);
        aviso("mensaje-anios", n ? `Se agregaron ${n} persona(s) de ${prev}. Desmarque a quienes ya no están.` : `No había personas nuevas que copiar de ${prev}.`, "ok");
    } catch (e) {
        aviso("mensaje-anios", mensajeUsuario(e));
    }
    pintarAnios();
}

async function recargar() {
    try {
        [usuarios, aniosHab, participantes] = await Promise.all([cargarUsuariosCompleto(sb), cargarAniosHabilitados(sb), cargarParticipantes(sb)]);
        try { comisionFilas = await cargarComisionPeriodos(sb); } catch { comisionFilas = []; }
        pintarLista();
        pintarAnios();
        pintarComision();
        if (perfil.rol === "superadmin") await pintarArchivar();
        aviso("mensaje-personas", "");
    } catch (e) {
        aviso("mensaje-personas", "No se pudo cargar la lista. " + mensajeError(e));
    }
}

// ---------- formulario ----------
function abrirFormulario(u) {
    editando = u || null;
    $("t-form").textContent = u ? `Editar: ${u.nombre}` : "Agregar persona";
    $("p-email").value = u ? u.email : "";
    $("nota-correo").hidden = !u;               // al editar, avisa qué pasa si se corrige el correo
    $("p-nombre").value = u ? u.nombre : "";
    $("p-apellidos").value = (u && u.apellidos_nombres) || "";
    $("p-cedula").value = (u && u.cedula) || "";
    $("p-facultad").value = u ? (u.facultad || "") : "Ciencias Técnicas";
    $("p-programa").value = u ? (u.programa || "") : "Ingeniería Civil";
    const roles = rolesAsignables(perfil);
    $("p-rol").replaceChildren(...roles.map(r => el("option", { value: r }, ETIQUETAS_ROL[r])));
    $("p-rol").value = u ? u.rol : "docente";
    $("p-hasta").value = (u && u.acceso_hasta) || "";
    $("p-evaluado").checked = u ? u.evaluado : true;
    $("p-activo").checked = u ? u.activo : true;
    aviso("mensaje-form", "");
    $("formulario").hidden = false;
    $("formulario").scrollIntoView({ behavior: "smooth", block: "start" });
}

function cerrarFormulario() { editando = null; $("formulario").hidden = true; }

// Ayuda emergente con lo que puede hacer cada rol (se abre con el cursor o el teclado).
function construirAyudaRoles() {
    const dl = el("dl", {}, ...Object.entries(DESCRIPCION_ROLES).flatMap(([rol, texto]) => [el("dt", {}, ETIQUETAS_ROL[rol]), el("dd", {}, texto)]));
    $("tip-roles").replaceChildren(dl);
    $("btn-ayuda-roles").addEventListener("click", () => $("tip-roles").classList.toggle("visible"));
    document.addEventListener("keydown", ev => { if (ev.key === "Escape") $("tip-roles").classList.remove("visible"); });
}

async function guardar(ev) {
    ev.preventDefault();
    const v = {
        email: normalizarCorreo($("p-email").value), nombre: $("p-nombre").value.trim(),
        apellidos_nombres: $("p-apellidos").value.trim() || null, cedula: $("p-cedula").value.trim() || null,
        facultad: $("p-facultad").value.trim(), programa: $("p-programa").value.trim(),
        rol: $("p-rol").value, evaluado: $("p-evaluado").checked, activo: $("p-activo").checked,
        acceso_hasta: $("p-hasta").value || null,
    };
    const edicion = editando ? cambiosDeEdicion(editando, v, { propio: editando.id === perfil.id }) : null;
    if (edicion && edicion.error) return aviso("mensaje-form", edicion.error);
    // El correo se revisa al crear y también si se corrige al editar
    const problema = validarUsuario(v, { dominio, esNuevo: !editando || edicion.cambiaCorreo });
    if (problema) return aviso("mensaje-form", problema);
    if (editando && editando.id === perfil.id && !v.activo) return aviso("mensaje-form", "No puede desactivar su propia cuenta.");
    if (editando && editando.id === perfil.id && v.acceso_hasta && v.acceso_hasta < new Date().toISOString().slice(0, 10)) return aviso("mensaje-form", "No puede vencer su propio acceso con una fecha pasada.");
    $("btn-guardar").disabled = true;
    aviso("mensaje-form", "Guardando…", "ok");
    try {
        if (editando) await guardarUsuario(sb, { id: editando.id, ...edicion.cambios });
        else await guardarUsuario(sb, v);
        const nombre = v.nombre;
        cerrarFormulario();
        await recargar();
        aviso("mensaje-personas", `Se guardaron los datos de ${nombre}.` + (edicion && edicion.cambiaCorreo ? " Debe ingresar con el correo nuevo." : ""), "ok");
    } catch (e) {
        aviso("mensaje-form", mensajeUsuario(e));
    } finally {
        $("btn-guardar").disabled = false;
    }
}

// ---------- importación desde tabla ----------
function resumenPlan(p) {
    const partes = [el("p", {}, `Se crearán ${p.crear.length} persona(s), se actualizarán ${p.actualizar.length} y ${p.sinCambios} ya tienen esos datos.`)];
    if (p.actualizar.length) {
        partes.push(el("ul", { class: "historial" }, ...p.actualizar.slice(0, 50).map(a =>
            el("li", {}, `${a.nombre}: ${Object.entries(a.cambios).map(([k, v]) => `${k} = ${v}`).join(", ")}`))));
    }
    if (p.errores.length) {
        partes.push(el("p", { class: "aviso aviso-error" }, `${p.errores.length} fila(s) no se aplicarán:`),
            el("ul", { class: "historial" }, ...p.errores.map(e => el("li", {}, `Línea ${e.linea}${e.correo ? ` (${e.correo})` : ""}: ${e.mensaje}`))));
    }
    return partes;
}

async function descargarPlantilla() {
    $("btn-plantilla").disabled = true;
    try {
        await descargarExcel("plantilla-personas-ipct.xlsx", [
            { nombre: "Personas", filas: filasPlantilla(usuarios.filter(u => puedeGestionar(perfil, u))), textoCols: [2], filasTexto: 300 },
            { nombre: "Instrucciones", filas: INSTRUCCIONES_PLANTILLA },
        ]);
    } catch (e) {
        $("resumen-importacion").replaceChildren(el("p", { class: "aviso aviso-error" }, "No se pudo generar la plantilla. " + mensajeError(e)));
    } finally {
        $("btn-plantilla").disabled = false;
    }
}

// Lee un archivo .xlsx/.xls o .csv y lo deja en el cuadro de texto para revisarlo.
async function subirArchivo(ev) {
    const archivo = ev.target.files[0];
    ev.target.value = "";
    if (!archivo) return;
    try {
        $("t-pegado").value = /\.(xlsx|xls)$/i.test(archivo.name) ? await leerExcel(archivo) : await archivo.text();
        revisar();
    } catch (e) {
        $("resumen-importacion").replaceChildren(el("p", { class: "aviso aviso-error" }, "No se pudo leer el archivo. " + mensajeError(e)));
    }
}

function revisar() {
    const t = parsearTabla($("t-pegado").value);
    plan = null;
    $("btn-aplicar").hidden = true;
    if (t.error) return $("resumen-importacion").replaceChildren(el("p", { class: "aviso aviso-error" }, t.error));
    plan = planImportacion(t.filas, usuarios, perfil, { dominio });
    $("resumen-importacion").replaceChildren(...resumenPlan(plan));
    $("btn-aplicar").hidden = plan.crear.length + plan.actualizar.length === 0;
}

async function aplicar() {
    if (!plan) return;
    $("btn-aplicar").disabled = true;
    try {
        const { hechos, fallos } = await aplicarImportacion(sb, plan);
        await recargar();
        plan = null;
        $("btn-aplicar").hidden = true;
        $("resumen-importacion").replaceChildren(
            el("p", { class: fallos.length ? "aviso aviso-error" : "aviso aviso-ok" }, `Se aplicaron ${hechos} cambio(s).` + (fallos.length ? ` ${fallos.length} fallaron:` : "")),
            ...(fallos.length ? [el("ul", { class: "historial" }, ...fallos.map(f => el("li", {}, `${f.correo}: ${f.mensaje}`)))] : []));
        if (!fallos.length) $("t-pegado").value = "";
    } finally {
        $("btn-aplicar").disabled = false;
    }
}

// ---------- archivar un año ----------
let copia = null;            // {anio, verificados} de la última copia completa y verificada de esta sesión

// ¿Cerrado a mano o con la fecha de cierre vencida? (la base de datos hace la comprobación definitiva)
const estaCerrado = a => !a.abierto || Boolean(a.cierra_el && new Date().toISOString().slice(0, 10) > a.cierra_el);
const textoMB = bytes => (bytes / 1048576).toFixed(1) + " MB";

async function pintarArchivar() {
    const cerrados = aniosHab.filter(estaCerrado);
    const sel = $("a-anio"), previo = sel.value;
    sel.replaceChildren(...cerrados.map(a => el("option", { value: a.anio }, String(a.anio))));
    $("btn-copia").disabled = cerrados.length === 0;
    if (!cerrados.length) { $("a-resumen").textContent = "Aún no hay años cerrados. Cierre un año en Validación para poder archivarlo."; return; }
    if (cerrados.some(a => String(a.anio) === previo)) sel.value = previo;
    await pintarResumenAnio();
}

async function pintarResumenAnio() {
    const anio = parseInt($("a-anio").value, 10);
    if (copia && copia.anio !== anio) reiniciarPaso2();
    try {
        const r = resumenAnio(await cargarArchivosAnio(sb, anio));
        $("a-resumen").textContent = r.pendientes
            ? `${anio}: ${r.pendientes} archivo(s) en el sistema (${textoMB(r.bytes)}).` + (r.archivados ? ` Ya archivados: ${r.archivados}.` : "")
            : `${anio}: no quedan archivos por archivar` + (r.archivados ? ` (${r.archivados} ya archivados).` : " (el año no tiene archivos).");
        $("btn-copia").disabled = r.pendientes === 0 && r.archivados > 0;
    } catch (e) {
        $("a-resumen").textContent = "No se pudo consultar el año. " + mensajeError(e);
    }
}

function reiniciarPaso2() {
    copia = null;
    $("a-paso2").hidden = true;
    $("a-confirma").value = "";
    $("btn-liberar").disabled = true;
    $("a-resultado").replaceChildren();
}

async function descargarCopia() {
    const anio = parseInt($("a-anio").value, 10);
    reiniciarPaso2();
    $("btn-copia").disabled = true;
    aviso("mensaje-archivar", "");
    try {
        const r = await generarCopia(sb, CFG, anio, {
            onProgreso: p => {
                $("a-progreso").textContent = `${p.texto} ${p.total ? `${p.actual} de ${p.total} archivos` : ""}`;
                $("a-barra").style.width = (p.total ? (p.actual / p.total) * 100 : 100) + "%";
            },
        });
        $("a-barra").style.width = "100%";
        if (r.completo) {
            $("a-progreso").textContent = "";
            $("a-resultado").replaceChildren(el("p", { class: "aviso aviso-ok" },
                `Copia completa y verificada: ${r.archivos} archivo(s), ${textoMB(r.bytes)}, en ${r.partes} ZIP. Revise que se hayan descargado todas las partes.`));
            copia = { anio, verificados: r.verificados };
            $("a-frase").textContent = `ARCHIVAR ${anio}`;
            $("a-paso2").hidden = false;
        } else {
            $("a-progreso").textContent = "";
            $("a-resultado").replaceChildren(
                el("p", { class: "aviso aviso-error" }, `La copia NO está completa: ${r.fallos.length} archivo(s) no se pudieron verificar. No se puede liberar espacio.`),
                el("ul", { class: "historial" }, ...r.fallos.slice(0, 20).map(f => el("li", {}, `${f.archivo.docente} · ${f.archivo.nombre}: ${f.motivo}`))));
        }
    } catch (e) {
        $("a-progreso").textContent = "";
        aviso("mensaje-archivar", "No se pudo generar la copia. " + mensajeError(e));
    } finally {
        $("btn-copia").disabled = false;
    }
}

async function liberar() {
    if (!copia) return;
    if ($("a-confirma").value.trim() !== `ARCHIVAR ${copia.anio}`) return;
    if (!window.confirm(`Se borrarán del sistema ${copia.verificados.length} archivo(s) de ${copia.anio}. Solo quedará la copia que descargó. ¿Continuar?`)) return;
    $("btn-liberar").disabled = true;
    $("btn-copia").disabled = true;
    try {
        const r = await liberarEspacio(sb, CFG, copia.verificados, {
            onProgreso: p => { $("a-progreso").textContent = `${p.texto} ${p.actual} de ${p.total}`; $("a-barra").style.width = (p.actual / p.total) * 100 + "%"; } });
        const anio = copia.anio;
        reiniciarPaso2();
        $("a-progreso").textContent = "";
        $("a-resultado").replaceChildren(el("p", { class: r.noBorrados.length ? "aviso aviso-error" : "aviso aviso-ok" },
            `Se liberó el espacio de ${r.borrados} archivo(s) de ${anio}.` + (r.noBorrados.length ? ` ${r.noBorrados.length} no se pudieron borrar; repita el proceso.` : "")));
        await Promise.all([pintarUso(), pintarResumenAnio()]);
    } catch (e) {
        aviso("mensaje-archivar", "No se pudo completar. " + mensajeError(e) + " Lo ya borrado quedó marcado; repita el proceso para terminar.");
        $("btn-liberar").disabled = false;
    } finally {
        $("btn-copia").disabled = false;
    }
}

// ---------- almacenamiento y respaldo ----------
async function pintarUso() {
    try {
        const u = await usoAlmacenamiento(sb);
        const pct = u.cuota ? Math.min(100, (u.usado / u.cuota) * 100) : 0;
        $("uso-barra").style.width = pct + "%";
        $("uso-texto").textContent = `${textoTamano(u.usado)} de ${textoTamano(u.cuota)} (${pct.toFixed(1)} %) · ${u.archivos} archivo(s).` +
            (pct >= 80 ? " Se acerca al límite del plan gratuito: vea las alternativas en el README." : "");
    } catch (e) {
        $("uso-texto").textContent = "No se pudo consultar el uso. " + mensajeError(e);
    }
}

async function respaldo() {
    $("btn-respaldo").disabled = true;
    aviso("mensaje-respaldo", "Generando…", "ok");
    try {
        const datos = await exportarRespaldo(sb);
        const fecha = new Date().toISOString().slice(0, 10);
        descargarTexto(`respaldo-ipct-${fecha}.json`, JSON.stringify(datos, null, 2), "application/json");
        aviso("mensaje-respaldo", "Respaldo descargado. Guárdelo fuera de este sistema; contiene cédulas y evidencias, trátelo como confidencial.", "ok");
    } catch (e) {
        aviso("mensaje-respaldo", "No se pudo generar el respaldo. " + mensajeError(e));
    } finally {
        $("btn-respaldo").disabled = false;
    }
}

// ---------- inicio ----------
async function iniciar() {
    perfil = await iniciarPagina();
    if (!perfil) return;
    $("cargando").hidden = true;
    if (!ROLES_VALIDA.includes(perfil.rol)) { $("sin-permiso").hidden = false; return; }
    try {
        const { data, error } = await sb.from("ajustes").select("valor").eq("clave", "dominio_permitido");
        if (error) throw error;
        dominio = (data && data[0] && data[0].valor) || "";
    } catch (e) {
        $("cargando").hidden = false;
        $("cargando").textContent = "No se pudo cargar la información. " + mensajeError(e);
        return;
    }
    $("contenido").hidden = false;
    $("seccion-respaldo").hidden = perfil.rol !== "superadmin";
    $("seccion-archivar").hidden = perfil.rol !== "superadmin";
    hacerPlegables($("contenido"), { pagina: "gestion", cerradas: ["t-personas", "t-anios", "t-importar"] });
    $("c-periodo").addEventListener("change", () => { $("c-panel").hidden = true; aviso("mensaje-comision", ""); pintarComision(); });
    $("btn-c-editar").addEventListener("click", abrirEditorComision);
    $("btn-c-guardar").addEventListener("click", guardarComision);
    $("btn-c-cancelar").addEventListener("click", () => { $("c-panel").hidden = true; aviso("mensaje-comision", ""); });
    $("c-buscar").addEventListener("input", () => filtrarEditor($("c-editor"), $("c-buscar").value));
    $("a-anio").addEventListener("change", pintarResumenAnio);
    $("btn-copia").addEventListener("click", descargarCopia);
    $("btn-liberar").addEventListener("click", liberar);
    $("a-confirma").addEventListener("input", () => { $("btn-liberar").disabled = !copia || $("a-confirma").value.trim() !== `ARCHIVAR ${copia.anio}`; });
    $("f-texto").addEventListener("input", pintarLista);
    construirAyudaRoles();
    $("btn-nueva").addEventListener("click", () => abrirFormulario(null));
    $("btn-cancelar").addEventListener("click", cerrarFormulario);
    $("form-persona").addEventListener("submit", guardar);
    $("p-anio").addEventListener("change", pintarAnios);
    $("btn-copiar").addEventListener("click", copiar);
    $("btn-revisar").addEventListener("click", revisar);
    $("btn-plantilla").addEventListener("click", descargarPlantilla);
    $("t-archivo").addEventListener("change", subirArchivo);
    $("btn-aplicar").addEventListener("click", aplicar);
    $("btn-respaldo").addEventListener("click", respaldo);
    await Promise.all([recargar(), pintarUso()]);
}

iniciar();
