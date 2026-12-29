import { test } from "node:test";
import assert from "node:assert/strict";
import { toMarkdown } from "../lib/markdown.mjs";

test("toMarkdown: a fenced block tagged with the language", () => {
  assert.equal(toMarkdown({ text: "let a = 1;", language: "javascript" }), "```javascript\nlet a = 1;\n```\n");
});

test("toMarkdown: plain text has no tag, and neither does a language that is not one plain word", () => {
  assert.equal(toMarkdown({ text: "a", language: null }), "```\na\n```\n");
  assert.equal(toMarkdown({ text: "a", language: "js\n```" }), "```\na\n```\n");
  assert.equal(toMarkdown({ text: "a", language: "c++" }), "```c++\na\n```\n");
});

test("toMarkdown: the fence is longer than any run of backticks inside", () => {
  assert.equal(toMarkdown({ text: "```js\nx\n```", language: "markdown" }), "````markdown\n```js\nx\n```\n````\n");
  assert.equal(toMarkdown({ text: "a ````` b", language: null }), "``````\na ````` b\n``````\n");
  assert.equal(toMarkdown({ text: "`a` ``b``", language: null }), "```\n`a` ``b``\n```\n");
});

test("toMarkdown: the text is left exactly as it is", () => {
  const long = "\tif (x) {".padEnd(300, "y");
  assert.equal(toMarkdown({ text: `${long}\r\n\r\n  z  `, language: null }), `\`\`\`\n${long}\r\n\r\n  z  \n\`\`\`\n`);
});

test("toMarkdown: a final newline is not doubled, and empty text is an empty block", () => {
  assert.equal(toMarkdown({ text: "a\n", language: null }), "```\na\n```\n");
  assert.equal(toMarkdown({ text: "", language: null }), "```\n```\n");
});
