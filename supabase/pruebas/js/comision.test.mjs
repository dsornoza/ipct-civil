/* Pruebas de los miembros de la Comisión por período. Ejecutar: node --test supabase/pruebas/js */
import test from "node:test";
import assert from "node:assert/strict";
import { miembrosVigentes, versionesDe, periodosRegistrados, validarMiembros, avisoDeMiembros, resumenMiembros, periodoSiguiente, periodoAnterior, ordenPeriodo, CARGOS }
  from "../../../js/comision.js";
import { cargarComisionPeriodos, fijarComision } from "../../../js/evidencias.js";
import { crearSbFalso } from "./sb_falso.mjs";

const M = (nombre, cargo) => ({ usuario_id: "id-" + nombre, nombre, cargo });
const FILAS = [
  { id: 3, periodo: "PII-2026", miembros: [M("Ana", "responsable"), M("Beto", "revisor")], definido_en: "2026-11-30T10:00:00Z", motivo: "cambio" },
  { id: 2, periodo: "PII-2026", miembros: [M("Ana", "revisor"), M("Beto", "responsable")], definido_en: "2026-10-01T10:00:00Z" },
  { id: 1, periodo: "PI-2026", miembros: [M("Carla", "responsable")], definido_en: "2026-04-01T10:00:00Z" },
];

test("los períodos se ordenan y se encadenan", () => {
  assert.ok(ordenPeriodo("PII-2026") > ordenPeriodo("PI-2026"));
  assert.ok(ordenPeriodo("PI-2027") > ordenPeriodo("PII-2026"));
  assert.equal(periodoSiguiente("PI-2026"), "PII-2026");
  assert.equal(periodoSiguiente("PII-2026"), "PI-2027");
  assert.equal(periodoAnterior("PI-2027"), "PII-2026");
  assert.equal(periodoAnterior("PII-2026"), "PI-2026");
});

test("la versión vigente es la más reciente del período; el historial las conserva todas", () => {
  const v = miembrosVigentes(FILAS, "PII-2026");
  assert.equal(v.heredado, false);
  assert.equal(v.version.id, 3);
  assert.equal(v.miembros.find(m => m.cargo === "responsable").nombre, "Ana");
  assert.deepEqual(versionesDe(FILAS, "PII-2026").map(f => f.id), [3, 2]);
  assert.deepEqual(periodosRegistrados(FILAS), ["PII-2026", "PI-2026"]);
});

test("un período sin lista hereda la del anterior más reciente", () => {
  const v = miembrosVigentes(FILAS, "PI-2027");
  assert.equal(v.heredado, true);
  assert.equal(v.origen, "PII-2026");
  assert.equal(v.version.id, 3);
  assert.equal(miembrosVigentes(FILAS, "PII-2025").miembros.length, 0);        // antes de la primera lista no hay nada
  assert.equal(miembrosVigentes([], "PI-2026").version, null);
});

test("validarMiembros exige exactamente un responsable y sin repetidos", () => {
  assert.equal(validarMiembros([]), "Marque al menos un miembro de la Comisión.");
  assert.match(validarMiembros([{ usuario_id: "a", cargo: "revisor" }]), /Responsable de la Comisión/);
  assert.match(validarMiembros([{ usuario_id: "a", cargo: "responsable" }, { usuario_id: "b", cargo: "responsable" }]), /Solo puede haber un/);
  assert.match(validarMiembros([{ usuario_id: "a", cargo: "responsable" }, { usuario_id: "a", cargo: "revisor" }]), /repetido/);
  assert.equal(validarMiembros([{ usuario_id: "a", cargo: "responsable" }, { usuario_id: "b", cargo: "revisor" }]), "");
});

test("avisoDeMiembros recuerda que el aval lleva tres revisores", () => {
  assert.match(avisoDeMiembros([{ cargo: "responsable" }, { cargo: "revisor" }]), /tres revisores/);
  assert.equal(avisoDeMiembros([{ cargo: "responsable" }, { cargo: "revisor" }, { cargo: "revisor" }, { cargo: "revisor" }]), "");
});

test("resumenMiembros muestra el responsable y los revisores", () => {
  assert.equal(resumenMiembros([M("Ana", "responsable"), M("Beto", "revisor"), M("Carla", "revisor")]),
    `${CARGOS.responsable}: Ana · Revisores: Beto, Carla`);
  assert.equal(resumenMiembros([]), `${CARGOS.responsable}: — · Revisores: —`);
});

test("cargarComisionPeriodos y fijarComision usan la base de datos", async () => {
  const sb = crearSbFalso({ tablas: { comision_periodos: FILAS }, rpcs: { fijar_comision: () => null } });
  assert.equal((await cargarComisionPeriodos(sb)).length, 3);
  let enviado;
  const sb2 = crearSbFalso({ rpcs: { fijar_comision: a => { enviado = a; } } });
  await fijarComision(sb2, "PII-2026", [{ usuario_id: "x", cargo: "responsable" }], "  ");
  assert.equal(enviado.p_periodo, "PII-2026");
  assert.equal(enviado.p_motivo, null);
  const malo = crearSbFalso({ fallos: { "rpc.fijar_comision": { code: "23514", message: "Debe haber exactamente un Responsable" } } });
  await assert.rejects(() => fijarComision(malo, "PII-2026", [], ""), { code: "23514" });
});
