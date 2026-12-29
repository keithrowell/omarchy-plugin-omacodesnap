// Hides the secret check's matches: replaces them with a fixed run of dots,
// in the plain text (for Markdown) and in the highlighted spans (for the
// image). Replaced, not blurred: a blur can be undone, and the dots do not
// give away the length.
//
// Pure ES module: no I/O, no Qt.

export const MASK = "\u2022".repeat(8);

/** Sorted, with overlapping and touching ranges joined. */
function mergeRanges(ranges) {
  const merged = [];
  for (const [start, end] of [...ranges].sort((a, b) => a[0] - b[0])) {
    const last = merged[merged.length - 1];
    if (last && start <= last[1]) last[1] = Math.max(last[1], end);
    else merged.push([start, end]);
  }
  return merged;
}

/** `text` with each range of `ranges` (line index -> `[start, end)` columns) replaced by `MASK`. */
export function maskText(text, ranges) {
  if (ranges.size === 0) return text;
  return text
    .split("\n")
    .map((line, i) => {
      // Right to left, so earlier columns stay valid.
      for (const [start, end] of mergeRanges(ranges.get(i) ?? []).reverse()) line = line.slice(0, start) + MASK + line.slice(end);
      return line;
    })
    .join("\n");
}

/** One line's spans with `ranges` replaced; each mask takes the style of the span its range starts in. */
function maskSpans(spans, ranges) {
  const out = [];
  let offset = 0;
  let next = 0;
  for (const span of spans) {
    const end = offset + span.text.length;
    let text = "";
    let at = offset;
    while (at < end) {
      const range = ranges[next];
      if (range === undefined || range[0] >= end) {
        text += span.text.slice(at - offset);
        break;
      }
      if (range[0] >= at) text += span.text.slice(at - offset, range[0] - offset) + MASK;
      at = Math.min(range[1], end);
      if (range[1] <= end) next++;
    }
    if (text !== "") out.push({ ...span, text });
    offset = end;
  }
  return out;
}

/**
 * `lines` (span arrays, one per line of `text`) with the same ranges
 * replaced. An editor supplies its own spans; should they not spell out the
 * line the ranges were measured on, the whole line is hidden rather than the
 * wrong part of it.
 */
export function maskLines(lines, text, ranges) {
  if (ranges.size === 0) return lines;
  const textLines = text.split("\n");
  return lines.map((spans, i) => {
    if (!ranges.has(i)) return spans;
    const joined = spans.map((span) => span.text).join("");
    if (joined !== textLines[i] && `${joined}\r` !== textLines[i]) return [{ ...spans[0], text: MASK }];
    return maskSpans(spans, mergeRanges(ranges.get(i)));
  });
}
