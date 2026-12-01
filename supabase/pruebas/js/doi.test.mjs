/* Pruebas del DOI y de la corrección de datos por la Comisión. Ejecutar: node --test supabase/pruebas/js */
import test from "node:test";
import assert from "node:assert/strict";
import { normalizarDoi, DOI_VALIDO, normalizarDatos } from "../../../js/catalogo.js";
import { corregirEvidencia } from "../../../js/evidencias.js";
import { crearSbFalso } from "./sb_falso.mjs";

test("normalizarDoi quita «doi:» y la dirección de doi.org", () => {
  assert.equal(normalizarDoi("10.1016/j.cscm.2026.e0001"), "10.1016/j.cscm.2026.e0001");
  assert.equal(normalizarDoi("https://doi.org/10.1016/j.cscm.2026.e0001"), "10.1016/j.cscm.2026.e0001");
  assert.equal(normalizarDoi("http://dx.doi.org/10.70577/innovascit.v4i1.105"), "10.70577/innovascit.v4i1.105");
  assert.equal(normalizarDoi("Doi:10.70577/innovascit.v4i1.105"), "10.70577/innovascit.v4i1.105");
  assert.equal(normalizarDoi("  DOI: 10.5555/abc  "), "10.5555/abc");
  assert.equal(normalizarDoi(""), "");
  assert.equal(normalizarDoi(undefined), "");
});

test("DOI_VALIDO acepta códigos reales y rechaza texto libre", () => {
  for (const ok of ["10.1016/j.conbuildmat.2026.130001", "10.3390/w18000002", "10.1000.10/abc", "10.9/z27"]) assert.ok(DOI_VALIDO.test(ok), ok);
  for (const mal of ["no tengo", "doi:10.1000/x", "https://doi.org/10.1000/x", "10.1000", "11.1000/x", "10.1000/ x y"]) assert.ok(!DOI_VALIDO.test(mal), mal);
});

test("normalizarDatos normaliza el DOI y descarta lo vacío", () => {
  const d = normalizarDatos({ titulo: "  Un título ", doi: " https://doi.org/10.4444/N.1 ", url: "", otro: "x" });
  assert.deepEqual(d, { titulo: "Un título", doi: "10.4444/N.1", otro: "x" });
  assert.deepEqual(normalizarDatos({ doi: "   " }), {});
});

test("corregirEvidencia llama a la función de la base con los datos y el motivo", async () => {
  const sb = crearSbFalso({ rpcs: { corregir_evidencia: () => null } });
  await corregirEvidencia(sb, "ev1", { titulo: "T", doi: "10.1/x" }, "  Enlace incompleto ");
  assert.deepEqual(sb.llamadas, ["rpc.corregir_evidencia"]);
});

test("corregirEvidencia sin motivo envía null y propaga el error de la base", async () => {
  let enviado;
  const sb = crearSbFalso({ rpcs: { corregir_evidencia: a => { enviado = a; } } });
  await corregirEvidencia(sb, "ev1", { titulo: "T" }, "   ");
  assert.equal(enviado.p_motivo, null);
  assert.equal(enviado.p_evidencia, "ev1");
  const malo = crearSbFalso({ fallos: { "rpc.corregir_evidencia": { code: "23514", message: "No hay cambios que guardar" } } });
  await assert.rejects(() => corregirEvidencia(malo, "ev1", {}, ""), { code: "23514" });
});
