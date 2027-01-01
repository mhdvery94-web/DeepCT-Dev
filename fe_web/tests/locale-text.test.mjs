import test from "node:test";
import assert from "node:assert/strict";
import fs from "node:fs/promises";
import { connectionLost, currentLocale, errorText, languageHeader, requestLocale, say, sayTo } from "../src/lib/locale-text.ts";
import { validatePredictionFiles } from "../src/lib/prediction-files.ts";
import { validateModelFile } from "../src/lib/model-upload.ts";
import { startPredictionDownload } from "../src/lib/prediction-download.ts";

const choose = (value) => { globalThis.window = { localStorage: { getItem: (key) => key === "deepct_locale" ? value : null } }; };
const asked = (language) => ({ headers: new Headers(language ? { "accept-language": language } : {}) });

test("the switch decides the language and Indonesian is the default", () => {
  delete globalThis.window;
  assert.equal(currentLocale(), "id");
  for (const [saved, expected] of [[null, "id"], ["id", "id"], ["en", "en"], ["fr", "id"]]) {
    choose(saved);
    assert.equal(currentLocale(), expected);
    assert.deepEqual(languageHeader(), { "Accept-Language": expected });
  }
  globalThis.window = { get localStorage() { throw new Error("blocked"); } };
  assert.equal(say("ya", "yes"), "ya");
});

test("route handlers answer in the language the client sent", () => {
  assert.equal(requestLocale(asked("en")), "en");
  assert.equal(requestLocale(asked("en-US,en;q=0.9")), "en");
  assert.equal(requestLocale(asked("id")), "id");
  assert.equal(requestLocale(asked()), "id");
  assert.equal(sayTo(asked("en"), "gagal", "failed"), "failed");
});

test("file, model and download checks follow the switch", async () => {
  choose("id");
  assert.throws(() => validatePredictionFiles([]), /Pilih satu arsip ZIP/);
  assert.throws(() => validatePredictionFiles([new File(["x"], "frame_001.tif")]), /minimal dua frame/);
  await assert.rejects(validateModelFile(new File(["x"], "evil.py")), /Pilih berkas bobot/);
  await assert.rejects(startPredictionDownload("https://evil.test"), /tidak valid/);
  choose("en");
  assert.throws(() => validatePredictionFiles([]), /Choose one ZIP/);
  await assert.rejects(validateModelFile(new File(["x"], "evil.py")), /Choose a \.h5/);
});

test("the browser's own network wording never reaches the page", () => {
  choose("id");
  assert.equal(errorText(new TypeError("Failed to fetch"), "x"), connectionLost());
  assert.match(errorText(new DOMException("aborted", "AbortError"), "x"), /Waktu tunggu habis/);
  assert.equal(errorText(new Error("Model sedang offline."), "x"), "Model sedang offline.");
  assert.equal(errorText("?", "cadangan"), "cadangan");
});

test("backend() sends the language and keeps the reason Laravel gives with a 503", async () => {
  const { default: ts } = await import("typescript");
  const load = async (path, modules) => {
    const source = await fs.readFile(new URL(path, import.meta.url), "utf8");
    const exports = {};
    new Function("exports", "require", ts.transpileModule(source, { compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2022 } }).outputText)(exports, (name) => modules[name]);
    return exports;
  };
  const text = await load("../src/lib/locale-text.ts", {});
  const { backend, display } = await load("../src/lib/client-api.ts", { "@/lib/locale-text": text });
  const events = []; const saved = globalThis.fetch; let sent;
  const answer = (status, body) => { globalThis.fetch = async (_, init) => { sent = init.headers; return new Response(body, { status }); }; };
  choose("id"); globalThis.window.dispatchEvent = (event) => events.push(event.type);
  try {
    answer(503, JSON.stringify({ success: false, message: "Model sedang offline.", error_code: "model_offline" }));
    await assert.rejects(backend("/x"), { message: "Model sedang offline.", status: 503, errorCode: "model_offline" });
    assert.equal(sent["Accept-Language"], "id");
    assert.deepEqual(events, [], "the connection itself is fine");
    answer(503, "<html>");
    await assert.rejects(backend("/x"), { message: text.serverUnreachable(), errorCode: "gateway_error" });
    assert.deepEqual(events, ["deepct:connection-error"]);
    answer(401, "{}");
    await assert.rejects(backend("/x"), { message: text.sessionExpired() });
    answer(422, JSON.stringify({ success: false, message: "a", errors: { email: ["Email wajib diisi."] } }));
    await assert.rejects(backend("/x"), { message: "Email wajib diisi." });
    answer(418, "");
    await assert.rejects(backend("/x"), { message: "Permintaan gagal diproses (kode 418)." });
    assert.equal(display(true), "Ya");
  } finally { globalThis.fetch = saved; }
});
