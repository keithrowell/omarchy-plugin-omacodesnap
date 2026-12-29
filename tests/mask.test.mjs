import { test } from "node:test";
import assert from "node:assert/strict";
import { MASK, maskLines, maskText } from "../lib/mask.mjs";
import { scanSecrets } from "../lib/secrets.mjs";

const hide = (text) => maskText(text, scanSecrets(text).ranges);
const span = (text, color = "#111111") => ({ text, color, fontStyle: null, fontWeight: null });
const joined = (lines) => lines.map((spans) => spans.map(({ text }) => text).join("")).join("\n");
const DASHES = "-".repeat(5);
const KEY_LINE = "FAKEfake0123".repeat(6).slice(0, 64);

test("maskText: only the value is replaced, every time it occurs, by a fixed length", () => {
  assert.equal(hide(`a\npassword = "hunter22";`), `a\npassword = "${MASK}";`);
  assert.equal(hide(`password="hunter22" password="hunter2222"`), `password="${MASK}" password="${MASK}"`);
  assert.equal(hide("postgres://app:FAKEhunter@db/app"), `postgres://app:${MASK}@db/app`);
  assert.equal(hide("const a = 1;"), "const a = 1;");
});

test("maskText: a private key loses its whole body, including a short last line", () => {
  const begin = `${DASHES}BEGIN PRIVATE KEY${DASHES}`;
  const end = `${DASHES}END PRIVATE KEY${DASHES}`;
  assert.equal(hide([begin, KEY_LINE, KEY_LINE, "FAKE12==", end, "done()"].join("\n")), [begin, MASK, MASK, MASK, end, "done()"].join("\n"));
  assert.equal(hide([KEY_LINE, "FAKE12==", end].join("\n")), [MASK, MASK, end].join("\n"));
  assert.equal(hide([begin, KEY_LINE, KEY_LINE].join("\n")), [begin, MASK, MASK].join("\n"));
  assert.equal(hide(`"${begin}\\n${KEY_LINE}\\n${end}\\n"`), `"${begin}${MASK}${end}\\n"`);
});

test("maskText: overlapping matches are hidden to their full extent", () => {
  assert.equal(maskText("abcdefgh", new Map([[0, [[2, 5], [4, 7], [1, 3]]]])), `a${MASK}h`);
});

test("maskLines: spans say what the masked text says, and keep their styles", () => {
  const text = `password = "hunter22" # b`;
  const { ranges } = scanSecrets(text);
  const whole = maskLines([[span("password = "), span('"hunter22"', "#222222"), span(" # b")]], text, ranges);
  assert.deepEqual(whole, [[span("password = "), span(`"${MASK}"`, "#222222"), span(" # b")]]);
  // However an editor happens to cut the line up.
  for (let size = 1; size <= text.length; size++) {
    const spans = [];
    for (let i = 0; i < text.length; i += size) spans.push(span(text.slice(i, i + size)));
    assert.equal(joined(maskLines([spans], text, ranges)), maskText(text, ranges), `spans of ${size}`);
  }
});

test("maskLines: several ranges in one span, and lines without any left as they are", () => {
  const text = `a\npassword="hunter22" password="hunter33"`;
  const lines = text.split("\n").map((line) => [span(line)]);
  const masked = maskLines(lines, text, scanSecrets(text).ranges);
  assert.equal(masked[0], lines[0]);
  assert.equal(joined(masked), hide(text));
});

test("maskLines: spans that do not match the text lose the whole line, never the wrong part", () => {
  const text = `password="hunter22"`;
  assert.deepEqual(maskLines([[span(`  password="hunter22"`)]], text, scanSecrets(text).ranges), [[span(MASK)]]);
});
