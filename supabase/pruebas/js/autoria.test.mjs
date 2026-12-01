/* Pruebas de la gestión de autoría por la Comisión. Ejecutar: node --test supabase/pruebas/js */
import test from "node:test";
import assert from "node:assert/strict";
import { gestionarAutoria } from "../../../js/evidencias.js";
import { crearSbFalso } from "./sb_falso.mjs";

const evidencia = { id: "ev1", docente_id: "titular", autoria: { posicion: 1, participacion: "Autor" },
                    coautores: [{ docente_id: "c1", posicion: 2, participacion: "Coautor" }, { docente_id: "c2", posicion: 3, participacion: "Coautor" }] };

test("agrega, quita y actualiza coautores y la autoría del titular", async () => {
  const args = [];
  const sb = crearSbFalso({ rpcs: {
    quitar_coautor: a => { args.push(["quitar", a]); },
    agregar_coautor: a => { args.push(["agregar", a]); },
    actualizar_autoria: a => { args.push(["actualizar", a]); },
  } });
  await gestionarAutoria(sb, evidencia, {
    autoria: { posicion: 2, participacion: "Autor" },
    coautores: [{ docente_id: "c1", posicion: 4, participacion: "Coautor" }, { docente_id: "c3", posicion: 5, participacion: "Autor" }],
  });
  assert.deepEqual(sb.llamadas, ["rpc.quitar_coautor", "rpc.agregar_coautor", "rpc.actualizar_autoria", "rpc.actualizar_autoria"]);
  assert.equal(args[0][1].p_docente, "c2");
  assert.equal(args[1][1].p_docente, "c3");
  assert.equal(args[1][1].p_posicion, 5);
  assert.equal(args[2][1].p_docente, "c1");
  assert.equal(args[3][1].p_docente, "titular");            // la posición del titular se corrige al final
  assert.equal(args[3][1].p_posicion, 2);
});

test("sin cambios no llama a la base de datos", async () => {
  const sb = crearSbFalso();
  await gestionarAutoria(sb, evidencia, { autoria: { posicion: 1, participacion: "Autor" }, coautores: evidencia.coautores });
  assert.deepEqual(sb.llamadas, []);
});

test("un fallo se informa con el código de la base de datos", async () => {
  const sb = crearSbFalso({ fallos: { "rpc.agregar_coautor": { code: "23514", message: "Esa persona ya figura como coautora" } } });
  await assert.rejects(() => gestionarAutoria(sb, evidencia, {
    autoria: evidencia.autoria,
    coautores: [...evidencia.coautores, { docente_id: "c3", posicion: 4, participacion: "Coautor" }] }), { code: "23514" });
});
