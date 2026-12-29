// Decides whether a press of Copy, Save or Markdown goes ahead when the
// secret check wants a second one.
//
// This is logic, and logic lives in lib/ — but Quickshell refuses to import
// JavaScript from outside the directory it loads its QML from, so the part
// Overlay.qml calls directly has to sit beside it, as Grab.js does. It is a
// plain ES module with no Qt, tested by tests/confirm.test.mjs.

/** Presses closer together than this are one gesture (a double-click), never a confirmation. */
export const MIN_GAP_MS = 400;

/** `armed` is the action waiting for its second press; `at` is the time of the latest press. */
export const IDLE = Object.freeze({ armed: "", at: 0 });

/**
 * One press of `action` at `now` (ms). Returns `{ state, run }`. When
 * `gated`, the first press arms the action and a second press of the same
 * one runs it; pressing another action arms that one instead. A press too
 * soon after the last is ignored and restarts the wait, so rapid presses
 * can never add up to a confirmation.
 */
export function press(state, action, gated, now) {
  if (!gated) return { state: IDLE, run: true };
  if (state.at !== 0 && now - state.at < MIN_GAP_MS) return { state: { armed: state.armed, at: now }, run: false };
  if (state.armed === action) return { state: { armed: "", at: now }, run: true };
  return { state: { armed: action, at: now }, run: false };
}
