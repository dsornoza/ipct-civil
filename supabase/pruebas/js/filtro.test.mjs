/* Pruebas del filtro por tipo y de la segunda línea de la lista. Ejecutar: node --test supabase/pruebas/js */
import test from "node:test";
import assert from "node:assert/strict";
import { resumenExtra, opcionesDeTipo, coincideTipo } from "../../../js/catalogo.js";

const CAT = [
  { id: "q1", nombre: "Artículos Q1", indicador: "Ii", bloque: "articulos", bloque_titulo: "Artículos", orden: 1 },
  { id: "q2", nombre: "Artículos Q2", indicador: "Ii", bloque: "articulos", bloque_titulo: "Artículos", orden: 2 },
  { id: "comites", nombre: "Comités", indicador: "Ii", bloque: "otras", bloque_titulo: "Otras", orden: 3 },
  { id: "red", nombre: "Redes", indicador: "Ii", bloque: "otras", bloque_titulo: "Otras", orden: 4 },
];

test("resumenExtra distingue comités, revisiones y redes; los demás no llevan segunda línea", () => {
  assert.equal(resumenExtra({ entidad: "Editorial X", cargo: "Miembro" }, { grupo_dedup: "comite" }), "Revista: Editorial X · Miembro");
  assert.equal(resumenExtra({ revista: "R", referencia: "M-1" }, { grupo_dedup: "revisor" }), "Revista: R · Manuscrito: M-1");
  assert.equal(resumenExtra({ nombre: "Red Y" }, { grupo_dedup: "red" }), "Red Y");
  assert.equal(resumenExtra({ cargo: "  " }, { grupo_dedup: "comite" }), "");
  assert.equal(resumenExtra({ titulo: "T" }, { grupo_dedup: "articulo" }), "");
  assert.equal(resumenExtra({}, null), "");
});

test("opcionesDeTipo cuenta solo lo presente, en el orden del catálogo", () => {
  const r = opcionesDeTipo([{ tipo_id: "comites" }, { tipo_id: "q2" }, { tipo_id: "q1" }, { tipo_id: "q1" }], CAT);
  assert.deepEqual(r.map(b => [b.bloque, b.n, b.tipos.map(t => [t.id, t.n])]),
    [["articulos", 3, [["q1", 2], ["q2", 1]]], ["otras", 1, [["comites", 1]]]]);
  assert.deepEqual(opcionesDeTipo([], CAT), []);
});

test("coincideTipo filtra por tipo o por grupo", () => {
  const porId = Object.fromEntries(CAT.map(t => [t.id, t]));
  assert.equal(coincideTipo({ tipo_id: "q1" }, "", porId), true);
  assert.equal(coincideTipo({ tipo_id: "q1" }, "t:q1", porId), true);
  assert.equal(coincideTipo({ tipo_id: "q2" }, "t:q1", porId), false);
  assert.equal(coincideTipo({ tipo_id: "q2" }, "b:articulos", porId), true);
  assert.equal(coincideTipo({ tipo_id: "red" }, "b:articulos", porId), false);
});
