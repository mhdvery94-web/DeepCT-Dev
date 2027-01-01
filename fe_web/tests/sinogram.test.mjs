import "./english.mjs";
import test from "node:test";
import assert from "node:assert/strict";
import { unzipSync } from "fflate";
import { preparePredictionArchive, validatePredictionFiles } from "../src/lib/prediction-files.ts";
import { modelTask, parseSinogramDetails, scanLabel, scanTypes, sinogramReason } from "../src/lib/sinogram.ts";

const SINOGRAM = "sinogram_restoration";
const tiff = (name, data = [73, 73, 42, 0]) => new File([new Uint8Array(data)], name, { lastModified: 100 });

test("a model without a known task keeps the CT frame flow", () => {
  assert.equal(modelTask({ task: SINOGRAM }), SINOGRAM);
  assert.equal(modelTask({ task: "frame_interpolation" }), "frame_interpolation");
  assert.equal(modelTask({}), "frame_interpolation");
  assert.equal(modelTask(undefined), "frame_interpolation");
  assert.equal(modelTask({ task: "segmentation" }), "frame_interpolation");
});

test("one unnumbered sinogram is enough, while CT frames still need two numbered ones", () => {
  assert.equal(validatePredictionFiles([tiff("gigi.tif")], SINOGRAM), "tiff");
  assert.throws(() => validatePredictionFiles([tiff("gigi.tif")]), /at least two/);
  assert.throws(() => validatePredictionFiles([tiff("a.tif"), tiff("b.tif")]), /frame number/);
});

test("sinograms whose results would share one filename are refused", () => {
  assert.throws(() => validatePredictionFiles([tiff("a.tif"), tiff("A.tiff")], SINOGRAM), /unique/);
});

test("sinograms are bundled with their original names under a sinogram archive name", async () => {
  const archive = await preparePredictionArchive([tiff("gigi.tif", [1, 2, 3])], undefined, undefined, SINOGRAM);
  assert.match(archive.name, /^sinogram-[0-9a-f]{16}\.zip$/);
  assert.deepEqual(unzipSync(new Uint8Array(await archive.arrayBuffer())), { "gigi.tif": new Uint8Array([1, 2, 3]) });
});

test("restored and refused sinograms are read from the run, and malformed rows are dropped", () => {
  const rows = parseSinogramDetails([
    { frame: "a_restored.tif", source: "a.tif", status: "restored", missing_rows: 3, total_rows: 48, widest_gap_rows: 2, widest_gap_percent: 4.2, quality: "normal" },
    { frame: null, source: "b.tif", status: "rejected", reason_code: "gap_too_wide", reason: "Celah 40%." },
    { frame: "c.tif", from: [1, 3], generation: 1 },
    null,
  ]);
  assert.deepEqual(rows.map((row) => [row.source, row.status, row.frame]), [["a.tif", "restored", "a_restored.tif"], ["b.tif", "rejected", undefined]]);
  assert.equal(rows[0].widestGapPercent, 4.2);
  assert.equal(rows[0].warning, false);
  assert.deepEqual(parseSinogramDetails(undefined), []);
});

test("the scan type can be left to the model or chosen, and is named in the reader's language", () => {
  assert.deepEqual([...scanTypes], ["auto", "180", "360"]);
  assert.deepEqual(scanTypes.map((type) => scanLabel(type, "id")), ["Otomatis", "180° (setengah putaran)", "360° (satu putaran penuh)"]);
  assert.deepEqual(scanTypes.map((type) => scanLabel(type, "en")), ["Automatic", "180° (half turn)", "360° (full turn)"]);
});

test("each result says which scan type was used, and runs made before that say nothing", () => {
  const rows = parseSinogramDetails([
    { frame: "a_restored.tif", source: "a.tif", status: "restored", scan: "180" },
    { frame: "b_restored.tif", source: "b.tif", status: "restored" },
    { frame: "c_restored.tif", source: "c.tif", status: "restored", scan: "miring" },
  ]);
  assert.deepEqual(rows.map((row) => row.scan), ["180", undefined, undefined]);
});

test("a wide gap is marked so the result is not read as certain", () => {
  const [row] = parseSinogramDetails([{ frame: "a_restored.tif", source: "a.tif", status: "restored", quality: "warning" }]);
  assert.equal(row.warning, true);
});

test("a refusal is explained in the reader's language and falls back to the server's words", () => {
  assert.equal(sinogramReason({ reasonCode: "gap_too_wide", reason: "Celah 40%." }, "id"), "Celah 40%.");
  assert.match(sinogramReason({ reasonCode: "gap_too_wide", reason: "Celah 40%." }, "en"), /gap/i);
  assert.equal(sinogramReason({ reasonCode: "baru", reason: "Alasan baru." }, "en"), "Alasan baru.");
});
