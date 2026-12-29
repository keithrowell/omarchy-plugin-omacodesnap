import { test } from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { IDLE, MIN_GAP_MS, press } from "../app/Confirm.mjs";

/** Play `[action, msSinceLastPress]` presses; returns which of them ran. */
function play(presses, gated = true) {
  let state = IDLE;
  let now = 1_000_000;
  return presses.map(([action, gap]) => {
    now += gap;
    const result = press(state, action, gated, now);
    state = result.state;
    return result.run;
  });
}

const SLOW = MIN_GAP_MS;
const FAST = MIN_GAP_MS - 1;

test("press: nothing found, so every press runs at once", () => {
  assert.deepEqual(play([["copy", 0], ["copy", 1], ["save", 1]], false), [true, true, true]);
});

test("press: a deliberate second press of the same action runs it", () => {
  assert.deepEqual(play([["copy", 0], ["copy", SLOW]]), [false, true]);
});

test("press: double-clicks, triple-clicks and longer bursts never confirm", () => {
  assert.deepEqual(play([["copy", 0], ["copy", FAST], ["copy", FAST], ["copy", FAST]]), [false, false, false, false]);
  assert.deepEqual(play([["copy", 0], ["copy", FAST], ["copy", SLOW]]), [false, false, true]);
});

test("press: a different action needs its own two presses", () => {
  assert.deepEqual(play([["copy", 0], ["save", SLOW], ["copy", SLOW], ["copy", SLOW]]), [false, false, false, true]);
});

test("press: a different action pressed too soon is ignored, leaving the first one armed", () => {
  assert.deepEqual(play([["copy", 0], ["save", FAST], ["save", SLOW], ["save", SLOW]]), [false, false, false, true]);
  assert.deepEqual(play([["copy", 0], ["save", FAST], ["copy", SLOW]]), [false, false, true]);
});

test("press: a confirmation is spent once used", () => {
  assert.deepEqual(play([["copy", 0], ["copy", SLOW], ["copy", FAST], ["copy", SLOW], ["copy", SLOW]]), [false, true, false, false, true]);
});

// Overlay.qml cannot run under node --test, so its one safety property is
// checked in the source: nothing reaches an output except through the gate.
test("Overlay.qml: doCopy, doSave and doMarkdown are called only from requestAction", () => {
  const qml = readFileSync(new URL("../app/Overlay.qml", import.meta.url), "utf8");
  const start = qml.indexOf("function requestAction(");
  assert.notEqual(start, -1);
  const end = qml.indexOf("\n    }\n", start);
  const outside = qml.slice(0, start) + qml.slice(end);
  for (const name of ["doCopy", "doSave", "doMarkdown"]) {
    assert.match(qml.slice(start, end), new RegExp(`\\.${name}\\(\\)`));
    assert.equal(outside.match(new RegExp(`(?<!function )\\b${name}\\(`, "g")), null, `${name} is called outside requestAction`);
  }
});
